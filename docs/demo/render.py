# Renders session.json (a real recorded run) as a terminal screenshot: docs/demo.png.
# The text is the recorded output. Only blank lines are trimmed, and two lines are
# highlighted: the restarted worker and the supervisor's restart log line.
# To regenerate: run record.ps1 (needs ports 8000 and 8080 free), then
# `python render.py` with Pillow. The fonts are the Windows ones.
import json
import os
import re
import sys
from datetime import datetime

from PIL import Image, ImageDraw, ImageFont

HERE = os.path.dirname(os.path.abspath(__file__))
OUT = sys.argv[1] if len(sys.argv) > 1 else os.path.join(HERE, '..', 'demo.png')
session = json.load(open(os.path.join(HERE, 'session.json'), encoding='utf-8-sig'))

S = 2  # draw at 2x, so the image stays sharp when GitHub scales it down
FONT = ImageFont.truetype(r'C:\Windows\Fonts\CascadiaMono.ttf', 14 * S)
CAP_FONT = ImageFont.truetype(r'C:\Windows\Fonts\segoeui.ttf', 15 * S)
CAP_BOLD = ImageFont.truetype(r'C:\Windows\Fonts\segoeuib.ttf', 15 * S)
CW = FONT.getlength('M')
LH = 20 * S
PAD = 18 * S
TITLE_H = 32 * S
CAP_H = 44 * S
R = 10 * S

BG = (24, 26, 33)
TITLE_BG = (36, 39, 48)
FG = (205, 210, 220)
DIM = (120, 128, 145)
CMD = (240, 242, 246)
PROMPT = (126, 198, 153)
MARK = (255, 203, 107)
MARK_BG = (54, 48, 34)
CAP_BG = (44, 48, 62)
CAP_FG = (220, 224, 232)
DOTS = [(255, 95, 86), (255, 189, 46), (39, 201, 63)]


def when(stamp):
    # .NET writes 7 fractional digits; Python wants at most 6.
    return datetime.fromisoformat(re.sub(r'(\.\d{6})\d+', r'\1', stamp))


def clean(out):
    lines = []
    for line in out.replace('\r\n', '\n').split('\n'):
        line = line.rstrip()
        if line == '' and (not lines or lines[-1] == ''):
            continue
        lines.append(line)
    while lines and lines[-1] == '':
        lines.pop()
    return lines


prompt = session['prompt'] + ' '
steps = session['steps']
rows = []  # (kind, text): kind in cmd / out / note / mark
for i, step in enumerate(steps):
    if i:
        gap = (when(step['start']) - when(steps[i - 1]['end'])).total_seconds()
        rows.append(('out', ''))
        if gap >= 3:
            rows.append(('note', f'# {round(gap)} s later'))
    rows.append(('cmd', step['cmd']))
    after_gap = i and rows[-2][0] == 'note'
    for line in clean(step['out']):
        mark = (after_gap and re.match(r'worker\s', line)) or 'restart (attempt' in line
        rows.append(('mark' if mark else 'out', line))

cols = max(90, max(len(t) + (len(prompt) if k == 'cmd' else 0) for k, t in rows) + 1)
W = int(PAD * 2 + CW * cols)
H = TITLE_H + PAD + len(rows) * LH + PAD + CAP_H

img = Image.new('RGBA', (W, H), (0, 0, 0, 0))
d = ImageDraw.Draw(img)
d.rounded_rectangle([0, 0, W - 1, H - 1], radius=R, fill=BG)

# title bar
d.rounded_rectangle([0, 0, W - 1, TITLE_H + R], radius=R, fill=TITLE_BG)
d.rectangle([0, TITLE_H, W - 1, TITLE_H + R], fill=BG)
for n, color in enumerate(DOTS):
    cx, cy = PAD + n * 20 * S, TITLE_H // 2
    d.ellipse([cx - 6 * S, cy - 6 * S, cx + 6 * S, cy + 6 * S], fill=color)
title = 'pwsh  ' + session['prompt'][3:-1]
d.text((W / 2, TITLE_H / 2), title, font=FONT, fill=DIM, anchor='mm')

# terminal lines
y = TITLE_H + PAD
for kind, text in rows:
    if kind == 'cmd':
        d.text((PAD, y), prompt, font=FONT, fill=PROMPT)
        d.text((PAD + FONT.getlength(prompt), y), text, font=FONT, fill=CMD)
    elif kind == 'note':
        d.text((PAD, y), text, font=FONT, fill=DIM)
    elif kind == 'mark':
        d.rectangle([PAD - 8 * S, y - 2 * S, W - PAD + 8 * S, y + LH - 4 * S], fill=MARK_BG)
        d.rectangle([PAD - 8 * S, y - 2 * S, PAD - 6 * S, y + LH - 4 * S], fill=MARK)
        d.text((PAD, y), text, font=FONT, fill=MARK)
    else:
        d.text((PAD, y), text, font=FONT, fill=FG)
    y += LH

# caption
top = H - CAP_H
d.rounded_rectangle([0, top - R, W - 1, H - 1], radius=R, fill=CAP_BG)
d.rectangle([0, top - R, W - 1, top], fill=BG)
bold = 'A real run with demo services. '
rest = f"The worker crashed, and the supervisor restarted it {session['restartSeconds']} s later. Nobody ran svc start."
x = PAD
d.text((x, top + CAP_H / 2), bold, font=CAP_BOLD, fill=CAP_FG, anchor='lm')
x += CAP_BOLD.getlength(bold)
d.text((x, top + CAP_H / 2), rest, font=CAP_FONT, fill=CAP_FG, anchor='lm')

img.save(OUT, optimize=True)
print(f'wrote {OUT} ({W}x{H})')
