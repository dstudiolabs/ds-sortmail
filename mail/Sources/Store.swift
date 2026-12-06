// Состояние программы: ящик (IMAP), разобранные письма, правила и отметки человека, проверка по расписанию,
// действия «прочитано» / «в Корзину» / «вернуть» / «это важно» / «это мусор».
// Всё хранится только на этом Mac: настройки — UserDefaults программы, письма — mail.json в папке данных,
// пароль приложения и ключ ИИ — Связка ключей.
import AppKit
import SwiftUI

/// Готовые настройки почтовых служб
struct Provider: Identifiable, Equatable {
    let id: String
    let title: String
    let symbol: String
    let host: String
    let port: UInt16
    /// где человек получает пароль приложения (официальная страница службы)
    let passwordURL: String?
    /// ключ словаря: шаги «как получить пароль приложения»
    let stepsKey: String
    /// ключ словаря: важная оговорка (или nil)
    let noteKey: String?

    static let all: [Provider] = [
        Provider(id: "gmail", title: "Gmail", symbol: "envelope.fill", host: "imap.gmail.com", port: 993,
                 passwordURL: "https://myaccount.google.com/apppasswords", stepsKey: "prov.gmail.steps", noteKey: nil),
        Provider(id: "icloud", title: "iCloud", symbol: "icloud.fill", host: "imap.mail.me.com", port: 993,
                 passwordURL: "https://account.apple.com/account/manage", stepsKey: "prov.icloud.steps", noteKey: nil),
        Provider(id: "outlook", title: "Outlook", symbol: "envelope.badge.fill", host: "outlook.office365.com", port: 993,
                 passwordURL: "https://account.live.com/proofs/AppPassword", stepsKey: "prov.outlook.steps", noteKey: "prov.outlook.note"),
        Provider(id: "yahoo", title: "Yahoo", symbol: "envelope.open.fill", host: "imap.mail.yahoo.com", port: 993,
                 passwordURL: "https://login.yahoo.com/account/security", stepsKey: "prov.yahoo.steps", noteKey: nil),
        Provider(id: "ukrnet", title: "ukr.net", symbol: "envelope.circle.fill", host: "imap.ukr.net", port: 993,
                 passwordURL: "https://mail.ukr.net/", stepsKey: "prov.ukrnet.steps", noteKey: nil),
        Provider(id: "other", title: "", symbol: "server.rack", host: "", port: 993,
                 passwordURL: nil, stepsKey: "prov.other.steps", noteKey: nil),
    ]
    static func by(_ id: String) -> Provider { all.first { $0.id == id } ?? all[0] }
    var name: String { id == "other" ? L("prov.other") : title }

    /// по адресу почты — служба (gmail.com → Gmail)
    static func guess(_ email: String) -> String? {
        let d = email.lowercased().split(separator: "@").last.map(String.init) ?? ""
        switch d {
        case "gmail.com", "googlemail.com": return "gmail"
        case "icloud.com", "me.com", "mac.com": return "icloud"
        case "outlook.com", "hotmail.com", "live.com", "msn.com": return "outlook"
        case "yahoo.com", "ymail.com", "rocketmail.com": return "yahoo"
        case "ukr.net": return "ukrnet"
        default: return nil
        }
    }
}

/// Одно разобранное письмо
struct MailItem: Codable, Identifiable, Equatable {
    var uid: UInt32
    var validity: UInt32
    var id: String { "\(validity)-\(uid)" }
    var date: Date
    var fromName: String
    var fromAddr: String
    var subject: String
    var snippet: String
    var messageID: String
    var verdict: Verdict
    var layer: String              // my-rule | learned | rule | ai | fallback | me (отметил человек)
    var reasonKey: String          // ключ словаря причины (если причина от правил)
    var reasonArg: String = ""
    var aiReason: String = ""      // причина от ИИ (на языке программы в момент разбора)   // i18n-ignore
    var summary: String = ""
    var seen = false
    var trashed = false            // перенесено в Корзину (кнопкой или самой программой)
    var autoTrashed = false
    var classified = Date()

    var reasonText: String {
        if !aiReason.isEmpty { return aiReason }
        return reasonArg.isEmpty ? L(reasonKey) : L(reasonKey, reasonArg)
    }
}

struct MailFile: Codable {
    var validity: UInt32 = 0
    var items: [MailItem] = []
    var marks: [String: SenderMarks] = [:]
    var aiDay = ""
    var aiUsed = 0
}

enum MailTab: String, CaseIterable { case important, maybe, noise, trashed }

/// Подсказка-тост внизу окна с кнопкой «Вернуть»
struct MailToast: Equatable { var id = UUID(); var text: String; var undoID: String? }

@MainActor
final class MailStore: ObservableObject {
    static let shared = MailStore()

    // настройки ящика
    @Published var providerID: String { didSet { save("mail.provider", providerID) } }
    @Published var email: String { didSet { save("mail.email", email) } }
    @Published var host: String { didSet { save("mail.host", host) } }
    @Published var port: Int { didSet { save("mail.port", port) } }
    @Published var username: String { didSet { save("mail.user", username) } }
    @Published var connected: Bool { didSet { save("mail.connected", connected) } }

    // разбор
    @Published var interval: Int { didSet { save("mail.interval", interval); reschedule() } }   // минуты, 0 — только вручную   // i18n-ignore
    @Published var autoTrash: Bool { didSet { save("mail.autotrash", autoTrash) } }
    @Published var notifyImportant: Bool { didSet { save("mail.notify", notifyImportant) } }
    @Published var days: Int { didSet { save("mail.days", days) } }              // сколько дней назад смотреть непрочитанные   // i18n-ignore
    @Published var aiProvider: String { didSet { save("mail.ai.provider", aiProvider) } }
    @Published var aiModelAnthropic: String { didSet { save("mail.ai.model.anthropic", aiModelAnthropic) } }
    @Published var aiModelOpenAI: String { didSet { save("mail.ai.model.openai", aiModelOpenAI) } }
    @Published var aiOn: Bool { didSet { save("mail.ai.on", aiOn) } }

    @Published var rules = UserRules()
    @Published private(set) var file = MailFile()
    @Published var syncing = false
    @Published var lastSync: Date?
    @Published var lastError: String?
    @Published var lastAIError: String?
    @Published var lastNew = 0
    @Published var tab: MailTab = .important
    @Published var toast: MailToast?
    @Published var busyIDs: Set<String> = []
    @Published var keyRev = 0          // меняется, когда сохранили/удалили ключ или пароль

    /// во время разбора: сколько писем всего и сколько уже
    @Published var progress: (done: Int, total: Int) = (0, 0)

    static let aiDailyLimit = 400
    private var timer: Timer?
    private var d: UserDefaults { Kit.shared.defaults }
    private var dataURL: URL { Kit.shared.supportDir.appendingPathComponent("mail.json") }
    private var rulesURL: URL { Kit.shared.supportDir.appendingPathComponent("rules.json") }
    /// транспорт для самопроверки (FakeIMAP); nil — настоящая сеть
    var transportFactory: ((String, UInt16) -> IMAPTransport)?
    /// подставные письма для снимков: ничего не уходит в сеть
    var demo = false

    private init() {
        let d = Kit.shared.defaults
        providerID = d.string(forKey: "mail.provider") ?? "gmail"
        email = d.string(forKey: "mail.email") ?? ""
        host = d.string(forKey: "mail.host") ?? ""
        port = d.object(forKey: "mail.port") as? Int ?? 993
        username = d.string(forKey: "mail.user") ?? ""
        connected = d.bool(forKey: "mail.connected")
        interval = d.object(forKey: "mail.interval") as? Int ?? 15
        autoTrash = d.bool(forKey: "mail.autotrash")
        notifyImportant = d.object(forKey: "mail.notify") as? Bool ?? true
        days = d.object(forKey: "mail.days") as? Int ?? 7
        aiProvider = d.string(forKey: "mail.ai.provider") ?? "anthropic"
        aiModelAnthropic = d.string(forKey: "mail.ai.model.anthropic") ?? AIClient.defaultModel["anthropic"]!
        aiModelOpenAI = d.string(forKey: "mail.ai.model.openai") ?? AIClient.defaultModel["openai"]!
        aiOn = d.object(forKey: "mail.ai.on") as? Bool ?? true
        load()
    }

    private func save(_ k: String, _ v: Any) { if !Kit.shared.uninstalling { d.set(v, forKey: k) } }

    // MARK: хранение

    func load() {
        if let data = try? Data(contentsOf: dataURL) {
            let dec = JSONDecoder(); dec.dateDecodingStrategy = .secondsSince1970
            if let f = try? dec.decode(MailFile.self, from: data) { file = f }
        }
        if let data = try? Data(contentsOf: rulesURL), let r = try? JSONDecoder().decode(UserRules.self, from: data) { rules = r }
    }

    func persist() {
        guard !Kit.shared.uninstalling, !demo else { return }
        // старше 30 дней и сверх 1000 — забываем
        let cut = Date().addingTimeInterval(-30 * 86400)
        file.items = Array(file.items.filter { $0.classified > cut }.sorted { $0.date > $1.date }.prefix(1000))
        let enc = JSONEncoder(); enc.dateEncodingStrategy = .secondsSince1970
        try? enc.encode(file).write(to: dataURL, options: .atomic)
    }

    func saveRules() {
        guard !Kit.shared.uninstalling else { return }
        try? JSONEncoder().encode(rules).write(to: rulesURL, options: .atomic)
    }

    // MARK: ящик

    var provider: Provider { Provider.by(providerID) }
    var effectiveHost: String { providerID == "other" ? host.trimmingCharacters(in: .whitespaces) : provider.host }
    var effectivePort: UInt16 { providerID == "other" ? UInt16(clamping: port) : provider.port }
    var loginName: String { providerID == "other" && !username.trimmingCharacters(in: .whitespaces).isEmpty ? username.trimmingCharacters(in: .whitespaces) : email.trimmingCharacters(in: .whitespaces) }
    var password: String? { email.isEmpty ? nil : KeyStore.get("imap", email.lowercased()) }
    var isConfigured: Bool { connected && !email.isEmpty && (demo || password != nil) && !effectiveHost.isEmpty }

    var aiKey: String? { KeyStore.get("ai", aiProvider) }
    var aiModel: String { aiProvider == "openai" ? aiModelOpenAI : aiModelAnthropic }
    var aiReady: Bool { aiOn && aiKey != nil }
    var aiLanguage: String { Locale(identifier: "en").localizedString(forIdentifier: currentLanguage.code) ?? "English" }

    private func makeClient(host: String, port: UInt16) -> IMAPClient {
        IMAPClient(transportFactory?(host, port) ?? NWTransport(host: host, port: port))
    }

    /// Проверить вход (кнопка «Подключить»): пароль сохраняется только если сервер его принял
    func connect(email newEmail: String, password pw: String, completion: @escaping (String?) -> Void) {
        let addr = newEmail.trimmingCharacters(in: .whitespaces)
        let host = effectiveHost, port = effectivePort
        let login = providerID == "other" && !username.trimmingCharacters(in: .whitespaces).isEmpty ? username.trimmingCharacters(in: .whitespaces) : addr
        let pass = pw.replacingOccurrences(of: " ", with: providerID == "gmail" ? "" : " ")   // Google показывает пароль группами через пробел   // i18n-ignore
        let client = makeClient(host: host, port: port)
        DispatchQueue.global().async {
            var err: String?
            do {
                try client.connect(user: login, password: pass)
                try client.select("INBOX")
                _ = try client.trashMailbox()
                client.logout()
            } catch { err = Self.human(error, host: host); client.t.close() }
            DispatchQueue.main.async {
                if err == nil {
                    if !self.email.isEmpty && self.email.lowercased() != addr.lowercased() { KeyStore.remove("imap", self.email.lowercased()); self.file = MailFile(); self.persist() }
                    self.email = addr
                    _ = KeyStore.set("imap", addr.lowercased(), pass)
                    self.connected = true
                    self.lastError = nil
                    self.keyRev += 1
                    self.reschedule()
                    self.sync()
                }
                completion(err)
            }
        }
    }

    func disconnect() {
        if !email.isEmpty { KeyStore.remove("imap", email.lowercased()) }
        connected = false
        file = MailFile()
        lastSync = nil; lastError = nil
        persist()
        keyRev += 1
        reschedule()
    }

    nonisolated static func human(_ e: Error, host: String) -> String {
        switch e as? IMAPError {
        case .auth?: return L("err.auth")
        case .tls?: return L("err.tls", host)
        case .timeout?: return L("err.timeout", host)
        case .connect?: return L("err.connect", host)
        case .closed?: return L("err.closed")
        case .noTrash?: return L("err.notrash")
        case .server(let m)?: return L("err.server", m)
        case nil: return L("err.connect", host)
        }
    }

    // MARK: расписание

    func reschedule() {
        timer?.invalidate(); timer = nil
        guard !Kit.shared.isTest, interval > 0, isConfigured else { return }
        timer = Timer.scheduledTimer(withTimeInterval: Double(interval) * 60, repeats: true) { _ in
            MainActor.assumeIsolated { MailStore.shared.sync() }
        }
    }

    // MARK: разбор

    var items: [MailItem] { file.items }
    func list(_ t: MailTab) -> [MailItem] {
        let v = file.items.sorted { $0.date > $1.date }
        switch t {
        case .trashed: return v.filter(\.trashed)
        default: return v.filter { !$0.trashed && $0.verdict.rawValue == t.rawValue }
        }
    }
    func count(_ t: MailTab) -> Int { list(t).count }
    /// непрочитанные важные — число на значке в строке меню
    var unreadImportant: Int { file.items.filter { !$0.trashed && !$0.seen && $0.verdict == .important }.count }

    /// Проверить почту сейчас: новые непрочитанные из «Входящих» → правила → ИИ → список
    func sync() {
        guard !syncing, !demo else { return }
        guard isConfigured, let pw = password else { return }
        syncing = true; lastError = nil; progress = (0, 0)
        let host = effectiveHost, port = effectivePort, login = loginName, me = email
        let known = Set(file.items.map(\.id)), validity = file.validity
        let rules = self.rules, marks = file.marks
        let ai: AIClient? = aiReady ? AIClient(provider: aiProvider, key: aiKey!, model: aiModel) : nil
        var aiLeft = Self.aiDailyLimit - (file.aiDay == Self.today ? file.aiUsed : 0)
        let lang = aiLanguage, days = self.days, autoTrash = self.autoTrash
        let client = makeClient(host: host, port: port)
        DispatchQueue.global().async {
            var newItems: [MailItem] = [], err: String?, aiErr: String?, newValidity = validity, used = 0, trashedIDs: [UInt32] = []
            do {
                try client.connect(user: login, password: pw)
                try client.select("INBOX")
                newValidity = client.uidValidity
                let since = IMAPClient.searchDate(Date().addingTimeInterval(-Double(max(1, days)) * 86400))
                let uids = try client.search("UNSEEN SINCE " + since).sorted(by: >)
                let fresh = Array(uids.filter { !known.contains("\(newValidity)-\($0)") }.prefix(60))
                DispatchQueue.main.async { self.progress = (0, fresh.count) }
                var parsed: [(FetchedMessage, ParsedMail)] = []
                for chunk in stride(from: 0, to: fresh.count, by: 20).map({ Array(fresh[$0..<min($0 + 20, fresh.count)]) }) {
                    for f in try client.fetch(chunk) { parsed.append((f, MIME.parse(f.raw))) }
                    let n = parsed.count
                    DispatchQueue.main.async { self.progress = (n, fresh.count) }
                }
                // правила
                var pending: [MailAI.Letter] = []
                var results: [String: (RuleResult, FetchedMessage, ParsedMail)] = [:]
                for (f, m) in parsed {
                    let replyToMe = !m.inReplyTo.isEmpty && m.subject.range(of: #"^\s*(re|aw|sv|odp|ответ|відп)\s*:"#, options: [.regularExpression, .caseInsensitive]) != nil   // i18n-ignore
                    let r = Rules.classify(m, rules: rules, marks: marks, me: me, replyToMe: replyToMe)
                    let id = "\(f.uid)"
                    results[id] = (r, f, m)
                    if r.verdict == nil { pending.append(MailAI.Letter(id: id, mail: m, hint: L(r.reasonKey))) }
                }
                // ИИ пачками по 20 (только ключ человека)
                var aiOut: [String: AIVerdict] = [:]
                if let c = ai {
                    for batch in stride(from: 0, to: pending.count, by: 20).map({ Array(pending[$0..<min($0 + 20, pending.count)]) }) where aiLeft > 0 {
                        let res = c.complete(system: MailAI.system(language: lang), user: MailAI.user(batch, rules: rules), timeout: 60)
                        used += batch.count; aiLeft -= batch.count
                        if let t = res.text { aiOut.merge(MailAI.parse(t)) { a, _ in a } } else { aiErr = res.error; break }
                    }
                }
                for (id, (r, f, m)) in results {
                    var item = MailItem(uid: f.uid, validity: newValidity, date: imapDate(f.internalDate) ?? Date(), fromName: m.fromName, fromAddr: m.fromAddr,
                                        subject: m.subject, snippet: String(m.text.replacingOccurrences(of: "\n", with: " ").prefix(220)), messageID: m.messageID,
                                        verdict: r.verdict ?? r.fallback, layer: r.verdict == nil ? "fallback" : r.layer, reasonKey: r.reasonKey, reasonArg: r.reasonArg)
                    item.seen = f.flags.contains { $0.caseInsensitiveCompare("\\Seen") == .orderedSame }
                    if r.verdict == nil, let a = aiOut[id] { item.verdict = a.verdict; item.layer = "ai"; item.aiReason = a.reason; item.summary = a.summary }
                    newItems.append(item)
                }
                // мусор — в Корзину (если человек включил); письма от людей и по ИИ «возможно» не трогаем
                if autoTrash {
                    let junk = newItems.filter { $0.verdict == .noise }.map(\.uid)
                    if !junk.isEmpty {
                        let trash = try client.trashMailbox()
                        try client.move(junk, to: trash)
                        trashedIDs = junk
                    }
                }
                client.logout()
            } catch { err = Self.human(error, host: host); client.t.close() }
            DispatchQueue.main.async { self.finishSync(newItems, validity: newValidity, error: err, aiError: aiErr, aiUsed: used, trashed: trashedIDs) }
        }
    }

    static var today: String { let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd"; return f.string(from: Date()) }

    private func finishSync(_ new: [MailItem], validity: UInt32, error: String?, aiError: String?, aiUsed: Int, trashed: [UInt32]) {
        syncing = false
        lastError = error
        lastAIError = aiError
        if error == nil { lastSync = Date() }
        if validity != file.validity && file.validity != 0 { file.items = file.items.filter { $0.validity == validity } }
        file.validity = validity
        if file.aiDay != Self.today { file.aiDay = Self.today; file.aiUsed = 0 }
        file.aiUsed += aiUsed
        var add = new
        for i in add.indices where trashed.contains(add[i].uid) { add[i].trashed = true; add[i].autoTrashed = true }
        let known = Set(file.items.map(\.id))
        add = add.filter { !known.contains($0.id) }
        file.items.append(contentsOf: add)
        lastNew = add.count
        persist()
        let imp = add.filter { $0.verdict == .important }
        if notifyImportant, let first = imp.first {
            notify(imp.count == 1 ? L("notify.one", first.fromName) : L("notify.many", "\(imp.count)"), imp.count == 1 ? first.subject : first.fromName + " — " + first.subject)
        }
        (NSApp.delegate as? AppDelegate)?.updateIcon()
    }

    // MARK: действия с письмами

    private func index(_ id: String) -> Int? { file.items.firstIndex { $0.id == id } }

    /// Выполнить действие на сервере; при ошибке — вернуть как было и сказать почему
    private func onServer(_ id: String, _ work: @escaping (IMAPClient) throws -> Void, done: @escaping (String?) -> Void) {
        if demo { done(nil); return }
        guard let pw = password else { done(L("err.auth")); return }
        let host = effectiveHost, port = effectivePort, login = loginName
        let client = makeClient(host: host, port: port)
        busyIDs.insert(id)
        DispatchQueue.global().async {
            var err: String?
            do {
                try client.connect(user: login, password: pw)
                try work(client)
                client.logout()
            } catch { err = Self.human(error, host: host); client.t.close() }
            DispatchQueue.main.async { self.busyIDs.remove(id); done(err) }
        }
    }

    func markRead(_ id: String) {
        guard let i = index(id), !file.items[i].seen else { return }
        let uid = file.items[i].uid
        file.items[i].seen = true; persist()
        onServer(id, { c in try c.select("INBOX"); try c.markSeen([uid]) }) { err in
            if let e = err, let j = self.index(id) { self.file.items[j].seen = false; self.persist(); self.toast = MailToast(text: e, undoID: nil) }
            (NSApp.delegate as? AppDelegate)?.updateIcon()
        }
    }

    func trash(_ id: String) {
        guard let i = index(id), !file.items[i].trashed else { return }
        let uid = file.items[i].uid
        file.items[i].trashed = true; persist()
        onServer(id, { c in try c.select("INBOX"); try c.move([uid], to: try c.trashMailbox()) }) { err in
            if let e = err, let j = self.index(id) { self.file.items[j].trashed = false; self.persist(); self.toast = MailToast(text: e, undoID: nil) }
            else { self.toast = MailToast(text: L("toast.trashed"), undoID: self.file.items.first { $0.id == id }?.messageID.isEmpty == false ? id : nil) }
            (NSApp.delegate as? AppDelegate)?.updateIcon()
        }
    }

    /// Вернуть из Корзины во «Входящие» (по Message-ID: в Корзине у письма другой номер)
    func restore(_ id: String) {
        guard let i = index(id), file.items[i].trashed else { return }
        let mid = file.items[i].messageID
        guard !mid.isEmpty else { toast = MailToast(text: L("toast.norestore"), undoID: nil); return }
        file.items[i].trashed = false; file.items[i].autoTrashed = false; persist()
        toast = nil
        onServer(id, { c in
            let trash = try c.trashMailbox()
            try c.select(trash)
            let found = try c.search("HEADER Message-ID " + IMAPClient.quote(mid))
            guard !found.isEmpty else { throw IMAPError.server(L("toast.notfound")) }
            try c.move(found, to: "INBOX")
        }) { err in
            if let e = err, let j = self.index(id) { self.file.items[j].trashed = true; self.persist(); self.toast = MailToast(text: e, undoID: nil) }
            else { self.toast = MailToast(text: L("toast.restored"), undoID: nil) }
            (NSApp.delegate as? AppDelegate)?.updateIcon()
        }
    }

    /// Человек поправил разбор: письмо переезжает, программа запоминает отправителя
    func mark(_ id: String, _ v: Verdict) {
        guard let i = index(id) else { return }
        let addr = file.items[i].fromAddr
        file.items[i].verdict = v; file.items[i].layer = "me"; file.items[i].aiReason = ""; file.items[i].reasonKey = "why.you"; file.items[i].reasonArg = ""
        var m = file.marks[addr] ?? SenderMarks()
        if v == .important { m.important += 1 } else if v == .noise { m.noise += 1 }
        file.marks[addr] = m
        persist()
        (NSApp.delegate as? AppDelegate)?.updateIcon()
    }

    func clearLearning() { file.marks = [:]; persist() }

    // MARK: для снимков

    func fillDemo() {
        demo = true
        connected = true
        if email.isEmpty { email = "anna@example.com" }
        let now = Date()
        func it(_ uid: UInt32, _ min: Double, _ name: String, _ addr: String, _ subj: String, _ v: Verdict, _ layer: String, _ rk: String, ai: String = "", sum: String = "", seen: Bool = false, trashed: Bool = false) -> MailItem {
            var x = MailItem(uid: uid, validity: 1, date: now.addingTimeInterval(-min * 60), fromName: name, fromAddr: addr, subject: subj,
                             snippet: L("demo.snippet\(uid)"), messageID: "<\(uid)@example.com>",
                             verdict: v, layer: layer, reasonKey: layer == "ai" ? "why.person" : rk)
            x.aiReason = ai; x.summary = sum; x.seen = seen; x.trashed = trashed; x.autoTrashed = trashed
            return x
        }
        file = MailFile(validity: 1, items: [
            it(1, 4, "Olena Kovalenko", "olena.k@outlook.com", L("demo.s1"), .important, "ai", "demo.1", ai: L("demo.r1"), sum: L("demo.sum1")),
            it(2, 38, "Hosting Support", "billing@hostpro.example", L("demo.s2"), .important, "ai", "demo.2", ai: L("demo.r2"), sum: L("demo.sum2")),
            it(3, 95, "Mark Weber", "mark@weber-design.example", L("demo.s3"), .important, "ai", "demo.3", ai: L("demo.r3"), sum: L("demo.sum3"), seen: true),
            it(4, 130, "City Bank", "statements@citybank.example", L("demo.s4"), .maybe, "ai", "demo.4", ai: L("demo.r4"), sum: L("demo.sum4")),
            it(5, 240, "Design Meetup", "events@meetup.example", L("demo.s5"), .maybe, "ai", "demo.5", ai: L("demo.r5"), sum: L("demo.sum5")),
            it(6, 15, "MegaStore", "news@megastore.example", L("demo.s6"), .noise, "rule", "why.bulk"),
            it(7, 55, "Cloud App", "no-reply@cloudapp.example", L("demo.s7"), .noise, "rule", "why.otp"),
            it(8, 180, "Fashion Outlet", "promo@outlet.example", L("demo.s8"), .noise, "rule", "why.bulk", trashed: true),
            it(9, 300, "Daily Digest", "digest@news.example", L("demo.s9"), .noise, "rule", "why.bulk", trashed: true),
        ])
        lastSync = now.addingTimeInterval(-120)
        lastError = nil
        lastNew = 3
    }
}
