# Groq 전사 테스트 — commons_test.wav

- 모델: `whisper-large-v3`, 언어: `ko`, 조각 최대 20.0s, 배속 1.0x
- 원본 길이: 00:08 · 조각 1개 · 실패 0개
- 보낸 오디오: 0.1분 (원본의 100%), 한도 기준 0.1분
- 지연: p50 334ms · p95 334ms
- 원본 1시간당 요청 수: 422회 → 하루 2,000회 한도로 약 4.7시간
- 단어 타임스탬프: 받음
- 신뢰도 낮은 세그먼트: 0개 / 4개
- CER: 0.0%

## 마지막 한도 헤더
```json
{
 "x-ratelimit-limit-requests": "2000",
 "x-ratelimit-remaining-requests": "1999",
 "x-ratelimit-reset-requests": "43.2s"
}
```
