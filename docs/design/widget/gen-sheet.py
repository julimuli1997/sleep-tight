#!/usr/bin/env python3
"""Sleep-Tight widget design sheet — the geometry source of truth for docs/DESIGN-widget.md.

Run me from this directory: `python3 gen-sheet.py` writes `sheet.html`. Every tile and every
annotation callout reads the one model in this file, so a token cannot drift from its picture.

Type is drawn in SF Pro Rounded — the font SwiftUI draws for `design: .rounded`. It is an OS font
and is deliberately not vendored here: the `@font-face` asks for `SFNSRounded.ttf` (copy it in if you
want an exact sheet), then the local family, and the stack falls back to `ui-rounded` (Safari, which
resolves it to SF Pro Rounded) then the system UI font. The committed PNGs in this directory were
captured with the real font, so they are the authoritative visual (a fallback differs by under 4 %
in text width). The crescent and the four glyph masks are `moon.fill`, `moon`,
`moon.stars.fill` and `waveform`, extracted at 512 px by `glyphs.swift`.

Built against docs/PLAN.md §W2.2 (ten states), §W4.4 (fixed glyphs, monochrome accessory),
§W4.5 (privacy) and §W4.6 (labels). 1 CSS px == 1 pt.
"""
import base64, os

HERE = os.path.dirname(os.path.abspath(__file__))

def b64(p):
    return base64.b64encode(open(os.path.join(HERE, p), 'rb').read()).decode()

G = {k: b64(v) for k, v in dict(
    moon_fill='g-moon-fill.png', moon='g-moon.png',
    moon_stars='g-moon-stars-fill.png', waveform='g-waveform.png').items()}

# ─── palette: Views/Theme.swift, verbatim ────────────────────────────────────
C = dict(violet='#8B6FFA', cream='#FFFAEC', gold='#F2D398',
         indigoDark='#A08CFF', coral='#F27A6D',
         night0='#0B0D26', night1='#17143E', night2='#301E63',
         moon0='#FFFEF9', moon1='#FFFAEC', moon2='#F2D398',
         live0='#FFECD9', live1='#FFC0A9', live2='#F27A6D',
         armed0='#FFF6E0', armed1='#F2D398')

def rgba(h, a):
    h = h.lstrip('#')
    return f'rgba({int(h[0:2],16)},{int(h[2:4],16)},{int(h[4:6],16)},{a})'

def night_layers(r1, r2):
    """Theme.AppBackground, the dark branch plus its two blooms."""
    return (f'radial-gradient(circle {r1}px at 12% 2%, {rgba(C["violet"],0.34)} 8px, transparent {r1}px),'
            f'radial-gradient(circle {r2}px at 92% 92%, {rgba(C["indigoDark"],0.28)} 8px, transparent {r2}px),'
            f'linear-gradient(180deg,{C["night0"]} 0%,{C["night1"]} 50%,{C["night2"]} 100%)')

# ─── families ───────────────────────────────────────────────────────────────
FAM = {
    'small':       dict(w=158, h=158, inset=16, radius=24, kind='column',
                        moon=66, moongap=8, value=30),
    'medium':      dict(w=338, h=158, inset=16, radius=24, kind='row',
                        moon=84, hgap=20, value=38, cap=12, capgap=2),
    'circular':    dict(w=72, h=72, inset=7, radius=36, kind='column',
                        glyph=22, moongap=2, value=15),
    'rectangular': dict(w=160, h=72, inset=11, radius=0, kind='stack3'),
}
LINE = 1.18

# ─── state matrix · §W2.2 ───────────────────────────────────────────────────
STATES = [
    ('placeholder', '1', 'placeholder', 'sample night, gallery'),
    ('nodata',      '2', 'no data', 'idle, nothing recorded'),
    ('fresh',       '3', 'last night, fresh', 'ended today / yesterday'),
    ('aged',        '4', 'aged 2–6 d', '— on wordless surfaces'),
    ('norecent',    '5', 'no recent night', '≥ 7 days'),
    ('armed',       '6', 'armed', 'now < armedStartsAt'),
    ('overdue',     '7', 'armed, overdue', 'grace 2 h passed'),
    ('recording',   '8', 'recording', 'live timer'),
    ('redacted',    '9', 'redacted', 'privacy bars'),
]

# ─── content: element → data source, per §W2.3 ──────────────────────────────
# moon: home-screen crescent fill   glyph: accessory SF Symbol (§W4.4)
SMALL = {
    'placeholder': dict(value='7h 13m', moon='idle'),
    'nodata':      dict(value='No night yet', moon='idle', vs=19),
    'fresh':       dict(value='7h 13m', moon='idle'),
    'aged':        dict(value='—', moon='idle'),
    'norecent':    dict(value='—', moon='idle'),
    'armed':       dict(value='7h 13m', moon='armed'),
    'armed_nd':    dict(value='Starts 00:30', moon='armed', vs=20),
    'overdue':     dict(value='7h 13m', moon='idle'),
    'recording':   dict(value='3:41:22', moon='recording'),
    'redacted':    dict(value='7h 13m', moon='idle', redact='value'),
}
MEDIUM = {
    'placeholder': dict(value='7h 13m', cap='Last night · tap to start', moon='idle'),
    'nodata':      dict(value='No night yet', cap='Tap the moon to start', moon='idle', vs=24),
    'fresh':       dict(value='7h 13m', cap='This morning · tap to start', moon='idle'),
    'aged':        dict(value='7h 13m', cap='3 days ago · tap to start', moon='idle'),
    'norecent':    dict(value='—', cap='No recent nights', moon='idle'),
    'armed':       dict(value='7h 13m', cap='Armed · tap to start now', moon='armed'),
    'armed_nd':    dict(value='Starts 00:30', cap='Armed · tap to start now', moon='armed', vs=25),
    'overdue':     dict(value='7h 13m', cap="Armed night didn't start", moon='idle'),
    'recording':   dict(value='3:41:22', cap='Listening · tap to stop', moon='recording'),
    'redacted':    dict(value='7h 13m', cap='This morning · tap to start', moon='idle',
                        redact='both'),
}
CIRCULAR = {
    'placeholder': dict(glyph='moon_fill', value='92', vs=20),
    'nodata':      dict(glyph='moon', value='—', vs=20),
    'fresh':       dict(glyph='moon_fill', value='92', vs=20),
    'aged':        dict(glyph='moon_fill', value='—', vs=20),
    'norecent':    dict(glyph='moon_fill', value='—', vs=20),
    'armed':       dict(glyph='moon_stars', value='00:30', vs=14),
    'overdue':     dict(glyph='moon_fill', value='—', vs=20),
    'recording':   dict(glyph='waveform', value='3:41:22', vs=13),
    'redacted':    dict(glyph='moon_fill', value='92', vs=20, redact='value'),
}
RECT = {
    'placeholder': [('Last night', 12, 'sec'), ('7h 13m', 19, 'pri'),
                    ('Score 92 · Excellent', 11, 'sec')],
    'nodata':      [('No night yet', 17, 'pri'), ('Tap to start', 11, 'sec')],
    'fresh':       [('This morning', 12, 'sec'), ('7h 13m', 19, 'pri'),
                    ('Score 92 · Excellent', 11, 'sec')],
    'aged':        [('3 days ago', 12, 'sec'), ('7h 13m', 19, 'pri'),
                    ('Score 78 · Good', 11, 'sec')],
    'norecent':    [('No recent nights', 16, 'pri'), ('Tap to start', 11, 'sec')],
    'armed':       [('Armed for 00:30', 12, 'sec'), ('in 1 hr, 7 min', 19, 'pri'),
                    ('Tap to start now', 11, 'sec')],
    'overdue':     [("Armed night didn't start", 12, 'pri'), ('Tap to open', 11, 'sec')],
    'recording':   [('Listening', 12, 'sec'), ('3:41:22', 19, 'pri'),
                    ('since 01:12 · tap to stop', 11, 'sec')],
    'redacted':    [('This morning', 12, 'sec'), ('7h 13m', 19, 'pri', 'bar'),
                    ('Score 92 · Excellent', 11, 'sec', 'bar')],
}

# ─── geometry ───────────────────────────────────────────────────────────────
def boxes_for(fam, state):
    f, kind = FAM[fam], FAM[fam]['kind']
    b = {}
    if kind == 'column':
        row = (SMALL if fam == 'small' else CIRCULAR)[state]
        vs = row.get('vs', f['value'])
        vh = round(vs * LINE)
        if fam == 'small':
            total = f['moon'] + f['moongap'] + vh
            top = round((f['h'] - total) / 2)
            b['moon'] = dict(x=(f['w'] - f['moon']) / 2, y=top, w=f['moon'], h=f['moon'])
        else:
            gh = f['glyph']
            total = gh + f['moongap'] + vh
            top = round((f['h'] - total) / 2)
            b['glyph'] = dict(x=(f['w'] - gh) / 2, y=top, w=gh, h=gh)
        b['value'] = dict(x=0, y=(b['moon' if fam == 'small' else 'glyph']['y']
                                  + b['moon' if fam == 'small' else 'glyph']['h'] + f['moongap']),
                          w=f['w'], h=vh)
    elif kind == 'row':
        row = MEDIUM[state]
        vs = row.get('vs', f['value'])
        vh = round(vs * LINE)
        ch = round(f['cap'] * LINE)
        blockh = vh + f['capgap'] + ch
        top = round((f['h'] - blockh) / 2)
        x0 = f['inset']
        b['moon'] = dict(x=x0, y=round((f['h'] - f['moon']) / 2), w=f['moon'], h=f['moon'])
        vx = x0 + f['moon'] + f['hgap']
        b['value'] = dict(x=vx, y=top, w=f['w'] - f['inset'] - vx, h=vh)
        b['cap'] = dict(x=vx, y=top + vh + f['capgap'], w=b['value']['w'], h=ch)
    else:  # stack3
        lines = RECT[state]
        heights = [round(l[1] * 1.05) for l in lines]
        gaps = [2] * (len(lines) - 1)
        total = sum(heights) + sum(gaps)
        y = round((f['h'] - total) / 2)
        x = f['inset']
        w = f['w'] - 2 * f['inset']
        for i, l in enumerate(lines):
            b[f'line{i}'] = dict(x=x, y=y, w=w, h=heights[i], size=l[1])
            y += heights[i] + (gaps[i] if i < len(gaps) else 0)
    return b

def moon_html(fam, row, x, y, size, h):
    m = row.get('moon', 'idle')
    if m == 'idle':
        bg = f'linear-gradient(135deg,{C["moon0"]},{C["moon1"]},{C["moon2"]})'
        halo, a = C['violet'], 0.45
    elif m == 'armed':
        # Note N-1: round 1 drew armed with `goldGradient`, whose only difference from the
        # idle gradient is its first stop — at 66 pt that is a texture, not a state. Flat
        # gold is what the round-1 prose actually promised ("gold when a night is armed").
        bg = C['gold']
        halo, a = C['gold'], 0.55
    else:
        bg = f'linear-gradient(135deg,{C["live0"]},{C["live1"]},{C["live2"]})'
        halo, a = C['coral'], 0.45
    return (f'<i class="mk g-moon_fill" style="position:absolute;left:{x}px;top:{y}px;'
            f'width:{size}px;height:{h}px;background:{bg};'
            f'filter:drop-shadow(0 3px 10px {rgba(halo, a)})"></i>')

def glyph_html(key, x, y, size, accent=False):
    col = C['gold'] if accent else 'rgba(255,255,255,0.95)'
    return (f'<i class="mk g-{key}" style="position:absolute;left:{x}px;top:{y}px;'
            f'width:{size}px;height:{size}px;background:{col}"></i>')

def text(box, size, color, content, weight=600, align='center', bar=False,
         tracking=0.2, line_h=None):
    if bar:
        w = min(box['w'], round(len(content) * size * 0.52))
        h = round(size * 0.62)
        x = box['x'] if align == 'left' else box['x'] + (box['w'] - w) / 2
        return (f'<i style="position:absolute;left:{x}px;top:{box["y"] + (box["h"] - h) / 2}px;'
                f'width:{w}px;height:{h}px;border-radius:{round(h * 0.3)}px;'
                f'background:rgba(255,255,255,0.90)"></i>')
    return (f'<span style="position:absolute;left:{box["x"]}px;top:{box["y"]}px;'
            f'width:{box["w"]}px;height:{box["h"]}px;display:flex;align-items:center;'
            f'justify-content:{"flex-start" if align == "left" else "center"};'
            f'font-size:{size}px;line-height:{line_h or box["h"]}px;font-weight:{weight};'
            f'letter-spacing:{tracking}px;color:{color};white-space:nowrap;overflow:hidden'
            f'">{content}</span>')

def tile(fam, state, vid=None, cls=''):
    f = FAM[fam]
    b = boxes_for(fam, state)
    home = fam in ('small', 'medium')
    body = ''
    if fam == 'small':
        row = SMALL[state]
        body += moon_html(fam, row, b['moon']['x'], b['moon']['y'], f['moon'], f['moon'])
        vs = row.get('vs', f['value'])
        body += text(b['value'], vs, C['cream'], row['value'],
                     bar=row.get('redact') == 'value')
    elif fam == 'medium':
        row = MEDIUM[state]
        body += moon_html(fam, row, b['moon']['x'], b['moon']['y'], f['moon'], f['moon'])
        vs = row.get('vs', f['value'])
        red = row.get('redact')
        body += text(b['value'], vs, C['cream'], row['value'], align='left',
                     bar=red in ('value', 'both'))
        capcol = dict(recording=C['coral'], armed=C['gold']).get(
            state, rgba(C['cream'], 0.72))
        body += text(b['cap'], f['cap'], capcol, row['cap'], align='left',
                     bar=red == 'both')
    elif fam == 'circular':
        row = CIRCULAR[state]
        body += glyph_html(row['glyph'], b['glyph']['x'], b['glyph']['y'], f['glyph'],
                           accent=False)
        vs = row.get('vs', f['value'])
        col = 'rgba(255,255,255,0.95)' if state != 'armed' else 'rgba(255,255,255,0.98)'
        body += text(b['value'], vs, col, row['value'], bar=row.get('redact') == 'value')
    else:
        for i, line in enumerate(RECT[state]):
            content, size, role = line[0], line[1], line[2]
            isbar = len(line) > 3 and line[3] == 'bar'
            col = 'rgba(255,255,255,0.62)' if role == 'sec' else 'rgba(255,255,255,0.97)'
            body += text(dict(b[f'line{i}'], size=size), size, col, content,
                         weight=600 if role == 'pri' else 500, align='left', bar=isbar,
                         line_h=round(size * 1.15))
    if home:
        bg = f'background:{night_layers(260, 240)};'
        radius = f'border-radius:{f["radius"]}px;'
    elif fam == 'circular':
        bg = 'background:rgba(255,255,255,0.055);'
        radius = 'border-radius:50%;'
    else:
        bg, radius = 'background:transparent;', ''
    id_attr = 'id="%s"' % vid if vid else ''
    return (f'<div class="tile {fam} {cls}" {id_attr} style="width:{f["w"]}px;'
            f'height:{f["h"]}px;{bg}{radius}">{body}</div>')

# ─── annotations ────────────────────────────────────────────────────────────
def anatomy(fam, state='fresh'):
    f = FAM[fam]
    b = boxes_for(fam, state)
    pad_l, pad_t = 56, 44
    items = []
    if 'moon' in b:
        items.append(('moon', f'crescent {f["moon"]} pt'))
    if 'glyph' in b:
        items.append(('glyph', f'glyph {f["glyph"]} pt'))
    if fam == 'rectangular':
        for i in range(len(RECT[state])):
            items.append((f'line{i}', f'line {i + 1} · {b[f"line{i}"]["size"]} pt'))
    else:
        vs = (SMALL if fam == 'small' else MEDIUM if fam == 'medium' else CIRCULAR)[state]
        items.append(('value', f'value {vs.get("vs", f["value"])} pt'))
        if 'cap' in b:
            items.append(('cap', f'caption {f["cap"]} pt'))
    label_x = pad_l + f['w'] + 26
    ld, prev = '', -999
    for key, label in items:
        box = b[key]
        dot_y = pad_t + box['y'] + box['h'] / 2
        lab_y = max(dot_y, prev + 15)
        prev = lab_y
        ld += (f'<i class="dot" style="left:{pad_l + f["w"] - 3}px;top:{dot_y - 2}px"></i>'
               f'<i class="leader" style="left:{pad_l + f["w"]}px;top:{dot_y}px;'
               f'width:{label_x - pad_l - f["w"]}px"></i>')
        if abs(lab_y - dot_y) > 0.5:
            ld += (f'<i class="leader v" style="left:{label_x}px;top:{min(dot_y, lab_y)}px;'
                   f'height:{abs(lab_y - dot_y)}px"></i>')
        ld += f'<span class="lead" style="left:{label_x + 8}px;top:{lab_y - 7}px">{label}</span>'
    # The rectangular text block fills its live area, so a dashed outline there would cross the
    # type; its bounds are already the two dimensions. Everything else gets the box drawn.
    live = '' if fam == 'rectangular' else (
        f'<i class="live" style="left:{pad_l + f["inset"]}px;top:{pad_t + f["inset"]}px;'
        f'width:{f["w"] - 2 * f["inset"]}px;height:{f["h"] - 2 * f["inset"]}px;'
        f'border-radius:{max(2, f["radius"] - f["inset"] * 0.4) if f["radius"] else 4}px"></i>')
    note = {'small': 'inset 16 · crescent→value 8',
            'medium': 'inset 16 · crescent→text 20 · value→caption 2',
            'circular': 'inset 7 · glyph→value 2',
            'rectangular': 'inset 11 · leading 2'}[fam]
    return (f'<div class="anat" style="width:{pad_l + f["w"] + 190}px;'
            f'height:{pad_t + f["h"] + 44}px">'
            f'<i class="dl" style="left:{pad_l}px;top:{pad_t - 20}px;width:{f["w"]}px"></i>'
            f'<span class="dlab" style="left:{pad_l + f["w"] / 2}px;top:{pad_t - 27}px">'
            f'{f["w"]} pt</span>'
            f'<i class="dl v" style="left:{pad_l - 26}px;top:{pad_t}px;height:{f["h"]}px"></i>'
            f'<span class="dlab v" style="left:{pad_l - 33}px;top:{pad_t + f["h"] / 2}px">'
            f'{f["h"]} pt</span>'
            f'<div style="position:absolute;left:{pad_l}px;top:{pad_t}px">{tile(fam, state)}</div>'
            f'{live}{ld}'
            + (f'<span class="lead dim" style="left:{pad_l}px;top:{pad_t + f["h"] + 16}px">'
               f'live {f["w"] - 2 * f["inset"]} × {f["h"] - 2 * f["inset"]}</span>'
               if fam in ('circular', 'rectangular') else
               f'<span class="lead dim" style="left:{pad_l + f["inset"] + 3}px;'
               f'top:{pad_t + f["h"] - f["inset"] - 3}px">live {f["w"] - 2 * f["inset"]} × '
               f'{f["h"] - 2 * f["inset"]}</span>')
            + f'<span class="lead dim" style="left:{pad_l + f["w"] + 26}px;'
            f'top:{pad_t + f["h"] + 16}px">{note}</span></div>')

# ─── context ────────────────────────────────────────────────────────────────
def app_icon(sym, bg, size=60):
    return (f'<i style="width:{size}px;height:{size}px;border-radius:{size * 0.27}px;'
            f'background:{bg};display:flex;align-items:center;justify-content:center;'
            f'font-size:{size * 0.4}px;color:rgba(255,255,255,.94);font-weight:600">{sym}</i>')

def home_screen():
    a = ''.join(app_icon(s, g) for s, g in [
        ('✉', 'linear-gradient(180deg,#5AC8FA,#0A84FF)'),
        ('☀', 'linear-gradient(180deg,#FFD60A,#FF9F0A)')])
    c = ''.join(app_icon(s, g) for s, g in [
        ('◷', 'linear-gradient(180deg,#64D2FF,#0A84FF)'),
        ('☁', 'linear-gradient(180deg,#BF5AF2,#5E5CE6)'),
        ('◎', 'linear-gradient(180deg,#FF9F0A,#C93400)'),
        ('⌘', 'linear-gradient(180deg,#8E8E93,#48484A)')])
    return (f'<div class="phone"><div class="wall wallpaper"></div>'
            f'<div class="statusbar"><span>23:41</span><span>▮▮▮ ⌁ ▰</span></div>'
            f'<div class="homegrid">'
            f'<div class="gridrow">{tile("small", "fresh")}<div class="apps">{a}</div></div>'
            f'<div class="gridrow">{tile("medium", "fresh")}</div>'
            f'<div class="gridrow"><div class="apps">{c}</div></div>'
            f'</div><div class="page"><i></i><i></i></div></div>')

def lock_screen():
    return (f'<div class="phone lock"><div class="wall wallpaper"></div>'
            f'<div class="lockinner">'
            f'<div class="lockdate">Wednesday, 18 November</div>'
            f'<div class="locktime">23:41</div>'
            f'<div class="accrow">{tile("circular", "fresh")}{tile("rectangular", "fresh")}</div>'
            f'<div class="acclabel">the two new surfaces, read at 6 a.m.</div>'
            f'</div></div>')

CSS = """
*{box-sizing:border-box}
html{-webkit-font-smoothing:antialiased}
body{margin:0;padding:44px 48px 90px;background:#0E0B1A;color:#EFEAFB;
  font-family:'SFR',-apple-system,"SF Pro Rounded",ui-rounded,sans-serif}
h1{font-size:26px;font-weight:700;letter-spacing:-.3px;margin:0 0 5px}
.sub{color:rgba(239,234,251,.62);font-size:13.5px;margin:0 0 30px;max-width:820px;line-height:1.5}
section.blk{margin:0 0 54px}
section.blk header h2{font-size:15px;font-weight:700;letter-spacing:.4px;text-transform:uppercase;
  color:#C9B8FF;margin:0 0 6px}
section.blk header p{font-size:12.5px;color:rgba(239,234,251,.55);margin:0 0 20px;max-width:840px;
  line-height:1.55}
h3{font-size:11px;font-weight:700;letter-spacing:.7px;text-transform:uppercase;
  color:rgba(239,234,251,.42);margin:24px 0 12px}
.row{display:flex;gap:24px;align-items:flex-start;flex-wrap:wrap;margin:0 0 4px}
.anatrow{gap:30px}
.cell{margin:0;display:flex;flex-direction:column;gap:9px;align-items:flex-start}
.cell figcaption{font-size:10.5px;letter-spacing:.2px;color:rgba(239,234,251,.44);
  display:flex;flex-direction:column;gap:2px}
.cell figcaption b{font-weight:600;color:rgba(239,234,251,.8);font-size:11px}
.cell figcaption em{font-style:normal;color:rgba(239,234,251,.36);font-size:10px}
.tile{position:relative;overflow:hidden;display:block;flex:none}
.anat{position:relative}
.dl{position:absolute;height:1px;background:rgba(201,184,255,.30)}
.dl.v{width:1px;height:auto}
.dlab{position:absolute;transform:translate(-50%,-50%);font-size:9.5px;letter-spacing:.3px;
  color:#C9B8FF;background:#0E0B1A;padding:0 4px;white-space:nowrap}
.dlab.v{transform:translate(-50%,-50%) rotate(-90deg)}
.live{position:absolute;border:1px dashed rgba(201,184,255,.32);pointer-events:none}
.leader{position:absolute;height:1px;background:rgba(201,184,255,.20)}
.dot{position:absolute;width:4px;height:4px;border-radius:2px;background:#C9B8FF}
.lead{position:absolute;font-size:9.5px;color:rgba(239,234,251,.66);white-space:nowrap}
.lead.dim{color:rgba(239,234,251,.32);font-size:9px}
.ctxrow{gap:44px;align-items:flex-start}
.phone{position:relative;width:393px;height:852px;border-radius:52px;overflow:hidden;
  box-shadow:0 30px 70px rgba(0,0,0,.55),inset 0 0 0 1px rgba(255,255,255,.09);flex:none}
.wall{position:absolute;inset:0}
.wall.wallpaper{background:
  radial-gradient(760px 520px at 78% 12%, rgba(120,132,180,.30), transparent 70%),
  radial-gradient(620px 640px at 18% 88%, rgba(86,74,128,.34), transparent 72%),
  linear-gradient(168deg,#20222C 0%,#262834 38%,#312C3C 72%,#191A22 100%)}
.statusbar{position:relative;display:flex;justify-content:space-between;padding:16px 28px 0;
  font-size:12px;font-weight:600;color:rgba(255,255,255,.9)}
.homegrid{position:relative;padding:16px 22px 0;display:flex;flex-direction:column;gap:16px}
.gridrow{display:flex;gap:14px;align-items:center}
.apps{display:flex;gap:14px}
.page{position:absolute;bottom:36px;left:0;right:0;display:flex;justify-content:center;gap:7px}
.page i{width:6px;height:6px;border-radius:3px;background:rgba(255,255,255,.4)}
.page i:first-child{background:rgba(255,255,255,.95)}
.lockinner{position:relative;padding-top:84px;display:flex;flex-direction:column;align-items:center}
.lockdate{font-size:15px;color:rgba(255,255,255,.8);font-weight:500}
.locktime{font-size:80px;font-weight:600;letter-spacing:-1px;line-height:1.02;
  color:rgba(255,255,255,.96)}
.accrow{display:flex;gap:14px;align-items:center;margin-top:18px}
.acclabel{margin-top:14px;font-size:10.5px;letter-spacing:.3px;color:rgba(255,255,255,.4)}
"""

def cell(html, label, sub='', width=0):
    st = f'width:{width}px;' if width else ''
    return (f'<figure class="cell" style="{st}">{html}<figcaption><b>{label}</b>'
            f'{f"<em>{sub}</em>" if sub else ""}</figcaption></figure>')

def state_row(fam):
    out = []
    for sid, num, name, sub in STATES:
        out.append(cell(tile(fam, sid, vid=f'{fam}-{sid}'), f'{num} · {name}', sub))
        if sid == 'armed' and fam in ('small', 'medium'):
            out.append(cell(tile(fam, 'armed_nd', vid=f'{fam}-armed_nd'),
                            '6b · armed, no night yet',
                            'value slot has no duration to borrow'))
    out.append(cell('<div class="deadnote">≡ 2</div>', '10 · dead channel',
                    'renders exactly as 2'))
    return f'<div class="row">{"".join(out)}</div>'

def section(title, sub, body, sid):
    return (f'<section class="blk" id="{sid}"><header><h2>{title}</h2><p>{sub}</p></header>'
            f'{body}</section>')

def build():
    anat = ''.join(cell(anatomy(f), f,
                        dict(small='158 × 158 · Home Screen', medium='338 × 158 · Home Screen',
                             circular='72 × 72 · Lock Screen',
                             rectangular='160 × 72 · Lock Screen')[f])
                   for f in ('small', 'medium', 'circular', 'rectangular'))
    s1 = section('1 · Layout anatomy',
                 'Every family, with the system’s live area dashed inside the tile. Reference '
                 'device 393 × 852 pt; the ladder in §6 of the spec lists the other four widths. '
                 'Sizes are the tokens the implementation reads.',
                 f'<div class="row anatrow">{anat}</div>', 'anat')
    s2 = section("2 · systemSmall — nine states + armed variant",
                 'Moon + exactly one number, as round 1 shipped it. No caption, so the number '
                 'must be true on its own: Amendment W-1 replaces it with — once the night is '
                 'two days old. The crescent’s fill is the second state encoding (cream idle, '
                 'gold armed-live, coral listening).', state_row('small'), 'small')
    s3 = section("3 · systemMedium — nine states + armed variant",
                 'The same two elements plus the date word, which is what lets this surface keep '
                 'the number while the small one refuses it. The caption carries the action.',
                 state_row('medium'), 'medium')
    s4 = section('4 · accessoryCircular — nine states',
                 'Monochrome by the system: the OS flattens our gradients, so state is carried by '
                 'the glyph (§W4.4) and by the shape of the value. One number: score, else '
                 'duration, else the armed clock.', state_row('circular'), 'circular')
    s5 = section('5 · accessoryRectangular — nine states',
                 'Text only — no glyph in this family. Three lines: the dated word, the value, '
                 'and the score sentence. When the state line carries the message, the stack '
                 'collapses to two lines.', state_row('rectangular'), 'rectangular')
    s6 = section('6 · In context', 'The Home Screen tile as it ships, and the Lock Screen the '
                 'two new surfaces are read from — at arm’s length, before the eyes are open.',
                 f'<div class="row ctxrow">{home_screen()}{lock_screen()}</div>', 'context')
    return s1 + s2 + s3 + s4 + s5 + s6

def doc():
    masks = ''.join(
        f".g-{k}{{-webkit-mask:url(data:image/png;base64,{v}) center/contain no-repeat;"
        f"mask:url(data:image/png;base64,{v}) center/contain no-repeat}}\n"
        for k, v in G.items())
    return f"""<!doctype html><html><head><meta charset="utf-8">
<title>Sleep Tight · widget design sheet</title>
<style>
@font-face{{font-family:'SFR';font-weight:100 900;
  src:url('SFNSRounded.ttf'),local('SF Pro Rounded'),local('SF Pro Rounded Semibold')}}
{CSS}
.mk{{display:block}}
{masks}
.deadnote{{width:72px;height:72px;border-radius:50%;border:1px dashed rgba(201,184,255,.3);
  display:flex;align-items:center;justify-content:center;color:rgba(239,234,251,.4);
  font-size:13px}}
</style></head><body>
<h1>Sleep Tight — widget sheet</h1>
<p class="sub">Rendered from one geometry model at 1 CSS px = 1 pt, in the app’s SF Pro Rounded and
the real SF Symbols. Colour tokens are the values in <code>Views/Theme.swift</code>; the state
matrix, glyph mapping and privacy rules are <code>docs/PLAN.md</code> §W2.2 and §W4.4–W4.6.</p>
{build()}
</body></html>"""

if __name__ == '__main__':
    html = doc()
    open(os.path.join(HERE, 'sheet.html'), 'w').write(html)
    print('sheet.html', len(html), 'bytes')
