#!/usr/bin/env python3
"""메아리 Phase 0 — Groq Whisper(large-v3) 한국어 전사 테스트.

하는 일
  1. Groq API 키 확인 (환경변수 GROQ_API_KEY → ~/.config/meari/groq.key → 입력창)
  2. 오디오 파일을 무음 기준으로 조각내서(앱과 같은 방식) whisper-large-v3로 전사
  3. 지연 · 요청 수 · 보낸 오디오 시간 · 한도 헤더 · (정답이 있으면) CER 리포트

필요한 것: Python 3.9+, ffmpeg/ffprobe. 외부 패키지 없음.
키는 화면·파일 출력·로그에 절대 찍지 않는다. api.groq.com 으로만 보낸다.
"""
import argparse
import getpass
import json
import os
import pathlib
import re
import subprocess
import sys
import time
import unicodedata
import urllib.error
import urllib.request
import uuid

API = "https://api.groq.com/openai/v1"
MODEL = "whisper-large-v3"
KEY_FILE = pathlib.Path.home() / ".config" / "meari" / "groq.key"
UA = "meari-phase0/0.1"
MIN_INTERVAL = 3.1          # 분당 20회 한도 → 요청 간 최소 3.1초
HERE = pathlib.Path(__file__).resolve().parent


# ---------------------------------------------------------------- 키 관리
def load_key(interactive: bool) -> str:
    k = os.environ.get("GROQ_API_KEY", "").strip()
    if k:
        return k
    if KEY_FILE.exists():
        k = KEY_FILE.read_text(encoding="utf-8").strip()
        if k:
            return k
    if not interactive:
        sys.exit("Groq 키가 없어요. GROQ_API_KEY 환경변수를 설정하거나 인자 없이 실행해서 입력하세요.")
    print("\nGroq API 키를 입력하세요. 입력하는 글자는 화면에 보이지 않아요.")
    print("발급: https://console.groq.com/keys  (gsk_ 로 시작)\n")
    k = getpass.getpass("GROQ_API_KEY: ").strip()
    if not k:
        sys.exit("키가 비어 있어요.")
    return k


def save_key(k: str) -> None:
    KEY_FILE.parent.mkdir(parents=True, exist_ok=True)
    os.chmod(KEY_FILE.parent, 0o700)
    fd = os.open(KEY_FILE, os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600)
    with os.fdopen(fd, "w", encoding="utf-8") as f:
        f.write(k)
    os.chmod(KEY_FILE, 0o600)


# ---------------------------------------------------------------- HTTP
def http(method, url, key, data=None, headers=None, timeout=120):
    req = urllib.request.Request(url, data=data, method=method)
    req.add_header("Authorization", f"Bearer {key}")
    req.add_header("User-Agent", UA)
    for h, v in (headers or {}).items():
        req.add_header(h, v)
    t0 = time.monotonic()
    try:
        with urllib.request.urlopen(req, timeout=timeout) as r:
            return r.status, {k.lower(): v for k, v in r.headers.items()}, r.read(), time.monotonic() - t0
    except urllib.error.HTTPError as e:
        return e.code, {k.lower(): v for k, v in e.headers.items()}, e.read(), time.monotonic() - t0
    except urllib.error.URLError as e:
        return 0, {}, str(e.reason).encode(), time.monotonic() - t0


def limit_headers(h: dict) -> dict:
    return {k: v for k, v in h.items() if k.startswith("x-ratelimit") or k == "retry-after"}


def multipart(fields, file_name, file_bytes, ctype="audio/flac"):
    b = uuid.uuid4().hex
    out = bytearray()
    for name, val in fields:
        out += f'--{b}\r\nContent-Disposition: form-data; name="{name}"\r\n\r\n{val}\r\n'.encode()
    out += (f'--{b}\r\nContent-Disposition: form-data; name="file"; filename="{file_name}"\r\n'
            f"Content-Type: {ctype}\r\n\r\n").encode()
    out += file_bytes + b"\r\n" + f"--{b}--\r\n".encode()
    return bytes(out), f"multipart/form-data; boundary={b}"


def check_key(key: str) -> bool:
    status, hdr, body, dt = http("GET", f"{API}/models", key, timeout=20)
    if status != 200:
        msg = body[:300].decode("utf-8", "replace")
        print(f"✗ 키 확인 실패 (HTTP {status}): {msg}")
        return False
    ids = sorted(m.get("id", "") for m in json.loads(body).get("data", []))
    whisper = [i for i in ids if "whisper" in i]
    print(f"✓ 키 확인 완료 ({dt*1000:.0f}ms). 쓸 수 있는 음성 모델: {', '.join(whisper) or '없음'}")
    if MODEL not in ids:
        print(f"  ! {MODEL} 이 목록에 없어요. 콘솔에서 모델 사용 가능 여부를 확인하세요.")
    return True


# ---------------------------------------------------------------- 오디오
def run(cmd):
    return subprocess.run(cmd, capture_output=True, text=True)


def duration(path: pathlib.Path) -> float:
    r = run(["ffprobe", "-v", "error", "-show_entries", "format=duration", "-of", "csv=p=0", str(path)])
    try:
        return float(r.stdout.strip())
    except ValueError:
        sys.exit(f"오디오 길이를 못 읽었어요: {path}\n{r.stderr[-500:]}")


def speech_regions(path: pathlib.Path, total: float, noise_db: float, min_sil: float):
    """ffmpeg silencedetect로 무음을 찾고, 그 사이를 발화 구간으로 본다(모델 없음)."""
    r = run(["ffmpeg", "-hide_banner", "-nostats", "-i", str(path), "-ac", "1",
             "-af", f"silencedetect=noise={noise_db}dB:d={min_sil}", "-f", "null", "-"])
    starts = [float(x) for x in re.findall(r"silence_start: (-?[\d.]+)", r.stderr)]
    ends = [float(x) for x in re.findall(r"silence_end: ([\d.]+)", r.stderr)]
    sil = []
    for i, s in enumerate(starts):
        e = ends[i] if i < len(ends) else total
        sil.append((max(0.0, s), min(total, e)))
    regions, cur = [], 0.0
    for s, e in sil:
        if s - cur > 0.3:
            regions.append((cur, s))
        cur = e
    if total - cur > 0.3:
        regions.append((cur, total))
    return regions


def make_chunks(regions, max_len: float, break_gap: float):
    """발화 구간을 최대 max_len초 조각으로 묶는다. break_gap초 넘는 무음(판서 등)은 조각을 끊고 버린다."""
    chunks = []
    for s, e in regions:
        if e - s > max_len:                          # 아주 긴 발화는 같은 길이로 나눔
            n = int((e - s) // max_len) + 1
            step = (e - s) / n
            for i in range(n):
                chunks.append([s + i * step, s + (i + 1) * step])
            continue
        if chunks and s - chunks[-1][1] <= break_gap and e - chunks[-1][0] <= max_len:
            chunks[-1][1] = e
        else:
            chunks.append([s, e])
    return [(round(s, 2), round(e, 2)) for s, e in chunks]


def extract_flac(src: pathlib.Path, start: float, end: float, speed: float) -> bytes:
    af = ["-af", f"atempo={speed}"] if abs(speed - 1.0) > 1e-6 else []
    r = subprocess.run(["ffmpeg", "-hide_banner", "-loglevel", "error", "-ss", f"{start:.2f}", "-to", f"{end:.2f}",
                        "-i", str(src), "-ac", "1", "-ar", "16000", *af, "-c:a", "flac", "-f", "flac", "pipe:1"],
                       capture_output=True)
    if r.returncode != 0:
        sys.exit(f"ffmpeg 변환 실패: {r.stderr.decode('utf-8', 'replace')[-500:]}")
    return r.stdout


# ---------------------------------------------------------------- 전사
def transcribe_chunk(key, flac: bytes, args, prompt: str):
    fields = [("model", MODEL), ("response_format", "verbose_json"), ("temperature", "0"),
              ("timestamp_granularities[]", "segment")]
    if args.words:
        fields.append(("timestamp_granularities[]", "word"))
    if args.lang != "auto":
        fields.append(("language", args.lang))
    if prompt:
        fields.append(("prompt", prompt))
    body, ctype = multipart(fields, "clip.flac", flac)
    for attempt in range(4):
        status, hdr, resp, dt = http("POST", f"{API}/audio/transcriptions", key, body, {"Content-Type": ctype})
        if status == 429:
            wait = float(hdr.get("retry-after", "10") or 10)
            print(f"   429 한도 초과 → {wait:.0f}초 대기 후 재시도 ({attempt + 1}/3)")
            time.sleep(min(wait, 120))
            continue
        return status, hdr, resp, dt
    return status, hdr, resp, dt


def normalize(t: str) -> str:
    t = unicodedata.normalize("NFC", t).lower()
    return "".join(ch for ch in t if ch.isalnum())


def cer(ref: str, hyp: str):
    r, h = normalize(ref), normalize(hyp)
    if not r:
        return None
    if len(r) * len(h) > 60_000_000:
        return "too_long"
    prev = list(range(len(h) + 1))
    for i, rc in enumerate(r, 1):
        cur = [i] + [0] * len(h)
        for j, hc in enumerate(h, 1):
            cur[j] = min(prev[j] + 1, cur[j - 1] + 1, prev[j - 1] + (rc != hc))
        prev = cur
    return prev[-1] / len(r)


def fmt(t: float) -> str:
    t = int(t)
    return f"{t // 3600:d}:{t % 3600 // 60:02d}:{t % 60:02d}" if t >= 3600 else f"{t // 60:02d}:{t % 60:02d}"


def process(key, audio: pathlib.Path, args):
    total = duration(audio)
    regions = speech_regions(audio, total, args.noise_db, args.min_silence)
    chunks = make_chunks(regions, args.chunk, args.break_gap)
    speech_sec = sum(e - s for s, e in chunks)
    print(f"\n▶ {audio.name}: 길이 {fmt(total)}, 조각 {len(chunks)}개, 보낼 오디오 {speech_sec / 60:.1f}분"
          f" (원본의 {speech_sec / max(total, 1) * 100:.0f}%), 배속 {args.speed}x"
          f" → 한도 기준 {speech_sec / args.speed / 60:.1f}분")
    if args.dry_run:
        for s, e in chunks[:15]:
            print(f"   [{fmt(s)} → {fmt(e)}] {e - s:.1f}s")
        if len(chunks) > 15:
            print(f"   … {len(chunks) - 15}개 더")
        return None

    vocab = ""
    if args.vocab:
        vocab = " ".join(w.strip() for w in pathlib.Path(args.vocab).read_text(encoding="utf-8").splitlines() if w.strip())
    out_dir = HERE / "results" / f"{audio.stem}-{time.strftime('%Y%m%d-%H%M%S')}"
    out_dir.mkdir(parents=True, exist_ok=True)

    segs, lat, last_hdr, failures, words_seen = [], [], {}, 0, False
    prev_text, last_sent = "", 0.0
    for n, (s, e) in enumerate(chunks, 1):
        gap = MIN_INTERVAL - (time.monotonic() - last_sent)
        if gap > 0:
            time.sleep(gap)
        flac = extract_flac(audio, s, e, args.speed)
        prompt = (vocab + " " + prev_text[-120:]).strip()[:400]
        last_sent = time.monotonic()
        status, hdr, resp, dt = transcribe_chunk(key, flac, args, prompt)
        last_hdr = limit_headers(hdr) or last_hdr
        if status != 200:
            failures += 1
            print(f"   ✗ 조각 {n} 실패 (HTTP {status}): {resp[:200].decode('utf-8', 'replace')}")
            if status in (401, 403):
                sys.exit("키가 거부됐어요. 키를 다시 확인하세요.")
            continue
        lat.append(dt)
        data = json.loads(resp)
        words_seen = words_seen or bool(data.get("words"))
        for sg in data.get("segments", []):
            text = sg.get("text", "").strip()
            if not text:
                continue
            segs.append({
                "start": round(s + sg.get("start", 0) * args.speed, 2),
                "end": round(s + sg.get("end", 0) * args.speed, 2),
                "text": text,
                "avg_logprob": sg.get("avg_logprob"),
                "no_speech_prob": sg.get("no_speech_prob"),
                "compression_ratio": sg.get("compression_ratio"),
            })
            prev_text = text
        print(f"   ✓ {n}/{len(chunks)} [{fmt(s)}] {dt * 1000:.0f}ms  {data.get('text', '').strip()[:60]}")

    # 결과 저장
    transcript = "\n".join(f"[{fmt(x['start'])}] {x['text']}" for x in segs)
    (out_dir / "transcript.txt").write_text(transcript + "\n", encoding="utf-8")
    (out_dir / "segments.json").write_text(json.dumps(segs, ensure_ascii=False, indent=1), encoding="utf-8")

    lat_sorted = sorted(lat)
    p50 = lat_sorted[len(lat_sorted) // 2] if lat_sorted else 0
    p95 = lat_sorted[int(len(lat_sorted) * 0.95) - 1] if len(lat_sorted) >= 2 else p50
    low = [x for x in segs if (x["avg_logprob"] or 0) < -1.0 or (x["no_speech_prob"] or 0) > 0.6]
    cer_val = None
    if args.ref:
        cer_val = cer(pathlib.Path(args.ref).read_text(encoding="utf-8"), " ".join(x["text"] for x in segs))
    per_hour = len(chunks) / max(total / 3600, 1e-9)

    report = [
        f"# Groq 전사 테스트 — {audio.name}",
        "",
        f"- 모델: `{MODEL}`, 언어: `{args.lang}`, 조각 최대 {args.chunk}s, 배속 {args.speed}x",
        f"- 원본 길이: {fmt(total)} · 조각 {len(chunks)}개 · 실패 {failures}개",
        f"- 보낸 오디오: {speech_sec / 60:.1f}분 (원본의 {speech_sec / max(total, 1) * 100:.0f}%), 한도 기준 {speech_sec / args.speed / 60:.1f}분",
        f"- 지연: p50 {p50 * 1000:.0f}ms · p95 {p95 * 1000:.0f}ms",
        f"- 원본 1시간당 요청 수: {per_hour:.0f}회 → 하루 2,000회 한도로 약 {2000 / max(per_hour, 1e-9):.1f}시간",
        f"- 단어 타임스탬프: {'받음' if words_seen else '안 옴'}",
        f"- 신뢰도 낮은 세그먼트: {len(low)}개 / {len(segs)}개",
        f"- CER: {('%.1f%%' % (cer_val * 100)) if isinstance(cer_val, float) else (cer_val or '정답 없음')}",
        "",
        "## 마지막 한도 헤더",
        "```json",
        json.dumps(last_hdr, ensure_ascii=False, indent=1),
        "```",
    ]
    (out_dir / "report.md").write_text("\n".join(report) + "\n", encoding="utf-8")
    print("\n" + "\n".join(report[2:10]))
    print(f"\n결과: {out_dir}")
    return out_dir


# ---------------------------------------------------------------- main
def main():
    ap = argparse.ArgumentParser(description="메아리 Phase 0: Groq whisper-large-v3 한국어 전사 테스트")
    ap.add_argument("audio", nargs="*", help="오디오/영상 파일 (없으면 입력창에서 물어봄)")
    ap.add_argument("--chunk", type=float, default=20.0, help="조각 최대 길이(초). 강의 20, 실시간 자막 8")
    ap.add_argument("--speed", type=float, default=1.0, help="배속 전송 (예: 1.25)")
    ap.add_argument("--lang", default="ko", help="언어 코드, 혼용이면 auto")
    ap.add_argument("--vocab", help="단어장 파일 (한 줄에 하나) → Whisper prompt")
    ap.add_argument("--ref", help="정답 텍스트 파일 → CER 계산")
    ap.add_argument("--words", action="store_true", help="단어 타임스탬프도 요청")
    ap.add_argument("--noise-db", type=float, default=-35.0, help="무음 기준 dB")
    ap.add_argument("--min-silence", type=float, default=0.5, help="무음으로 볼 최소 길이(초)")
    ap.add_argument("--break-gap", type=float, default=2.0, help="이보다 긴 무음은 조각을 끊고 버림(초)")
    ap.add_argument("--dry-run", action="store_true", help="API 없이 조각 나누기만 확인")
    ap.add_argument("--check", action="store_true", help="키 확인만 하고 끝")
    args = ap.parse_args()

    interactive = sys.stdin.isatty()
    if args.dry_run:
        if not args.audio:
            sys.exit("--dry-run에는 오디오 파일이 필요해요.")
        for a in args.audio:
            process(None, pathlib.Path(a).expanduser(), args)
        return

    had_saved = bool(os.environ.get("GROQ_API_KEY")) or KEY_FILE.exists()
    key = load_key(interactive)
    if not check_key(key):
        sys.exit(1)
    if not had_saved and interactive:
        ans = input(f"이 키를 {KEY_FILE} 에 저장할까요? (권한 600, 다음부터 안 물어봄) [Y/n]: ").strip().lower()
        if ans in ("", "y", "yes", "ㅛ"):
            save_key(key)
            print("✓ 저장했어요.")
    if args.check:
        return

    files = list(args.audio)
    if not files and interactive:
        p = input("\n테스트할 강의 녹음 파일 경로 (엔터 = 끝내기): ").strip().strip("'\"")
        if p:
            files = [p]
    for a in files:
        path = pathlib.Path(a).expanduser()
        if not path.exists():
            print(f"파일이 없어요: {path}")
            continue
        process(key, path, args)


if __name__ == "__main__":
    main()
