"""Desert Social Club artwork generator ("Horizon Ledger", see design/horizon-ledger.md).

Draws a low sun over an East Valley ridge as fine ruled lines, then writes:
  public/art/sunset-wide.webp     2400x1350  event hero, desktop
  public/art/sunset-900.webp       900x1125  event hero, phone; home card
  public/art/og-sunset-social.png 1200x630   event share image
  public/og.png                   1200x630   site share image
  design/out/sunset-social-post.png  1080x1350  Instagram post
  design/out/sunset-social-story.png 1080x1920  Instagram story

Run from the repository root:  python3 design/art.py
Needs Pillow and numpy. Deterministic: the same code gives the same images.
"""

import math
import os
import random

import numpy as np
from PIL import Image, ImageDraw, ImageFont

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
FONTS = os.path.join(ROOT, 'src', 'assets', 'fonts')

INK = (13, 13, 12)
LAND = (17, 15, 14)
BONE = (239, 234, 225)
SAND = (180, 171, 156)
COPPER = (201, 133, 82)

# Sky temperature curve: 0 = top of frame, 1 = horizon.
SKY = [
    (0.00, (13, 13, 12)),
    (0.45, (22, 18, 16)),
    (0.70, (44, 28, 21)),
    (0.84, (92, 52, 32)),
    (0.93, (160, 94, 56)),
    (0.985, (222, 168, 118)),
    (1.00, (236, 205, 168)),
]

SS = 2  # supersampling factor


def lerp(a, b, t):
    return a + (b - a) * t


def curve(stops, t):
    t = min(max(t, 0.0), 1.0)
    for (t0, c0), (t1, c1) in zip(stops, stops[1:]):
        if t <= t1:
            u = (t - t0) / (t1 - t0) if t1 > t0 else 0
            u = u * u * (3 - 2 * u)
            return tuple(lerp(c0[i], c1[i], u) for i in range(3))
    return stops[-1][1]


def ridge_profile(n, seed=7):
    """A long massif with a flat crown and one needle, loosely after the
    Superstition Mountains seen from the East Valley. Returns heights 0..1."""
    keys = [
        (0.00, 0.10), (0.08, 0.16), (0.16, 0.30), (0.22, 0.44), (0.27, 0.52),
        (0.33, 0.58), (0.40, 0.60), (0.47, 0.57), (0.52, 0.62), (0.540, 0.70), (0.553, 0.88),
        (0.561, 0.98), (0.566, 0.94), (0.571, 0.97), (0.580, 0.80), (0.60, 0.62), (0.66, 0.50), (0.72, 0.36),
        (0.78, 0.22), (0.86, 0.16), (0.93, 0.12), (1.00, 0.09),
    ]
    xs = np.linspace(0, 1, n)
    base = np.interp(xs, [k[0] for k in keys], [k[1] for k in keys])
    rng = random.Random(seed)
    detail = np.zeros(n)
    for octave in range(1, 6):
        freq = 6 * 2 ** octave
        amp = 0.05 / 1.9 ** octave
        phase = rng.random() * math.tau
        phase2 = rng.random() * math.tau
        detail += amp * (np.sin(xs * freq + phase) * 0.6 + np.sin(xs * freq * 1.7 + phase2) * 0.4)
    return np.clip(base + detail * (0.4 + base), 0, 1)


def font(name, size, weight=None, opsz=None, width=None):
    path = os.path.join(FONTS, name)
    f = ImageFont.truetype(path, size)
    axes = f.get_variation_axes()
    values = []
    for axis in axes:
        label = axis['name'].decode() if isinstance(axis['name'], bytes) else axis['name']
        if label == 'Weight' and weight is not None:
            values.append(weight)
        elif label == 'Optical Size' and opsz is not None:
            values.append(opsz)
        elif label == 'Width' and width is not None:
            values.append(width)
        else:
            values.append(axis['default'])
    f.set_variation_by_axes(values)
    return f


def tracked(draw, xy, text, fnt, fill, tracking=0.0, anchor='ls'):
    """Draw text with letter-spacing (tracking in em). Returns the width."""
    x, y = xy
    size = fnt.size
    widths = [draw.textlength(ch, font=fnt) + tracking * size for ch in text]
    total = sum(widths) - tracking * size
    if anchor[0] == 'm':
        x -= total / 2
    elif anchor[0] == 'r':
        x -= total
    for ch, w in zip(text, widths):
        draw.text((x, y), ch, font=fnt, fill=fill, anchor='l' + anchor[1])
        x += w
    return total


def scene(W, H, horizon=0.66, sun_x=0.6, sun_r=0.085, ridge_h=0.15, ledge=0.93, seed=7, ridge_from=0.0):
    """The artwork with no text, as an RGB image of size W x H."""
    w, h = W * SS, H * SS
    hy = horizon * h
    img = Image.new('RGB', (w, h), INK)
    px = np.zeros((h, w, 3), dtype=np.float32)

    # Sky: ruled lines carrying the temperature curve, with a warm bloom near the sun.
    ys = np.arange(h, dtype=np.float32)
    t = np.clip(ys / hy, 0, 1)
    sky = np.array([curve(SKY, v) for v in t], dtype=np.float32)
    px[:] = sky[:, None, :]
    sx, sy = sun_x * w, hy
    xx = np.arange(w, dtype=np.float32)[None, :]
    yy = ys[:, None]
    d2 = ((xx - sx) / (0.55 * w)) ** 2 + ((yy - sy) / (0.38 * h)) ** 2
    bloom = np.exp(-d2 * 3.2)[..., None] * np.array(COPPER, dtype=np.float32)[None, None, :] * 0.55
    px += bloom * (yy <= hy)[..., None]
    pitch = 3 * SS
    rule = ((ys % pitch) < SS).astype(np.float32)[:, None, None]
    px = px * (0.80 + 0.20 * rule)
    img = Image.fromarray(np.clip(px, 0, 255).astype(np.uint8))
    draw = ImageDraw.Draw(img, 'RGBA')

    # Halo rings, widening as they fade.
    r = sun_r * min(w, h) * (1.25 if W > H else 1.0)
    ring = r * 1.35
    step = r * 0.16
    i = 0
    while ring < r * 5.2:
        alpha = int(70 * (1 - (ring - r) / (r * 4.2)) ** 1.6)
        draw.ellipse([sx - ring, sy - ring, sx + ring, sy + ring], outline=COPPER + (alpha,), width=SS)
        i += 1
        step *= 1.12
        ring += step

    # The sun: bone at the top, copper at the base, half below the ridge line.
    disc = Image.new('L', (w, h), 0)
    ImageDraw.Draw(disc).ellipse([sx - r, sy - r, sx + r, sy + r], fill=255)
    grad = np.zeros((h, w, 3), dtype=np.float32)
    tt = np.clip((ys - (sy - r)) / (2 * r), 0, 1)
    sun_curve = [(0, (244, 228, 204)), (0.55, (230, 176, 124)), (1, COPPER)]
    grad[:] = np.array([curve(sun_curve, v) for v in tt], dtype=np.float32)[:, None, :]
    img.paste(Image.fromarray(grad.astype(np.uint8)), (0, 0), disc)
    draw = ImageDraw.Draw(img, 'RGBA')

    # Ridge, then land filled below it.
    n = w
    prof = ridge_profile(n, seed)
    if ridge_from > 0:
        # Squeeze the range into the right-hand part of the frame, leaving open
        # desert (and room for text) on the left.
        xs = np.arange(n) / n
        src = np.clip((xs - ridge_from) / (1 - ridge_from), 0, 1)
        prof = np.interp(src, np.linspace(0, 1, n), prof) * np.clip((xs - ridge_from) / 0.04 + 1, 0.55, 1)
    ridge_px = ridge_h * h
    top = [(x, hy - prof[x] * ridge_px) for x in range(n)]
    draw.polygon(top + [(w, h), (0, h)], fill=LAND + (255,))

    # Contours down the mountain face: tight under the crest, opening toward the base.
    layers = 14
    for k in range(1, layers + 1):
        f = (k / layers) ** 1.35
        pts = [(x, hy - prof[x] * ridge_px * (1 - f) + f * 0.012 * h) for x in range(0, n, SS)]
        a = int(lerp(46, 16, k / layers))
        draw.line(pts, fill=BONE + (a,), width=SS)

    # Sunlit crest.
    draw.line(top[::SS], fill=COPPER + (235,), width=SS + 1)

    # Desert floor: lines widening toward the viewer.
    floor_top = hy + 0.012 * h
    floor_bottom = ledge * h - 0.02 * h
    m = 16
    rng = random.Random(seed + 1)
    for j in range(1, m + 1):
        u = (j / m) ** 1.9
        y0 = lerp(floor_top, floor_bottom, u)
        amp = lerp(0.002, 0.012, u) * h
        ph = rng.random() * math.tau
        pts = [(x, y0 + amp * math.sin(x / w * math.tau * 1.3 + ph)) for x in range(0, w + SS, SS * 4)]
        a = int(lerp(22, 60, u))
        draw.line(pts, fill=SAND + (a,), width=SS)

    # The ledge: a measured edge, like a rooftop rail or a notebook margin.
    ly = ledge * h
    draw.rectangle([0, ly, w, h], fill=INK + (255,))
    draw.line([(0, ly), (w, ly)], fill=BONE + (120,), width=SS)
    tick = w / 48
    for k in range(49):
        tx = k * tick
        th = (0.014 if k % 6 == 0 else 0.006) * h
        draw.line([(tx, ly), (tx, ly + th)], fill=BONE + (90 if k % 6 == 0 else 50,), width=SS)

    return img.resize((W, H), Image.LANCZOS)


def label_block(img, items):
    """items: (x, y, text, font, fill, tracking, anchor) in final pixels."""
    d = ImageDraw.Draw(img, 'RGBA')
    for x, y, text, fnt, fill, trk, anchor in items:
        tracked(d, (x, y), text, fnt, fill, trk, anchor)


def poster(W, H, horizon, ledge, title_y, out):
    img = scene(W, H, horizon=horizon, sun_x=0.79, sun_r=0.1, ridge_h=0.12, ledge=ledge)
    d = ImageDraw.Draw(img, 'RGBA')
    m = round(W * 0.074)
    cap = font('archivo-latin-wdth-normal.woff2', round(W * 0.0165), weight=560, width=125)
    small = font('archivo-latin-wdth-normal.woff2', round(W * 0.0175), weight=420, width=112)
    title = font('newsreader-latin-opsz-normal.woff2', round(W * 0.165), weight=260, opsz=72)
    titlei = font('newsreader-latin-opsz-italic.woff2', round(W * 0.165), weight=260, opsz=72)
    lede = font('newsreader-latin-opsz-normal.woff2', round(W * 0.034), weight=330, opsz=24)

    # Top band: wordmark left, figure label right.
    y = m + cap.size
    wm = tracked(d, (m, y), 'DESERT', cap, BONE, 0.24)
    d.line([(m + wm + cap.size * 0.55, y - cap.size * 0.36), (m + wm + cap.size * 1.75, y - cap.size * 0.36)], fill=COPPER, width=2)
    tracked(d, (m + wm + cap.size * 2.3, y), 'SOCIAL CLUB', cap, BONE, 0.24)
    tracked(d, (W - m, y), 'EVENT 001', cap, SAND, 0.24, 'rs')

    # Title.
    ty = title_y * H
    tracked(d, (m - title.size * 0.03, ty), 'Sunset', title, BONE, -0.025)
    tracked(d, (m - title.size * 0.03, ty + title.size * 0.92), 'Social.', titlei, COPPER, -0.02)
    ly = ty + title.size * 0.92 + lede.size * 2.1
    for k, line in enumerate(['A hosted rooftop evening', 'at golden hour.']):
        d.text((m, ly + k * lede.size * 1.32), line, font=lede, fill=SAND, anchor='ls')

    # Base: facts on the ledge.
    by = ledge * H + (H - ledge * H) * 0.42
    tracked(d, (m, by), 'GILBERT · EAST VALLEY', small, BONE, 0.16)
    tracked(d, (W - m, by), 'DATE & VENUE SOON', small, COPPER, 0.16, 'rs')
    tracked(d, (W / 2, H - m * 0.75), 'DESERTSOCIALAZ.COM', small, SAND, 0.22, 'ms')
    img.save(out, optimize=True)


def share(W, H, out, heading, sub, kicker):
    img = scene(W, H, horizon=0.70, sun_x=0.74, sun_r=0.1, ridge_h=0.20, ledge=0.92)
    d = ImageDraw.Draw(img, 'RGBA')
    m = 64
    cap = font('archivo-latin-wdth-normal.woff2', 17, weight=560, width=125)
    big = font('newsreader-latin-opsz-normal.woff2', 76, weight=270, opsz=72)
    bigi = font('newsreader-latin-opsz-italic.woff2', 76, weight=270, opsz=72)
    tracked(d, (m, m + 17), kicker, cap, SAND, 0.24)
    first, second = heading
    tracked(d, (m - 2, 200), first, big, BONE, -0.02)
    tracked(d, (m - 2, 276), second, bigi, COPPER, -0.02)
    tracked(d, (m, 330 + 30), sub, cap, SAND, 0.2)
    img.save(out, optimize=True)


def main():
    art = os.path.join(ROOT, 'public', 'art')
    out = os.path.join(ROOT, 'design', 'out')
    os.makedirs(art, exist_ok=True)
    os.makedirs(out, exist_ok=True)

    scene(2400, 1350, horizon=0.72, sun_x=0.86, sun_r=0.085, ridge_h=0.22, ledge=0.95, ridge_from=0.42).save(
        os.path.join(art, 'sunset-wide.webp'), quality=84, method=6)
    scene(900, 1125, horizon=0.62, sun_x=0.62, sun_r=0.11, ridge_h=0.11, ledge=0.94).save(
        os.path.join(art, 'sunset-900.webp'), quality=84, method=6)

    share(1200, 630, os.path.join(ROOT, 'public', 'og.png'),
          ('Meet great people.', 'Do interesting things.'), 'GILBERT · EAST VALLEY, ARIZONA', 'DESERT — SOCIAL CLUB')
    share(1200, 630, os.path.join(art, 'og-sunset-social.png'),
          ('Sunset Social.', 'A hosted rooftop evening.'), 'GILBERT · EAST VALLEY · DATE SOON', 'DESERT SOCIAL CLUB · EVENT 001')

    poster(1080, 1350, horizon=0.63, ledge=0.86, title_y=0.25, out=os.path.join(out, 'sunset-social-post.png'))
    poster(1080, 1920, horizon=0.64, ledge=0.88, title_y=0.27, out=os.path.join(out, 'sunset-social-story.png'))


if __name__ == '__main__':
    main()
