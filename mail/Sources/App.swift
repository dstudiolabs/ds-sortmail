// «DS SortMail» — программа строки меню: сама разбирает входящие на «важное / возможно / мусор»,
// «прочитано» и «в Корзину» одним нажатием. Почта — по IMAP с паролем приложения, ИИ — ключ человека.
// Логика скопирована из модуля «Почта» Помощника DStudio (mailcore.py, MailModule/MailWindow) и переписана
// для любого человека: без наших серверов, OAuth-клиентов, ключей и адресов владельца.
import AppKit
import SwiftUI

let SYMBOL = "tray.full.fill"
let TAGLINE = "app.tagline"
let FEED = "https://dstudio.com.ua/soft/ds-sortmail/latest.json"   // запасной; основной — GitHub (DSUpdateFeeds из build.sh)   // i18n-ignore

@main
final class AppDelegate: NSObject, NSApplicationDelegate, KitMenuBarOwner {
    var menuBar: MenuBarController?

    static func main() {
        let app = NSApplication.shared
        if MainActor.assumeIsolated({ kitHandleCLI(symbol: SYMBOL, name: Bundle.main.infoDictionary?["CFBundleDisplayName"] as? String ?? L("app.name"), tagline: TAGLINE) }) { return }
        let d = AppDelegate()
        app.delegate = d
        app.run()
    }

    func applicationDidFinishLaunching(_ n: Notification) {
        var cfg = KitConfig(tagline: TAGLINE, symbol: SYMBOL, updateFeed: FEED)
        cfg.features = [("tray.and.arrow.down.fill", "feat.sort"),
                        ("hand.tap.fill", "feat.actions"),
                        ("lock.shield.fill", "feat.private")]
        cfg.generalPane = { AnyView(MailGeneral()) }
        cfg.extraPanes = [
            SettingsPane(id: "account", title: "pane.account", symbol: "at") { AnyView(AccountPane()) },
            SettingsPane(id: "ai", title: "pane.ai", symbol: "sparkles") { AnyView(AIPane()) },
            SettingsPane(id: "rules", title: "pane.rules", symbol: "list.bullet.rectangle") { AnyView(RulesPane()) },
        ]
        cfg.onboardingFinish = { AnyView(OnboardingFinish()) }
        cfg.onUninstall = { KeyStore.removeAll("imap"); KeyStore.removeAll("ai"); return true }
        cfg.stateDump = { MainActor.assumeIsolated { AppDelegate.stateDump() } }
        Kit.start(cfg)

        let store = MailStore.shared
        menuBar = MenuBarController(icon: LogoArt.menuIcon(), tooltip: Kit.shared.name) { MailPanel() }
        updateIcon()
        installHooks()
        store.reschedule()
        if !Kit.shared.isTest && store.isConfigured { store.sync() }
    }

    func applicationWillTerminate(_ n: Notification) {
        if Kit.shared.isTest { KeyStore.removeAll("imap"); KeyStore.removeAll("ai") }   // тестовые записи не оставляем   // i18n-ignore
    }

    /// значок строки меню: есть непрочитанные важные — значок с точкой
    func updateIcon() {
        let n = MailStore.shared.unreadImportant
        menuBar?.setIcon(n > 0 ? LogoArt.menuIcon(symbol: "envelope.badge.fill") : LogoArt.menuIcon(),
                         tooltip: n > 0 ? L("menu.tip.important", "\(n)") : Kit.shared.name)
    }

    func showMail(_ tab: MailTab? = nil) {
        if let t = tab { MailStore.shared.tab = t }
        menuBar?.hide()
        Kit.shared.window("mail", title: L("win.mail", Kit.shared.name), size: NSSize(width: 900, height: 620), resizable: true) { MailWindowView() }
    }

    static func stateDump() -> [String: Any] {
        let s = MailStore.shared
        return ["mail": [
            "provider": s.providerID, "email": s.email, "host": s.effectiveHost, "port": Int(s.effectivePort),
            "connected": s.connected, "configured": s.isConfigured, "hasPassword": s.password != nil,
            "aiProvider": s.aiProvider, "aiOn": s.aiOn, "hasKey": s.aiKey != nil, "aiReady": s.aiReady, "aiUsed": s.file.aiUsed,
            "syncing": s.syncing, "lastError": s.lastError ?? "", "lastAIError": s.lastAIError ?? "", "lastNew": s.lastNew,
            "lastSync": s.lastSync?.timeIntervalSince1970 ?? 0, "interval": s.interval, "autoTrash": s.autoTrash, "days": s.days,
            "counts": ["important": s.count(.important), "maybe": s.count(.maybe), "noise": s.count(.noise), "trashed": s.count(.trashed)],
            "unreadImportant": s.unreadImportant, "tab": s.tab.rawValue, "toast": s.toast?.text ?? "",
            "rules": ["always": s.rules.always, "never": s.rules.never],
            "marks": s.file.marks.mapValues { ["important": $0.important, "noise": $0.noise] },
            "items": s.items.sorted { $0.uid < $1.uid }.map { ["uid": Int($0.uid), "from": $0.fromAddr, "subject": $0.subject, "verdict": $0.verdict.rawValue,
                                                                "layer": $0.layer, "reason": $0.reasonText, "seen": $0.seen, "trashed": $0.trashed,
                                                                "auto": $0.autoTrashed, "id": $0.id] as [String: Any] },
        ] as [String: Any]]
    }

    // MARK: тестовые хуки программы (работают только при DSKIT_TEST=1 — основа слушает хуки лишь в режиме проверки)

    private func installHooks() {
        let h = Kit.shared.hooks, s = MailStore.shared
        h.on("selftest") { args in SelfTest.run(out: args.first ?? NSTemporaryDirectory() + "sortmail-selftest.json") }
        h.on("demo") { _ in s.fillDemo(); self.updateIcon() }
        h.on("mail") { args in self.showMail(args.first.flatMap(MailTab.init(rawValue:))) }
        h.on("sync") { _ in s.sync() }
        // account <provider> <email> <password> [host] [port] [user] — подставной ящик (пароль — в тестовую службу Связки ключей)
        h.on("account") { args in
            guard args.count >= 3 else { return }
            s.providerID = args[0]
            if args.count >= 4 { s.host = args[3] }
            if args.count >= 5, let p = Int(args[4]) { s.port = p }
            if args.count >= 6 { s.username = args[5] }
            s.connect(email: args[1], password: args[2]) { err in s.lastError = err }
        }
        h.on("disconnect") { _ in s.disconnect(); self.updateIcon() }
        // act <read|trash|restore|important|maybe|noise> <uid>
        h.on("act") { args in
            guard args.count >= 2, let uid = UInt32(args[1]), let it = s.items.first(where: { $0.uid == uid }) else { return }
            switch args[0] {
            case "read": s.markRead(it.id)
            case "trash": s.trash(it.id)
            case "restore": s.restore(it.id)
            default: if let v = Verdict(rawValue: args[0]) { s.mark(it.id, v) }
            }
        }
        // set <ключ> <значение>
        h.on("set") { args in
            guard args.count >= 2 else { return }
            let v = args[1]
            switch args[0] {
            case "provider": s.providerID = v
            case "email": s.email = v
            case "interval": s.interval = Int(v) ?? 15
            case "autotrash": s.autoTrash = v == "1"
            case "days": s.days = Int(v) ?? 7
            case "aion": s.aiOn = v == "1"
            case "aiprovider": s.aiProvider = v
            case "aikey": if args.count >= 3 { _ = KeyStore.set("ai", v, args[2]); s.keyRev += 1 }
            case "nokey": KeyStore.removeAll("ai"); s.keyRev += 1
            case "always": s.rules.always = v == "-" ? [] : args.dropFirst().joined(separator: " ").components(separatedBy: "|"); s.saveRules()
            case "never": s.rules.never = v == "-" ? [] : args.dropFirst().joined(separator: " ").components(separatedBy: "|"); s.saveRules()
            case "toast": s.toast = v == "-" ? nil : MailToast(text: L("toast.trashed"), undoID: s.items.first?.id)
            default: break
            }
        }
    }
}
