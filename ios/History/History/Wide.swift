import SwiftUI

// iPad·넓은 창 배치 — 안드로이드 MainActivity.kt(Portrait·Landscape·Sidebar·Detail)와 core Split.kt(SplitPane·Rail) 를 옮겼다.
// 배치는 기기 종류가 아니라 **지금 창 폭**으로 가른다(Stage Manager·Split View 로 창이 좁아질 수 있다).
//   폭 < 700pt 또는 가로 크기 등급 compact → one   한 칸(iPhone 배치: 목록 → 대화)
//   700 ≤ 폭 < 1100pt, 또는 세로로 긴 창   → two   목록 | 대화          (폴드 펼침 세로)
//   폭 ≥ 1100pt 이고 가로로 긴 창          → three 사이드바 | 목록 | 대화 (폴드 펼침 가로)

enum Lay {
    static let two: CGFloat = 700
    static let three: CGFloat = 1100
    /// 칸 경계 레일 폭(안드로이드 RAIL 14dp — 손가락·포인터용으로 조금 넓게)
    static let rail: CGFloat = 16
    /// 이 폭 밑으로 끌면 칸이 접힌다(안드로이드 FOLD 120)
    static let fold: CGFloat = 120
    /// 대화 본문 칸의 최대 폭 — 넓은 창에서 글줄이 끝까지 늘어나지 않게
    static let read: CGFloat = 860

    static func of(width w: CGFloat, height h: CGFloat, compact: Bool) -> String {
        if compact || w < two { return "one" }
        if w < three || w < h { return "two" }
        return "three"
    }
}

/// 루트 — 폭을 재서 배치를 고른다. DEBUG 의 «-qaWidth <pt> [-qaHeight <pt>]» 는 루트를 그 크기로 그려(화면보다 크면 줄여서) 보여 준다.
struct LayoutRoot: View {
    @Environment(AppState.self) private var st
    @Environment(\.horizontalSizeClass) private var hsc
    let active: Bool

    #if DEBUG
    @State private var qaW: CGFloat = CGFloat(UserDefaults.standard.double(forKey: "qaWidth"))
    #endif

    var body: some View {
        #if DEBUG
        if qaW > 0 {
            GeometryReader { g in
                let qh = CGFloat(UserDefaults.standard.double(forKey: "qaHeight"))
                // 화면보다 넓은 폭(1366 가로 근사)은 높이를 화면 폭으로 두고 통째로 줄인다 — 가로로 돌린 화면을 세로 화면 안에 축소해 그린 것
                let h = qh > 0 ? qh : (qaW > g.size.width ? g.size.width : g.size.height)
                let k = min(1, g.size.width / qaW, g.size.height / h)
                inner(w: qaW, h: h, compact: qaW < Lay.two)
                    .frame(width: qaW, height: h)
                    .environment(\.horizontalSizeClass, qaW < Lay.two ? .compact : .regular)
                    .overlay(Rectangle().stroke(Color.orange, lineWidth: 2))
                    .scaleEffect(k, anchor: .topLeading)
                    .frame(width: g.size.width, height: g.size.height, alignment: .topLeading)
            }
            .background(Color.gray.opacity(0.35))
            .task {
                // -qaWidth2 <pt> -qaWidthAt <초>: 그 초 뒤 폭을 바꾼다(회전·창 크기 변화 때 상태가 남는지 보기)
                let ud = UserDefaults.standard
                let w2 = ud.double(forKey: "qaWidth2"), at = ud.double(forKey: "qaWidthAt")
                if w2 > 0 && at > 0 { try? await Task.sleep(nanoseconds: UInt64(at * 1e9)); qaW = CGFloat(w2) }
            }
        } else { real }
        #else
        real
        #endif
    }

    private var real: some View {
        GeometryReader { g in inner(w: g.size.width, h: g.size.height, compact: hsc == .compact) }
    }

    @ViewBuilder
    private func inner(w: CGFloat, h: CGFloat, compact: Bool) -> some View {
        let l = Lay.of(width: w, height: h, compact: compact)
        Group {
            switch l {
            case "one": NarrowRoot(active: active)
            case "two": TwoPane(active: active, w: w)
            default: ThreePane(active: active, w: w)
            }
        }
        .onAppear { st.onLayout(l) }
        .onChange(of: l) { _, v in st.onLayout(v) }
    }
}

/// 한 칸 — iPhone 배치 그대로(NavigationStack: 목록 → 대화).
struct NarrowRoot: View {
    @Environment(AppState.self) private var st
    let active: Bool
    var body: some View {
        @Bindable var st = st
        NavigationStack(path: $st.path) {
            ListScreen()
                .navigationDestination(for: String.self) { sid in ConvScreen(sid: sid, active: active) }
                .toolbar(.hidden, for: .navigationBar)
        }
        .onChange(of: st.path) { _, p in if let s = p.last { st.sel = s } }
    }
}

// ───────────── 펼침 세로 — 목록 | 대화 ─────────────

struct TwoPane: View {
    @Environment(AppState.self) private var st
    let active: Bool
    let w: CGFloat
    var body: some View {
        SplitPane(state: st.pane("list-port", 330), totalW: w, minW: 260, minRest: 400) {
            VStack(spacing: 0) {
                VStack(alignment: .leading, spacing: 10) {
                    Brand(); MachineLine(); SearchField(); FilterChips()
                }
                .padding(.horizontal, 14).padding(.vertical, 12).background(H.panel)
                Rectangle().fill(H.border).frame(height: 1)
                SessionList(rows: st.rows(), pick: { st.sel = $0 })
            }
            .background(H.bg)
        } rest: {
            Detail(active: active)
        }
    }
}

// ───────────── 펼침 가로 — 사이드바 | 목록 | 대화 ─────────────

struct ThreePane: View {
    @Environment(AppState.self) private var st
    let active: Bool
    let w: CGFloat
    var body: some View {
        SplitPane(state: st.pane("side-land", 270), totalW: w, minW: 210, minRest: 400 + Lay.rail + 260) {
            Sidebar()
        } rest: {
            GeometryReader { g in
                SplitPane(state: st.pane("list-land", 330), totalW: g.size.width, minW: 260, minRest: 400) {
                    VStack(spacing: 0) {
                        let f = st.folder.flatMap { st.index?.folders[$0] }
                        HStack(spacing: 6) {
                            Text((f.map { "\($0.icon ?? "📁") \($0.name)" } ?? "모든 세션") + " · \(st.rows().reduce(0) { if case .item = $1 { return $0 + 1 } else { return $0 } })")
                                .font(.system(size: 12, weight: .semibold)).foregroundStyle(H.dim).lineLimit(1)
                            Spacer(minLength: 0)
                            if st.filtered { Chip(label: "초기화", icon: "xmark", h: 26) { st.clearFilters() } }
                        }
                        .padding(.horizontal, 14).frame(height: 40).background(H.panel2)
                        SessionList(rows: st.rows(), pick: { st.sel = $0 })
                    }
                    .background(H.bg)
                } rest: {
                    Detail(active: active)
                }
            }
        }
    }
}

/// 사이드바 — 브랜드·맥 줄·통계·검색·필터(줄바꿈)·폴더 트리(안드로이드 Sidebar).
struct Sidebar: View {
    @Environment(AppState.self) private var st
    var body: some View {
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 10) {
                Brand(); MachineLine(); Stats(); SearchField(); FilterChips(wrap: true, folderChip: false)
            }
            .padding(.horizontal, 14).padding(.vertical, 12)
            Rectangle().fill(H.border).frame(height: 1)
            ScrollView {
                VStack(alignment: .leading, spacing: 4) {
                    Text("폴더").font(.system(size: 12, weight: .semibold)).foregroundStyle(H.dim).padding(.leading, 8)
                    FolderTree()
                }.padding(8)
            }
        }
        .background(H.panel)
    }
}

/// 오른쪽 대화 칸 — 고른 세션이 없으면 안내.
struct Detail: View {
    @Environment(AppState.self) private var st
    let active: Bool
    var body: some View {
        if let sid = st.sel {
            ConvScreen(sid: sid, active: active, wide: true).id(sid)
        } else {
            VStack(spacing: 8) {
                Image(systemName: "bubble.left.and.bubble.right").font(.system(size: 36)).foregroundStyle(H.muted)
                Text("왼쪽 목록에서 세션을 고르세요").font(.system(size: 14)).foregroundStyle(H.dim)
                Text("⌥↓ 다음 세션 · ⇧⌘F 세션 검색 · ⌘R 새로 고침").font(.system(size: 12)).foregroundStyle(H.muted)
                Text("빌드 \(buildStamp())").font(.system(size: 11)).foregroundStyle(H.muted)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity).background(H.panel)
        }
    }
}

// ───────────── 칸 | 레일 | 나머지 (core Split.kt) ─────────────

/// 레일 — **탭 = 접기/펼치기, 좌우로 끌기 = 폭 조절**. foldBelow 밑으로 끌면 접히고, 접힌 레일을 오른쪽으로 끌면 다시 펼친다.
/// 나머지 칸에는 최소 minRest 를 남긴다. 폭·접힘은 UserDefaults 에 남아 회전·창 크기 변화·재실행 뒤에도 그대로다.
struct SplitPane<P: View, R: View>: View {
    let state: PaneState
    let totalW: CGFloat
    var minW: CGFloat = 260
    var foldBelow: CGFloat = Lay.fold
    var minRest: CGFloat = 320
    @ViewBuilder let pane: () -> P
    @ViewBuilder let rest: () -> R
    @State private var startW: CGFloat?

    var body: some View {
        let maxW = max(minW, totalW - Lay.rail - minRest)
        let shownW = min(max(state.w, minW), maxW)
        HStack(spacing: 0) {
            if !state.folded { pane().frame(width: shownW) }
            rail(maxW: maxW)
            rest().frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private func rail(maxW: CGFloat) -> some View {
        VStack(spacing: 0) {
            Text(state.folded ? "›" : "‹").font(.system(size: 18, weight: .bold)).foregroundStyle(H.accent).padding(.top, 10)
            Spacer()
            VStack(spacing: 4) {
                ForEach(0..<5, id: \.self) { _ in Circle().fill(state.dragging ? H.accent : H.dim.opacity(0.5)).frame(width: 4, height: 4) }
            }
            Spacer()
        }
        .frame(width: Lay.rail).frame(maxHeight: .infinity)
        // 배경·경계선은 아래 안전 영역(홈 막대)까지 — 칸 경계가 화면 끝까지 이어 보이게
        .background {
            let line = state.dragging ? H.accent.opacity(0.5) : H.border
            HStack(spacing: 0) {
                line.frame(width: 1)
                (state.dragging ? H.accentTint : H.panel)
                line.frame(width: 1)
            }.ignoresSafeArea(edges: .bottom)
        }
        .contentShape(Rectangle())
        .hoverEffect(.highlight)
        .onTapGesture { withAnimation(.easeOut(duration: 0.18)) { state.toggle() } }
        .gesture(DragGesture(minimumDistance: 3, coordinateSpace: .global)
            .onChanged { v in
                // 시작 폭은 누른 순간의 값으로 — 직전 끌기로 바뀐 폭에서 이어 간다
                if startW == nil { startW = state.folded ? 0 : min(max(state.w, minW), maxW); state.dragging = true }
                let w = min(max((startW ?? 0) + v.translation.width, 0), maxW)
                if w >= foldBelow { state.folded = false; state.w = max(w, minW) } else { state.folded = true }
            }
            .onEnded { _ in
                state.dragging = false; startW = nil
                state.w = min(max(state.w, minW), maxW)
                state.save()
            })
        .accessibilityLabel(state.folded ? "칸 펼치기" : "칸 접기")
        .accessibilityAddTraits(.isButton)
    }
}

// ───────────── 하드웨어 키보드 명령(메뉴 막대·⌘ 길게 눌러 보이는 목록) ─────────────

struct HistoryCommands: Commands {
    let st: AppState
    var body: some Commands {
        CommandMenu("기록") {
            Button("새로 고침") { Task { await st.refresh() } }.keyboardShortcut("r", modifiers: .command)
            Button("세션 검색") { st.focusSearch += 1 }.keyboardShortcut("f", modifiers: [.command, .shift])
            Divider()
            Button("다음 세션") { st.step(1) }.keyboardShortcut(.downArrow, modifiers: .option)
            Button("이전 세션") { st.step(-1) }.keyboardShortcut(.upArrow, modifiers: .option)
            Button("목록으로") {
                if st.layout == "one" { if !st.path.isEmpty { st.path.removeLast() } } else { st.sel = nil }
            }.keyboardShortcut("[", modifiers: .command)
            Divider()
            Button("폴더") { st.sheet = "folders" }.keyboardShortcut("o", modifiers: [.command, .shift])
            Button("태그") { st.sheet = "tags" }.keyboardShortcut("t", modifiers: [.command, .shift])
            Button("설정") { st.sheet = "settings" }.keyboardShortcut(",", modifiers: .command)
        }
        CommandMenu("대화") {
            Button("대화에서 찾기") { if st.openSid == nil { st.focusSearch += 1 } else { st.send("find") } }.keyboardShortcut("f", modifiers: .command)
            Button("다음 결과") { st.send("next") }.keyboardShortcut("g", modifiers: .command)
            Button("이전 결과") { st.send("prev") }.keyboardShortcut("g", modifiers: [.command, .shift])
            Button("찾기·시트 닫기") { if st.sheet != nil { st.sheet = nil } else { st.send("closeFind") } }.keyboardShortcut(.escape, modifiers: [])
            Divider()
            Button("맨 아래(따라보기)") { st.send("bottom") }.keyboardShortcut(.downArrow, modifiers: .command)
            Button("맨 위") { st.send("top") }.keyboardShortcut(.upArrow, modifiers: .command)
            Button("북마크") { if let s = st.openSid { Task { await st.toggleBookmark(s) } } }.keyboardShortcut("b", modifiers: .command)
            Divider()
            Button("글자 크게") { st.textScale = min(1.6, ((st.textScale + 0.1) * 20).rounded() / 20) }.keyboardShortcut("=", modifiers: .command)
            Button("글자 작게") { st.textScale = max(0.85, ((st.textScale - 0.1) * 20).rounded() / 20) }.keyboardShortcut("-", modifiers: .command)
            Button("글자 기본") { st.textScale = 1 }.keyboardShortcut("0", modifiers: .command)
            Button("도구 줄 보이기") { st.showTools.toggle() }.keyboardShortcut("t", modifiers: [.command, .option])
            Button("시스템 칩 보이기") { st.showSys.toggle() }.keyboardShortcut("y", modifiers: [.command, .option])
        }
        CommandMenu("칸") {
            Button("사이드바 접기·펼치기") { withAnimation { st.pane("side-land", 270).toggle() } }.keyboardShortcut("s", modifiers: [.command, .control])
            Button("목록 칸 접기·펼치기") {
                withAnimation { st.pane(st.layout == "three" ? "list-land" : "list-port", 330).toggle() }
            }.keyboardShortcut("l", modifiers: [.command, .control])
        }
    }
}
