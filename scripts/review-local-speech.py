#!/usr/bin/env python3
"""Private, offline ASR comparison. No network, playback or transcript stdout."""
import argparse
import hashlib
import html
import json
import os
from pathlib import Path
import re
import unicodedata

def private_write(path, text):
    fd = os.open(path, os.O_WRONLY | os.O_CREAT | os.O_EXCL, 0o600)
    with os.fdopen(fd, 'w') as f:
        f.write(text)

def words(text):
    text = unicodedata.normalize('NFKC', text).casefold()
    return ''.join(c if unicodedata.category(c)[0] in 'LNM' else ' ' for c in text).split()

def distance(expected, actual):
    row = list(range(len(actual) + 1))
    for i, word in enumerate(expected):
        new = [i + 1]
        for j, other in enumerate(actual):
            new.append(min(row[j + 1] + 1, new[j] + 1, row[j] + (word != other)))
        row = new
    return row[-1]

def main():
    p = argparse.ArgumentParser()
    p.add_argument('--audio', required=True, type=Path)
    p.add_argument('--evaluations', required=True, type=Path)
    p.add_argument('--output', required=True, type=Path)
    p.add_argument('--reference', type=Path)
    a = p.parse_args()
    with a.audio.open('rb') as f:
        sha = hashlib.file_digest(f, 'sha256').hexdigest()
    profiles = [('Compact · current mixed mode', '20261118-current-mixed'),
                ('Larger · automatic', '20261118-full-automatic'),
                ('Larger · current mixed mode', '20261118-full-mixed'),
                ('Compact · automatic', '20261118-automatic')]
    runs = []
    for label, name in profiles:
        root = a.evaluations / name
        metrics = json.loads((root / 'metrics.json').read_text())
        assert metrics['audioSHA256'] == sha
        windows = json.loads((root / 'windows.json').read_text())
        runs.append({'label': label, 'name': name, 'metrics': metrics, 'windows': windows})
    if a.reference:
        ref = json.loads(a.reference.read_text())
        assert ref['audioSHA256'] == sha and ref['humanReviewed'] is True
        seen = set()
        rows = []
        for row in ref['windows']:
            n = row['number']
            assert isinstance(n, int) and 1 <= n <= 22 and n not in seen
            seen.add(n)
            expected_window = runs[0]['windows'][n - 1]
            assert row.get('start') == expected_window['ownedStart'] and row.get('end') == expected_window['end'], 'Reference must match the owned clip interval'
            if row.get('reviewed') and row.get('text', '').strip():
                assert len(row['text']) <= 16000
                rows.append(row)
        assert rows, 'No independently checked text reference was supplied'
        result = {'audioSHA256': sha, 'reviewedWindows': [r['number'] for r in rows], 'scores': []}
        for run in runs:
            edits = total = 0
            for row in rows:
                expected = words(row['text'])
                actual = words(run['windows'][row['number'] - 1].get('text') or '')
                edits += distance(expected, actual)
                total += len(expected)
            result['scores'].append({'profile': run['name'], 'referenceWords': total, 'wordEdits': edits, 'WER': edits / total if total else None})
        private_write(a.output / 'reviewed-scores.json', json.dumps(result, indent=2))
        print(json.dumps(result, indent=2))
        return
    a.output.mkdir(parents=True, mode=0o700, exist_ok=False)
    # Only this embedded payload contains meeting wording. It remains hidden
    # until the user starts review; automation must not inspect after handoff.
    payload = json.dumps({'sha': sha, 'audio': a.audio.as_uri(), 'runs': runs,
                          'savePath': str(a.output), 'selected': [1, 11, 17, 18]}, ensure_ascii=False).replace('<', '\\u003c')
    script = r'''
const DATA = JSON.parse(document.getElementById('payload').textContent);
const player = document.getElementById('audio');
let stopAt = 600;
player.ontimeupdate = () => {if(player.currentTime >= stopAt) player.pause();};
const time = n => `${String(Math.floor(n/60)).padStart(2,'0')}:${String(Math.floor(n%60)).padStart(2,'0')}`;
document.getElementById('start').onclick = () => {
  document.getElementById('intro').hidden = true;
  document.getElementById('review').hidden = false;
  player.src = DATA.audio;
  for (const number of DATA.selected) {
    const row = DATA.runs[0].windows[number-1];
    const section = document.createElement('section'); section.dataset.number = number;
    section.dataset.start=row.ownedStart;section.dataset.end=row.end;
    const h = document.createElement('h2'); h.textContent = `${time(row.ownedStart)}–${time(row.end)}`; section.append(h);
    const listen = document.createElement('button'); listen.textContent = 'Listen to this section';
    listen.onclick = () => {stopAt=row.end;player.currentTime=row.ownedStart;player.play();}; section.append(listen);
    const grid = document.createElement('div');grid.className='grid';
    DATA.runs.forEach((run,index) => {
      const item=document.createElement(index<2?'article':'details');
      const title=document.createElement(index<2?'h3':'summary');title.textContent=run.label;item.append(title);
      const text=document.createElement('p');text.textContent=run.windows[number-1].text || '[No retained text — do not assume silence]';item.append(text);
      const use=document.createElement('button');use.textContent='Use as draft reference';
      use.onclick=()=>{section.querySelector('textarea').value=run.windows[number-1].text || ''; section.querySelector('input').checked=false;};item.append(use);grid.append(item);
    });section.append(grid);
    const label=document.createElement('label');label.textContent='Correct the reference to what you actually hear. Leave unclear words unjudged; do not guess.';section.append(label);
    const editor=document.createElement('textarea');editor.rows=5;editor.setAttribute('aria-label',`Checked reference for window ${number}`);section.append(editor);
    const checkLabel=document.createElement('label');checkLabel.className='check';
    const check=document.createElement('input');check.type='checkbox';checkLabel.append(check,document.createTextNode(' I listened and checked this wording against the audio.'));section.append(checkLabel);
    document.getElementById('sections').append(section);
  }
};
document.getElementById('save').onclick=async()=>{
  const rows=[...document.querySelectorAll('section')].map(x=>({number:Number(x.dataset.number),start:Number(x.dataset.start),end:Number(x.dataset.end),text:x.querySelector('textarea').value,reviewed:x.querySelector('input').checked})).filter(x=>x.reviewed&&x.text.trim());
  if(!rows.length){document.getElementById('status').textContent='Check at least one section against the audio before saving.';return;}
  if(!window.showSaveFilePicker){document.getElementById('status').textContent='Open this file in Chrome to save a local reference.';return;}
  try {
    const handle=await window.showSaveFilePicker({suggestedName:'reviewed-reference.json',types:[{description:'Private reviewed speech reference',accept:{'application/json':['.json']}}]});
    const file=await handle.createWritable();await file.write(JSON.stringify({audioSHA256:DATA.sha,humanReviewed:true,windows:rows},null,2));await file.close();
    document.getElementById('status').textContent='Reference saved locally. Tell me when done; do not paste meeting text in chat.';
  } catch(e) {document.getElementById('status').textContent='Save was canceled or unavailable. The edits remain in this tab.';}
};
'''
    digest = __import__('base64').b64encode(hashlib.sha256(script.encode()).digest()).decode()
    page = '''<!doctype html><html lang="en"><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1">
<meta http-equiv="Content-Security-Policy" content="default-src 'none'; style-src 'unsafe-inline'; script-src 'sha256-SCRIPTHASH'; media-src file:; connect-src 'none'; base-uri 'none'; form-action 'none'">
<title>Work Hub · Private speech review</title><style>
:root{color-scheme:light dark;font-family:-apple-system,BlinkMacSystemFont,system-ui,sans-serif}body{max-width:1100px;margin:40px auto;padding:0 24px;line-height:1.6;background:light-dark(#f5f5f7,#151517);color:light-dark(#202124,#f5f5f7)}h1{font-size:30px;line-height:1.2}h2{margin-bottom:12px}h3,summary{font-size:16px;font-weight:600}p{white-space:pre-wrap}button{font:inherit;border:1px solid #8886;border-radius:8px;padding:8px 14px;cursor:pointer;background:light-dark(white,#303035);color:inherit}button.primary{background:#0866cf;color:white;border:0}section{border-top:1px solid #8885;margin-top:32px;padding-top:20px}.grid{display:grid;grid-template-columns:1fr 1fr;gap:16px;margin-top:16px}article,details{background:light-dark(white,#232327);border:1px solid #8884;border-radius:10px;padding:16px}textarea{box-sizing:border-box;width:100%;font:inherit;line-height:1.5;padding:12px;border-radius:8px;margin-top:8px;background:light-dark(white,#232327);color:inherit}audio{width:100%}.notice{border-left:3px solid #1477df;padding-left:16px}.check{display:block;margin-top:10px}.path{overflow-wrap:anywhere;font-family:ui-monospace,monospace}footer{position:sticky;bottom:0;background:light-dark(#f5f5f7,#151517);padding:16px 0;border-top:1px solid #8884}@media(max-width:740px){.grid{grid-template-columns:1fr}}[hidden]{display:none!important}</style>
<div id="intro"><h1>Private English/Hindi speech review</h1><p>This page and the audio stay on your Mac. There are no requests to a server, analytics or cloud models. Playback starts only when you choose it.</p><p>Review four short sections: listen, compare Compact with Larger, and correct a reference only where you can hear the wording. Model confidence and script counts are not correctness scores. No tasks or connections will change.</p><button id="start" class="primary">Start private local review</button></div>
<main id="review" hidden><h1>Check what was actually spoken</h1><p class="notice">The transcripts are unverified alternatives. A blank result does not prove silence. Use a candidate as a draft, correct it from the audio, then check the confirmation. Save only the sections you can judge.</p><audio id="audio" controls preload="none"></audio><div id="sections"></div><footer><p>Save as <strong>reviewed-reference.json</strong> in this private folder. In the Save dialog, use ⌘⇧G and paste:</p><p class="path">SAVEPATH</p><button id="save" class="primary">Save checked reference…</button><p id="status" role="status"></p></footer></main>
<script type="application/json" id="payload">PAYLOAD</script><script>SCRIPT</script></html>'''
    page = page.replace('SCRIPTHASH', digest).replace('SAVEPATH', html.escape(str(a.output))).replace('SCRIPT', script).replace('PAYLOAD', payload)
    private_write(a.output / 'review.html', page)
    private_write(a.output / 'comparison-metrics.json', json.dumps([{'profile':r['name'], **r['metrics']} for r in runs], indent=2))
    print('Private local comparison prepared. No meeting text was printed or uploaded.')

if __name__ == '__main__':
    main()
