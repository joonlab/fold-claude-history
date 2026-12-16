# Claude 기록 iOS (`kr.joonlab.cchistory`)

안드로이드 `android/history`(+ `android/core`)를 SwiftUI 로 옮긴 앱입니다. 이 저장소의 기록 에이전트(`agent/`, `:8797`)가 내주는 `/api/v1/history/*` 를 읽습니다.
SwiftUI, iOS 17 이상, 외부 패키지 없음, 프로젝트 파일은 xcodegen 으로 만듭니다. iPhone·iPad 겸용입니다.

## 구조

| 파일 | 내용 | 안드로이드 원본 |
|---|---|---|
| `History/Models.swift` | 맥 목록(홈맥 우선)·세션/대화/검색 모델·`reclassUser`(사람 말풍선 방어)·검색어 해석(따옴표 구·URL·유튜브 ID)·날짜 표시 | `Data.kt`, core `Agent.kt` |
| `History/Api.swift` | URLSession 호출(오류 detail 표시)·연결 제한 시간 6초(`Reach`)·인덱스 ETag/304·`HistApi`(index·messages·chain·search·live·bookmarks)·인덱스 파일 캐시 | `Data.kt` HistApi·IndexCache, core `Http` |
| `History/Store.swift` | `AppState`(목록 받기·맥 폴백·60초 다운 표시·살아 있는 세션 폴링·본문 검색 세대 관리·북마크·필터·날짜 묶음)·`Conv`(뒤에서부터 페이지·압축으로 이어진 앞 파일·마지막 페이지 재조회·앞부분 전부 불러오기) | `State.kt` |
| `History/ListUi.swift` | 목록 화면(머리·맥 줄·검색칸·필터 칩·날짜 묶음 고정 머리·당겨서 새로 고침·아래 막대)·폴더 트리·태그 시트·통계·설정 | `ListUi.kt`, `MainActivity.kt` Cover |
| `History/ConvUi.swift` | 대화 화면(머리·태그·설명/폴더·살아 있음·이어가기·도구/시스템 토글·대화 안 찾기·실시간 따라보기·맨 위에서 앞 페이지 자동 로드·핀치/**가** 글자 크기)·말풍선·도구 묶음·질문 카드·시스템 칩 | `ConvUi.kt`, core `TextSize.kt` |
| `History/Markdown.swift` | 작은 마크다운 렌더러(setext 제목 없음·표 가로 스크롤·찾기어 강조) | core `Markdown.kt` |
| `History/Palette.swift` | LG 팔레트(라이트/다크) | `Palette.kt` |
| `History/HistoryApp.swift` | 앱 뿌리·딥링크·주기 작업·토스트·시트·QA 훅 | `MainActivity.kt` |

## 호출하는 서버 API (읽기 전용, 북마크만 쓰기)

- `GET /api/v1/history/index` (gzip·`If-None-Match`) — 홈맥 → 노트북. `refreshRequested` 면 3초 뒤 한 번 더, `warning`·10분 넘게 묵음이면 다음 맥도 받아 더 신선한 쪽
- `GET /api/v1/history/live` — 두 맥 동시, 5초마다(화면이 보일 때만)
- `GET /api/v1/history/sessions/{sid}/messages?limit&before&until` — 뒤에서부터 40개씩, 살아 있는 세션은 그 맥에서 4초마다 꼬리
- `GET /api/v1/history/sessions/{sid}/chain` — 압축으로 이어진 앞 파일
- `GET /api/v1/history/search?q&scope&mode&limit&cmd&per_term` — 본문 검색(하이브리드·키워드·의미, 내 프롬프트만, 명령 포함)
- `POST /api/v1/history/bookmarks {sessionId, on}` — 유일한 쓰기

인증 헤더는 없다(안드로이드와 같다 — tailnet `tailscale serve` HTTPS 로만 닿는다). 그래서 토큰 설정도 없다.

## 설정 키 (UserDefaults, 앱 **설정** 시트에서 입력)

| 키 | 뜻 | 기본 |
|---|---|---|
| `homeBase` | 홈맥 에이전트 주소 | 비어 있음 |
| `laptopBase` | 노트북 에이전트 주소 | 비어 있음 |
| `theme` | `light`·`dark`·`system` | `light` |
| `textScale` | 대화 글자 배율 0.85~1.6 | `1` |
| `showTools`·`showSys` | 대화의 도구 줄·시스템 칩 보이기 | `true` |
| `searchScope`·`searchCmd` | 본문 검색 범위(`content`/`user`)·명령 포함 | `content`·`false` |

인덱스 캐시는 앱 Application Support 의 `history-index.json`·`history-index.meta.json`(맥·ETag·받은 시각·만들어진 시각).

시뮬레이터에 주입: `xcrun simctl spawn <udid> defaults write kr.joonlab.cchistory homeBase https://…`

QA 훅(실행 인자, 저장 안 됨): `xcrun simctl launch <udid> kr.joonlab.cchistory -qaOpen <sid> [-qaFind <단어> [-qaFindStep <n>] [-qaLoadAll <초>]]` · `-qaQuery <질의>` · `-qaSheet folders|tags|settings`.
`-qaFindStep` 은 첫 결과에서 ↓ 를 n 번, `-qaLoadAll` 은 그 초 뒤 "앞부분까지 불러와 찾기"를 누른 것과 같다.
(`simctl openurl cchistory://…` 는 시뮬레이터가 "Open in…" 확인창을 띄워 자동 QA 에는 못 쓴다.)

## 빠진 기능·대체

| 안드로이드 | iOS |
|---|---|
| 폴드 자세별 배치(커버·펼침 세로 2칸·가로 3칸·책·테이블톱, 힌지 각도 센서) | 창 폭으로 한 칸·두 칸·세 칸(아래 "iPad 레이아웃"). 책·테이블톱(반접힘 힌지)은 iPad 에 없어 뺐다 |
| 펼침 가로 **두 세션 나란히**(길게 눌러 오른쪽 칸) | 뺌. 길게 누르면 컨텍스트 메뉴(북마크·관제실에서 이어가기) |
| 칸 경계 레일(끌어 폭 바꾸기·접기) | 같음(두·세 칸 배치) |
| 사이드바 통계(세션·메시지·cmux 열림) | 세 칸 배치의 사이드바 + 폴더 시트 맨 위 |
| 테마 버튼 길게 = 폰 설정 따름 | 같음 + 설정 시트의 세그먼트 |
| 핀치 글자 크기 · **가** 팝업 | `MagnifyGesture` · 메뉴(가−·가+·기본) · 설정 슬라이더 |
| Pretendard 글꼴 | 시스템 글꼴(SF/Apple SD 산돌고딕) |
| 관제실 앱 연동(`cmuxremote://tab/…`·`cmuxremote://resume/…`, 없으면 숨김) | 같음 — `LSApplicationQueriesSchemes: cmuxremote` + `canOpenURL`. iOS 관제실 앱(`ios/Remote`)이 이 스킴을 등록해야 버튼이 보인다 |
| `cchistory://session/{sid}` 딥링크(singleTask·onNewIntent) | `CFBundleURLTypes` + `onOpenURL` |
| 빌드 시각 `BuildConfig.BUILD_TIME` | 실행 파일 수정 시각(설정 시트 맨 아래) |

## 빌드

```bash
I="$(pwd)/ios/History"         # 저장소 맨 위에서
xcodegen generate --spec "$I/project.yml" --project "$I"
# 시뮬레이터(서명 없음)
xcodebuild -project "$I/History.xcodeproj" -scheme History -destination 'generic/platform=iOS Simulator' -derivedDataPath "$I/build" CODE_SIGNING_ALLOWED=NO build
# 실기기 서명 빌드: 팀 ID 는 ios/Local.xcconfig 에 적는다(아래). 저장소에는 넣지 않는다
xcodebuild -project "$I/History.xcodeproj" -scheme History -destination 'generic/platform=iOS' -derivedDataPath "$I/build" -allowProvisioningUpdates build
```

팀 ID: `ios/Local.xcconfig`(`ios/.gitignore` 에 들어 있어 커밋되지 않는다)에 `DEVELOPMENT_TEAM = XXXXXXXXXX` 한 줄을 적는다. `project.yml` 의 `configFiles` 가 `Config.xcconfig` 를 붙이고, `Config.xcconfig` 가 `#include? "../Local.xcconfig"` 로 그 파일을 있으면 읽는다. 파일이 없으면 팀 ID 가 비어 시뮬레이터·서명 없는 빌드만 된다. 한 번만 다른 팀으로 빌드할 때는 지금처럼 명령 끝에 `DEVELOPMENT_TEAM=<팀 ID>` 를 붙여도 된다.

아이콘은 `ic_launcher_background.xml`·`ic_launcher_foreground.xml` 을 SVG 로 옮겨 Quick Look(`qlmanage -t`)으로 1024px 렌더했다(`avd2png.py` 는 그라데이션을 못 그려 빈 아이콘이 나왔다).

## iPad 레이아웃

iPhone·iPad 겸용(`TARGETED_DEVICE_FAMILY "1,2"`), iPad 는 4방향 회전(`UISupportedInterfaceOrientations~ipad`), `UIRequiresFullScreen` 없음(Split View·Stage Manager 허용). 기준 기기 iPad Air 13-inch (M2) — 세로 1024×1366pt, 가로 1366×1024pt.
배치는 기기 종류가 아니라 **지금 창 폭**으로 가른다(`History/Wide.swift` `Lay.of`). 안드로이드 `MainActivity.kt` 의 cover·port·land 와 core `Split.kt` 의 레일을 옮겼다.

| 창 폭 | 배치 | 안드로이드 대응 |
|---|---|---|
| < 700pt 또는 가로 크기 등급 compact (iPhone 전부, iPad Split View 좁은 칸·슬라이드 오버) | 한 칸 — 목록 → 대화(NavigationStack, 아래 막대) | cover |
| 700 ~ 1100pt, 또는 세로로 긴 창(iPad 세로 전체 1024) | 두 칸 — 목록(머리·맥 줄·검색·필터 칩) ‖ 대화 | 펼침 세로 `Portrait` |
| ≥ 1100pt 이고 가로로 긴 창(iPad 가로 전체 1366) | 세 칸 — 사이드바(브랜드·맥 줄·**통계**·검색·필터 줄바꿈·폴더 트리) ‖ 목록 ‖ 대화 | 펼침 가로 `Landscape` + `Sidebar` |

- **칸 경계 레일**(16pt): 탭 = 접기/펼치기, 좌우로 끌기 = 폭 조절, 120pt 밑으로 끌면 접힘, 접힌 레일을 오른쪽으로 끌면 다시 펼침. 대화 칸에 최소 400pt 를 남긴다. 폭·접힘은 UserDefaults `pane.<key>.w`·`pane.<key>.folded`(키 `list-port`·`side-land`·`list-land`)라 회전·재실행 뒤에도 그대로다.
- 사이드바 통계(세션·메시지·cmux 열림)는 세 칸 배치에서 사이드바에 다시 보인다(한 칸에서는 폴더 시트 맨 위 그대로).
- 넓은 창의 대화 칸: 뒤로 버튼·아래 막대 대신 머리에 찾기·북마크·맨 아래 버튼(ConvUi.kt `cover=false`). 본문 칸은 최대 860pt 로 가운데, 사용자 말풍선 최대 560pt·Claude 말풍선 최대 720pt(× 글자 배율) — 안드로이드 `widthIn` 과 같은 값.
- 고른 세션은 목록에서 강조(왼쪽 붉은 띠). 상태 유지: 고른 세션(`AppState.sel`)·검색어·필터·폴더 펼침은 AppState 에 있어 배치가 바뀌어도 남는다. 넓은 창 → 좁은 창이면 보던 대화를 그대로 열어 둔다(안드로이드 `onPosture`). 목록·대화 스크롤 위치는 `scrollPosition(id:)` 로 맨 위 행을 기억해 다시 그릴 때 그 자리로(대화가 **따라보기** 중이면 맨 아래로).
- 포인터: 칩·아이콘 버튼·아래 막대·세션 행·폴더 행·레일에 `.hoverEffect(.highlight)`.

### 하드웨어 키보드 (메뉴 막대 **기록·대화·칸**, ⌘ 길게 누르면 목록)

| 키 | 동작 |
|---|---|
| ⌘R | 새로 고침 |
| ⇧⌘F | 세션 검색칸으로 |
| ⌘F | 대화에서 찾기(열린 대화가 없으면 세션 검색) |
| ⌘G · ⇧⌘G | 다음·이전 결과 |
| Esc | 시트 닫기 → 찾기 닫기 → (한 칸) 목록으로 |
| ⌥↓ · ⌥↑ | 보이는 목록에서 다음·이전 세션 |
| ⌘[ | 목록으로(넓은 창은 선택 해제) |
| ⌘↓ · ⌘↑ | 대화 맨 아래(따라보기)·맨 위 |
| ⌘B | 북마크 |
| ⌘= · ⌘- · ⌘0 | 글자 크게·작게·기본 |
| ⌥⌘T · ⌥⌘Y | 도구 줄·시스템 칩 보이기 |
| ⌃⌘S · ⌃⌘L | 사이드바·목록 칸 접기/펼치기 |
| ⇧⌘O · ⇧⌘T · ⌘, | 폴더·태그·설정 시트 |

### QA 실행 인자 (DEBUG 빌드만)

- `-qaWidth <pt> [-qaHeight <pt>]` — 루트 뷰를 그 크기로 그린다. 화면보다 넓으면(1366) 높이를 화면 폭(1024)으로 두고 통째로 줄여 세로 화면 안에 가로 배치를 그린다(주황 테두리 = 가상 창). 700 미만이면 가로 크기 등급도 compact 로 넣는다.
- `-qaWidth2 <pt> -qaWidthAt <초>` — 그 초 뒤 폭을 바꾼다(회전·창 크기 변화 때 선택·스크롤·입력이 남는지 확인).
- 기존 `-qaOpen <sid>`·`-qaFind`·`-qaQuery`·`-qaSheet` 와 같이 쓴다. 넓은 창이면 `-qaOpen` 이 오른쪽 칸에 띄운다.

```bash
U=$(xcrun simctl list devices | grep ipad-cchistory | grep -oE '[0-9A-F-]{36}')
xcrun simctl launch $U kr.joonlab.cchistory -qaWidth 1366 -qaOpen <sid>
xcrun simctl io $U screenshot shot.png
```

### 못 한 것

- 실기기(iPad Air 13) 설치·확인은 이 문서 범위 밖이다. 레일 끌기·포인터 hover·키보드 단축키·Stage Manager 창 크기 조절은 시뮬레이터에서 손으로 눌러 보지 않았다(빌드·배치만 확인).
- 실제 가로 회전 화면 — Simulator 앱을 돌리지 않아 1366 가로는 `-qaWidth 1366` 축소 렌더로만 봤다.
- 안드로이드 펼침 가로의 **두 세션 나란히**(길게 눌러 오른쪽 칸)는 이번에도 뺐다. 길게 누르면 컨텍스트 메뉴(북마크·관제실에서 이어가기).
- 사이드바 270pt 에서 "Claude Code" 글자가 안 들어가 "Claude" 또는 로고만 보이게 한 마지막 수정은 빌드만 확인하고 스크린샷으로 다시 보지 않았다.
- 목록 스크롤 위치 복원(`scrollPosition(id:)`)은 섹션 머리가 고정된 목록에서 실제로 같은 행으로 돌아오는지 손으로 확인하지 않았다.
- iPhone 가로(창 폭 700pt 이상이면 두 칸이 된다)는 찍어 보지 않았다.
