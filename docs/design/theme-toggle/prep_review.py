#!/usr/bin/env python3
"""Downscale 2x frames to 1x and crop review regions (vision path prefers small)."""
from PIL import Image
import os

d = os.path.dirname(os.path.abspath(__file__))
for name in ("light-390", "dark-390", "ax5-320-menu", "THEME-SHEET"):
    p = os.path.join(d, name + "@2x.png")
    im = Image.open(p)
    print(name, im.size)
    im.resize((im.width // 2, im.height // 2), Image.LANCZOS).save(os.path.join(d, name + "@1x.png"))

# crops at 1x: appearance row region (y around section 4) for light and dark
for name in ("light-390", "dark-390"):
    im = Image.open(os.path.join(d, name + "@1x.png"))
    w, h = im.size
    im.crop((0, 380, w, 560)).save(os.path.join(d, name + "-appearance-1x.png"))
    im.crop((0, h - 160, w, h)).save(os.path.join(d, name + "-bar-1x.png"))
im = Image.open(os.path.join(d, "ax5-320-menu@1x.png"))
w, h = im.size
im.crop((0, 230, w, 470)).save(os.path.join(d, "ax5-320-menu-row-1x.png"))
print("crops done")