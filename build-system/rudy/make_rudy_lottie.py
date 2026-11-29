#!/usr/bin/env python3
"""Makes the Rudy logo animation that replaces Telegram's paper plane (PlaneLogoPlain): the logo traced from
branding/rudy_logo_source.png into Lottie bezier paths, white, on the plane animation's 512x512 canvas and frame
range, so every place that plays the plane (the watermark on saved round videos, QR codes) shows Rudy instead.

    pip install potracer pillow
    python3 build-system/rudy/make_rudy_lottie.py [--android path/to/TMessagesProj/src/main/res/raw/plane_logo_plain.json]

Writes Telegram/Telegram-iOS/Resources/PlaneLogoPlain.tgs (gzipped Lottie) and, with --android, the Android raw file.
"""
import argparse, gzip, json, os
import numpy as np
import potrace
from PIL import Image, ImageOps

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
SOURCE = os.path.join(ROOT, 'branding', 'rudy_logo_source.png')
CANVAS = 512
LOGO_SIZE = 0.74 * CANVAS  # the plane fills about this much of its canvas
IP, OP, FR = 20, 74, 60    # the plane animation's frames: players render frames 0..53 of it


def trace(path):
    gray = Image.open(path).convert('L')
    ink = ImageOps.invert(gray).point(lambda v: 255 if v > 110 else 0)
    left, top, right, bottom = ink.getbbox()
    side = max(right - left, bottom - top)
    cx, cy = (left + right) / 2, (top + bottom) / 2
    scale = LOGO_SIZE / side
    bitmap = potrace.Bitmap(np.array(ink) > 127)
    plist = bitmap.trace(turdsize=8, alphamax=1.0, opticurve=True, opttolerance=0.2)

    def tx(p):
        return [round((p.x - cx) * scale + CANVAS / 2, 2), round((p.y - cy) * scale + CANVAS / 2, 2)]

    shapes = []
    for curve in plist:
        v, i, o = [], [], []
        start = curve.start_point
        v.append(tx(start)); i.append([0, 0]); o.append([0, 0])
        for seg in curve.segments:
            if seg.is_corner:
                c = tx(seg.c)
                v.append(c); i.append([0, 0]); o.append([0, 0])
                v.append(tx(seg.end_point)); i.append([0, 0]); o.append([0, 0])
            else:
                c1, c2, end = tx(seg.c1), tx(seg.c2), tx(seg.end_point)
                o[-1] = [round(c1[0] - v[-1][0], 2), round(c1[1] - v[-1][1], 2)]
                v.append(end); i.append([round(c2[0] - end[0], 2), round(c2[1] - end[1], 2)]); o.append([0, 0])
        # the last point closes onto the first
        if len(v) > 1 and abs(v[-1][0] - v[0][0]) < 0.01 and abs(v[-1][1] - v[0][1]) < 0.01:
            i[0] = i[-1]
            v.pop(); i.pop(); o.pop()
        shapes.append({'ty': 'sh', 'nm': 'Path', 'ks': {'a': 0, 'k': {'i': i, 'o': o, 'v': v, 'c': True}}})
    return shapes


def transform():
    return {'ty': 'tr', 'p': {'a': 0, 'k': [0, 0]}, 'a': {'a': 0, 'k': [0, 0]}, 's': {'a': 0, 'k': [100, 100]},
            'r': {'a': 0, 'k': 0}, 'o': {'a': 0, 'k': 100}, 'sk': {'a': 0, 'k': 0}, 'sa': {'a': 0, 'k': 0}, 'nm': 'Transform'}


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument('--android')
    ap.add_argument('--preview')
    args = ap.parse_args()
    paths = trace(SOURCE)
    group = {'ty': 'gr', 'nm': 'Rudy', 'it': paths + [
        # even-odd: the inside of each outline is a hole
        {'ty': 'fl', 'nm': 'Fill', 'c': {'a': 0, 'k': [1, 1, 1, 1]}, 'o': {'a': 0, 'k': 100}, 'r': 2},
        transform(),
    ]}
    layer = {'ddd': 0, 'ind': 1, 'ty': 4, 'nm': 'Rudy', 'sr': 1, 'ao': 0, 'ip': 0, 'op': 180, 'st': 0, 'bm': 0,
             'ks': {'o': {'a': 0, 'k': 100}, 'r': {'a': 0, 'k': 0}, 'p': {'a': 0, 'k': [0, 0, 0]},
                    'a': {'a': 0, 'k': [0, 0, 0]}, 's': {'a': 0, 'k': [100, 100, 100]}},
             'shapes': [group]}
    anim = {'tgs': 1, 'v': '5.5.2', 'fr': FR, 'ip': IP, 'op': OP, 'w': CANVAS, 'h': CANVAS, 'nm': 'Rudy', 'ddd': 0,
            'assets': [], 'layers': [layer]}
    data = json.dumps(anim, separators=(',', ':')).encode()
    tgs = os.path.join(ROOT, 'Telegram', 'Telegram-iOS', 'Resources', 'PlaneLogoPlain.tgs')
    with gzip.GzipFile(tgs, 'wb', mtime=0) as f:
        f.write(data)
    print('wrote', tgs, len(paths), 'paths')
    if args.android:
        with open(args.android, 'wb') as f:
            f.write(data)
        print('wrote', args.android)
    if args.preview:
        from PIL import ImageDraw
        img = Image.new('L', (CANVAS, CANVAS), 0)
        for sh in paths:
            k = sh['ks']['k']; v, i, o = k['v'], k['i'], k['o']
            pts = []
            n = len(v)
            for a in range(n):
                b = (a + 1) % n
                p0, p3 = np.array(v[a]), np.array(v[b])
                p1, p2 = p0 + np.array(o[a]), p3 + np.array(i[b])
                for t in np.linspace(0, 1, 12):
                    pts.append(tuple(((1-t)**3)*p0 + 3*((1-t)**2)*t*p1 + 3*(1-t)*t*t*p2 + t**3*p3))
            layer_img = Image.new('L', (CANVAS, CANVAS), 0)
            ImageDraw.Draw(layer_img).polygon(pts, fill=255)
            img = Image.fromarray(np.bitwise_xor(np.array(img), np.array(layer_img)))
        Image.merge('RGB', (img, img, img)).save(args.preview)


if __name__ == '__main__':
    main()
