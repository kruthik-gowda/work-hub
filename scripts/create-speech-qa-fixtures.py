#!/usr/bin/env python3
"""Generate invented local speech files, never microphone audio or playback.

Uses already installed macOS voices. Does not download voices or models.
The manifest is for WorkHub --workbench-whisper-evaluate only.
"""
import argparse
import hashlib
import json
from pathlib import Path
import subprocess
import wave


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("output", type=Path)
    root = parser.parse_args().output.expanduser().resolve()
    if root.exists() and any(root.iterdir()):
        raise SystemExit("Choose a fresh empty QA directory; existing files are preserved.")
    root.mkdir(parents=True, exist_ok=True, mode=0o700)
    root.chmod(0o700)
    parts = {
        "english": ("Samantha (English (US))", "Please review the deployment. Maya will check the failing tests tomorrow. Do not merge today. We still need an owner for the rollback."),
        "hindi": ("Lekha (Hindi (India))", "कल काम पूरा करेंगे। आज रिलीज़ नहीं करेंगे। पहले जाँच करेंगे। इस काम का मालिक अभी तय नहीं है।"),
        "mix-en": ("Rishi (English (India))", "Please review the deployment. Maya will check the failing tests tomorrow."),
        "mix-hi": ("Lekha (Hindi (India))", "कल काम पूरा करेंगे। आज रिलीज़ नहीं करेंगे। इस काम का मालिक अभी तय नहीं है।"),
        "mix-end": ("Samantha (English (US))", "Do not merge today. The rollback owner is not decided."),
    }
    for name, (voice, text) in parts.items():
        target = root / (name + "-part.wav")
        if target.exists():
            raise SystemExit("Choose a fresh QA directory; existing fixtures are preserved.")
        subprocess.run(["say", "-v", voice, "-r", "165", "-o", str(target), "--file-format=WAVE", "--data-format=LEI16@16000", text], check=True, capture_output=True)
        target.chmod(0o600)

    def join(name, items):
        target = root / name
        with wave.open(str(target), "wb") as out:
            out.setnchannels(1)
            out.setsampwidth(2)
            out.setframerate(16000)
            for item in items:
                if isinstance(item, int):
                    out.writeframes(b"\0\0" * 16000 * item)
                else:
                    with wave.open(str(root / (item + "-part.wav")), "rb") as src:
                        assert (src.getnchannels(), src.getsampwidth(), src.getframerate()) == (1, 2, 16000)
                        out.writeframes(src.readframes(src.getnframes()))
        target.chmod(0o600)

    join("english.wav", ["english", 1])
    join("hindi.wav", ["hindi", 1])
    join("mixed.wav", ["mix-en", 1, "mix-hi", 1, "mix-end", 1])
    join("boundary.wav", [23, "mix-en", 1, "mix-hi", 1, "mix-end", 1])
    join("silence.wav", [10])
    reference = " ".join(parts[key][1] for key in ("mix-en", "mix-hi", "mix-end"))
    concepts = [["review", "रिव्यू"], ["deployment", "डिप्लॉयमेंट", "डिप्लोयमेंट"], ["Maya", "माया"], ["tomorrow", "कल"], ["नहीं"], ["मालिक"], ["not decided", "तय नहीं"]]

    def sample(id_, file, language, text, required, silence=False):
        return dict(id=id_, file=file, language=language, reference=text, required=required, silence=silence)

    cases = [
        sample("english-negative-owner", "english.wav", "english", parts["english"][1], [["review"], ["deployment"], ["Maya"], ["tomorrow"], ["do not merge today"], ["need an owner"]]),
        sample("hindi-negative-owner", "hindi.wav", "hindi", parts["hindi"][1], [["कल"], ["काम"], ["आज"], ["नहीं"], ["मालिक"], ["तय नहीं"]]),
        sample("mixed-automatic", "mixed.wav", "automatic", reference, concepts),
        sample("mixed-hindi", "mixed.wav", "hindi", reference, concepts),
        sample("boundary-hindi", "boundary.wav", "hindi", reference, concepts),
        sample("digital-silence", "silence.wav", "automatic", "", [], silence=True),
        sample("english-mixed-preference", "english.wav", "englishHindi", parts["english"][1], [["review"], ["deployment"], ["Maya"], ["tomorrow"], ["do not merge today"], ["need an owner"]]),
        sample("mixed-preference", "mixed.wav", "englishHindi", reference, concepts),
        sample("boundary-preference", "boundary.wav", "englishHindi", reference, concepts),
    ]
    manifest = root / "manifest.json"
    manifest.write_text(json.dumps(dict(synthetic=True, cases=cases), ensure_ascii=False, indent=2))
    manifest.chmod(0o600)
    for name in ("english.wav", "hindi.wav", "mixed.wav", "boundary.wav", "silence.wav"):
        path = root / name
        with wave.open(str(path), "rb") as audio:
            duration = audio.getnframes() / audio.getframerate()
        print(name, round(duration, 3), "seconds", hashlib.sha256(path.read_bytes()).hexdigest())
    print("Synthetic local fixtures only; no microphone, playback or download.")


if __name__ == "__main__":
    main()
