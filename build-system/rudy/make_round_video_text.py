#!/usr/bin/env python3
"""Redraws the "TELEGRAM" that Telegram stamps on round videos saved to the gallery as "RUDY", in the same place and
style. The original's letters sit on an arc along the edge of the round video: the arc, the letter height and the
angular spacing are measured from the original image, and "RUDY" is set on the same arc, centered where the original
word was, with each letter turned to the arc like the original's.

    python3 build-system/rudy/make_round_video_text.py ANDROID_round_blur_overlay_text.png IOS_vlog.png
"""
import math, sys
import numpy as np
from PIL import Image, ImageDraw, ImageFont

FONT = '/usr/share/fonts/opentype/inter/Inter-Bold.otf'
WORD = 'RUDY'


def components(mask):
    """Connected components (8-neighbour) of a boolean mask, largest first."""
    h, w = mask.shape
    seen = np.zeros_like(mask, dtype=bool)
    out = []
    for y in range(h):
        for x in range(w):
            if mask[y, x] and not seen[y, x]:
                stack, pts = [(y, x)], []
                seen[y, x] = True
                while stack:
                    cy, cx = stack.pop()
                    pts.append((cy, cx))
                    for dy in (-1, 0, 1):
                        for dx in (-1, 0, 1):
                            ny, nx = cy + dy, cx + dx
                            if 0 <= ny < h and 0 <= nx < w and mask[ny, nx] and not seen[ny, nx]:
                                seen[ny, nx] = True
                                stack.append((ny, nx))
                out.append(np.array(pts))
    return sorted(out, key=len, reverse=True)


def fit_circle(xs, ys):
    a = np.c_[2 * xs, 2 * ys, np.ones(len(xs))]
    b = xs ** 2 + ys ** 2
    cx, cy, c = np.linalg.lstsq(a, b, rcond=None)[0]
    return cx, cy, math.sqrt(c + cx ** 2 + cy ** 2)


def measure(alpha):
    letters = [c for c in components(alpha > 100) if len(c) > 0.15 * len(components(alpha > 100)[0])]
    cents = np.array([[c[:, 1].mean(), c[:, 0].mean()] for c in letters])
    cx, cy, r = fit_circle(cents[:, 0], cents[:, 1])
    angles = np.sort(np.arctan2(cents[:, 1] - cy, cents[:, 0] - cx))
    step = np.median(np.diff(angles))
    middle = (angles[0] + angles[-1]) / 2
    # letter height: radial extent of each letter
    heights = []
    for c in letters:
        rr = np.hypot(c[:, 1] - cx, c[:, 0] - cy)
        heights.append(rr.max() - rr.min())
    return (cx, cy, r), middle, step, float(np.median(heights))


def font_for_height(height):
    for size in range(4, 300):
        font = ImageFont.truetype(FONT, size)
        l, t, r, b = font.getbbox('E')
        if b - t >= height:
            return font
    return ImageFont.truetype(FONT, 300)


def render(size, circle, middle, step, height, word, scale=4):
    cx, cy, r = circle
    font = font_for_height(height * scale)
    out = Image.new('L', (size * scale, size * scale), 0)
    n = len(word)
    for i, ch in enumerate(word):
        # the original reads from its largest angle to its smallest (bottom left to top right)
        angle = middle - (i - (n - 1) / 2) * step
        l, t, rr, b = font.getbbox(ch)
        glyph = Image.new('L', (rr - l + 4 * scale, b - t + 4 * scale), 0)
        ImageDraw.Draw(glyph).text((2 * scale - l, 2 * scale - t), ch, font=font, fill=255)
        # the letter's top points toward the circle's center, like the original's
        degrees = -math.degrees(angle) + 90
        g = glyph.rotate(degrees, expand=True, resample=Image.BICUBIC)
        px = (cx + r * math.cos(angle)) * scale
        py = (cy + r * math.sin(angle)) * scale
        out.paste(255, (int(px - g.width / 2), int(py - g.height / 2)), g)
    return out.resize((size, size), Image.LANCZOS)


def make(path):
    original = Image.open(path).convert('RGBA')
    alpha = np.array(original)[:, :, 3]
    circle, middle, step, height = measure(alpha)
    # the letters run from the first angle to the last one in the original's reading order
    mask = render(original.width, circle, middle, step, height, WORD)
    out = Image.new('RGBA', original.size, (255, 255, 255, 0))
    out.putalpha(mask)
    out.save(path, optimize=True)
    print(path, 'circle', [round(v, 1) for v in circle], 'step', round(math.degrees(step), 2), 'height', round(height, 1))


if __name__ == '__main__':
    for p in sys.argv[1:]:
        make(p)
