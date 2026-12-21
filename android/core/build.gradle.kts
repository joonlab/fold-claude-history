import java.util.Properties

// 기록 앱(:history)이 쓰는 공용 모듈 — 연결·JSON·테마 주입·글자 크기·칸 레일·아이콘·Pretendard.
// 색은 여기서 정하지 않는다. 앱이 CorePalette 를 주입한다.
plugins {
    id("com.android.library")
    id("org.jetbrains.kotlin.plugin.compose")
}

// 맥 에이전트 주소는 코드에 박지 않는다. android/agent.properties(커밋 안 함) → gradle -P → 환경변수 순으로 읽는다.
// 예시는 android/agent.properties.example. 값이 비어 있는 맥은 앱 목록에서 빠진다.
val agentProps = Properties().apply {
    val f = rootProject.file("agent.properties")
    if (f.isFile) f.reader(Charsets.UTF_8).use { load(it) }
}

fun agentValue(key: String, fallback: String = ""): String {
    val env = key.uppercase().replace('.', '_')
    return agentProps.getProperty(key)
        ?: (project.findProperty(key) as String?)
        ?: System.getenv(env)
        ?: fallback
}

fun quoted(s: String) = "\"" + s.replace("\\", "\\\\").replace("\"", "\\\"") + "\""

// 공용 core/Agent.kt 는 BuildConfig.CMR_MACHINES(`key|이름|https://주소:포트` 를 쉼표로) 하나만 읽는다
// (관제실 앱과 같은 파일 — scripts/check-shared.sh). 여기서 agent.properties 의 두 맥을 그 형식으로 바꾼다.
// 주소가 빈 맥은 뺀다. 둘 다 비면 앱이 뜨자마자 죽지 않게 닿지 않는 자리표시 주소 하나를 둔다(«연결 안 됨»으로 보인다).
fun machineItem(key: String, label: String, url: String): String? {
    val u = url.trim().trimEnd('/')
    if (u.isEmpty()) return null
    val lb = label.replace("|", " ").replace(",", " ").trim().ifEmpty { key }
    return "$key|$lb|$u"
}

val cmrMachines: String = listOfNotNull(
    machineItem("laptop", agentValue("cchistory.laptop.label", "노트북"), agentValue("cchistory.laptop.url")),
    machineItem("home", agentValue("cchistory.home.label", "홈맥"), agentValue("cchistory.home.url")),
).ifEmpty { listOf("home|설정 필요|https://agent.invalid:8797") }.joinToString(",")

android {
    namespace = "kr.joonlab.core"
    compileSdk = 36

    defaultConfig {
        minSdk = 30
        // 두 맥: key 는 코드가 쓰는 고정 이름(home = 먼저 읽는 맥), label 은 화면 표시용
        buildConfigField("String", "CMR_MACHINES", quoted(cmrMachines))
    }

    buildFeatures {
        compose = true
        buildConfig = true
    }
}

dependencies {
    // 앱이 core 를 쓰면 Compose 도 같이 보이게 api 로 건다(버전은 한 곳에서).
    api(platform("androidx.compose:compose-bom:2026.06.01"))
    api("androidx.compose.ui:ui")
    api("androidx.compose.material3:material3")
    api("androidx.compose.foundation:foundation")
    api("androidx.activity:activity-compose:1.12.4")
}
