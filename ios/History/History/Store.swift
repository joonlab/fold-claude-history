import Foundation
import Observation
import UIKit

enum Row: Identifiable {
    case head(label: String, count: Int, key: String)
    case item(Sess, snippet: String?)
    var id: String {
        switch self {
        case .head(_, _, let k): return "h-" + k
        case .item(let s, _): return s.sid
        }
    }
}

/// 앱 전체 상태(안드로이드 State.kt AppState). 설정·보기 토글은 UserDefaults 에 둔다.
@MainActor @Observable
final class AppState {
    private let ud = UserDefaults.standard
    private var etag: String?

    var index: HistIndex?
    var loading = false
    var loadErr: String?
    var live: [String: LiveRow] = [:]
    var toast: (String, Bool)?
    /// 관제실 앱(cmuxremote://)이 깔려 있나 — 없으면 «이어가기»·배지 링크를 숨긴다(D7)
    var ctl = false

    var path: [String] = []           // NavigationStack — 열린 대화 sid(좁은 창)
    /// 넓은 창(칸 나눔)에서 오른쪽 칸에 띄운 세션. 좁은 창 ↔ 넓은 창을 오가도 이 값으로 같은 대화를 다시 띄운다(State.kt sel·onPosture).
    var sel: String?
    /// 지금 배치 — one(한 칸) · two(목록|대화) · three(사이드바|목록|대화)
    var layout = "one"
    /// 하드웨어 키보드 명령 — 보이는 화면이 seq 가 바뀔 때 받아 처리한다(찾기·다음 결과·맨 아래 등)
    var keyCmd: KeyCmd?
    /// 목록 검색칸에 포커스(⇧⌘F) — 값이 바뀌면 보이는 검색칸이 포커스를 가져간다
    var focusSearch = 0
    /// 목록 스크롤 위치(맨 위 행 sid) — 배치가 바뀌어 목록을 새로 그려도 이어서 보이게. 관찰하지 않는다(스크롤마다 다시 그리지 않게)
    @ObservationIgnored var listPos: String?
    @ObservationIgnored private var seq = 0
    func send(_ name: String) { seq += 1; keyCmd = KeyCmd(name: name, seq: seq) }

    /// 지금 보이는 대화(넓은 창은 sel, 좁은 창은 열린 화면)
    var openSid: String? { layout == "one" ? path.last : sel }

    /// 배치가 바뀔 때 — 펼친 화면에서 보던 대화가 있으면 좁은 창으로 줄여도 그 대화를 그대로(목록으로 튕기지 않는다)
    func onLayout(_ l: String) {
        let was = layout
        guard was != l else { return }
        if l == "one" { if let s = sel, path.last != s { path = [s] } }
        else if let last = path.last { sel = last; path = [] }
        else if was == "one" { path = [] }
        layout = l
    }

    /// 보이는 목록에서 다음·이전 세션 고르기(⌥↓·⌥↑)
    func step(_ d: Int) {
        let ids = rows().compactMap { if case .item(let s, _) = $0 { return s.sid } else { return nil } }
        guard !ids.isEmpty else { return }
        let cur = openSid.flatMap { ids.firstIndex(of: $0) }
        let i = cur.map { min(max($0 + d, 0), ids.count - 1) } ?? (d > 0 ? 0 : ids.count - 1)
        if layout == "one" { path = [ids[i]] } else { sel = ids[i] }
        listPos = ids[i]
    }

    @ObservationIgnored private var panes: [String: PaneState] = [:]
    func pane(_ key: String, _ w: CGFloat) -> PaneState {
        if let p = panes[key] { return p }
        let p = PaneState(key: key, defaultW: w); panes[key] = p; return p
    }

    // 필터
    var query = ""
    var mode = "hybrid"
    var hits: [Hit]?
    var hitsFor = ""
    var hitTerms: [String] = []
    var hitNotes: [Note] = []
    var hitTermHits: [String: Set<String>]?
    var hitsCapped = false
    var hitsFrom: Machine?
    var searching = false
    var searchErr: String?
    var folder: String?
    var date = "all"
    var tags: Set<String> = []
    var onlyMarked = false
    var onlyLive = false
    var openFolders: Set<String> = []
    var sheet: String?                // folders · tags · settings

    // 보기 토글(저장)
    var showTools: Bool { didSet { ud.set(showTools, forKey: "showTools") } }
    var showSys: Bool { didSet { ud.set(showSys, forKey: "showSys") } }
    var searchScope: String { didSet { ud.set(searchScope, forKey: "searchScope") } }
    var searchCmd: Bool { didSet { ud.set(searchCmd, forKey: "searchCmd") } }
    var theme: String { didSet { ud.set(theme, forKey: "theme") } }          // light · dark · system
    var textScale: Double { didSet { ud.set(textScale, forKey: "textScale") } }

    init() {
        showTools = ud.object(forKey: "showTools") as? Bool ?? true
        showSys = ud.object(forKey: "showSys") as? Bool ?? true
        searchScope = ud.string(forKey: "searchScope") ?? "content"
        searchCmd = ud.bool(forKey: "searchCmd")
        theme = ud.string(forKey: "theme") ?? "light"
        let ts = ud.double(forKey: "textScale")
        textScale = ts == 0 ? 1 : min(1.6, max(0.85, ts))
        ctl = UIApplication.shared.canOpenURL(URL(string: "cmuxremote://tab/laptop/00000000-0000-0000-0000-000000000000")!)
    }

    @ObservationIgnored private var convs: [String: Conv] = [:]
    @ObservationIgnored private var convOrder: [String] = []
    func conv(_ sid: String) -> Conv {
        if let c = convs[sid] { return c }
        let c = Conv(sid: sid)
        convs[sid] = c; convOrder.append(sid)
        while convOrder.count > 6, let k = convOrder.first(where: { !path.contains($0) && $0 != sel }) {
            convs[k] = nil; convOrder.removeAll { $0 == k }
        }
        return c
    }

    func sess(_ sid: String?) -> Sess? { sid.flatMap { s in index?.items.first { $0.sid == s } } }
    /// 받아 둔 목록의 맥 — 주소는 지금 설정값으로 다시 푼다(설정 시트에서 주소를 바꾸면 바로 새 주소로 나간다).
    var source: Machine { machineOf(index?.machine.key) ?? ORDER[0] }

    func loadCache() {
        guard index == nil, let c = IndexCache.load() else { return }
        index = c.0; etag = c.1
    }

    @ObservationIgnored private var downUntil: [String: Int64] = [:]
    private func markDown(_ m: Machine, _ e: Error) {
        if let a = e as? ApiError, (400..<500).contains(a.code) { return }
        downUntil[m.key] = nowMs() + 60_000
    }
    private func order() -> [Machine] {
        let now = nowMs()
        return ORDER.sorted { ((downUntil[$0.key] ?? 0) > now ? 1 : 0) < ((downUntil[$1.key] ?? 0) > now ? 1 : 0) }
    }

    private struct Got { let ix: HistIndex; let body: Data?; let etag: String? }

    /// 목록 받기 — 홈맥 우선, 미덥지 않으면(경고·10분 넘게 묵음) 다음 맥도 받아 더 신선한 쪽.
    func refresh(again: Bool = true) async {
        if loading { return }
        loading = true
        var b: Got?
        defer { loading = false }
        var errs: [String] = []
        var best: Got?
        for m in order() {
            let cur = index
            let tag = cur?.machine.key == m.key ? etag : nil
            do {
                let now = nowMs()
                let f = try await Http.fetch("\(m.base)/api/v1/history/index", etag: tag)
                let got: Got
                if f.code == 304, var c = cur { c.fetchedAt = now; got = Got(ix: c, body: nil, etag: tag) }
                else {
                    let body = f.body ?? Data()
                    let ix = try await Task.detached { try HistApi.parseIndex(body, m, fetchedAt: now) }.value
                    got = Got(ix: ix, body: body, etag: f.etag)
                }
                downUntil[m.key] = nil
                if best == nil || (got.ix.builtAt ?? 0) > (best!.ix.builtAt ?? 0) { best = got }
                if !got.ix.stale() { break }
            } catch {
                markDown(m, error); errs.append("\(m.label): \(errText(error))")
            }
        }
        b = best
        if let b {
            index = withPending(b.ix)
            if let body = b.body { IndexCache.save(body, b.ix.machine, etag: b.etag, fetchedAt: b.ix.fetchedAt, builtAt: b.ix.builtAt) }
            else { IndexCache.touch(b.ix.machine, etag: b.etag, fetchedAt: b.ix.fetchedAt, builtAt: b.ix.builtAt) }
            etag = b.etag
            loadErr = nil
        } else { loadErr = errs.joined(separator: " · ") }
        if let bb = b, again, bb.ix.refreshRequested {
            loading = false
            try? await Task.sleep(nanoseconds: 3_000_000_000)
            await refresh(again: false)
        }
    }

    /// 살아 있는 세션 — 두 맥에 동시에 묻는다. 같은 세션이 둘 다면 홈맥이 이긴다.
    func pollLive() async {
        let ms = ORDER
        let got: [[String: LiveRow]?] = await withTaskGroup(of: (Int, [String: LiveRow]?).self) { g in
            for (i, m) in ms.enumerated() { g.addTask { (i, try? await HistApi.live(m)) } }
            var out = Array<[String: LiveRow]?>(repeating: nil, count: ms.count)
            for await (i, v) in g { out[i] = v }
            return out
        }
        var out: [String: LiveRow] = [:]
        for g in got.reversed() { if let g { out.merge(g) { _, n in n } } }
        live = out
    }

    // 본문 검색
    @ObservationIgnored private var searchGen = 0
    @ObservationIgnored private(set) var searchingFor = ""
    @ObservationIgnored private var searchTask: Task<Void, Never>?

    func cancelSearch() {
        searchGen += 1
        searchTask?.cancel(); searchTask = nil
        searching = false
    }

    func startSearch(_ q: String) {
        cancelSearch()
        searchTask = Task { await search(q) }
    }

    private func search(_ q: String) async {
        let t = q.trimmingCharacters(in: .whitespacesAndNewlines)
        if t.isEmpty { hits = nil; hitsFor = ""; return }
        let g = searchGen
        searchingFor = t
        searching = true
        searchErr = nil
        defer { if g == searchGen { searching = false; searchTask = nil } }
        let narrowed = folder != nil || date != "all" || !tags.isEmpty || onlyMarked || onlyLive
        let limit = narrowed ? 2000 : 500
        let perTerm = parseSearchQuery(t).0.count > 1
        let sc = searchScope, cmd = searchCmd, md = mode
        let first = source
        let tries = [first] + order().filter { $0.key != first.key }
        var res: SearchRes?, from: Machine?, err: Error?
        for m in tries {
            do {
                let r = try await HistApi.search(m, t, mode: md, scope: sc, cmd: cmd, perTerm: perTerm, limit: limit)
                if g != searchGen || Task.isCancelled { return }
                res = r; from = m; break
            } catch {
                if g != searchGen || Task.isCancelled { return }
                err = err ?? error
                if let a = error as? ApiError, (400..<500).contains(a.code) { break }
                markDown(m, error)
            }
        }
        if g != searchGen || t != query.trimmingCharacters(in: .whitespacesAndNewlines) { return }
        if let ok = res {
            hits = ok.hits; hitsFor = t
            hitTerms = ok.terms.isEmpty ? parseSearchQuery(t).0 : ok.terms
            hitNotes = ok.notes; hitTermHits = ok.termHits; hitsCapped = ok.capped; hitsFrom = from
        } else {
            searchErr = "본문 검색 실패: \(err.map(errText) ?? "?")"; hits = nil
        }
    }

    func researchIfShown() { if hits != nil { startSearch(hitsFor) } }

    // 북마크 — 유일한 쓰기
    @ObservationIgnored private var pendingBm: [String: Bool] = [:]
    private func withPending(_ ix: HistIndex) -> HistIndex {
        if pendingBm.isEmpty { return ix }
        for s in ix.items where pendingBm[s.sid] == s.bookmarked { pendingBm[s.sid] = nil }
        if pendingBm.isEmpty { return ix }
        var c = ix
        c.items = ix.items.map { s in var x = s; if let v = pendingBm[s.sid] { x.bookmarked = v }; return x }
        return c
    }
    private func putBm(_ sid: String, _ v: Bool) {
        guard var ix = index, let i = ix.items.firstIndex(where: { $0.sid == sid }) else { return }
        ix.items[i].bookmarked = v; index = ix
    }
    func toggleBookmark(_ sid: String) async {
        guard let s = sess(sid) else { return }
        let on = !s.bookmarked
        putBm(sid, on); pendingBm[sid] = on
        do {
            try await HistApi.bookmark(source, sid, on: on)
            toast = (on ? "북마크했습니다" : "북마크를 뺐습니다", false)
        } catch {
            if pendingBm[sid] == on { pendingBm[sid] = nil }
            putBm(sid, !on); toast = ("북마크 실패: \(errText(error))", true)
        }
    }

    // ── 필터 ──
    func folderSet(_ id: String) -> Set<String> {
        guard let all = index?.folders else { return [id] }
        var out: Set<String> = [id]
        var grew = true
        while grew {
            grew = false
            for f in all.values where f.parent.map({ out.contains($0) }) == true && !out.contains(f.id) { out.insert(f.id); grew = true }
        }
        return out
    }

    func rows() -> [Row] {
        guard let ix = index else { return [] }
        let ts = termsLower(parseSearchQuery(query).0)
        let fs = folder.map { folderSet($0) }
        let now = nowMs()
        let since: Int64 = {
            switch date {
            case "today": return Int64(Calendar.current.startOfDay(for: Date()).timeIntervalSince1970 * 1000)
            case "7d": return now - 7 * 86_400_000
            case "30d": return now - 30 * 86_400_000
            default: return 0
            }
        }()
        let liveNow = live, tagsNow = tags, marked = onlyMarked, onlyL = onlyLive
        func keep(_ s: Sess) -> Bool {
            (fs == nil || s.folders.contains { fs!.contains($0) }) && (since == 0 || s.at >= since) &&
            (tagsNow.isEmpty || s.tags.contains { tagsNow.contains($0) }) && (!marked || s.bookmarked) && (!onlyL || liveNow[s.sid] != nil)
        }
        let qt = query.trimmingCharacters(in: .whitespacesAndNewlines)
        if let h = hits, !hitsFor.isEmpty, hitsFor == qt {
            var bySid: [String: Sess] = [:]
            for s in ix.items { bySid[s.sid] = s }
            var body: [Row] = [], seen = Set<String>()
            for hit in h { if let s = bySid[hit.sid], keep(s), !seen.contains(s.sid) { body.append(.item(s, snippet: hit.snippet)); seen.insert(s.sid) } }
            let raw = hitTerms, lo = termsLower(raw), th = hitTermHits
            func termIn(_ s: Sess, _ i: Int) -> Bool { s.hay.contains(lo[i]) || th?[raw[i]]?.contains(s.sid) == true }
            let local: [Row] = (lo.isEmpty || lo.count != raw.count) ? [] :
                ix.items.filter { s in !seen.contains(s.sid) && keep(s) && lo.indices.allSatisfy { i in termIn(s, i) } }.map { .item($0, snippet: nil) }
            var head = "본문 검색 · \(modeLabel(mode))"
            if searchScope == "user" { head += " · 내 프롬프트" }
            if searchCmd { head += " · 명령 포함" }
            if let f = hitsFrom, f.key != ix.machine.key { head += " · \(f.label)에서" }
            if hitsCapped { head += " · 상위 \(h.count)건에서 거름" }
            var out: [Row] = [.head(label: head, count: body.count, key: "body")] + body
            if !local.isEmpty { out.append(.head(label: "제목·태그·설명 일치", count: local.count, key: "local")); out += local }
            return out
        }
        var out: [Row] = []
        var curKey = "", headAt = -1, n = 0, curLabel = ""
        for s in ix.items where keep(s) && ts.allSatisfy({ s.hay.contains($0) }) {
            let k = dayKey(s.at)
            if k != curKey {
                if headAt >= 0 { out[headAt] = .head(label: curLabel, count: n, key: curKey) }
                curKey = k; curLabel = dayLabel(s.at); headAt = out.count; n = 0
                out.append(.head(label: curLabel, count: 0, key: k))
            }
            out.append(.item(s, snippet: nil)); n += 1
        }
        if headAt >= 0 { out[headAt] = .head(label: curLabel, count: n, key: curKey) }
        return out
    }

    var filtered: Bool { folder != nil || date != "all" || !tags.isEmpty || onlyMarked || onlyLive || !query.trimmingCharacters(in: .whitespaces).isEmpty }

    func clearFilters() {
        folder = nil; date = "all"; tags = []; onlyMarked = false; onlyLive = false
        query = ""; hits = nil; hitsFor = ""; searchErr = nil
        cancelSearch()
    }

    // ── 관제실 앱으로(D7) ──
    func openTab(_ l: LiveRow) {
        if let u = URL(string: "cmuxremote://tab/\(l.machine.key)/\(l.surfaceId)") { UIApplication.shared.open(u) }
    }
    func resume(_ sid: String, title: String?) {
        var s = "cmuxremote://resume/\(sid)"
        if let t = title { s += "?title=" + (String(t.prefix(120)).addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? "") }
        if let u = URL(string: s) { UIApplication.shared.open(u) }
    }
}

struct KeyCmd: Equatable { let name: String; let seq: Int }

/// 칸 하나의 폭·접힘(core Split.kt PaneState). UserDefaults «pane.<key>.w»·«pane.<key>.folded» 에 둔다.
@MainActor @Observable
final class PaneState {
    let key: String
    var w: CGFloat
    var folded: Bool
    var dragging = false
    init(key: String, defaultW: CGFloat) {
        self.key = key
        let ud = UserDefaults.standard
        let v = ud.double(forKey: "pane.\(key).w")
        w = v > 0 ? v : defaultW
        folded = ud.bool(forKey: "pane.\(key).folded")
    }
    func toggle() { folded.toggle(); save() }
    func save() {
        UserDefaults.standard.set(Double(w), forKey: "pane.\(key).w")
        UserDefaults.standard.set(folded, forKey: "pane.\(key).folded")
    }
}

/// cchistory://session/{sid} → sid
func linkSid(_ u: URL) -> String? {
    guard u.scheme == "cchistory", u.host == "session" else { return nil }
    let p = u.pathComponents.filter { $0 != "/" }.first ?? ""
    return p.range(of: "^[0-9a-fA-F-]{8,64}$", options: .regularExpression) != nil ? p.lowercased() : nil
}

/// 대화 하나 — 뒤에서부터 페이지로 읽고, 살아 있으면 꼬리를 갈아 끼운다. 파일 처음에 닿으면 사슬(압축으로 이어진 앞 파일)로.
@MainActor @Observable
final class Conv {
    let sid: String
    var items: [Msg] = []
    var err: String?
    var olderErr: String?
    var loaded = false
    var loadingOlder = false
    var follow = true
    var unseen = 0
    var find: String?
    var findAt = 0
    /// 지금 보고 있는 결과의 행 키 — 앞 페이지가 붙어 결과 순번이 밀려도 같은 행을 다시 찾는다(State.kt findKey).
    @ObservationIgnored var findKey: String?
    @ObservationIgnored var qaDone = false
    /// 대화 스크롤 위치(맨 위 행 키) — 배치가 바뀌어 대화 화면을 새로 그려도 보던 자리로(관찰 안 함)
    @ObservationIgnored var posKey: String?
    /// 맨 아래 줄이 사라져 따라보기가 꺼진 시각 — 배치가 바뀌어 대화 화면이 내려갈 때도 사라지므로, 바로 뒤에 새로 그리면 따라보기로 되돌린다
    @ObservationIgnored var unfollowAt: Date?
    var findMoved = false
    var machine: Machine?
    /// 이 대화를 읽는 맥 — 주소는 지금 설정값으로 다시 푼다.
    private var src: Machine? { machine.flatMap { machineOf($0.key) ?? $0 } }

    @ObservationIgnored private var cur: String
    @ObservationIgnored private var until: String?
    var before: Int64?
    @ObservationIgnored private var segs: [Seg]?
    @ObservationIgnored private var segAt = -1
    var chainLeft = 0
    var chainErr = false
    var segsKnown = false
    var atStart: Bool { loaded && before == nil && chainLeft == 0 && segsKnown }

    init(sid: String) { self.sid = sid; self.cur = sid }

    func changeFind(_ v: String?) {
        if v == find { return }
        find = v; findAt = 0; findMoved = false; findKey = nil
        if v == nil { stopAll() }
    }

    func open(prefer: Machine, live: Bool) async -> Int {
        if loaded {
            if live && machine?.key != prefer.key { machine = prefer }
            return await poll()
        }
        let order = [prefer] + ORDER.filter { $0.key != prefer.key }
        var last: Error?
        for m in order {
            do {
                let p = try await HistApi.messages(m, sid)
                machine = m; items = p.items; before = p.before; err = nil; loaded = true
                if p.before == nil { await loadChain() }
                return p.items.count
            } catch { last = error }
        }
        err = "대화를 못 읽었습니다: \(last.map(errText) ?? "?") — 눌러서 다시"
        return 0
    }

    private func loadChain() async {
        if segs != nil { return }
        guard let m = src else { return }
        var last: Error?
        for x in [m] + ORDER.filter({ $0.key != m.key }) {
            do {
                let v = try await HistApi.chain(x, sid)
                segs = v; segsKnown = true; chainLeft = v.count; chainErr = false; olderErr = nil; return
            } catch { last = error }
        }
        segs = nil; segsKnown = false; chainLeft = 0; chainErr = true
        olderErr = "이어진 앞 파일 확인 실패: \(last.map(errText) ?? "?")"
    }

    /// 한 페이지 더 앞으로. 받았으면 true.
    func older(limit: Int = 40) async -> Bool {
        guard let m = src, !loadingOlder else { return false }
        loadingOlder = true
        defer { loadingOlder = false }
        if before == nil {
            await loadChain()
            guard let s = segs, chainLeft > 0 else { return false }
            let at = segAt < 0 ? s.count - 1 : segAt - 1
            let seg = s[at]
            do {
                let p = try await HistApi.messages(m, seg.sid, until: seg.untilUuid, limit: limit)
                segAt = at; cur = seg.sid; until = seg.untilUuid; chainLeft = at
                items = p.items + [Msg(kind: "divider", id: "div-\(seg.sid)", ts: nil, text: "이전 파일에서 이어짐 · \(seg.sid.prefix(8))")] + items
                before = p.before; olderErr = nil
                return true
            } catch { olderErr = "앞 파일을 못 읽었습니다: \(errText(error))"; return false }
        }
        do {
            let p = try await HistApi.messages(m, cur, before: before, until: until, limit: limit)
            items = p.items + items; before = p.before; olderErr = nil
            if p.before == nil { await loadChain() }
            return true
        } catch { olderErr = "이전 대화를 못 읽었습니다: \(errText(error))"; return false }
    }

    var loadingAll = false
    @ObservationIgnored private var allTask: Task<Void, Never>?
    func loadAll() {
        if loadingAll || !loaded { return }
        loadingAll = true
        allTask = Task {
            defer { loadingAll = false; allTask = nil }
            while !atStart && !Task.isCancelled {
                while loadingOlder { try? await Task.sleep(nanoseconds: 50_000_000) }
                if !(await older(limit: 200)) { break }
            }
        }
    }
    func stopAll() { allTask?.cancel(); allTask = nil; loadingAll = false }

    /// 최신 페이지를 다시 받아 꼬리만 갈아 끼운다. 새로 붙은 수.
    func poll() async -> Int {
        guard let m = src else { return 0 }
        let p: Page
        do { p = try await HistApi.messages(m, sid) } catch { err = errText(error); return 0 }
        err = nil
        let old = items
        guard let head = p.items.first else { return 0 }
        guard let at = old.firstIndex(where: { $0.id == head.id && $0.kind == head.kind }) else {
            items = p.items; before = p.before; cur = sid; until = nil; segAt = -1; segs = nil; segsKnown = false
            chainLeft = 0; chainErr = false; olderErr = nil
            if p.before == nil { await loadChain() }
            return p.items.count
        }
        let next = Array(old[..<at]) + p.items
        let grown = next.count - old.count
        if grown != 0 || next.last != old.last { items = next }
        return max(0, grown)
    }
}
