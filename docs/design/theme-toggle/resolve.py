#!/usr/bin/env python3
"""Reference resolver for DESIGN-theme-toggle.md.

Computes every hex and contrast ratio cited in the spec from the *real* token
literals (float literals copied verbatim from the Swift sources, hex literals
from ColorTokens.swift). Re-run in place; byte-compare report.txt before commit.

Usage: python3 resolve.py > report.txt
"""

def hx(r, g, b):
    """Swift Color(red:green:blue:) float -> painted sRGB byte.

    Banker's rounding (round-half-even), matching ColorTokens.swift's RGB.hex so
    the harness and this resolver can never disagree on a byte.
    """
    def byte(v):
        return int(round(min(1.0, max(0.0, v)) * 255))
    return "#%02X%02X%02X" % (byte(r), byte(g), byte(b))

def rgb(hexstr):
    s = hexstr.lstrip("#")
    return tuple(int(s[i:i+2], 16) / 255 for i in (0, 2, 4))

def lum(c):
    def lin(v):
        return v / 12.92 if v <= 0.04045 else ((v + 0.055) / 1.055) ** 2.4
    return 0.2126 * lin(c[0]) + 0.7152 * lin(c[1]) + 0.0722 * lin(c[2])

def ratio(a, b):
    la, lb = lum(a), lum(b)
    return (max(la, lb) + 0.05) / (min(la, lb) + 0.05)

# ---- real literals, verbatim from source ----
cream_f      = (1.000, 0.980, 0.925)   # Theme.cream (Theme.swift:11)
gold_f       = (0.949, 0.827, 0.596)   # Theme.gold  (Theme.swift:12)
violet_f     = (0.545, 0.435, 0.980)   # Theme.violet (Theme.swift:10)
indigo_L     = (0.353, 0.290, 0.882)   # Theme.indigo light (Theme.swift:16)
indigo_D     = (0.627, 0.549, 1.000)   # Theme.indigo dark
goldink_L    = (0.760, 0.545, 0.176)   # Theme.goldInk light (Theme.swift:17)
goldink_D    = gold_f                  # Theme.goldInk dark
coral_L      = (0.839, 0.286, 0.243)   # Theme.coral light (Theme.swift:18)
coral_D      = (0.949, 0.478, 0.427)   # Theme.coral dark
mint_L       = (0.114, 0.549, 0.455)   # Theme.mint light (Theme.swift:19)
mint_D       = (0.416, 0.847, 0.760)   # Theme.mint dark
onGold_f     = (0.231, 0.165, 0.043)   # Theme.onGold (Theme.swift:78)
candy_f      = (0.937, 0.545, 0.502)   # RecordingView.swift:428 candy base
snowshadow_f = (0.11, 0.08, 0.25)      # SeasonalKit.swift:84

night900 = rgb("#0B0D26")              # ColorTokens Palette.night900
cream    = rgb(hx(*cream_f))
white    = rgb("#FFFFFF")
black    = rgb("#000000")
card_D   = rgb("#242149")              # Surface.cardBase(.dark)

print("== hex of float literals ==")
for name, f in [("Theme.cream", cream_f), ("Theme.gold", gold_f),
                ("Theme.violet", violet_f), ("Theme.indigo light", indigo_L),
                ("Theme.indigo dark", indigo_D), ("Theme.goldInk light", goldink_L),
                ("Theme.coral light", coral_L), ("Theme.coral dark", coral_D),
                ("Theme.mint light", mint_L), ("Theme.mint dark", mint_D),
                ("Theme.onGold", onGold_f), ("candy base", candy_f),
                ("snow shadow", snowshadow_f)]:
    print(f"{name:24s} {hx(*f)}")

print()
print("== proposed ClipPlayerView fixes (glyph-only controls, P3 = 3.0) ==")
# backdrop: the clip player card sits on the app background; measure against
# the card base in both appearances (worst realistic painted backdrop).
pairs = [
    ("play glyph  light  Theme.indigo on white card", rgb(hx(*indigo_L)), white),
    ("play glyph  dark   Theme.indigo on card base",  rgb(hx(*indigo_D)), card_D),
    ("fading text light  Theme.coral  on white card", rgb(hx(*coral_L)),  white),
    ("fading text dark   Theme.coral  on card base",  rgb(hx(*coral_D)),  card_D),
    ("BEFORE: system .indigo #5856D6 on white (approx)", rgb("#5856D6"), white),
]
for name, fg, bg in pairs:
    print(f"{name:52s} {ratio(fg, bg):.2f}:1")

print()
print("== solve: fading-timer ink (11 pt semibold = P1, target 4.5:1) ==")
# Theme.coral light #D6493E measures 4.30:1 on the white card — below P1.
# Same hue, scaled down until the white-card ratio clears 4.5; the dark half
# stays Theme.coral dark (already 5.60:1 on the card base).
base = rgb(hx(*coral_L))
for k in (1.0, 0.95, 0.92, 0.90, 0.88):
    c = tuple(v * k for v in base)
    h = "#%02X%02X%02X" % tuple(round(v * 255) for v in c)
    print(f"coral light x{k:.2f} = {h}  on white {ratio(c, white):.2f}:1")

# The picked light half: #CB453B, expressed as the float triple Theme.adaptive
# takes. Verify the floats paint exactly the picked hex.
coralText_L = (0.796, 0.271, 0.231)
print(f"Theme.coralText light floats {coralText_L} -> {hx(*coralText_L)}")
print(f"Theme.coralText light on white   {ratio(rgb(hx(*coralText_L)), white):.2f}:1")
print(f"Theme.coralText dark  on card    {ratio(rgb(hx(*coral_D)), card_D):.2f}:1")

print()
print("== BEFORE: the two system colors the toggle audit replaces ==")
# SwiftUI .orange / .indigo resolve to the system palette (approximate sRGB):
sys_orange_L, sys_orange_D = rgb("#FF9500"), rgb("#FF9F0A")
sys_indigo_L, sys_indigo_D = rgb("#5856D6"), rgb("#5E5CE6")
print(f".orange light on white card      {ratio(sys_orange_L, white):.2f}:1  (FAIL P1)")
print(f".orange dark  on card base       {ratio(sys_orange_D, card_D):.2f}:1")
print(f".indigo light on white card      {ratio(sys_indigo_L, white):.2f}:1  (off-brand)")
print(f".indigo dark  on card base       {ratio(sys_indigo_D, card_D):.2f}:1  (FAIL P3)")

print()
print("== fixed decorative gradients keep their ink (unchanged values) ==")
gold_stop = rgb(hx(*gold_f))
print(f"Theme.onGold on gold stop        {ratio(rgb(hx(*onGold_f)), gold_stop):.2f}:1")
print(f"white on candy base              {ratio(white, rgb(hx(*candy_f))):.2f}:1  (stripe vs base, decorative)")

print()
print("== seasonal sprig leaves (decorative, both palettes already exist) ==")
for name, h in [("day leafA", "#3F7A5C"), ("night leafA", "#4C8A68"),
                ("berry", "#F6F3E9")]:
    print(f"{name:12s} {h}")

print()
print("== full literal ledger: every off-token Color(red:) in the app ==")
# (file:line, light triple or None, dark triple or None, role)
ledger = [
    ("Theme.swift:11  Theme.cream (fixed)",        cream_f, cream_f),
    ("Theme.swift:12  Theme.gold (fixed)",         gold_f, gold_f),
    ("Theme.swift:10  Theme.violet (fixed)",       violet_f, violet_f),
    ("Theme.swift:56  moon stop0 dark",            (1.0, 0.996, 0.976), None),
    ("Theme.swift:57-59 moon light stops",         (1.000, 0.976, 0.886), None),
    ("Theme.swift:58  moon light stop1",           (0.973, 0.878, 0.694), None),
    ("Theme.swift:59  moon light stop2",           (0.902, 0.741, 0.443), None),
    ("Theme.swift:65  listening stop0 (fixed)",    (1.0, 0.925, 0.851), (1.0, 0.925, 0.851)),
    ("Theme.swift:66  listening stop1 (fixed)",    (1.0, 0.753, 0.663), (1.0, 0.753, 0.663)),
    ("Theme.swift:73  goldGradient stop0 (fixed)", (1.0, 0.965, 0.878), (1.0, 0.965, 0.878)),
    ("Theme.swift:78  Theme.onGold (fixed)",       onGold_f, onGold_f),
    ("Theme.swift:145-147 AppBackground dark",     (0.043, 0.051, 0.149), None),
    ("Theme.swift:146 AppBackground dark stop1",   (0.090, 0.078, 0.243), None),
    ("Theme.swift:147 AppBackground dark stop2",   (0.188, 0.118, 0.388), None),
    ("Theme.swift:148-150 AppBackground light",    (0.980, 0.976, 1.000), None),
    ("Theme.swift:149 AppBackground light stop1",  (0.953, 0.945, 0.996), None),
    ("Theme.swift:150 AppBackground light stop2",  (0.925, 0.914, 0.996), None),
    ("HypnogramChart.swift:465 ribbon dark stop0", (0.055, 0.063, 0.165), None),
    ("HypnogramChart.swift:466 ribbon dark stop1", (0.145, 0.110, 0.357), None),
    ("HypnogramChart.swift:467 ribbon light stop0",(0.957, 0.953, 1.0), None),
    ("HypnogramChart.swift:468 ribbon light stop1",(0.894, 0.882, 0.988), None),
    ("HypnogramChart.swift:473 ribbon star dark",  (1.0, 0.988, 0.953), None),
    ("HypnogramChart.swift:524 cloud shade dark",  (0.72, 0.76, 0.96), None),
    ("HypnogramChart.swift:525 cloud shade light", (0.56, 0.58, 0.86), None),
    ("Starfield.swift:22 star tint dark",          (1.0, 0.988, 0.953), None),
    ("Starfield.swift:26 cross dark",              (0.87, 0.89, 1.0), None),
    ("Starfield.swift:26 cross light",             (0.79, 0.81, 0.95), None),
    ("Starfield.swift:433 cloud shade dark",       (0.72, 0.76, 0.96), None),
    ("Starfield.swift:434 cloud shade light",      (0.56, 0.58, 0.86), None),
    ("Starfield.swift:438 cloud glow light",       (0.60, 0.58, 0.94), None),
    ("RecordingView.swift:428 candy base (fixed)", candy_f, candy_f),
    ("SeasonalKit.swift:84 snow shadow (fixed)",   snowshadow_f, snowshadow_f),
    ("SeasonalKit.swift:117 thread dark",          (0.604, 0.561, 0.431), None),
    ("SeasonalKit.swift:118 thread light",         (0.420, 0.396, 0.322), None),
    ("SeasonalKit.swift:199 day leafA",            (0.235, 0.478, 0.353), None),
    ("SeasonalKit.swift:200 day leafB/C",          (0.184, 0.365, 0.275), None),
    ("SeasonalKit.swift:202 day leafD",            (0.282, 0.522, 0.416), None),
    ("SeasonalKit.swift:203 berry (both)",         (0.965, 0.953, 0.914), (0.965, 0.953, 0.914)),
    ("SeasonalKit.swift:204 day rim",              (0.788, 0.769, 0.706), None),
    ("SeasonalKit.swift:207 night leafA",          (0.298, 0.541, 0.408), None),
    ("SeasonalKit.swift:208 night leafB/C",        (0.224, 0.408, 0.310), None),
    ("SeasonalKit.swift:210 night leafD",          (0.333, 0.584, 0.478), None),
]
for name, l, d in ledger:
    lh = hx(*l) if l else "-"
    dh = hx(*d) if d else "-"
    print(f"{name:46s} L {lh}  D {dh}")