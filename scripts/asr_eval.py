"""Measure words lost by the subtitle pipeline on native Japanese speech.

Mirrors Transcriber.swift and SpeechPlan.swift around the patched whisper.cpp
tools. Speech comes from FLEURS ja_jp (CC BY 4.0), with long silences added.
"""
import argparse, csv, json, math, random, re, subprocess, tarfile, unicodedata, wave
from pathlib import Path
import numpy as np

RATE = 16000
WINDOW = 28.0

VARIANTS = {
    # name: settings. threshold None means no speech detector at all.
    "model-only": dict(threshold=None),
    "v2-current": dict(threshold=0.45, pad=200, mask=True, support=0.25),
    "nomask": dict(threshold=0.45, pad=200, mask=False, support=0.25),
    "gentle": dict(threshold=0.25, pad=500, mask=False, support=0.05),
    "gentle-beam": dict(threshold=0.25, pad=500, mask=False, support=0.05, beam=5),
    "agc": dict(threshold=0.45, pad=200, mask=True, support=0.25, agc=True),
    "short15": dict(threshold=0.25, pad=300, mask=False, support=0.05, longest=15),
    "short8": dict(threshold=0.25, pad=300, mask=False, support=0.05, longest=8),
    "rescue": dict(threshold=0.25, pad=300, mask=False, support=0.05, rescue=3.0),
    "short15-rescue": dict(threshold=0.25, pad=300, mask=False, support=0.05, longest=15, rescue=3.0),
}


def read_wav(path):
    import soundfile
    data, rate = soundfile.read(path, dtype="float32")
    assert rate == RATE
    return data


def write_wav(path, samples):
    with wave.open(str(path), "wb") as out:
        out.setnchannels(1)
        out.setsampwidth(2)
        out.setframerate(RATE)
        out.writeframes((np.clip(samples, -1, 1) * 32767).astype(np.int16).tobytes())


def level_up(samples):
    """Raises quiet stretches, half a second at a time, by at most 12x."""
    frame = RATE // 2
    levels = np.array([np.sqrt(np.mean(samples[i:i + frame] ** 2)) for i in range(0, len(samples), frame)])
    gains = np.clip(0.1 / np.maximum(levels, 1e-4), 1.0, 12.0)
    gains[levels < 0.002] = 1.0
    centres = np.arange(len(levels)) * frame + frame / 2
    gain = np.interp(np.arange(len(samples)), centres, gains)
    return np.clip(samples * gain, -1, 1).astype(np.float32)


def build_audio(tsv, folder, clips, condition):
    noisy = condition != "clean"
    rows = list(csv.reader(open(tsv, encoding="utf-8"), delimiter="\t", quoting=csv.QUOTE_NONE))
    rng = random.Random(7)
    seen, chosen = set(), []
    for row in rows:
        if row[0] not in seen and (folder / row[1]).exists():
            seen.add(row[0])
            chosen.append(row)
    chosen = chosen[:clips]
    parts, reference = [], []
    for index, row in enumerate(chosen):
        speech = read_wav(folder / row[1])
        peak = float(np.abs(speech).max())
        if condition == "noisy-even":
            voiced = speech[np.abs(speech) > peak * 0.05]
            parts.append(np.clip(speech * (0.1 / max(1e-5, float(np.sqrt(np.mean(voiced ** 2))))), -1, 1))
        else:
            if condition == "clean" and peak < 0.125:
                print(f"QUIET CLIP peak={peak:.4f} {row[2][:20]}")
            parts.append(speech * min(4.0, 0.5 / max(1e-3, peak)))
        reference.append(row[2])
        gap = 15.0 if index % 6 == 5 else rng.uniform(0.15, 0.8)
        parts.append(np.zeros(int(gap * RATE), np.float32))
    audio = np.concatenate(parts).astype(np.float32)
    generator = np.random.default_rng(7)
    if noisy:
        # Low-passed noise, roughly like room or street sound, 10 dB under speech.
        noise = np.convolve(generator.standard_normal(len(audio)), np.ones(8) / 8, "same").astype(np.float32)
        speech_rms = float(np.sqrt(np.mean(audio[np.abs(audio) > 0.01] ** 2)))
        audio = audio + noise * (speech_rms / 3.16 / float(np.sqrt(np.mean(noise ** 2))))
    else:
        audio = audio + generator.standard_normal(len(audio)).astype(np.float32) * 0.0003
    return audio, "".join(reference)


def rms(samples):
    return float(np.sqrt(np.mean(np.square(samples)))) if len(samples) else 0.0


def quiet_cut(samples):
    frame = int(RATE * 0.3)
    start = max(frame, len(samples) - RATE * 7)
    if len(samples) - start <= frame:
        return len(samples)
    best, quietest = len(samples), float("inf")
    for at in range(start, len(samples) - frame, frame // 3):
        level = rms(samples[at:at + frame])
        if level <= quietest:
            quietest, best = level, at + frame // 2
    return best


def detect(binary, model, samples, settings, work):
    path = work / "vad.wav"
    write_wav(path, samples)
    out = subprocess.run([binary, "-f", str(path), "-vm", model, "-vt", str(settings["threshold"]),
                          "-vspd", "200", "-vsd", "300", "-vmsd", "12", "-vp", str(settings["pad"]), "-np"],
                         capture_output=True, text=True, check=True).stdout
    found = re.findall(r"start = ([\d.]+), end = ([\d.]+)", out)
    return [(float(a) / 100, float(b) / 100) for a, b in found]


def make_plan(speech, length, at_end, cut, longest=WINDOW):
    regions = [r for r in speech if r[1] > r[0]]
    consumed = length
    if not at_end and regions and regions[-1][1] > length - 0.3:
        last = regions[-1]
        if last[0] > 5:
            regions.pop()
            consumed = last[0] - 0.1
        else:
            consumed = cut
            regions = [(a, min(b, cut)) for a, b in regions if a < cut]
    groups = []
    for a, b in regions:
        if groups and a - groups[-1][1] < 5.0 and b - groups[-1][0] <= longest:
            groups[-1] = (groups[-1][0], b)
        else:
            groups.append((a, b))
    return groups, max(consumed, min(length, 1))


def pieces(audio, settings, args, work):
    """Yields (absolute start, samples, speech regions relative to the window, window start)."""
    total = len(audio) / RATE
    if settings.get("agc"):
        audio = level_up(audio)
    position = 0.0
    while total - position > 0.3:
        samples = audio[int(position * RATE):int(min(total, position + WINDOW) * RATE)]
        length = len(samples) / RATE
        at_end = position + WINDOW >= total - 0.5
        cut = quiet_cut(samples) / RATE
        if settings["threshold"] is None:
            consumed = length if at_end else cut
            yield position, samples[:int(consumed * RATE)], None, position
        else:
            speech = detect(args.vad_bin, args.vad_model, samples, settings, work)
            groups, consumed = make_plan(speech, length, at_end, cut, settings.get("longest", WINDOW))
            for a, b in groups:
                piece = samples[int(a * RATE):int(b * RATE)].copy()
                if settings["mask"]:
                    keep = np.zeros(len(piece), bool)
                    for x, y in speech:
                        keep[max(0, int((x - a) * RATE)):max(0, int((y - a) * RATE))] = True
                    piece[~keep] = 0
                if len(piece) >= RATE * 0.2:
                    yield position + a, piece, speech, position
        position += max(consumed, 1.0)


def run_model(jobs, settings, args, work, prefix):
    """Returns the raw segments for every job."""
    if not jobs:
        return []
    command = [args.cli, "-m", args.model, "-l", "ja", "-sns", "-mc", "0", "-ojf",
               "-bs", str(settings.get("beam", 1)), "-bo", "1"]
    for index, job in enumerate(jobs):
        path = work / f"{prefix}{index}.wav"
        write_wav(path, job[1])
        command += ["-f", str(path)]
    subprocess.run(command, check=True, capture_output=True)
    return [json.loads((work / f"{prefix}{index}.wav.json").read_bytes().decode("utf-8", "replace"))["transcription"]
            for index in range(len(jobs))]


def rescue(jobs, outputs, settings, args, work):
    """Redoes, region by region, any piece that produced too little text for its speech."""
    again = 0
    for index, (start, samples, speech, window) in enumerate(jobs):
        end = start + len(samples) / RATE
        inside = [(max(start, window + a), min(end, window + b)) for a, b in speech or []]
        inside = [(a, b) for a, b in inside if b - a > 0.2]
        spoken = sum(b - a for a, b in inside)
        written = sum(len(normalize(x["text"])) for x in outputs[index])
        if len(inside) < 2 or spoken < 4 or written / spoken >= settings["rescue"]:
            continue
        parts = [(a, samples[int((a - start) * RATE):int((b - start) * RATE)]) for a, b in inside]
        redone = run_model(parts, settings, args, work, f"again{index}-")
        merged = []
        for (a, _), segments in zip(parts, redone):
            for segment in segments:
                offsets = segment["offsets"]
                shift = int((a - start) * 1000)
                merged.append(dict(text=segment["text"],
                                   offsets={"from": offsets["from"] + shift, "to": offsets["to"] + shift}))
        if sum(len(normalize(x["text"])) for x in merged) > written:
            outputs[index] = merged
            again += 1
    print(f"rescued {again} pieces")


def transcribe(audio, settings, args, work):
    jobs = list(pieces(audio, settings, args, work))
    outputs = run_model(jobs, settings, args, work, "piece")
    if "rescue" in settings:
        rescue(jobs, outputs, settings, args, work)
    text, dropped, previous, repeats = [], [], None, 0
    for (start, samples, speech, window), segments in zip(jobs, outputs):
        length = len(samples) / RATE
        for segment in segments:
            line = segment["text"].strip()
            a = min(max(0, segment["offsets"]["from"] / 1000), length)
            b = min(max(a, segment["offsets"]["to"] / 1000), length)
            if not line or b - a <= 0.05:
                if line:
                    dropped.append(("zero-length", line))
                continue
            if rms(samples[int(a * RATE):int(b * RATE)]) < 0.003:
                dropped.append(("quiet", line))
                continue
            if speech is not None:
                begin, end = start + a - window, start + b - window
                overlap = sum(max(0, min(end, y) - max(begin, x)) for x, y in speech)
                if overlap / (end - begin) < settings["support"]:
                    dropped.append(("unsupported", line))
                    continue
            repeats = repeats + 1 if line == previous else 0
            previous = line
            if repeats >= 2:
                dropped.append(("repeat", line))
                continue
            text.append(line)
    return "".join(text), dropped, len(jobs)


def normalize(text):
    out = []
    for ch in unicodedata.normalize("NFKC", text).lower():
        if "ァ" <= ch <= "ヶ":
            ch = chr(ord(ch) - 0x60)
        if ch != "ー" and unicodedata.category(ch)[0] in "LN":
            out.append(ch)
    return "".join(out)


def score(reference, heard):
    r, h = normalize(reference), normalize(heard)
    table = np.zeros((len(r) + 1, len(h) + 1), np.int32)
    table[:, 0] = np.arange(len(r) + 1)
    table[0, :] = np.arange(len(h) + 1)
    codes = np.array([ord(c) for c in h], np.int64)
    for i in range(1, len(r) + 1):
        best = np.minimum(table[i - 1, :-1] + (codes != ord(r[i - 1])), table[i - 1, 1:] + 1)
        row = table[i]
        for j in range(1, len(h) + 1):
            row[j] = min(best[j - 1], row[j - 1] + 1)
    i, j = len(r), len(h)
    deletions = insertions = substitutions = 0
    runs, run = [], ""
    while i or j:
        if i and j and table[i, j] == table[i - 1, j - 1] + (r[i - 1] != h[j - 1]):
            substitutions += r[i - 1] != h[j - 1]
            i, j = i - 1, j - 1
        elif i and table[i, j] == table[i - 1, j] + 1:
            deletions += 1
            run = r[i - 1] + run
            i -= 1
            continue
        else:
            insertions += 1
            j -= 1
        if len(run) >= 5:
            runs.append(run)
        run = ""
    if len(run) >= 5:
        runs.append(run)
    n = max(1, len(r))
    return dict(cer=(deletions + insertions + substitutions) / n, deleted=deletions / n,
                inserted=insertions / n, runs=runs[::-1])


def main():
    parser = argparse.ArgumentParser()
    for name in ["cli", "model", "vad_bin", "vad_model", "tsv", "audio", "variant"]:
        parser.add_argument("--" + name.replace("_", "-"), required=True, dest=name)
    parser.add_argument("--clips", type=int, default=30)
    args = parser.parse_args()
    for condition in ["clean", "noisy", "noisy-even"]:
        work = Path("build/eval") / f"{args.variant}-{condition}"
        work.mkdir(parents=True, exist_ok=True)
        audio, reference = build_audio(args.tsv, Path(args.audio), args.clips, condition)
        heard, dropped, calls = transcribe(audio, VARIANTS[args.variant], args, work)
        result = score(reference, heard)
        print(f"RESULT {args.variant} {condition} audio={len(audio) / RATE:.0f}s calls={calls} "
              f"cer={result['cer']:.1%} deleted={result['deleted']:.1%} inserted={result['inserted']:.1%}")
        print("MISSING RUNS", json.dumps(result["runs"][:25], ensure_ascii=False))
        print("FILTERED", json.dumps(dropped[:25], ensure_ascii=False))


if __name__ == "__main__":
    main()
