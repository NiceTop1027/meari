# 메아리 — Mac 개발 인계 문서

> 리눅스 서버(ctf-ubuntu)에서 계획·디자인·API 검증까지 끝냈다. 앱 개발은 Xcode가 있는 **Mac에서** 이어 간다.
> 작성: 2026-11-18

## 1. 지금까지 정해진 것

| 항목 | 결정 | 어디에 |
|---|---|---|
| 제품 | macOS 메뉴바 상주 강의·수업 녹음/정리 앱 "메아리"(가칭), 나 혼자 사용 | `PRODUCT.md` |
| 기능·구조·일정 | 전체 계획 v2.2 (강의 특화, 질문 감지·답변, 음성 무제한 계층 포함) | `PLAN.md` |
| 스택 | Swift 6 + SwiftUI + AppKit, 최소 macOS 15, Dock 아이콘 없는 메뉴바 앱 | `PLAN.md` 11장 |
| 디자인 | **macOS 기본(순정) 스타일, 시안 E** | `.impeccable/mocks/decision/canon.png`, `canon.html` |
| 디자인 기준 | 시스템 컨트롤·머티리얼·SF 글꼴만. 완성도 기준 앱: Apple 메모·음성 메모, Things 3, Craft/Bear, Raycast | `PRODUCT.md`, `.impeccable/surfaces/meari.md` (direction contract) |
| 음성 인식 | Groq `whisper-large-v3` (키 확인, 한국어 테스트 CER 0%, 0.33초, 단어 타임스탬프 받음) | `phase0/` |
| LLM | NVIDIA NIM 무료: `nvidia/nemotron-3.5-lightning-30b-a3b`(빠른 작업), `moonshotai/kimi-k3.1-pro`(노트 생성) 등 | `PLAN.md` 8.2 |
| 로컬 AI 모델 | 쓰지 않음 (화자 분리만 선택 사항) | `PLAN.md` 8.1 |

## 2. Mac으로 가져오기

Mac 터미널에서 실행한다. Claude 앱에 저장된 SSH 연결 이름이 `ctf-ubuntu`이고 `~/.ssh/config`에 같은 이름이 있으면 첫 줄 그대로, 없으면 `사용자@서버주소`로 바꾼다.

```bash
mkdir -p ~/Developer && scp -r ctf-ubuntu:~/meari ~/Developer/
```
```bash
cd ~/Developer/meari && git init && git add -A && git commit -m "Plan, product brief, design direction, phase0 Groq test"
```

## 3. Mac에서 새 세션 열기

1. Xcode 설치가 끝났는지 확인한다: `xcodebuild -version` (처음이면 Xcode를 한 번 실행해서 추가 구성요소를 설치)
2. Claude 앱 → 새 세션 → 폴더로 `~/Developer/meari` 선택 (SSH가 아니라 **이 Mac**)
3. 아래 첫 메시지를 붙여넣는다.

### 첫 메시지 (복사해서 붙여넣기)

```
이 폴더는 메아리(Meari) macOS 메뉴바 앱 프로젝트야. HANDOFF_MAC.md, PRODUCT.md, PLAN.md(v2.2), .impeccable/surfaces/meari.md 를 먼저 읽어줘.
디자인은 macOS 기본 스타일(시안 E: .impeccable/mocks/decision/canon.png)로 확정됐어.
PLAN.md 15장 Phase 1(MVP)부터 시작해줘:
1) xcodebuild -version, sw_vers, 칩·메모리 확인
2) Xcode 프로젝트 + MeariKit 로컬 패키지 생성 (Swift 6, SwiftUI+AppKit, 최소 macOS 15, LSUIElement, 고정 서명)
3) 메뉴바 아이콘 → 패널(대기/녹음 중) → 라이브러리 창 순서로 만들고, 단계마다 빌드·실행·스크린샷으로 확인
4) 마이크 + 시스템 소리(Core Audio Tap) 듀얼 채널 녹음 → Groq whisper-large-v3 전사 → 근거 링크 노트
API 키(Groq, NVIDIA NIM)는 앱 온보딩/설정의 입력창이 뜨면 내가 직접 넣을게. 키를 파일이나 코드에 쓰지 마.
```

## 4. Phase 1 완료 기준 (PLAN.md 15장 요약)

- 메뉴바 아이콘(상태별), 패널(대기·녹음·종료), 우클릭 메뉴, ⌥⌘M / ⌥⌘R, 노치 검사
- 온보딩: 마이크·시스템 오디오 권한, **Groq·NIM 키 입력창(Keychain 저장)**, 내 이름, 로그인 시 실행
- 듀얼 채널 녹음 → CAF 청크 → m4a, 크래시 복구, 장치 변경, 잠자기 방지
- 파일 가져오기(아이콘·패널·창에 드롭)
- 파이프라인: VAD 조각 → Groq 전사 → 교정 → 노트 생성(근거 링크) → 검색 색인
- 라이브러리 창: 노트 탭(근거 칩), 스크립트 탭(단어 클릭 재생·편집), 플레이어
- 강의 기본: 강의 모드 프리셋, 과목 폴더·주차 자동 이름, 강의 노트 템플릿, 4시간 녹음 안정성
- **완료 = 실제 수업 3회 녹음 → 10분 안에 근거 링크 노트 + `kill -9` 복구 테스트 통과**

## 5. API 키

- **Groq**: 서버의 `~/.config/meari/groq.key`(권한 600)에 저장돼 있다. Mac 앱에는 복사하지 말고 앱 입력창에 직접 붙여넣는다(Keychain에 저장됨). 다시 보려면 [console.groq.com/keys](https://console.groq.com/keys)에서 확인한다.
- **NVIDIA NIM**: [build.nvidia.com](https://build.nvidia.com)에서 `nvapi-…` 키를 발급해 앱 입력창에 넣는다. 실제 RPM 한도도 거기서 확인한다.

## 6. 디자인 진행 규칙 (Mac 세션에서)

- 화면 작업 전에 `impeccable` 스킬의 `context`를 실행한다(PRODUCT.md와 surface brief를 읽음).
- 모션·인터랙션 수치는 `emil-design-eng`, 스프링·머티리얼은 `apple-design` 기준을 따른다.
- 확인은 빌드·실행 후 스크린샷으로 한다. 라이트/다크 둘 다, 라이브러리 창은 1280×800과 최소 크기로 찍는다.
- 끝나면 impeccable finish review → DESIGN.md 문서화 (surface brief의 FINISH 줄)

## 7. 폴더 구성

```
meari/
├─ HANDOFF_MAC.md          ← 이 문서
├─ PLAN.md                 ← 전체 계획 v2.2
├─ PRODUCT.md              ← 제품 정보 (impeccable)
├─ phase0/                 ← Groq 전사 테스트 도구·결과·공개 샘플 음성
└─ .impeccable/
   ├─ surfaces/meari.md    ← 디자인 방향 계약 (direction contract)
   └─ mocks/decision/      ← 시안 8개 (E = canon 확정)
```
