// Свой IMAP-клиент (RFC 9051/3501) на Network.framework: TLS 993, вход паролем приложения (LOGIN),
// список папок (SPECIAL-USE \Trash), выбор «Входящих», поиск непрочитанных, чтение начала писем без отметки
// «прочитано» (BODY.PEEK), отметка \Seen, перенос в Корзину (MOVE или COPY + \Deleted + UID EXPUNGE).
// Синхронный: вызывать НЕ на главном потоке. Транспорт подменяется в самопроверке (FakeIMAP).
import Foundation
import Network
import Security

enum IMAPError: Error, Equatable {
    case connect(String)       // не удалось связаться
    case tls                   // сертификат не прошёл проверку
    case timeout
    case auth(String)          // сервер не принял логин/пароль
    case server(String)        // NO/BAD на другую команду
    case closed                // сервер закрыл соединение
    case noTrash               // не нашли папку Корзины
}

/// Канал байтов до сервера
protocol IMAPTransport: AnyObject {
    func open() throws
    func send(_ d: Data) throws
    /// одна строка до CRLF включительно
    func readLine() throws -> Data
    func readBytes(_ n: Int) throws -> Data
    func close()
}

/// Настоящее соединение: TCP + TLS (Network.framework)
final class NWTransport: IMAPTransport {
    let host: String, port: UInt16, tls: Bool
    private var conn: NWConnection?
    private let q = DispatchQueue(label: "ua.dstudio.sortmail.imap")
    private var buf = Data()
    private var tlsFailed = false
    var timeout: Double = 25

    init(host: String, port: UInt16, tls: Bool = true) { self.host = host; self.port = port; self.tls = tls }

    /// Только в режиме проверки (DSKIT_TEST=1) и только для 127.0.0.1: доверять самоподписанному сертификату
    /// подставного сервера. В обычной работе сертификат проверяется системой как обычно.
    static var trustTestCert: Bool {
        let e = ProcessInfo.processInfo.environment
        return e["DSKIT_TEST"] == "1" && e["MAIL_TRUST_TEST_CERT"] == "1"
    }

    func open() throws {
        let params: NWParameters
        if tls {
            let t = NWProtocolTLS.Options()
            if Self.trustTestCert && (host == "127.0.0.1" || host == "localhost") {
                sec_protocol_options_set_verify_block(t.securityProtocolOptions, { _, _, done in done(true) }, q)
            }
            params = NWParameters(tls: t)
        } else {
            // без шифрования — только подставной сервер в проверке
            guard ProcessInfo.processInfo.environment["DSKIT_TEST"] == "1", host == "127.0.0.1" else { throw IMAPError.tls }
            params = .tcp
        }
        let c = NWConnection(host: NWEndpoint.Host(host), port: NWEndpoint.Port(rawValue: port) ?? 993, using: params)
        conn = c
        let sem = DispatchSemaphore(value: 0)
        var result: IMAPError? = .timeout
        c.stateUpdateHandler = { [weak self] st in
            switch st {
            case .ready: result = nil; sem.signal()
            case .failed(let e), .waiting(let e):
                if case .tls = e { self?.tlsFailed = true; result = .tls } else { result = .connect(e.localizedDescription) }
                sem.signal()
            default: break
            }
        }
        c.start(queue: q)
        if sem.wait(timeout: .now() + timeout) == .timedOut { c.cancel(); throw IMAPError.timeout }
        c.stateUpdateHandler = nil
        if let r = result { c.cancel(); throw r }
    }

    func send(_ d: Data) throws {
        guard let c = conn else { throw IMAPError.closed }
        let sem = DispatchSemaphore(value: 0)
        var err: Error?
        c.send(content: d, completion: .contentProcessed { e in err = e; sem.signal() })
        if sem.wait(timeout: .now() + timeout) == .timedOut { throw IMAPError.timeout }
        if err != nil { throw IMAPError.closed }
    }

    private func fill() throws {
        guard let c = conn else { throw IMAPError.closed }
        let sem = DispatchSemaphore(value: 0)
        var got: Data?, done = false, err: NWError?
        c.receive(minimumIncompleteLength: 1, maximumLength: 256 * 1024) { d, _, complete, e in
            got = d; done = complete; err = e; sem.signal()
        }
        if sem.wait(timeout: .now() + timeout) == .timedOut { throw IMAPError.timeout }
        if let d = got, !d.isEmpty { buf.append(d); return }
        if err != nil || done { throw IMAPError.closed }
    }

    func readLine() throws -> Data {
        while true {
            if let i = buf.firstIndex(of: 10) {
                let line = buf[buf.startIndex...i]
                buf = Data(buf[(i + 1)...])
                return Data(line)
            }
            if buf.count > 8 * 1024 * 1024 { throw IMAPError.server("line too long") }
            try fill()
        }
    }

    func readBytes(_ n: Int) throws -> Data {
        while buf.count < n { try fill() }
        let out = buf.prefix(n)
        buf = Data(buf.dropFirst(n))
        return Data(out)
    }

    func close() { conn?.cancel(); conn = nil }
}

/// Один ответ сервера: строка с подставленными литералами («\u{0}0», «\u{0}1» …) и сами литералы
struct IMAPLine {
    var text: String
    var literals: [Data]
}

struct FetchedMessage {
    var uid: UInt32
    var flags: [String]
    var internalDate: String
    var raw: Data
}

struct MailboxInfo { var name: String; var flags: [String] }

final class IMAPClient: @unchecked Sendable {
    let t: IMAPTransport
    private var tagN = 0
    private(set) var caps: Set<String> = []
    private(set) var uidValidity: UInt32 = 0
    private(set) var exists = 0

    init(_ t: IMAPTransport) { self.t = t }

    // MARK: чтение ответов

    func readResponse() throws -> IMAPLine {
        var text = "", lits: [Data] = []
        while true {
            var raw = try t.readLine()
            // «\r\n» в Swift — один символ; концы строк срезаем по байтам
            while let l = raw.last, l == 10 || l == 13 { raw.removeLast() }
            let s = String(decoding: raw, as: UTF8.self)
            // литерал в конце строки: {123} → дочитать 123 байта, затем продолжение строки
            if s.hasSuffix("}"), let open = s.lastIndex(of: "{"), let n = Int(s[s.index(after: open)..<s.index(before: s.endIndex)].replacingOccurrences(of: "+", with: "")) {
                text += String(s[..<open]) + "\u{0}\(lits.count)"
                lits.append(try t.readBytes(n))
                continue
            }
            text += s
            return IMAPLine(text: text, literals: lits)
        }
    }

    /// Команда → ответы без метки; NO/BAD → ошибка. Первая строка ответа «+» (продолжение) не используется.
    @discardableResult
    func command(_ cmd: String, isLogin: Bool = false) throws -> [IMAPLine] {
        tagN += 1
        let tag = String(format: "S%03d", tagN)
        try t.send(Data((tag + " " + cmd + "\r\n").utf8))
        var out: [IMAPLine] = []
        while true {
            let r = try readResponse()
            if r.text.hasPrefix(tag + " ") {
                let rest = String(r.text.dropFirst(tag.count + 1))
                let status = rest.split(separator: " ").first.map(String.init)?.uppercased() ?? ""
                if status == "OK" {
                    if let c = Self.bracket(rest, "CAPABILITY") { caps = Set(c.uppercased().split(separator: " ").map(String.init)) }
                    return out
                }
                let msg = rest.split(separator: " ", maxSplits: 1).dropFirst().first.map(String.init) ?? rest
                throw isLogin ? IMAPError.auth(msg) : IMAPError.server(msg)
            }
            if r.text.hasPrefix("* BYE") && !cmd.hasPrefix("LOGOUT") { throw IMAPError.closed }
            out.append(r)
        }
    }

    /// [CAPABILITY …] / [UIDVALIDITY 5] внутри строки
    static func bracket(_ s: String, _ key: String) -> String? {
        guard let r = s.range(of: "[" + key + " ", options: .caseInsensitive), let e = s[r.upperBound...].firstIndex(of: "]") else { return nil }
        return String(s[r.upperBound..<e])
    }

    static func quote(_ s: String) -> String {
        "\"" + s.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"") + "\""
    }

    // MARK: команды

    func connect(user: String, password: String) throws {
        try t.open()
        let greet = try readResponse()
        if greet.text.hasPrefix("* BYE") { throw IMAPError.closed }
        if let c = Self.bracket(greet.text, "CAPABILITY") { caps = Set(c.uppercased().split(separator: " ").map(String.init)) }
        if caps.contains("LOGINDISABLED") { throw IMAPError.auth("LOGINDISABLED") }
        try command("LOGIN " + Self.quote(user) + " " + Self.quote(password), isLogin: true)
        if caps.isEmpty || !caps.contains("IMAP4REV1") && !caps.contains("IMAP4REV2") {
            for l in try command("CAPABILITY") where l.text.uppercased().hasPrefix("* CAPABILITY ") {
                caps = Set(l.text.dropFirst(13).uppercased().split(separator: " ").map(String.init))
            }
        }
    }

    func logout() { _ = try? command("LOGOUT"); t.close() }

    func list() throws -> [MailboxInfo] {
        var out: [MailboxInfo] = []
        for l in try command("LIST \"\" \"*\"") where l.text.hasPrefix("* LIST ") {
            out.append(Self.parseList(l))
        }
        return out
    }

    /// * LIST (\HasNoChildren \Trash) "/" "[Gmail]/Trash"   — имя может быть в кавычках, без них или литералом
    static func parseList(_ l: IMAPLine) -> MailboxInfo {
        let s = l.text.dropFirst(7)
        var flags: [String] = []
        var rest = Substring(s)
        if rest.hasPrefix("("), let e = rest.firstIndex(of: ")") {
            flags = rest[rest.index(after: rest.startIndex)..<e].split(separator: " ").map(String.init)
            rest = rest[rest.index(after: e)...].drop(while: { $0 == " " })
        }
        // разделитель: "/" или NIL
        if rest.hasPrefix("\"") {
            var i = rest.index(after: rest.startIndex)
            while i < rest.endIndex, rest[i] != "\"" { if rest[i] == "\\" { i = rest.index(after: i) }; if i < rest.endIndex { i = rest.index(after: i) } }
            rest = i < rest.endIndex ? rest[rest.index(after: i)...] : ""
        } else if rest.uppercased().hasPrefix("NIL") { rest = rest.dropFirst(3) }
        rest = rest.drop(while: { $0 == " " })
        var name = String(rest)
        if name.hasPrefix("\u{0}"), let i = Int(name.dropFirst()), i < l.literals.count { name = String(decoding: l.literals[i], as: UTF8.self) }
        else if name.hasPrefix("\"") && name.hasSuffix("\"") && name.count >= 2 {
            name = String(name.dropFirst().dropLast()).replacingOccurrences(of: "\\\"", with: "\"").replacingOccurrences(of: "\\\\", with: "\\")
        }
        return MailboxInfo(name: name, flags: flags)
    }

    /// Папка Корзины: SPECIAL-USE \Trash, иначе по привычным именам
    func trashMailbox() throws -> String {
        let boxes = try list()
        if let b = boxes.first(where: { $0.flags.contains { $0.caseInsensitiveCompare("\\Trash") == .orderedSame } }) { return b.name }
        let names = ["[Gmail]/Trash", "[Google Mail]/Trash", "Trash", "Deleted Items", "Deleted Messages", "Deleted", "INBOX.Trash", "INBOX/Trash", "Bin"]
        for n in names { if let b = boxes.first(where: { $0.name.caseInsensitiveCompare(n) == .orderedSame }) { return b.name } }
        throw IMAPError.noTrash
    }

    func select(_ box: String = "INBOX") throws {
        exists = 0
        for l in try command("SELECT " + Self.quote(box)) {
            if let v = Self.bracket(l.text, "UIDVALIDITY"), let n = UInt32(v) { uidValidity = n }
            let p = l.text.split(separator: " ")
            if p.count >= 3, p[2].uppercased() == "EXISTS", let n = Int(p[1]) { exists = n }
        }
    }

    /// UID SEARCH → номера
    func search(_ criteria: String) throws -> [UInt32] {
        var out: [UInt32] = []
        for l in try command("UID SEARCH " + criteria) where l.text.uppercased().hasPrefix("* SEARCH") {
            out += l.text.dropFirst(8).split(separator: " ").compactMap { UInt32($0) }
        }
        return out
    }

    /// дата для SEARCH SINCE: 1-Dec-2026
    static func searchDate(_ d: Date) -> String {
        let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.timeZone = TimeZone(identifier: "UTC"); f.dateFormat = "d-MMM-yyyy"
        return f.string(from: d)
    }

    /// Начало писем (до `bytes` байт) без отметки «прочитано»
    func fetch(_ uids: [UInt32], bytes: Int = 24000) throws -> [FetchedMessage] {
        guard !uids.isEmpty else { return [] }
        let set = uids.map(String.init).joined(separator: ",")
        var out: [FetchedMessage] = []
        for l in try command("UID FETCH \(set) (UID FLAGS INTERNALDATE BODY.PEEK[]<0.\(bytes)>)") where l.text.hasPrefix("* ") && l.text.uppercased().contains(" FETCH ") {
            if let m = Self.parseFetch(l) { out.append(m) }
        }
        return out
    }

    static func parseFetch(_ l: IMAPLine) -> FetchedMessage? {
        let s = l.text
        func grab(_ pattern: String) -> String? {
            guard let re = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else { return nil }
            let ns = s as NSString
            guard let m = re.firstMatch(in: s, range: NSRange(location: 0, length: ns.length)), m.range(at: 1).location != NSNotFound else { return nil }
            return ns.substring(with: m.range(at: 1))
        }
        guard let uidS = grab(#"UID (\d+)"#), let uid = UInt32(uidS) else { return nil }
        let flags = (grab(#"FLAGS \(([^)]*)\)"#) ?? "").split(separator: " ").map(String.init)
        let date = grab("INTERNALDATE \"([^\"]*)\"") ?? ""
        var raw = Data()
        if let li = grab(#"BODY\[\](?:<\d+>)? \x00(\d+)"#), let i = Int(li), i < l.literals.count { raw = l.literals[i] }
        else if let q = grab("BODY\\[\\](?:<\\d+>)? \"((?:[^\"\\\\]|\\\\.)*)\"") { raw = Data(q.utf8) }
        return FetchedMessage(uid: uid, flags: flags, internalDate: date, raw: raw)
    }

    func markSeen(_ uids: [UInt32]) throws {
        guard !uids.isEmpty else { return }
        try command("UID STORE \(uids.map(String.init).joined(separator: ",")) +FLAGS.SILENT (\\Seen)")
    }

    /// Перенести письма из выбранной папки в другую. MOVE, иначе COPY + \Deleted (+ UID EXPUNGE, если умеет —
    /// простой EXPUNGE не делаем: он стёр бы и чужие письма, помеченные на удаление).
    func move(_ uids: [UInt32], to box: String) throws {
        guard !uids.isEmpty else { return }
        let set = uids.map(String.init).joined(separator: ",")
        if caps.contains("MOVE") {
            try command("UID MOVE \(set) " + Self.quote(box))
        } else {
            try command("UID COPY \(set) " + Self.quote(box))
            try command("UID STORE \(set) +FLAGS.SILENT (\\Deleted)")
            if caps.contains("UIDPLUS") { try command("UID EXPUNGE \(set)") }
        }
    }
}

/// Дата IMAP INTERNALDATE «06-Dec-2026 10:15:00 +0200» → Date
func imapDate(_ s: String) -> Date? {
    let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "d-MMM-yyyy HH:mm:ss Z"
    return f.date(from: s.trimmingCharacters(in: .whitespaces))
}
