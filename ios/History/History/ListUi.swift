import SwiftUI

// ───────────── 작은 부품 ─────────────

struct Chip: View {
    let label: String
    var on = false
    var icon: String? = nil
    var h: CGFloat = 34
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            HStack(spacing: 5) {
                if let icon { Image(systemName: icon).font(.system(size: 12, weight: .medium)).foregroundStyle(on ? H.accent : H.dim) }
                Text(label).font(.system(size: 12.5, weight: on ? .semibold : .regular)).foregroundStyle(on ? H.accent : H.text).lineLimit(1)
            }
            .padding(.horizontal, 12).frame(height: h)
            .background(on ? H.accentTint : H.bg, in: Capsule())
            .overlay(Capsule().stroke(on ? H.accent : H.border, lineWidth: 1))
            .contentShape(.hoverEffect, Capsule())
        }.buttonStyle(.plain).hoverEffect(.highlight)
    }
}

struct TagChip: View {
    let t: String
    var named = false
    var body: some View {
        Text(t).font(.system(size: 11, weight: .semibold)).foregroundStyle(named ? H.goldText : H.tagFg).lineLimit(1)
            .padding(.horizontal, 7).padding(.vertical, 2)
            .background(named ? H.goldTint : H.tagBg, in: RoundedRectangle(cornerRadius: 5))
    }
}

/// 살아 있음 배지 — 누르면 관제실의 그 탭 대화로(D7 ①). 관제실 앱이 없으면 그냥 배지.
struct LiveLink: View {
    @Environment(AppState.self) private var st
    let live: LiveRow
    let text: String
    var body: some View {
        let link = st.ctl
        Text("● \(text)" + (link ? " ›" : "")).font(.system(size: 11, weight: .semibold)).foregroundStyle(H.liveFg).lineLimit(1)
            .padding(.horizontal, 7).padding(.vertical, link ? 4 : 2)
            .background(H.liveBg, in: RoundedRectangle(cornerRadius: 5))
            .onTapGesture { if link { st.openTab(live) } }
    }
}

struct IconBtn: View {
    let icon: String
    var on = false
    var size: CGFloat = 40
    var tint: Color? = nil
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            Image(systemName: icon).font(.system(size: size * 0.42, weight: .medium)).foregroundStyle(tint ?? (on ? H.accent : H.text))
                .frame(width: size, height: size)
                .background(on ? H.accentTint : H.panel2, in: RoundedRectangle(cornerRadius: 10))
                .overlay(RoundedRectangle(cornerRadius: 10).stroke(on ? H.accent : H.panel2, lineWidth: 1))
                .contentShape(.hoverEffect, RoundedRectangle(cornerRadius: 10))
        }.buttonStyle(.plain).hoverEffect(.highlight)
    }
}

/// 흐르는 줄바꿈 배치(FlowRow).
struct Flow: Layout {
    var spacing: CGFloat = 6
    var maxLines = Int.max
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let r = arrange(proposal.width ?? 10_000, subviews); return CGSize(width: proposal.width ?? r.w, height: r.h)
    }
    func placeSubviews(in b: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let r = arrange(b.width, subviews)
        for (i, p) in r.pos.enumerated() {
            if let p { subviews[i].place(at: CGPoint(x: b.minX + p.x, y: b.minY + p.y), proposal: .unspecified) }
            else { subviews[i].place(at: CGPoint(x: -10_000, y: -10_000), proposal: .zero) }
        }
    }
    private func arrange(_ w: CGFloat, _ sv: Subviews) -> (pos: [CGPoint?], w: CGFloat, h: CGFloat) {
        var pos: [CGPoint?] = [], x: CGFloat = 0, y: CGFloat = 0, lh: CGFloat = 0, line = 1, mw: CGFloat = 0
        for s in sv {
            let sz = s.sizeThatFits(.unspecified)
            if x > 0 && x + sz.width > w { line += 1; x = 0; y += lh + spacing; lh = 0 }
            if line > maxLines { pos.append(nil); continue }
            pos.append(CGPoint(x: x, y: y)); x += sz.width + spacing; lh = max(lh, sz.height); mw = max(mw, x)
        }
        return (pos, mw, y + lh)
    }
}

// ───────────── 머리 ─────────────

struct Brand: View {
    @Environment(AppState.self) private var st
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        HStack(spacing: 8) {
            // 공개본: 브랜드 로고 이미지 대신 앱 아이콘 색의 작은 표식만 둔다(안드로이드 공개본과 같다)
            Image(systemName: "bubble.left.and.bubble.right.fill").font(.system(size: 18)).foregroundStyle(H.accent)
            // 좁은 칸(사이드바·목록 칸)에선 «Claude» 만 — 잘린 «Claude C…» 대신
            ViewThatFits(in: .horizontal) {
                Text("Claude Code").font(.system(size: 19, weight: .bold)).foregroundStyle(H.text).lineLimit(1)
                Text("Claude").font(.system(size: 19, weight: .bold)).foregroundStyle(H.text).lineLimit(1)
                Color.clear.frame(width: 0, height: 0)
            }
            Spacer()
            // 누르면 라이트↔다크, 길게 누르면 폰 설정 따름
            Image(systemName: scheme == .dark ? "sun.max" : "moon").font(.system(size: 17, weight: .medium))
                .foregroundStyle(st.theme == "system" ? H.accent : H.text)
                .frame(width: 42, height: 42)
                .background(st.theme == "system" ? H.accentTint : H.panel2, in: RoundedRectangle(cornerRadius: 10))
                .contentShape(.hoverEffect, RoundedRectangle(cornerRadius: 10)).hoverEffect(.highlight)
                .onTapGesture { st.theme = scheme == .dark ? "light" : "dark" }
                .onLongPressGesture { st.theme = "system"; st.toast = ("테마: 폰 설정 따름", false) }
            IconBtn(icon: "gearshape", size: 42) { st.sheet = "settings" }
        }
    }
}

/// «홈맥에서 읽음 · 인덱스 2분 전 · cmux 열림 3» — 누르면 다시 받기.
struct MachineLine: View {
    @Environment(AppState.self) private var st
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            if let ix = st.index {
                HStack(spacing: 6) {
                    Image(systemName: ix.machine.key == "home" ? "house" : "laptopcomputer").font(.system(size: 12))
                        .foregroundStyle(st.loadErr != nil ? H.danger : H.liveFg)
                    Text(ix.machine.label + (st.loadErr != nil ? " 캐시" : "에서 읽음")).font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(st.loadErr != nil ? H.danger : H.liveFg)
                    TimelineView(.periodic(from: .now, by: 30)) { _ in
                        Text("· 인덱스 \(ago(ix.ageSec())) · cmux 열림 \(st.live.count)" + (st.loading ? " · 받는 중…" : ""))
                            .font(.system(size: 12)).foregroundStyle(H.dim).lineLimit(1)
                    }
                    Spacer(minLength: 0)
                }
                if let e = st.loadErr { Text("연결 안 됨 — \(e)").font(.system(size: 11)).foregroundStyle(H.danger).lineLimit(2) }
                else if let w = ix.warning { Text("⚠ \(w)").font(.system(size: 11)).foregroundStyle(H.gold).lineLimit(2) }
            } else {
                Text(st.loading ? "목록을 받는 중…" : (st.loadErr ?? "아직 목록이 없습니다")).font(.system(size: 12))
                    .foregroundStyle(st.loadErr != nil ? H.danger : H.dim).lineLimit(2)
            }
        }
        .contentShape(Rectangle())
        .onTapGesture { Task { await st.refresh() } }
    }
}

struct SearchField: View {
    @Environment(AppState.self) private var st
    @FocusState private var focused: Bool
    var body: some View {
        @Bindable var st = st
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass").foregroundStyle(H.dim)
                TextField("", text: $st.query, prompt: Text("세션 검색… (엔터 = 본문 \(modeLabel(st.mode)))").foregroundStyle(H.muted))
                    .font(.system(size: 16)).foregroundStyle(H.text)
                    .submitLabel(.search).autocorrectionDisabled().textInputAutocapitalization(.never)
                    .focused($focused)
                    .onSubmit { focused = false; st.startSearch(st.query) }
                    .onChange(of: st.focusSearch) { _, _ in focused = true }
                    .onChange(of: st.query) { _, v in
                        let t = v.trimmingCharacters(in: .whitespacesAndNewlines)
                        if t != st.hitsFor { st.hits = nil; st.searchErr = nil }
                        if st.searching && t != st.searchingFor { st.cancelSearch() }
                    }
                if st.searching { Text("찾는 중").font(.system(size: 11)).foregroundStyle(H.dim) }
                if !st.query.isEmpty {
                    Button { st.cancelSearch(); st.query = ""; st.hits = nil; st.hitsFor = ""; st.searchErr = nil } label: {
                        Image(systemName: "xmark").font(.system(size: 14)).foregroundStyle(H.dim).frame(width: 36, height: 36)
                    }.buttonStyle(.plain)
                }
            }
            .padding(.leading, 12).padding(.trailing, 4).frame(height: 46)
            .background(H.panel2, in: RoundedRectangle(cornerRadius: 12))
            if let e = st.searchErr { Text(e).font(.system(size: 11.5)).foregroundStyle(H.danger) }
            if st.hits != nil && st.hitsFor == st.query.trimmingCharacters(in: .whitespacesAndNewlines) {
                ForEach(st.hitNotes, id: \.self) { n in Text("ⓘ \(n.why)").font(.system(size: 11)).foregroundStyle(H.dim).lineLimit(2) }
            }
        }
    }
}

struct FilterChips: View {
    @Environment(AppState.self) private var st
    /// 사이드바는 줄바꿈, 목록 머리는 가로 스크롤
    var wrap = false
    /// 사이드바엔 폴더 트리가 따로 있어 폴더 칩을 뺀다
    var folderChip = true
    var body: some View {
        if wrap { Flow(spacing: 6) { chips } }
        else { ScrollView(.horizontal, showsIndicators: false) { HStack(spacing: 6) { chips } } }
    }
    @ViewBuilder private var chips: some View {
                let f = st.folder.flatMap { st.index?.folders[$0] }
                if folderChip || f != nil {
                    Chip(label: f.map { "\($0.icon ?? "📁") \($0.name) ✕" } ?? "폴더", on: f != nil, icon: f == nil ? "folder" : nil) {
                        if f != nil { st.folder = nil } else { st.sheet = "folders" }
                    }
                }
                Chip(label: dateLabel(st.date), on: st.date != "all", icon: "calendar") {
                    st.date = ["all": "today", "today": "7d", "7d": "30d"][st.date] ?? "all"
                }
                Chip(label: st.tags.isEmpty ? "태그" : "태그 \(st.tags.count)", on: !st.tags.isEmpty, icon: "tag") { st.sheet = "tags" }
                Chip(label: "북마크", on: st.onlyMarked, icon: "bookmark") { st.onlyMarked.toggle() }
                Chip(label: "cmux 열림", on: st.onlyLive) { st.onlyLive.toggle() }
                Chip(label: modeLabel(st.mode), icon: "magnifyingglass") {
                    st.mode = ["hybrid": "keyword", "keyword": "semantic"][st.mode] ?? "hybrid"
                    st.researchIfShown()
                }
                Chip(label: "내 프롬프트만", on: st.searchScope == "user", icon: "bubble.left") {
                    st.searchScope = st.searchScope == "user" ? "content" : "user"; st.researchIfShown()
                }
                Chip(label: "명령 포함", on: st.searchCmd, icon: "terminal") { st.searchCmd.toggle(); st.researchIfShown() }
                if st.filtered { Chip(label: "초기화", icon: "xmark") { st.clearFilters() } }
    }
}

// ───────────── 목록 화면(커버 레이아웃을 iPhone 한 칸으로) ─────────────

struct ListScreen: View {
    @Environment(AppState.self) private var st

    var body: some View {
        let rows = st.rows()
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 10) {
                Brand(); MachineLine(); SearchField(); FilterChips()
            }
            .padding(.horizontal, 14).padding(.vertical, 12)
            Rectangle().fill(H.border).frame(height: 1)
            ScrollViewReader { proxy in
                SessionList(rows: rows)
                    .overlay(alignment: .bottom) { EmptyView() }
                    .safeAreaInset(edge: .bottom, spacing: 0) {
                        VStack(spacing: 0) {
                            Rectangle().fill(H.border).frame(height: 1)
                            HStack(spacing: 0) {
                                TabBtn(icon: "list.bullet", label: "목록", on: true) { withAnimation { proxy.scrollTo("top", anchor: .top) } }
                                TabBtn(icon: "folder", label: "폴더", on: st.folder != nil) { st.sheet = "folders" }
                                TabBtn(icon: "tag", label: "태그", on: !st.tags.isEmpty) { st.sheet = "tags" }
                                TabBtn(icon: "arrow.up", label: "맨 위") { proxy.scrollTo("top", anchor: .top) }
                            }.background(H.bg)
                        }
                    }
            }
        }
        .background(H.bg)
    }
}

struct TabBtn: View {
    let icon: String, label: String
    var on = false
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            VStack(spacing: 3) {
                Image(systemName: icon).font(.system(size: 19))
                Text(label).font(.system(size: 11, weight: .semibold))
            }.foregroundStyle(on ? H.accent : H.dim).frame(maxWidth: .infinity).frame(height: 56).contentShape(Rectangle())
        }.buttonStyle(.plain).hoverEffect(.highlight)
    }
}

private struct Sec: Identifiable { let id: String; let label: String; let count: Int; var items: [(Sess, String?)] }

struct SessionList: View {
    @Environment(AppState.self) private var st
    let rows: [Row]
    /// 넓은 창 — 누르면 오른쪽 칸에 띄운다(없으면 NavigationLink 로 다음 화면)
    var pick: ((String) -> Void)? = nil

    private var sections: [Sec] {
        var out: [Sec] = []
        for r in rows {
            switch r {
            case .head(let l, let c, let k): out.append(Sec(id: k, label: l, count: c, items: []))
            case .item(let s, let sn):
                if out.isEmpty { out.append(Sec(id: "-", label: "", count: 0, items: [])) }
                out[out.count - 1].items.append((s, sn))
            }
        }
        return out
    }

    var body: some View {
        ScrollView {
            Color.clear.frame(height: 0).id("top")
            if st.index == nil {
                VStack(spacing: 10) {
                    Text(st.loading ? "목록을 받는 중…" : (st.loadErr ?? "목록이 없습니다")).font(.system(size: 13)).foregroundStyle(H.dim)
                    if !st.loading { Chip(label: "다시 받기", icon: "arrow.clockwise") { Task { await st.refresh() } } }
                }.padding(24)
            } else if rows.isEmpty {
                Text(st.searching ? "본문에서 찾는 중…" : "맞는 세션이 없습니다").font(.system(size: 13)).foregroundStyle(H.dim).padding(24)
            } else {
                LazyVStack(alignment: .leading, spacing: 0, pinnedViews: [.sectionHeaders]) {
                    ForEach(sections) { sec in
                        Section {
                            ForEach(sec.items, id: \.0.sid) { s, sn in
                                Group {
                                    if let pick {
                                        Button { pick(s.sid); st.listPos = s.sid } label: { SessionRow(s: s, snippet: sn, selected: st.sel == s.sid) }
                                    } else {
                                        NavigationLink(value: s.sid) { SessionRow(s: s, snippet: sn) }
                                    }
                                }
                                    .buttonStyle(.plain)
                                    .hoverEffect(.highlight)
                                    .contextMenu {
                                        Button(s.bookmarked ? "북마크 빼기" : "북마크") { Task { await st.toggleBookmark(s.sid) } }
                                        if st.ctl { Button("관제실에서 이어가기") { st.resume(s.sid, title: s.name) } }
                                    }
                            }
                        } header: {
                            if !sec.label.isEmpty {
                                Text("\(sec.label) (\(sec.count))").font(.system(size: 12, weight: .semibold)).foregroundStyle(H.dim)
                                    .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 16).padding(.vertical, 8)
                                    .background(H.panel2)
                            }
                        }
                    }
                }
                .scrollTargetLayout()
            }
        }
        // 배치가 바뀌어 목록을 새로 그려도 보던 자리에서 — 맨 위 행 sid 를 AppState 에 둔다(관찰 안 함)
        .scrollPosition(id: Binding(get: { st.listPos }, set: { st.listPos = $0 }), anchor: .top)
        .refreshable { await st.refresh() }
        .scrollDismissesKeyboard(.immediately)
    }
}

struct SessionRow: View {
    @Environment(AppState.self) private var st
    let s: Sess
    let snippet: String?
    var selected = false
    var body: some View {
        let live = st.live[s.sid]
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 6) {
                if let live { LiveLink(live: live, text: "\(live.machine.label) · \(live.statusLabel)") }
                else if let o = s.owner { Text("⏳ \(hostLabel(o))").font(.system(size: 11)).foregroundStyle(H.gold) }
                if s.type == "ghost" { Text("👻").font(.system(size: 11)) }
                Text(shortTime(s.at)).font(.system(size: 11.5)).foregroundStyle(H.dim)
                Spacer()
                if s.bookmarked { Image(systemName: "bookmark.fill").font(.system(size: 12)).foregroundStyle(H.accent) }
                Text(s.messageCount.formatted()).font(.system(size: 11)).foregroundStyle(H.dim)
                    .padding(.horizontal, 7).padding(.vertical, 1).background(H.panel2, in: Capsule())
            }
            Text(s.title).font(.system(size: 14, weight: s.name != nil ? .semibold : .regular)).foregroundStyle(H.text)
                .lineLimit(2).multilineTextAlignment(.leading)
            if let sn = snippet, !sn.trimmingCharacters(in: .whitespaces).isEmpty {
                Text(markSnippet(sn, st.hitTerms)).font(.system(size: 12)).foregroundStyle(H.dim).lineLimit(2)
                    .padding(.leading, 8).overlay(alignment: .leading) { Rectangle().fill(H.snippetBar).frame(width: 2) }
            }
            if !s.tags.isEmpty {
                Flow(spacing: 4, maxLines: 1) { ForEach(s.tags.prefix(5), id: \.self) { TagChip(t: $0) } }
            }
            if let f = s.folders.lazy.compactMap({ st.index?.folders[$0] }).first {
                HStack(spacing: 4) {
                    Image(systemName: "folder").font(.system(size: 11))
                    Text(f.name + (s.folders.count > 1 ? " 외 \(s.folders.count - 1)" : "")).font(.system(size: 11)).lineLimit(1)
                }.foregroundStyle(H.accent)
            }
        }
        .padding(.leading, 16).padding(.trailing, 14).padding(.vertical, 11)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(selected ? H.accentTint : H.bg)
        .overlay(alignment: .leading) { if selected { Rectangle().fill(H.accent).frame(width: 3) } }
        .overlay(alignment: .bottom) { Rectangle().fill(H.panel2).frame(height: 1) }
        .contentShape(Rectangle())
    }
}

/// 스니펫의 ⟪…⟫(서버 강조) 또는 서버가 해석한 단어들을 형광으로.
func markSnippet(_ s: String, _ terms: [String]) -> AttributedString {
    let src = s.replacingOccurrences(of: "\n", with: " ")
    if src.contains("⟪") {
        var out = AttributedString()
        var rest = Substring(src)
        while let a = rest.firstIndex(of: "⟪") {
            out += AttributedString(String(rest[..<a]))
            let after = rest[rest.index(after: a)...]
            guard let b = after.firstIndex(of: "⟫") else { out += AttributedString(String(rest[a...])); return out }
            var h = AttributedString(String(after[..<b])); h.backgroundColor = H.markBg; h.foregroundColor = H.text
            out += h
            rest = after[after.index(after: b)...]
        }
        out += AttributedString(String(rest))
        return out
    }
    let ts = Array(Set(termsLower(terms))).sorted { $0.count > $1.count }
    return highlight(AttributedString(src), ts, bg: H.markBg)
}

// ───────────── 폴더 트리 · 시트 ─────────────

struct FolderTree: View {
    @Environment(AppState.self) private var st
    var onPick: () -> Void = {}
    var body: some View {
        if let ix = st.index {
            let kids = Dictionary(grouping: ix.folders.values) { f in f.parent.flatMap { ix.folders[$0] != nil ? $0 : nil } ?? "" }
                .mapValues { $0.sorted { $0.name < $1.name } }
            let opened = st.openFolders
            let rows: [(Folder, Int)] = {
                var out: [(Folder, Int)] = []
                func walk(_ p: String, _ d: Int) {
                    for f in kids[p] ?? [] { out.append((f, d)); if opened.contains(f.id) { walk(f.id, d + 1) } }
                }
                walk("", 0); return out
            }()
            VStack(spacing: 2) {
                FolderRow(icon: "🗂️", name: "모든 세션", n: ix.items.count, color: nil, depth: 0, selected: st.folder == nil,
                          hasKids: false, open: false, onToggle: {}) { st.folder = nil; onPick() }
                ForEach(rows, id: \.0.id) { f, d in
                    FolderRow(icon: f.icon ?? "📁", name: f.name, n: f.count, color: hex(f.color), depth: d, selected: st.folder == f.id,
                              hasKids: !(kids[f.id] ?? []).isEmpty, open: st.openFolders.contains(f.id),
                              onToggle: { if st.openFolders.contains(f.id) { st.openFolders.remove(f.id) } else { st.openFolders.insert(f.id) } }) {
                        st.folder = st.folder == f.id ? nil : f.id; onPick()
                    }
                }
            }
        }
    }
}

private struct FolderRow: View {
    let icon: String, name: String, n: Int, color: Color?, depth: Int, selected: Bool, hasKids: Bool, open: Bool
    let onToggle: () -> Void, onClick: () -> Void
    var body: some View {
        HStack(spacing: 7) {
            Group {
                if hasKids { Image(systemName: open ? "chevron.down" : "chevron.right").font(.system(size: 11)).foregroundStyle(H.dim) }
                else { Color.clear }
            }.frame(width: 26, height: 26).contentShape(Rectangle()).onTapGesture { if hasKids { onToggle() } }
            if let color { RoundedRectangle(cornerRadius: 2).fill(color).frame(width: 8, height: 8) }
            Text(icon).font(.system(size: 13))
            Text(name).font(.system(size: 13, weight: selected ? .bold : .regular)).foregroundStyle(selected ? H.accent : H.text).lineLimit(1)
            Spacer(minLength: 0)
            Text("\(n)").font(.system(size: 11)).foregroundStyle(H.dim).padding(.horizontal, 7).padding(.vertical, 1).background(H.tertiary, in: Capsule())
        }
        .padding(.leading, CGFloat(4 + depth * 14)).padding(.trailing, 8).frame(minHeight: 40)
        .background(selected ? H.accentTint : Color.clear, in: RoundedRectangle(cornerRadius: 8))
        .contentShape(Rectangle()).hoverEffect(.highlight).onTapGesture(perform: onClick)
    }
}

struct SheetView: View {
    @Environment(AppState.self) private var st
    var body: some View {
        let which = st.sheet ?? ""
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    if which == "folders" {
                        Stats()
                        FolderTree { st.sheet = nil }
                    } else if which == "tags" {
                        let counts = Dictionary(grouping: st.index?.items.flatMap(\.tags) ?? [], by: { $0 }).mapValues(\.count)
                            .sorted { $0.value > $1.value }.prefix(80)
                        Flow(spacing: 6) {
                            ForEach(Array(counts), id: \.key) { t, n in
                                Chip(label: "\(t) \(n)", on: st.tags.contains(t)) { if st.tags.contains(t) { st.tags.remove(t) } else { st.tags.insert(t) } }
                            }
                        }
                    } else {
                        SettingsForm()
                    }
                }.padding(16)
            }
            .background(H.bg)
            .navigationTitle(which == "folders" ? "폴더" : which == "tags" ? "태그" : "설정")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if which == "tags" && !st.tags.isEmpty { ToolbarItem(placement: .topBarLeading) { Button("모두 해제") { st.tags = [] } } }
                ToolbarItem(placement: .topBarTrailing) { Button("닫기") { st.sheet = nil } }
            }
        }
        .presentationDetents(which == "settings" ? [.large] : [.medium, .large])
    }
}

struct Stats: View {
    @Environment(AppState.self) private var st
    var body: some View {
        if let ix = st.index {
            HStack {
                stat(compactNum(ix.items.count), "세션")
                stat(compactNum(ix.items.reduce(0) { $0 + $1.messageCount }), "메시지")
                stat("\(st.live.count)", "cmux 열림")
            }.padding(.bottom, 6)
        }
    }
    private func stat(_ v: String, _ l: String) -> some View {
        VStack(spacing: 1) {
            Text(v).font(.system(size: 17, weight: .bold)).foregroundStyle(H.accent)
            Text(l).font(.system(size: 10)).foregroundStyle(H.dim)
        }.frame(maxWidth: .infinity)
    }
}

/// 설정 — 에이전트 주소(홈맥·노트북)·테마·글자 크기. 값은 UserDefaults.
struct SettingsForm: View {
    @Environment(AppState.self) private var st
    @AppStorage(Settings.homeBaseKey) private var home = ""
    @AppStorage(Settings.laptopBaseKey) private var laptop = ""
    var body: some View {
        @Bindable var st = st
        VStack(alignment: .leading, spacing: 14) {
            field("홈맥 에이전트 주소", $home, Settings.defaultHome)
            field("노트북 에이전트 주소", $laptop, Settings.defaultLaptop)
            Text("https://호스트:8797 꼴로 넣습니다. 홈맥을 먼저 읽고, 안 되면 노트북을 읽습니다(Tailscale 필요). 한 대만 쓰면 홈맥 칸만 채우세요.")
                .font(.system(size: 11.5)).foregroundStyle(H.dim)
            Chip(label: "지금 다시 받기", icon: "arrow.clockwise") { Task { await st.refresh() } }
            Divider()
            Text("테마").font(.system(size: 13, weight: .semibold)).foregroundStyle(H.text)
            Picker("테마", selection: $st.theme) {
                Text("라이트").tag("light"); Text("다크").tag("dark"); Text("폰 설정").tag("system")
            }.pickerStyle(.segmented)
            Text("대화 글자 크기 \(Int((st.textScale * 100).rounded()))%").font(.system(size: 13, weight: .semibold)).foregroundStyle(H.text)
            Slider(value: $st.textScale, in: 0.85...1.6, step: 0.05)
            Divider()
            Text("관제실 앱 연동: " + (st.ctl ? "설치됨 — «이어가기»·살아 있음 배지 링크를 씁니다" : "없음 — 관제실 버튼을 숨깁니다"))
                .font(.system(size: 12)).foregroundStyle(H.dim)
            Text("빌드 \(buildStamp())").font(.system(size: 11)).foregroundStyle(H.muted)
        }
    }
    private func field(_ label: String, _ v: Binding<String>, _ def: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label).font(.system(size: 13, weight: .semibold)).foregroundStyle(H.text)
            TextField("", text: v, prompt: Text(def).foregroundStyle(H.muted)).font(.system(size: 14))
                .keyboardType(.URL).autocorrectionDisabled().textInputAutocapitalization(.never)
                .padding(10).background(H.panel2, in: RoundedRectangle(cornerRadius: 10))
        }
    }
}

func buildStamp() -> String {
    guard let u = Bundle.main.executableURL, let d = (try? FileManager.default.attributesOfItem(atPath: u.path))?[.modificationDate] as? Date else { return "?" }
    let f = DateFormatter(); f.dateFormat = "MM-dd HH:mm"; f.timeZone = TimeZone(identifier: "Asia/Seoul")
    return f.string(from: d)
}
