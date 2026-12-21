import Foundation
import Network

/// 에이전트가 2xx 가 아닌 답을 줬다 — detail 에 실은 이유를 그대로 보인다.
struct ApiError: Error { let message: String; let code: Int }

/// core Http — URLSession. 캐시를 쓰지 않고(ETag 는 직접), gzip 은 URLSession 이 푼다.
enum Http {
    static let session: URLSession = {
        let c = URLSessionConfiguration.ephemeral
        c.requestCachePolicy = .reloadIgnoringLocalCacheData
        c.urlCache = nil
        c.timeoutIntervalForRequest = 35
        return URLSession(configuration: c)
    }()

    private static func detail(_ data: Data) -> String {
        if let j = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            if let d = j["detail"] as? String { return d }
            if let d = j["detail"] as? [String: Any], let r = d["reason"] as? String { return r }
        }
        return String(decoding: data.prefix(200), as: UTF8.self)
    }

    static func call(_ url: String, post: [String: Any]? = nil, timeout: Double = 12) async throws -> [String: Any] {
        guard let u = URL(string: url) else { throw ApiError(message: "주소가 잘못됨: \(url)", code: 0) }
        var r = URLRequest(url: u, timeoutInterval: timeout)
        if let post {
            r.httpMethod = "POST"
            r.setValue("application/json", forHTTPHeaderField: "Content-Type")
            r.httpBody = try JSONSerialization.data(withJSONObject: post)
        }
        let (data, resp) = try await Reach.data(session, r)
        let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(code) else { throw ApiError(message: "HTTP \(code) \(detail(data))", code: code) }
        guard let j = try JSONSerialization.jsonObject(with: data) as? [String: Any] else { throw ApiError(message: "응답이 JSON 객체가 아님", code: code) }
        return j
    }

    struct Fetched { let code: Int; let body: Data?; let etag: String? }

    /// 큰 GET — ETag 가 같으면 304(body = nil).
    static func fetch(_ url: String, etag: String?, timeout: Double = 30) async throws -> Fetched {
        guard let u = URL(string: url) else { throw ApiError(message: "주소가 잘못됨", code: 0) }
        var r = URLRequest(url: u, timeoutInterval: timeout)
        r.setValue("gzip", forHTTPHeaderField: "Accept-Encoding")
        if let etag { r.setValue(etag, forHTTPHeaderField: "If-None-Match") }
        let (data, resp) = try await Reach.data(session, r)
        let h = resp as? HTTPURLResponse
        let code = h?.statusCode ?? 0
        if code == 304 { return Fetched(code: 304, body: nil, etag: etag) }
        guard (200..<300).contains(code) else { throw ApiError(message: "HTTP \(code) \(detail(data))", code: code) }
        return Fetched(code: code, body: data, etag: h?.value(forHTTPHeaderField: "ETag"))
    }
}

/// 연결 제한 시간(core Http connectTimeout = 6000 과 같다). URLSession 에는 연결 단계만 재는 값이 없어서
/// 요청과 함께 같은 host:port 로 TCP 연결을 따로 열어 본다 — 6초 안에 안 붙으면 요청을 끊고 «연결 시간 초과»로 던진다.
/// 붙었으면 요청은 그대로 두고 그 맥은 30초 동안 다시 재지 않는다. 그래서 맥 하나가 꺼져도 6초 만에 다음 맥으로 넘어간다.
enum Reach {
    static let connectTimeout: Double = 6
    private static let lock = NSLock()
    nonisolated(unsafe) private static var okUntil: [String: Date] = [:]

    private static func recentlyOk(_ k: String) -> Bool { lock.lock(); defer { lock.unlock() }; return (okUntil[k] ?? .distantPast) > Date() }
    private static func mark(_ k: String, _ ok: Bool) { lock.lock(); okUntil[k] = ok ? Date().addingTimeInterval(30) : nil; lock.unlock() }

    private enum Step { case done(Data, URLResponse), connected }

    static func data(_ session: URLSession, _ r: URLRequest) async throws -> (Data, URLResponse) {
        guard let u = r.url, let host = u.host, !host.isEmpty else { return try await session.data(for: r) }
        let port = UInt16(u.port ?? (u.scheme == "http" ? 80 : 443))
        let k = "\(host):\(port)"
        if recentlyOk(k) {
            do { return try await session.data(for: r) }
            catch { if (error as? URLError)?.code == .timedOut || (error as? URLError)?.code == .cannotConnectToHost { mark(k, false) }; throw error }
        }
        return try await withThrowingTaskGroup(of: Step.self) { g in
            g.addTask { let (d, resp) = try await session.data(for: r); return .done(d, resp) }
            g.addTask {
                if await tcp(host, port, connectTimeout) { mark(k, true); return .connected }
                try Task.checkCancellation()
                throw ApiError(message: "연결 시간 초과(\(Int(connectTimeout))초) — \(host)", code: 0)
            }
            while let step = try await g.next() {
                if case .done(let d, let resp) = step { g.cancelAll(); return (d, resp) }
            }
            throw ApiError(message: "응답 없음", code: 0)
        }
    }

    private final class Probe: @unchecked Sendable {
        let c: NWConnection
        let q = DispatchQueue(label: "kr.joonlab.cchistory.reach")
        var cont: CheckedContinuation<Bool, Never>?
        init(_ c: NWConnection) { self.c = c }
        func finish(_ ok: Bool) {   // q 에서만 부른다
            guard let k = cont else { return }
            cont = nil; c.stateUpdateHandler = nil; c.cancel(); k.resume(returning: ok)
        }
    }

    /// TCP 연결만 열어 본다(TLS·HTTP 없음). 붙으면 true, 거부·경로 없음·제한 시간이면 false.
    static func tcp(_ host: String, _ port: UInt16, _ timeout: Double) async -> Bool {
        guard let p = NWEndpoint.Port(rawValue: port) else { return true }
        let pr = Probe(NWConnection(host: NWEndpoint.Host(host), port: p, using: .tcp))
        return await withTaskCancellationHandler {
            await withCheckedContinuation { (k: CheckedContinuation<Bool, Never>) in
                pr.q.async {
                    pr.cont = k
                    pr.c.stateUpdateHandler = { st in
                        switch st {
                        case .ready: pr.finish(true)
                        case .failed, .waiting, .cancelled: pr.finish(false)
                        default: break
                        }
                    }
                    pr.q.asyncAfter(deadline: .now() + timeout) { pr.finish(false) }
                    pr.c.start(queue: pr.q)
                }
            }
        } onCancel: { pr.q.async { pr.finish(false) } }
    }
}

private func str(_ o: [String: Any], _ k: String) -> String? { o[k] as? String }
private func dbl(_ o: [String: Any], _ k: String) -> Double? { (o[k] as? NSNumber)?.doubleValue }
private func strings(_ v: Any?) -> [String] { (v as? [Any])?.compactMap { $0 as? String } ?? [] }
private func enc(_ s: String) -> String {
    var cs = CharacterSet.urlQueryAllowed; cs.remove(charactersIn: "&=+?#/")
    return s.addingPercentEncoding(withAllowedCharacters: cs) ?? s
}

enum HistApi {
    static func parseIndex(_ data: Data, _ m: Machine, fetchedAt: Int64) throws -> HistIndex {
        guard let d = try JSONSerialization.jsonObject(with: data) as? [String: Any], let arr = d["items"] as? [[String: Any]] else {
            throw ApiError(message: "목록 모양이 다름", code: 0)
        }
        var items: [Sess] = []
        items.reserveCapacity(arr.count)
        for o in arr {
            guard let sid = str(o, "sessionId") else { continue }
            let name = str(o, "name").flatMap { $0.trimmingCharacters(in: .whitespaces).isEmpty ? nil : $0 }
            let desc = str(o, "description").flatMap { $0.trimmingCharacters(in: .whitespaces).isEmpty ? nil : $0 }
            let preview = cleanPreview(str(o, "preview") ?? "")
            let tags = strings(o["tags"])
            let project = str(o, "project") ?? ""
            let projName = project.trimmingCharacters(in: CharacterSet(charactersIn: "/")).components(separatedBy: "/").last ?? ""
            let hay = nfc([name, preview, desc, tags.joined(separator: " "), projName].compactMap { $0 }.joined(separator: "\n")).lowercased()
            items.append(Sess(sid: sid, type: str(o, "type") ?? "session", project: project,
                              fileSize: (o["fileSize"] as? NSNumber)?.int64Value ?? 0,
                              first: parseTime(o["first"]), last: parseTime(o["last"]),
                              messageCount: (o["messageCount"] as? NSNumber)?.intValue ?? 0,
                              preview: preview, name: name, tags: tags, description: desc,
                              folders: strings(o["folders"]), bookmarked: (o["bookmarked"] as? Bool) ?? false,
                              owner: str(o, "owner"), hosts: strings(o["hosts"]), hay: hay))
        }
        // 같은 sessionId 두 줄(실측 32쌍) → 가장 최근·큰 한 줄만
        var best: [String: Sess] = [:]
        for s in items {
            if let b = best[s.sid], (b.at, b.fileSize) >= (s.at, s.fileSize) { continue }
            best[s.sid] = s
        }
        let sorted = best.values.sorted { $0.at > $1.at }
        var folders: [String: Folder] = [:]
        for (id, v) in (d["collections"] as? [String: Any]) ?? [:] {
            guard let c = v as? [String: Any] else { continue }
            folders[id] = Folder(id: id, name: str(c, "name") ?? id, icon: str(c, "icon"), color: str(c, "color"),
                                 parent: str(c, "parent"), description: str(c, "description"),
                                 count: (c["count"] as? NSNumber)?.intValue ?? 0)
        }
        let age = dbl(d, "indexAgeSec")
        return HistIndex(machine: m, generatedAt: str(d, "generatedAt"), indexAgeSec: age, fetchedAt: fetchedAt,
                         items: sorted, folders: folders, builtAt: age.map { fetchedAt - Int64($0 * 1000) },
                         refreshRequested: (d["refreshRequested"] as? Bool) ?? false,
                         warning: str(d, "warning").flatMap { $0.trimmingCharacters(in: .whitespaces).isEmpty ? nil : $0 })
    }

    static func messages(_ m: Machine, _ sid: String, before: Int64? = nil, until: String? = nil, limit: Int = 40) async throws -> Page {
        var q = "?limit=\(limit)"
        if let before { q += "&before=\(before)" }
        if let until { q += "&until=\(enc(until))" }
        let d = try await Http.call("\(m.base)/api/v1/history/sessions/\(sid)/messages\(q)", timeout: 20)
        let arr = (d["items"] as? [[String: Any]]) ?? []
        let items: [Msg] = arr.compactMap { o in
            var qs: [Question]? = nil
            if let a = o["questions"] as? [[String: Any]] {
                qs = a.map { q in Question(question: str(q, "question") ?? "",
                                           options: ((q["options"] as? [[String: Any]]) ?? []).map { str($0, "label") ?? "" }) }
            }
            var m = Msg(kind: str(o, "kind") ?? "", id: str(o, "id") ?? str(o, "toolUseId"), ts: dbl(o, "ts"), text: str(o, "text"),
                        name: str(o, "name"), summary: str(o, "summary"), status: str(o, "status"), questions: qs,
                        answer: str(o, "answer"), queued: (o["queued"] as? Bool) ?? false, compact: (o["compact"] as? Bool) ?? false)
            if m.kind == "user", let t = m.text, let r = reclassUser(t) {
                if r.0 == DROP { return nil }
                m.kind = r.0; m.text = r.1; m.compact = r.2
            }
            return m
        }
        return Page(items: items, before: (d["before"] as? NSNumber)?.int64Value)
    }

    static func chain(_ m: Machine, _ sid: String) async throws -> [Seg] {
        let d = try await Http.call("\(m.base)/api/v1/history/sessions/\(sid)/chain", timeout: 35)
        return ((d["segments"] as? [[String: Any]]) ?? []).compactMap { o in
            str(o, "sessionId").map { Seg(sid: $0, untilUuid: str(o, "untilUuid"), count: (o["messageCount"] as? NSNumber)?.intValue ?? 0) }
        }
    }

    static func search(_ m: Machine, _ q: String, mode: String, scope: String, cmd: Bool, perTerm: Bool, limit: Int) async throws -> SearchRes {
        let d = try await Http.call("\(m.base)/api/v1/history/search?q=\(enc(q))&scope=\(scope)&mode=\(mode)&limit=\(limit)&cmd=\(cmd ? 1 : 0)&per_term=\(perTerm ? 1 : 0)", timeout: 35)
        let hits = ((d["results"] as? [[String: Any]]) ?? []).compactMap { o in
            str(o, "key").map { Hit(sid: $0, snippet: str(o, "snippet"), score: dbl(o, "score")) }
        }
        let notes = ((d["notes"] as? [[String: Any]]) ?? []).map { Note(from: str($0, "from") ?? "", to: str($0, "to") ?? "", why: str($0, "why") ?? "") }
            .filter { !$0.why.trimmingCharacters(in: .whitespaces).isEmpty }
        var th: [String: Set<String>]? = nil
        if let o = d["termHits"] as? [String: Any] { th = o.mapValues { Set(strings($0)) } }
        return SearchRes(hits: hits, terms: strings(d["terms"]), notes: notes, termHits: th, capped: hits.count >= limit)
    }

    static func live(_ m: Machine) async throws -> [String: LiveRow] {
        let d = try await Http.call("\(m.base)/api/v1/history/live", timeout: 8)
        var out: [String: LiveRow] = [:]
        for (k, v) in (d["sessions"] as? [String: Any]) ?? [:] {
            guard let o = v as? [String: Any] else { continue }
            out[k] = LiveRow(machine: m, surfaceId: str(o, "surfaceId") ?? "", status: str(o, "status") ?? "",
                             statusLabel: str(o, "statusLabel") ?? "", title: str(o, "title") ?? "")
        }
        return out
    }

    /// 기록 앱의 유일한 쓰기(D4-b).
    static func bookmark(_ m: Machine, _ sid: String, on: Bool) async throws {
        _ = try await Http.call("\(m.base)/api/v1/history/bookmarks", post: ["sessionId": sid, "on": on])
    }
}

/// 인덱스 캐시 — 열 때 바로 목록을 보이고, 받을 때는 ETag 로 304 를 노린다(맥마다 ETag 가 다르므로 온 맥을 같이 적는다).
enum IndexCache {
    private static var dir: URL {
        let d = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        return d
    }
    private static var body: URL { dir.appendingPathComponent("history-index.json") }
    private static var meta: URL { dir.appendingPathComponent("history-index.meta.json") }

    static func load() -> (HistIndex, String?)? {
        guard let b = try? Data(contentsOf: body), let md = try? Data(contentsOf: meta),
              let mt = try? JSONSerialization.jsonObject(with: md) as? [String: Any],
              let m = machineOf(mt["machine"] as? String) else { return nil }
        let fetched = (mt["fetchedAt"] as? NSNumber)?.int64Value ?? 0
        guard var ix = try? HistApi.parseIndex(b, m, fetchedAt: fetched) else { return nil }
        if let built = (mt["builtAt"] as? NSNumber)?.int64Value { ix.builtAt = built }
        return (ix, mt["etag"] as? String)
    }

    static func save(_ raw: Data, _ m: Machine, etag: String?, fetchedAt: Int64, builtAt: Int64?) {
        try? raw.write(to: body, options: .atomic)
        touch(m, etag: etag, fetchedAt: fetchedAt, builtAt: builtAt)
    }

    static func touch(_ m: Machine, etag: String?, fetchedAt: Int64, builtAt: Int64?) {
        var o: [String: Any] = ["machine": m.key, "fetchedAt": fetchedAt]
        if let etag { o["etag"] = etag }
        if let builtAt { o["builtAt"] = builtAt }
        if let d = try? JSONSerialization.data(withJSONObject: o) { try? d.write(to: meta, options: .atomic) }
    }
}
