<p align="center">
  <img src="docs/images/icon.png" width="128" height="128" alt="메아리 앱 아이콘">
</p>

<h1 align="center">메아리</h1>

<p align="center">
  강의와 수업을 받아 적고, 모든 문장에 근거가 달린 노트로 정리해 주는 Mac 메뉴바 앱
</p>

<p align="center">
  <a href="https://github.com/NiceTop1027/meari/releases/latest"><b>최신 버전 내려받기</b></a> ·
  macOS 15 이상 · Apple Silicon · Intel
</p>

---

## 무엇을 하나요

- **단축키 한 번으로 녹음** — <kbd>⌥⌘R</kbd>. 대면 수업은 마이크, 온라인 수업은 시스템 소리도 같이 녹음해요.
- **녹음 중 실시간 자막** — 말이 끊길 때마다 1~2초 뒤에 화면 구석 자막 창과 메뉴바 패널에 글자가 떠요.
- **질문이 나오면 자동으로 힌트** — 교수님이 질문하면 지금 수업과 지난 노트에서 근거를 찾아 1~2초 안에 답 힌트 카드를 띄워요. <kbd>⌥⌘A</kbd>로 직접 물어볼 수도 있어요.
- **수업이 끝나면 몇 초 안에 강의 노트** — 요약 · 핵심 개념 · 예시 · 시험 포인트 · 교수 질문 · 공지(과제·시험) · 복습 퀴즈. 빠른 노트를 먼저 보여 주고 정밀 노트로 바꿔요.
- **지난 강의에 묻기** — <kbd>⌥⌘K</kbd> 또는 패널 아래 입력칸에 "과제 마감 언제야?"처럼 물으면, 녹음한 강의와 노트에서 근거를 찾아 답해요. 답 끝의 시각 칩을 누르면 그 강의의 그 순간이 재생돼요.
- **모든 문장에 근거** — 문장 끝 시각 칩을 누르면 그 순간 원문이 재생돼요. 근거와 숫자가 맞지 않는 문장은 노란 점으로 표시해요.
- **녹음은 잃지 않아요** — 30초마다 디스크에 저장하고, 앱이 갑자기 꺼져도 다음 실행 때 자동으로 복구해요.

## 화면

<p align="center">
  <img src="docs/images/library.png" width="760" alt="라이브러리 창: 강의 목록과 근거 칩이 달린 강의 노트">
</p>

<table>
  <tr>
    <td align="center"><img src="docs/images/panel-recording.png" width="300" alt="녹음 중 메뉴바 패널: 교수 질문 카드와 실시간 자막"></td>
    <td align="center"><img src="docs/images/hud.png" width="340" alt="화면 구석 자막 창"><br><br><img src="docs/images/settings.png" width="260" alt="설정 창"></td>
  </tr>
  <tr>
    <td align="center">녹음 중 패널 — 교수 질문 카드와 실시간 자막</td>
    <td align="center">자막 창(HUD)과 설정</td>
  </tr>
</table>

<sub>화면의 강의 내용은 디자인 확인용 예시예요. 실제 수업 기록이 아니에요.</sub>

## 설치

1. [Releases](https://github.com/NiceTop1027/meari/releases/latest)에서 `Meari-<버전>.zip`을 내려받아 풀고, `Meari.app`을 **응용 프로그램** 폴더로 옮겨요.
2. 처음 열 때 macOS가 막을 수 있어요. 메아리는 Apple 공증(유료 개발자 계정)을 받지 않은 개인 프로젝트라서 그래요.
   - **시스템 설정 → 개인정보 보호 및 보안** 아래쪽의 **"그래도 열기"**를 누르거나,
   - 터미널에서 한 번 실행해요:
     ```bash
     xattr -dr com.apple.quarantine /Applications/Meari.app
     ```
3. 메뉴바에 파형 아이콘이 생겨요. 아이콘을 **우클릭 → 설정… → AI** 탭에서 API 키 두 개를 넣어요.
4. <kbd>⌥⌘R</kbd>로 녹음을 시작해요. 처음 한 번 **마이크** 권한(온라인 수업이면 **시스템 오디오 녹음** 권한도)을 허용해요.

## API 키 (둘 다 무료)

메아리는 Mac에서 AI 모델을 돌리지 않고, 무료 클라우드 API 두 곳을 써요. 키는 각자 발급해서 넣어요.

| 서비스 | 쓰는 곳 | 발급 | 무료 한도 (2026-11 기준) |
|---|---|---|---|
| **Groq** | 음성 인식 (`whisper-large-v3`) | [console.groq.com/keys](https://console.groq.com/keys) | 분당 20회 · 하루 2,000회 · 하루 오디오 8시간 |
| **NVIDIA NIM** | 노트 정리 · 질문 답변 | [build.nvidia.com](https://build.nvidia.com) → 아무 모델 페이지 → Get API Key | 계정 전체 분당 약 40회 |

- 키는 **이 Mac의 키체인에만** 저장돼요. 파일 · 로그 · 이 저장소 어디에도 없어요.
- 노트와 답변에 쓸 모델은 계정에서 쓸 수 있는 모델 목록을 보고 자동으로 골라요. 기본은 노트 `moonshotai/kimi-k3.1-pro`, 질문 답변 `nvidia/nemotron-3.5-lightning-30b-a3b`예요.
- Groq 키가 없으면 녹음만 저장하고, 키를 넣는 순간 밀린 전사를 이어서 해요.

## 쓰는 법

| 동작 | 단축키 |
|---|---|
| 메뉴바 패널 열기/닫기 | <kbd>⌥⌘M</kbd> |
| 녹음 시작/종료 | <kbd>⌥⌘R</kbd> |
| 일시정지/재개 | <kbd>⌥⌘P</kbd> |
| 자막 창 보이기/숨기기 | <kbd>⌥⌘H</kbd> |
| 방금 질문 답해 줘 | <kbd>⌥⌘A</kbd> |
| 메아리에게 묻기 (지난 강의) | <kbd>⌥⌘K</kbd> |
| 노트 다시 만들기 (라이브러리) | <kbd>⌘⇧R</kbd> |

- 메뉴바 아이콘: **좌클릭** 패널 · **우클릭** 빠른 메뉴 · **⌥클릭** 바로 녹음
- 오디오 파일 가져오기: 우클릭 메뉴 → **파일 가져오기…** (m4a · mp3 · wav · aac · aiff · caf · flac · mp4 · mov)
- 설정 → 일반: 자막 창 자동 표시 · 자막 글자 크기(12~28pt) · 질문 도우미 · 내 이름(나를 부르는 질문 표시)

## 어떻게 동작하나요

```mermaid
flowchart LR
  subgraph Mac["Mac (모델 없음)"]
    MIC["마이크<br/>AVAudioEngine"] --> RING["링버퍼"]
    SYS["시스템 소리<br/>Core Audio Tap"] --> RING
    RING --> CAF["30초 CAF 청크<br/>→ m4a"]
    RING --> VAD["VAD<br/>말 끊기면 조각"]
    QD["질문 감지<br/>규칙 점수"]
    IDX["근거 검색<br/>한글 바이그램"]
    VAL["로컬 검증<br/>인용 · 숫자"]
  end
  VAD -->|조각| GROQ["Groq<br/>whisper-large-v3"]
  GROQ -->|자막| QD
  QD --> IDX --> FAST["NIM 빠른 모델"]
  FAST -->|힌트 카드| VAL
  GROQ -->|녹음 끝| NOTE["NIM kimi<br/>강의 노트"]
  NOTE --> VAL
```

- 녹음 중에 받아 적은 결과를 그대로 스크립트로 쓰기 때문에, 수업이 끝나면 다시 전사하지 않고 바로 노트를 만들어요.
- 스피커로 들을 때 마이크에 다시 들어간 소리(에코)는 시스템 소리 채널과 비교해서 숨겨요.
- 노트의 모든 항목은 스크립트 줄 ID를 인용해야 하고, Mac에서 인용과 숫자를 다시 확인해요.

## 데이터와 개인정보

| 무엇 | 어디에 | 밖으로 |
|---|---|---|
| 녹음 원본 (m4a) | `~/Library/Application Support/Meari/Sessions/` | 보내지 않음 |
| 말소리 조각 (16kHz) | 메모리 | **Groq** (전사) |
| 스크립트 텍스트 | 세션 폴더 `transcript.json` | **NVIDIA NIM** (노트 · 답변) |
| 노트 · 질문 기록 | 세션 폴더 `note.json` · `questions.json` | 보내지 않음 |
| Ask 질문 | 메모리 (앱을 끄면 사라짐) | 질문과 찾은 근거 몇 줄만 **NVIDIA NIM** |
| API 키 | 키체인 | 각 서비스 인증에만 |

녹음하기 전에 학교와 교수님의 녹음 방침을 확인하세요. 강의는 저작물이라 개인 복습용으로만 쓰고 공유하지 마세요.

## 직접 빌드하기

Xcode 16 이상(개발은 Xcode 27.2), macOS 15 이상이 필요해요. 외부 패키지 없이 빌드돼요.

```bash
git clone https://github.com/NiceTop1027/meari.git
```
```bash
cd meari && make run
```

| 명령 | 하는 일 |
|---|---|
| `make build` | Debug 빌드 |
| `make run` | 빌드하고 메뉴바 앱 실행 |
| `make test` | MeariKit 테스트 (50개) |
| `make sample` | 예시 데이터로 라이브러리 띄우기 (Debug) |
| `make demo` | 스크린샷용 예시 화면: 라이브러리 + 녹음 중 패널 + 자막 창 (Debug, 실제 녹음 아님) |
| `make icon` | `Design/AppIcon/AppIcon.svg` → 앱 아이콘 PNG |
| `make release` | Release 빌드(유니버설) → `build/release/Meari-<버전>.zip` |

```
meari/
├─ App/                    앱 시작, 상태 모델, 녹음·실시간 흐름
├─ Shell/                  메뉴바 아이콘 · 패널 · 자막 창 · 라이브러리 · 설정 창
├─ Features/               SwiftUI 화면 (패널 · 라이브러리 · 실시간 · 설정)
├─ Packages/MeariKit/      오디오 · 전사 · 노트 · 질문 · 검색 (테스트 포함)
├─ Design/AppIcon/         아이콘 원본 SVG와 시안
├─ PLAN.md                 전체 계획 (기능 · 구조 · 로드맵)
└─ PRODUCT.md              제품 · 디자인 방향
```

## 진행 상황

[PLAN.md](PLAN.md)의 로드맵 기준이에요.

- **Phase 1 (MVP)** — 메뉴바 앱, 듀얼 채널 녹음, 크래시 복구, 파일 가져오기, Groq 전사, 근거 링크 강의 노트, 라이브러리, 설정 ✅
- **Phase 2 (실시간)** — 준실시간 자막, 자막 창, 에코 중복 제거 ✅ · 마커·메모, 롤링 요약, 회의 앱 감지 ⏳
- **Phase 3 (질문)** — 규칙 기반 질문 감지, 근거 검색, 답 힌트 카드, <kbd>⌥⌘A</kbd> ✅ · 억양 분석, 이름 호출 알림 ⏳
- **Phase 4 (기억)** — Ask: 지난 강의·노트에서 근거 찾아 답하기(키워드 검색), 이어서 묻기, 강의별 범위 ✅ · 의미 검색(임베딩), 사람·약속 ⏳
- 남은 것 — 검색 DB(GRDB FTS), 과목·주차 자동 이름과 시간표, 첫 실행 안내, 교안 PDF 연결, Spotlight · 단축어 연동

## 알려진 제한

- Apple Developer ID 서명·공증이 없어서, 처음 열 때 허용이 필요하고 새 버전으로 바꿀 때마다 마이크·시스템 오디오 권한을 다시 물어요.
- MacBook 덮개를 닫으면 잠자기로 녹음이 멈춰요. 긴 수업은 충전기를 꽂고 덮개를 열어 두세요.
- 노트는 두 번 만들어요. 빠른 노트가 몇 초 안에 먼저 나오고, 정밀 노트가 뒤이어 바꿔치기해요. NIM 무료 서버가 응답하지 않으면 그 모델은 30초 안에 포기하고 다음 모델로 넘어가요 (72초 수업 녹음: 빠른 노트 3초, 정밀 노트까지 35초).
- 화면 공유에 자막 창이 보이지 않게 설정했지만, 공유 방식에 따라 보일 수 있어요.
