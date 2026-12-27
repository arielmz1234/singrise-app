"""Draws the app icon: the sun coming up as a microphone. Run: python tools/make_icon.py"""
import json, os
from PIL import Image, ImageDraw, ImageFilter
S = 2048
here = os.path.join(os.path.dirname(__file__), '..', 'App', 'Resources', 'Assets.xcassets')
stops = [(0, (10, 24, 48)), (.42, (30, 62, 110)), (.72, (255, 107, 74)), (1, (255, 176, 88))]
def sky(y):
    for (a, c), (b, d) in zip(stops, stops[1:]):
        if y <= b: k = (y - a) / (b - a); return tuple(round(p + (q - p) * k) for p, q in zip(c, d))
bg = Image.new('RGB', (1, S)); [bg.putpixel((0, y), sky(y / (S - 1))) for y in range(S)]
im = bg.resize((S, S))
cx, cy, r = S // 2, 800, 470
glow = Image.new('L', (S, S), 0); ImageDraw.Draw(glow).ellipse((cx - 640, cy - 640, cx + 640, cy + 640), fill=130)
im.paste((255, 170, 80), mask=glow.filter(ImageFilter.GaussianBlur(170)))
d = ImageDraw.Draw(im)
ink = (12, 24, 44)
d.polygon([(cx - 250, 1230), (cx + 250, 1230), (cx + 120, S + 10), (cx - 120, S + 10)], fill=ink)
sun = Image.new('L', (S, S), 0); ImageDraw.Draw(sun).ellipse((cx - r, cy - r, cx + r, cy + r), fill=255)
face = Image.new('RGB', (S, S), (255, 211, 92)); f = ImageDraw.Draw(face)
for i, y in enumerate(range(cy - r + 190, cy + r, 150)): f.rectangle((0, y, S, y + 26 + i * 9), fill=(255, 133, 74))
im.paste(face, mask=sun)
d.rounded_rectangle((cx - 400, 1165, cx + 400, 1315), 75, fill=(255, 246, 230))
icon = os.path.join(here, 'AppIcon.appiconset'); os.makedirs(icon, exist_ok=True)
im.resize((1024, 1024), Image.LANCZOS).save(os.path.join(icon, 'icon.png'))
info = {'author': {'author': 'xcode', 'version': 1}}['author']
json.dump({'images': [{'filename': 'icon.png', 'idiom': 'universal', 'platform': 'ios', 'size': '1024x1024'}], 'info': info}, open(os.path.join(icon, 'Contents.json'), 'w'), indent=1)
json.dump({'info': info}, open(os.path.join(here, 'Contents.json'), 'w'), indent=1)
c = os.path.join(here, 'Night.colorset'); os.makedirs(c, exist_ok=True)
json.dump({'colors': [{'idiom': 'universal', 'color': {'color-space': 'srgb', 'components': {'red': '0.031', 'green': '0.071', 'blue': '0.129', 'alpha': '1.000'}}}], 'info': info}, open(os.path.join(c, 'Contents.json'), 'w'), indent=1)
