#!/usr/bin/env python3
"""Independent MLX reference hypothesis, never a human accuracy reference.

Run only in the explicit .build/mlx-speech-reference environment with already
downloaded public weights. No model lookup/download or IP connection is allowed.
"""
import argparse
import hashlib
import json
import os
from pathlib import Path
import socket
import struct
import time

for name in ('HF_HUB_OFFLINE', 'HF_HUB_DISABLE_TELEMETRY', 'HF_HUB_DISABLE_IMPLICIT_TOKEN', 'DO_NOT_TRACK'):
    os.environ[name] = '1'
os.environ['TOKENIZERS_PARALLELISM'] = 'false'

_connect = socket.socket.connect
def local_only(self, address):
    if self.family == socket.AF_UNIX:
        return _connect(self, address)
    raise RuntimeError('IP networking is disabled during local recording evaluation')
socket.socket.connect = local_only

def private_write(path, value):
    fd = os.open(path, os.O_WRONLY | os.O_CREAT | os.O_EXCL, 0o600)
    with os.fdopen(fd, 'w') as f:
        f.write(value)

def main():
    p = argparse.ArgumentParser()
    p.add_argument('--model', type=Path, required=True)
    p.add_argument('--audio', type=Path, required=True)
    p.add_argument('--output', type=Path, required=True)
    p.add_argument('--language', choices=['automatic', 'hi', 'en'], default='automatic')
    p.add_argument('--windowed', action='store_true', help='Detect language afresh per 30-second window, with 2-second overlap and midpoint ownership')
    a = p.parse_args()
    assert a.model.is_dir() and (a.model/'config.json').is_file() and (a.model/'weights.npz').is_file()
    assert a.audio.is_file() and not a.audio.is_symlink() and a.audio.stat().st_uid == os.getuid()
    assert a.audio.stat().st_mode & 0o077 == 0 and a.audio.stat().st_size <= 38_400_056
    raw = a.audio.read_bytes()
    assert raw[:4] == b'RIFF' and raw[48:52] == b'data' and struct.unpack_from('<HHIIHH', raw, 20) == (3,1,16000,64000,4,32)
    frames = struct.unpack_from('<I', raw, 44)[0]
    assert 0 < frames <= 9_600_000 and len(raw) == 56 + frames * 4
    a.output.mkdir(parents=True, mode=0o700, exist_ok=False)
    import numpy as np
    import mlx_whisper
    audio = np.frombuffer(raw, dtype='<f4', offset=56).copy()
    assert np.isfinite(audio).all()
    started = time.monotonic()
    def recognize(samples):
        return mlx_whisper.transcribe(samples, path_or_hf_repo=str(a.model.resolve()), language=None if a.language == 'automatic' else a.language,
                                      task='transcribe', temperature=0.0, word_timestamps=True, condition_on_previous_text=True, verbose=None)
    languages = {}
    if a.windowed:
        output = []; owned = 0; windows = []
        for index, first in enumerate(range(0, frames, 28 * 16000)):
            end = min(frames, first + 30 * 16000)
            if end <= owned: break
            result = recognize(audio[first:end])
            code = result.get('language','unknown'); languages[code] = languages.get(code,0) + 1
            selected = []
            for segment in result['segments']:
                for word in segment.get('words', []):
                    begin = first/16000 + float(word['start']); finish = first/16000 + float(word['end'])
                    if owned/16000 <= (begin+finish)/2 < end/16000 and finish <= end/16000 + 0.5:
                        selected.append({'start':begin,'end':finish,'text':word['word'],'probability':float(word['probability'])})
            wording = ''.join(w['text'] for w in selected).strip()
            windows.append({'number':index+1,'start':first/16000,'ownedStart':owned/16000,'end':end/16000,'text':wording,'language':code})
            output.extend(selected);owned = end
            print('Local reference window completed:',index+1,flush=True)
        private_write(a.output/'windows.json',json.dumps(windows,ensure_ascii=False,indent=2))
        result = {'text':' '.join(w['text'] for w in windows),'language':'per-window','segments':[{'start':w['start'],'end':w['end'],'text':w['text']} for w in windows]}
    else:
        result = recognize(audio)
    # Retain only normal serializable ASR fields, in owner-only local files.
    segments = [{'start':float(s['start']), 'end':float(s['end']), 'text':s['text'],
                 'avg_logprob':float(s.get('avg_logprob',0)), 'no_speech_prob':float(s.get('no_speech_prob',0))} for s in result['segments']]
    text = result['text']
    metrics = {'audioSHA256':hashlib.sha256(raw).hexdigest(), 'audioSeconds':frames/16000,
               'engine':'mlx-whisper 0.4.3', 'model':'MLX Large v3, pinned local FP16 weights', 'requestedLanguage':a.language,
               'detectedLanguage':result.get('language'), 'processingSeconds':time.monotonic()-started,
               'segments':len(segments), 'characters':len(text), 'hindiLetters':sum(c.isalpha() and '\u0900'<=c<='\u097f' for c in text),
               'humanReference':False, 'temperature':0, 'conditionOnPreviousText':True, 'networking':'IP blocked', 'task':'transcribe'}
    metrics['windowed'] = a.windowed
    metrics['detectedLanguages'] = languages
    private_write(a.output/'segments.json',json.dumps(segments,ensure_ascii=False,indent=2))
    private_write(a.output/'transcript.txt',text)
    private_write(a.output/'metrics.json',json.dumps(metrics,indent=2))
    print(json.dumps(metrics,indent=2))

if __name__ == '__main__':
    try:
        main()
    except Exception as error:
        print('Local reference evaluation failed:',type(error).__name__, 'No cloud fallback was used.')
        raise SystemExit(2)
