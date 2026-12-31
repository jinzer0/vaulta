import SwiftUI

extension Locale {
    func label(_ english: String, _ korean: String) -> String {
        language.languageCode?.identifier == "ko" ? korean : english
    }
}

struct Workspace: View {
    @ObservedObject var model: VaultModel
    @Environment(\.locale) private var locale
    @FocusState private var searching: Bool
    @ViewState private var selected: String?
    private var L: (String, String) -> String { locale.label }

    var body: some View {
        VStack(spacing: 0) {
            if model.panel == nil { MessageStrip(model: model) }
            if let session = model.active {
                NavigationSplitView {
                    sidebar.navigationSplitViewColumnWidth(min: 165, ideal: 205, max: 310)
                } content: {
                    entryList.navigationSplitViewColumnWidth(min: 210, ideal: 275, max: 410)
                } detail: {
                    if let item = model.detail {
                        EntryDetail(item: item, model: model).id(model.selectionToken)
                    } else {
                        ContentUnavailableView(
                            L("Select an entry", "항목을 선택하세요"), systemImage: "rectangle.split.3x1",
                            description: Text(L("Use ⌃⌥Space to search from anywhere.", "⌃⌥Space 키로 어디서나 검색하세요.")))
                    }
                }
                .id(session.id)
                .navigationTitle("Vaulta")
                .toolbar { controls }
                .task(id: session.generation) { await model.refresh() }
            } else {
                welcome
            }
        }
        .frame(minWidth: 875, minHeight: 560)
        .sheet(item: $model.panel, onDismiss: { model.draft = nil }) { panel in
            switch panel {
            case .open, .create, .rotate: Credentials(model: model, mode: panel)
            case .groups: Groups(model: model)
            case .backups: Backups(model: model)
            case .edit: Editor(model: model)
            case .quick: QuickSearch(model: model)
            case .editableCopy: EditableCopy(model: model)
            }
        }
        .onChange(of: model.sessionID) { selected = nil }
        .onChange(of: model.detail?.id) { _, id in if let id { selected = id } }
    }

    private var welcome: some View {
        VStack(spacing: 18) {
            Image(systemName: "lock.shield.fill").font(.system(size: 64))
                .symbolRenderingMode(.hierarchical).foregroundStyle(.tint)
            Text("Vaulta").font(.system(size: 34, weight: .bold, design: .rounded))
            Text(
                model.lastPath.isEmpty
                    ? L("Your local, encrypted workspace", "로컬 암호화 금고") : L("Vault locked", "금고가 잠겼습니다")
            ).foregroundStyle(.secondary)
                .accessibilityIdentifier(model.lastPath.isEmpty ? "vault.empty" : "vault.locked")
            HStack {
                Button(L("Open vault…", "금고 열기…"), systemImage: "folder") { model.panel = .open }
                    .buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction)
                Button(L("Create vault…", "새 금고…"), systemImage: "plus") { model.panel = .create }
            }.controlSize(.large)
            ForEach(model.sessions) { session in
                Button(session.name, systemImage: "lock.open") { model.switchTo(session) }.help(session.path)
            }
            Text(L("Experimental build · Use synthetic data only", "실험용 빌드 · 테스트 데이터만 사용하세요"))
                .font(.callout).foregroundStyle(.secondary).padding(.top, 20)
        }.frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    @ToolbarContentBuilder private var controls: some ToolbarContent {
        ToolbarItemGroup {
            Button(L("Quick Search", "빠른 검색"), systemImage: "magnifyingglass") { model.panel = .quick }
            Button(L("New Entry", "새 항목"), systemImage: "plus") {
                var entry = Entry()
                if case .group(let path) = model.filter { entry.group = path }
                if case .tag(let tag) = model.filter { entry.tags = [tag] }
                if model.filter == .otp { entry.kind = "otp" }
                model.beginEditing(entry)
            }.disabled(model.readOnly)
            Menu(L("Vault actions", "금고 관리"), systemImage: "ellipsis.circle") {
                Button(L("Open vault…", "금고 열기…")) { model.panel = .open }
                Button(L("Create vault…", "새 금고…")) { model.panel = .create }
                if model.active?.canCreateEditableCopy == true {
                    Button(L("Create editable copy…", "편집용 사본 만들기…")) {
                        model.message = nil
                        model.panel = .editableCopy
                    }.disabled(model.busy)
                }
                Divider()
                Button(L("Manage folders…", "폴더 관리…")) { model.panel = .groups }.disabled(model.readOnly)
                Button(L("Backups & recovery…", "백업 및 복원…")) { model.panel = .backups }
                Button(L("Change credentials…", "암호 및 키 변경…")) { model.panel = .rotate }.disabled(model.readOnly)
                Button(L("Lock all", "모두 잠그기")) { model.lock(all: true) }
            }
            Button(L("Lock", "잠그기"), systemImage: "lock") { model.lock() }
        }
    }

    private var sidebar: some View {
        VStack(spacing: 0) {
            Menu {
                ForEach(model.sessions) { session in
                    Button(session.path) { model.switchTo(session) }
                }
                Divider()
                Button(L("Open another…", "다른 금고 열기…")) { model.panel = .open }
            } label: {
                Label(model.active?.name ?? "", systemImage: "lock.open.fill")
            }.padding(12).help(model.active?.path ?? "")
            List(
                selection: Binding<Filter?>(
                    get: { model.filter },
                    set: { value in
                        guard let value, value != model.filter else { return }
                        model.filter = value
                        selected = nil
                        model.entries = []
                        model.clearSelection()
                        Task { await model.refresh() }
                    })
            ) {
                Section(L("Browse", "둘러보기")) {
                    Label(L("All entries", "모든 항목"), systemImage: "tray.full").tag(Filter.all)
                        .accessibilityIdentifier("vault.filter.all")
                    Label(L("Favorites", "즐겨찾기"), systemImage: "star").tag(Filter.favorites)
                        .accessibilityIdentifier("vault.filter.favorites")
                    Label(L("Recent", "최근 사용"), systemImage: "clock").tag(Filter.recent)
                        .accessibilityIdentifier("vault.filter.recent")
                    Label(L("One-time codes", "일회용 코드"), systemImage: "timer").tag(Filter.otp)
                    Label(L("Trash", "휴지통"), systemImage: "trash").tag(Filter.trash)
                        .accessibilityIdentifier("vault.filter.trash")
                }
                Section(L("Folders", "폴더")) {
                    ForEach(model.groups.filter { !$0.path.isEmpty }.sorted { $0.path < $1.path }) { g in
                        Label(g.path.split(separator: "/").last.map(String.init) ?? g.path, systemImage: "folder")
                            .padding(.leading, CGFloat(min(g.path.filter { $0 == "/" }.count, 5)) * 10)
                            .help(g.path).tag(Filter.group(g.path))
                            .accessibilityIdentifier("vault.filter.group." + g.path)
                    }
                    Button(L("Manage…", "관리…"), systemImage: "folder.badge.gearshape") {
                        model.panel = .groups
                    }.disabled(model.readOnly).accessibilityIdentifier("vault.filter.groups.manage")
                }
                if !model.tags.isEmpty {
                    Section(L("Tags", "태그")) {
                        ForEach(model.tags, id: \.self) { tag in
                            Label(tag, systemImage: "tag").tag(Filter.tag(tag))
                                .accessibilityIdentifier("vault.filter.tag." + tag)
                        }
                    }
                }
            }.listStyle(.sidebar)
            Label(
                model.readOnly ? L("Read only", "읽기 전용") : L("Local vault", "로컬 금고"),
                systemImage: model.readOnly ? "eye" : "internaldrive"
            )
            .font(.caption).foregroundStyle(.secondary).padding()
        }
    }

    private var entryList: some View {
        VStack(spacing: 0) {
            HStack {
                TextField(L("Search", "검색"), text: $model.query).focused($searching).accessibilityIdentifier(
                    "vault.search"
                )
                .onSubmit {
                    let token = model.selectionToken
                    Task { if token == model.selectionToken { await model.submitSearch() } }
                }
                Button("") { searching = true }.keyboardShortcut("f").frame(width: 0).opacity(0)
                    .accessibilityHidden(true)
                Menu(L("Sort", "정렬"), systemImage: "arrow.up.arrow.down") {
                    Picker("Order", selection: $model.effectiveOrder) {
                        ForEach(Order.allCases, id: \.self) { order in
                            Text(order.rawValue).tag(order)
                        }
                    }
                }.labelStyle(.iconOnly).menuStyle(.borderlessButton).fixedSize()
                    .accessibilityIdentifier("vault.entry.sort")
            }.padding(10)
            Divider()
            List(model.visible, selection: $selected) { row in
                EntryLine(item: row).tag(row.id)
                    .accessibilityIdentifier("vault.entry.row." + row.id)
            }
            .overlay {
                if model.visible.isEmpty {
                    ContentUnavailableView(
                        L("No entries", "항목 없음"), systemImage: "tray",
                        description: Text(
                            model.query.isEmpty
                                ? L("Add an entry with ⌘N.", "⌘N 키로 항목을 추가하세요.")
                                : L("Try another search.", "다른 검색어를 입력하세요.")))
                }
            }
            .onChange(of: selected) { _, id in
                guard let id, id != model.detail?.id else { return }
                let session = model.sessionID
                Task { if session == model.sessionID && selected == id { await model.select(id) } }
            }
            .task(id: model.query) {
                if !model.query.isEmpty { try? await Task.sleep(for: .milliseconds(120)) }
                if !Task.isCancelled { await model.refresh() }
            }
            Divider()
            Text("\(model.visible.count) " + L("entries", "개 항목"))
                .font(.caption).foregroundStyle(.secondary).padding(8)
                .accessibilityIdentifier("vault.entry.count")
        }
    }
}

struct EntryLine: View {
    let item: Entry
    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: item.symbol).font(.title3).foregroundStyle(.tint)
                .frame(width: 34, height: 34).background(
                    .tint.opacity(0.12), in: RoundedRectangle(cornerRadius: 9))
            VStack(alignment: .leading, spacing: 3) {
                Text(item.title.isEmpty ? "Untitled" : item.title).fontWeight(.medium)
                Text(item.username.isEmpty ? item.kind.capitalized : item.username).font(.callout).foregroundStyle(
                    .secondary)
            }.lineLimit(1)
            Spacer()
            if item.favorite {
                Image(systemName: "star.fill").foregroundStyle(.yellow).accessibilityLabel("Favorite")
            }
        }.padding(.vertical, 5).accessibilityElement(children: .combine)
    }
}

struct MessageStrip: View {
    @ObservedObject var model: VaultModel
    var body: some View {
        if let text = model.message {
            HStack {
                Label(text, systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
                Spacer()
                Button("Dismiss") { model.message = nil }
            }.padding(10)
        } else if model.busy {
            HStack {
                ProgressView().controlSize(.small)
                Text("Working…")
            }.padding(10)
        }
    }
}

struct QuickSearch: View {
    @ObservedObject var model: VaultModel
    @ViewState private var query = ""
    @ViewState private var rows: [Entry] = []
    @ViewState private var index = 0
    @FocusState private var focused: Bool
    private func choose(_ id: String) {
        guard model.panel == .quick, rows.contains(where: { $0.id == id }) else { return }
        model.panel = nil
        model.filter = .all
        model.query = ""
        let session = model.sessionID
        Task {
            await model.refresh()
            guard session == model.sessionID else { return }
            await model.select(id, focus: true)
        }
    }
    var body: some View {
        VStack {
            TextField("Quick Search", text: Binding(get: { query }, set: { text in
                guard query != text else { return }
                rows = []
                index = 0
                query = text
            })).accessibilityIdentifier("quick.search").textFieldStyle(.plain)
                .font(.title2)
                .focused($focused).onAppear { focused = true }
                .onKeyPress(.upArrow) {
                    index = max(0, index - 1)
                    return .handled
                }
                .onKeyPress(.downArrow) {
                    index = max(0, min(rows.count - 1, index + 1))
                    return .handled
                }
                .onSubmit { if rows.indices.contains(index) { choose(rows[index].id) } }
                .task(id: query) {
                    let text = query
                    do {
                        let result = try await model.search(text)
                        if !Task.isCancelled && text == query {
                            rows = result
                            index = 0
                        }
                    } catch { if !Task.isCancelled && text == query { rows = [] } }
                }
            Divider()
            ScrollViewReader { proxy in
                List(Array(rows.enumerated()), id: \.element.id) { n, item in
                    Button {
                        choose(item.id)
                    } label: {
                        EntryLine(item: item).contentShape(Rectangle())
                    }
                    .accessibilityIdentifier("quick.result").buttonStyle(.plain).listRowBackground(
                        index == n ? Color.accentColor.opacity(0.17) : Color.clear
                    )
                    .id(n)
                }.onChange(of: index) { proxy.scrollTo(index) }
            }
            Button("Close") { model.panel = nil }.keyboardShortcut(.cancelAction)
        }.padding().frame(width: 500, height: 390)
    }
}
typealias ViewState<T> = SwiftUI.State<T>
