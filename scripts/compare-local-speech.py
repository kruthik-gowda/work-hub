#!/usr/bin/env python3
"""Compare private machine hypotheses; never label model agreement as accuracy."""
import argparse
import hashlib
import html
import importlib.util
import json
import os
from pathlib import Path

spec = importlib.util.spec_from_file_location('speech_review', Path(__file__).with_name('review-local-speech.py'))
review = importlib.util.module_from_spec(spec)
spec.loader.exec_module(review)

def main():
    p = argparse.ArgumentParser()
    for name in ('before', 'after', 'reference', 'audio', 'output'):
        p.add_argument('--'+name, type=Path, required=True)
    p.add_argument('--shared-model', action='store_true', help='The updated path and standalone comparison use the same weights; agreement is integration parity only')
    a = p.parse_args()
    roots = [a.before, a.after, a.reference]
    metrics = [json.loads((r/'metrics.json').read_text()) for r in roots]
    assert len({x['audioSHA256'] for x in metrics}) == 1
    assert a.audio.is_file() and not a.audio.is_symlink() and a.audio.stat().st_uid == os.getuid() and a.audio.stat().st_mode & 0o077 == 0
    assert hashlib.sha256(a.audio.read_bytes()).hexdigest() == metrics[0]['audioSHA256']
    windows = [json.loads((r/'windows.json').read_text()) for r in roots]
    assert all(len(r) == 22 for r in windows)
    totals = [[0,0],[0,0]]
    details = []
    for old,new,ref in zip(*windows):
        assert old['number'] == new['number'] == ref['number']
        assert old['ownedStart'] == new['ownedStart'] == ref['ownedStart'] and old['end'] == new['end'] == ref['end']
        expected = review.words(ref.get('text') or '')
        differences = []
        for i,candidate in enumerate((old,new)):
            actual = review.words(candidate.get('text') or '')
            edits = review.distance(expected,actual); denominator = max(len(expected),len(actual),1)
            totals[i][0] += edits; totals[i][1] += denominator
            differences.append(edits/denominator)
        details.append({'number':old['number'],'start':old['ownedStart'],'end':old['end'], 'beforeDisagreement':differences[0], 'afterDisagreement':differences[1]})
    result = {'audioSHA256':metrics[0]['audioSHA256'],'audioSeconds':600,'referenceIsHumanVerified':False,
              'metric':'Unicode-normalized lexical disagreement with a standalone local MLX hypothesis; NOT WER or verified accuracy',
              'updatedAndReferenceShareModel':a.shared_model,
              'beforeDisagreement':totals[0][0]/totals[0][1], 'afterDisagreement':totals[1][0]/totals[1][1],
              'before':metrics[0], 'after':metrics[1], 'standalone':metrics[2], 'windows':details}
    a.output.mkdir(parents=True,mode=0o700,exist_ok=False)
    review.private_write(a.output/'comparison-metrics.json',json.dumps(result,indent=2))
    cards = []
    for old,new,ref,row in zip(*windows,details):
        def box(label,text): return '<article><h3>'+html.escape(label)+'</h3><p>'+html.escape(text or '[No retained text; silence is not established]')+'</p></article>'
        cards.append('<details><summary>Section '+str(row['number'])+' · '+str(int(row['start']))+'–'+str(int(row['end']))+' seconds</summary><audio controls preload="none" src="'+html.escape(a.audio.as_uri())+'#t='+str(row['start'])+','+str(row['end'])+'"></audio><div class="grid">'+box('Original Work Hub',old.get('text'))+box('Updated Work Hub',new.get('text'))+box('Standalone MLX hypothesis — unverified',ref.get('text'))+'</div></details>')
    summary = a.after/'english-summary.md'
    summary_html = '<details><summary>English summary — machine generated, review required</summary><p>'+html.escape(summary.read_text())+'</p></details>' if summary.is_file() else ''
    caveat = ' The updated recognizer and standalone comparison use the same model weights. Their agreement checks integration parity, not independent accuracy.' if a.shared_model else ''
    page = '<!doctype html><html lang="en"><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"><meta http-equiv="Content-Security-Policy" content="default-src \'none\'; style-src \'unsafe-inline\'; media-src file:; connect-src \'none\'; base-uri \'none\'; form-action \'none\'"><title>Work Hub · Local speech results</title><style>:root{font-family:-apple-system,BlinkMacSystemFont,system-ui,sans-serif;color-scheme:light dark}body{max-width:1200px;margin:40px auto;padding:0 24px;line-height:1.6;background:light-dark(#f5f5f7,#171719);color:light-dark(#202124,#f5f5f7)}h1{line-height:1.2}details{margin:16px 0;border:1px solid #8885;border-radius:10px;padding:16px;background:light-dark(white,#252529)}summary{cursor:pointer;font-weight:600}.grid{display:grid;grid-template-columns:1fr 1fr 1fr;gap:16px}p{white-space:pre-wrap}audio{width:100%}.notice{border-left:3px solid #1477df;padding-left:16px}@media(max-width:900px){.grid{grid-template-columns:1fr}}</style><h1>Local English/Hindi transcription comparison</h1><p>All three runs used the same saved ten-minute recording. Nothing was uploaded. Listening starts only when you choose Play.</p><p class="notice">The comparison transcript is another machine hypothesis, not ground truth. Agreement does not prove correctness; different spellings, scripts and transliterations can inflate disagreement.'+caveat+' No human reference or verified word-accuracy score is claimed. No tasks or source changes were made.</p><p>Lexical disagreement with the standalone run: original '+str(round(result['beforeDisagreement']*100,1))+'%; updated '+str(round(result['afterDisagreement']*100,1))+'%.</p>'+summary_html+''.join(cards)+'</html>'
    review.private_write(a.output/'comparison.html',page)
    print(json.dumps({k:result[k] for k in ('audioSeconds','referenceIsHumanVerified','beforeDisagreement','afterDisagreement')},indent=2))

if __name__ == '__main__': main()
