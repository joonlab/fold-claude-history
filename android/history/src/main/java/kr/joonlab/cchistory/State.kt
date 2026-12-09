package kr.joonlab.cchistory

import android.content.Context
import androidx.compose.foundation.lazy.LazyListState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.async
import kotlinx.coroutines.awaitAll
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import kotlin.coroutines.coroutineContext
import kr.joonlab.core.Http
import kr.joonlab.core.Machine
import java.time.Instant
import java.time.LocalDate
import java.time.ZoneId
import java.time.format.DateTimeFormatter
import java.util.Locale

/**
 * 앱 전체 상태 — 액티비티 뿌리에서 한 번 만든다. 매니페스트 configChanges 로 자세를 바꿔도 액티비티가
 * 다시 만들어지지 않으므로 선택·검색어·필터·대화 스크롤이 그대로 남는다(DESIGN §4 공통 원칙).
 */
class AppState(private val ctx: Context) {
    private val cache = IndexCache(ctx)
    private var etag: String? = null

    var index by mutableStateOf<HistIndex?>(null)
    var loading by mutableStateOf(false)
    var loadErr by mutableStateOf<String?>(null)
    var live by mutableStateOf<Map<String, LiveRow>>(emptyMap())
    var toast by mutableStateOf<Pair<String, Boolean>?>(null)   // (문구, 오류?)
    /** 관제실 앱이 깔려 있나 — 없으면 «이어가기»·«관제실»·배지 링크를 숨긴다(D7). 앱을 새로 깔면 다음 실행부터 */
    val ctl: Boolean = Ctl.installed(ctx)

    // 선택 — sel2 는 펼침 가로의 «두 세션 나란히» 오른쪽 칸
    var sel by mutableStateOf<String?>(null)
    var sel2 by mutableStateOf<String?>(null)
    var coverDetail by mutableStateOf(false)     // 커버: 대화 화면을 보는 중

    // 필터
    var query by mutableStateOf("")
    var mode by mutableStateOf("hybrid")         // keyword · hybrid · semantic
    var hits by mutableStateOf<List<Hit>?>(null) // 본문 검색 결과(검색 키를 눌렀을 때만)
    var hitsFor by mutableStateOf("")
    var hitTerms by mutableStateOf<List<String>>(emptyList())        // 서버가 해석한 단어 — 강조·교차 일치에 쓴다
    var hitNotes by mutableStateOf<List<Note>>(emptyList())          // URL·유튜브 해석 안내
    var hitTermHits by mutableStateOf<Map<String, Set<String>>?>(null)
    var hitsCapped by mutableStateOf(false)                          // limit 에 닿았다 — 뒤가 잘렸을 수 있다
    var hitsFrom by mutableStateOf<Machine?>(null)                   // 결과를 준 맥(인덱스 맥이 실패하면 다른 맥)
    var searching by mutableStateOf(false)
    var searchErr by mutableStateOf<String?>(null)
    var folder by mutableStateOf<String?>(null)
    var date by mutableStateOf("all")            // all · today · 7d · 30d
    var tags by mutableStateOf<Set<String>>(emptySet())
    var onlyMarked by mutableStateOf(false)
    var onlyLive by mutableStateOf(false)
    var openFolders by mutableStateOf<Set<String>>(emptySet())
    var sheet by mutableStateOf<String?>(null)   // folders · tags (커버·세로의 위에서 덮는 시트)

    val listScroll = LazyListState()

    // 대화 보기 — 도구 줄·시스템/명령 칩을 숨길 수 있다(웹 뷰어의 Tool Calls · 시스템 메시지 토글). 모든 자세에 같이, 저장
    private val prefs = ctx.getSharedPreferences("ui", Context.MODE_PRIVATE)
    var showTools by mutableStateOf(prefs.getBoolean("showTools", true))
        private set
    var showSys by mutableStateOf(prefs.getBoolean("showSys", true))
        private set
    fun toggleTools() { showTools = !showTools; prefs.edit().putBoolean("showTools", showTools).apply() }
    // 본문 검색 범위 — content(내 말 + Claude 답) · user(내 프롬프트만). cmd = Claude 가 실행한 명령·경로까지(기본 끔, 웹과 같다). 저장
    var searchScope by mutableStateOf(prefs.getString("searchScope", "content") ?: "content")
        private set
    var searchCmd by mutableStateOf(prefs.getBoolean("searchCmd", false))
        private set
    fun toggleUserOnly() { searchScope = if (searchScope == "user") "content" else "user"; prefs.edit().putString("searchScope", searchScope).apply() }
    fun toggleCmd() { searchCmd = !searchCmd; prefs.edit().putBoolean("searchCmd", searchCmd).apply() }
    fun toggleSys() { showSys = !showSys; prefs.edit().putBoolean("showSys", showSys).apply() }

    // 자세(M4) — cover · port · land · book(반접힘, 세로 힌지) · table(반접힘, 가로 힌지)
    // 상태로 둔다 — 뿌리 BackHandler 가 «나란히 보기(sel2)는 펼침 가로에서만»을 따라 다시 그려지게
    var posture by mutableStateOf<String?>(null)
        private set
    var tableFolded by mutableStateOf(false)     // 테이블톱: 아래 조작판을 접고 대화를 화면 전체로
    val tableRow = LazyListState()               // 테이블톱 아래 칸의 가로 세션 카드

    /** 자세가 바뀔 때 — 펼친 화면에서 보던 대화가 있으면 커버로 접어도 그 대화를 그대로 보여 준다(목록으로 튕기지 않는다). */
    fun onPosture(p: String) {
        val was = posture
        if (was == p) return
        if (p == "cover" && was != null && sel != null) coverDetail = true
        posture = p
        android.util.Log.i("cchistory", "posture=$p (was $was) sel=${sel?.take(8)} q='$query' folder=$folder")
    }
    private val convs = LinkedHashMap<String, Conv>()

    fun conv(sid: String): Conv = convs.getOrPut(sid) { Conv(sid) }.also {
        // 너무 많이 들고 있지 않는다 — 최근 6개
        while (convs.size > 6) convs.remove(convs.keys.first { k -> k != sel && k != sel2 })
    }

    fun sess(sid: String?) = sid?.let { s -> index?.items?.firstOrNull { it.sid == s } }

    /** 읽을 맥 — 인덱스를 준 맥. 아직 없으면 홈맥. */
    val source: Machine get() = index?.machine ?: ORDER.first()

    suspend fun loadCache() {
        val c = withContext(Dispatchers.IO) { cache.load() } ?: return
        if (index == null) { index = c.first; etag = c.second }
    }

    /** 직전에 연결이 안 된 맥 → 그때부터 60초 동안은 뒤로 미룬다(꺼진 맥의 연결 타임아웃 6초를 매번 먼저 기다리지 않게). */
    private val downUntil = HashMap<String, Long>()
    private fun markDown(m: Machine, e: Throwable) {
        // 에이전트가 이유를 붙여 거절한 4xx 는 «맥이 꺼짐»이 아니다
        if (e is kr.joonlab.core.ApiError && e.code in 400..499) return
        downUntil[m.key] = System.currentTimeMillis() + 60_000
    }
    /** D2 순서(홈맥 우선)를 지키되, 방금 꺼져 있던 맥은 뒤로. */
    private fun order(): List<Machine> {
        val now = System.currentTimeMillis()
        return ORDER.sortedBy { if ((downUntil[it.key] ?: 0L) > now) 1 else 0 }
    }

    /** 받은 목록 한 벌 — 고르기 전에는 캐시·etag 를 건드리지 않는다(두 맥을 견줄 수 있게). body = null 이면 304. */
    private class Got(val ix: HistIndex, val body: String?, val etag: String?)

    /**
     * 목록 받기 — 열 때·화면에 돌아올 때·관제실 링크가 모르는 세션을 열 때·당겨서 새로 고칠 때, 그리고 켜져 있는 동안 2분마다(ETag 라 304 면 싸다).
     * 에이전트가 «뒤에서 갱신 중»(refreshRequested)으로 옛 목록을 주면 3초 뒤 한 번 더 받는다.
     * 받은 목록이 미덥지 않으면(경고·10분 넘게 묵음 — 예: 홈맥 에이전트는 살아 있고 뷰어 :8080 만 죽음) 다음 맥도 받아 더 신선한 쪽을 쓴다.
     */
    suspend fun refresh(again: Boolean = true) {
        if (loading) return
        loading = true
        // ★try/finally — 받는 도중 화면이 백그라운드로 가 코루틴이 취소되면 loading 이 true 로 남아 이후 모든 새로 고침이 막혔다(검증 2026-10-04)
        var b: Got? = null
        try {
        val errs = mutableListOf<String>()
        var best: Got? = null
        for (m in order()) {
            val cur = index
            val tag = if (cur?.machine?.key == m.key) etag else null
            val r = withContext(Dispatchers.IO) {
                runCatching {
                    val now = System.currentTimeMillis()
                    val f = Http.fetch("${m.base}/api/v1/history/index", tag)
                    // 304 = 갖고 있는 목록 그대로 — 확인한 시각만 새로, 만들어진 시각(builtAt)은 그대로
                    if (f.code == 304 && cur != null) Got(cur.copy(fetchedAt = now), null, tag)
                    else Got(HistApi.parseIndex(f.body!!, m, now), f.body, f.etag)
                }
            }
            val got = r.getOrElse { e -> markDown(m, e); errs.add("${m.label}: ${errText(e)}"); null } ?: continue
            downUntil.remove(m.key)
            if (best == null || (got.ix.builtAt ?: 0L) > (best.ix.builtAt ?: 0L)) best = got
            if (!got.ix.stale()) break
        }
        b = best
        if (b != null) {
            index = withPending(b.ix)
            withContext(Dispatchers.IO) {
                runCatching {
                    if (b.body != null) cache.save(b.body, b.ix.machine, b.etag, b.ix.fetchedAt, b.ix.builtAt)
                    else cache.touch(b.ix.machine, b.etag, b.ix.fetchedAt, b.ix.builtAt)
                }
            }
            etag = b.etag
            loadErr = null
        } else loadErr = errs.joinToString(" · ")
        } finally {
            loading = false
        }
        val bb = b
        if (bb != null && again && bb.ix.refreshRequested) { delay(3000); refresh(again = false) }
    }

    /** 살아 있는 세션 — 두 맥 모두에게 **동시에** 묻는다(세션은 어느 맥에서든 돌 수 있다 · 꺼진 맥을 기다리느라 순서대로 밀리지 않게). */
    suspend fun pollLive() {
        val got = coroutineScope {
            ORDER.map { m -> async(Dispatchers.IO) { runCatching { HistApi.live(m) }.getOrNull() } }.awaitAll()
        }
        val out = HashMap<String, LiveRow>()
        // 순서는 D2(홈맥 우선) — 같은 세션이 두 맥에 다 있으면 앞 맥이 이긴다
        for (g in got.asReversed()) if (g != null) out.putAll(g)
        live = out
    }

    // 본문 검색 세대 — 늦게 온 옛 응답(검색어를 지웠거나 고쳤거나, 모드를 연달아 바꿈)이 화면을 덮지 않게
    private var searchGen = 0
    /** 지금 찾고 있는 질의 — 검색칸을 이것과 다르게 고치면 그 검색을 버린다 */
    var searchingFor = ""
        private set
    private var searchJob: Job? = null

    /** 진행 중인 본문 검색을 버린다(✕·검색어 고침). 이미 보낸 요청은 돌아와도 반영하지 않는다. */
    fun cancelSearch() {
        searchGen++
        searchJob?.cancel(); searchJob = null
        searching = false
    }

    suspend fun search(q: String) {
        val t = q.trim()
        cancelSearch()
        if (t.isEmpty()) { hits = null; hitsFor = ""; return }
        val g = searchGen
        searchJob = coroutineContext[Job]
        searchingFor = t
        searching = true
        searchErr = null
        // ★try/finally — 화면 스코프와 함께 취소되면 «찾는 중»이 남던 것(검증 2026-10-04). 새 검색이 시작됐으면(세대 다름) 그쪽 표시를 건드리지 않는다
        try {
        // 폴더·날짜·태그·북마크·cmux 로 거른 채면 앱에서 다시 거르므로 넉넉히 받는다(앞 200건만 받고 거르면 크게 모자랐다)
        val narrowed = folder != null || date != "all" || tags.isNotEmpty() || onlyMarked || onlyLive
        val limit = if (narrowed) 2000 else 500
        val perTerm = parseSearchQuery(t).first.size > 1
        val sc = searchScope; val cmd = searchCmd; val md = mode
        // 인덱스를 준 맥에서, 연결이 안 되거나 5xx(예: 뷰어 :8080 이 죽어 502)면 다른 맥에서 한 번 더
        val first = source
        val tries = listOf(first) + order().filter { it.key != first.key }
        var res: SearchRes? = null
        var from: Machine? = null
        var err: Throwable? = null
        for (m in tries) {
            val r = runCatching { withContext(Dispatchers.IO) { HistApi.search(m, t, md, sc, cmd, perTerm, limit) } }
            if (g != searchGen) return
            val e = r.exceptionOrNull()
            if (e is kotlinx.coroutines.CancellationException) return
            if (e == null) { res = r.getOrThrow(); from = m; break }
            err = err ?: e
            if (e is kr.joonlab.core.ApiError && e.code in 400..499) break   // 질의 자체가 거절됨 — 다른 맥도 같다
            markDown(m, e)
        }
        if (g != searchGen || t != query.trim()) return
        val ok = res
        if (ok != null) {
            hits = ok.hits; hitsFor = t
            hitTerms = ok.terms.ifEmpty { parseSearchQuery(t).first }
            hitNotes = ok.notes; hitTermHits = ok.termHits; hitsCapped = ok.capped; hitsFrom = from
        } else {
            searchErr = "본문 검색 실패: ${errText(err!!)}"; hits = null
        }
        } finally {
            if (g == searchGen) { searching = false; searchJob = null }
        }
    }

    /** 보냈지만 아직 목록에 안 실린 북마크(sid → 켬/끔) — 그 전에 출발한 목록 받기가 방금 누른 별을 되돌리지 않게. */
    private val pendingBm = HashMap<String, Boolean>()

    /** 받은 목록에 대기 중인 북마크를 덮는다. 서버 값이 같아진 것은 대기에서 뺀다. */
    private fun withPending(ix: HistIndex): HistIndex {
        if (pendingBm.isEmpty()) return ix
        for (s in ix.items) if (pendingBm[s.sid] == s.bookmarked) pendingBm.remove(s.sid)
        if (pendingBm.isEmpty()) return ix
        return ix.copy(items = ix.items.map { s -> pendingBm[s.sid]?.let { v -> s.copy(bookmarked = v) } ?: s })
    }

    suspend fun toggleBookmark(sid: String) {
        val cur = index ?: return
        val s = cur.items.firstOrNull { it.sid == sid } ?: return
        val on = !s.bookmarked
        fun put(v: Boolean) { index = index?.let { ix -> ix.copy(items = ix.items.map { if (it.sid == sid) it.copy(bookmarked = v) else it }) } }
        put(on)
        pendingBm[sid] = on
        withContext(Dispatchers.IO) { runCatching { HistApi.bookmark(source, sid, on) } }
            .onSuccess { toast = (if (on) "북마크했습니다" else "북마크를 뺐습니다") to false }
            .onFailure { if (pendingBm[sid] == on) pendingBm.remove(sid); put(!on); toast = "북마크 실패: ${errText(it)}" to true }
    }

    // ── 필터 ──

    /** 고른 폴더 + 그 아래 폴더 전부(웹 뷰어의 롤업). */
    fun folderSet(id: String): Set<String> {
        val all = index?.folders ?: return setOf(id)
        val out = mutableSetOf(id)
        var grew = true
        while (grew) {
            grew = false
            for (f in all.values) if (f.parent in out && out.add(f.id)) grew = true
        }
        return out
    }

    fun rows(): List<Row> {
        val ix = index ?: return emptyList()
        // 웹 v2 와 같은 해석 — 단어마다 제목·설명·태그·프로젝트 폴더 이름 어딘가에 있으면(AND · 필드 교차)
        val ts = termsLower(parseSearchQuery(query).first)
        val fs = folder?.let { folderSet(it) }
        val now = System.currentTimeMillis()
        val since = when (date) {
            "today" -> LocalDate.now().atStartOfDay(ZoneId.systemDefault()).toInstant().toEpochMilli()
            "7d" -> now - 7 * 86_400_000L
            "30d" -> now - 30 * 86_400_000L
            else -> 0L
        }
        fun keep(s: Sess) = (fs == null || s.folders.any { it in fs }) &&
            (since == 0L || s.at >= since) &&
            (tags.isEmpty() || s.tags.any { it in tags }) &&
            (!onlyMarked || s.bookmarked) &&
            (!onlyLive || live.containsKey(s.sid))

        val h = hits
        // 검색칸이 그 결과의 질의일 때만 — 지우거나 고친 뒤엔 본문 결과를 쓰지 않는다
        if (h != null && hitsFor.isNotEmpty() && hitsFor == query.trim()) {
            // 본문 검색 — 관련도 순 한 묶음 + 제목·태그로(또는 제목에 한 단어 + 본문에 다른 단어로) 맞은 것은 뒤에 따로
            val bySid = ix.items.associateBy { it.sid }
            val body = h.mapNotNull { hit -> bySid[hit.sid]?.takeIf(::keep)?.let { Row.Item(it, hit.snippet) } }
            val seen = body.map { it.s.sid }.toSet()
            val raw = hitTerms
            val lo = termsLower(raw)
            val th = hitTermHits
            fun termIn(s: Sess, i: Int) = lo[i] in s.hay || th?.get(raw[i])?.contains(s.sid) == true
            val local = if (lo.isEmpty() || lo.size != raw.size) emptyList()
                else ix.items.filter { it.sid !in seen && keep(it) && lo.indices.all { i -> termIn(it, i) } }.map { Row.Item(it, null) }
            val head = "본문 검색 · ${modeLabel(mode)}" +
                (if (searchScope == "user") " · 내 프롬프트" else "") + (if (searchCmd) " · 명령 포함" else "") +
                (hitsFrom?.takeIf { it.key != ix.machine.key }?.let { " · ${it.label}에서" } ?: "") +
                (if (hitsCapped) " · 상위 ${h.size}건에서 거름" else "")
            return buildList {
                add(Row.Head(head, body.size))
                addAll(body)
                if (local.isNotEmpty()) { add(Row.Head("제목·태그·설명 일치", local.size)); addAll(local) }
            }
        }
        val list = ix.items.filter { keep(it) && ts.all { t -> t in it.hay } }
        // 날짜 묶음(웹 «Today (47)») — 목록은 이미 최근 순
        val out = ArrayList<Row>(list.size + 64)
        var curKey = ""
        var headAt = -1
        var n = 0
        for (s in list) {
            val k = dayKey(s.at)
            if (k != curKey) {
                if (headAt >= 0) out[headAt] = (out[headAt] as Row.Head).copy(count = n)
                curKey = k; headAt = out.size; n = 0
                out.add(Row.Head(dayLabel(s.at), 0))
            }
            out.add(Row.Item(s, null)); n++
        }
        if (headAt >= 0) out[headAt] = (out[headAt] as Row.Head).copy(count = n)
        return out
    }

    val filtered get() = folder != null || date != "all" || tags.isNotEmpty() || onlyMarked || onlyLive || query.isNotBlank()

    fun clearFilters() {
        folder = null; date = "all"; tags = emptySet(); onlyMarked = false; onlyLive = false
        query = ""; hits = null; hitsFor = ""; searchErr = null
        cancelSearch()
    }
}

sealed class Row {
    data class Head(val label: String, val count: Int) : Row()
    data class Item(val s: Sess, val snippet: String?) : Row()
}

fun modeLabel(m: String) = when (m) { "keyword" -> "키워드"; "semantic" -> "의미"; else -> "하이브리드" }
fun dateLabel(d: String) = when (d) { "today" -> "오늘"; "7d" -> "7일"; "30d" -> "30일"; else -> "날짜" }

private val ZONE: ZoneId = ZoneId.systemDefault()
private val DAY_FMT = DateTimeFormatter.ofPattern("M월 d일 (E)", Locale.KOREAN)
private val DAY_FMT_Y = DateTimeFormatter.ofPattern("yyyy년 M월 d일 (E)", Locale.KOREAN)

private fun dayOf(ms: Long): LocalDate = Instant.ofEpochMilli(ms).atZone(ZONE).toLocalDate()
fun dayKey(ms: Long) = dayOf(ms).toString()
fun dayLabel(ms: Long): String {
    val d = dayOf(ms)
    val today = LocalDate.now(ZONE)
    return when (d) {
        today -> "오늘"
        today.minusDays(1) -> "어제"
        else -> d.format(if (d.year == today.year) DAY_FMT else DAY_FMT_Y)
    }
}

/** 목록 시각 — 오늘이면 시:분, 올해면 월-일 시:분, 아니면 연-월-일. */
fun shortTime(ms: Long): String {
    val t = Instant.ofEpochMilli(ms).atZone(ZONE)
    val today = LocalDate.now(ZONE)
    return when {
        t.toLocalDate() == today -> "오늘 " + t.format(DateTimeFormatter.ofPattern("HH:mm"))
        t.year == today.year -> t.format(DateTimeFormatter.ofPattern("MM-dd HH:mm"))
        else -> t.format(DateTimeFormatter.ofPattern("yy-MM-dd"))
    }
}

fun ago(sec: Double?): String = when {
    sec == null -> "모름"
    sec < 60 -> "방금"
    sec < 3600 -> "${(sec / 60).toInt()}분 전"
    sec < 86400 -> "${(sec / 3600).toInt()}시간 전"
    else -> "${(sec / 86400).toInt()}일 전"
}

fun size(b: Long): String = when {
    b >= 1L shl 30 -> "%.1fGB".format(b / (1L shl 30).toDouble())
    b >= 1L shl 20 -> "%.1fMB".format(b / (1L shl 20).toDouble())
    else -> "${b / 1024}KB"
}

/**
 * 대화 하나 — 뒤에서부터 페이지로 읽고(열자마자 맨 아래 = 최신), 살아 있으면 꼬리를 갈아 끼운다.
 * 파일 처음에 닿으면 압축으로 이어진 앞 파일(사슬)을 물어 거기서 계속 올라간다.
 */
class Conv(val sid: String) {
    var items by mutableStateOf<List<Msg>>(emptyList())
    var err by mutableStateOf<String?>(null)          // 열기·꼬리 받기 실패 — 대화 칸 위 배지(눌러서 닫기 · 못 열었으면 눌러서 다시)
    var olderErr by mutableStateOf<String?>(null)     // 앞 페이지·앞 파일 실패 — 맨 위 «다시 시도» 자리에만(전역 배지와 따로)
    var loaded by mutableStateOf(false)
    var loadingOlder by mutableStateOf(false)
    var follow by mutableStateOf(true)
    var unseen by mutableIntStateOf(0)
    var find by mutableStateOf<String?>(null)     // null = 대화 찾기 닫힘
    var findAt by mutableIntStateOf(0)
    // 찾기 결과 수·이동 요청 — 찾기 막대가 대화 칸 밖(테이블톱 아래 조작판)에 있어도 같은 규칙으로 움직이게 여기 둔다.
    // findJump 는 «이동해 달라» 횟수. 칸이 composition 을 떠났다 와도 이미 처리한 요청(findDone)은 다시 스크롤하지 않는다
    var findN by mutableIntStateOf(0)
    var findJump by mutableIntStateOf(0)
    var findDone = 0
    /** 지금 결과 행의 키 — 앞 페이지가 붙어 결과 서수가 밀려도 같은 행을 가리키게(서수 findAt 은 키에서 다시 계산) */
    var findKey: String? = null
    /** 찾기어를 바꾼 뒤 아직 한 번도 옮기지 않았다 — 첫 ↓/↑ 는 1번째 결과로(2번째로 건너뛰지 않게) */
    var findMoved = false
        private set
    /** 이 찾기어로 이미 첫 결과에 데려갔다 — 칸이 다시 그려져도(자세 바꿈) 또 데려가지 않게 */
    var findAutoFor = ""
    fun jump(k: Int) {
        if (findN == 0) return
        findAt = if (!findMoved) 0 else ((k % findN) + findN) % findN
        findMoved = true
        findJump++
    }
    /** 찾기어 바꾸기·열고 닫기(null) — 결과 위치를 처음으로. 닫으면 앞부분 불러오기도 멈춘다 */
    fun changeFind(v: String?) {
        if (v == find) return
        find = v; findAt = 0; findKey = null; findMoved = false; findAutoFor = ""
        if (v == null) stopAll()
    }
    val list = LazyListState()
    var machine: Machine? = null

    // 커서 — cur = 지금 올라가며 읽는 파일(sid 또는 사슬의 앞 파일), before = 그 파일 안 바이트 위치
    private var cur = sid
    private var until: String? = null
    var before by mutableStateOf<Long?>(null)
    private var segs: List<Seg>? = null
    private var segAt = -1                         // 지금 읽는 사슬 칸(-1 = 이 세션 파일)
    var chainLeft by mutableIntStateOf(0)          // 아직 안 읽은 앞 파일 수(모르면 0)
    /** 사슬 조회가 실패했다 — «처음»이 아니라 «모름». 맨 위에 다시 시도를 띄운다 */
    var chainErr by mutableStateOf(false)
    val atStart get() = loaded && before == null && chainLeft == 0 && segs != null

    /**
     * 열 때 — 인덱스를 준 맥에서, 안 되면 다른 맥에서. 새로 붙은 메시지 수를 돌려준다.
     * 이미 열어 둔(캐시된) 대화면 꼬리를 한 번 다시 받는다 — 그 사이 맥에서 이어서 쓴 메시지가 보이게.
     */
    suspend fun open(prefer: Machine, live: Boolean = false): Int {
        // ★살아 있는 세션은 그 세션이 도는 맥에서 읽고 따라간다 — 다른 맥의 Syncthing 사본은 꼬리가 늦다(app-general-6)
        if (loaded) { if (live && machine?.key != prefer.key) machine = prefer; return poll() }
        val order = listOf(prefer) + ORDER.filter { it.key != prefer.key }
        var last: Throwable? = null
        for (m in order) {
            val r = withContext(Dispatchers.IO) { runCatching { HistApi.messages(m, sid) } }
            if (r.isSuccess) {
                val p = r.getOrThrow()
                machine = m; items = p.items; before = p.before; err = null; loaded = true
                if (p.before == null) loadChain()
                return p.items.size
            }
            last = r.exceptionOrNull()
        }
        err = "대화를 못 읽었습니다: ${errText(last!!)} — 눌러서 다시"
        return 0
    }

    /** 사슬 조회 — 읽던 맥이 안 되면 다른 맥에서도. 실패면 segs 를 비워 두어(null) 다음 «위로»에서 다시 묻는다. */
    private suspend fun loadChain() {
        if (segs != null) return
        val m = machine ?: return
        var last: Throwable? = null
        for (x in listOf(m) + ORDER.filter { it.key != m.key }) {
            val r = withContext(Dispatchers.IO) { runCatching { HistApi.chain(x, sid) } }
            if (r.isSuccess) { val v = r.getOrThrow(); segs = v; chainLeft = v.size; chainErr = false; olderErr = null; return }
            last = r.exceptionOrNull()
        }
        // «대화의 처음입니다»로 거짓 판정하지 않는다 — segs = null 이면 atStart 가 거짓이다
        segs = null; chainLeft = 0; chainErr = true
        olderErr = "이어진 앞 파일 확인 실패: ${errText(last!!)}"
    }

    /** 한 페이지 더 앞으로. 커서(사슬 칸·파일·바이트 위치)는 **받은 뒤에만** 옮긴다 — 실패한 칸을 건너뛰지 않게. 받았으면 true. */
    suspend fun older(limit: Int = 40): Boolean {
        val m = machine ?: return false
        if (loadingOlder) return false
        loadingOlder = true
        try {
            if (before == null) {
                loadChain()
                val s = segs ?: return false
                if (chainLeft == 0) return false
                // 사슬은 오래된 순 — 지금 칸 바로 앞(더 새것부터 거꾸로)
                val at = if (segAt < 0) s.size - 1 else segAt - 1
                val seg = s[at]
                val p = withContext(Dispatchers.IO) { runCatching { HistApi.messages(m, seg.sid, until = seg.untilUuid, limit = limit) } }
                return p.fold({
                    segAt = at; cur = seg.sid; until = seg.untilUuid; chainLeft = at
                    items = it.items + Msg("divider", "div-${seg.sid}", null, "이전 파일에서 이어짐 · ${seg.sid.take(8)}") + items
                    before = it.before; olderErr = null
                    true
                }, { olderErr = "앞 파일을 못 읽었습니다: ${errText(it)}"; false })
            }
            val b = before
            val p = withContext(Dispatchers.IO) { runCatching { HistApi.messages(m, cur, before = b, until = until, limit = limit) } }
            return p.fold({
                items = it.items + items; before = it.before; olderErr = null
                if (it.before == null) loadChain()
                true
            }, { olderErr = "이전 대화를 못 읽었습니다: ${errText(it)}"; false })
        } finally {
            loadingOlder = false
        }
    }

    // 대화 안 찾기용 «앞부분까지 불러오기» — 처음(사슬 끝)에 닿거나, 실패하거나, 멈출 때까지 200개씩
    var loadingAll by mutableStateOf(false)
    private var allJob: Job? = null
    fun loadAll(scope: kotlinx.coroutines.CoroutineScope) {
        if (loadingAll || !loaded) return
        loadingAll = true
        allJob = scope.launch {
            try {
                while (!atStart) {
                    while (loadingOlder) delay(50)
                    if (!older(limit = 200)) break
                }
            } finally { loadingAll = false; allJob = null }
        }
    }
    fun stopAll() { allJob?.cancel(); allJob = null; loadingAll = false }

    /** 최신 페이지를 다시 받아 꼬리만 갈아 끼운다. 이어 붙일 자리를 못 찾으면 통째로(관제실 ChatScreen 과 같은 규칙). 새로 붙은 수를 돌려준다. */
    suspend fun poll(): Int {
        val m = machine ?: return 0
        val p = withContext(Dispatchers.IO) { runCatching { HistApi.messages(m, sid) } }.getOrElse { err = errText(it); return 0 }
        err = null
        val old = items
        val head = p.items.firstOrNull() ?: return 0
        val at = old.indexOfFirst { it.id == head.id && it.kind == head.kind }
        if (at < 0) {
            items = p.items; before = p.before; cur = sid; until = null; segAt = -1; segs = null; chainLeft = 0; chainErr = false; olderErr = null
            if (p.before == null) loadChain()
            return p.items.size
        }
        val next = old.subList(0, at) + p.items
        val grown = next.size - old.size
        if (grown != 0 || next.lastOrNull() != old.lastOrNull()) items = next
        return grown.coerceAtLeast(0)
    }
}
