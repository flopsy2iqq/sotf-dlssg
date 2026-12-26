"""Draws the sotf-dlssg logo and writes every image made from it.

The mark: one pine and its trail. The ember tree in front is the real frame;
the two forest-green slices behind it are the same tree one and two steps
earlier, the generated frames. All slanted edges share one slope (1 across,
2 down) and all gaps look equally wide (24 units across, 22 down). The geometry
lives in MARK only, as hand-written SVG paths in a 512 x 512 box, and every
output is drawn from it:

  docs/logo/sotf-dlssg-mark.svg       the mark as paths, transparent
  docs/logo/sotf-dlssg-mark-512.png   512 x 512, transparent
  docs/logo/sotf-dlssg-banner.png     1280 x 320, dark, for the README header
  docs/logo/social-preview.png        1280 x 640, dark, GitHub's social preview
  docs/logo/nexus-header.png          1300 x 372, dark, the Nexus Mods page header

Raster images are drawn at 4x their size and scaled down, so the slanted edges
are smooth. The text is Bahnschrift (a Windows font) rasterised into the PNGs;
the SVG has no text. The output is the same on every run.

Run from anywhere: python tools/brand/make_logo.py [output folder]
"""

import os
import random
import re
import sys

from PIL import Image, ImageDraw, ImageFont

ROOT = os.path.normpath(os.path.join(os.path.dirname(os.path.abspath(__file__)), '..', '..'))
OUT = os.path.abspath(sys.argv[1]) if len(sys.argv) > 1 else os.path.join(ROOT, 'docs', 'logo')
FONT = os.path.join(os.environ.get('WINDIR', r'C:\Windows'), 'Fonts', 'bahnschrift.ttf')
SS = 4  # supersampling factor

EMBER = '#F26A14'
MOSS = '#4A9173'       # the near generated frame
MOSS_FAR = '#2D604A'   # the far generated frame
NIGHT = '#0A120F'      # background
MOON = '#EAF1EF'       # wordmark
MIST = '#9DB0A8'       # tagline
GLOW = '#14241D'       # the moon behind the mark
RIDGE = '#0F1A16'      # far row of the forest
FRONT = '#060B09'      # near row of the forest

WORDMARK = 'sotf-dlssg'
LINE = 'DLSS Frame Generation for Sons Of The Forest'

# Back to front. The ink spans x 47..465 and y 28..484.
MARK = (
    (MOSS_FAR, 'M197 28H225L129 220H101Z M150 242H178L75 448H47Z'),
    (MOSS, 'M249 28H291L195 220H153Z M202 242H244L141 448H99Z'),
    (EMBER, 'M315 28L411 220H351L465 448H337V484H293V448H165L279 220H219Z'),
)
INK_LEFT, INK_TOP, INK_RIGHT, INK_BOTTOM = 47, 28, 465, 484
BRANCHES = 448  # the lower edge of the branches, above the trunk


def polygons(path):
    """The closed polygons of an SVG path that uses only M, L, H, V and Z."""
    result, points, x, y = [], [], 0.0, 0.0
    for command, args in re.findall(r'([MLHVZ])([^MLHVZ]*)', path):
        values = [float(v) for v in args.split()]
        if command == 'Z':
            result.append(points)
            points = []
            continue
        if command == 'H':
            x = values[0]
        elif command == 'V':
            y = values[0]
        else:
            x, y = values
        points.append((x, y))
    return result


def draw_mark(d, left, top, scale):
    """Draws the mark with the top left corner of its ink at (left, top)."""
    for colour, path in MARK:
        for points in polygons(path):
            d.polygon([(left + (x - INK_LEFT) * scale, top + (y - INK_TOP) * scale) for x, y in points], fill=colour)


def pine(d, x, base, height, tiers, colour):
    """A background pine with the slope of the mark, its tip at x."""
    step = height / (tiers + 0.35)
    width = 0.0
    y = base - height
    left = []
    for i in range(tiers):
        h = step * (0.8 + 0.4 * (i + 1) / tiers)
        left.append((width, y))
        width += h * 0.42
        y += h
        left.append((width, y))
        width *= 0.5
    left += [(height * 0.02, y), (height * 0.02, base)]
    d.polygon([(x - w, py) for w, py in left] + [(x + w, py) for w, py in reversed(left)], fill=colour)


def forest(d, width, height, middle):
    """Two rows of pines along the lower edge, tall at the sides and low in
    the middle (the share of the height given), so that the text stands clear
    of them."""
    rng = random.Random(1326470)
    rows = ((RIDGE, 0.60, middle, 0.075), (FRONT, 0.42, middle * 0.5, 0.075))
    for colour, tall, low, spacing in rows:
        x = -0.05 * height
        while x < width + 0.05 * height:
            side = abs(2.0 * x / width - 1.0) ** 2.4
            h = height * (low + (tall - low) * side) * rng.uniform(0.80, 1.08)
            pine(d, x, height * 1.02, h, 5 if h > height * 0.3 else 4, colour)
            x += height * spacing * rng.uniform(0.75, 1.35) * (0.55 + 0.9 * side)


def font(size, weight):
    f = ImageFont.truetype(FONT, size)
    f.set_variation_by_name(weight)
    return f


def scene(width, height, moon, middle):
    """The background at SS times the size: night, the moon (centre x, centre
    y, radius) and the forest in front of it."""
    img = Image.new('RGB', (width * SS, height * SS), NIGHT)
    d = ImageDraw.Draw(img)
    x, y, r = moon
    d.ellipse((x - r, y - r, x + r, y + r), fill=GLOW)
    forest(d, width * SS, height * SS, middle)
    return img, d


def lockup(width, height, mark_height, word_size, line_size, line_gap, mark_gap):
    """The mark on the left, the wordmark over the tagline on the right; the
    group is centred and the lowest branches stand on the tagline's baseline.
    The sizes are in pixels of the finished image."""
    W, H = width * SS, height * SS
    fw, fl = font(word_size * SS, b'Bold'), font(line_size * SS, b'Regular')
    wb, lb = fw.getbbox(WORDMARK), fl.getbbox(LINE)
    text_w = max(wb[2] - wb[0], lb[2] - lb[0])
    scale = mark_height * SS / (INK_BOTTOM - INK_TOP)
    mark_w = (INK_RIGHT - INK_LEFT) * scale
    left = (W - mark_w - mark_gap * SS - text_w) / 2.0
    top = (H - mark_height * SS) / 2.0 - 0.015 * H
    baseline = top + (BRANCHES - INK_TOP) * scale

    moon = (left + mark_w / 2.0, top + mark_height * SS / 2.0, mark_height * SS * 0.68)
    img, d = scene(width, height, moon, 0.17)
    draw_mark(d, left, top, scale)
    tx = left + mark_w + mark_gap * SS
    line_top = baseline - (fl.getbbox('D')[3] - lb[1])
    d.text((tx - lb[0] + SS, line_top - lb[1]), LINE, font=fl, fill=MIST)
    d.text((tx - wb[0], line_top - line_gap * SS - wb[3]), WORDMARK, font=fw, fill=MOON)
    return img.resize((width, height), Image.LANCZOS)


def poster(width, height, top, mark_height, word_size, line_size, mark_gap, line_gap):
    """The mark over the wordmark over the tagline, all centred."""
    W = width * SS
    fw, fl = font(word_size * SS, b'Bold'), font(line_size * SS, b'Regular')
    wb, lb = fw.getbbox(WORDMARK), fl.getbbox(LINE)
    scale = mark_height * SS / (INK_BOTTOM - INK_TOP)
    mark_w = (INK_RIGHT - INK_LEFT) * scale
    y = top * SS
    moon = (W / 2.0, y + mark_height * SS / 2.0, mark_height * SS * 0.65)
    img, d = scene(width, height, moon, 0.20)
    draw_mark(d, (W - mark_w) / 2.0, y, scale)
    y += (mark_height + mark_gap) * SS
    d.text(((W - wb[0] - wb[2]) / 2.0, y - wb[1]), WORDMARK, font=fw, fill=MOON)
    y += wb[3] - wb[1] + line_gap * SS
    d.text(((W - lb[0] - lb[2]) / 2.0, y - lb[1]), LINE, font=fl, fill=MIST)
    return img.resize((width, height), Image.LANCZOS)


def transparent_mark(size):
    """The mark alone; scaled with premultiplied alpha, so no dark fringes."""
    img = Image.new('RGBA', (size * SS, size * SS), (0, 0, 0, 0))
    k = size * SS / 512.0
    draw_mark(ImageDraw.Draw(img), INK_LEFT * k, INK_TOP * k, k)
    return img.convert('RGBa').resize((size, size), Image.LANCZOS).convert('RGBA')


def svg():
    lines = ['<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 512 512" width="512" height="512">',
             '  <title>sotf-dlssg</title>']
    lines += ['  <path fill="%s" d="%s"/>' % shape for shape in MARK]
    return '\n'.join(lines + ['</svg>', ''])


def save(img, name):
    img.save(os.path.join(OUT, name), optimize=True)
    print('wrote', name, img.size)


def main():
    os.makedirs(OUT, exist_ok=True)
    with open(os.path.join(OUT, 'sotf-dlssg-mark.svg'), 'w', encoding='utf-8', newline='\n') as f:
        f.write(svg())
    print('wrote sotf-dlssg-mark.svg')
    save(transparent_mark(512), 'sotf-dlssg-mark-512.png')
    save(lockup(1280, 320, 184, 112, 34, 18, 64), 'sotf-dlssg-banner.png')
    save(poster(1280, 640, 74, 220, 126, 36, 54, 20), 'social-preview.png')
    save(lockup(1300, 372, 184, 108, 33, 18, 64), 'nexus-header.png')


if __name__ == '__main__':
    main()
