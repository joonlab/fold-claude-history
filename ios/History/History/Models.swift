import Foundation

// 안드로이드 :history Data.kt 를 옮긴 것 — 기록 목록·대화·검색 응답 모양과 검색어 해석 규칙.

/// 맥 한 대 = 에이전트 하나(core Agent.kt MACHINES). 주소는 설정 화면에서 바꿀 수 있다(UserDefaults).
struct Machine: Hashable {
    let key: String
    let label: String
    var base: String
}

enum Settings {
    static let homeBaseKey = "homeBase"
    static let laptopBaseKey = "laptopBase"
    /// 기본 주소는 비워 둔다 — 앱 설정 시트에서 각 맥 에이전트의 tailscale serve 주소(https://호스트:8797)를 넣는다.
    static let defaultHome = ""
    static let defaultLaptop = ""

    static func base(_ key: String, _ def: String) -> String {
        let v = UserDefaults.standard.string(forKey: key)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return (v.isEmpty ? def : v).trimmingCharacters(in: CharacterSet(charactersIn: "/"))
    }
}

/// D2 — 홈맥 우선, 안 되면 노트북.
var ORDER: [Machine] {
    [Machine(key: "home", label: "홈맥", base: Settings.base(Settings.homeBaseKey, Settings.defaultHome)),
     Machine(key: "laptop", label: "노트북", base: Settings.base(Settings.laptopBaseKey, Settings.defaultLaptop))]
}
func machineOf(_ key: String?) -> Machine? { ORDER.first { $0.key == key } }
func hostLabel(_ k: String?) -> String { machineOf(k)?.label ?? k ?? "?" }

/// 기록 목록 한 줄. 시각은 epoch ms.
struct Sess: Identifiable, Hashable {
    let sid: String
    let type: String
    let project: String
    let fileSize: Int64
    let first: Int64?
    let last: Int64?
    let messageCount: Int
    let preview: String
    let name: String?
    let tags: [String]
    let description: String?
    let folders: [String]
    var bookmarked: Bool
    let owner: String?
    let hosts: [String]
    let hay: String

    var id: String { sid }
    var title: String { name ?? (preview.trimmingCharacters(in: .whitespaces).isEmpty ? "(내용 없음)" : preview) }
    var at: Int64 { last ?? first ?? 0 }
}

struct Folder: Hashable {
    let id: String, name: String, icon: String?, color: String?, parent: String?, description: String?, count: Int
}

struct HistIndex {
    let machine: Machine
    let generatedAt: String?
    let indexAgeSec: Double?
    var fetchedAt: Int64
    var items: [Sess]
    let folders: [String: Folder]
    var builtAt: Int64?
    let refreshRequested: Bool
    let warning: String?

    func ageSec(_ now: Int64 = nowMs()) -> Double? { builtAt.map { max(0, Double(now - $0) / 1000) } }
    func stale(_ now: Int64 = nowMs()) -> Bool { warning != nil || (ageSec(now) ?? 0) > 600 }
}

func nowMs() -> Int64 { Int64(Date().timeIntervalSince1970 * 1000) }

struct Question: Hashable { let question: String; let options: [String] }

/// 대화 한 줄. divider 는 앱이 끼우는 «이전 파일에서 이어짐» 줄.
struct Msg: Hashable {
    var kind: String
    let id: String?
    let ts: Double?
    var text: String?
    var name: String? = nil
    var summary: String? = nil
    var status: String? = nil
    var questions: [Question]? = nil
    var answer: String? = nil
    var queued: Bool = false
    var compact: Bool = false

    var humanCommand: Bool {
        guard kind == "command", let t = text?.trimmingCharacters(in: .whitespacesAndNewlines) else { return false }
        return t.hasPrefix("! ") || t.contains(" ")
    }
    var sysLike: Bool { !["user", "assistant", "tool", "question", "divider"].contains(kind) && !humanCommand }
}

struct Page { let items: [Msg]; let before: Int64? }
struct Seg { let sid: String; let untilUuid: String?; let count: Int }
struct Hit { let sid: String; let snippet: String?; let score: Double? }
struct Note: Hashable { let from: String; let to: String; let why: String }
struct SearchRes { let hits: [Hit]; let terms: [String]; let notes: [Note]; let termHits: [String: Set<String>]?; let capped: Bool }
struct LiveRow: Hashable { let machine: Machine; let surfaceId: String; let status: String; let statusLabel: String; let title: String }

// ── 정규식 도우미 ──
extension NSRegularExpression {
    convenience init(_ p: String, _ o: NSRegularExpression.Options = []) { try! self.init(pattern: p, options: o) }
    func replace(_ s: String, _ t: String) -> String {
        stringByReplacingMatches(in: s, range: NSRange(s.startIndex..., in: s), withTemplate: t)
    }
    func first(_ s: String) -> NSTextCheckingResult? { firstMatch(in: s, range: NSRange(s.startIndex..., in: s)) }
    func all(_ s: String) -> [NSTextCheckingResult] { matches(in: s, range: NSRange(s.startIndex..., in: s)) }
    func test(_ s: String) -> Bool { first(s) != nil }
}
extension NSTextCheckingResult {
    func group(_ i: Int, in s: String) -> String? {
        let r = range(at: i)
        guard r.location != NSNotFound, let rr = Range(r, in: s) else { return nil }
        return String(s[rr])
    }
}

private let TAGS_RE = NSRegularExpression("<[^>]{1,200}>")
private let WS_RE = NSRegularExpression("\\s+")
func cleanPreview(_ s: String) -> String { WS_RE.replace(TAGS_RE.replace(s, " "), " ").trimmingCharacters(in: .whitespaces) }
func nfc(_ s: String) -> String { s.precomposedStringWithCanonicalMapping }

// ── 사람 말풍선 방어(reclassUser) ──
private let BASH_INPUT_RE = NSRegularExpression("<bash-input>(.*?)</bash-input>", [.dotMatchesLineSeparators])
private let PEER_FROM_RE = NSRegularExpression("<(?:teammate-message|agent-message|cross-session-message)\\b[^>]*?\\b(?:teammate_id|from)=\"([^\"]+)\"")
private let PEER_BLOCK_RE = NSRegularExpression("<(teammate-message|agent-message|cross-session-message)\\b[^>]*>(.*?)</\\1>", [.dotMatchesLineSeparators])
private let PEER_PREAMBLE_RE = NSRegularExpression("^\\s*Another Claude session sent a message[^\\n]{0,80}:\\s*")
private let PEER_WARNING_RE = NSRegularExpression("(?:IMPORTANT: This is NOT from your user|This came from another Claude session).*$", [.dotMatchesLineSeparators])
let DROP = "drop"

func reclassUser(_ text: String) -> (String, String, Bool)? {
    let s = String(text.drop(while: { $0.isWhitespace }))
    if s.hasPrefix("<bash-stdout") || s.hasPrefix("<bash-stderr") || s.hasPrefix("<local-command-stdout") || s.hasPrefix("<local-command-stderr") {
        return ("system", String(WS_RE.replace(TAGS_RE.replace(s, " "), " ").trimmingCharacters(in: .whitespaces).prefix(240)), false)
    }
    if let m = BASH_INPUT_RE.first(s), let g = m.group(1, in: s) { return ("command", "! " + g.trimmingCharacters(in: .whitespacesAndNewlines), false) }
    if s.hasPrefix("<command-name>") { return ("command", WS_RE.replace(TAGS_RE.replace(s, " "), " ").trimmingCharacters(in: .whitespaces), false) }
    if s.hasPrefix("[Request interrupted") || s.hasPrefix("Caveat:") { return ("system", String(s.prefix(240)), false) }
    if s.hasPrefix("This session is being continued") {
        return ("system", "이전 대화 요약 (\(s.count.formatted())자) — 눌러서 펼치기\n" + s.prefix(4000), true)
    }
    if PEER_PREAMBLE_RE.test(s) || PEER_BLOCK_RE.test(s) {
        let who = PEER_FROM_RE.first(s)?.group(1, in: s) ?? "다른 세션"
        var bodies = PEER_BLOCK_RE.all(s).compactMap { $0.group(2, in: s)?.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty && !$0.hasPrefix("{") }
        let rest = PEER_WARNING_RE.replace(PEER_PREAMBLE_RE.replace(PEER_BLOCK_RE.replace(s, ""), ""), "").trimmingCharacters(in: .whitespacesAndNewlines)
        if !rest.isEmpty { bodies.append(rest) }
        if bodies.isEmpty { return (DROP, "", false) }
        return ("peer", "\(who): " + bodies.joined(separator: "\n\n").prefix(2000), false)
    }
    return nil
}

// ── 시각 ──
private let isoFrac: ISO8601DateFormatter = { let f = ISO8601DateFormatter(); f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]; return f }()
private let isoPlain: ISO8601DateFormatter = { let f = ISO8601DateFormatter(); f.formatOptions = [.withInternetDateTime]; return f }()
private let localFmts: [DateFormatter] = ["yyyy-MM-dd'T'HH:mm:ss.SSSSSS", "yyyy-MM-dd'T'HH:mm:ss.SSS", "yyyy-MM-dd'T'HH:mm:ss"].map {
    let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.timeZone = .current; f.dateFormat = $0; return f
}

func parseTime(_ v: Any?) -> Int64? {
    switch v {
    case let n as NSNumber:
        let x = n.int64Value
        return x < 100_000_000_000 ? Int64(n.doubleValue * 1000) : x
    case let s as String:
        if let d = isoFrac.date(from: s) ?? isoPlain.date(from: s) { return Int64(d.timeIntervalSince1970 * 1000) }
        // ghost 는 시간대 없는 ISO — 맥 로컬 시각으로 본다
        for f in localFmts { if let d = f.date(from: s) { return Int64(d.timeIntervalSince1970 * 1000) } }
        return nil
    default: return nil
    }
}

// ── 검색어 해석(웹 parseSearchQuery/normalizeUrlTerm 과 같은 규칙) ──
private let TRACKING: Set<String> = ["si", "fbclid", "gclid", "igshid", "mc_cid", "mc_eid", "ref_src", "feature", "pp", "ab_channel"]
private let URL_RE = NSRegularExpression("^(?:[a-z][a-z0-9+.-]*://)?(?:www\\.|m\\.)?((?:[a-z0-9-]+\\.)+[a-z]{2,})(/\\S*)?$", [.caseInsensitive])
private let YT_ID_RE = NSRegularExpression("^[A-Za-z0-9_-]{11}$")
private let TOKEN_RE = NSRegularExpression("\"([^\"]*)\"|(\\S+)")

func normalizeUrlTerm(_ term: String) -> (String, String?) {
    if !term.contains("/") && !term.contains("://") && !term.lowercased().hasPrefix("www.") { return (term, nil) }
    guard let m = URL_RE.first(term), m.range.length == (term as NSString).length else { return (term, nil) }
    let host = (m.group(1, in: term) ?? "").lowercased()
    let rest = m.group(2, in: term) ?? ""
    var path = rest, query = ""
    if let qi = rest.firstIndex(of: "?") { path = String(rest[..<qi]); query = String(rest[rest.index(after: qi)...]) }
    if let hi = query.firstIndex(of: "#") { query = String(query[..<hi]) }
    let params = query.split(separator: "&").map(String.init).filter { !$0.isEmpty }
    var vid: String? = nil
    if host == "youtu.be" {
        vid = path.trimmingCharacters(in: CharacterSet(charactersIn: "/")).components(separatedBy: "/").first
    } else if host.hasSuffix("youtube.com") {
        if path.hasPrefix("/shorts/") || path.hasPrefix("/live/") || path.hasPrefix("/embed/") {
            let parts = path.components(separatedBy: "/")
            vid = parts.count > 2 ? parts[2] : nil
        } else {
            for kv in params where kv.hasPrefix("v=") { vid = String(kv.dropFirst(2)) }
        }
    }
    if let v = vid, YT_ID_RE.test(v) { return (v, "유튜브 영상 ID «\(v)»로 검색(공유 링크마다 바뀌는 si 등은 무시)") }
    let kept = params.filter { kv in
        let k = (kv.components(separatedBy: "=").first ?? kv).lowercased()
        return !TRACKING.contains(k) && !kv.lowercased().hasPrefix("utm_")
    }
    var p = path
    while p.hasSuffix("/") { p.removeLast() }
    let norm = host + p + (kept.isEmpty ? "" : "?" + kept.joined(separator: "&"))
    if norm.lowercased() == term.lowercased() { return (term, nil) }
    let dropped = params.filter { !kept.contains($0) }.map { $0.components(separatedBy: "=").first ?? $0 }
    let why = "주소 앞부분(https://·www.)" + (dropped.isEmpty ? "" : "과 추적값(\(dropped.joined(separator: ", ")))") + "을 떼고 검색"
    return (norm, why)
}

func parseSearchQuery(_ q: String) -> ([String], [Note]) {
    let s = nfc(q).trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: "“", with: "\"").replacingOccurrences(of: "”", with: "\"")
    var raw: [String] = []
    for m in TOKEN_RE.all(s) {
        if let ph = m.group(1, in: s) {
            let t = WS_RE.replace(ph, " ").trimmingCharacters(in: .whitespaces)
            if !t.isEmpty { raw.append(t) }
        } else if let w = m.group(2, in: s) {
            let t = w.trimmingCharacters(in: CharacterSet(charactersIn: "\""))
            if !t.isEmpty { raw.append(t) }
        }
    }
    var terms: [String] = [], notes: [Note] = []
    for t in raw {
        let (nt, why) = normalizeUrlTerm(t)
        if let w = why { notes.append(Note(from: t, to: nt, why: w)) }
        if !nt.isEmpty && !terms.contains(nt) { terms.append(nt) }
    }
    return (terms, notes)
}

func termsLower(_ terms: [String]) -> [String] { terms.map { nfc($0).lowercased() }.filter { !$0.isEmpty } }

func errText(_ e: Error) -> String {
    if let a = e as? ApiError { return a.message }
    let ns = e as NSError
    if ns.domain == NSURLErrorDomain {
        switch ns.code {
        case NSURLErrorTimedOut: return "시간 초과"
        case NSURLErrorCannotFindHost, NSURLErrorDNSLookupFailed: return "주소를 못 찾음(Tailscale 꺼짐?)"
        case NSURLErrorCannotConnectToHost: return "연결 거부"
        case NSURLErrorNotConnectedToInternet: return "인터넷 연결 없음"
        default: break
        }
    }
    return ns.localizedDescription
}

// ── 표시 도우미 ──
func modeLabel(_ m: String) -> String { m == "keyword" ? "키워드" : m == "semantic" ? "의미" : "하이브리드" }
func dateLabel(_ d: String) -> String { ["today": "오늘", "7d": "7일", "30d": "30일"][d] ?? "날짜" }

private let cal = Calendar.current
private func fmt(_ p: String) -> DateFormatter { let f = DateFormatter(); f.locale = Locale(identifier: "ko_KR"); f.dateFormat = p; return f }
private let DAY_FMT = fmt("M월 d일 (E)"), DAY_FMT_Y = fmt("yyyy년 M월 d일 (E)"), KEY_FMT = fmt("yyyy-MM-dd")
private let HM = fmt("HH:mm"), MDHM = fmt("MM-dd HH:mm"), YMD = fmt("yy-MM-dd")
private func date(_ ms: Int64) -> Date { Date(timeIntervalSince1970: Double(ms) / 1000) }

func dayKey(_ ms: Int64) -> String { KEY_FMT.string(from: date(ms)) }
func dayLabel(_ ms: Int64) -> String {
    let d = date(ms)
    if cal.isDateInToday(d) { return "오늘" }
    if cal.isDateInYesterday(d) { return "어제" }
    return cal.component(.year, from: d) == cal.component(.year, from: Date()) ? DAY_FMT.string(from: d) : DAY_FMT_Y.string(from: d)
}
func shortTime(_ ms: Int64) -> String {
    let d = date(ms)
    if cal.isDateInToday(d) { return "오늘 " + HM.string(from: d) }
    return cal.component(.year, from: d) == cal.component(.year, from: Date()) ? MDHM.string(from: d) : YMD.string(from: d)
}
func msgTime(_ ts: Double?) -> String {
    guard let ts else { return "" }
    let d = Date(timeIntervalSince1970: ts)
    return cal.isDateInToday(d) ? HM.string(from: d) : MDHM.string(from: d)
}
func ago(_ sec: Double?) -> String {
    guard let s = sec else { return "모름" }
    if s < 60 { return "방금" }
    if s < 3600 { return "\(Int(s / 60))분 전" }
    if s < 86400 { return "\(Int(s / 3600))시간 전" }
    return "\(Int(s / 86400))일 전"
}
func sizeText(_ b: Int64) -> String {
    if b >= 1 << 30 { return String(format: "%.1fGB", Double(b) / Double(1 << 30)) }
    if b >= 1 << 20 { return String(format: "%.1fMB", Double(b) / Double(1 << 20)) }
    return "\(b / 1024)KB"
}
func compactNum(_ n: Int) -> String {
    if n >= 1_000_000 { return String(format: "%.1fM", Double(n) / 1e6) }
    if n >= 1000 { return String(format: "%.1fK", Double(n) / 1e3).replacingOccurrences(of: ".0K", with: "K") }
    return "\(n)"
}
