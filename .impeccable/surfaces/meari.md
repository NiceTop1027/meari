---
version: 1
slug: "meari"
primary_target: "Meari"
related_targets: []
---

# 메아리 앱 셸 (메뉴바 패널 · HUD · 라이브러리 창)

- 범위: macOS 메뉴바 에이전트 앱의 모든 화면 — 메뉴바 아이콘, 메뉴바 패널, 라이브 HUD, 라이브러리 창, 설정, 온보딩
- 모드: Operate (작업 도구)
- 사용자·작업: 대학생 본인. 강의·수업을 녹음하면서 구석에서 자막·질문 카드를 보고, 끝나면 과목·주차별 노트를 근거 재생과 함께 복습
- 제약: Swift 6 + SwiftUI + AppKit, 최소 macOS 15, 시스템 컨트롤·머티리얼·SF 글꼴만. 기능 범위는 `PLAN.md` v2.2
- 참고 시안: `.impeccable/mocks/decision/canon.html` / `canon.png` (시안 E)
- 미정: 앱 아이콘, 최종 이름

## Direction contract

THESIS: 메아리는 Apple 메모·음성 메모 옆에 두어도 원래 macOS에 있던 앱처럼 보이는 강의 녹음 도구다. 그라디언트, 카드 남발, 커스텀 컨트롤로 기능을 꾸미는 "AI 앱" 대시보드를 거부한다.

OWN-WORLD: 시스템 머티리얼(사이드바 vibrancy, 팝오버, HUD 창), 시스템 강조색 하나. 빨강은 녹음 중 표시에만 쓴다. 시험 포인트는 systemOrange 점, 공지는 systemYellow 배지, 근거 시각은 강조색 10% 틴트 캡슐 안의 고정폭 숫자. SF Pro + Apple SD Gothic Neo, SF Symbols만 쓰고, 라이트/다크는 시스템을 따른다.

STORY: 수업 시작 때 ⌥⌘R로 녹음 → 수업 중 HUD 자막과 교수 질문 카드를 힐끗 봄 → 끝나면 메뉴바 패널에서 빠른 노트 확인 → 라이브러리에서 과목·주차 노트를 열고 근거 칩으로 원문 재생 → 시험 기간에 과목 묶음으로 복습.

FIRST VIEWPORT: 라이브러리 창 3단 — 사이드바 210pt(오늘·질문함·할 일·시험 대비 / 과목), 강의 목록 230pt(주차·날짜·길이, 선택은 강조색 채움), 노트 본문(제목 24pt bold, 메타, 요약·시험 포인트·핵심 개념·공지 섹션, 문장 끝 근거 칩). 상단 툴바에 과목명·검색·녹음 상태 버튼, 하단 플레이어 바에 마커 점. 메뉴바 패널 360pt: 경과 시간, 레벨, 교수 질문 카드, 최근 자막 3줄, 마커 버튼, 메모 입력. HUD 380pt는 오른쪽 아래에 자막 2줄. 주 행동은 녹음 시작·종료(패널의 큰 버튼 + ⌥⌘R).

FORM: 카테고리 표준(canon)을 최고 완성도로. 롤 두 번 후 사용자가 선택했다. seed:4bd5f45876d8cb22. 완성도 기준 앱: Apple 메모·음성 메모, Things 3, Craft/Bear, Raycast. 시그니처 인터랙션: 근거 칩을 누르면 그 구간이 재생되고 본문 문장과 스크립트가 함께 하이라이트된다. 모션: 패널 열림 스프링 0.25s, 질문 카드 삽입 0.2s, 동작 줄이기 존중.

FINISH: unreviewed and undocumented is unfinished; this build ends with the finish review, the verdict, DESIGN.md, and every shipping raster carrying its provenance
