#!/usr/bin/env python3
"""Build a proofreading page: an exact crop of every symbol beside the wiring read from it.

usage: proof.py NETLIST LAYOUT.json OUT.html
LAYOUT gives the scan ("page", "rotate") and a box in rotated scan pixels for every symbol: a chip unit is
keyed by one of its output pins (U118.11), small parts by name, sheet connections as port:NET,NET.
The page contains the scans, so keep it out of git.
"""
import base64
import html
import io
import json
import re
import sys
from collections import defaultdict
from pathlib import Path

from PIL import Image

from netlist import LIB, Netlist, family

NAMES = {
    '74': dict(zip((1, 2, 3, 4, 5, 6, 13, 12, 11, 10, 9, 8), 'CL D CK S Q /Q CL D CK S Q /Q'.split())),
    '161': dict(zip((1, 2, 3, 4, 5, 6, 7, 9, 10, 11, 12, 13, 14, 15), 'CL CK A B C D EP LOAD ET QD QC QB QA RCO'.split())),
    '85': dict(zip((10, 12, 13, 15, 9, 11, 14, 1, 2, 3, 4, 7, 6, 5), 'A0 A1 A2 A3 B0 B1 B2 B3 A<Bin A=Bin A>Bin A<B A=B A>B'.split())),
    '154': dict(zip([23, 22, 21, 20, 18, 19, *range(1, 12), *range(13, 18)], 'A B C D G2 G1 0 1 2 3 4 5 6 7 8 9 A B C D E F'.split())),
    '279': dict(zip((2, 3, 1, 4, 11, 12, 10, 9, 15, 14, 13), 'S1 S2 R Q S1 S2 R Q S R Q'.split())),
    '374': dict(zip((1, 11, 8, 13, 7, 14, 17, 4, 3, 18, 9, 12, 6, 15, 16, 5, 2, 19), 'OE CK D0 D1 D2 D3 D4 D5 D6 D7 Q0 Q1 Q2 Q3 Q4 Q5 Q6 Q7'.split())),
    '82S123': dict(zip((10, 11, 12, 13, 14, 15, 1, 2, 3, 4, 5, 6, 7, 9), 'A0 A1 A2 A3 A4 CS O0 O1 O2 O3 O4 O5 O6 O7'.split())),
}
CSS = """
:root{color-scheme:light}*{box-sizing:border-box}body{font:15px/1.45 system-ui,sans-serif;margin:0;background:#f4f4f1;color:#1c1c1a}
header,main{max-width:1240px;margin:0 auto;padding:16px 24px}h1{font-size:22px;margin:0 0 6px}h2{font-size:17px;margin:28px 0 10px}p{max-width:72ch}
#bar{position:sticky;top:0;background:#1c1c1a;color:#fff;padding:10px 24px;display:flex;gap:14px;align-items:center;z-index:2;flex-wrap:wrap}
.card{background:#fff;border:1px solid #cfcfc8;border-radius:6px;padding:12px;margin-bottom:12px;display:grid;grid-template-columns:auto minmax(280px,1fr);gap:6px 20px;align-items:start}
.card.ok{border-color:#4b8b5a}.card.bad{border-color:#b4442f}.pic{display:flex;flex-direction:column;gap:8px}.crop{overflow:hidden;border:1px solid #cfcfc8;cursor:zoom-in;padding:0;border-radius:0;max-width:100%}
.top{display:flex;gap:10px;align-items:center;flex-wrap:wrap}.top b{font-size:16px}.top span{color:#65655f}.top div{margin-left:auto}
table{border-collapse:collapse;width:100%;margin-top:8px;font-size:14px}td{padding:3px 8px 3px 0;vertical-align:top;border-top:1px solid #ecece7}
td:nth-child(1){font-variant-numeric:tabular-nums;white-space:nowrap}td:nth-child(3){font-weight:600;overflow-wrap:anywhere}
button,input,textarea{font:inherit}button{border:1px solid #a9a9a1;background:#fff;color:#1c1c1a;border-radius:5px;padding:3px 10px;cursor:pointer}
td button{border:0;padding:0;margin-right:8px;color:#1a5a96;text-decoration:underline;background:none}
.ok .y{background:#4b8b5a;color:#fff}.bad .n{background:#b4442f;color:#fff}input{width:100%;margin-top:10px;padding:6px 8px;border:1px solid #a9a9a1;border-radius:5px;display:none}
.bad input,.q input{display:block}#out{width:100%;height:160px}
#full{display:none;position:fixed;inset:0;background:#fff;z-index:3;overflow:auto}#full.on{display:block}#sheet{position:relative}.mark{position:absolute;border:4px solid #c2361e;pointer-events:none}.mark.from{border-color:#1a5a96}
#close{position:fixed;right:28px;top:14px;z-index:4;display:none;background:#1c1c1a;color:#fff;padding:8px 14px}#full.on~#close{display:block}
@media(max-width:820px){.card{grid-template-columns:minmax(0,1fr)}}
"""
JS = """
const K='proof2:'+document.title,st=JSON.parse(localStorage.getItem(K)||'{}'),cs=[...document.querySelectorAll('.card')],$=i=>document.getElementById(i),Z=1.5;
function draw(){let ok=0,bad=0;const q=c=>c.classList.contains('q');cs.forEach(c=>{const s=st[c.dataset.n]||{};c.classList.toggle('ok',s.v==='ok');c.classList.toggle('bad',s.v==='bad');
 if(!q(c)){ok+=s.v==='ok';bad+=s.v==='bad'}const i=c.querySelector('input');if(document.activeElement!==i)i.value=s.t||''});
 $('n').textContent=`${ok+bad} of ${cs.filter(c=>!q(c)).length} checked, ${bad} wrong`;try{localStorage.setItem(K,JSON.stringify(st))}catch(e){}
 const L=[document.title];cs.forEach(c=>{const s=st[c.dataset.n]||{};if(s.v==='bad'||q(c)&&s.t)L.push(`${c.dataset.n}: ${s.t||'wrong, no detail given'}`)});
 L.push('Correct: '+(cs.filter(c=>(st[c.dataset.n]||{}).v==='ok').map(c=>c.dataset.n).join('; ')||'none'));$('out').value=L.join('\\n')}
cs.forEach(c=>{const g=()=>st[c.dataset.n]=st[c.dataset.n]||{};c.querySelectorAll('.y,.n').forEach(b=>b.onclick=()=>{const v=b.classList.contains('y')?'ok':'bad';g().v=g().v===v?'':v;draw()});
 const i=c.querySelector('input');i.oninput=()=>{g().t=i.value;draw()}});
function show(to,from){$('full').classList.add('on');document.querySelectorAll('.mark').forEach(m=>m.remove());
 [[from,'mark from'],[to,'mark']].forEach(([k,cl])=>{if(!k||!B[k])return;const b=B[k],m=document.createElement('div');m.className=cl;m.style.cssText=`left:${b[0]*Z-6}px;top:${b[1]*Z-6}px;width:${(b[2]-b[0])*Z+12}px;height:${(b[3]-b[1])*Z+12}px`;$('sheet').append(m)});
 const b=B[to],f=$('full');f.scrollTo((b[0]+b[2])/2*Z-f.clientWidth/2,(b[1]+b[3])/2*Z-f.clientHeight/2);$('close').focus()}
document.addEventListener('click',e=>{const t=e.target.closest('[data-to]');if(t)show(t.dataset.to,t.dataset.from)});
const hide=()=>$('full').classList.remove('on');$('close').onclick=hide;document.addEventListener('keydown',e=>{if(e.key==='Escape')hide()});
$('copy').onclick=async e=>{try{await navigator.clipboard.writeText($('out').value)}catch(x){$('out').select();document.execCommand('copy')}e.target.textContent='Copied';setTimeout(()=>e.target.textContent='Copy results',1500)};
draw();
"""


def main(net, layout, out):
    n, lay = Netlist(net), json.loads(Path(layout).read_text(encoding='utf-8'))
    n.check()
    e, box, used, missing = html.escape, lay['boxes'], set(), []
    text = Path(net).read_text(encoding='utf-8').splitlines()
    sheet = Image.open(Path(layout).parent / lay['page']).convert('L').rotate(lay['rotate'], expand=True)
    W, H = sheet.size
    b = io.BytesIO()
    sheet.convert('1', dither=0).save(b, 'PNG', optimize=True)
    img = base64.b64encode(b.getvalue()).decode()

    where, sym, ends = {}, {}, defaultdict(list)     # where: end of a wire -> box key;  sym: box key -> pins
    for ref, (t, pins) in n.chips.items():
        for u in LIB[family(t)]['units']:
            ps = [p for p in pins if p in u['in'] + u['out']]
            if not ps:
                continue
            k = next((f'{ref}.{p}' for p in u['out'] if f'{ref}.{p}' in box), None)
            if not k:
                missing.append(f'{ref} {u["out"]}')
                continue
            sym[k] = ps
            for p in ps:
                where[f'{ref}.{p}'] = k
                ends[pins[p]].append(f'{ref}.{p}')
    small = {name: k for k in box if not re.match(r'(port|label):|U\d|CR\d', k) for name in k.split(',')}
    for f in n.two:
        if f[1] not in small:
            missing.append(f[1])
        for w in f[3:5]:
            ends[w].append(f[1])
            where[f[1]] = small.get(f[1])
    ports = {w: k for k in box if k.startswith('port:') for w in k[5:].split(',')}
    pdef = {l.split()[1]: l.split()[2:4] for l in text if l.startswith('port ')}
    for w, (_, to) in pdef.items():
        if w not in ports:
            missing.append('port ' + w)
        ends[w].append('sheet ' + to)
        where['sheet ' + to, w] = ports.get(w)
    if missing:
        sys.exit('no box for: ' + ', '.join(missing))

    def crop(k, m=12):
        used.add(k)
        x0, y0, x1, y1 = box[k]
        x0, y0, x1, y1 = max(0, x0 - m), max(0, y0 - m), min(W, x1 + m), min(H, y1 + m)
        z = min(2.5, 560 / (x1 - x0))
        return (f'<button class="crop s" data-to="{e(k)}" aria-label="Show {e(k)} on the full sheet" style="width:{(x1 - x0) * z:.0f}px;height:{(y1 - y0) * z:.0f}px;'
                f'background-size:{W * z:.1f}px;background-position:{-x0 * z:.1f}px {-y0 * z:.1f}px"></button>')

    def links(w, me, k):
        if w in ('GND', 'VCC', 'nc'):
            return ''
        o = []
        for x in ends[w]:
            if x != me:
                t = where.get(x) or where.get((x, w))
                o.append(f'<button data-to="{e(t)}" data-from="{e(k)}">{e(x)}</button>')
        return ' '.join(o)

    def card(k, name, kind, rows):
        return (f'<div class="card" data-n="{e(name)}"><div class="pic">{crop(k)}</div><div><div class="top"><b>{e(name)}</b><span>{e(kind)}</span><div>'
                f'<button class="y">Correct</button> <button class="n">Wrong</button></div></div><table>{rows}</table>'
                f'<input aria-label="What is wrong with {e(name)}" placeholder="What does the drawing show? For example: pin 5 goes to U87.4"></div></div>')

    page, done = [], set()
    for l in text:
        m = re.match(r'# --- (.*?) ---', l)
        f = l.split('#')[0].split()
        if m:
            page.append(f'<h2>{e(m.group(1))}</h2>')
        elif f and f[0] == 'chip':
            t, pins = n.chips[f[1]]
            names = NAMES.get(family(t), {})
            for k, ps in sym.items():
                if k.split('.')[0] != f[1]:
                    continue
                rows = ''.join(f'<tr><td>pin {p}</td><td>{e(names.get(p, ""))}</td><td>{"not connected" if pins[p] == "nc" else e(pins[p])}</td><td>{links(pins[p], f"{f[1]}.{p}", k)}</td></tr>' for p in ps)
                whole = sum(q.split('.')[0] == f[1] for q in sym) == 1
                page.append(card(k, f[1] if whole else f'{f[1]} pins {", ".join(map(str, sorted(ps)))}', t, rows))
        elif f and f[0] in ('r', 'c', 'jumper') and small[f[1]] not in done:
            k = small[f[1]]
            done.add(k)
            rows = ''.join(f'<tr><td>{e(g[1])}</td><td>{e(g[2])}</td><td>{e(g[3])} to {e(g[4])}</td><td>{links(g[4] if g[3] in ("VCC", "GND") else g[3], g[1], k)}</td></tr>' for g in n.two if small[g[1]] == k)
            page.append(card(k, k.replace(',', ', '), '', rows))
    page.append('<h2>Connections to other sheets</h2>')
    for k in box:
        if k.startswith('port:'):
            rows = ''.join(f'<tr><td>{"in" if pdef[w][0] == "in" else "out"}</td><td>{e(pdef[w][1])}</td><td>{e(w)}</td><td>{links(w, "sheet " + pdef[w][1], k)}</td></tr>' for w in k[5:].split(','))
            page.append(card(k, 'Connections ' + k[5:].replace(',', ', '), '', rows))
    qs = ''.join(f'<div class="card q" data-n="Question {i + 1}"><div class="pic">{"".join(crop(k) for k in ks)}</div><div><b>{i + 1}.</b> {e(q)}<input aria-label="Answer {i + 1}" placeholder="Your answer"></div></div>'
                 for i, (q, ks) in enumerate(zip(n.questions, lay['questions'], strict=True)))
    if set(box) - used:
        sys.exit(f'boxes never shown: {set(box) - used}')
    Path(out).write_text(f'''<!DOCTYPE html><html lang="en"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"><title>{e(lay["title"])}</title>
<style>{CSS}.s{{background-image:url(data:image/png;base64,{img});background-repeat:no-repeat}}#sheet{{width:{W * 1.5:.0f}px;height:{H * 1.5:.0f}px;background-size:{W * 1.5:.0f}px}}</style></head><body>
<div id="bar"><span id="n"></span><button id="copy">Copy results</button></div>
<header><h1>{e(lay["title"])}</h1><p>Every card shows one symbol cut from the scan and what I read from it: pin, function, wire name, and what else is on that wire. Click a crop to see the symbol on the full sheet. Click a connection such as U87.4 to see both ends there: blue is where you came from, red is where the wire should go. A name ending in _n is active low.</p>
<p>Mark each card, then press Copy results and paste the text into our chat. Your marks are saved in this browser.</p></header>
<main><h2>Questions the scan did not settle</h2>{qs}{"".join(page)}<h2>Results to paste into the chat</h2><textarea id="out" readonly aria-label="Results"></textarea></main>
<div id="full"><div id="sheet" class="s"></div></div><button id="close">Back to the cards</button><script>const B={json.dumps(box)};{JS}</script></body></html>''', encoding='utf-8')
    print(out, Path(out).stat().st_size // 1024, 'KB,', sum('class="card"' in x for x in page), 'cards,', len(n.questions), 'questions')


main(*sys.argv[1:4])
