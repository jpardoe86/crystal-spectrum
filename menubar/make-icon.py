"""Turns a square icon render (a rounded square on a plain light background) into menubar/AppIcon.icns.

Usage: uv run --with pillow --with numpy python menubar/make-icon.py <render.png>
It finds the rounded square, cuts it out with a clean transparent edge, sizes it to Apple's icon grid
(824 px body in a 1024 px canvas) and writes every size macOS needs.
"""
import os, shutil, subprocess, sys, tempfile
import numpy as np
from PIL import Image, ImageDraw

src = Image.open(sys.argv[1]).convert('RGB')
a = np.asarray(src).astype(int)
bg = a[4, 4]
# The icon body is everything clearly different from the corner background colour.
diff = np.abs(a - bg).sum(axis=2) > 60
rows, cols = np.where(diff.any(axis=1))[0], np.where(diff.any(axis=0))[0]
top, bottom, left, right = rows[0], rows[-1], cols[0], cols[-1]
# Ignore the soft drop shadow under the icon: use the width, which the shadow does not widen, for the height too.
size = right - left
body = src.crop((left, top, left + size, top + size))

BODY, CANVAS, RADIUS = 824, 1024, 185
body = body.resize((BODY, BODY), Image.LANCZOS)
mask = Image.new('L', (BODY * 4, BODY * 4), 0)
ImageDraw.Draw(mask).rounded_rectangle([0, 0, BODY * 4 - 1, BODY * 4 - 1], RADIUS * 4, fill=255)
mask = mask.resize((BODY, BODY), Image.LANCZOS)
icon = Image.new('RGBA', (CANVAS, CANVAS), (0, 0, 0, 0))
off = (CANVAS - BODY) // 2
# Take only the inside of the render, so its own rim, shadow and corners never show.
k = int(BODY * 0.045)
crop = body.crop((k, k, BODY - k, BODY - k)).resize((BODY, BODY), Image.LANCZOS)
icon.paste(crop, (off, off), mask)

here = os.path.dirname(os.path.abspath(__file__))
icon.save(os.path.join(here, 'AppIcon.png'))
tmp = tempfile.mkdtemp()
iconset = os.path.join(tmp, 'AppIcon.iconset')
os.mkdir(iconset)
for s in (16, 32, 128, 256, 512):
    icon.resize((s, s), Image.LANCZOS).save(f'{iconset}/icon_{s}x{s}.png')
    icon.resize((s * 2, s * 2), Image.LANCZOS).save(f'{iconset}/icon_{s}x{s}@2x.png')
subprocess.run(['iconutil', '-c', 'icns', iconset, '-o', os.path.join(here, 'AppIcon.icns')], check=True)
shutil.rmtree(tmp)
print('Wrote', os.path.join(here, 'AppIcon.icns'))
