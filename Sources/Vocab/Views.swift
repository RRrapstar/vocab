import SwiftUI
import VocabCore
import WebKit

enum Mode: String, CaseIterable, Identifiable {
    case lookup = "词典", words = "记词"
    var id: String { rawValue }
    /// Same symbols as the Settings tabs; neither has localized variants.
    var symbol: String { self == .lookup ? "books.vertical" : "rectangle.stack" }
}

extension Notification.Name {
    static let vocabFocusSearch = Notification.Name("VocabFocusSearch")
}

/// Main window laid out like Dictionary.app. The AppKit toolbar (MainToolbar.swift) switches
/// between the three peer modes 词典 · 生词本 · 背单词; the sidebar follows the mode.
struct MainView: View {
    @EnvironmentObject var lookup: LookupModel
    @EnvironmentObject var book: WordbookModel
    @ObservedObject var state = AppState.shared
    @State private var sidebarSelection: SidebarItem?
    @State private var columns: NavigationSplitViewVisibility = .detailOnly   // empty query at launch: collapsed

    var body: some View {
        NavigationSplitView(columnVisibility: $columns) {
            sidebar
                .navigationSplitViewColumnWidth(min: 150, ideal: 190, max: 300)
                .toolbar(removing: .sidebarToggle)
        } detail: {
            Group {
                switch state.mode {
                case .lookup: LookupDetailView()
                case .words:
                    if state.wordGroup == .today { ReviewView() } else { WordbookView(onOpen: { w in openWord(w) }) }
                }
            }
            .frame(minWidth: 420)
        }
        .background(WindowToolbarInstaller())
        .navigationTitle("生词")
        .onChange(of: lookup.query) { _, q in
            // Like Dictionary.app: empty field collapses the sidebar, typing brings it back.
            if state.mode == .lookup {
                let want: NavigationSplitViewVisibility = q.trimmingCharacters(in: .whitespaces).isEmpty && lookup.recents.isEmpty ? .detailOnly : .all
                if columns != want { withAnimation { columns = want } }
            }
            if lookup.suppressQueryChange { lookup.suppressQueryChange = false; return }
            if state.mode != .lookup { return }
            lookup.queryChanged()
        }
        .onChange(of: lookup.searchedTerm) { _, t in
            let keep = SidebarPick.keepSelection(sidebarSelection, searchedTerm: t)
            if keep != sidebarSelection { sidebarSelection = keep }
        }
        .onChange(of: lookup.selection) { _, id in
            if let id, state.mode == .lookup { sidebarSelection = .suggestion(id) }
        }
        .onChange(of: state.mode) { _, m in
            // 记词 opens on 今日 (rings + 开始), with the wordbook sidebar.
            if m == .words { state.wordGroup = .today }
            columns = m == .words ? .all
                : m == .lookup && lookup.query.trimmingCharacters(in: .whitespaces).isEmpty && lookup.recents.isEmpty ? .detailOnly : .all
            sidebarSelection = nil
        }
        .onAppear {
            if state.mode == .lookup, lookup.query.trimmingCharacters(in: .whitespaces).isEmpty, !lookup.recents.isEmpty { columns = .all }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { NotificationCenter.default.post(name: .vocabFocusSearch, object: nil) } }
    }

    @State private var confirmClearHistory = false

    private var showingSuggestions: Bool {
        !lookup.query.trimmingCharacters(in: .whitespaces).isEmpty && !lookup.suggestions.isEmpty
    }

    @ViewBuilder private var sidebar: some View {
        if state.mode == .words {
            WordbookSidebar()
        } else {
            let content = SidebarContent.make(query: lookup.query, suggestionsFor: lookup.suggestionsQuery,
                                              words: lookup.suggestions.map(\.word), recents: lookup.recents)
            let matches = lookup.suggestions.filter { $0.kind == .match }
            let spelling = lookup.suggestions.filter { $0.kind == .spelling }
            List(selection: Binding(get: { sidebarSelection }, set: { pick($0) })) {
                switch content {
                case .suggestions:
                    if !matches.isEmpty {
                        Section {
                            ForEach(matches) { s in
                                HStack(spacing: 6) {
                                    Text(s.word).lineLimit(1).layoutPriority(1)
                                    if let d = s.detail { Text(d).foregroundStyle(.secondary).lineLimit(1) }
                                }
                                .tag(SidebarItem.suggestion(s.id))
                                .help(s.detail.map { "\(s.word) \($0)" } ?? s.word)
                            }
                        }
                    }
                    if !spelling.isEmpty {
                        Section("你是不是要找：") {
                            ForEach(spelling) { s in Text(s.word).lineLimit(1).tag(SidebarItem.suggestion(s.id)) }
                        }
                    }
                case .noSuggestions:
                    Text("无建议").foregroundStyle(.secondary).selectionDisabled()
                case .recents(let words):
                    // History under a 「最近查询」 header; the current word is a bold pill.
                    Section("最近查询") {
                        ForEach(words, id: \.self) { w in
                            HistoryRow(word: w, date: lookup.history.entries.first { $0.word == w }?.date,
                                       bold: sidebarSelection == .recent(w)) { lookup.removeHistory(w) }
                                .tag(SidebarItem.recent(w))
                                .contextMenu {
                                    Button("删除") { lookup.removeHistory(w) }
                                    Button("清空历史…") { confirmClearHistory = true }
                                }
                        }
                    }
                }
            }
            .listStyle(.sidebar)
            .confirmationDialog("清空全部查询历史？", isPresented: $confirmClearHistory) {
                Button("清空历史", role: .destructive) { lookup.clearRecents() }
                Button("取消", role: .cancel) {}
            } message: { Text("此操作无法撤销。") }
        }
    }

    private func pick(_ item: SidebarItem?) {
        sidebarSelection = item
        switch SidebarPick.route(item) {
        case .selectSuggestion(let id): lookup.select(id)
        case .browseHistory(let w): lookup.openFromHistory(w)   // show only: field, order, times untouched
        case .none: break
        }
    }

    private func openWord(_ w: String) {
        state.mode = .lookup
        sidebarSelection = .recent(w)
        lookup.open(w)
    }
}

/// NSSearchField in the toolbar: ↑/↓ move through suggestions, ↩ opens, ⌘F / ⌘L focus it.
struct SearchField: NSViewRepresentable {
    @Binding var text: String
    var onMove: (Int) -> Void
    var onCommit: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> NSSearchField {
        let f = NSSearchField()
        f.placeholderString = "搜索"
        f.delegate = context.coordinator
        f.sendsSearchStringImmediately = true
        f.focusRingType = .default
        context.coordinator.field = f
        context.coordinator.observer = NotificationCenter.default.addObserver(forName: .vocabFocusSearch, object: nil, queue: .main) { [weak f] _ in
            MainActor.assumeIsolated {
                guard let f, let w = f.window else { return }
                w.makeFirstResponder(f)
                f.currentEditor()?.selectAll(nil)
            }
        }
        return f
    }

    func updateNSView(_ f: NSSearchField, context: Context) {
        context.coordinator.parent = self
        if f.stringValue != text { f.stringValue = text }
    }

    @MainActor
    final class Coordinator: NSObject, NSSearchFieldDelegate {
        var parent: SearchField
        weak var field: NSSearchField?
        var observer: Any?
        init(_ p: SearchField) { parent = p }
        deinit { if let o = observer { NotificationCenter.default.removeObserver(o) } }

        func controlTextDidChange(_ n: Notification) {
            if let f = n.object as? NSSearchField, parent.text != f.stringValue { parent.text = f.stringValue }
        }

        func control(_ control: NSControl, textView: NSTextView, doCommandBy sel: Selector) -> Bool {
            switch sel {
            case #selector(NSResponder.moveDown(_:)): parent.onMove(1); return true
            case #selector(NSResponder.moveUp(_:)): parent.onMove(-1); return true
            case #selector(NSResponder.insertNewline(_:)): parent.onCommit(); return true
            default: return false
            }
        }
    }
}


struct LookupDetailView: View {
    @EnvironmentObject var lookup: LookupModel
    @EnvironmentObject var book: WordbookModel

    var body: some View {
        let _ = lookup.dictionariesVersion   // re-render when the enabled dictionaries change
        
        // Reading mode: show clickable passage instead of dictionary entries
        if !lookup.readingText.isEmpty {
            return AnyView(VSplitView {
                ReadingView(text: lookup.readingText, onExit: { lookup.exitReading() }).frame(minHeight: 120)
                if !lookup.searchedTerm.isEmpty { normalLookup.frame(minHeight: 200) }
            })
        }
        
        return AnyView(normalLookup)
    }
    
    private var normalLookup: some View {
        VStack(spacing: 0) {
            DictionaryTabStrip(
                dictionaries: lookup.searchedTerm.isEmpty ? DictionarySelection.enabled() : lookup.dictionariesWithResults,
                selected: $lookup.selectedDictionary,
                trailing: {
                    if !lookup.entries.isEmpty {
                        let inBook = book.contains(lookup.searchedTerm)
                        Button { if inBook { book.removeInBackground(word: lookup.searchedTerm) } else { lookup.addCurrentToWordbook() } } label: {
                            Label {
                                Text(inBook ? "已在生词本" : "加入生词本")
                            } icon: {
                                Image(systemName: inBook ? "star.fill" : "star").foregroundStyle(inBook ? Color.yellow : Color.accentColor)
                            }
                            .labelStyle(.titleAndIcon)
                        }
                        .buttonStyle(.borderless)
                        .padding(.horizontal, 4).padding(.vertical, 2)
                        .clickable()
                        .help(inBook ? "点击移出生词本" : "加入生词本 (⌘D)")
                    }
                    Button { AppState.shared.settingsTab = "dictionary"; AppState.shared.settingsRequest += 1 } label: {
                        Image(systemName: Mode.lookup.symbol)
                    }
                    .buttonStyle(.borderless)
                    .focusable(false)
                    .padding(.horizontal, 3).padding(.vertical, 2)
                    .clickable()
                    .help("配置词典…")
                })
            Divider()
            ZStack(alignment: .bottom) {
                if lookup.searchedTerm.isEmpty {
                    emptyState
                } else {
                    EntryWebView(entries: lookup.visibleEntries,
                                 showTitles: lookup.selectedDictionary == nil,
                                 emptyMessage: "没有找到「\(lookup.searchedTerm)」",
                                 zoom: lookup.zoom,
                                 onLookup: { lookup.search($0) })
                }
                if let t = lookup.toast {
                    Text(t).padding(.horizontal, 14).padding(.vertical, 8)
                        .background(.regularMaterial, in: Capsule())
                        .padding(.bottom, 18)
                        .transition(.opacity)
                }
            }
        }
        .background(Color(nsColor: .textBackgroundColor))
    }

    /// 每日词汇 carousel, vertically centred: 我的生词本 words first, then 学习中/待复习.
    private var emptyState: some View {
        DailyWordsCard(words: DailyWords.pick(book.items, due: book.dueItems), onOpen: { lookup.open($0) })
            .background(Color(nsColor: .textBackgroundColor))
    }
}

/// Dictionary.app-style strip: 全部 + dictionary names as small pills; what doesn't fit goes into ».
struct DictionaryTabStrip<Trailing: View>: View {
    let dictionaries: [DictionaryInfo]
    @Binding var selected: String?
    @ViewBuilder var trailing: () -> Trailing

    private static func width(_ s: String) -> CGFloat {
        (s as NSString).size(withAttributes: [.font: NSFont.systemFont(ofSize: 12)]).width + 18
    }

    var body: some View {
        GeometryReader { geo in
            let items: [(id: String?, name: String)] = [(nil, "全部")] + dictionaries.map { ($0.id, $0.displayName) }
            let avail = geo.size.width - 24 - 84   // margins, », star and gear
            let (shown, hidden) = split(items, avail)
            HStack(spacing: 2) {
                ForEach(shown, id: \.name) { it in pill(it.name, selected == it.id) { selected = it.id } }
                if !hidden.isEmpty {
                    Menu {
                        ForEach(hidden, id: \.name) { it in
                            Button { selected = it.id } label: {
                                if selected == it.id { Label(it.name, systemImage: "checkmark") } else { Text(it.name) }
                            }
                        }
                    } label: { Text("»").font(.system(size: 13)) }
                    .menuStyle(.borderlessButton)
                    .menuIndicator(.hidden)
                    .fixedSize()
                }
                Spacer(minLength: 4)
                trailing()
            }
            .padding(.horizontal, 12)
            .frame(height: geo.size.height)
        }
        .frame(height: 30)
    }

    private func split(_ items: [(id: String?, name: String)], _ avail: CGFloat) -> ([(id: String?, name: String)], [(id: String?, name: String)]) {
        var used: CGFloat = 0
        var shown: [(id: String?, name: String)] = []
        var hidden: [(id: String?, name: String)] = []
        for it in items {
            let w = Self.width(it.name)
            if hidden.isEmpty, used + w <= avail || shown.isEmpty { shown.append(it); used += w } else { hidden.append(it) }
        }
        // Keep the selected tab visible.
        if let i = hidden.firstIndex(where: { $0.id == selected }), let last = shown.indices.last, last > 0 {
            let sel = hidden.remove(at: i)
            hidden.insert(shown.remove(at: last), at: 0)
            shown.append(sel)
        }
        return (shown, hidden)
    }

    private func pill(_ title: String, _ on: Bool, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 12))
                .lineLimit(1)
                .padding(.horizontal, 9).padding(.vertical, 3)
                .background(on ? Color.primary.opacity(0.14) : .clear, in: Capsule())
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .clickable(highlight: !on, radius: 10)
    }
}

/// WKWebView showing a set of dictionary entries.
struct EntryWebView: NSViewRepresentable {
    var entries: [DictionaryEntry]
    var showTitles: Bool
    var panel = false
    var emptyMessage: String
    var zoom: Double = 1.0
    var onLookup: (String) -> Void
    var scroller: EntryScroller? = nil
    var onSection: ((Int) -> Void)? = nil

    @MainActor final class Coordinator {
        let factory = EntryWebViewFactory()
        var token = ""
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> WKWebView {
        context.coordinator.factory.makeWebView()
    }

    func updateNSView(_ wv: WKWebView, context: Context) {
        context.coordinator.factory.onLookup = onLookup
        context.coordinator.factory.onSection = onSection
        scroller?.webView = wv
        if abs(wv.pageZoom - zoom) > 0.001 { wv.pageZoom = zoom }
        let token = entries.map { $0.id + "@" + $0.dictionary.displayName }.joined(separator: "|") + "\(showTitles)\(emptyMessage)"
        guard token != context.coordinator.token else { return }
        context.coordinator.token = token
        let url = EntryWebViewFactory.pageURL(for: entries, showTitles: showTitles, panel: panel, emptyMessage: emptyMessage)
        wv.load(URLRequest(url: url))
    }
}

struct SettingsView: View {
    static let width: CGFloat = 760
    static let formHeight: CGFloat = 640
    @EnvironmentObject var settings: SettingsModel
    @ObservedObject private var state = AppState.shared
    @State private var dicts: [DictionaryInfo] = []
    @State private var enabled: [String] = []

    var body: some View {
        TabView(selection: $state.settingsTab) {
            Form {
                Section {
                    Toggle("接管三指查词", isOn: Binding(get: { settings.takeoverEnabled }, set: { settings.setTakeover($0) }))
                    Text("打开后：关闭系统「触控板 › 查询与数据检测器（三指轻点）」，改由「生词」弹出释义；关闭或退出「生词」时恢复你原来的系统设置。")
                        .font(.caption).foregroundStyle(.secondary)
                    VStack(alignment: .leading, spacing: 3) {
                        Text("状态：辅助功能 \(settings.accessibilityTrusted ? "已授权 ✓" : "未授权 ✗") · 触控板 \(settings.multitouchDevices) 个 · 触摸帧 \(settings.frames)")
                        Text("上次三指轻点：\(settings.lastTap.map { $0.formatted(date: .omitted, time: .standard) } ?? "还没有检测到")")
                        Text("日志：~/Library/Logs/Vocab/vocab.log").foregroundStyle(.secondary)
                    }
                    .font(.caption.monospacedDigit())
                    .textSelection(.enabled)
                    if let e = settings.lastError { Text(e).foregroundStyle(.red).font(.caption) }
                }
                Section("辅助功能权限") {
                    HStack {
                        Image(systemName: settings.accessibilityTrusted ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                            .foregroundStyle(settings.accessibilityTrusted ? .green : .orange)
                        Text(settings.accessibilityTrusted ? "已授权，可以读取光标下的单词" : "未授权：三指查词需要读取光标下的文字")
                        Spacer()
                        if !settings.accessibilityTrusted {
                            Button("设置权限…") { AccessibilityOnboarding.shared.show() }
                        }
                    }
                }
                HistorySettingsSection()
            }
            .formStyle(.grouped)
            .frame(width: Self.width, height: Self.formHeight)
            .onAppear { settings.refreshTrust(); settings.startStatusUpdates() }
            .tabItem { Label("通用", systemImage: "gearshape") }
            .tag("general")

            DictionarySettingsView()
            .tabItem { Label("词典", systemImage: "books.vertical") }
            .tag("dictionary")

            PlanSettingsView()
            .frame(width: Self.width, height: Self.formHeight)
            .tabItem { Label("记词", systemImage: "rectangle.stack") }
            .tag("review")
        }
    }
}

/// Lets SwiftUI (popup chips) scroll the entry page to a dictionary section.
@MainActor final class EntryScroller: ObservableObject {
    weak var webView: WKWebView?
    func scroll(to i: Int) { webView?.evaluateJavaScript("window.vocabScrollTo && window.vocabScrollTo(\(i))") }
}


/// A 词典 history row: word, time-ago, and a × on hover (not focusable, so no focus ring).
struct HistoryRow: View {
    let word: String
    let date: Date?
    let bold: Bool
    let onDelete: () -> Void
    @State private var hover = false

    var body: some View {
        HStack(spacing: 6) {
            Text(word).lineLimit(1).truncationMode(.tail)
                .font(.system(size: 15, weight: bold ? .bold : .regular))
                .layoutPriority(1)
            Spacer(minLength: 4)
            if hover {
                Button(action: onDelete) { Image(systemName: "xmark.circle.fill") }
                    .buttonStyle(.borderless).foregroundStyle(.secondary)
                    .focusable(false).help("从历史中删除")
            } else if let date {
                TimelineView(.periodic(from: .now, by: 60)) { ctx in
                    Text(Self.ago(date, now: ctx.date)).font(.caption).foregroundStyle(.secondary)
                        .lineLimit(1).fixedSize()
                }
            }
        }
        .contentShape(Rectangle())
        .onHover { hover = $0 }
        .help(word)
    }

    static func ago(_ d: Date, now: Date) -> String {
        let s = max(0, now.timeIntervalSince(d))
        if s < 60 { return "刚刚" }
        if s < 3600 { return "\(Int(s / 60)) 分钟前" }
        if s < 86400 { return "\(Int(s / 3600)) 小时前" }
        if s < 86400 * 7 { return "\(Int(s / 86400)) 天前" }
        let f = DateFormatter(); f.locale = Locale(identifier: "zh_CN")
        f.dateFormat = Calendar.current.isDate(d, equalTo: now, toGranularity: .year) ? "M月d日" : "yyyy年M月d日"
        return f.string(from: d)
    }
}


/// Settings › 通用: lookup-history count and 清空历史… (with confirmation).
struct HistorySettingsSection: View {
    @ObservedObject private var lookup = LookupModel.shared
    @State private var confirm = false
    var body: some View {
        Section {
            HStack {
                Text("查询历史")
                Spacer()
                Text(lookup.recents.isEmpty ? "无" : "\(lookup.recents.count) 个词").foregroundStyle(.secondary)
                Button("清空历史…") { confirm = true }.disabled(lookup.recents.isEmpty)
            }
        }
        .confirmationDialog("清空全部查询历史？", isPresented: $confirm) {
            Button("清空历史", role: .destructive) { lookup.clearRecents() }
            Button("取消", role: .cancel) {}
        } message: { Text("此操作无法撤销。") }
    }
}
