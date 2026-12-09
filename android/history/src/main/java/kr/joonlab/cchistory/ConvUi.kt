package kr.joonlab.cchistory

import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ExperimentalLayoutApi
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.itemsIndexed
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.foundation.text.selection.SelectionContainer
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.SideEffect
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.runtime.snapshotFlow
import androidx.compose.runtime.withFrameNanos
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.drawBehind
import androidx.compose.ui.geometry.CornerRadius
import androidx.compose.ui.graphics.PathEffect
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.compose.foundation.gestures.animateScrollBy
import androidx.compose.ui.text.AnnotatedString
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.distinctUntilChanged
import kotlinx.coroutines.flow.filter
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.withTimeoutOrNull
import kr.joonlab.core.highlightTerms
import kotlinx.coroutines.launch
import kr.joonlab.core.MarkdownText
import kr.joonlab.core.PinchBadge
import kr.joonlab.core.Pretendard
import kr.joonlab.core.ScaledText
import kr.joonlab.core.TextSizeButton
import kr.joonlab.core.pinchTextScale
import java.time.Instant
import java.time.LocalDate
import java.time.ZoneId
import java.time.format.DateTimeFormatter

sealed class CRow {
    abstract val key: String
    data class One(val m: Msg, val head: Boolean, override val key: String) : CRow()
    data class Tools(val items: List<Msg>, override val key: String) : CRow()
}

/** 위치와 무관한 항목 키 바탕 — id 가 없으면 시각·본문으로(앞 페이지가 붙어도 안 바뀌게). */
private fun baseKey(m: Msg) = m.id ?: ("h" + (m.ts ?: 0.0) + ":" + (m.text ?: m.name ?: "").hashCode())

/**
 * 연속 도구는 한 줄로 접고, Claude 가 이어서 말하는 동안은 머리(아바타·이름)를 한 번만.
 * 행 키는 위치(i)를 넣지 않는다 — 앞 페이지를 붙여도 키가 그대로라 펼친 칩이 접히지 않고 찾기의 «현재 결과»도 같은 행에 머문다.
 * 한 줄(uuid)에서 여러 항목이 나오므로 같은 바탕 키 안의 순번을 붙이고, 그래도 겹치면 #n 으로 가른다(LazyColumn 키가 겹치면 앱이 죽는다).
 */
fun rowsOf(items: List<Msg>): List<CRow> {
    val out = mutableListOf<CRow>()
    var run = mutableListOf<Msg>()
    var claudeTurn = false
    val seq = HashMap<String, Int>()
    val used = HashSet<String>()
    fun uniq(k: String): String {
        if (used.add(k)) return k
        var n = 2
        while (!used.add("$k#$n")) n++
        return "$k#$n"
    }
    fun flush() { if (run.isNotEmpty()) { out.add(CRow.Tools(run, uniq("t-" + baseKey(run.first())))); run = mutableListOf() } }
    items.forEach { m ->
        if (m.kind == "tool") { run.add(m); return@forEach }
        flush()
        val head = when (m.kind) {
            "assistant", "question" -> !claudeTurn
            else -> true
        }
        claudeTurn = m.kind == "assistant" || m.kind == "question" || (claudeTurn && m.kind == "tool")
        if (m.kind == "user" || m.kind == "divider") claudeTurn = false
        val b = baseKey(m) + ":" + m.kind
        val k = seq.getOrDefault(b, 0); seq[b] = k + 1
        out.add(CRow.One(m, head, uniq("$b:$k")))
    }
    flush()
    return out
}

/** 찾기 대상 글 — 질문 카드는 질문·선택지·고른 답까지(화면에 보이는 그대로). */
private fun rowText(r: CRow) = when (r) {
    is CRow.One -> if (r.m.kind == "question") buildString {
        r.m.questions?.let { a ->
            for (i in 0 until a.length()) {
                val o = a.optJSONObject(i) ?: continue
                append(o.optString("question")).append('\n')
                o.optJSONArray("options")?.let { op -> for (j in 0 until op.length()) append(op.optJSONObject(j)?.optString("label") ?: "").append('\n') }
            }
        }
        append(r.m.answer ?: "")
    } else r.m.text ?: ""
    is CRow.Tools -> r.items.joinToString("\n") { (it.name ?: "") + " " + (it.summary ?: "") }
}

private val HI_BG = androidx.compose.ui.graphics.Color(0x66F97316)   // 찾기어 강조 — 현재 결과 테두리와 같은 주황
private fun hl(s: String, terms: List<String>) = highlightTerms(AnnotatedString(s), terms, HI_BG)

/**
 * 대화 칸 — 머리(제목·메타·태그·설명·폴더·살아 있음) + 뒤에서부터 페이지로 읽는 대화.
 * cover = 커버 화면(아래 막대가 북마크·찾기·맨 아래를 맡으므로 머리는 짧게).
 */
@OptIn(ExperimentalLayoutApi::class)
@Composable
fun ConvPane(st: AppState, sid: String, active: Boolean, cover: Boolean, onBack: (() -> Unit)?, onClose: (() -> Unit)?,
             compact: Boolean = false) {
    val s = st.sess(sid)
    val cv = remember(sid) { st.conv(sid) }
    val scope = rememberCoroutineScope()
    val live = st.live[sid]
    val lctx = LocalContext.current
    var autoScrolling by remember(sid) { mutableStateOf(false) }

    // 항목이 막 바뀐 직후엔 layoutInfo 가 옛 값이다(열자마자 맨 아래로 못 가던 원인) — 한 프레임씩 기다리며 끝에 닿을 때까지
    suspend fun toBottom() {
        autoScrolling = true
        try {
            repeat(6) {
                withFrameNanos { }
                val n = cv.list.layoutInfo.totalItemsCount
                if (n > 0) cv.list.scrollToItem(n - 1, 100_000)
                if (!cv.list.canScrollForward) return
            }
        } finally { autoScrolling = false }
    }

    // 처음 열기·앱으로 돌아옴(active) — 못 열었으면 다시 열고, 이미 열어 둔(캐시) 대화면 그 사이 늘어난 꼬리를 받는다
    var settled by remember(sid) { mutableStateOf(cv.loaded) }
    LaunchedEffect(sid, active, live?.machine?.key) {
        if (!active) return@LaunchedEffect
        val first = !cv.loaded
        val n = cv.open(live?.machine ?: st.source, live = live != null)
        if (first) { if (cv.loaded) toBottom() }
        else if (n > 0) { if (cv.follow) toBottom() else cv.unseen += n }
        settled = cv.loaded
    }
    // 사람이 위로 올리면 따라가기를 멈추고, 맨 아래로 내리면 다시 따라간다
    LaunchedEffect(sid) {
        snapshotFlow { cv.list.isScrollInProgress to cv.list.canScrollForward }
            .collect { (moving, fwd) -> if (moving && !autoScrolling) { cv.follow = !fwd; if (!fwd) cv.unseen = 0 } }
    }
    // 실시간 따라보기 — 살아 있는 세션만 4초마다 꼬리를 다시 받는다
    LaunchedEffect(sid, live != null, active) {
        while (active && live != null) {
            delay(4000)
            if (!cv.loaded) continue
            val n = cv.poll()
            if (cv.follow) { if (n > 0) toBottom() } else cv.unseen += n
        }
    }

    // 시스템 토글은 시스템·명령(인자 없는)·팀원·모르는 kind 를 숨긴다 — 사람이 친 명령(인자 있는 /명령·! 명령)은 남긴다
    val rows = remember(cv.items, st.showTools, st.showSys) {
        rowsOf(cv.items.filter { (st.showTools || it.kind != "tool") && (st.showSys || !it.sysLike) })
    }
    val rowsNow = rememberUpdatedState(rows)

    // 앞 페이지 붙이기 — 붙인 뒤 보던 첫 행에 그대로 머문다(맨 위 «불러오기» 줄이 0번이라 그냥 두면 새 페이지 위로 밀려 연달아 불린다)
    suspend fun olderKeep() {
        val firstKey = rowsNow.value.firstOrNull()?.key
        if (!cv.older()) return
        if (firstKey == null || cv.list.firstVisibleItemIndex != 0) return
        val at = withTimeoutOrNull(1000) { snapshotFlow { rowsNow.value.indexOfFirst { it.key == firstKey } }.first { it > 0 } }
        if (at != null) cv.list.scrollToItem(at + 1)
    }
    // 맨 위에 닿으면 앞 페이지를 저절로 붙인다(관제실 앱 5e09da1 과 같다). 실패하면 맨 위 줄을 눌러 다시
    LaunchedEffect(sid) {
        snapshotFlow { settled && cv.loaded && cv.list.firstVisibleItemIndex == 0 && !cv.atStart && cv.olderErr == null && !cv.loadingAll }
            .distinctUntilChanged().filter { it }.collect { olderKeep() }
    }

    // 대화 안 찾기 — 웹 v2 와 같은 해석(단어 AND · 따옴표 구 · URL/유튜브 ID 정규화 · NFC · 대소문자 무시)
    val q = cv.find?.trim().orEmpty()
    val terms = remember(q) { termsLower(parseSearchQuery(q).first) }
    val hay = remember(rows) { rows.map { nfc(rowText(it)).lowercase() } }
    val matches = remember(hay, terms) { if (terms.isEmpty()) emptyList() else hay.indices.filter { i -> terms.all { it in hay[i] } } }
    SideEffect { cv.findN = matches.size }
    // 앞 페이지가 붙어 결과 서수가 밀려도 보던 결과(행 키)를 계속 가리킨다
    LaunchedEffect(matches) {
        val k = cv.findKey ?: return@LaunchedEffect
        val at = matches.indexOfFirst { rows[it].key == k }
        if (at >= 0 && at != cv.findAt) cv.findAt = at
    }
    // 찾기어를 치면(잠깐 멈춘 뒤) 첫 결과로 데려간다 — ↓ 를 눌러야 움직이고 그때 2번째로 건너뛰던 문제
    val anyMatch = matches.isNotEmpty()
    LaunchedEffect(sid, q, anyMatch) {
        if (q.isEmpty() || !anyMatch || cv.findAutoFor == q || cv.findMoved) return@LaunchedEffect
        delay(250)
        cv.findAutoFor = q
        cv.jump(0)
    }
    LaunchedEffect(sid, cv.findJump) {
        if (cv.findJump == cv.findDone) return@LaunchedEffect
        cv.findDone = cv.findJump
        if (matches.isEmpty()) return@LaunchedEffect
        cv.follow = false
        val idx = matches[cv.findAt.coerceIn(0, matches.size - 1)]
        val key = rows[idx].key
        cv.findKey = key
        cv.list.animateScrollToItem(idx + 1)
        // 긴 행이면 맞은 글자 쯤으로 — 글자 위치 비율 × 행 높이로 어림한다(행 맨 위만 보이고 맞은 단어는 화면 밖이던 문제)
        val txt = hay[idx]
        val pos = terms.mapNotNull { t -> txt.indexOf(t).takeIf { it >= 0 } }.minOrNull() ?: 0
        val li = cv.list.layoutInfo
        val info = li.visibleItemsInfo.firstOrNull { it.key == key } ?: return@LaunchedEffect
        val vh = li.viewportEndOffset - li.viewportStartOffset
        if (pos > 0 && txt.isNotEmpty() && info.size > vh * 0.6) {
            val y = info.offset + info.size * pos / txt.length - vh / 3
            if (y > 0) cv.list.animateScrollBy(y.toFloat())
        }
    }

    Column(Modifier.fillMaxSize().background(H.bg)) {
        // ── 머리 ── 테이블톱 위 칸(compact)은 한 줄 — 찾기·북마크·따라보기는 아래 조작판이 맡는다(목업 ⑤)
        if (compact) Row(Modifier.fillMaxWidth().height(44.dp).padding(horizontal = 14.dp), verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(10.dp)) {
            Text(s?.title ?: sid, color = H.text, fontSize = 14.sp, fontWeight = FontWeight.Bold, maxLines = 1,
                overflow = TextOverflow.Ellipsis, modifier = Modifier.weight(1f))
            if (live != null) LiveLink(st, live, "${live.machine.label} · ${live.statusLabel}")
            Text("%,d messages".format(s?.messageCount ?: 0), color = H.dim, fontSize = 11.5.sp)
            TextSizeButton()
        } else Column(Modifier.fillMaxWidth().padding(start = 12.dp, end = 12.dp, top = 10.dp, bottom = 10.dp),
            verticalArrangement = Arrangement.spacedBy(7.dp)) {
            Row(verticalAlignment = Alignment.Top, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                if (onBack != null) IconBtn("chevron-left", "목록으로", size = 44.dp, onClick = onBack)
                Column(Modifier.weight(1f).padding(top = 2.dp)) {
                    Text(s?.title ?: sid, color = H.text, fontSize = 15.5.sp, lineHeight = 21.sp, fontWeight = FontWeight.Bold,
                        maxLines = if (cover) 2 else 3, overflow = TextOverflow.Ellipsis)
                    Text(listOfNotNull("%,d messages".format(s?.messageCount ?: 0), s?.project, s?.let { size(it.fileSize) },
                        cv.machine?.let { "${it.label}에서 읽음" }).joinToString(" · "),
                        color = H.dim, fontSize = 11.5.sp, maxLines = 1, overflow = TextOverflow.Ellipsis)
                }
                TextSizeButton()
                if (onClose != null) IconBtn("x", "나란히 닫기", onClick = onClose)
            }
            if (s != null && (s.name != null || s.tags.isNotEmpty())) FlowRow(horizontalArrangement = Arrangement.spacedBy(4.dp),
                verticalArrangement = Arrangement.spacedBy(4.dp), maxLines = 2) {
                if (s.name != null) TagChip("named", named = true)
                s.tags.forEach { TagChip(it) }
            }
            if (s != null) MetaBlock(st, s, collapsed = cover)
            Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                if (live != null) LiveLink(st, live, "${live.machine.label} cmux · ${live.statusLabel}")
                else if (s?.owner != null) Text("⏳ ${hostLabel(s.owner)} 진행 중", color = H.gold, fontSize = 11.5.sp)
                // 이어가기 — 관제실 앱의 맥 고르는 시트로(D7). 다른 맥에서 도는지는 관제실·에이전트가 막는다
                if (st.ctl && live == null) Chip("이어가기", icon = "play", h = 32.dp) { Ctl.resume(lctx, sid, s?.name) }
                Spacer(Modifier.weight(1f))
                Chip("도구", on = st.showTools, h = 32.dp) { st.toggleTools() }
                Chip("시스템", on = st.showSys, h = 32.dp) { st.toggleSys() }
                if (!cover) {
                    IconBtn("search", "대화 찾기", on = cv.find != null, size = 36.dp) { cv.changeFind(if (cv.find == null) "" else null) }
                    if (s != null) IconBtn("bookmark", "북마크", on = s.bookmarked, size = 36.dp) { scope.launch { st.toggleBookmark(sid) } }
                }
            }
            if (cv.find != null) FindBar(cv)
        }
        Box(Modifier.fillMaxWidth().height(1.dp).background(H.border))

        // ── 대화 ──
        val ctx = LocalContext.current
        Box(Modifier.weight(1f).fillMaxWidth().background(H.panel).pinchTextScale(ctx)) {
            ScaledText {
                LazyColumn(Modifier.fillMaxSize(), state = cv.list, verticalArrangement = Arrangement.spacedBy(12.dp)) {
                    item(key = "top") { TopLoader(cv) { scope.launch { olderKeep() } } }
                    val curRow = if (matches.isEmpty()) -1 else matches[cv.findAt.coerceIn(0, matches.size - 1)]
                    itemsIndexed(rows, key = { _, r -> r.key }) { i, r ->
                        ChatRow(r, current = i == curRow, terms = terms)
                    }
                    item(key = "bottom") { Spacer(Modifier.size(if (cover) 64.dp else 12.dp)) }
                }
            }
            // 못 열었으면 눌러서 다시 열기(펼침 화면은 같은 세션을 다시 눌러도 다시 읽지 않는다), 열린 뒤의 오류는 눌러서 닫기
            cv.err?.let {
                Text(if (cv.loaded) "$it  ✕" else it, color = H.danger, fontSize = 12.sp, modifier = Modifier.align(Alignment.TopCenter).padding(10.dp)
                    .background(H.bg, RoundedCornerShape(8.dp))
                    .clickable {
                        cv.err = null
                        if (!cv.loaded) scope.launch { if (cv.open(live?.machine ?: st.source, live = live != null) > 0 || cv.loaded) { toBottom(); settled = cv.loaded } }
                    }
                    .padding(horizontal = 10.dp, vertical = 6.dp))
            }
            if (!cv.loaded && cv.err == null) Text("대화를 읽는 중…", color = H.dim, fontSize = 13.sp, modifier = Modifier.align(Alignment.Center))
            FollowPill(cv, live != null, Modifier.align(Alignment.BottomCenter).padding(bottom = if (cover) 70.dp else 14.dp)) {
                cv.follow = true; cv.unseen = 0
                scope.launch { cv.list.animateScrollToItem((cv.list.layoutInfo.totalItemsCount - 1).coerceAtLeast(0)) }
            }
            PinchBadge(Modifier.align(Alignment.Center))
        }
    }
}

/** 설명 · 폴더. 커버에서는 한 줄로 접어 두고 누르면 펼친다(목업 ③). */
@OptIn(ExperimentalLayoutApi::class)
@Composable
private fun MetaBlock(st: AppState, s: Sess, collapsed: Boolean) {
    val folders = s.folders.mapNotNull { st.index?.folders?.get(it) }
    if (s.description == null && folders.isEmpty()) return
    var open by remember(s.sid) { mutableStateOf(!collapsed) }
    val accent = H.accent
    if (!open) {
        Text("▸ " + listOfNotNull(s.description?.let { "설명" }, folders.takeIf { it.isNotEmpty() }?.let { "폴더 ${it.size}" }).joinToString(" · "),
            color = H.dim, fontSize = 12.5.sp, modifier = Modifier.clickable { open = true }.padding(vertical = 4.dp))
        return
    }
    var full by remember(s.sid) { mutableStateOf(false) }
    s.description?.let { d ->
        Text(d, color = H.text, fontSize = 12.5.sp, lineHeight = 19.sp, maxLines = if (full) 40 else 3, overflow = TextOverflow.Ellipsis,
            modifier = Modifier.fillMaxWidth().background(H.panel, RoundedCornerShape(8.dp))
                .drawBehind { drawRect(accent, size = androidx.compose.ui.geometry.Size(3.dp.toPx(), size.height)) }
                .clickable { full = !full }.padding(start = 12.dp, end = 10.dp, top = 7.dp, bottom = 7.dp))
    }
    if (folders.isNotEmpty()) FlowRow(horizontalArrangement = Arrangement.spacedBy(6.dp), verticalArrangement = Arrangement.spacedBy(4.dp)) {
        folders.forEach { f ->
            Row(Modifier.border(1.dp, H.border, RoundedCornerShape(12.dp)).clickable { st.folder = f.id }
                .padding(horizontal = 9.dp, vertical = 4.dp), verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(5.dp)) {
                Dot(hex(f.color), 7.dp)
                Text("${f.icon ?: "📁"} ${f.name}", color = H.text, fontSize = 12.sp, maxLines = 1)
            }
        }
    }
    if (collapsed) Text("▴ 접기", color = H.dim, fontSize = 12.sp, modifier = Modifier.clickable { open = false })
}

/**
 * 대화 안 찾기 막대 — 대화 칸 머리와 테이블톱 아래 조작판이 같이 쓴다.
 * 아직 안 불러온 앞부분이 남았으면 그 사실을 밝히고 «앞부분까지 불러와 찾기»(처음까지 200개씩, 멈출 수 있음)를 준다.
 */
@Composable
fun FindBar(cv: Conv) {
    val scope = rememberCoroutineScope()
    val v = cv.find ?: ""
    val n = cv.findN
    Column(verticalArrangement = Arrangement.spacedBy(4.dp)) {
        Row(Modifier.fillMaxWidth().height(42.dp).background(H.panel2, RoundedCornerShape(10.dp)).padding(start = 10.dp),
            verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(6.dp)) {
            Hi("search", H.dim, 15.dp)
            Box(Modifier.weight(1f), contentAlignment = Alignment.CenterStart) {
                if (v.isEmpty()) Text("대화에서 찾기 · 여러 단어 · \"구절\"", color = H.muted, fontSize = 15.sp, maxLines = 1)
                BasicTextField(v, { cv.changeFind(it) }, singleLine = true, cursorBrush = SolidColor(H.accent),
                    textStyle = TextStyle(color = H.text, fontSize = 16.sp, fontFamily = Pretendard), modifier = Modifier.fillMaxWidth())
            }
            Text(if (n == 0) "0" else if (!cv.findMoved) "$n" else "${cv.findAt + 1}/$n", color = H.dim, fontSize = 12.sp)
            Box(Modifier.size(38.dp).clickable { cv.jump(cv.findAt - 1) }, contentAlignment = Alignment.Center) { Hi("arrow-up", H.text, 16.dp) }
            Box(Modifier.size(38.dp).clickable { cv.jump(cv.findAt + 1) }, contentAlignment = Alignment.Center) { Hi("arrow-down", H.text, 16.dp) }
            Box(Modifier.size(38.dp).clickable { cv.changeFind(null) }, contentAlignment = Alignment.Center) { Hi("x", H.dim, 16.dp) }
        }
        if (v.isNotBlank() && cv.loaded && !cv.atStart) {
            val (label, color) = when {
                cv.loadingAll -> "앞부분 불러오는 중 · 메시지 ${"%,d".format(cv.items.size)}개 — 눌러서 멈춤" to H.dim
                cv.olderErr != null -> "앞부분을 못 불러왔습니다 — 눌러서 다시" to H.danger
                else -> "불러온 범위에서만 찾았습니다 · ↑ 앞부분까지 불러와 찾기" to H.accent
            }
            Text(label, color = color, fontSize = 12.sp, maxLines = 1, overflow = TextOverflow.Ellipsis,
                modifier = Modifier.fillMaxWidth().clickable { if (cv.loadingAll) cv.stopAll() else cv.loadAll(scope) }
                    .padding(horizontal = 6.dp, vertical = 4.dp))
        }
    }
}

@Composable
private fun TopLoader(cv: Conv, onOlder: () -> Unit) {
    Box(Modifier.fillMaxWidth().padding(top = 12.dp), contentAlignment = Alignment.Center) {
        when {
            !cv.loaded -> {}
            cv.atStart -> Text("대화의 처음입니다", color = H.dim, fontSize = 12.sp)
            // 실패는 여기서만 — 전역 배지로 대화를 가리지 않고, 누르면 같은 자리(실패한 칸)부터 다시
            else -> Text(when {
                    cv.loadingOlder -> "불러오는 중…"
                    cv.olderErr != null -> "${cv.olderErr} — 다시 시도"
                    cv.before == null && cv.chainLeft > 0 -> "↑ 이어진 앞 파일 ${cv.chainLeft}개 — 불러오기"
                    cv.before == null -> "↑ 앞 파일 확인"
                    else -> "↑ 이전 대화 불러오기"
                }, color = if (cv.olderErr != null && !cv.loadingOlder) H.danger else H.dim, fontSize = 12.sp,
                modifier = Modifier.background(H.tertiary, RoundedCornerShape(12.dp)).clickable(enabled = !cv.loadingOlder, onClick = onOlder)
                    .padding(horizontal = 14.dp, vertical = 7.dp))
        }
    }
}

@Composable
private fun FollowPill(cv: Conv, live: Boolean, modifier: Modifier, onTap: () -> Unit) {
    val label = when {
        !cv.follow && cv.unseen > 0 -> "새 메시지 ${cv.unseen} ↓"
        !cv.follow -> "맨 아래 ↓"
        live -> "실시간 따라보기 켜짐"
        else -> return
    }
    Row(modifier.height(36.dp).background(H.text, RoundedCornerShape(18.dp)).clickable(onClick = onTap).padding(horizontal = 14.dp),
        verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(6.dp)) {
        if (live) Hi("eye", H.bg, 15.dp)
        Text(label, color = H.bg, fontSize = 12.5.sp, fontWeight = FontWeight.SemiBold)
    }
}

private val HM = DateTimeFormatter.ofPattern("HH:mm")
private val MDHM = DateTimeFormatter.ofPattern("MM-dd HH:mm")
fun msgTime(ts: Double?): String {
    if (ts == null) return ""
    val t = Instant.ofEpochMilli((ts * 1000).toLong()).atZone(ZoneId.systemDefault())
    return t.format(if (t.toLocalDate() == LocalDate.now()) HM else MDHM)
}

/** terms = 찾기어(소문자) — 맞은 글자에 배경을 입힌다. 현재 결과면 접힌 칩·도구 묶음을 펼쳐 맞은 글자가 보이게. */
@Composable
fun ChatRow(r: CRow, current: Boolean, terms: List<String> = emptyList()) {
    val ring = if (current) Modifier.border(2.dp, androidx.compose.ui.graphics.Color(0xFFF97316), RoundedCornerShape(14.dp)) else Modifier
    when (r) {
        is CRow.Tools -> ToolGroup(r.items, ring, forceOpen = current)
        is CRow.One -> {
            val m = r.m
            // 사람 말풍선은 kind == user 와 사람이 친 명령(인자 있는 /명령·! 명령)만. 그 밖의 모르는 kind 는 시스템 칩
            val human = m.kind == "user" || m.humanCommand
            when {
                human -> Column(Modifier.fillMaxWidth().padding(horizontal = 14.dp), horizontalAlignment = Alignment.End,
                    verticalArrangement = Arrangement.spacedBy(4.dp)) {
                    Text(buildLabel(if (m.kind == "command") "User · 명령" else if (m.queued) "User · 작업 중에 보냄" else "User",
                        H.accent, msgTime(m.ts)), fontSize = 11.sp)
                    SelectionContainer {
                        Text(hl(m.text ?: "", terms), color = H.onAccent, fontSize = 14.sp, lineHeight = 22.sp,
                            modifier = ring.widthIn(max = 560.dp).background(H.accent, RoundedCornerShape(14.dp, 14.dp, 4.dp, 14.dp))
                                .padding(horizontal = 13.dp, vertical = 10.dp))
                    }
                }
                m.kind == "assistant" -> Row(Modifier.fillMaxWidth().padding(start = 12.dp, end = 20.dp), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                    if (r.head) Box(Modifier.size(26.dp).background(H.gold, CircleShape), contentAlignment = Alignment.Center) {
                        Text("C", color = androidx.compose.ui.graphics.Color.White, fontSize = 12.sp, fontWeight = FontWeight.Bold)
                    } else Spacer(Modifier.width(26.dp))
                    Column(Modifier.weight(1f, fill = false), verticalArrangement = Arrangement.spacedBy(4.dp)) {
                        if (r.head) Text(buildLabel("Claude", H.gold, msgTime(m.ts)), fontSize = 11.sp)
                        SelectionContainer {
                            MarkdownText(m.text ?: "", highlight = terms, highlightBg = HI_BG, modifier = ring.widthIn(max = 720.dp)
                                .background(H.bg, RoundedCornerShape(14.dp, 14.dp, 14.dp, 4.dp))
                                .border(1.dp, H.border, RoundedCornerShape(14.dp, 14.dp, 14.dp, 4.dp))
                                .padding(horizontal = 13.dp, vertical = 10.dp))
                        }
                    }
                }
                m.kind == "question" -> QuestionCard(m, ring, terms)
                m.kind == "divider" -> Row(Modifier.fillMaxWidth().padding(horizontal = 16.dp), verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                    Box(Modifier.weight(1f).height(1.dp).background(H.border))
                    Text(m.text ?: "", color = H.dim, fontSize = 11.5.sp)
                    Box(Modifier.weight(1f).height(1.dp).background(H.border))
                }
                else -> SysChip(m, ring, terms, forceOpen = current)   // system · command(인자 없음) · peer · 모르는 kind
            }
        }
    }
}

private fun buildLabel(who: String, color: androidx.compose.ui.graphics.Color, time: String) =
    androidx.compose.ui.text.buildAnnotatedString {
        pushStyle(androidx.compose.ui.text.SpanStyle(color = color, fontWeight = FontWeight.SemiBold)); append(who); pop()
        if (time.isNotEmpty()) { pushStyle(androidx.compose.ui.text.SpanStyle(color = H.dim)); append(" · $time"); pop() }
    }

@Composable
private fun ToolGroup(tools: List<Msg>, ring: Modifier, forceOpen: Boolean = false) {
    var open0 by remember { mutableStateOf(false) }
    val open = open0 || forceOpen
    val names = tools.groupingBy { it.name ?: "?" }.eachCount().entries.joinToString(" · ") { (n, c) -> if (c > 1) "$n ×$c" else n }
    val pending = tools.any { it.status == "pending" }
    Column(Modifier.fillMaxWidth().padding(start = 46.dp, end = 20.dp).then(ring)
        .background(H.bg, RoundedCornerShape(8.dp)).border(1.dp, if (pending) H.accent else H.border, RoundedCornerShape(8.dp))
        .clickable { open0 = !open }.padding(horizontal = 10.dp, vertical = 7.dp)) {
        Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(6.dp)) {
            Hi(if (open) "chevron-down" else "chevron-right", H.dim, 12.dp)
            Text("도구 ${tools.size}개 · $names" + (if (pending) " · 실행 중" else ""), color = if (pending) H.liveFg else H.dim,
                fontSize = 12.sp, maxLines = if (open) 3 else 1, overflow = TextOverflow.Ellipsis)
        }
        if (open) tools.forEach { t ->
            val mark = when (t.status) { "done" -> "✓"; "error" -> "✗"; "pending" -> "…"; else -> "?" }
            Row(Modifier.padding(top = 5.dp), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                Text("$mark ${t.name}", color = if (t.status == "error") H.danger else H.text, fontSize = 11.5.sp, fontFamily = FontFamily.Monospace)
                SelectionContainer { Text(t.summary ?: "", color = H.dim, fontSize = 11.5.sp, fontFamily = FontFamily.Monospace, maxLines = 4,
                    overflow = TextOverflow.Ellipsis) }
            }
        }
    }
}

@Composable
private fun QuestionCard(m: Msg, ring: Modifier, terms: List<String> = emptyList()) {
    val qs = m.questions
    Column(Modifier.fillMaxWidth().padding(start = 46.dp, end = 20.dp).then(ring)
        .background(H.goldTint, RoundedCornerShape(12.dp)).border(1.dp, H.goldLine, RoundedCornerShape(12.dp))
        .padding(horizontal = 12.dp, vertical = 10.dp), verticalArrangement = Arrangement.spacedBy(5.dp)) {
        Text(when (m.status) { "done" -> "질문 · 답함"; "pending" -> "질문 · 답 대기"; else -> "질문" }, color = H.goldText,
            fontSize = 11.sp, fontWeight = FontWeight.Bold)
        if (qs != null) for (i in 0 until qs.length()) {
            val q = qs.getJSONObject(i)
            Text(hl(q.optString("question"), terms), color = H.text, fontSize = 13.5.sp, fontWeight = FontWeight.SemiBold, lineHeight = 19.sp)
            val opts = q.optJSONArray("options")
            if (opts != null) for (j in 0 until opts.length()) {
                Text(hl("${j + 1}. ${opts.getJSONObject(j).optString("label")}", terms), color = H.goldText, fontSize = 12.5.sp)
            }
        }
        if (m.answer != null) Text(hl("→ ${m.answer}", terms), color = H.goldText, fontSize = 12.5.sp, maxLines = 6, overflow = TextOverflow.Ellipsis)
    }
}

@Composable
private fun SysChip(m: Msg, ring: Modifier, terms: List<String> = emptyList(), forceOpen: Boolean = false) {
    var open0 by remember { mutableStateOf(false) }
    val open = open0 || forceOpen
    val line = H.borderHover
    Row(Modifier.fillMaxWidth().padding(horizontal = 16.dp).then(ring)
        .drawBehind {
            drawRoundRect(line, cornerRadius = CornerRadius(10.dp.toPx()),
                style = Stroke(1.dp.toPx(), pathEffect = PathEffect.dashPathEffect(floatArrayOf(6f, 5f))))
        }
        .clickable { open0 = !open }.padding(horizontal = 10.dp, vertical = 7.dp),
        horizontalArrangement = Arrangement.spacedBy(6.dp)) {
        Text(when { m.kind == "command" -> "⌘"; m.kind == "peer" -> "💬"; m.compact -> "🗜"; else -> "📌" }, fontSize = 11.sp)
        Text(hl((m.text ?: "") + (if (m.ts != null) "  · ${msgTime(m.ts)}" else ""), terms), color = H.dim, fontSize = 12.sp,
            maxLines = if (open) (if (m.compact) 400 else 30) else 1, overflow = TextOverflow.Ellipsis)
    }
}

