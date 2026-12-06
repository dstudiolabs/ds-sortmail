// Разбор письма (RFC 5322 + MIME) из байтов, которые отдал IMAP: заголовки (RFC 2047), текст письма
// (multipart, base64, quoted-printable, кодировки), HTML → текст. Письмо может быть обрезано (мы берём только начало) —
// разбор это терпит. Код перенесён по смыслу из mailcore.py «Помощника DStudio» и переписан на Swift.
import Foundation

struct ParsedMail {
    var fromName = ""
    var fromAddr = ""
    var replyTo = ""
    var to = ""
    var subject = ""
    var messageID = ""
    var inReplyTo = ""
    var headers: [String: String] = [:]     // ключи — в нижнем регистре
    var text = ""
    var domain: String { fromAddr.split(separator: "@").last.map(String.init) ?? "" }
}

enum MIME {
    // MARK: заголовки

    /// Байты письма → (заголовки, тело). Разделитель — пустая строка (CRLF CRLF или LF LF).
    static func split(_ d: Data) -> (Data, Data) {
        let b = [UInt8](d)
        var i = 0
        while i + 1 < b.count {
            if b[i] == 10 && b[i + 1] == 10 { return (Data(b[0..<i]), Data(b[(i + 2)...])) }
            if i + 3 < b.count && b[i] == 13 && b[i + 1] == 10 && b[i + 2] == 13 && b[i + 3] == 10 { return (Data(b[0..<i]), Data(b[(i + 4)...])) }
            i += 1
        }
        return (d, Data())
    }

    /// Заголовки → словарь (первое значение каждого имени), строки-продолжения склеиваются
    static func headers(_ d: Data) -> [String: String] {
        let s = String(data: d, encoding: .utf8) ?? String(decoding: d, as: UTF8.self)
        var out: [String: String] = [:]
        var name = "", value = ""
        func flush() { if !name.isEmpty, out[name] == nil { out[name] = value.trimmingCharacters(in: .whitespaces) } }
        for raw in s.components(separatedBy: "\n") {
            let line = raw.hasSuffix("\r") ? String(raw.dropLast()) : raw
            if let f = line.first, f == " " || f == "\t" { value += " " + line.trimmingCharacters(in: .whitespaces); continue }
            flush()
            if let c = line.firstIndex(of: ":") {
                name = line[..<c].lowercased().trimmingCharacters(in: .whitespaces)
                value = String(line[line.index(after: c)...])
            } else { name = ""; value = "" }
        }
        flush()
        return out
    }

    /// RFC 2047: =?utf-8?B?...?= / =?koi8-r?Q?...?= → текст; пробелы между соседними словами убираются
    static func decodeWords(_ s: String) -> String {
        guard s.contains("=?") else { return collapse(s) }
        let re = try! NSRegularExpression(pattern: #"=\?([^?]+)\?([bBqQ])\?([^?]*)\?="#)
        let ns = s as NSString
        var out = "", last = 0, lastWasWord = false
        for m in re.matches(in: s, range: NSRange(location: 0, length: ns.length)) {
            let gap = ns.substring(with: NSRange(location: last, length: m.range.location - last))
            if !(lastWasWord && gap.trimmingCharacters(in: .whitespaces).isEmpty) { out += gap }
            let cs = ns.substring(with: m.range(at: 1)), kind = ns.substring(with: m.range(at: 2)).uppercased(), body = ns.substring(with: m.range(at: 3))
            let bytes: Data = kind == "B" ? base64(Data(body.utf8)) : qp(Data(body.replacingOccurrences(of: "_", with: " ").utf8))
            out += decode(bytes, charset: cs)
            last = m.range.location + m.range.length; lastWasWord = true
        }
        out += ns.substring(from: last)
        return collapse(out)
    }

    static func collapse(_ s: String) -> String {
        s.replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression).trimmingCharacters(in: .whitespaces)
    }

    /// «Иван Петров <ivan@firma.ua>» → (имя, адрес в нижнем регистре)
    static func address(_ raw: String) -> (String, String) {
        let s = decodeWords(raw)
        if let lt = s.lastIndex(of: "<"), let gt = s[lt...].firstIndex(of: ">") {
            let addr = s[s.index(after: lt)..<gt].trimmingCharacters(in: .whitespaces).lowercased()
            var name = s[..<lt].trimmingCharacters(in: .whitespaces)
            name = name.trimmingCharacters(in: CharacterSet(charactersIn: "\"' "))
            return (name.isEmpty ? addr : name, addr)
        }
        let a = s.trimmingCharacters(in: CharacterSet(charactersIn: " <>\"")).lowercased()
        return (a, a)
    }

    // MARK: кодировки

    static func decode(_ d: Data, charset: String?) -> String {
        let cs = (charset ?? "utf-8").lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "\" "))
        if cs == "utf-8" || cs == "utf8" || cs == "us-ascii" || cs.isEmpty {
            return String(data: d, encoding: .utf8) ?? String(decoding: d, as: UTF8.self)
        }
        let cf = CFStringConvertIANACharSetNameToEncoding(cs as CFString)
        if cf != kCFStringEncodingInvalidId {
            let enc = String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(cf))
            if let s = String(data: d, encoding: enc) { return s }
        }
        return String(decoding: d, as: UTF8.self)
    }

    /// base64, терпит переносы строк, мусор и обрезанный хвост
    static func base64(_ d: Data) -> Data {
        var s = String(decoding: d, as: UTF8.self).filter { $0.isLetter && $0.isASCII || $0.isNumber && $0.isASCII || $0 == "+" || $0 == "/" }
        switch s.count % 4 {          // без «=» в конце: дописать; обрезанный хвост из одного знака — отбросить
        case 2: s += "=="
        case 3: s += "="
        case 1: s.removeLast()
        default: break
        }
        return Data(base64Encoded: s) ?? Data()
    }

    /// quoted-printable
    static func qp(_ d: Data) -> Data {
        let b = [UInt8](d)
        var out = [UInt8](); out.reserveCapacity(b.count)
        var i = 0
        func hex(_ c: UInt8) -> UInt8? {
            switch c { case 48...57: return c - 48; case 65...70: return c - 55; case 97...102: return c - 87; default: return nil }
        }
        while i < b.count {
            if b[i] == 61 {   // =
                if i + 2 < b.count, let h = hex(b[i + 1]), let l = hex(b[i + 2]) { out.append(h << 4 | l); i += 3; continue }
                if i + 1 < b.count, b[i + 1] == 10 { i += 2; continue }
                if i + 2 < b.count, b[i + 1] == 13, b[i + 2] == 10 { i += 3; continue }
                i += 1; continue
            }
            out.append(b[i]); i += 1
        }
        return Data(out)
    }

    // MARK: тело

    /// значение параметра заголовка: boundary="x"; charset=utf-8
    static func param(_ header: String, _ name: String) -> String? {
        let re = try! NSRegularExpression(pattern: "(?i)(?:^|;)\\s*" + name + "\\s*=\\s*(\"([^\"]*)\"|[^;\\s]+)")
        let ns = header as NSString
        guard let m = re.firstMatch(in: header, range: NSRange(location: 0, length: ns.length)) else { return nil }
        if m.range(at: 2).location != NSNotFound { return ns.substring(with: m.range(at: 2)) }
        return ns.substring(with: m.range(at: 1))
    }

    /// Текст письма: text/plain, иначе text/html без разметки. Вложения пропускаются.
    static func bodyText(headers h: [String: String], body: Data, depth: Int = 0) -> (plain: String?, html: String?) {
        let ct = (h["content-type"] ?? "text/plain").lowercased()
        let mime = ct.split(separator: ";").first.map { $0.trimmingCharacters(in: .whitespaces) } ?? "text/plain"
        if mime.hasPrefix("multipart/"), depth < 6, let bnd = param(h["content-type"] ?? "", "boundary") {
            var plain: String?, html: String?
            for part in parts(body, boundary: bnd) {
                let (ph, pb) = split(part)
                let hh = headers(ph)
                if let disp = hh["content-disposition"]?.lowercased(), disp.hasPrefix("attachment") { continue }
                let r = bodyText(headers: hh, body: pb, depth: depth + 1)
                if plain == nil { plain = r.plain }
                if html == nil { html = r.html }
                if plain != nil { break }
            }
            return (plain, html)
        }
        guard mime.hasPrefix("text/") else { return (nil, nil) }
        let te = (h["content-transfer-encoding"] ?? "").lowercased().trimmingCharacters(in: .whitespaces)
        let raw = te == "base64" ? base64(body) : te == "quoted-printable" ? qp(body) : body
        let text = decode(raw, charset: param(h["content-type"] ?? "", "charset"))
        return mime == "text/html" ? (nil, text) : (text, nil)
    }

    static func parts(_ body: Data, boundary: String) -> [Data] {
        // по байтам: части в 8bit-кодировках (windows-1251, koi8-r) не должны портиться до раскодирования
        let sep = Data(("--" + boundary).utf8)
        var cuts: [Range<Data.Index>] = []
        var from = body.startIndex
        while let r = body.range(of: sep, in: from..<body.endIndex) { cuts.append(r); from = r.upperBound }
        guard cuts.count >= 1 else { return [] }
        var out: [Data] = []
        for (i, c) in cuts.enumerated() {
            let end = i + 1 < cuts.count ? cuts[i + 1].lowerBound : body.endIndex
            var chunk = body[c.upperBound..<end]
            if chunk.starts(with: [45, 45]) { break }            // «--boundary--» — конец
            if chunk.starts(with: [13, 10]) { chunk = chunk.dropFirst(2) } else if chunk.starts(with: [10]) { chunk = chunk.dropFirst() }
            out.append(Data(chunk))
        }
        return out
    }

    /// HTML → читаемый текст (без style/script, теги → пробелы/переносы, сущности)
    static func htmlToText(_ s: String) -> String {
        var t = s.replacingOccurrences(of: #"(?is)<(style|script|head)[^>]*>.*?</\1>"#, with: " ", options: .regularExpression)
        t = t.replacingOccurrences(of: #"(?i)<(br|p|div|tr|li|h[1-6])[^>]*>"#, with: "\n", options: .regularExpression)
        t = t.replacingOccurrences(of: #"<[^>]+>"#, with: " ", options: .regularExpression)
        let ents = ["&nbsp;": " ", "&amp;": "&", "&lt;": "<", "&gt;": ">", "&quot;": "\"", "&#39;": "'", "&apos;": "'", "&zwnj;": "", "&#8203;": ""]
        for (k, v) in ents { t = t.replacingOccurrences(of: k, with: v) }
        t = t.replacingOccurrences(of: #"&#(\d+);"#, with: " ", options: .regularExpression)
        return t
    }

    static func tidy(_ s: String) -> String {
        var t = s.replacingOccurrences(of: "\r", with: "")
        t = t.replacingOccurrences(of: "[ \\t\u{00A0}\u{200B}\u{200C}]+", with: " ", options: .regularExpression)
        t = t.replacingOccurrences(of: #"\n\s*\n+"#, with: "\n\n", options: .regularExpression)
        return t.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    // MARK: письмо целиком

    static func parse(_ d: Data) -> ParsedMail {
        let (hd, bd) = split(d)
        let raw = headers(hd)
        var p = ParsedMail()
        p.headers = raw.mapValues { decodeWords($0) }
        (p.fromName, p.fromAddr) = address(raw["from"] ?? "")
        p.replyTo = raw["reply-to"].map { address($0).1 } ?? ""
        p.to = decodeWords(raw["to"] ?? "")
        p.subject = decodeWords(raw["subject"] ?? "")
        p.messageID = (raw["message-id"] ?? "").trimmingCharacters(in: .whitespaces)
        p.inReplyTo = (raw["in-reply-to"] ?? "").trimmingCharacters(in: .whitespaces)
        let b = bodyText(headers: raw, body: bd)
        let t = (b.plain?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false) ? b.plain! : htmlToText(b.html ?? "")
        p.text = String(tidy(t).prefix(20000))
        return p
    }
}
