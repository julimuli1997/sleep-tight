"""Single source of truth for DESIGN-color-and-contrast.md (t_244fae69).

Final rules: text T=4.5 (7.0 under Increase Contrast), solve margin +0.10,
pills painted OPAQUE over the nominal card token, borders solved against the
surface in the direction away from it.
Emits report.txt + matrix.json (the HTML sheet renders from the same JSON).
"""
import math, json, os
HERE = os.path.dirname(os.path.abspath(__file__))

def s2l(c): return c/12.92 if c <= 0.04045 else ((c+0.055)/1.055)**2.4
def l2s(c):
    c = max(0.0, min(1.0, c))
    return 12.92*c if c <= 0.0031308 else 1.055*c**(1/2.4)-0.055
def lum(c):
    r,g,b = (s2l(v) for v in c); return 0.2126*r+0.7152*g+0.0722*b
def cr(a,b):
    la,lb = lum(a),lum(b); hi,lo = max(la,lb),min(la,lb); return (hi+0.05)/(lo+0.05)
def over(fg,a,bg): return tuple(a*f+(1-a)*b for f,b in zip(fg,bg))
def hexs(c): return "#"+"".join(f"{round(max(0,min(1,v))*255):02X}" for v in c)
def rgb(h):
    h=h.lstrip("#"); return tuple(int(h[i:i+2],16)/255 for i in (0,2,4))

def rgb2oklab(c):
    r,g,b=(s2l(v) for v in c)
    l=0.4122214708*r+0.5363325363*g+0.0514459929*b
    m=0.2119034982*r+0.6806995451*g+0.1073969566*b
    s=0.0883024619*r+0.2817188376*g+0.6299787005*b
    l,m,s=(math.copysign(abs(v)**(1/3),v) for v in (l,m,s))
    return (0.2104542553*l+0.7936177850*m-0.0040720468*s,
            1.9779984951*l-2.4285922050*m+0.4505937099*s,
            0.0259040371*l+0.7827717662*m-0.8086757660*s)
def oklab2rgb(lab):
    L,a,b=lab
    l=(L+0.3963377774*a+0.2158037573*b)**3
    m=(L-0.1055613458*a-0.0638541728*b)**3
    s=(L-0.0894841775*a-1.2914855480*b)**3
    return (l2s(4.0767416621*l-3.3077115913*m+0.2309699292*s),
            l2s(-1.2684380046*l+2.6097574011*m-0.3413193965*s),
            l2s(-0.0041960863*l-0.7034186147*m+1.7076147010*s))
def ing(c,eps=0.002): return all(-eps<=v<=1+eps for v in c)
def oklch(c):
    L,a,b=rgb2oklab(c); return L,math.hypot(a,b),math.degrees(math.atan2(b,a))%360
def from_oklch(L,C,H):
    rad=math.radians(H)
    for i in range(61):
        cc=C*(1-i/60)
        v=oklab2rgb((L,cc*math.cos(rad),cc*math.sin(rad)))
        if ing(v): return tuple(max(0,min(1,x)) for x in v)
    return (1,1,1) if L>0.5 else (0,0,0)

NIGHT=rgb("#0B0D26"); CREAM=rgb("#FFFAEC"); NIGHT_MID=rgb("#17143E")
CORAL_D=rgb("#F27A6D")
CARD_LIGHT=(1.0,1.0,1.0)
CARD_DARK=rgb("#242149")
WASH_LIGHT_TOP=rgb("#FAF9FF")
BLOOM_CARD=rgb("#614EA3")

def shade(hue, base, target, direction):
    """Move L in OKLCH to the nearest value that reaches `target` against `base`."""
    L0,C0,H0=oklch(hue); lo,hi=(0.0,L0) if direction=="dark" else (L0,1.0); best=None
    for _ in range(50):
        mid=(lo+hi)/2; c=from_oklch(mid,C0,H0)
        if cr(c,base)>=target:
            best=c
            if direction=="dark": lo=mid
            else: hi=mid
        else:
            if direction=="dark": hi=mid
            else: lo=mid
    return best or (NIGHT if direction=="dark" else CREAM)

MARGIN=0.10
def away(surface): return "light" if lum(surface) < 0.18 else "dark"

def border_for(hue, surface, T=3.0):
    return shade(hue, surface, T+MARGIN, away(surface))

def tonal(hue, surface, alpha=0.14, T=4.5, interactive=False, ic=False, glass_cream=False):
    fill=over(hue,alpha,surface)
    cands=[("hue",hue),("hue.shade",shade(hue,fill,T+MARGIN,away(fill)))]
    if not glass_cream:
        cands.append(("ink.primary",NIGHT if lum(fill)>0.18 else CREAM))
    for n,ink in cands:
        if cr(ink,fill)>=T:
            border=border_for(hue,surface,4.0 if ic else 3.0) if (interactive or ic) else None
            return dict(kind="tonal",fill=fill,ink=ink,src=n,ratio=cr(ink,fill),
                        border=border,alpha=alpha)
    g=over(hue,0.24,surface)
    ink=CREAM if glass_cream else max([NIGHT,CREAM],key=lambda c:cr(c,g))
    d=dict(kind="glass",fill=g,ink=ink,src="cream" if glass_cream else "extreme",
           ratio=cr(ink,g),border=hue,alpha=0.24)
    if d["ratio"]>=T: return d
    # §4.5's last step: a mid-tone surface with a light hue makes a fill no brand ink can
    # carry (gold at 22 % on the field is 6.54:1 under Increase Contrast), so the fill goes.
    return outline(hue,surface,T,ic=ic)

def glass(hue, surface, T=4.5, border=None, ink=None):
    g=over(hue,0.24,surface)
    ink=ink or max([NIGHT,CREAM],key=lambda c:cr(c,g))
    return dict(kind="glass",fill=g,ink=ink,src="extreme",ratio=cr(ink,g),
                border=border or hue,alpha=0.24)

def outline(hue, surface, T=4.5, ic=False):
    """No fill, the surface's own ink, the hue kept only in the edge. Always solvable."""
    extreme=max([NIGHT,CREAM],key=lambda c:cr(c,surface))
    ink=extreme if cr(extreme,surface)>=T else shade(extreme,surface,T+MARGIN,away(surface))
    return dict(kind="outline",fill=None,ink=ink,src="outline",ratio=cr(ink,surface),
                border=border_for(hue,surface,4.0 if ic else 3.0),alpha=1.0)

def solid(hue, surface, T=4.5, glass_cream=False):
    """Filled control. Only the two brand inks may sit on a solid fill: no hue
    shading, because a shaded mid-tone label on a mid-tone fill is not a button."""
    ink=max([NIGHT,CREAM],key=lambda c:cr(c,hue))
    if cr(ink,hue)>=T:
        return dict(kind="solid",fill=hue,ink=ink,src="extreme",ratio=cr(ink,hue),
                    border=None,alpha=1.0)
    return glass(hue,surface,T,ink=CREAM if glass_cream else None)

LIGHT={"mint":rgb("#1D8C74"),"goldInk":rgb("#C28B2D"),"coral":rgb("#D6493E"),"indigo":rgb("#5A4AE1")}
DARK={"mint":rgb("#6AD8C2"),"goldInk":rgb("#F2D398"),"coral":rgb("#F27A6D"),"indigo":rgb("#A08CFF")}
LABEL={"mint":"good / excellent","goldInk":"fair","coral":"low / recording","indigo":"indigo"}

report=[]
def P(s=""):
    report.append(s); print(s)

M={"light":{},"dark":{},"sites":[],"widget":[],"start":[],"bands":{}, "surfaces":{}}

P("SURFACES  card.light %s  card.dark %s  wash %s  bloom-card %s"%(
  hexs(CARD_LIGHT),hexs(CARD_DARK),hexs(WASH_LIGHT_TOP),hexs(BLOOM_CARD)))
M["surfaces"]={"cardLight":hexs(CARD_LIGHT),"cardDark":hexs(CARD_DARK),
               "washLight":hexs(WASH_LIGHT_TOP),"bloomCard":hexs(BLOOM_CARD)}

P("\n== 1. StatusPill BEFORE (ink = hue, fill = hue@0.14 painted over card) ==")
for sc,surf,pal in (("light",CARD_LIGHT,LIGHT),("dark",CARD_DARK,DARK)):
    M[sc]["before"]={}
    for k,h in pal.items():
        f=over(h,0.14,surf); r=cr(h,f)
        M[sc]["before"][k]={"fill":hexs(f),"ink":hexs(h),"ratio":round(r,2),"pass":r>=4.5}
        P(f"before {sc:5s} {k:7s} ({LABEL[k]:18s}) fill {hexs(f)} ink {hexs(h)} {r:5.2f}:1  {'PASS' if r>=4.5 else 'FAIL'}")

P("\n== 2. StatusPill AFTER (tonal resolver, T=4.5) ==")
for sc,surf,pal in (("light",CARD_LIGHT,LIGHT),("dark",CARD_DARK,DARK)):
    M[sc]["after"]={}
    for k,h in pal.items():
        d=tonal(h,surf); M[sc]["after"][k]={**d,"fill":hexs(d["fill"]),"ink":hexs(d["ink"]),
                                            "ratio":round(d["ratio"],2),"border":hexs(d["border"]) if d["border"] else None}
        P(f"after  {sc:5s} {k:7s} fill {hexs(d['fill'])} ink {hexs(d['ink'])} {d['ratio']:5.2f}:1 [{d['src']}]"
          +(f" border {hexs(d['border'])}" if d["border"] else ""))

P("\n== 3. AFTER under Increase Contrast (T=7.0, 1.5 pt hairline) ==")
for sc,surf,pal in (("light",CARD_LIGHT,LIGHT),("dark",CARD_DARK,DARK)):
    M[sc]["inc"]={}
    for k,h in pal.items():
        d=tonal(h,surf,0.14,7.0,ic=True)
        M[sc]["inc"][k]={"fill":hexs(d["fill"]),"ink":hexs(d["ink"]),"ratio":round(d["ratio"],2),
                         "border":hexs(d["border"]) if d["border"] else None}
        P(f"inc    {sc:5s} {k:7s} fill {hexs(d['fill'])} ink {hexs(d['ink'])} {d['ratio']:5.2f}:1 [{d['src']}]"
          +(f" border {hexs(d['border'])}" if d["border"] else ""))

P("\n== 4. Other app sites ==")
FIELD_LIGHT=over((0,0,0),0.035,CARD_LIGHT)
FIELD_DARK=over((1,1,1),0.07,CARD_DARK)
sites=[
 ("zoom pill, active", rgb("#8B6FFA"), (1,1,1), solid(rgb("#5A4AE1"),CARD_LIGHT)),
 ("error card, coral@0.12", over(rgb("#D6493E"),0.12,CARD_LIGHT), rgb("#D6493E"), tonal(rgb("#D6493E"),CARD_LIGHT,0.12)),
 ("self-report, selected", over(rgb("#C28B2D"),0.22,CARD_LIGHT), rgb("#C28B2D"), tonal(rgb("#C28B2D"),CARD_LIGHT,0.22,interactive=True)),
 ("finding citation, @0.16", over(rgb("#C28B2D"),0.16,CARD_LIGHT), rgb("#C28B2D"), tonal(rgb("#C28B2D"),CARD_LIGHT,0.16,interactive=True)),
 ("history citation, accent@0.15", over(rgb("#007AFF"),0.15,CARD_LIGHT), rgb("#007AFF"), tonal(rgb("#5A4AE1"),CARD_LIGHT,0.15,interactive=True)),
 ("sounds category circle", over(rgb("#C28B2D"),0.15,CARD_LIGHT), rgb("#C28B2D"), tonal(rgb("#C28B2D"),CARD_LIGHT,0.15)),
 ("soft button, indigo@0.10", over(rgb("#5A4AE1"),0.10,CARD_LIGHT), rgb("#5A4AE1"), tonal(rgb("#5A4AE1"),CARD_LIGHT,0.10,interactive=True)),
 # The scrub card's event chips: gold @0.14 with the ink inherited, on the *field* the row
 # draws (a card base would record a ratio the phone never paints).
 ("scrub chip, gold@0.14 on field", over(rgb("#C28B2D"),0.14,FIELD_LIGHT), NIGHT, tonal(rgb("#C28B2D"),FIELD_LIGHT,0.15,interactive=True)),
]
for label,bf,ink,d in sites:
    before=cr(ink,bf) if ink else None
    M["sites"].append({"label":label,"before_fill":hexs(bf),"before_ink":hexs(ink),"before_ratio":round(before,2),
                       "after":{**d,"fill":hexs(d["fill"]),"ink":hexs(d["ink"]),"ratio":round(d["ratio"],2),
                                "border":hexs(d["border"]) if d["border"] else None}})
    P(f"{label:32s} before {hexs(bf)} / {hexs(ink)} {before:5.2f}:1 -> after {hexs(d['fill'])} / {hexs(d['ink'])} {d['ratio']:5.2f}:1 {d['kind']}")

P("\n== 4b. The scrub card's chips on the field (T=4.5 and T=7.0) ==")
M["scrubChip"]={}
for name,surf in (("light",FIELD_LIGHT),("dark",FIELD_DARK)):
    gold=rgb("#C28B2D") if name=="light" else rgb("#F2D398")
    M["scrubChip"][name]={}
    for T in (4.5,7.0):
        d=tonal(gold,surf,0.15,T,interactive=True,ic=T>4.5)
        M["scrubChip"][name][str(T)]={"fill":hexs(d["fill"]),"ink":hexs(d["ink"]),"ratio":round(d["ratio"],2),
                                       "border":hexs(d["border"]) if d["border"] else None,
                                       "border_ratio":round(cr(d["border"],surf),2) if d["border"] else None}
        P(f"{name:5s} T={T} fill {hexs(d['fill'])} ink {hexs(d['ink'])} {d['ratio']:5.2f}:1 [{d['src']}]"
          +(f" border {hexs(d['border'])} {cr(d['border'],surf):5.2f}:1" if d["border"] else ""))

# The mid-tone limit — why the field could not simply be declared "supported". A light hue at
# 22 % on the night's field makes a fill that neither brand ink carries, so the fill goes.
d=tonal(rgb("#F2D398"),FIELD_DARK,0.22,7.0,interactive=True,ic=True)
M["scrubChip"]["outline"]={"kind":d["kind"],"fill":hexs(d["fill"]) if d["fill"] else None,
                           "ink":hexs(d["ink"]),"ratio":round(d["ratio"],2),
                           "border":hexs(d["border"]) if d["border"] else None}
P(f"dark  T=7.0 selected(gold) on the field -> {d['kind']} "
  f"{'no fill' if not d['fill'] else hexs(d['fill'])} + {hexs(d['ink'])} {d['ratio']:5.2f}:1"
  +(f" border {hexs(d['border'])}" if d["border"] else ""))

P("\n== 5. Widget stop (solid role, night surface #17143E) ==")
custom={"Match moon (default)":CORAL_D,"Preset Indigo":rgb("#A08CFF"),"Preset Gold":rgb("#F2D398"),
        "Preset Mint":rgb("#6AD8C2"),"Preset Violet":rgb("#8B6FFA"),
        "Custom #F0E6C8":rgb("#F0E6C8"),"Custom #4C3A8A":rgb("#4C3A8A"),
        "Custom #7A7A7A":rgb("#7A7A7A"),"Pure white":(1,1,1),"Pure black":(0,0,0),
        "Equal to night":NIGHT_MID}
for T in (4.5,7.0):
    for k,v in custom.items():
        d=solid(v,NIGHT_MID,T,glass_cream=True)
        M["widget"].append({"t":T,"label":k,"fill":hexs(d["fill"]),"ink":hexs(d["ink"]),
                            "ratio":round(d["ratio"],2),"kind":d["kind"],
                            "border":hexs(d["border"]) if d["border"] else None})
        P(f"T={T} {k:20s} fill {hexs(d['fill'])} ink {hexs(d['ink'])} {d['ratio']:5.2f}:1 {d['kind']}"
          +(f" border {hexs(d['border'])}" if d["border"] else ""))

P("\n== 6. Widget start role (cream@0.10, cream ink) ==")
for label,bg in (("night top","#0B0D26"),("night bottom","#301E63")):
    f=over(CREAM,0.10,rgb(bg))
    M["start"].append({"label":label,"bg":bg,"fill":hexs(f),"ratio":round(cr(CREAM,f),2)})
    P(f"{label:12s} fill {hexs(f)} cream {cr(CREAM,f):5.2f}:1  (selected @0.18 -> {hexs(over(CREAM,0.18,rgb(bg)))} {cr(CREAM,over(CREAM,0.18,rgb(bg))):5.2f}:1)")

P("\n== 7. Solid failure band with the two brand inks ==")
ln,lc=lum(NIGHT),lum(CREAM)
for T in (4.5,7.0):
    lo=T*(ln+0.05)-0.05; hi=(lc+0.05)/T-0.05
    M["bands"][T]={"lo":round(hi,3),"hi":round(lo,3),"width":round(max(0,lo-hi),3)}
    P(f"T={T}: band L* ({hi:.3f}, {lo:.3f}) width {max(0,lo-hi):.3f}")

P("\n== 8. Borders solved at 3:1 against the light wash ==")
for k,h in LIGHT.items():
    b=border_for(h,WASH_LIGHT_TOP,3.0)
    P(f"{k:7s} {hexs(b)} on wash {cr(b,WASH_LIGHT_TOP):5.2f}:1   (hairline token)")

P("\n== 9. Opaque fill vs live alpha at the bright bloom (why opaque) ==")
for k in ("coral","mint","goldInk"):
    live=over(DARK[k],0.14,BLOOM_CARD); tok=over(DARK[k],0.14,CARD_DARK)
    P(f"{k:7s} live {hexs(live)} ink {cr(DARK[k],live):4.2f}:1  |  opaque {hexs(tok)} ink {cr(DARK[k],tok):4.2f}:1")

P("\n== 10. States (light card) ==")
FIELD_LIGHT=over((0,0,0),0.035,CARD_LIGHT)
FIELD_DARK=over((1,1,1),0.07,CARD_DARK)
SEC={"light":rgb("#6E6E73"),"dark":rgb("#AEAEB2")}
st={}
for name,surf,sec in (("light",CARD_LIGHT,SEC["light"]),("dark",CARD_DARK,SEC["dark"])):
    field=FIELD_LIGHT if name=="light" else FIELD_DARK
    rest=tonal(rgb("#5A4AE1") if name=="light" else rgb("#A08CFF"),surf,0.14,interactive=True)
    sel=tonal(rgb("#5A4AE1") if name=="light" else rgb("#A08CFF"),surf,0.22,interactive=True)
    dis={"fill":field,"ink":sec,"ratio":cr(sec,field),"border":None}
    st[name]={"field":hexs(field),"rest":{**rest,"fill":hexs(rest["fill"]),"ink":hexs(rest["ink"]),
              "ratio":round(rest["ratio"],2),"border":hexs(rest["border"]) if rest["border"] else None},
              "selected":{**sel,"fill":hexs(sel["fill"]),"ink":hexs(sel["ink"]),
              "ratio":round(sel["ratio"],2),"border":hexs(sel["border"]) if sel["border"] else None},
              "disabled":{**dis,"fill":hexs(dis["fill"]),"ink":hexs(dis["ink"]),"ratio":round(dis["ratio"],2),"border":None}}
    for k in ("rest","selected","disabled"):
        v=st[name][k]
        P(f"{name:5s} {k:9s} fill {v['fill']} ink {v['ink']} {v['ratio']:5.2f}:1"+ (f" border {v['border']}" if v["border"] else ""))
M["states"]=st

P("\n== 11. Disabled primary CTA today vs rule ==")
for name,base in (("light",WASH_LIGHT_TOP),("dark",CARD_DARK)):
    for stopnm,s in (("indigo",rgb("#5A4AE1")),("violet",rgb("#8B6FFA"))):
        f=over(s,0.45,base)
        P(f"before disabled {name:5s} {stopnm:6s} fill {hexs(f)} white {cr((1,1,1),f):5.2f}:1")
    f=FIELD_LIGHT if name=="light" else FIELD_DARK
    ink=SEC[name]
    P(f"after  disabled {name:5s} fill {hexs(f)} ink {hexs(ink)} {cr(ink,f):5.2f}:1")

P("\n== 12. Token values used in the document ==")
RAISED_DARK=over((1,1,1),0.085,CARD_DARK)
CANVAS_LIGHT_BOTTOM=rgb("#ECE9FE")
P(f"Surface.raised dark  {hexs(RAISED_DARK)}  (white@0.085 over cardBase)")
P(f"Surface.canvas light  #FAF9FF -> {hexs(CANVAS_LIGHT_BOTTOM)}")
P(f"night.700 {hexs(rgb('#301E63'))}   night.800 {hexs(NIGHT_MID)}   night.900 {hexs(NIGHT)}")
P(f"Line.neutral light ink@0.50 {hexs(over(NIGHT,0.50,CARD_LIGHT))} vs card {cr(over(NIGHT,0.50,CARD_LIGHT),CARD_LIGHT):5.2f}:1")
P(f"Line.neutral dark  ink@0.40 {hexs(over(CREAM,0.40,CARD_DARK))} vs card {cr(over(CREAM,0.40,CARD_DARK),CARD_DARK):5.2f}:1")
P(f"CTA white on indigo stop {cr((1,1,1),rgb('#5A4AE1')):5.2f}:1 ; on violet stop {cr((1,1,1),rgb('#8B6FFA')):5.2f}:1")
P(f"glass worst (pure white hue @0.24 over night) cream ink {cr(CREAM,over((1,1,1),0.24,NIGHT_MID)):5.2f}:1")
M["tokens"]={"raisedDark":hexs(RAISED_DARK),"canvasLightBottom":hexs(CANVAS_LIGHT_BOTTOM),
             "night700":"#301E63","lineNeutralLight":hexs(over(NIGHT,0.50,CARD_LIGHT)),
             "lineNeutralDark":hexs(over(CREAM,0.40,CARD_DARK)),
             "lineNeutralLightRatio":round(cr(over(NIGHT,0.50,CARD_LIGHT),CARD_LIGHT),2),
             "lineNeutralDarkRatio":round(cr(over(CREAM,0.40,CARD_DARK),CARD_DARK),2),
             "ctaIndigoRatio":round(cr((1,1,1),rgb('#5A4AE1')),2),
             "ctaVioletRatio":round(cr((1,1,1),rgb('#8B6FFA')),2),
             "glassWorstCream":round(cr(CREAM,over((1,1,1),0.24,NIGHT_MID)),2)}

P("\n== 13. Interactive borders, solved against cardBase ==")
M["borders"]={}
for name,surf,pal in (("light",CARD_LIGHT,LIGHT),("dark",CARD_DARK,DARK)):
    M["borders"][name]={}
    for k,h in pal.items():
        b3=border_for(h,surf,3.0); b4=border_for(h,surf,4.0)
        M["borders"][name][k]={"t3":hexs(b3),"r3":round(cr(b3,surf),2),
                               "t4":hexs(b4),"r4":round(cr(b4,surf),2)}
        P(f"{name:5s} {k:7s} 3.0 -> {hexs(b3)} {cr(b3,surf):5.2f}:1   4.0 -> {hexs(b4)} {cr(b4,surf):5.2f}:1")

P("\n== 14. Floating tab bar (a material, measured) ==")
# `.ultraThinMaterial` is a grey veil: darker than the backdrop by day, lighter than it by
# night. A model built from AppBackground alone (background stop + our tint) predicts
# #F5F3FE / #231849 — wrong in the direction that flatters the inks. So the fill is measured
# on a capture instead: iPhone 17 simulator, iOS 27.2, 1206x2622 still, capsule at
# x 62..1140 / y 2338..2496, glyph-free band y 2344..2356 sampled in 48 px patches.
#   light  #EFEEF6 (x 360) .. #ECEBF5 (x 1040)   worst for a dark ink = #ECEBF5
#   night  #251F3F (x 360) .. #2C264A (x 1040)   worst for a light ink = #2C264A
# The labels are solved against the worse of that patch and the app's own field surface
# (`Surface.field`, the lightest thing it paints behind the bar), because one still only
# pins one state of a composite that moves with what scrolls under it. The tint is pinned
# next to the fill: change the tint and the capture has to be retaken.
BAR_TINT={"light":((1,1,1),0.45),"dark":(rgb("#181434"),0.55)}
IDLE={"light":(0.478,0.447,0.620),"dark":(0.612,0.573,0.784)}
BAR_MEASURED={"light":rgb("#ECEBF5"),"dark":rgb("#2C264A")}
BAR_FIELD={"light":FIELD_LIGHT,"dark":FIELD_DARK}
BAR_FILL={}
for name in ("light","dark"):
    measured=BAR_MEASURED[name]; field=BAR_FIELD[name]; shipped=IDLE[name]
    BAR_FILL[name]=field if cr(shipped,field) < cr(shipped,measured) else measured
M["bar"]={}
for name in ("light","dark"):
    fill=BAR_FILL[name]; shipped=IDLE[name]; tint,a=BAR_TINT[name]
    M["bar"][name]={"fill":hexs(fill),"tint":hexs(tint),"tintAlpha":a,
                    "measured":hexs(BAR_MEASURED[name]),
                    "shippedInk":hexs(shipped),"shippedRatio":round(cr(shipped,fill),2)}
    P(f"{name:5s} fill {hexs(fill)}  tint {hexs(tint)}@{a}  (capture {hexs(BAR_MEASURED[name])})")
    P(f"{name:5s} idle shipped {hexs(shipped)} {cr(shipped,fill):5.2f}:1")
    for T in (4.5,7.0):
        ink=shipped if cr(shipped,fill)>=T else shade(shipped,fill,T+MARGIN,away(fill))
        M["bar"][name][str(T)]={"ink":hexs(ink),"ratio":round(cr(ink,fill),2)}
        P(f"{name:5s} T={T}: ink {hexs(ink)} {cr(ink,fill):5.2f}:1")
    active=solid(rgb("#5A4AE1"),CARD_LIGHT if name=="light" else CARD_DARK,4.5)
    M["bar"][name]["active"]={"fill":hexs(active["fill"]),"ink":hexs(active["ink"]),
                              "ratio":round(active["ratio"],2)}
    P(f"{name:5s} active slot (zoomActive role) fill {hexs(active['fill'])} ink {hexs(active['ink'])} {active['ratio']:5.2f}:1")
# What the selected slot painted before: cream on `Theme.accent`'s two stops. Not a measured
# number — a derivation, and enough on its own: a gradient cannot answer a target, and its
# violet end was already 3.50:1 under a 9.5 pt label.
M["bar"]["replaced"]={"indigoStop":round(cr(CREAM,rgb("#5A4AE1")),2),
                      "violetStop":round(cr(CREAM,rgb("#8B6FFA")),2)}
P(f"what it replaced: cream on the accent gradient {cr(CREAM,rgb('#5A4AE1')):5.2f}:1 at the indigo "
  f"stop, {cr(CREAM,rgb('#8B6FFA')):5.2f}:1 at the violet one")

json.dump(M,open(os.path.join(HERE,"matrix.json"),"w"),indent=1)
open(os.path.join(HERE,"report.txt"),"w").write("\n".join(report)+"\n")
print("\nwrote matrix.json + report.txt")
