"""Draws the MultiP-latform icon (three stacked phones = several emulators) -> icon.png, AppIcon.icns."""
import os, subprocess, sys, tempfile
from PIL import Image, ImageDraw, ImageFilter

HERE = os.path.dirname(os.path.abspath(__file__))
STOPS = [(0.0, (0x5A, 0x5A, 0x60, 255)), (0.55, (0x24, 0x24, 0x27, 255)), (1.0, (0x07, 0x07, 0x08, 255))]
S = 2048  # drawn at 2x, scaled down for smooth edges

def lerp(a, b, t): return tuple(int(a[i] + (b[i] - a[i]) * t) for i in range(len(a)))

im = Image.new("RGBA", (S, S), (0, 0, 0, 0))
# background: the grey-to-black gradient shared by all Multi apps
tile = Image.new("RGBA", (S, S))
td = ImageDraw.Draw(tile)
for y in range(S):
    t = min(1, max(0, (y - 80) / (S - 160)))
    for (a, ca), (b, cb) in zip(STOPS, STOPS[1:]):
        if a <= t <= b:
            td.line([(0, y), (S, y)], fill=lerp(ca, cb, (t - a) / (b - a)))
            break
mask = Image.new("L", (S, S), 0)
ImageDraw.Draw(mask).rounded_rectangle((80, 80, S - 80, S - 80), radius=440, fill=255)
im.paste(tile, (0, 0), mask)
rim = Image.new("RGBA", (S, S), (0, 0, 0, 0))
ImageDraw.Draw(rim).rounded_rectangle((80, 80, S - 80, S - 80), radius=440, outline=(255, 255, 255, 26), width=8)
im = Image.alpha_composite(im, rim)

def phone(cx, cy, w, h, body, screen, shadow=True):
    global im
    x0, y0, x1, y1 = cx - w // 2, cy - h // 2, cx + w // 2, cy + h // 2
    if shadow:
        sh = Image.new("RGBA", (S, S), (0, 0, 0, 0))
        ImageDraw.Draw(sh).rounded_rectangle((x0 + 20, y0 + 50, x1 + 20, y1 + 50), radius=130, fill=(0, 0, 0, 120))
        im = Image.alpha_composite(im, sh.filter(ImageFilter.GaussianBlur(40)))
    d = ImageDraw.Draw(im)
    d.rounded_rectangle((x0, y0, x1, y1), radius=130, fill=body)
    d.rounded_rectangle((x0 + 46, y0 + 110, x1 - 46, y1 - 110), radius=60, fill=screen)
    d.rounded_rectangle((cx - 70, y0 + 48, cx + 70, y0 + 72), radius=12, fill=screen)

phone(700, 1080, 640, 1180, (112, 112, 117, 255), (40, 40, 43, 255))
phone(1024, 1000, 640, 1180, (176, 176, 180, 255), (52, 52, 56, 255))
phone(1348, 1080, 640, 1180, (255, 255, 255, 255), (20, 20, 22, 255))
d = ImageDraw.Draw(im)
# play triangle on the front screen
cx, cy = 1348, 1080
d.polygon([(cx - 110, cy - 150), (cx - 110, cy + 150), (cx + 150, cy)], fill=(255, 255, 255, 255))

out = im.resize((1024, 1024), Image.LANCZOS)
out.save(os.path.join(HERE, "icon.png"))
with tempfile.TemporaryDirectory() as t:
    iset = os.path.join(t, "AppIcon.iconset"); os.mkdir(iset)
    for s in (16, 32, 128, 256, 512):
        out.resize((s, s), Image.LANCZOS).save(f"{iset}/icon_{s}x{s}.png")
        out.resize((s * 2, s * 2), Image.LANCZOS).save(f"{iset}/icon_{s}x{s}@2x.png")
    subprocess.run(["iconutil", "-c", "icns", iset, "-o", os.path.join(HERE, "AppIcon.icns")], check=True)
print("icon.png, AppIcon.icns")
