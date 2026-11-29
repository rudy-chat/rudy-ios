#!/usr/bin/env python3
"""Redraws every app icon image of the iOS app with the Rudy logo (black line art on white), keeping each file's
name and pixel size, and rebuilds the Icon Composer icon (Telegram/Telegram-iOS/Telegram.icon).

    python3 build-system/rudy/generate_ios_icons.py [branding/rudy_logo_source.png]

The source is the same image the Android app's icons are made from: dark line art on a light background.
"""
import glob, json, os, sys
from PIL import Image, ImageChops, ImageFilter, ImageOps

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
SOURCE = sys.argv[1] if len(sys.argv) > 1 else os.path.join(ROOT, 'branding', 'rudy_logo_source.png')
APP = os.path.join(ROOT, 'Telegram', 'Telegram-iOS')
LOGO_SCALE = 0.62  # the logo's share of the icon's side, like the Android launcher icon


def load_mask(path):
    gray = Image.open(path).convert('L')
    mask = ImageOps.invert(gray).point(lambda v: 0 if v < 40 else min(255, int((v - 40) * 255 / 175)))
    left, top, right, bottom = mask.getbbox()
    side = max(right - left, bottom - top)
    cx, cy = (left + right) / 2, (top + bottom) / 2
    square = Image.new('L', (side, side), 0)
    square.paste(mask.crop((int(cx - side / 2), int(cy - side / 2), int(cx + side / 2), int(cy + side / 2))), (0, 0))
    return square


MASK = load_mask(SOURCE)


def logo(size, scale=LOGO_SCALE):
    target = max(1, int(size * scale))
    m = MASK
    if target < 120:
        # thicker strokes so small icons (Settings, Spotlight, notifications) stay legible
        m = m.filter(ImageFilter.MaxFilter(5 if target < 60 else 3))
    m = m.resize((target, target), Image.LANCZOS)
    canvas = Image.new('L', (size, size), 0)
    canvas.paste(m, ((size - target) // 2, (size - target) // 2))
    return canvas


def icon(size):
    img = Image.new('RGB', (size, size), (255, 255, 255))
    img.paste((0, 0, 0), (0, 0), logo(size))
    return img


def main():
    pngs = []
    for pattern in ('*.alticon/*.png', 'AppIcons.xcassets/*/*.png', 'DefaultAppIcon.xcassets/*/*.png', 'IconDefault-*.png'):
        pngs += glob.glob(os.path.join(APP, pattern))
    for path in sorted(pngs):
        w, h = Image.open(path).size
        icon(w).resize((w, h)).save(path, optimize=True)
    print('redrew {} icon images'.format(len(pngs)))

    composer = os.path.join(APP, 'Telegram.icon')
    assets = os.path.join(composer, 'Assets')
    for f in glob.glob(os.path.join(assets, '*')):
        os.remove(f)
    glyph = Image.new('RGBA', (1024, 1024), (0, 0, 0, 0))
    glyph.putalpha(logo(1024))
    glyph.save(os.path.join(assets, 'Rudy.png'), optimize=True)
    spec = {
        'fill': {'solid': 'srgb:1.00000,1.00000,1.00000,1.00000'},
        'groups': [{
            'layers': [{
                'image-name': 'Rudy.png',
                'name': 'Rudy',
                'glass': False,
                'fill-specializations': [
                    {'value': {'solid': 'srgb:0.00000,0.00000,0.00000,1.00000'}},
                    {'appearance': 'dark', 'value': {'solid': 'srgb:1.00000,1.00000,1.00000,1.00000'}},
                ],
            }],
            'shadow': {'kind': 'neutral', 'opacity': 0.5},
            'translucency': {'enabled': False, 'value': 0.5},
        }],
        'supported-platforms': {'circles': ['watchOS'], 'squares': 'shared'},
    }
    with open(os.path.join(composer, 'icon.json'), 'w') as f:
        json.dump(spec, f, indent=2)
        f.write('\n')
    print('rebuilt', composer)

    # the logo in the middle of QR codes (Share/QrPlaneIcon): 72pt, black on transparent like Telegram's plane
    qr = os.path.join(ROOT, 'submodules', 'TelegramUI', 'Images.xcassets', 'Share', 'QrPlaneIcon.imageset')
    for f in glob.glob(os.path.join(qr, '*')):
        os.remove(f)
    images = []
    for scale in (1, 2, 3):
        side = 72 * scale
        img = Image.new('RGBA', (side, side), (0, 0, 0, 0))
        img.putalpha(logo(side, 0.8))
        name = 'RudyQrLogo@{}x.png'.format(scale)
        img.save(os.path.join(qr, name), optimize=True)
        images.append({'filename': name, 'idiom': 'universal', 'scale': '{}x'.format(scale)})
    with open(os.path.join(qr, 'Contents.json'), 'w') as f:
        json.dump({'images': images, 'info': {'author': 'xcode', 'version': 1}}, f, indent=2)
        f.write('\n')
    print('rebuilt', qr)


if __name__ == '__main__':
    main()
