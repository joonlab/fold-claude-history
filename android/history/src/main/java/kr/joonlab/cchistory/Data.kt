package kr.joonlab.cchistory

import android.content.Context
import kr.joonlab.core.ApiError
import kr.joonlab.core.Http
import kr.joonlab.core.MACHINES
import kr.joonlab.core.Machine
import kr.joonlab.core.dbl
import kr.joonlab.core.str
import org.json.JSONArray
import org.json.JSONObject
import java.io.File
import java.net.URLEncoder
import java.text.Normalizer
import java.time.Instant
import java.time.LocalDateTime
import java.time.OffsetDateTime
import java.time.ZoneId

/** 기록 목록 한 줄(에이전트 /api/v1/history/index 의 items[]). 시각은 epoch ms. */
data class Sess(
    val sid: String,
    val type: String,               // session · ghost
    val project: String,
    val fileSize: Long,
    val first: Long?,
    val last: Long?,
    val messageCount: Int,
    val preview: String,
    val name: String?,
    val tags: List<String>,
    val description: String?,
    val folders: List<String>,
    val bookmarked: Boolean,
    val owner: String?,             // hand — 지금 이 세션을 잡고 있는 맥(laptop · home)
    val hosts: List<String>,
) {
    val title get() = name ?: preview.ifBlank { "(내용 없음)" }
    /**
     * 앱 안 즉시 필터용 — 제목·미리보기·설명·태그·프로젝트 **폴더 이름**(웹 v2 와 같다). 단어마다 이 중 어디든 있으면 된다(필드 교차).
     * 프로젝트는 경로 전체가 아니라 마지막 폴더 이름만 — 'joon'·'desktop'·'날짜별' 같은 경로 조각으로 다 걸리던 문제.
     * 필드 사이는 줄바꿈이라 «구» 하나가 두 필드에 걸쳐 맞지는 않는다(구 안의 공백은 한 칸으로 접힌다).
     */
    val hay: String by lazy {
        listOfNotNull(name, preview, description, tags.joinToString(" "), project.trimEnd('/').substringAfterLast('/'))
            .joinToString("\n").let { nfc(it).lowercase() }
    }
    val at get() = last ?: first ?: 0L
}

data class Folder(val id: String, val name: String, val icon: String?, val color: String?, val parent: String?,
                  val description: String?, val count: Int)

data class HistIndex(
    val machine: Machine,
    val generatedAt: String?,
    val indexAgeSec: Double?,
    val fetchedAt: Long,            // 폰이 받은(또는 304 로 확인한) 시각
    val items: List<Sess>,
    val folders: Map<String, Folder>,
    /** 인덱스가 만들어진 절대 시각(ms) = 받은 시각 − indexAgeSec. 304 로 «그대로»만 확인했을 때는 바꾸지 않는다 */
    val builtAt: Long? = indexAgeSec?.let { fetchedAt - (it * 1000).toLong() },
    /** 에이전트가 «뒤에서 갱신 중»이라며 옛 목록을 줬다 — 몇 초 뒤 한 번 더 받는다 */
    val refreshRequested: Boolean = false,
    /** 에이전트 경고(예: 뷰어 :8080 갱신 요청 실패) — 머리에 띄운다 */
    val warning: String? = null,
) {
    /**
     * 지금 기준 인덱스 나이(초) — 만들어진 절대 시각에서 잰다. 모르면 null.
     * (예전엔 indexAgeSec + 받은 뒤 흐른 시간이라, 304 로 fetchedAt 만 새로 찍으면 실제보다 젊게 나왔다)
     */
    fun ageSec(now: Long = System.currentTimeMillis()) = builtAt?.let { ((now - it) / 1000.0).coerceAtLeast(0.0) }
    /** 믿기 어려운 목록 — 경고가 있거나 10분 넘게 묵었다(에이전트는 그 전에 갱신을 기다려 준다) → 다른 맥도 받아 본다 */
    fun stale(now: Long = System.currentTimeMillis()) = warning != null || (ageSec(now) ?: 0.0) > 600
}

/** 대화 한 줄(transcript.parse_line 의 항목). divider 는 앱이 끼우는 «이전 파일에서 이어짐» 줄이다. */
data class Msg(
    val kind: String,               // user · assistant · tool · question · system · command · peer · divider (모르는 값은 시스템 칩으로)
    val id: String?,
    val ts: Double?,
    val text: String?,
    val name: String? = null,
    val summary: String? = null,
    val status: String? = null,     // tool/question: done · error · pending · null(모름)
    val questions: JSONArray? = null,
    val answer: String? = null,
    val queued: Boolean = false,    // 작업 중에 보낸 말(queued_command · enqueue)
    val compact: Boolean = false,   // 압축 요약 칩 — 첫 줄만 보이고 펼치면 본문
) {
    /** 사람이 직접 친 명령 — 인자 있는 슬래시 명령(«/이름 인자»)·! 명령 입력. 시스템 토글로 숨기지 않고 말풍선으로 그린다 */
    val humanCommand get() = kind == "command" && text?.trim()?.let { it.startsWith("! ") || ' ' in it } == true
    /** «시스템» 토글로 숨기는 줄 — 사람 말·Claude 답·도구·질문·구분선이 아닌 것 전부(모르는 kind 포함) */
    val sysLike get() = kind !in setOf("user", "assistant", "tool", "question", "divider") && !humanCommand
}

// ── 사람 말풍선 방어 — 에이전트가 아직 옛 판정(사람 말이 아닌 줄을 kind=user 로)으로 줄 때 앱에서 한 번 더 가른다 ──
// 웹 v2 인덱서(~/.claude/update-index.py)·agent/transcript.py _special_user_item 과 같은 접두 규칙.
private val BASH_INPUT_RE = Regex("<bash-input>(.*?)</bash-input>", RegexOption.DOT_MATCHES_ALL)
private val PEER_FROM_RE = Regex("<(?:teammate-message|agent-message|cross-session-message)\\b[^>]*?\\b(?:teammate_id|from)=\"([^\"]+)\"")
private val PEER_BLOCK_RE = Regex("<(teammate-message|agent-message|cross-session-message)\\b[^>]*>(.*?)</\\1>", RegexOption.DOT_MATCHES_ALL)
private val PEER_PREAMBLE_RE = Regex("^\\s*Another Claude session sent a message[^\\n]{0,80}:\\s*")
private val PEER_WARNING_RE = Regex("(?:IMPORTANT: This is NOT from your user|This came from another Claude session).*$", RegexOption.DOT_MATCHES_ALL)

private const val DROP = "drop"

/** kind=user 로 온 줄 중 사람 말이 아닌 것 → (kind, text, compact). 사람 말이면 null, 버릴 줄이면 kind = "drop". */
fun reclassUser(text: String): Triple<String, String, Boolean>? {
    val s = text.trimStart()
    if (s.startsWith("<bash-stdout") || s.startsWith("<bash-stderr") || s.startsWith("<local-command-stdout") || s.startsWith("<local-command-stderr"))
        return Triple("system", WS_RE.replace(TAGS_RE.replace(s, " "), " ").trim().take(240), false)
    BASH_INPUT_RE.find(s)?.let { return Triple("command", "! " + it.groupValues[1].trim(), false) }
    if (s.startsWith("<command-name>")) return Triple("command", WS_RE.replace(TAGS_RE.replace(s, " "), " ").trim(), false)
    if (s.startsWith("[Request interrupted") || s.startsWith("Caveat:")) return Triple("system", s.take(240), false)
    if (s.startsWith("This session is being continued")) return Triple("system", "이전 대화 요약 (${"%,d".format(s.length)}자) — 눌러서 펼치기\n" + s.take(4000), true)
    if (PEER_PREAMBLE_RE.containsMatchIn(s) || PEER_BLOCK_RE.containsMatchIn(s)) {
        val who = PEER_FROM_RE.find(s)?.groupValues?.get(1) ?: "다른 세션"
        val bodies = PEER_BLOCK_RE.findAll(s).map { it.groupValues[2].trim() }.filter { it.isNotEmpty() && !it.startsWith("{") }.toMutableList()
        PEER_WARNING_RE.replace(PEER_PREAMBLE_RE.replace(PEER_BLOCK_RE.replace(s, ""), ""), "").trim().takeIf { it.isNotEmpty() }?.let { bodies.add(it) }
        // 본문이 라이프사이클 JSON(idle·shutdown 알림)뿐이면 버린다(에이전트·인덱서와 같다)
        if (bodies.isEmpty()) return Triple(DROP, "", false)
        return Triple("peer", "$who: " + bodies.joinToString("\n\n").take(2000), false)
    }
    return null
}

data class Page(val items: List<Msg>, val before: Long?)
data class Seg(val sid: String, val untilUuid: String?, val count: Int)
data class Hit(val sid: String, val snippet: String?, val score: Double?)
data class Note(val from: String, val to: String, val why: String)
/**
 * 본문 검색 응답 — terms = 서버가 해석한 단어(따옴표 구·URL 정규화·유튜브 ID), notes = 그렇게 바꾼 이유.
 * termHits = 단어별로 그 단어가 본문에 든 세션(여러 단어일 때만) — «제목에 한 단어 + 본문에 다른 단어»를 맞춘다.
 * capped = 결과가 limit 에 닿았다(뒤가 잘렸을 수 있다).
 */
data class SearchRes(val hits: List<Hit>, val terms: List<String>, val notes: List<Note>,
                     val termHits: Map<String, Set<String>>?, val capped: Boolean)
data class LiveRow(val machine: Machine, val surfaceId: String, val status: String, val statusLabel: String, val title: String)

/** D2 — 홈맥 우선, 안 되면 노트북. */
val ORDER: List<Machine> = MACHINES.filter { it.key != "work" }.sortedBy { if (it.key == "home") 0 else 1 }
fun machineOf(key: String?) = MACHINES.firstOrNull { it.key == key }

private val TAGS_RE = Regex("<[^>]{1,200}>")
private val WS_RE = Regex("\\s+")

/** 미리보기의 주입 태그(<pasted_content …> 등)를 떼고 한 줄로. */
fun cleanPreview(s: String) = WS_RE.replace(TAGS_RE.replace(s, " "), " ").trim()

private fun parseTime(v: Any?): Long? = when (v) {
    null, JSONObject.NULL -> null
    is Number -> v.toLong().let { if (it < 100_000_000_000L) it * 1000 else it }   // 초면 ms 로
    is String -> runCatching { Instant.parse(v).toEpochMilli() }.recoverCatching { OffsetDateTime.parse(v).toInstant().toEpochMilli() }
        // ghost 는 시간대 없는 ISO('2026-09-25T06:50:08.385000')로 온다 — 맥 로컬 시각으로 본다(맥·폰 시간대가 같다는 가정).
        // 못 읽으면 at=0 이 되어 «1970년 1월 1일» 묶음으로 가고 날짜 필터에서 빠졌다
        .recoverCatching { LocalDateTime.parse(v).atZone(ZoneId.systemDefault()).toInstant().toEpochMilli() }
        .getOrNull()
    else -> null
}

/** 한글 자모 분리(NFD) 문자열도 같게 비교하도록 — 웹 v2 의 normalize('NFC'). */
fun nfc(s: String): String = Normalizer.normalize(s, Normalizer.Form.NFC)

// ── 검색어 해석 — 웹 history-viewer.html parseSearchQuery/normalizeUrlTerm(= 서버 parse_search_query)을 그대로 옮긴 것 ──
// 따옴표 "구절"은 한 단어, URL 은 https://·www.·추적값(utm_*·si 등)을 떼고, 유튜브 링크는 영상 ID 로.
// ⚠ 서버와 규칙이 어긋나면 «서버는 찾았는데 화면 필터가 떨군다»가 생긴다 — 바꿀 땐 웹·서버와 같이 바꿀 것.
private val TRACKING = setOf("si", "fbclid", "gclid", "igshid", "mc_cid", "mc_eid", "ref_src", "feature", "pp", "ab_channel")
private val URL_RE = Regex("^(?:[a-z][a-z0-9+.-]*://)?(?:www\\.|m\\.)?((?:[a-z0-9-]+\\.)+[a-z]{2,})(/\\S*)?$", RegexOption.IGNORE_CASE)
private val YT_ID_RE = Regex("^[A-Za-z0-9_-]{11}$")
private val TOKEN_RE = Regex("\"([^\"]*)\"|(\\S+)")

/** URL 하나를 검색용으로 — (바꾼 단어, 바꾼 이유 또는 null). URL 이 아니면 그대로. */
fun normalizeUrlTerm(term: String): Pair<String, String?> {
    if ('/' !in term && "://" !in term && !term.lowercase().startsWith("www.")) return term to null
    val m = URL_RE.matchEntire(term) ?: return term to null
    val host = m.groupValues[1].lowercase()
    val rest = m.groupValues[2]
    val qi = rest.indexOf('?')
    val path = if (qi >= 0) rest.substring(0, qi) else rest
    var query = if (qi >= 0) rest.substring(qi + 1) else ""
    val hi = query.indexOf('#')
    if (hi >= 0) query = query.substring(0, hi)
    val params = query.split('&').filter { it.isNotEmpty() }
    var vid: String? = null
    if (host == "youtu.be") {
        vid = path.trim('/').split('/')[0]
    } else if (host.endsWith("youtube.com")) {
        if (path.startsWith("/shorts/") || path.startsWith("/live/") || path.startsWith("/embed/")) {
            val parts = path.split('/')
            vid = if (parts.size > 2) parts[2] else null
        } else {
            for (kv in params) if (kv.startsWith("v=")) vid = kv.substring(2)
        }
    }
    if (vid != null && YT_ID_RE.matches(vid)) return vid to "유튜브 영상 ID «$vid»로 검색(공유 링크마다 바뀌는 si 등은 무시)"
    val kept = params.filter { kv -> kv.substringBefore('=').lowercase() !in TRACKING && !kv.lowercase().startsWith("utm_") }
    val norm = host + path.trimEnd('/') + (if (kept.isNotEmpty()) "?" + kept.joinToString("&") else "")
    if (norm.lowercase() == term.lowercase()) return term to null
    val dropped = params.filter { it !in kept }.map { it.substringBefore('=') }
    val why = "주소 앞부분(https://·www.)" + (if (dropped.isNotEmpty()) "과 추적값(${dropped.joinToString(", ")})" else "") + "을 떼고 검색"
    return norm to why
}

/** 질의 → (단어들, 안내). 단어는 원래 대소문자 그대로 — 비교할 땐 [termsLower]. */
fun parseSearchQuery(q: String): Pair<List<String>, List<Note>> {
    val s = nfc(q).trim().replace('“', '"').replace('”', '"')
    val raw = ArrayList<String>()
    for (m in TOKEN_RE.findAll(s)) {
        val ph = m.groups[1]
        if (ph != null) {
            val t = WS_RE.replace(ph.value, " ").trim()
            if (t.isNotEmpty()) raw.add(t)
        } else {
            val t = m.groupValues[2].trim('"')
            if (t.isNotEmpty()) raw.add(t)
        }
    }
    val terms = ArrayList<String>()
    val notes = ArrayList<Note>()
    for (t in raw) {
        val (nt, why) = normalizeUrlTerm(t)
        if (why != null) notes.add(Note(t, nt, why))
        if (nt.isNotEmpty() && nt !in terms) terms.add(nt)
    }
    return terms to notes
}

/** 비교용 소문자·NFC 단어들. */
fun termsLower(terms: List<String>) = terms.map { nfc(it).lowercase() }.filter { it.isNotEmpty() }

private fun JSONArray?.strings() = if (this == null) emptyList() else (0 until length()).map { getString(it) }

object HistApi {
    private fun enc(s: String) = URLEncoder.encode(s, "UTF-8")

    fun parseIndex(body: String, m: Machine, fetchedAt: Long): HistIndex {
        val d = JSONObject(body)
        val arr = d.getJSONArray("items")
        val items = ArrayList<Sess>(arr.length())
        for (i in 0 until arr.length()) {
            val o = arr.getJSONObject(i)
            items.add(Sess(
                sid = o.getString("sessionId"), type = o.optString("type", "session"),
                project = o.optString("project"), fileSize = o.optLong("fileSize"),
                first = parseTime(o.opt("first")), last = parseTime(o.opt("last")),
                messageCount = o.optInt("messageCount"),
                preview = cleanPreview(o.optString("preview")),
                name = o.str("name")?.takeIf { it.isNotBlank() },
                tags = o.optJSONArray("tags").strings(),
                description = o.str("description")?.takeIf { it.isNotBlank() },
                folders = o.optJSONArray("folders").strings(),
                bookmarked = o.optBoolean("bookmarked"),
                owner = o.str("owner"),
                hosts = o.optJSONArray("hosts").strings(),
            ))
        }
        // 같은 sessionId 가 두 줄로 오는 일이 있다(projects/- 사본·같은 폴더 이중 행 — 실측 32쌍).
        // 목록 LazyColumn 키가 sid 라 겹치면 앱이 죽는다 → 가장 최근(at)·큰(fileSize) 한 줄만 남긴다
        val uniq = if (items.size == items.distinctBy { it.sid }.size) items
            else items.groupBy { it.sid }.values.map { g -> g.maxWith(compareBy<Sess>({ it.at }, { it.fileSize })) }
        val sorted = uniq.sortedByDescending { it.at }
        val cols = d.optJSONObject("collections") ?: JSONObject()
        val folders = cols.keys().asSequence().associateWith { id ->
            val c = cols.getJSONObject(id)
            Folder(id, c.optString("name", id), c.str("icon"), c.str("color"), c.str("parent"), c.str("description"), c.optInt("count"))
        }
        return HistIndex(m, d.str("generatedAt"), d.dbl("indexAgeSec"), fetchedAt, sorted, folders,
            refreshRequested = d.optBoolean("refreshRequested"), warning = d.str("warning")?.takeIf { it.isNotBlank() })
    }

    fun messages(m: Machine, sid: String, before: Long? = null, until: String? = null, limit: Int = 40): Page {
        val q = buildString {
            append("?limit=$limit")
            if (before != null) append("&before=$before")
            if (until != null) append("&until=${enc(until)}")
        }
        val d = Http.call("${m.base}/api/v1/history/sessions/$sid/messages$q", readMs = 20000)
        val arr = d.getJSONArray("items")
        val items = (0 until arr.length()).mapNotNull { i ->
            val o = arr.getJSONObject(i)
            val m = Msg(kind = o.optString("kind"), id = o.str("id") ?: o.str("toolUseId"), ts = o.dbl("ts"), text = o.str("text"),
                name = o.str("name"), summary = o.str("summary"), status = o.str("status"),
                questions = o.optJSONArray("questions"), answer = o.str("answer"),
                queued = o.optBoolean("queued"), compact = o.optBoolean("compact"))
            // 사람 말풍선은 사람 말만 — bash 출력·중단 표시·팀원 메시지·압축 요약이 user 로 오면 칩으로 돌린다
            val r = if (m.kind == "user" && m.text != null) reclassUser(m.text) else null
            when {
                r == null -> m
                r.first == DROP -> null
                else -> m.copy(kind = r.first, text = r.second, compact = r.third)
            }
        }
        return Page(items, if (d.isNull("before")) null else d.getLong("before"))
    }

    fun chain(m: Machine, sid: String): List<Seg> {
        val d = Http.call("${m.base}/api/v1/history/sessions/$sid/chain", readMs = 35000)
        val arr = d.optJSONArray("segments") ?: return emptyList()
        return (0 until arr.length()).mapNotNull { i ->
            val o = arr.getJSONObject(i)
            o.str("sessionId")?.let { Seg(it, o.str("untilUuid"), o.optInt("messageCount")) }
        }
    }

    /**
     * 본문 검색 — scope = content(내 말 + Claude 답) · user(내 프롬프트만), cmd = Claude 가 실행한 명령·경로까지.
     * perTerm = 단어별 결과(termHits)도 달라고 한다. limit 은 에이전트 상한 5000 안에서.
     */
    fun search(m: Machine, q: String, mode: String, scope: String = "content", cmd: Boolean = false,
               perTerm: Boolean = false, limit: Int = 500): SearchRes {
        val d = Http.call("${m.base}/api/v1/history/search?q=${enc(q)}&scope=$scope&mode=$mode&limit=$limit" +
            "&cmd=${if (cmd) 1 else 0}&per_term=${if (perTerm) 1 else 0}", readMs = 35000)
        val arr = d.optJSONArray("results") ?: JSONArray()
        val hits = (0 until arr.length()).map { i ->
            val o = arr.getJSONObject(i)
            Hit(o.getString("key"), o.str("snippet"), o.dbl("score"))
        }
        val notes = d.optJSONArray("notes")?.let { a ->
            (0 until a.length()).mapNotNull { i -> a.optJSONObject(i)?.let { Note(it.optString("from"), it.optString("to"), it.optString("why")) } }
                .filter { it.why.isNotBlank() }
        }.orEmpty()
        val th = d.optJSONObject("termHits")?.let { o ->
            o.keys().asSequence().associateWith { k -> o.optJSONArray(k).strings().toSet() }
        }
        return SearchRes(hits, d.optJSONArray("terms").strings(), notes, th, hits.size >= limit)
    }

    fun live(m: Machine): Map<String, LiveRow> {
        val d = Http.call("${m.base}/api/v1/history/live", readMs = 8000)
        val s = d.optJSONObject("sessions") ?: return emptyMap()
        return s.keys().asSequence().associateWith { k ->
            val o = s.getJSONObject(k)
            LiveRow(m, o.optString("surfaceId"), o.optString("status"), o.optString("statusLabel"), o.optString("title"))
        }
    }

    /** 기록 앱의 유일한 쓰기(D4-b). */
    fun bookmark(m: Machine, sid: String, on: Boolean): JSONObject =
        Http.call("${m.base}/api/v1/history/bookmarks", JSONObject().put("sessionId", sid).put("on", on))
}

/**
 * 인덱스 캐시 — 열 때 바로 목록을 보이고(오프라인에서도), 받을 때는 ETag 로 304 를 노린다.
 * ETag 는 맥마다 다르므로 캐시가 온 맥을 같이 적는다.
 */
class IndexCache(ctx: Context) {
    private val body = File(ctx.filesDir, "history-index.json")
    private val meta = File(ctx.filesDir, "history-index.meta.json")

    fun load(): Pair<HistIndex, String?>? = runCatching {
        if (!body.exists() || !meta.exists()) return null
        val mt = JSONObject(meta.readText())
        val m = machineOf(mt.optString("machine")) ?: return null
        val ix = HistApi.parseIndex(body.readText(), m, mt.optLong("fetchedAt"))
        // 304 로 확인만 한 뒤엔 fetchedAt 이 본문을 받은 시각이 아니다 — 만들어진 시각은 따로 적어 둔 값을 쓴다
        (if (mt.has("builtAt")) ix.copy(builtAt = mt.getLong("builtAt")) else ix) to mt.str("etag")
    }.getOrNull()

    fun save(raw: String, m: Machine, etag: String?, fetchedAt: Long, builtAt: Long?) {
        body.writeText(raw)
        touch(m, etag, fetchedAt, builtAt)
    }

    fun touch(m: Machine, etag: String?, fetchedAt: Long, builtAt: Long?) {
        meta.writeText(JSONObject().put("machine", m.key).put("etag", etag).put("fetchedAt", fetchedAt)
            .apply { if (builtAt != null) put("builtAt", builtAt) }.toString())
    }
}

fun errText(e: Throwable): String = when (e) {
    is ApiError -> e.message ?: "오류"
    is java.net.SocketTimeoutException -> "시간 초과"
    is java.net.UnknownHostException -> "주소를 못 찾음(Tailscale 꺼짐?)"
    is java.net.ConnectException -> "연결 거부"
    else -> e.message ?: e.javaClass.simpleName
}

/**
 * 관제실 앱으로 건너가기(DESIGN D7). 기록 앱은 쓰기를 하지 않는다 — 이어가기도 링크만 열고,
 * 맥 고르기·다른 맥 실행 검사·워크스페이스 만들기는 관제실 앱이 맡는다.
 * 관제실 앱이 없으면 버튼을 숨긴다(누르면 죽는 버튼을 두지 않는다). 매니페스트 <queries> 필요.
 */
object Ctl {
    fun installed(ctx: Context) = android.content.Intent(android.content.Intent.ACTION_VIEW,
        android.net.Uri.parse("cmuxremote://tab/laptop/00000000-0000-0000-0000-000000000000")).resolveActivity(ctx.packageManager) != null

    private fun open(ctx: Context, uri: String) = runCatching {
        ctx.startActivity(android.content.Intent(android.content.Intent.ACTION_VIEW, android.net.Uri.parse(uri))
            .addFlags(android.content.Intent.FLAG_ACTIVITY_NEW_TASK))
    }.isSuccess

    /** 살아 있는 탭 → 관제실의 그 탭 대화. 맥과 surface 를 늘 명시한다. */
    fun openTab(ctx: Context, live: LiveRow) = open(ctx, "cmuxremote://tab/${live.machine.key}/${live.surfaceId}")

    fun resume(ctx: Context, sid: String, title: String?) =
        open(ctx, "cmuxremote://resume/$sid" + (title?.let { "?title=" + URLEncoder.encode(it.take(120), "UTF-8") } ?: ""))
}

/** cchistory://session/{sid} → sid (관제실 대화 머리의 «전체 기록»). */
fun linkSid(u: android.net.Uri?): String? =
    u?.takeIf { it.scheme == "cchistory" && it.host == "session" }?.pathSegments?.firstOrNull()
        ?.takeIf { Regex("^[0-9a-fA-F-]{8,64}$").matches(it) }?.lowercase()
