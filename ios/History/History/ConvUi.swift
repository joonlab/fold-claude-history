import SwiftUI

enum CRow: Identifiable {
    case one(Msg, head: Bool, key: String)
    case tools([Msg], key: String)
    var id: String { switch self { case .one(_, _, let k), .tools(_, let k): return k } }
}

private func baseKey(_ m: Msg) -> String { m.id ?? "h\(m.ts ?? 0):\((m.text ?? m.name ?? "").hashValue)" }

/// 연속 도구는 한 줄로 접고, Claude 가 이어서 말하는 동안은 머리를 한 번만. 행 키는 위치와 무관하게.
func rowsOf(_ items: [Msg]) -> [CRow] {
    var out: [CRow] = [], run: [Msg] = [], claudeTurn = false
    var seq: [String: Int] = [:], used = Set<String>()
    func uniq(_ k: String) -> String {
        if used.insert(k).inserted { return k }
        var n = 2
        while !used.insert("\(k)#\(n)").inserted { n += 1 }
        return "\(k)#\(n)"
    }
    func flush() { if !run.isEmpty { out.append(.tools(run, key: uniq("t-" + baseKey(run[0])))); run = [] } }
    for m in items {
        if m.kind == "tool" { run.append(m); continue }
        flush()
        let head = (m.kind == "assistant" || m.kind == "question") ? !claudeTurn : true
        claudeTurn = m.kind == "assistant" || m.kind == "question"
        let b = baseKey(m) + ":" + m.kind
        let k = seq[b, default: 0]; seq[b] = k + 1
        out.append(.one(m, head: head, key: uniq("\(b):\(k)")))
    }
    flush()
    return out
}

private func rowText(_ r: CRow) -> String {
    switch r {
    case .one(let m, _, _):
        if m.kind == "question" {
            var s = ""
            for q in m.questions ?? [] { s += q.question + "\n" + q.options.joined(separator: "\n") + "\n" }
            return s + (m.answer ?? "")
        }
        return m.text ?? ""
    case .tools(let ts, _): return ts.map { ($0.name ?? "") + " " + ($0.summary ?? "") }.joined(separator: "\n")
    }
}

/// 대화 화면 — 머리(제목·메타·태그·설명·폴더·살아 있음) + 뒤에서부터 페이지로 읽는 대화 + 아래 막대.
struct ConvScreen: View {
    @Environment(AppState.self) private var st
    @Environment(\.dismiss) private var dismiss
    let sid: String
    let active: Bool
    /// 넓은 창의 오른쪽 칸 — 뒤로 버튼·아래 막대 대신 머리에 찾기·북마크(ConvUi.kt cover=false)
    var wide = false

    @State private var settled = false
    @State private var placed = false
    @State private var atBottom = true
    @State private var pinchBase: Double?
    @State private var showPinch = false
    @State private var findQ = ""
    @State private var topVisible = false
    @State private var findFocus = 0

    var body: some View {
        let cv = st.conv(sid)
        let s = st.sess(sid)
        let live = st.live[sid]
        let rows = rowsOf(cv.items.filter { (st.showTools || $0.kind != "tool") && (st.showSys || !$0.sysLike) })
        let q = (cv.find ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let terms = termsLower(parseSearchQuery(q).0)
        let hay = terms.isEmpty ? [] : rows.map { nfc(rowText($0)).lowercased() }
        let matches = terms.isEmpty ? [] : hay.indices.filter { i in terms.allSatisfy { hay[i].contains($0) } }
        // 앞 페이지가 붙어 결과 순번이 밀려도 보던 결과(행 키)를 계속 가리킨다(ConvUi.kt findKey)
        let matchKeys = matches.map { rows[$0].id }
        let keyAt = cv.findKey.flatMap { matchKeys.firstIndex(of: $0) }
        let curRow = matches.isEmpty ? -1 : matches[min(max(keyAt ?? cv.findAt, 0), matches.count - 1)]
        let sc = st.textScale

        ScrollViewReader { proxy in
            VStack(spacing: 0) {
                header(cv: cv, s: s, live: live, matches: matches, proxy: proxy, rows: rows)
                Rectangle().fill(H.border).frame(height: 1)
                ZStack {
                    ScrollView {
                        LazyVStack(spacing: 12) {
                            TopLoader(cv: cv) { Task { await olderKeep(cv, rows: rows, proxy: proxy) } }
                                .id("top")
                                .onAppear { topVisible = true }
                                .onDisappear { topVisible = false }
                            ForEach(Array(rows.enumerated()), id: \.element.id) { i, r in
                                ChatRow(r: r, current: i == curRow, terms: terms).id(r.id)
                            }
                            Color.clear.frame(height: 12).id("bottom")
                                .onAppear { atBottom = true; if settled { cv.follow = true; cv.unseen = 0 } }
                                .onDisappear { atBottom = false; if settled { cv.follow = false; cv.unfollowAt = Date() } }
                        }
                        .scrollTargetLayout()
                        .environment(\.textScale, sc)
                        // 넓은 창에서도 글줄이 끝까지 늘어나지 않게 — 본문 칸은 최대 860pt, 가운데
                        .frame(maxWidth: Lay.read)
                        .frame(maxWidth: .infinity)
                    }
                    .scrollPosition(id: Binding(get: { cv.posKey }, set: { cv.posKey = $0 }), anchor: .top)
                    .background(H.panel)
                    .simultaneousGesture(MagnifyGesture()
                        .onChanged { v in
                            if pinchBase == nil { pinchBase = st.textScale }
                            st.textScale = min(1.6, max(0.85, ((pinchBase ?? 1) * v.magnification * 20).rounded() / 20))
                            showPinch = true
                        }
                        .onEnded { _ in pinchBase = nil; Task { try? await Task.sleep(nanoseconds: 700_000_000); showPinch = false } })

                    if let e = cv.err {
                        VStack {
                            Text(cv.loaded ? "\(e)  ✕" : e).font(.system(size: 12)).foregroundStyle(H.danger)
                                .padding(.horizontal, 10).padding(.vertical, 6).background(H.bg, in: RoundedRectangle(cornerRadius: 8))
                                .onTapGesture {
                                    cv.err = nil
                                    if !cv.loaded { Task { _ = await cv.open(prefer: live?.machine ?? st.source, live: live != nil); await toBottom(proxy); settled = cv.loaded } }
                                }
                            Spacer()
                        }.padding(10)
                    }
                    if !cv.loaded && cv.err == nil { Text("대화를 읽는 중…").font(.system(size: 13)).foregroundStyle(H.dim) }
                    if showPinch {
                        Text("글자 \(Int((st.textScale * 100).rounded()))%").font(.system(size: 14, weight: .semibold)).foregroundStyle(.white)
                            .padding(.horizontal, 16).padding(.vertical, 9).background(H.accent.opacity(0.92), in: Capsule())
                    }
                    VStack {
                        Spacer()
                        FollowPill(cv: cv, live: live != nil) {
                            cv.follow = true; cv.unseen = 0
                            withAnimation { proxy.scrollTo("bottom", anchor: .bottom) }
                        }.padding(.bottom, 14)
                    }
                }
                if !wide {
                Rectangle().fill(H.border).frame(height: 1)
                HStack(spacing: 0) {
                    TabBtn(icon: "list.bullet", label: "목록") { dismiss() }
                    TabBtn(icon: "magnifyingglass", label: "대화 찾기", on: cv.find != nil) { cv.changeFind(cv.find == nil ? "" : nil); findQ = cv.find ?? "" }
                    TabBtn(icon: s?.bookmarked == true ? "bookmark.fill" : "bookmark", label: "북마크", on: s?.bookmarked == true) {
                        Task { await st.toggleBookmark(sid) }
                    }
                    TabBtn(icon: "arrow.down", label: "맨 아래") {
                        cv.follow = true; cv.unseen = 0
                        withAnimation { proxy.scrollTo("bottom", anchor: .bottom) }
                    }
                }.background(H.bg)
                }
            }
            .background(H.bg)
            .toolbar(.hidden, for: .navigationBar)
            // 처음 열기·앱으로 돌아옴 — 못 열었으면 다시, 열어 둔 대화면 그 사이 늘어난 꼬리
            .task(id: "\(active)-\(live?.machine.key ?? "-")") {
                guard active else { return }
                let first = !cv.loaded
                // 이미 읽은 대화를 새로 그릴 때(회전·창 크기 변화로 배치가 바뀜) — 보던 자리로
                if !first && !placed {
                    placed = true
                    if !cv.follow, let t = cv.unfollowAt, Date().timeIntervalSince(t) < 2 { cv.follow = true }
                    if !cv.follow, let k = cv.posKey {
                        for _ in 0..<3 { try? await Task.sleep(nanoseconds: 60_000_000); proxy.scrollTo(k, anchor: .top) }
                    } else {
                        await toBottom(proxy)
                        // 앞 화면이 늦게 내려가며(NavigationStack 전환) 맨 아래 줄 onDisappear 가 따라보기를 다시 끌 수 있다 — 한 번 더 켠다
                        try? await Task.sleep(nanoseconds: 500_000_000)
                        cv.follow = true; cv.unseen = 0
                        await toBottom(proxy)
                    }
                }
                let n = await cv.open(prefer: live?.machine ?? st.source, live: live != nil)
                if first { placed = true; if cv.loaded { await toBottom(proxy) } }
                else if n > 0 { if cv.follow { await toBottom(proxy) } else { cv.unseen += n } }
                try? await Task.sleep(nanoseconds: 400_000_000)
                settled = cv.loaded
            }
            // 실시간 따라보기 — 살아 있는 세션만 4초마다 꼬리를 다시 받는다
            .task(id: "\(active)-\(live != nil)") {
                while active && live != nil && !Task.isCancelled {
                    try? await Task.sleep(nanoseconds: 4_000_000_000)
                    if !cv.loaded || Task.isCancelled { continue }
                    let n = await cv.poll()
                    if cv.follow { if n > 0 { await toBottom(proxy) } } else { cv.unseen += n }
                }
            }
            // 맨 위에 닿으면 앞 페이지를 저절로 붙인다 — 조건이 바뀔 때마다 다시 본다(ConvUi.kt snapshotFlow).
            // 첫 페이지가 화면에 다 들어가는 짧은 대화도 settled 가 켜지는 순간 불린다.
            .task(id: "\(settled)-\(cv.loaded)-\(topVisible)-\(cv.atStart)-\(cv.olderErr == nil)-\(cv.loadingAll)-\(cv.items.count)") {
                guard active, settled, cv.loaded, topVisible, !cv.atStart, cv.olderErr == nil, !cv.loadingAll, !cv.loadingOlder else { return }
                await olderKeep(cv, rows: rows, proxy: proxy)
            }
            // 하드웨어 키보드 명령 — 지금 보이는 대화만 받는다
            .onChange(of: st.keyCmd) { _, c in
                guard let c, st.openSid == sid else { return }
                switch c.name {
                case "find": if cv.find == nil { cv.changeFind("") }; findQ = cv.find ?? ""; findFocus += 1
                case "next": jump(cv, cv.findAt + 1, matches: matches, rows: rows, proxy: proxy)
                case "prev": jump(cv, cv.findAt - 1, matches: matches, rows: rows, proxy: proxy)
                case "closeFind": if cv.find != nil { cv.changeFind(nil) } else if !wide { dismiss() }
                case "bottom": cv.follow = true; cv.unseen = 0; withAnimation { proxy.scrollTo("bottom", anchor: .bottom) }
                case "top": cv.follow = false; withAnimation { proxy.scrollTo("top", anchor: .top) }
                default: break
                }
            }
            .onChange(of: matchKeys) { _, ks in
                if let k = cv.findKey, let at = ks.firstIndex(of: k), at != cv.findAt { cv.findAt = at }
            }
            // 찾기어를 치면(잠깐 멈춘 뒤) 첫 결과로
            .task(id: "\(q)|\(matches.isEmpty)") {
                guard !q.isEmpty, !matches.isEmpty, !cv.findMoved else { return }
                try? await Task.sleep(nanoseconds: 250_000_000)
                if Task.isCancelled { return }
                jump(cv, 0, matches: matches, rows: rows, proxy: proxy)
                // QA 훅 — -qaFindStep <n>: ↓ 를 n 번 · -qaLoadAll <초>: 그 초 뒤 «앞부분까지 불러와 찾기»(실행 인자만, 저장 안 됨)
                let ud = UserDefaults.standard
                guard ud.string(forKey: "qaOpen") == sid, !cv.qaDone else { return }
                cv.qaDone = true
                for _ in 0..<ud.integer(forKey: "qaFindStep") { jump(cv, cv.findAt + 1, matches: matches, rows: rows, proxy: proxy) }
                let wait = ud.double(forKey: "qaLoadAll")
                if wait > 0 { try? await Task.sleep(nanoseconds: UInt64(wait * 1e9)); cv.loadAll() }
            }
        }
    }

    private func jump(_ cv: Conv, _ k: Int, matches: [Int], rows: [CRow], proxy: ScrollViewProxy) {
        guard !matches.isEmpty else { return }
        cv.findAt = !cv.findMoved ? 0 : ((k % matches.count) + matches.count) % matches.count
        cv.findMoved = true
        cv.follow = false
        let key = rows[matches[cv.findAt]].id
        cv.findKey = key
        withAnimation { proxy.scrollTo(key, anchor: .center) }
    }

    private func toBottom(_ proxy: ScrollViewProxy) async {
        for _ in 0..<4 {
            try? await Task.sleep(nanoseconds: 60_000_000)
            proxy.scrollTo("bottom", anchor: .bottom)
        }
    }

    /// 앞 페이지 붙이기 — 붙인 뒤 보던 첫 행에 그대로 머문다.
    private func olderKeep(_ cv: Conv, rows: [CRow], proxy: ScrollViewProxy) async {
        let firstKey = rows.first?.id
        guard await cv.older() else { return }
        if let k = firstKey {
            try? await Task.sleep(nanoseconds: 30_000_000)
            proxy.scrollTo(k, anchor: .top)
        }
    }

    @ViewBuilder
    private func header(cv: Conv, s: Sess?, live: LiveRow?, matches: [Int], proxy: ScrollViewProxy, rows: [CRow]) -> some View {
        @Bindable var st = st
        VStack(alignment: .leading, spacing: 7) {
            HStack(alignment: .top, spacing: 8) {
                if !wide { IconBtn(icon: "chevron.left", size: 44) { dismiss() } }
                VStack(alignment: .leading, spacing: 2) {
                    Text(s?.title ?? sid).font(.system(size: 15.5, weight: .bold)).foregroundStyle(H.text).lineLimit(wide ? 3 : 2)
                    Text([s.map { "\($0.messageCount.formatted()) messages" } ?? "", s?.project, s.map { sizeText($0.fileSize) }, cv.machine.map { "\($0.label)에서 읽음" }]
                        .compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · "))
                        .font(.system(size: 11.5)).foregroundStyle(H.dim).lineLimit(1)
                }
                Spacer(minLength: 0)
                Menu {
                    Button("가− 작게") { st.textScale = max(0.85, ((st.textScale - 0.1) * 20).rounded() / 20) }
                    Button("가+ 크게") { st.textScale = min(1.6, ((st.textScale + 0.1) * 20).rounded() / 20) }
                    Button("기본 100%") { st.textScale = 1 }
                } label: {
                    Text("가").font(.system(size: 16, weight: .bold)).foregroundStyle(H.text)
                        .frame(width: 40, height: 40).background(H.panel2, in: RoundedRectangle(cornerRadius: 10))
                }
            }
            if let s, s.name != nil || !s.tags.isEmpty {
                Flow(spacing: 4, maxLines: 2) {
                    if s.name != nil { TagChip(t: "named", named: true) }
                    ForEach(s.tags, id: \.self) { TagChip(t: $0) }
                }
            }
            if let s { MetaBlock(s: s) }
            HStack(spacing: 6) {
                if let live { LiveLink(live: live, text: "\(live.machine.label) cmux · \(live.statusLabel)") }
                else if let o = s?.owner { Text("⏳ \(hostLabel(o)) 진행 중").font(.system(size: 11.5)).foregroundStyle(H.gold) }
                if st.ctl && live == nil { Chip(label: "이어가기", icon: "play.fill", h: 32) { st.resume(sid, title: s?.name) } }
                Spacer(minLength: 0)
                Chip(label: "도구", on: st.showTools, h: 32) { st.showTools.toggle() }
                Chip(label: "시스템", on: st.showSys, h: 32) { st.showSys.toggle() }
                if wide {
                    IconBtn(icon: "magnifyingglass", on: cv.find != nil, size: 36) { cv.changeFind(cv.find == nil ? "" : nil); findQ = cv.find ?? "" }
                    IconBtn(icon: s?.bookmarked == true ? "bookmark.fill" : "bookmark", on: s?.bookmarked == true, size: 36) { Task { await st.toggleBookmark(sid) } }
                    IconBtn(icon: "arrow.down.to.line", size: 36) {
                        cv.follow = true; cv.unseen = 0
                        withAnimation { proxy.scrollTo("bottom", anchor: .bottom) }
                    }
                }
            }
            if cv.find != nil { FindBar(cv: cv, n: matches.count, findQ: $findQ, focusTick: findFocus) { k in jump(cv, k, matches: matches, rows: rows, proxy: proxy) } }
        }
        .padding(.horizontal, 12).padding(.vertical, 10)
        .frame(maxWidth: Lay.read, alignment: .leading)
        .frame(maxWidth: .infinity)
    }
}

/// 설명 · 폴더 — 한 줄로 접어 두고 누르면 펼친다(커버 목업 ③).
private struct MetaBlock: View {
    @Environment(AppState.self) private var st
    @Environment(\.dismiss) private var dismiss
    let s: Sess
    @State private var open = false
    @State private var full = false
    var body: some View {
        let folders = s.folders.compactMap { st.index?.folders[$0] }
        if s.description != nil || !folders.isEmpty {
            if !open {
                Text("▸ " + [s.description != nil ? "설명" : nil, folders.isEmpty ? nil : "폴더 \(folders.count)"].compactMap { $0 }.joined(separator: " · "))
                    .font(.system(size: 12.5)).foregroundStyle(H.dim).padding(.vertical, 4).onTapGesture { open = true }
            } else {
                VStack(alignment: .leading, spacing: 6) {
                    if let d = s.description {
                        Text(d).font(.system(size: 12.5)).foregroundStyle(H.text).lineLimit(full ? 40 : 3)
                            .padding(.leading, 12).padding(.trailing, 10).padding(.vertical, 7)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(H.panel, in: RoundedRectangle(cornerRadius: 8))
                            .overlay(alignment: .leading) { Rectangle().fill(H.accent).frame(width: 3) }
                            .onTapGesture { full.toggle() }
                    }
                    if !folders.isEmpty {
                        Flow(spacing: 6) {
                            ForEach(folders, id: \.id) { f in
                                HStack(spacing: 5) {
                                    Circle().fill(hex(f.color)).frame(width: 7, height: 7)
                                    Text("\(f.icon ?? "📁") \(f.name)").font(.system(size: 12)).foregroundStyle(H.text).lineLimit(1)
                                }
                                .padding(.horizontal, 9).padding(.vertical, 4)
                                .overlay(Capsule().stroke(H.border, lineWidth: 1))
                                .onTapGesture { st.folder = f.id; dismiss() }
                            }
                        }
                    }
                    Text("▴ 접기").font(.system(size: 12)).foregroundStyle(H.dim).onTapGesture { open = false }
                }
            }
        }
    }
}

/// 대화 안 찾기 막대. 안 불러온 앞부분이 남았으면 «앞부분까지 불러와 찾기».
private struct FindBar: View {
    let cv: Conv
    let n: Int
    @Binding var findQ: String
    var focusTick = 0
    let jump: (Int) -> Void
    @FocusState private var focused: Bool
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass").font(.system(size: 13)).foregroundStyle(H.dim)
                TextField("", text: $findQ, prompt: Text("대화에서 찾기 · 여러 단어 · \"구절\"").foregroundStyle(H.muted))
                    .font(.system(size: 16)).foregroundStyle(H.text).autocorrectionDisabled().textInputAutocapitalization(.never)
                    .focused($focused).submitLabel(.search).onSubmit { jump(cv.findAt + 1) }
                    .onChange(of: findQ) { _, v in cv.changeFind(v) }
                    .onAppear { findQ = cv.find ?? ""; focused = true }
                    .onChange(of: focusTick) { _, _ in focused = true }
                Text(n == 0 ? "0" : !cv.findMoved ? "\(n)" : "\(cv.findAt + 1)/\(n)").font(.system(size: 12)).foregroundStyle(H.dim)
                btn("arrow.up") { jump(cv.findAt - 1) }
                btn("arrow.down") { jump(cv.findAt + 1) }
                btn("xmark") { cv.changeFind(nil) }
            }
            .padding(.leading, 10).frame(height: 42).background(H.panel2, in: RoundedRectangle(cornerRadius: 10))
            if !(cv.find ?? "").trimmingCharacters(in: .whitespaces).isEmpty && cv.loaded && !cv.atStart {
                let (label, color): (String, Color) =
                    cv.loadingAll ? ("앞부분 불러오는 중 · 메시지 \(cv.items.count.formatted())개 — 눌러서 멈춤", H.dim) :
                    cv.olderErr != nil ? ("앞부분을 못 불러왔습니다 — 눌러서 다시", H.danger) :
                    ("불러온 범위에서만 찾았습니다 · ↑ 앞부분까지 불러와 찾기", H.accent)
                Text(label).font(.system(size: 12)).foregroundStyle(color).lineLimit(1)
                    .padding(.horizontal, 6).padding(.vertical, 4).frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
                    .onTapGesture { if cv.loadingAll { cv.stopAll() } else { cv.loadAll() } }
            }
        }
    }
    private func btn(_ i: String, _ a: @escaping () -> Void) -> some View {
        Button(action: a) { Image(systemName: i).font(.system(size: 14)).foregroundStyle(H.text).frame(width: 38, height: 38) }.buttonStyle(.plain)
    }
}

private struct TopLoader: View {
    let cv: Conv
    let onOlder: () -> Void
    @Environment(\.textScale) private var sc
    var body: some View {
        Group {
            if !cv.loaded { Color.clear.frame(height: 1) }
            else if cv.atStart { Text("대화의 처음입니다").font(.system(size: 12 * sc)).foregroundStyle(H.dim) }
            else {
                let label = cv.loadingOlder ? "불러오는 중…" :
                    cv.olderErr.map { "\($0) — 다시 시도" } ??
                    (cv.before == nil && cv.chainLeft > 0 ? "↑ 이어진 앞 파일 \(cv.chainLeft)개 — 불러오기" :
                     cv.before == nil ? "↑ 앞 파일 확인" : "↑ 이전 대화 불러오기")
                Text(label).font(.system(size: 12 * sc)).foregroundStyle(cv.olderErr != nil && !cv.loadingOlder ? H.danger : H.dim)
                    .padding(.horizontal, 14).padding(.vertical, 7).background(H.tertiary, in: Capsule())
                    .onTapGesture { if !cv.loadingOlder { onOlder() } }
            }
        }.frame(maxWidth: .infinity).padding(.top, 12)
    }
}

private struct FollowPill: View {
    let cv: Conv
    let live: Bool
    let onTap: () -> Void
    var body: some View {
        let label: String? = !cv.follow && cv.unseen > 0 ? "새 메시지 \(cv.unseen) ↓" : !cv.follow ? "맨 아래 ↓" : live ? "실시간 따라보기 켜짐" : nil
        if let label {
            HStack(spacing: 6) {
                if live { Image(systemName: "eye").font(.system(size: 13)) }
                Text(label).font(.system(size: 12.5, weight: .semibold))
            }
            .foregroundStyle(H.bg).padding(.horizontal, 14).frame(height: 36).background(H.text, in: Capsule())
            .onTapGesture(perform: onTap)
        }
    }
}

// ───────────── 대화 한 줄 ─────────────

struct ChatRow: View {
    let r: CRow
    let current: Bool
    var terms: [String] = []
    @Environment(\.textScale) private var sc

    var body: some View {
        switch r {
        case .tools(let ts, _): ToolGroup(tools: ts, current: current, sc: sc)
        case .one(let m, let head, _):
            let human = m.kind == "user" || m.humanCommand
            if human {
                VStack(alignment: .trailing, spacing: 4) {
                    label(m.kind == "command" ? "User · 명령" : m.queued ? "User · 작업 중에 보냄" : "User", H.accent, msgTime(m.ts))
                    Text(plainHL(m.text ?? "", terms, size: 14 * sc)).foregroundStyle(H.onAccent).lineSpacing(5 * sc)
                        .textSelection(.enabled)
                        .padding(.horizontal, 13).padding(.vertical, 10)
                        .background(H.accent, in: UnevenRoundedRectangle(topLeadingRadius: 14, bottomLeadingRadius: 14, bottomTrailingRadius: 4, topTrailingRadius: 14))
                        .overlay(ring(14))
                        .frame(maxWidth: 560 * sc, alignment: .trailing)
                }
                .frame(maxWidth: .infinity, alignment: .trailing).padding(.horizontal, 14).padding(.leading, 30)
            } else if m.kind == "assistant" {
                HStack(alignment: .top, spacing: 8) {
                    if head {
                        Text("C").font(.system(size: 12 * sc, weight: .bold)).foregroundStyle(.white).frame(width: 26 * sc, height: 26 * sc).background(H.gold, in: Circle())
                    } else { Color.clear.frame(width: 26 * sc, height: 1) }
                    VStack(alignment: .leading, spacing: 4) {
                        if head { label("Claude", H.gold, msgTime(m.ts)) }
                        MarkdownText(text: m.text ?? "", size: 14 * sc, terms: terms)
                            .textSelection(.enabled)
                            .padding(.horizontal, 13).padding(.vertical, 10)
                            .background(H.bg, in: UnevenRoundedRectangle(topLeadingRadius: 14, bottomLeadingRadius: 4, bottomTrailingRadius: 14, topTrailingRadius: 14))
                            .overlay(UnevenRoundedRectangle(topLeadingRadius: 14, bottomLeadingRadius: 4, bottomTrailingRadius: 14, topTrailingRadius: 14).stroke(H.border, lineWidth: 1))
                            .overlay(ring(14))
                            .frame(maxWidth: 720 * sc, alignment: .leading)
                    }
                    Spacer(minLength: 0)
                }.padding(.leading, 12).padding(.trailing, 20)
            } else if m.kind == "question" {
                QuestionCard(m: m, terms: terms, sc: sc).overlay(ring(12)).padding(.leading, 46).padding(.trailing, 20)
            } else if m.kind == "divider" {
                HStack(spacing: 8) {
                    Rectangle().fill(H.border).frame(height: 1)
                    Text(m.text ?? "").font(.system(size: 11.5 * sc)).foregroundStyle(H.dim).fixedSize()
                    Rectangle().fill(H.border).frame(height: 1)
                }.padding(.horizontal, 16)
            } else {
                SysChip(m: m, terms: terms, current: current, sc: sc).padding(.horizontal, 16)
            }
        }
    }

    private func ring(_ r: CGFloat) -> some View {
        RoundedRectangle(cornerRadius: r).stroke(current ? H.findRing : .clear, lineWidth: 2)
    }

    private func label(_ who: String, _ c: Color, _ t: String) -> some View {
        (Text(who).foregroundColor(c).fontWeight(.semibold) + Text(t.isEmpty ? "" : " · \(t)").foregroundColor(H.dim)).font(.system(size: 11 * sc))
    }
}

private struct ToolGroup: View {
    let tools: [Msg]
    let current: Bool
    let sc: Double
    @State private var open0 = false
    var body: some View {
        let open = open0 || current
        let counts = Dictionary(grouping: tools, by: { $0.name ?? "?" })
        let order = tools.map { $0.name ?? "?" }.reduce(into: [String]()) { if !$0.contains($1) { $0.append($1) } }
        let names = order.map { n in counts[n]!.count > 1 ? "\(n) ×\(counts[n]!.count)" : n }.joined(separator: " · ")
        let pending = tools.contains { $0.status == "pending" }
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 6) {
                Image(systemName: open ? "chevron.down" : "chevron.right").font(.system(size: 10 * sc)).foregroundStyle(H.dim)
                Text("도구 \(tools.count)개 · \(names)" + (pending ? " · 실행 중" : "")).font(.system(size: 12 * sc))
                    .foregroundStyle(pending ? H.liveFg : H.dim).lineLimit(open ? 3 : 1)
            }
            if open {
                ForEach(Array(tools.enumerated()), id: \.offset) { _, t in
                    HStack(alignment: .top, spacing: 8) {
                        Text("\(t.status == "done" ? "✓" : t.status == "error" ? "✗" : t.status == "pending" ? "…" : "?") \(t.name ?? "")")
                            .foregroundStyle(t.status == "error" ? H.danger : H.text)
                        Text(t.summary ?? "").foregroundStyle(H.dim).lineLimit(4).textSelection(.enabled)
                    }.font(.system(size: 11.5 * sc, design: .monospaced))
                }
            }
        }
        .padding(.horizontal, 10).padding(.vertical, 7)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(H.bg, in: RoundedRectangle(cornerRadius: 8))
        .overlay(RoundedRectangle(cornerRadius: 8).stroke(current ? H.findRing : pending ? H.accent : H.border, lineWidth: current ? 2 : 1))
        .contentShape(Rectangle()).onTapGesture { open0 = !open }
        .padding(.leading, 46).padding(.trailing, 20)
    }
}

private struct QuestionCard: View {
    let m: Msg
    let terms: [String]
    let sc: Double
    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(m.status == "done" ? "질문 · 답함" : m.status == "pending" ? "질문 · 답 대기" : "질문").font(.system(size: 11 * sc, weight: .bold)).foregroundStyle(H.goldText)
            ForEach(Array((m.questions ?? []).enumerated()), id: \.offset) { _, q in
                Text(plainHL(q.question, terms, size: 13.5 * sc)).fontWeight(.semibold).foregroundStyle(H.text)
                ForEach(Array(q.options.enumerated()), id: \.offset) { j, o in
                    Text(plainHL("\(j + 1). \(o)", terms, size: 12.5 * sc)).foregroundStyle(H.goldText)
                }
            }
            if let a = m.answer { Text(plainHL("→ \(a)", terms, size: 12.5 * sc)).foregroundStyle(H.goldText).lineLimit(6) }
        }
        .padding(.horizontal, 12).padding(.vertical, 10).frame(maxWidth: .infinity, alignment: .leading)
        .background(H.goldTint, in: RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(H.goldLine, lineWidth: 1))
    }
}

private struct SysChip: View {
    let m: Msg
    let terms: [String]
    let current: Bool
    let sc: Double
    @State private var open0 = false
    var body: some View {
        let open = open0 || current
        HStack(alignment: .top, spacing: 6) {
            Text(m.kind == "command" ? "⌘" : m.kind == "peer" ? "💬" : m.compact ? "🗜" : "📌").font(.system(size: 11 * sc))
            Text(plainHL((m.text ?? "") + (m.ts != nil ? "  · \(msgTime(m.ts))" : ""), terms, size: 12 * sc)).foregroundStyle(H.dim)
                .lineLimit(open ? (m.compact ? 400 : 30) : 1)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 10).padding(.vertical, 7)
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(current ? H.findRing : H.borderHover, style: StrokeStyle(lineWidth: current ? 2 : 1, dash: current ? [] : [6, 5])))
        .contentShape(Rectangle()).onTapGesture { open0 = !open }
    }
}
