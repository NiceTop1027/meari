# 앱 아이콘

- **확정:** A안 "말풍선 메아리" (2026-11-19, 시안 4개 중 사용자가 선택)
- **원본:** `AppIcon.svg` (1024 캔버스, macOS 격자: 몸체 824×824 @ 100,100, 모서리 185, 그림자 y+12 blur 14 28%)
- **래스터:** `App/Assets.xcassets/AppIcon.appiconset/*.png`는 모두 `AppIcon.svg`에서 `make icon`(= `make-appiconset.sh`, NSImage SVG 렌더러 `render-icon.swift`)으로 만든 것이다. PNG를 직접 고치지 말고 SVG를 고친 뒤 다시 만든다.
- **시안:** `concepts/` (A 말풍선 메아리 · B 받아쓰기 노트 · C ㅁ · D 산울림)와 비교표 `concepts/시안-비교.png`
- **메뉴바 아이콘**은 이 그림이 아니라 SF Symbols `waveform` / `record.circle.fill`을 쓴다 (디자인 방향: SF Symbols만).
