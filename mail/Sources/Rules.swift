// Разбор без ИИ: правила человека → его отметки (учёба) → признаки рассылок, роботов, кодов, чеков.
// Перенесено по смыслу из mailcore.py «Помощника DStudio», без адресов и доменов владельца.
// Живые люди и ответы на ваши письма правилами в мусор не попадают никогда — их решает ИИ (или «возможно» без ИИ).
import Foundation

enum Verdict: String, Codable, CaseIterable { case important, maybe, noise }

/// Итог правил: verdict == nil — нужен ИИ; fallback — что ставить без ИИ
struct RuleResult {
    var verdict: Verdict?
    var layer: String          // my-rule | learned | rule | ai
    var reasonKey: String
    var reasonArg: String = ""
    var fallback: Verdict = .maybe
}

/// Правила человека: «всегда важно» / «никогда не важно» (адрес, @домен, слово из темы или имени)
struct UserRules: Codable, Equatable {
    var always: [String] = []
    var never: [String] = []

    static func hits(_ rule: String, _ m: ParsedMail) -> Bool {
        let r = rule.lowercased().trimmingCharacters(in: .whitespaces)
        guard !r.isEmpty else { return false }
        if r.range(of: #"^[\w.+-]+@[\w.-]+\.[a-z]{2,}$"#, options: .regularExpression) != nil { return m.fromAddr == r || m.replyTo == r }
        if r.hasPrefix("@") { let d = String(r.dropFirst()); return m.domain == d || m.domain.hasSuffix("." + d) }
        if !r.contains(" "), r.range(of: #"^[\w-]+(\.[\w-]+)+$"#, options: .regularExpression) != nil, r.split(separator: ".").last.map({ $0.count >= 2 && $0.allSatisfy(\.isLetter) }) == true {
            return m.domain == r || m.domain.hasSuffix("." + r)
        }
        if r.split(separator: " ").count <= 3 { return m.subject.lowercased().contains(r) || m.fromName.lowercased().contains(r) }
        return false   // длинная фраза — только подсказка для ИИ
    }
}

/// Отметки человека по отправителям: «важно» / «мусор»
struct SenderMarks: Codable, Equatable { var important = 0; var noise = 0 }

enum Rules {
    static let freeMail: Set<String> = ["gmail.com", "googlemail.com", "outlook.com", "hotmail.com", "live.com", "msn.com", "yahoo.com", "icloud.com",
        "me.com", "mac.com", "proton.me", "protonmail.com", "gmx.com", "gmx.de", "gmx.net", "web.de", "t-online.de", "aol.com", "zoho.com",
        "ukr.net", "i.ua", "meta.ua", "wp.pl", "o2.pl", "onet.pl", "interia.pl", "libero.it", "orange.fr", "laposte.net", "free.fr",
        "yandex.com", "mail.ru", "naver.com", "daum.net", "qq.com", "163.com", "126.com", "yahoo.co.jp", "seznam.cz", "mail.kz", "fastmail.com"]

    static let robotLocal = try! NSRegularExpression(pattern: #"(^|[._+-])(no-?reply|do-?not-?reply|donotreply|noreply|notifications?|notify|mailer(-daemon)?|bounces?|news(letter)?s?|digest|marketing|promo|alerts?|robot|automated|postmaster|updates?|receipts?|orders?|invoices?)([._+-]|$)"#, options: .caseInsensitive)
    static let sharedLocal = try! NSRegularExpression(pattern: #"^(info|support|hello|team|account|accounts|security|service|mail|office|sales|contact|admin|billing|help)$"#, options: .caseInsensitive)

    /// темы, где почти всегда что-то нужно сделать (на многих языках) — на ИИ даже из рассылки
    static let importantSubject = try! NSRegularExpression(pattern:
        #"domain|expir|renew|payment|invoice|overdue|failed|declined|rejected|suspend|blocked|locked|deadline|urgent|contract|interview|offer|"# +
        #"домен|истека|закінчу|продл|оплат|сч[её]т|рахун|не пройш|отклон|відхил|заблок|блокув|налог|податк|штраф|долг|борг|договор|договір|срочно|терміново|"# +   // i18n-ignore
        #"faktur|płatnoś|umow|pilne|zahlung|rechnung|frist|dringend|vertrag|gesperrt|fattura|pagamento|scadenz|urgente|factura|pago|vencim|"# +
        #"facture|paiement|échéance|expire|fatura|ödeme|acil|betaling|verloopt|tagihan|pembayaran|hóa đơn|thanh toán|請求|支払|期限|결제|청구|만료|付款|账单|到期"#,
        options: .caseInsensitive)

    /// коды, подтверждения, входы, «добро пожаловать» — мусор даже от важных отправителей
    static let otp = try! NSRegularExpression(pattern:
        #"verification code|verify your (e-?mail|account)|confirm your (e-?mail|account|address|registration)|one[- ]time (code|password)|\botp\b|security code|login code|sign[- ]in code|your code|magic link|"# +
        #"код подтвержд|код підтвердж|код для вход|ваш код|kod weryfikac|bestätigungscode|codice di verifica|código de verificación|code de vérification|doğrulama kodu|verificatiecode|kode verifikasi|mã xác minh|認証コード|인증 코드|验证码|"# +   // i18n-ignore
        #"reset your password|password reset|сброс пароля|скидання пароля|welcome to|добро пожаловать|ласкаво просимо|^\s*\d{4,8}\s+(is|—|-|–)\s"#,   // i18n-ignore
        options: .caseInsensitive)

    static let receipt = try! NSRegularExpression(pattern:
        #"receipt|your order|order confirm|shipped|delivered|payment received|subscription renewed|квитанц|\bчек\b|ваш заказ|ваше замовлення|отправлен|відправлено|доставлен|"# +   // i18n-ignore
        #"zamówieni|bestellung|ordine|pedido|commande|sipariş|bestelling|pesanan|đơn hàng|注文|주문|订单"#,
        options: .caseInsensitive)

    static func has(_ re: NSRegularExpression, _ s: String) -> Bool {
        re.firstMatch(in: s, range: NSRange(location: 0, length: (s as NSString).length)) != nil
    }

    static func isBulk(_ m: ParsedMail) -> Bool {
        let h = m.headers
        if h["list-unsubscribe"] != nil || h["list-id"] != nil || h["list-unsubscribe-post"] != nil { return true }
        if ["bulk", "list", "junk"].contains((h["precedence"] ?? "").lowercased()) { return true }
        if let a = h["auto-submitted"]?.lowercased(), !a.isEmpty, a != "no" { return true }
        return h["x-campaign"] != nil || h["x-mailchimp-campaign"] != nil || h["x-sg-eid"] != nil || h["x-mc-user"] != nil
    }

    static func local(_ m: ParsedMail) -> String { m.fromAddr.split(separator: "@").first.map(String.init) ?? "" }
    static func isRobot(_ m: ParsedMail) -> Bool { has(robotLocal, local(m)) }

    /// Пишет живой человек: не рассылка, не робот, не общий ящик компании; бесплатная почта или имя из 1–4 слов
    static func isPerson(_ m: ParsedMail) -> Bool {
        if isBulk(m) || isRobot(m) || has(sharedLocal, local(m)) { return false }
        if freeMail.contains(m.domain) { return true }
        let name = m.fromName
        let words = name.split(whereSeparator: \.isWhitespace)
        let brand = name.lowercased().filter { $0.isLetter || $0.isNumber } == (m.domain.split(separator: ".").first ?? "").replacingOccurrences(of: "-", with: "")
        let looksName = !brand && (1...4).contains(words.count) && name.range(of: #"\d|team|support|info|shop|store|news|bot|service"#, options: [.regularExpression, .caseInsensitive]) == nil
        return looksName && name != m.fromAddr
    }

    /// Шаг 1: правила. `me` — адрес почтового ящика (письма от себя), `replyToMe` — ответ на ваше письмо.
    static func classify(_ m: ParsedMail, rules: UserRules, marks: [String: SenderMarks], me: String, replyToMe: Bool) -> RuleResult {
        for r in rules.never where UserRules.hits(r, m) { return RuleResult(verdict: .noise, layer: "my-rule", reasonKey: "why.myrule", reasonArg: r) }
        for r in rules.always where UserRules.hits(r, m) { return RuleResult(verdict: .important, layer: "my-rule", reasonKey: "why.myrule", reasonArg: r) }
        if let s = marks[m.fromAddr] {
            if s.important > 0 && s.important >= s.noise { return RuleResult(verdict: .important, layer: "learned", reasonKey: "why.learned.imp") }
            if s.noise >= 2 && s.important == 0 { return RuleResult(verdict: .noise, layer: "learned", reasonKey: "why.learned.noise") }
        }
        if !me.isEmpty && m.fromAddr == me.lowercased() { return RuleResult(verdict: .maybe, layer: "rule", reasonKey: "why.self") }
        if replyToMe { return RuleResult(verdict: nil, layer: "ai", reasonKey: "why.reply", fallback: .important) }
        if isPerson(m) { return RuleResult(verdict: nil, layer: "ai", reasonKey: "why.person", fallback: .maybe) }
        let subj = m.subject
        if has(otp, subj) || has(otp, String(m.text.prefix(300))) { return RuleResult(verdict: .noise, layer: "rule", reasonKey: "why.otp") }
        if has(importantSubject, subj) { return RuleResult(verdict: nil, layer: "ai", reasonKey: "why.subject", fallback: .maybe) }
        if has(receipt, subj) { return RuleResult(verdict: .noise, layer: "rule", reasonKey: "why.receipt") }
        if isBulk(m) { return RuleResult(verdict: .noise, layer: "rule", reasonKey: "why.bulk") }
        if isRobot(m) { return RuleResult(verdict: .noise, layer: "rule", reasonKey: "why.robot") }
        return RuleResult(verdict: nil, layer: "ai", reasonKey: "why.unknown", fallback: .maybe)
    }
}
