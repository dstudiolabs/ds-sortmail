// Интерфейс DS SortMail: панель строки меню, окно «Почта» (вкладки важное / возможно / мусор / убрано),
// разделы настроек «Почта», «ИИ», «Правила», «Основное», последний шаг мастера.
import AppKit
import SwiftUI

// MARK: общие куски

extension Verdict {
    var symbol: String { switch self { case .important: return "star.fill"; case .maybe: return "questionmark.circle.fill"; case .noise: return "trash.fill" } }
    var color: Color { switch self { case .important: return DS.accentInk; case .maybe: return DS.blue; case .noise: return DS.dim } }
    var title: String { let k = "v." + rawValue; return L(k) }
}

extension MailTab {
    var symbol: String { switch self { case .important: return "star.fill"; case .maybe: return "questionmark.circle"; case .noise: return "trash"; case .trashed: return "archivebox" } }
    var title: String { let k = "tab." + rawValue; return L(k) }
}

func fmtWhen(_ d: Date) -> String {
    let loc = currentLanguage.locale
    if Calendar.current.isDateInToday(d) { return d.formatted(Date.FormatStyle(date: .omitted, time: .shortened).locale(loc)) }
    return d.formatted(Date.FormatStyle().day().month(.abbreviated).locale(loc))
}

/// Кнопка-действие в строке письма: значок + короткая подпись
struct RowAction: View {
    var title: String
    var symbol: String
    var tint: Color = DS.text
    var action: () -> Void
    @State private var hover = false
    var body: some View {
        Button(action: action) {
            HStack(spacing: 5) {
                Image(systemName: symbol).font(.system(size: 11, weight: .semibold))
                Text(title).font(.system(size: 12, weight: .medium)).lineLimit(1)
            }
            .fixedSize()
            .foregroundStyle(tint)
            .padding(.horizontal, 9).frame(minHeight: 26)
            .background(RoundedRectangle(cornerRadius: 7).fill(DS.text.opacity(hover ? 0.10 : 0.05)))
            .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(DS.line, lineWidth: 1))
            .contentShape(Rectangle())
            .animation(.easeOut(duration: 0.15), value: hover)
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
        .help(title)
    }
}

/// Состояние проверки: цветной значок
struct SyncPill: View {
    @ObservedObject var s = MailStore.shared
    var body: some View {
        if s.syncing {
            StatusPill(text: s.progress.total > 0 ? L("st.syncing.n", "\(s.progress.done)", "\(s.progress.total)") : L("st.syncing"), symbol: "arrow.triangle.2.circlepath", kind: .info)
        } else if s.lastError != nil {
            StatusPill(text: L("st.error"), symbol: "exclamationmark.triangle.fill", kind: .bad)
        } else if let d = s.lastSync {
            StatusPill(text: L("st.checked", fmtWhen(d)), symbol: "checkmark", kind: .ok)
        } else {
            StatusPill(text: L("st.never"), symbol: "clock", kind: .neutral)
        }
    }
}

// MARK: панель строки меню

struct MailPanel: View {
    @EnvironmentObject var kit: Kit
    @ObservedObject var s = MailStore.shared
    var app: AppDelegate? { NSApp.delegate as? AppDelegate }
    var body: some View {
        VStack(spacing: 10) {
            if !s.isConfigured {
                VStack(spacing: 6) {
                    Image(systemName: "tray.and.arrow.down").font(.system(size: 24, weight: .semibold)).foregroundStyle(DS.accentInk)
                    Text(L("panel.connect.title")).font(.system(size: 14, weight: .semibold))
                    Text(L("panel.connect.text")).font(DS.small).foregroundStyle(DS.dim).multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
                }.padding(.vertical, 6)
                PanelActionButton(title: L("panel.connect"), subtitle: L("panel.connect.sub"), symbol: "at") { app?.menuBar?.hide(); kit.showSettings("account") }
            } else {
                HStack(spacing: 8) {
                    tile(.important); tile(.maybe); tile(.noise)
                }
                HStack { SyncPill(); Spacer(); if !s.aiReady { StatusPill(text: L("panel.rules"), symbol: "list.bullet", kind: .neutral) } }
                if let e = s.lastError { Notice(text: e, symbol: "exclamationmark.triangle.fill", color: DS.red) }
                PanelActionButton(title: L("panel.open"), subtitle: s.unreadImportant > 0 ? L("panel.open.unread", "\(s.unreadImportant)") : L("panel.open.sub"), symbol: "tray.full.fill") { app?.showMail() }
                PanelActionButton(title: s.syncing ? L("st.syncing") : L("panel.check"), subtitle: s.interval > 0 ? L("panel.check.auto", "\(s.interval)") : L("panel.check.manual"),
                                  symbol: "arrow.triangle.2.circlepath", prominent: false) { s.sync() }
                    .disabled(s.syncing)
            }
        }
    }
    func tile(_ t: MailTab) -> some View {
        Button { app?.showMail(t) } label: {
            VStack(spacing: 3) {
                Text("\(s.count(t))").font(.system(size: 22, weight: .bold, design: .rounded)).foregroundStyle(t == .important ? DS.accentInk : DS.text).monospacedDigit()
                HStack(spacing: 4) {
                    Image(systemName: t.symbol).font(.system(size: 10, weight: .semibold))
                    Text(t.title).font(.system(size: 11, weight: .medium)).lineLimit(1).minimumScaleFactor(0.8)
                }.foregroundStyle(DS.dim)
            }
            .frame(maxWidth: .infinity).padding(.vertical, 10)
            .background(RoundedRectangle(cornerRadius: DS.r).fill(DS.card))
            .overlay(RoundedRectangle(cornerRadius: DS.r).strokeBorder(t == .important && s.count(t) > 0 ? DS.accentInk.opacity(0.6) : DS.line, lineWidth: 1))
            .contentShape(Rectangle())
        }.buttonStyle(.plain)
    }
}

// MARK: окно «Почта»

struct MailWindowView: View {
    @EnvironmentObject var kit: Kit
    @ObservedObject var s = MailStore.shared
    var body: some View {
        VStack(spacing: 0) {
            header.padding(.horizontal, 24).padding(.top, 34).padding(.bottom, 14)
            if !s.isConfigured {
                notConnected
            } else {
                VStack(alignment: .leading, spacing: 10) {
                    if let e = s.lastError { Notice(text: e, symbol: "exclamationmark.triangle.fill", color: DS.red) }
                    if !s.aiReady {
                        HStack(spacing: 10) {
                            Notice(text: s.aiKey == nil ? L("win.noai") : L("win.aioff"), symbol: "sparkles", color: DS.blue)
                            SecondaryButton(title: L("win.noai.add"), symbol: "key.fill") { kit.showSettings("ai") }
                        }
                    } else if let e = s.lastAIError {
                        Notice(text: L("win.aierror", e), symbol: "sparkles", color: DS.orange)
                    }
                    ChoiceButtons(options: MailTab.allCases.map { ($0, $0.title + "  " + "\(s.count($0))", $0.symbol) }, selection: $s.tab)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .padding(.horizontal, 24).padding(.bottom, 10)
                Rectangle().fill(DS.line).frame(height: 1)
                list
            }
        }
        .overlay(alignment: .bottom) { toastView }
        .animation(.easeOut(duration: 0.2), value: s.toast)
    }

    var header: some View {
        HStack(alignment: .center, spacing: 14) {
            AppBadge(symbol: SYMBOL, size: 40)
            VStack(alignment: .leading, spacing: 3) {
                Text(L("win.title")).font(DS.title(21))
                HStack(spacing: 8) {
                    if s.isConfigured { Text(s.email).font(DS.small).foregroundStyle(DS.dim).lineLimit(1) }
                    SyncPill()
                }
            }
            Spacer()
            if s.isConfigured {
                PrimaryButton(title: s.syncing ? L("st.syncing") : L("panel.check"), symbol: "arrow.triangle.2.circlepath", busy: s.syncing) { s.sync() }
            }
        }
    }

    var notConnected: some View {
        VStack(spacing: 12) {
            Spacer()
            Image(systemName: "tray.and.arrow.down").font(.system(size: 40, weight: .semibold)).foregroundStyle(DS.accentInk)
            Text(L("win.connect.title")).font(DS.title(20))
            Text(L("win.connect.text")).font(DS.body).foregroundStyle(DS.dim).multilineTextAlignment(.center).frame(maxWidth: 440).fixedSize(horizontal: false, vertical: true)
            PrimaryButton(title: L("panel.connect"), symbol: "at") { kit.showSettings("account") }.padding(.top, 6)
            Spacer()
        }.frame(maxWidth: .infinity)
    }

    var emptyKey: String { "empty." + s.tab.rawValue }

    var list: some View {
        let items = s.list(s.tab)
        return Group {
            if items.isEmpty {
                VStack(spacing: 10) {
                    Spacer()
                    Image(systemName: s.tab == .important ? "checkmark.seal" : s.tab.symbol).font(.system(size: 30, weight: .semibold)).foregroundStyle(DS.faint)
                    Text(L(emptyKey)).font(.system(size: 14, weight: .semibold))
                    Text(L(emptyKey + ".text")).font(DS.small).foregroundStyle(DS.dim).multilineTextAlignment(.center).frame(maxWidth: 380)
                    Spacer()
                }.frame(maxWidth: .infinity)
            } else {
                ScrollView {
                    LazyVStack(spacing: 8) {
                        ForEach(items) { MailRow(item: $0) }
                    }
                    .padding(.horizontal, 24).padding(.vertical, 14).padding(.bottom, 40)
                }
            }
        }
    }

    @ViewBuilder var toastView: some View {
        if let t = s.toast {
            HStack(spacing: 12) {
                Image(systemName: "checkmark.circle.fill").foregroundStyle(DS.accentInk)
                Text(t.text).font(.system(size: 13, weight: .medium)).lineLimit(2)
                if let u = t.undoID { LinkText(title: L("toast.undo"), symbol: "arrow.uturn.backward") { s.restore(u) } }
                Button { s.toast = nil } label: { Image(systemName: "xmark").font(.system(size: 11, weight: .bold)).foregroundStyle(DS.dim) }.buttonStyle(.plain)
            }
            .padding(.horizontal, 16).padding(.vertical, 10)
            .background(Capsule().fill(DS.panel).shadow(color: .black.opacity(0.18), radius: 10, y: 3))
            .overlay(Capsule().strokeBorder(DS.line, lineWidth: 1))
            .padding(.bottom, 16)
            .transition(.move(edge: .bottom).combined(with: .opacity))
            .task(id: t.id) { try? await Task.sleep(nanoseconds: 7_000_000_000); if s.toast?.id == t.id { s.toast = nil } }
        }
    }
}

struct MailRow: View {
    let item: MailItem
    @ObservedObject var s = MailStore.shared
    @State private var hover = false
    var busy: Bool { s.busyIDs.contains(item.id) }
    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            IconTile(symbol: item.trashed ? "archivebox.fill" : item.verdict.symbol, size: 32, color: item.trashed ? DS.dim : item.verdict.color)
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 8) {
                    if !item.seen && !item.trashed { Circle().fill(DS.accentInk).frame(width: 7, height: 7) }
                    Text(item.fromName).font(.system(size: 13, weight: item.seen ? .medium : .bold)).lineLimit(1)
                    Text(item.fromAddr).font(DS.caption).foregroundStyle(DS.faint).lineLimit(1).truncationMode(.middle)
                    Spacer(minLength: 8)
                    Text(fmtWhen(item.date)).font(DS.caption).foregroundStyle(DS.faint).fixedSize()
                }
                Text(item.subject.isEmpty ? L("row.nosubject") : item.subject).font(.system(size: 13, weight: item.seen ? .regular : .semibold)).lineLimit(1)
                if !item.summary.isEmpty {
                    Text(item.summary).font(DS.small).foregroundStyle(DS.text.opacity(0.8)).lineLimit(2).fixedSize(horizontal: false, vertical: true)
                } else if !item.snippet.isEmpty {
                    Text(item.snippet).font(DS.small).foregroundStyle(DS.dim).lineLimit(1)
                }
                HStack(spacing: 6) {
                    Image(systemName: item.layer == "ai" ? "sparkles" : item.layer == "me" ? "person.fill" : "list.bullet").font(.system(size: 10, weight: .semibold))
                    Text(item.autoTrashed ? L("row.autotrashed", item.reasonText) : item.reasonText).font(DS.caption).lineLimit(1)
                }.foregroundStyle(item.layer == "ai" ? DS.accentInk : DS.dim)
                actions.padding(.top, 4)
            }
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: DS.r).fill(hover ? DS.cardHover : DS.card))
        .overlay(RoundedRectangle(cornerRadius: DS.r).strokeBorder(DS.line, lineWidth: 1))
        .opacity(busy ? 0.6 : 1)
        .onHover { hover = $0 }
        .animation(.easeOut(duration: 0.15), value: hover)
    }

    func actKey(_ v: Verdict) -> String { "act.to." + v.rawValue }

    @ViewBuilder var actions: some View {
        HStack(spacing: 6) {
            if busy { ProgressView().controlSize(.small); Text(L("row.busy")).font(DS.caption).foregroundStyle(DS.dim) }
            else if item.trashed {
                RowAction(title: L("act.restore"), symbol: "arrow.uturn.backward") { s.restore(item.id) }
            } else {
                if !item.seen { RowAction(title: L("act.read"), symbol: "envelope.open") { s.markRead(item.id) } }
                RowAction(title: L("act.trash"), symbol: "trash", tint: DS.red) { s.trash(item.id) }
                Spacer(minLength: 8)
                Text(L("act.moveto")).font(DS.caption).foregroundStyle(DS.faint).fixedSize()
                ForEach(Verdict.allCases.filter { $0 != item.verdict }, id: \.self) { v in
                    RowAction(title: L(actKey(v)), symbol: v.symbol, tint: v == .important ? DS.accentInk : DS.dim) { s.mark(item.id, v) }
                }
            }
        }
    }
}

// MARK: настройки — «Основное»

struct MailGeneral: View {
    @ObservedObject var s = MailStore.shared
    var body: some View {
        SettingsGroup(L("gen.group")) {
            SettingsRow("clock.arrow.circlepath", L("gen.interval"), detail: L("gen.interval.detail")) {
                ChoiceButtons(options: [(5, L("gen.min", "5"), ""), (15, L("gen.min", "15"), ""), (60, L("gen.hour"), ""), (0, L("gen.manual"), "")], selection: $s.interval)
            }
            SettingsRow("calendar", L("gen.days"), detail: L("gen.days.detail")) {
                ChoiceButtons(options: [(1, L("gen.day1"), ""), (3, L("gen.days.n", "3"), ""), (7, L("gen.days.n", "7"), ""), (30, L("gen.days.n", "30"), "")], selection: $s.days)
            }
            SettingsRow("trash", L("gen.autotrash"), detail: L("gen.autotrash.detail")) { KitToggle(isOn: $s.autoTrash) }
            SettingsRow("bell.badge", L("gen.notify"), detail: L("gen.notify.detail"), divider: false) { KitToggle(isOn: $s.notifyImportant) }
        }
    }
}

// MARK: настройки — «Почта» (ящик)

struct AccountPane: View {
    @EnvironmentObject var kit: Kit
    @ObservedObject var s = MailStore.shared
    @State private var emailInput = ""
    @State private var passInput = ""
    @State private var busy = false
    @State private var result: (ok: Bool, text: String)?
    @State private var editing = false

    var body: some View {
        VStack(alignment: .leading, spacing: DS.s5) {
            PaneHeader(title: L("pane.account"), subtitle: L("acc.subtitle"))
            if s.isConfigured && !editing { connectedCard } else { form }
            Notice(text: L("acc.privacy"), symbol: "lock.shield.fill", color: DS.blue)
        }
        .onAppear { emailInput = s.email; _ = s.keyRev }
    }

    var connectedCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                IconTile(symbol: s.provider.symbol, size: 40)
                VStack(alignment: .leading, spacing: 3) {
                    Text(s.email).font(.system(size: 15, weight: .semibold))
                    Text("\(s.provider.name) · \(s.effectiveHost):\(s.effectivePort)").font(DS.small).foregroundStyle(DS.dim)
                }
                Spacer()
                StatusPill(text: L("acc.connected"), symbol: "checkmark", kind: .ok)
            }
            HStack(spacing: 8) {
                SecondaryButton(title: L("acc.change"), symbol: "pencil") { editing = true; emailInput = s.email; passInput = ""; result = nil }
                Spacer()
                SecondaryButton(title: L("acc.disconnect"), symbol: "xmark.circle", destructive: true) { confirmDisconnect() }
            }
        }
        .card(padding: 16)
    }

    var form: some View {
        VStack(alignment: .leading, spacing: DS.s4) {
            step(1, L("acc.step.provider")) {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), spacing: 8)], spacing: 8) {
                    ForEach(Provider.all) { p in providerCard(p) }
                }
            }
            step(2, L("acc.step.password")) {
                VStack(alignment: .leading, spacing: 8) {
                    Text(L(s.provider.stepsKey)).font(DS.small).foregroundStyle(DS.text.opacity(0.85)).fixedSize(horizontal: false, vertical: true)
                    if let u = s.provider.passwordURL {
                        LinkText(title: L("acc.openpage", s.provider.name), symbol: "arrow.up.right") { if !kit.isTest { NSWorkspace.shared.open(URL(string: u)!) } }
                    }
                    if let n = s.provider.noteKey { Notice(text: L(n), symbol: "exclamationmark.triangle.fill", color: DS.orange) }
                }
            }
            step(3, L("acc.step.enter")) {
                VStack(alignment: .leading, spacing: 10) {
                    field(L("acc.email")) {
                        TextField("name@example.com", text: $emailInput).textFieldStyle(.roundedBorder)
                            .onChange(of: emailInput) { _, v in if let g = Provider.guess(v), g != s.providerID, s.providerID != "other" { s.providerID = g } }
                    }
                    field(L("acc.apppass")) {
                        SecureField(L("acc.apppass.ph"), text: $passInput).textFieldStyle(.roundedBorder).font(.system(size: 13, design: .monospaced))
                    }
                    if s.providerID == "other" {
                        HStack(spacing: 10) {
                            field(L("acc.server")) { TextField("imap.example.com", text: $s.host).textFieldStyle(.roundedBorder) }
                            field(L("acc.port")) { TextField("993", value: $s.port, format: .number.grouping(.never)).textFieldStyle(.roundedBorder).frame(width: 80) }
                        }
                        field(L("acc.user")) { TextField(L("acc.user.ph"), text: $s.username).textFieldStyle(.roundedBorder) }
                    }
                    HStack(spacing: 10) {
                        PrimaryButton(title: busy ? L("acc.checking") : L("acc.connect"), symbol: "checkmark.shield", busy: busy) { connect() }
                            .disabled(!valid)
                        if editing { SecondaryButton(title: L("common.cancel")) { editing = false; result = nil } }
                        Spacer()
                        if !valid { Text(L("acc.fill")).font(DS.caption).foregroundStyle(DS.faint) }
                    }
                    if let r = result { Notice(text: r.text, symbol: r.ok ? "checkmark.seal.fill" : "exclamationmark.triangle.fill", color: r.ok ? DS.green : DS.red) }
                }
            }
        }
    }

    var valid: Bool {
        let e = emailInput.trimmingCharacters(in: .whitespaces)
        let okEmail = e.range(of: #"^[^@\s]+@[^@\s]+\.[^@\s]+$"#, options: .regularExpression) != nil
        let okHost = s.providerID != "other" || (!s.host.trimmingCharacters(in: .whitespaces).isEmpty && (1...65535).contains(s.port))
        return okEmail && passInput.trimmingCharacters(in: .whitespaces).count >= 4 && okHost
    }

    func providerCard(_ p: Provider) -> some View {
        let on = s.providerID == p.id
        return Button { withAnimation(.easeOut(duration: 0.15)) { s.providerID = p.id; result = nil } } label: {
            HStack(spacing: 10) {
                Image(systemName: p.symbol).font(.system(size: 15, weight: .semibold)).foregroundStyle(on ? DS.accentInk : DS.dim).frame(width: 22)
                Text(p.name).font(.system(size: 13, weight: on ? .bold : .medium)).lineLimit(1).minimumScaleFactor(0.75)
                Spacer(minLength: 0)
                if on { Image(systemName: "checkmark.circle.fill").foregroundStyle(DS.accentInk) }
            }
            .padding(.horizontal, 12).frame(minHeight: 40)
            .background(RoundedRectangle(cornerRadius: DS.rSmall).fill(on ? DS.accentSoft : DS.card))
            .overlay(RoundedRectangle(cornerRadius: DS.rSmall).strokeBorder(on ? DS.accentInk : DS.line, lineWidth: on ? 1.5 : 1))
            .contentShape(Rectangle())
        }.buttonStyle(.plain)
    }

    func step<C: View>(_ n: Int, _ title: String, @ViewBuilder _ c: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Text("\(n)").font(.system(size: 12, weight: .bold)).foregroundStyle(DS.onAccent).frame(width: 22, height: 22).background(Circle().fill(DS.accent))
                Text(title).font(.system(size: 14, weight: .semibold))
            }
            c().padding(.leading, 30)
        }
    }

    func field<C: View>(_ title: String, @ViewBuilder _ c: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(DS.caption).foregroundStyle(DS.dim)
            c()
        }
    }

    func connect() {
        busy = true; result = nil
        s.connect(email: emailInput, password: passInput) { err in
            busy = false
            if let e = err { result = (false, e) } else { result = (true, L("acc.ok")); passInput = ""; editing = false }
        }
    }

    func confirmDisconnect() {
        if kit.isTest { s.disconnect(); return }
        let a = NSAlert()
        a.messageText = L("acc.disconnect.ask")
        a.informativeText = L("acc.disconnect.text")
        a.addButton(withTitle: L("acc.disconnect")); a.addButton(withTitle: L("common.cancel"))
        a.buttons.first?.hasDestructiveAction = true
        if a.runModal() == .alertFirstButtonReturn { s.disconnect(); (NSApp.delegate as? AppDelegate)?.updateIcon() }
    }
}

// MARK: настройки — «ИИ»

struct AIPane: View {
    @EnvironmentObject var kit: Kit
    @ObservedObject var s = MailStore.shared
    @State private var keyInput = ""
    @State private var checking = false
    @State private var checkResult: (ok: Bool, text: String)?
    var hasKey: Bool { _ = s.keyRev; return s.aiKey != nil }

    var body: some View {
        VStack(alignment: .leading, spacing: DS.s5) {
            PaneHeader(title: L("pane.ai"), subtitle: L("ai.subtitle"))
            HStack(spacing: 12) {
                IconTile(symbol: s.aiReady ? "sparkles" : "list.bullet", size: 38, color: s.aiReady ? DS.accentInk : DS.dim)
                VStack(alignment: .leading, spacing: 3) {
                    Text(s.aiReady ? L("ai.mode.ai", s.aiProvider == "openai" ? "OpenAI" : "Claude") : L("ai.mode.rules")).font(.system(size: 14, weight: .semibold))
                    Text(s.aiReady ? L("ai.mode.ai.text") : L("ai.mode.rules.text")).font(DS.small).foregroundStyle(DS.dim).fixedSize(horizontal: false, vertical: true)
                }
                Spacer()
                StatusPill(text: s.aiReady ? L("ai.on") : L("ai.off"), symbol: s.aiReady ? "checkmark" : "minus", kind: s.aiReady ? .ok : .neutral)
            }
            .card(padding: 14, selected: s.aiReady)
            SettingsGroup(L("ai.key.group"), footer: L("ai.key.footer")) {
                VStack(alignment: .leading, spacing: 12) {
                    ChoiceButtons(options: [("anthropic", "Claude (Anthropic)", "a.circle"), ("openai", "OpenAI", "o.circle")], selection: $s.aiProvider)
                        .onChange(of: s.aiProvider) { _, _ in checkResult = nil; keyInput = "" }
                    if hasKey {
                        HStack(spacing: 10) {
                            StatusPill(text: L("ai.key.saved"), symbol: "key.fill", kind: .ok)
                            Text(L("ai.key.where")).font(DS.small).foregroundStyle(DS.dim)
                            Spacer()
                            SecondaryButton(title: L("ai.key.check"), symbol: "checkmark.shield") { check() }.disabled(checking)
                            SecondaryButton(title: L("common.remove"), symbol: "trash", destructive: true) { KeyStore.remove("ai", s.aiProvider); s.keyRev += 1; checkResult = nil }
                        }
                    } else {
                        HStack(spacing: 8) {
                            SecureField(s.aiProvider == "openai" ? "sk-…" : "sk-ant-…", text: $keyInput)
                                .textFieldStyle(.roundedBorder).font(.system(size: 13, design: .monospaced))
                            PrimaryButton(title: L("ai.key.save"), symbol: "key.fill") { saveKey() }
                                .disabled(keyInput.trimmingCharacters(in: .whitespaces).count < 20)
                        }
                        LinkText(title: s.aiProvider == "openai" ? L("ai.key.get.openai") : L("ai.key.get.anthropic"), symbol: "arrow.up.right") {
                            if !kit.isTest { NSWorkspace.shared.open(URL(string: s.aiProvider == "openai" ? "https://platform.openai.com/api-keys" : "https://console.anthropic.com/settings/keys")!) }
                        }
                    }
                    if checking { HStack(spacing: 8) { ProgressView().controlSize(.small); Text(L("ai.key.checking")).font(DS.small).foregroundStyle(DS.dim) } }
                    if let r = checkResult { Notice(text: r.text, symbol: r.ok ? "checkmark.seal.fill" : "exclamationmark.triangle.fill", color: r.ok ? DS.green : DS.red) }
                    HStack(spacing: 8) {
                        Text(L("ai.model")).font(DS.small).foregroundStyle(DS.dim)
                        TextField("", text: s.aiProvider == "openai" ? $s.aiModelOpenAI : $s.aiModelAnthropic)
                            .textFieldStyle(.roundedBorder).font(.system(size: 12, design: .monospaced)).frame(maxWidth: 220)
                        Text(L("ai.model.hint")).font(DS.caption).foregroundStyle(DS.faint)
                    }
                }
                .padding(14)
            }
            SettingsGroup(L("ai.use.group")) {
                SettingsRow("sparkles", L("ai.use"), detail: hasKey ? L("ai.use.detail") : L("ai.use.needkey"), divider: false) {
                    KitToggle(isOn: Binding(get: { s.aiOn && hasKey }, set: { s.aiOn = $0 })).disabled(!hasKey)
                }
            }
            Notice(text: L("ai.privacy"), symbol: "lock.shield.fill", color: DS.blue)
        }
    }

    func saveKey() {
        let k = keyInput.trimmingCharacters(in: .whitespacesAndNewlines)
        guard KeyStore.set("ai", s.aiProvider, k) else { checkResult = (false, L("ai.key.savefail")); return }
        keyInput = ""; s.aiOn = true; s.keyRev += 1; check()
    }

    func check() {
        guard let k = s.aiKey else { return }
        checking = true; checkResult = nil
        let c = AIClient(provider: s.aiProvider, key: k, model: s.aiModel)
        DispatchQueue.global().async {
            let (err, pick) = c.check()
            DispatchQueue.main.async {
                checking = false
                if let e = err { checkResult = (false, e); return }
                if let m = pick { if s.aiProvider == "openai" { s.aiModelOpenAI = m } else { s.aiModelAnthropic = m } }
                checkResult = (true, L("ai.key.ok", s.aiModel))
            }
        }
    }
}

// MARK: настройки — «Правила»

struct RulesPane: View {
    @ObservedObject var s = MailStore.shared
    @State private var newAlways = ""
    @State private var newNever = ""
    var learned: Int { s.file.marks.count }
    var body: some View {
        VStack(alignment: .leading, spacing: DS.s5) {
            PaneHeader(title: L("pane.rules"), subtitle: L("rules.subtitle"))
            ruleList(L("rules.always"), "star.fill", DS.accentInk, \.always, $newAlways)
            ruleList(L("rules.never"), "trash.fill", DS.dim, \.never, $newNever)
            SettingsGroup(L("rules.learn.group")) {
                SettingsRow("person.crop.circle.badge.checkmark", L("rules.learn"), detail: L("rules.learn.detail", "\(learned)"), divider: false) {
                    SecondaryButton(title: L("rules.learn.clear"), symbol: "arrow.counterclockwise") { s.clearLearning() }.disabled(learned == 0)
                }
            }
        }
    }

    func ruleList(_ title: String, _ symbol: String, _ color: Color, _ path: WritableKeyPath<UserRules, [String]>, _ input: Binding<String>) -> some View {
        SettingsGroup(title, footer: L("rules.hint")) {
            VStack(alignment: .leading, spacing: 8) {
                if s.rules[keyPath: path].isEmpty {
                    Text(L("rules.empty")).font(DS.small).foregroundStyle(DS.faint).padding(.vertical, 4)
                }
                ForEach(Array(s.rules[keyPath: path].enumerated()), id: \.offset) { i, r in
                    HStack(spacing: 8) {
                        Image(systemName: symbol).font(.system(size: 11, weight: .semibold)).foregroundStyle(color)
                        Text(r).font(.system(size: 13)).lineLimit(1)
                        Spacer()
                        Button { s.rules[keyPath: path].remove(at: i); s.saveRules() } label: {
                            Image(systemName: "xmark.circle.fill").foregroundStyle(DS.faint)
                        }.buttonStyle(.plain).help(L("common.remove"))
                    }
                    .padding(.horizontal, 10).frame(minHeight: 30)
                    .background(RoundedRectangle(cornerRadius: 7).fill(DS.text.opacity(0.04)))
                }
                HStack(spacing: 8) {
                    TextField(L("rules.placeholder"), text: input).textFieldStyle(.roundedBorder).onSubmit { add(path, input) }
                    SecondaryButton(title: L("rules.add"), symbol: "plus") { add(path, input) }
                        .disabled(input.wrappedValue.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
            .padding(14)
        }
    }

    func add(_ path: WritableKeyPath<UserRules, [String]>, _ input: Binding<String>) {
        let v = input.wrappedValue.trimmingCharacters(in: .whitespaces)
        guard !v.isEmpty, !s.rules[keyPath: path].contains(where: { $0.caseInsensitiveCompare(v) == .orderedSame }) else { input.wrappedValue = ""; return }
        s.rules[keyPath: path].append(v); s.saveRules(); input.wrappedValue = ""
    }
}

// MARK: мастер — последний шаг

struct OnboardingFinish: View {
    @EnvironmentObject var kit: Kit
    var body: some View {
        VStack(spacing: 14) {
            HStack(spacing: 10) {
                Image(systemName: "tray.and.arrow.down.fill")
                Image(systemName: "arrow.right").foregroundStyle(DS.faint)
                Image(systemName: "star.fill")
                Image(systemName: "questionmark.circle.fill").foregroundStyle(DS.blue)
                Image(systemName: "trash.fill").foregroundStyle(DS.dim)
            }
            .font(.system(size: 18, weight: .semibold)).foregroundStyle(DS.accentInk)
            Text(L("finish.hint")).font(.system(size: 14)).foregroundStyle(DS.dim).multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 8) { Text("1").stepDot(); Text(L("finish.step1")).font(DS.small).fixedSize(horizontal: false, vertical: true) }
                HStack(spacing: 8) { Text("2").stepDot(); Text(L("finish.step2")).font(DS.small).fixedSize(horizontal: false, vertical: true) }
                HStack {
                    Spacer()
                    SecondaryButton(title: L("panel.connect"), symbol: "at") { kit.close("onboarding"); kit.showSettings("account") }
                }
            }
            .card(padding: 14)
        }
    }
}

extension Text {
    func stepDot() -> some View {
        self.font(.system(size: 11, weight: .bold)).foregroundStyle(DS.onAccent).frame(width: 20, height: 20).background(Circle().fill(DS.accent))
    }
}
