#!/usr/bin/env python3
"""Sleep-Tight widget · state sheet for docs/widget-design.md.

Run from this directory: `python3 gen-states.py` -> states.html

1 CSS px == 1 pt. The crescent is the real `moon.fill` mask from ../g-moon-fill.png,
the type is the app's SF Pro Rounded. Every number here is the number in the doc:
the sheet is where the tables are checked against a picture.
"""
import base64
import json
import os

HERE = os.path.dirname(os.path.abspath(__file__))
ASSETS = HERE


def b64(path):
    with open(os.path.join(ASSETS, path), "rb") as fh:
        return base64.b64encode(fh.read()).decode()


MOON = b64("g-moon-fill.png")

# Views/Theme.swift, verbatim (see DESIGN-widget.md §2.1)
C = dict(
    violet="#8B6FFA", cream="#FFFAEC", gold="#F2D398", coral="#F27A6D",
    night0="#0B0D26", night1="#17143E", night2="#301E63",
    moon0="#FFFEF9", moon2="#F2D398",
    live0="#FFECD9", live1="#FFC0A9", live2="#F27A6D",
)


def rgba(h, a):
    h = h.lstrip("#")
    return f"rgba({int(h[0:2],16)},{int(h[2:4],16)},{int(h[4:6],16)},{a})"


def night(r1=260, r2=240):
    return (
        f"radial-gradient(circle {r1}px at 12% 2%, {rgba(C['violet'],0.34)} 8px, transparent {r1}px),"
        f"radial-gradient(circle {r2}px at 92% 92%, rgba(160,140,255,0.28) 8px, transparent {r2}px),"
        f"linear-gradient(180deg,{C['night0']} 0%,{C['night1']} 50%,{C['night2']} 100%)"
    )


# ── glyphs, drawn at the size they ship ──────────────────────────────────────
def mic_svg(size, color):
    return (f'<svg width="{size}" height="{size}" viewBox="0 0 24 24" fill="none" '
            f'stroke="{color}" stroke-width="2" stroke-linecap="round">'
            f'<rect x="8.8" y="2.2" width="6.4" height="11.6" rx="3.2" fill="{color}" stroke="none"/>'
            f'<path d="M5.4 11.2a6.6 6.6 0 0 0 13.2 0"/>'
            f'<path d="M12 17.8V21"/></svg>')


def stop_svg(size, color):
    return (f'<svg width="{size}" height="{size}" viewBox="0 0 24 24">'
            f'<rect x="4" y="4" width="16" height="16" rx="4.5" fill="{color}"/></svg>')


def open_svg(size, color):
    return (f'<svg width="{size}" height="{size}" viewBox="0 0 24 24" fill="none" '
            f'stroke="{color}" stroke-width="2" stroke-linecap="round" stroke-linejoin="round">'
            f'<rect x="3" y="3" width="18" height="18" rx="5"/>'
            f'<path d="M8.5 15.5 15.5 8.5"/><path d="M9.5 8.5h6v6"/></svg>')


def dot(size=6, color=None, opacity=1.0, x=0):
    color = color or C["coral"]
    return (f'<i style="position:absolute;left:{x}px;top:7px;width:{size}px;height:{size}px;'
            f'border-radius:50%;background:{color};opacity:{opacity}"></i>')


def moon(x, y, w, h, tint="idle", opacity=1.0):
    if tint == "idle":
        bg = f"linear-gradient(135deg,{C['moon0']},{C['cream']},{C['moon2']})"
        halo, a = C["violet"], 0.45
    elif tint == "live":
        bg = f"linear-gradient(135deg,{C['live0']},{C['live1']},{C['live2']})"
        halo, a = C["coral"], 0.5
    else:  # dim — a permission or bridge problem: identity stays, light goes
        bg = f"linear-gradient(135deg,{rgba(C['cream'],0.55)},{rgba(C['gold'],0.45)})"
        halo, a = C["violet"], 0.16
    return (f'<i class="mk" style="position:absolute;left:{x}px;top:{y}px;width:{w}px;'
            f'height:{h}px;background:{bg};opacity:{opacity};'
            f'filter:drop-shadow(0 3px 10px {rgba(halo, a)})"></i>')


def text(x, y, w, h, content, size, color, weight=600, align="center",
         track=0.0, opacity=1.0):
    just = {"center": "center", "left": "flex-start", "right": "flex-end"}[align]
    return (f'<span style="position:absolute;left:{x}px;top:{y}px;width:{w}px;height:{h}px;'
            f'display:flex;align-items:center;justify-content:{just};font-size:{size}px;'
            f'line-height:{h}px;font-weight:{weight};letter-spacing:{track}px;'
            f'color:{color};opacity:{opacity};white-space:nowrap">{content}</span>')


def pill(x, y, w, h, label, fill, ink, icon, icon_color=None, border=None,
         size=12, radius=None, track=0.1):
    radius = h / 2 if radius is None else radius
    border_css = f"box-shadow:inset 0 0 0 1px {border};" if border else ""
    icon_color = icon_color or ink
    return (f'<div style="position:absolute;left:{x}px;top:{y}px;width:{w}px;height:{h}px;'
            f'border-radius:{radius}px;background:{fill};{border_css}display:flex;'
            f'align-items:center;justify-content:center;gap:5px">'
            f'{icon(icon_color)}{text(0,0,0,0,"",size,"transparent") if False else ""}'
            f'<span style="font-size:{size}px;line-height:{h}px;font-weight:600;'
            f'letter-spacing:{track}px;color:{ink};white-space:nowrap">{label}</span></div>')


def small_tile(kind):
    """158 x 158; live 126 x 126 at (16,16).

    Coordinates below are CONTENT-relative (origin at the 16,16 inset). The document
    publishes tile coordinates, i.e. these numbers + 16 on both axes.
    """
    body = ""
    chip = ""
    if kind == "idle":
        body += moon(37, 4, 52, 50)
        body += text(0, 58, 126, 35, "7h 13m", 30, C["cream"], track=0.1)
        body += pill(7, 97, 112, 24, "Start recording", rgba(C["cream"], 0.10),
                     C["cream"], lambda c: mic_svg(11, c), border=rgba(C["cream"], 0.22),
                     size=12)
    elif kind == "idle-inapp":
        body += moon(40, 1, 46, 44)
        body += text(0, 48, 126, 33, "7h 13m", 28, C["cream"], track=0.1)
        body += pill(9, 84, 108, 24, "Open & start", rgba(C["cream"], 0.10),
                     C["cream"], lambda c: mic_svg(11, c), border=rgba(C["cream"], 0.22),
                     size=12)
        body += text(0, 110, 126, 13, "Opens Sleep Tight", 11, C["cream"],
                     weight=500, opacity=0.72, track=0.1)
    elif kind == "active":
        body += dot()
        body += text(10, 0, 84, 14, "Session active", 11, C["cream"], align="left",
                     opacity=0.92, track=0.3)
        body += text(0, 19, 126, 35, "3:41:22", 30, C["cream"], track=0.1)
        body += text(0, 57, 126, 13, "since 01:12", 11, C["cream"], weight=500,
                     opacity=0.72, track=0.1)
        body += pill(11, 80, 104, 36, "Stop", C["coral"], C["night0"],
                     lambda c: stop_svg(12, c), size=13)
        chip = chip_open(129, 16)
    elif kind == "mic":
        body += moon(40, 16, 46, 44, tint="dim")
        body += text(0, 62, 126, 22, "Microphone off", 16, C["cream"], track=0.1)
        body += text(0, 84, 126, 13, "Turn it on in Sleep Tight", 11, C["cream"],
                     weight=500, opacity=0.72)
        body += pill(14, 100, 98, 24, "Open app", rgba(C["cream"], 0.10), C["cream"],
                     lambda c: open_svg(11, c), border=rgba(C["cream"], 0.22))
    elif kind == "failed":
        body += moon(40, 16, 46, 44, tint="dim")
        body += text(0, 62, 126, 24, "Couldn't start", 18, C["cream"], track=0.1)
        body += text(0, 88, 126, 13, "Open to try again", 11, C["cream"],
                     weight=500, opacity=0.72)
        body += pill(10, 102, 106, 24, "Open & start", rgba(C["cream"], 0.10),
                     C["cream"], lambda c: mic_svg(11, c),
                     border=rgba(C["cream"], 0.22))
    return body, chip


def chip_open(x, y, label=None, box=False):
    """The explicit open link. `box` renders the 44x44 target the label sits in."""
    if box:
        return (f'<div style="position:absolute;left:{x}px;top:{y}px;width:44px;height:44px;'
                f'display:flex;align-items:center;justify-content:center;gap:3px;'
                f'opacity:0.72">'
                f'{open_svg(11, C["cream"])}'
                f'<span style="font-size:11px;line-height:14px;font-weight:500;'
                f'letter-spacing:0.1px;color:{C["cream"]}">{label}</span></div>')
    if label:
        return (f'<div style="position:absolute;left:{x}px;top:{y}px;display:flex;'
                f'align-items:center;gap:4px;opacity:0.72">'
                f'{open_svg(12, C["cream"])}'
                f'<span style="font-size:12px;line-height:14px;font-weight:500;'
                f'letter-spacing:0.1px;color:{C["cream"]}">{label}</span></div>')
    return (f'<div style="position:absolute;left:{x}px;top:{y}px;opacity:0.66">'
            f'{open_svg(13, C["cream"])}</div>')


def medium_tile(kind):
    """338 x 158; live 306 x 126 at (16,16)."""
    body = ""
    chip = ""
    if kind == "idle":
        body += moon(0, 26, 74, 72)
        body += text(94, 16, 212, 13, "Last night", 11, C["cream"], weight=500,
                     align="left", opacity=0.72, track=0.1)
        body += text(94, 31, 212, 45, "7h 13m", 38, C["cream"], align="left", track=0.1)
        body += pill(94, 84, 130, 28, "Start recording", rgba(C["cream"], 0.10),
                     C["cream"], lambda c: mic_svg(12, c),
                     border=rgba(C["cream"], 0.22), size=13)
    elif kind == "idle-inapp":
        body += moon(0, 26, 74, 72)
        body += text(94, 16, 212, 13, "Last night", 11, C["cream"], weight=500,
                     align="left", opacity=0.72, track=0.1)
        body += text(94, 31, 212, 45, "7h 13m", 38, C["cream"], align="left", track=0.1)
        body += pill(94, 84, 120, 28, "Open & start", rgba(C["cream"], 0.10),
                     C["cream"], lambda c: mic_svg(12, c),
                     border=rgba(C["cream"], 0.22), size=13)
        body += text(94, 110, 212, 13, "Opens Sleep Tight and starts listening", 11,
                     C["cream"], weight=500, align="left", opacity=0.72)
    elif kind == "active":
        body += moon(0, 34, 60, 58, tint="live")
        body += dot(x=76)
        body += text(86, 0, 120, 14, "Session active", 11, C["cream"], align="left",
                     opacity=0.92, track=0.3)
        body += text(76, 18, 156, 38, "3:41:22", 32, C["cream"], align="left", track=0.1)
        body += text(76, 60, 156, 13, "Sleep session · since 01:12", 11, C["cream"],
                     weight=500, align="left", opacity=0.72, track=0.1)
        body += pill(236, 0, 70, 44, "Stop", C["coral"], C["night0"],
                     lambda c: stop_svg(13, c), size=13)
        chip = chip_open(278, 98, "Open", box=True)
    elif kind == "mic":
        body += moon(0, 26, 74, 72, tint="dim")
        body += text(94, 18, 212, 26, "Microphone off", 22, C["cream"], align="left")
        body += text(94, 44, 212, 13, "Turn it on in Sleep Tight", 11, C["cream"],
                     weight=500, align="left", opacity=0.72)
        body += pill(94, 74, 112, 28, "Open app", rgba(C["cream"], 0.10), C["cream"],
                     lambda c: open_svg(12, c), border=rgba(C["cream"], 0.22), size=13)
    elif kind == "failed":
        body += moon(0, 26, 74, 72, tint="dim")
        body += text(94, 16, 212, 28, "Couldn't start", 24, C["cream"], align="left")
        body += text(94, 44, 212, 13, "Open Sleep Tight to try again", 11, C["cream"],
                     weight=500, align="left", opacity=0.72)
        body += pill(94, 74, 128, 28, "Open & start", rgba(C["cream"], 0.10), C["cream"],
                     lambda c: mic_svg(12, c), border=rgba(C["cream"], 0.22), size=13)
    return body, chip


def tile(body, chip="", w=158, h=158, radius=24, cls="", bg=None):
    bg = bg or f"background:{night()};"
    return (f'<div class="tile {cls}" style="width:{w}px;height:{h}px;{bg}'
            f'border-radius:{radius}px;position:relative;overflow:hidden;flex:none">'
            f'<div style="position:absolute;left:16px;top:16px;width:{w-32}px;'
            f'height:{h-32}px">{body}</div>{chip}</div>')


def cell(label, note, tile_html):
    return (f'<figure class="cell"><div class="stage">{tile_html}</div>'
            f'<figcaption><b>{label}</b><span>{note}</span></figcaption></figure>')


# ── lock screen, no brand colour survives .vibrant ───────────────────────────
def rect_tile(body):
    return (f'<div class="tile rect" style="width:160px;height:72px;background:transparent;'
            f'position:relative;flex:none"><div style="position:absolute;left:11px;top:11px;'
            f'width:138px;height:50px">{body}</div></div>')


def circular_tile(body):
    return (f'<div class="tile circ" style="width:72px;height:72px;border-radius:50%;'
            f'background:rgba(255,255,255,0.07);position:relative;flex:none">'
            f'<div style="position:absolute;left:7px;top:7px;width:58px;height:58px">'
            f'{body}</div></div>')


def build():
    small = {
        "idle": cell("Idle · ready", "Capability: background start",
                     tile(*small_tile("idle"), w=158, h=158)),
        "idle-inapp": cell("Idle · in-app start", "iOS 17 / unproven mic path",
                           tile(*small_tile("idle-inapp"), w=158, h=158)),
        "active": cell("Session active", "Tap the tile = Stop · ↗ = open session",
                       tile(*small_tile("active"), w=158, h=158)),
        "mic": cell("Mic off", "Idle with no permission",
                    tile(*small_tile("mic"), w=158, h=158)),
        "failed": cell("Start failed", "Lasts 10 minutes",
                       tile(*small_tile("failed"), w=158, h=158)),
    }

    medium = {
        "idle": cell("Idle · ready", "Capability: background start",
                     tile(*medium_tile("idle"), w=338, h=158)),
        "idle-inapp": cell("Idle · in-app start", "The honest label for iOS 17 today",
                           tile(*medium_tile("idle-inapp"), w=338, h=158)),
        "active": cell("Session active", "Timer, session, one stop control, one open link",
                       tile(*medium_tile("active"), w=338, h=158)),
        "mic": cell("Mic off", "One action: open the app",
                    tile(*medium_tile("mic"), w=338, h=158)),
    }

    rect_body = (
        f'<div style="position:absolute;left:0;top:0;display:flex;align-items:center;gap:5px">'
        f'<i style="width:5px;height:5px;border-radius:50%;background:rgba(255,255,255,0.92);'
        f'flex:none"></i>'
        f'<span style="font-size:12px;line-height:13px;font-weight:500;'
        f'color:rgba(255,255,255,0.62);letter-spacing:0.2px">Session active</span></div>'
        + text(0, 15, 138, 23, "3:41:22", 19, "rgba(255,255,255,0.97)", align="left",
               track=0.1)
        + text(0, 38, 138, 12, "Sleep session · tap to stop", 11,
               "rgba(255,255,255,0.62)", weight=500, align="left")
    )
    circ_body = (
        f'<div style="position:absolute;left:17px;top:4px;opacity:0.95">'
        f'<svg width="24" height="24" viewBox="0 0 24 24" fill="none" '
        f'stroke="rgba(255,255,255,0.95)" stroke-width="2" stroke-linecap="round">'
        f'<path d="M3 12h2.2l2-6 3 12 3-9 2 3H21"/></svg></div>'
        + text(0, 33, 58, 18, "3:41", 13, "rgba(255,255,255,0.95)", track=0.1)
    )

    # ── tap map: the same tile with its two hit areas tinted ────────────────
    def tapmap_small():
        base = tile(*small_tile("active"), w=158, h=158)
        overlay = (
            '<div style="position:absolute;left:16px;top:16px;width:126px;height:126px;'
            f'background:{rgba(C["violet"],0.20)};border:1px dashed {rgba(C["violet"],0.85)};'
            'border-radius:12px"></div>'
            '<div style="position:absolute;left:114px;top:1px;width:44px;height:44px;'
            f'background:{rgba(C["gold"],0.26)};border:1px dashed {rgba(C["gold"],0.9)};'
            'border-radius:12px"></div>'
        )
        return base.replace("</div></div>", f"</div>{overlay}</div>", 1)

    def tapmap_medium():
        base = tile(*medium_tile("active"), w=338, h=158)
        overlay = (
            '<div style="position:absolute;left:16px;top:16px;width:306px;height:126px;'
            f'background:{rgba(C["violet"],0.20)};border:1px dashed {rgba(C["violet"],0.85)};'
            'border-radius:12px"></div>'
            '<div style="position:absolute;left:252px;top:16px;width:70px;height:44px;'
            f'background:{rgba(C["coral"],0.28)};border:1px dashed {rgba(C["coral"],0.95)};'
            'border-radius:22px"></div>'
            '<div style="position:absolute;left:278px;top:98px;width:44px;height:44px;'
            f'background:{rgba(C["gold"],0.26)};border:1px dashed {rgba(C["gold"],0.9)};'
            'border-radius:12px"></div>'
        )
        return base.replace("</div></div>", f"</div>{overlay}</div>", 1)

    SCRIPT = """<script>
const strings = [
  ["small idle value", 30, 600, "7h 13m"],
  ["small idle action", 12, 600, "Start recording"],
  ["small inapp action", 12, 600, "Open & start"],
  ["small inapp caption", 11, 500, "Opens Sleep Tight"],
  ["small active state", 11, 600, "Session active"],
  ["small active timer", 30, 600, "3:41:22"],
  ["small active meta", 11, 500, "since 01:12"],
  ["small active stop", 13, 600, "Stop"],
  ["small mic value", 16, 600, "Microphone off"],
  ["small mic caption", 11, 500, "Turn it on in Sleep Tight"],
  ["small failed value", 18, 600, "Couldn't start"],
  ["medium idle value", 38, 600, "7h 13m"],
  ["medium idle action", 13, 600, "Start recording"],
  ["medium inapp action", 13, 600, "Open & start"],
  ["medium inapp caption", 11, 500, "Opens Sleep Tight and starts listening"],
  ["medium active timer", 32, 600, "3:41:22"],
  ["medium active meta", 11, 500, "Sleep session · since 01:12"],
  ["medium active state", 11, 600, "Session active"],
  ["rect line 3", 11, 500, "Sleep session · tap to stop"],
  ["medium active stop", 13, 600, "Stop"],
  ["medium mic value", 22, 600, "Microphone off"],
  ["medium failed value", 24, 600, "Couldn't start"],
  ["small worst value", 30, 600, "10h 45m"],
  ["small worst timer", 30, 600, "12:59:59"],
  ["small empty value", 22, 600, "No night yet"],
  ["small empty value 20", 20, 600, "No night yet"],
  ["medium worst value", 38, 600, "10h 45m"],
  ["medium worst timer", 32, 600, "12:59:59"],
  ["medium date word", 11, 500, "This morning"],
  ["medium empty value", 24, 600, "Start a night"],
  ["small meta since", 11, 500, "since 01:12"],
  ["medium empty caption", 11, 500, "Turn it on in Sleep Tight"],
];
const c = document.createElement('canvas').getContext('2d');
const out = strings.map(([name, size, weight, s]) => {
  c.font = weight + ' ' + size + 'px "SF Pro Rounded"';
  return [name, size, s, Math.ceil(c.measureText(s).width)];
});
document.getElementById('measure').textContent = JSON.stringify(out);
document.title = 'states-ready';
</script>"""

    html = f"""<!doctype html><html lang="en"><head><meta charset="utf-8">
<title>Sleep Tight · widget states</title>
<style>
@font-face {{ font-family: 'SF Pro Rounded'; src: local('SF Pro Rounded'), local('SFNSRounded'); }}
* {{ box-sizing: border-box; }}
body {{ margin:0; background:#070810; color:#FFFAEC;
  font-family:'SF Pro Rounded', ui-rounded, system-ui, -apple-system, sans-serif;
  padding:48px 56px 64px; }}
h1 {{ font-size:30px; margin:0 0 6px; letter-spacing:-0.3px; }}
h1 small {{ display:block; font-size:13px; font-weight:500; letter-spacing:0.3px;
  color:rgba(255,250,236,0.52); margin-top:8px; }}
h2 {{ font-size:13px; font-weight:600; letter-spacing:1.4px; text-transform:uppercase;
  color:rgba(255,250,236,0.52); margin:46px 0 18px; }}
h2 span {{ text-transform:none; letter-spacing:0; font-weight:400; margin-left:10px;
  color:rgba(255,250,236,0.34); }}
.row {{ display:flex; gap:26px; align-items:flex-start; flex-wrap:wrap; }}
.grid2 {{ display:grid; grid-template-columns:338px 338px; gap:26px 30px; align-items:start; }}
.stack {{ display:flex; flex-direction:column; gap:26px; }}
.cell {{ margin:0; width:max-content; }}
.stage {{ padding:0; }}
figcaption {{ margin-top:10px; display:flex; flex-direction:column; gap:3px;
  max-width:170px; }}
figcaption b {{ font-size:12.5px; font-weight:600; letter-spacing:0.1px; }}
figcaption span {{ font-size:11px; line-height:15px; font-weight:400;
  color:rgba(255,250,236,0.5); }}
.cell.wide figcaption {{ max-width:338px; }}
.tile {{ box-shadow:0 18px 40px rgba(0,0,0,0.45); }}
.tile.rect, .tile.circ {{ box-shadow:none; }}
.mk {{ -webkit-mask:url(data:image/png;base64,{MOON}) center/contain no-repeat;
  mask:url(data:image/png;base64,{MOON}) center/contain no-repeat; display:block; }}
.lockscreen {{ display:flex; gap:44px; align-items:center; padding:34px 40px;
  border-radius:30px; background:
    radial-gradient(circle 220px at 20% 15%, rgba(120,90,220,0.55), transparent 220px),
    radial-gradient(circle 260px at 85% 90%, rgba(242,122,109,0.28), transparent 260px),
    linear-gradient(160deg,#1B1530,#0A0916 60%,#241A3C);
  width:max-content; }}
.wallnote {{ font-size:11px; color:rgba(255,250,236,0.4); margin-top:14px; }}
.legend {{ display:flex; gap:22px; margin-top:22px; font-size:11.5px;
  color:rgba(255,250,236,0.62); }}
.legend i {{ display:inline-block; width:22px; height:14px; border-radius:4px;
  margin-right:7px; vertical-align:-3px; }}
.note {{ font-size:12px; line-height:19px; color:rgba(255,250,236,0.62);
  max-width:760px; margin-top:12px; }}
.tapstage {{ position:relative; }}
.tapkey {{ display:flex; gap:26px; margin-top:16px; font-size:11.5px; }}
</style></head><body>
<h1>The widget, when it is idle and when it is live
<small>Sleep Tight · state sheet for docs/widget-design.md · 1 px = 1 pt · reference canvas 393 × 852</small></h1>
<div class="legend">
  <span><i style="background:{rgba(C['violet'],0.35)};border:1px dashed {rgba(C['violet'],0.9)}"></i>primary tap: start / stop intent</span>
  <span><i style="background:{rgba(C['gold'],0.35)};border:1px dashed {rgba(C['gold'],0.9)}"></i>open link (44 × 44)</span>
  <span><i style="background:{rgba(C['coral'],0.35)};border:1px dashed {rgba(C['coral'],0.9)}"></i>visible stop control</span>
</div>

<section id="small"><h2>systemSmall<span>158 × 158 · live 126 × 126 · inset 16</span></h2>
<div class="row">{small['idle']}{small['idle-inapp']}{small['active']}{small['mic']}{small['failed']}</div>
</section>

<section id="medium"><h2>systemMedium<span>338 × 158 · live 306 × 126</span></h2>
<div class="grid2">{medium['idle']}{medium['idle-inapp']}{medium['active']}{medium['mic']}</div>
</section>

<section id="tap"><h2>Tap model<span>what each zone does; there is no double tap</span></h2>
<div class="row">
  <figure class="cell"><div class="stage tapstage">{tapmap_small()}</div>
    <figcaption><b>small · two targets</b><span>Primary covers the whole tile; the 44 × 44
    open link sits above it in the top-right corner.</span></figcaption></figure>
  <figure class="cell wide"><div class="stage tapstage">{tapmap_medium()}</div>
    <figcaption><b>medium · two actions, three zones</b><span>Text area and Stop run the
    same stop intent. ↗ opens the session.</span></figcaption></figure>
</div>
</section>

<section id="lock"><h2>Lock Screen<span>accessory families · no brand colour, no open chip</span></h2>
<div class="lockscreen" id="lockcard">{rect_tile(rect_body)}{circular_tile(circ_body)}</div>
<div class="wallnote">The dot is white here: .vibrant flattens coral. The words “Session active”
carry the state, the timer carries the fact.</div>
</section>

<h2>What is fixed, and what the copy may not say</h2>
<p class="note">Idle says exactly what the tap does: <b>Start recording</b> only when the
tap can start in the background, <b>Open &amp; start</b> whenever it has to bring the app
forward — never a start label that secretly opens the app. Active names the state, counts
the elapsed time from <b>startedAt</b>, names the source, and offers one <b>Stop</b>.</p>
<pre id="measure" style="display:none"></pre>
{SCRIPT}
</body></html>"""
    return html


if __name__ == "__main__":
    path = os.path.join(HERE, "states.html")
    with open(path, "w") as fh:
        fh.write(build())
    print(path)
