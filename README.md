# Claude 기록 (fold-claude-history)

두 맥에 쌓인 Claude Code 대화 기록을 갤럭시 Z 폴드8에서 찾고, 읽고, 맥에서 이어가게 하는 안드로이드 앱과 맥 쪽 에이전트입니다. 같은 기능의 iOS(iPhone·iPad) 판 소스도 `ios/History` 에 있습니다.

> **English** — A native Jetpack Compose viewer for Claude Code session history, built for the Galaxy Z Fold8.
> It reads sessions from one or two Macs through a small FastAPI agent, and lays itself out per posture (cover 1 pane, unfolded 2–3 panes, tabletop, book).
> From the phone you can hand a session back to a Mac: it opens `claude --resume` in a new cmux workspace, and refuses if the session is already running on the other Mac.

동작 확인: Galaxy Z Fold8 (Android 17) · macOS 26

![Claude 기록 — 폴드8 펼침·커버와 맥](docs/images/hero.png)
화면은 설명용 목업입니다.

## 왜 만들었나

저는 10년 넘게 아이폰을 쓰다가 올해 갤럭시 Z 폴드8로 바꿨습니다. 맥은 그대로 쓰기 때문에, 아이폰 시절 당연하던 맥 연동을 하나씩 제가 직접 만들어 보고 있습니다. 이 저장소는 그중 하나입니다.

저는 Claude Code 세션을 노트북과 집에 있는 맥 두 대에서 돌립니다. 맥에서는 웹 기반 기록 뷰어로 지난 대화를 찾아 읽는데, 자리를 비운 사이에 "그때 그 세션에서 뭐라고 했더라"를 폰으로 확인하고 싶었습니다. 폴드는 접으면 좁은 폰, 펴면 작은 태블릿이라 화면 배치를 자세마다 다르게 가져가야 했고, 그래서 웹 뷰어를 폰에 띄우는 대신 네이티브 앱으로 다시 만들었습니다.

## 실제로 이렇게 씁니다

![맥에서 돌고 있는 세션을 옆에 세운 폴드8 펼친 화면에서 따라보기](docs/images/scenes/01-follow.jpg)
맥에서 Claude Code 가 일하는 동안 → 옆에 세운 폴드8 펼친 화면에 목록과 대화가 2칸으로 뜨고, 살아 있는 세션은 4초마다 새로 읽습니다.

![커버 화면에서 이어갈 맥을 고르면 맥의 cmux 새 워크스페이스에서 대화가 이어지는 모습](docs/images/scenes/02-resume.jpg)
접은 채로 커버 화면에서 세션의 **이어가기**를 누르고 관제실 앱의 시트에서 이어갈 맥을 고르면 → 그 맥의 cmux 새 워크스페이스에서 `claude --resume` 으로 대화가 이어집니다.

![반쯤 접은 폴드8 테이블톱 자세로 다른 맥의 대화를 읽는 모습](docs/images/scenes/03-tabletop.jpg)
맥으로 다른 일을 하면서 폴드8을 반쯤 접어 두면 → 위 화면은 홈맥 세션의 대화, 아래 화면은 찾기와 세션 카드 넘기기가 됩니다.

책상 사진은 AI로 만든 배경이고, 화면은 설명용 목업을 합성했습니다.

## 스크린샷

![검색 결과와 대화 안 찾기 (다크)](docs/images/search.png)
화면은 설명용 목업입니다.

![테이블톱 자세 — 위 대화, 아래 조작판](docs/images/tabletop.png)
화면은 설명용 목업입니다.

![폰에서 고른 세션을 맥에서 이어가기](docs/images/resume.png)
화면은 설명용 목업입니다.

## 기능

- **세션 목록**: 두 맥 중 먼저 닿는 쪽(기본은 `home`, 안 되면 `laptop`)의 기록 인덱스를 받습니다. gzip + ETag 로 받고, 바뀌지 않았으면 304 로 끝납니다. 폰에도 캐시해서 맥이 꺼져 있어도 마지막 목록은 보입니다. 제 기록 약 2,840개 기준으로 목록이 gzip 711KB, 다시 부를 때 304 응답이 19ms 였습니다.
- **검색과 필터**: 제목·태그·설명은 앱 안에서 바로 거르고, 엔터를 누르면 맥의 기록 서버에 본문 검색(키워드·의미·하이브리드)을 보냅니다. 내 프롬프트만 찾기(`scope=user`), Claude 가 실행한 명령·다룬 경로까지 찾기(`cmd=1`)도 고를 수 있습니다. 폴더·날짜·태그·북마크·**cmux 에 열려 있음** 필터가 있습니다.
- **대화 읽기**: 대화 파일을 뒤에서부터 40개씩 읽습니다. 마크다운(표·코드 포함)을 외부 라이브러리 없이 Compose 로 그리고, 도구 호출은 접어 둡니다. cmux 에서 살아 있는 세션은 4초마다 꼬리를 새로 읽는 따라보기, 대화 안 찾기, 글자 크기 조절이 있습니다.
- **폴드 자세별 배치**: 커버 1칸 · 펼침 세로 2칸 · 펼침 가로 3칸 · 두 세션 나란히 · 테이블톱(위 대화 / 아래 찾기와 세션 카드) · 책. 칸 경계 레일을 눌러 접거나 끌어서 폭을 바꿉니다. 자세를 바꿔도 고른 세션·검색어·스크롤이 남습니다.
- **살아 있음 배지**: 지금 맥의 cmux 에서 돌고 있는 세션에 **노트북 · 입력 대기** 같은 배지가 붙습니다(cmux 연동을 켠 경우).
- **북마크**: 앱의 유일한 쓰기입니다. 맥의 `~/.claude/session-bookmarks.json` 에 저장해 웹 뷰어와 같이 씁니다. 끈 북마크는 끈 시각을 `session-bookmarks-off.json` 에 남겨, 동기화 도구가 만든 충돌 사본 때문에 다시 켜지지 않게 합니다.
- **관제실 연동**: `cchistory://session/{sid}` 딥링크로 열리고, 제 관제실 앱(cmux 모바일 관제실, [허브](https://github.com/joonlab/android-mac-lab)에서 소개)이 깔려 있으면 **관제실**·**이어가기** 버튼이 보입니다. 이어가기는 맥을 고르면 그 맥의 cmux 새 워크스페이스에서 `claude --resume <sid>` 를 띄웁니다.

## 구조

```mermaid
flowchart LR
  subgraph Phone["Galaxy Z Fold8"]
    H["Claude 기록 앱<br/>(:history + :core)"]
    R["관제실 앱<br/>(별도 저장소, 선택)"]
  end
  subgraph MacA["맥 A (home)"]
    A1["agent/server.py<br/>FastAPI :7797"]
    V1["웹 기록 서버 :8080<br/>(검색·인덱스)"]
    C1["~/.claude<br/>sessions-index · projects/*.jsonl"]
    X1["cmux<br/>(선택)"]
  end
  subgraph MacB["맥 B (laptop)"]
    A2["agent/server.py"]
  end
  H -- "HTTPS (tailnet 안)" --> A1
  H -. "home 이 안 되면" .-> A2
  H -- "cmuxremote:// 딥링크" --> R
  R -- "resume-check / resume" --> A1
  A1 --> C1
  A1 -- "검색·이어진 파일·인덱스 갱신" --> V1
  A1 -- "살아 있는 탭 · 새 워크스페이스" --> X1
  A1 -- "상대 맥에서 돌고 있나" --> A2
```

| 경로 | 내용 |
|---|---|
| `android/history/` | 기록 앱(`kr.joonlab.cchistory`). 자세 판정 `Posture.kt`, 목록 `ListUi.kt`, 대화 `ConvUi.kt`, 상태 `State.kt`, API `Data.kt` |
| `android/core/` | 연결(`Agent.kt`)·테마 주입·글자 크기·칸 레일·아이콘·마크다운·Pretendard |
| `ios/History/` | 같은 앱의 iOS 판(SwiftUI). 빌드·구조는 [ios/History/README.md](ios/History/README.md) |
| `agent/history.py` | `/api/v1/history/*` — 목록·대화 페이지·이어진 파일 목록(chain)·검색·살아 있는 탭·북마크 |
| `agent/transcript.py` | 대화 `.jsonl` 을 뒤에서부터 청크로 읽어 채팅 항목으로 |
| `agent/resume.py` | 이어가기 판정(이미 여기서 도는가 · 다른 맥에서 도는가 · 작업 폴더가 있는가) |
| `agent/server.py` | 위를 묶는 최소 FastAPI 서버 |
| `agent/cmux_bridge.py` | cmux 연동(선택) — cmux-state-dashboard 를 불러 씀 |
| `docs/mockups/` | README 스크린샷 목업의 HTML 원본. 렌더에 쓴 공용 스타일 킷은 이 저장소에 없어서(`mockup-kit.invalid` 자리표시), 그대로 열면 스타일이 빠집니다 |
| `android/tools/` | Heroicons·lucide 아이콘 생성기, 에뮬레이터 6자세 캡처 스크립트 |

## 준비물

- Galaxy Z Fold 계열 또는 Android 11(API 30) 이상 기기. 폴드가 아니어도 뜨지만 자세별 배치는 폴더블에서만 의미가 있습니다.
- 맥 1~2대: Python 3.10+, Claude Code 기록(`~/.claude/projects`)
- 맥의 웹 기록 서버(`:8080`)와 `~/.claude/sessions-index.json` — 저는 Claude Code 기록 뷰어(`history-server.py`)를 씁니다. 에이전트는 이 서버에 검색·인덱스 갱신·이어진 파일 목록(chain)을 **부르기만** 합니다. 이 서버는 이 저장소에 들어 있지 않습니다.
- 폰에서 맥에 닿는 HTTPS 경로. 저는 Tailscale 의 `tailscale serve` 를 씁니다.
- (선택) [cmux](https://github.com/manaflow-ai/cmux) + [cmux-state-dashboard](https://github.com/joonlab/cmux-state-dashboard) — **살아 있음** 배지와 이어가기에 필요합니다.
- 빌드: JDK 21, Android SDK 36, AGP 9.4.1, Kotlin(Compose 플러그인) 2.4.20

## 설치와 설정

### 1) 맥: 에이전트

```bash
cd agent
python3 -m venv .venv && .venv/bin/pip install -r requirements.txt
cp config.example.json config.json      # machine · peers · send 를 채운다
.venv/bin/python -m uvicorn server:app --host 127.0.0.1 --port 7797
# 상시 실행은 pm2: pm2 start ecosystem.config.js
```

`config.json` 의 값:

| 키 | 뜻 |
|---|---|
| `machine` | 이 맥의 이름. 앱과 맞춰 `home` 또는 `laptop` |
| `peers` | 상대 맥 에이전트 주소. 키는 **이 맥의** `machine` 값이고 값은 상대 맥의 이름·URL 입니다(예시 파일 참고). 이어가기 전에 "상대 cmux 에서 이미 돌고 있나"를 직접 묻는 데 씁니다 |
| `send` | `off`(기본)면 이어가기를 막습니다. 켜려면 `on`. 다른 값은 `off` 로 봅니다 |
| `hand_lib` | 선택. 세션 소유 기록(사이드카)을 읽는 제 개인 스크립트용 자리입니다. 비워 두면 그 검사만 건너뜁니다 |

환경변수 `CMR_MACHINE` · `CMR_SEND` · `CMR_PEER_URL` · `CMR_HAND_LIB` · `CMR_CLAUDE_DIR` · `CMR_HISTORY_URL` 이 있으면 설정 파일보다 우선합니다.

에이전트에는 인증이 없습니다. **127.0.0.1 에만 띄우고**, 폰에서는 tailnet 같은 내 기기끼리의 망으로만 닿게 해 주세요. 자세한 내용은 아래 "보안 모델"에 있습니다.

```bash
tailscale serve --bg --https=8797 http://127.0.0.1:7797
```

cmux 연동을 쓰려면 저장소 루트에서:

```bash
git clone https://github.com/joonlab/cmux-state-dashboard vendor/cmux-dash
```

### 2) 폰: 앱

```bash
cd android
cp agent.properties.example agent.properties   # 두 맥의 HTTPS 주소를 채운다
./dev.sh build        # 또는 ./gradlew :history:assembleDebug
./dev.sh run          # adb 로 연결된 폰에 설치하고 실행
```

`agent.properties` 는 빌드할 때 `BuildConfig` 로 들어갑니다. 한 대만 쓰면 `cchistory.home.url` 만 채우면 됩니다.

### 테스트

```bash
cd agent && .venv/bin/pip install pytest httpx && .venv/bin/python -m pytest tests
```

에이전트 테스트는 임시 폴더를 가짜 `~/.claude` 로 쓰고, 진짜 기록은 읽지 않습니다(기록 API·북마크·검색 인자, 대화 변환, 이어가기 판정). `httpx` 는 검색 인자 테스트의 TestClient 가 씁니다.

#### 관제실과 나눠 쓰는 코드

대화 읽기(`agent/transcript.py`·`agent/textclean.py`), 이어가기 판정(`agent/resume.py`), 안드로이드 `core` 모듈 일부는 [cmux-mobile-remote](https://github.com/joonlab/cmux-mobile-remote) 와 같은 파일입니다. 목록은 `scripts/shared-files.txt` 에 있습니다. 두 저장소는 가상 세션 표본 `fixtures/shared/` 와 그 기대값도 똑같이 가지고, `agent/tests/test_shared_fixtures.py` 가 각자의 파서로 같은 값을 내는지 봅니다. 안드로이드 `core/Agent.kt` 는 `BuildConfig.CMR_MACHINES` 하나만 읽고, 이 저장소의 `core/build.gradle.kts` 가 `agent.properties` 의 두 맥을 그 형식으로 바꿔 넣습니다.

```bash
scripts/check-shared.sh ../cmux-mobile-remote   # 어긋난 파일이 있으면 diff 를 보여 주고 1 로 끝난다
```

## 보안 모델

에이전트에는 로그인이 없습니다. 누가 붙을 수 있는지는 네트워크로 정합니다. 아래 네 가지를 함께 지켜야 안전합니다.

### tailnet 을 믿는다

에이전트는 요청을 보낸 사람이 누구인지 확인하지 않습니다. 내 Tailscale tailnet 에 들어온 기기라면 모두 같은 권한을 가진다고 봅니다. 그 기기는 이 맥의 Claude Code 대화 기록 전부(사람이 친 말, Claude 의 답, 도구 출력)를 읽을 수 있습니다. 대화에 비밀값을 붙여 넣은 적이 있다면 그것도 보입니다. tailnet 을 남과 나눠 쓴다면 Tailscale ACL 로 이 맥의 8797 포트를 내 기기에만 열어 두세요.

### 127.0.0.1 에만 바인딩한다

에이전트(7797)는 `127.0.0.1` 에만 띄웁니다(`agent/ecosystem.config.js` 와 위 "설치와 설정"의 명령이 그렇게 되어 있습니다). 이러면 같은 와이파이에 있는 다른 기기도 직접 붙을 수 없습니다. `--host 0.0.0.0` 으로 띄우면 카페나 회사 LAN 의 누구나 인증 없이 대화 기록을 읽을 수 있으니 그렇게 하지 마세요. 에이전트가 부르는 웹 기록 서버(`CMR_HISTORY_URL`, 기본 `http://127.0.0.1:8080`)도 같은 이유로 이 맥 안에만 두세요.

### tailscale serve 로 HTTPS 만 내보낸다

폰은 `tailscale serve --https=8797` 이 만든 HTTPS 주소(MagicDNS 이름)로만 들어옵니다. 인증서는 Tailscale 이 발급하고, 바깥 인터넷에는 열리지 않습니다. `tailscale funnel` 은 공개 인터넷에 여는 명령이라 이 에이전트에는 쓰면 안 됩니다.

### 쓰기와 allowlist

이 에이전트의 쓰기는 두 가지뿐입니다.

- **북마크**: 세션 하나에 켜고 끄는 표시만 남깁니다. 늘 열려 있습니다.
- **이어가기**: 이 맥의 cmux 에 새 워크스페이스를 만들고 `claude --resume <세션>` 을 실행합니다. 요청에 `skipPermissions` 를 실으면 `--dangerously-skip-permissions` 가 붙습니다(앱에는 이 선택지가 없지만 API 는 받습니다). `send` 가 `on` 일 때만 됩니다. `on` 이면 tailnet 의 어느 기기든 그렇게 할 수 있다는 뜻입니다.

[cmux-mobile-remote](https://github.com/joonlab/cmux-mobile-remote) 에이전트에는 허용한 탭에만 쓰게 하는 `allowlist` 모드가 있지만, 이 에이전트에는 없습니다. 그래서 `send` 에 `allowlist` 나 다른 값을 적으면 `off` 로 보고 이어가기를 막습니다. 이어가기는 모두 `agent/data/audit.jsonl` 에 남습니다.

### 관제실의 두 스위치(CMR_READ·CMR_PREVIEW_PORTS)는 여기 없다

관제실 에이전트에는 작업 폴더의 파일을 읽는 API 를 끄는 `CMR_READ` 와 미리보기 프록시가 열 포트를 정하는 `CMR_PREVIEW_PORTS` 가 있습니다. 이 에이전트에는 파일을 읽는 API 도, 미리보기 프록시도 없어서 두 스위치가 없습니다. 이 에이전트가 내주는 것은 대화 기록뿐이고, 그 범위는 위 "tailnet 을 믿는다"에 적은 대로입니다.

### iOS 서명용 팀 ID 는 저장소에 넣지 않는다

Apple 개발자 팀 ID 는 저장소에 넣지 않습니다. 실기기에 서명해 설치하려면 `ios/Local.xcconfig` 를 만들고 아래 한 줄을 적습니다. 이 파일은 `ios/.gitignore` 에 들어 있어 커밋되지 않습니다.

```
DEVELOPMENT_TEAM = XXXXXXXXXX
```

`ios/History/project.yml` 의 `configFiles` 가 `ios/History/Config.xcconfig` 를 Debug·Release 에 붙이고, `Config.xcconfig` 는 `#include? "../Local.xcconfig"` 로 이 파일을 읽습니다. `#include?` 는 파일이 없으면 건너뛰므로, `Local.xcconfig` 가 없어도 시뮬레이터 빌드와 서명 없는 빌드는 그대로 됩니다. 빌드 명령은 [ios/History/README.md](ios/History/README.md) 에 있습니다.

보안 문제는 GitHub 저장소의 Security 탭 → Report a vulnerability(비공개 제보)로 알려 주세요.

## 알려진 한계

- **혼자 쓰려고 만든 도구입니다.** 두 맥 이름이 `home`·`laptop` 으로 고정돼 있고, 맥의 웹 기록 서버(`:8080`)가 있어야 검색·인덱스 갱신이 됩니다. 그 서버는 이 저장소에 없습니다.
- 읽기 전용입니다. 폰에서 쓰는 건 북마크 하나뿐이고, 이름·태그·폴더 편집은 맥의 웹 뷰어에서 합니다.
- 이 앱에는 알림이 없습니다. 권한 요청·질문을 기다리는 세션의 알림은 관제실 앱([cmux-mobile-remote](https://github.com/joonlab/cmux-mobile-remote))이 맡습니다.
- 목록의 **진행 중** 표시는 맥이 인덱스를 새로 만들 때까지 남아 있을 수 있습니다.
- 압축으로 이어진 세션을 마지막 파일만 읽는 경로가 한 곳 남아 있습니다.
- 테이블톱 자세의 **관제실**·**이어가기** 버튼은 빌드로만 확인했고 폰에서 눌러 보지는 않았습니다. 이어가기는 노트북에서 실측했고, 홈맥에서 실제로 되살리는 경로는 차단 쪽만 확인했습니다.
- 다크 테마에서 토스트 대비와 accent 대비가 낮다는 점검 결과가 있고, 아직 고치지 않았습니다.
- iOS 판은 이 저장소에서 시뮬레이터 빌드까지만 확인했습니다. 폴드의 반접힘 자세(테이블톱·책)는 iPad 에 없어 창 폭으로 한·두·세 칸만 나눕니다.
- 에이전트에 인증이 없습니다. 공개 인터넷에 열면 안 됩니다.

## 만든 과정

2026년 9월 25일 하루, 약 7시간 동안 Claude Code 세션 5개를 이어 붙여 만들었습니다. 설계(M0) → 기록 API(M1) → 공용 모듈 분리(M2) → 앱 골격(M3) → 폴드 자세(M4) → 관제실 연동(M5) 순서였고, 세션이 끝날 때마다 핸드오프 문서를 남겨 다음 세션이 그것부터 읽게 했습니다.

부딪힌 것 중 기억에 남는 것:

1. **4GB 대화 파일.** 오래 쓴 세션 하나가 4GB 였고, 끝 50MB 안에 줄이 53개뿐이었습니다(한 줄 평균 1MB). 최근 40개를 모으려고 거대한 줄을 통째로 읽다가 에이전트가 604MB 까지 올라 재시작됐습니다. 한 줄이 상한을 넘으면 머리만 보고 건너뛰게 바꿔서 109MB · 1.2초로 줄였습니다.
2. **폴드8은 반쯤 접어도 FoldingFeature 가 FLAT 이었습니다.** 제 기기에서는 Jetpack WindowManager 가 반접힘을 알려 주지 않아서, 힌지 각도 센서(`TYPE_HINGE_ANGLE`)로 30~150° 를 반접힘으로 판정하고 0.5초 디바운스를 걸었습니다. 폴더블 에뮬레이터에서 6자세 매트릭스(`android/tools/emu-posture-matrix.sh`)로 다시 확인했습니다.
3. **맥의 기록 인덱스가 몇 시간씩 멈춰 있었습니다.** 웹 기록 서버는 브라우저에 뷰어가 열려 있을 때만 인덱스를 갱신했습니다. 아무도 뷰어를 안 여는 맥은 3시간 40분 전 목록을 주고 있었습니다. 그래서 에이전트가 목록을 줄 때 인덱스가 오래됐으면 직접 갱신을 요청하게 했습니다.
4. **`claude -r` 대신 `--resume`.** 이어가기로 띄운 탭을 cmux 대시보드가 세션과 잇지 못했는데, 대시보드는 명령줄의 `--resume`/`--session-id` 만 읽었기 때문입니다. 안드로이드 쪽에서는 관제실 앱을 찾으려고 `<queries>` 에 스킴만 적었다가 가시성이 안 열려서, 호스트까지 적어야 했습니다.

<!-- VIDEO:START -->
### 홍보 영상

[![홍보 영상 미리보기 — 누르면 전체 영상(가로 16:9, 69초)이 재생됩니다](docs/images/video-preview.webp)](https://pub-81d14e6ebfb841109968e9c0ee057d1b.r2.dev/android-mac-lab/videos/fold-claude-history/fold-claude-history_16x9.mp4)

▶ [가로 16:9 · 69초](https://pub-81d14e6ebfb841109968e9c0ee057d1b.r2.dev/android-mac-lab/videos/fold-claude-history/fold-claude-history_16x9.mp4) · ▶ [세로 9:16 · 66초](https://pub-81d14e6ebfb841109968e9c0ee057d1b.r2.dev/android-mac-lab/videos/fold-claude-history/fold-claude-history_9x16.mp4) — 영상 속 화면은 설명용 목업이고, 책상 사진은 AI로 만든 배경입니다.
<!-- VIDEO:END -->

## 관련 프로젝트

- 허브: https://github.com/joonlab/android-mac-lab — 폴드8과 맥을 잇는 제 다른 실험들
- cmux 상태 대시보드: https://github.com/joonlab/cmux-state-dashboard

## 라이선스

MIT — [LICENSE](LICENSE). 함께 들어 있는 글꼴·아이콘의 라이선스는 [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md).
