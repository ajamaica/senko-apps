"""Build the original OFFBEAT slide deck and silent motion graphic.

Run from the repository root:
uv run --with pillow --with python-pptx python docs/design/website/build_samples.py
Requires ffmpeg on PATH. These are authored examples, not captured app outputs.
"""
import math
import subprocess
from pathlib import Path

from PIL import Image, ImageDraw, ImageFont
from pptx import Presentation
from pptx.dml.color import RGBColor
from pptx.enum.shapes import MSO_SHAPE
from pptx.util import Inches, Pt

ROOT = Path(__file__).resolve().parents[3]
OUT = ROOT / 'src/website/site/examples'
FONT = ROOT / 'src/website/site/manrope-bold.ttf'


def build_slides():
    deck = Presentation()
    deck.slide_width = Inches(12)
    deck.slide_height = Inches(6.75)

    def label(slide, x, y, w, h, content, size=24, color='FFF0CB'):
        box = slide.shapes.add_textbox(Inches(x), Inches(y), Inches(w), Inches(h))
        box.text_frame.word_wrap = True
        for i, line in enumerate(content.split('\n')):
            paragraph = box.text_frame.paragraphs[0] if i == 0 else box.text_frame.add_paragraph()
            paragraph.text = line
            paragraph.font.name = 'Manrope'
            paragraph.font.size = Pt(size)
            paragraph.font.bold = size >= 30
            paragraph.font.color.rgb = RGBColor.from_string(color)
        return box

    for index, color in enumerate(['D9502A', '333C30', 'F1D99E']):
        slide = deck.slides.add_slide(deck.slide_layouts[6])
        slide.background.fill.solid()
        slide.background.fill.fore_color.rgb = RGBColor.from_string(color)
        ink = '51452B' if index == 2 else 'FFF0CB'
        label(slide, .5, .3, 9, .4, f'OFFBEAT / 0{index + 1}', 12, ink)
        if index == 0:
            circle = slide.shapes.add_shape(MSO_SHAPE.OVAL, Inches(8), Inches(2), Inches(3.5), Inches(3.5))
            circle.fill.solid()
            circle.fill.fore_color.rgb = RGBColor.from_string('E6AD55')
            circle.line.fill.background()
            label(slide, .5, 1.4, 11, 3.8, 'GOOD\nDIFFERENT.', 76)
            label(slide, .5, 5.6, 10, .5, 'An independent point of view.', 18)
        elif index == 1:
            label(slide, .5, 1.7, 11, 3.5, 'Find your\nown rhythm.', 66, 'E2E7BC')
        else:
            label(slide, .5, 1.1, 10, .8, 'THE PLAN', 38, ink)
            for row, item in enumerate(['01 / Story', '02 / Identity', '03 / Launch']):
                label(slide, .5, 2.4 + row * 1.1, 10, .8, item, 30, ink)
        label(slide, .5, 6.3, 11, .25, 'Fictional studio / editable Senko example', 8, ink)
    deck.save(OUT / 'offbeat.pptx')


def build_video():
    width, height, fps, duration = 1920, 1080, 24, 8
    title_font = ImageFont.truetype(str(FONT), 194)
    small_font = ImageFont.truetype(str(FONT), 27)
    brand_font = ImageFont.truetype(str(FONT), 33)

    def frame(t):
        canvas = Image.new('RGB', (width, height), '#d9502a')
        draw = ImageDraw.Draw(canvas)
        # A slow graphic move, controlled only by the visitor's video playback.
        cx = int(1530 - 130 * (t / duration))
        cy = int(610 + 35 * math.sin(t / duration * math.pi))
        radius = 350
        for r in range(radius, 0, -5):
            color = '#302c24' if (radius - r) % 10 == 0 else '#39352c'
            draw.ellipse((cx-r, cy-r, cx+r, cy+r), fill=color)
        draw.ellipse((cx-108, cy-108, cx+108, cy+108), fill='#f5d473')
        draw.ellipse((cx-20, cy-20, cx+20, cy+20), fill='#302c24')
        draw.text((85, 72), 'OFFBEAT', font=brand_font, fill='#302b23')
        draw.text((1320, 78), 'Independent by design.', font=small_font, fill='#302b23')
        draw.text((72, 278), 'GOOD', font=title_font, fill='#302b23')
        draw.text((72, 485), 'DIFFERENT.', font=title_font, fill='#fff0cb')
        draw.text((85, 940), 'Art. Sound. Something else.', font=small_font, fill='#fff0cb')
        return canvas

    frame(0).save(OUT / 'offbeat-poster.png', optimize=True)
    args = ['ffmpeg', '-y', '-loglevel', 'error', '-f', 'rawvideo', '-vcodec', 'rawvideo',
            '-pix_fmt', 'rgb24', '-s', f'{width}x{height}', '-r', str(fps), '-i', '-',
            '-an', '-c:v', 'libx264', '-preset', 'medium', '-crf', '23', '-pix_fmt',
            'yuv420p', '-movflags', '+faststart', str(OUT / 'offbeat.mp4')]
    process = subprocess.Popen(args, stdin=subprocess.PIPE)
    try:
        for number in range(fps * duration):
            process.stdin.write(frame(number / fps).tobytes())
    finally:
        process.stdin.close()
    if process.wait() != 0:
        raise RuntimeError('ffmpeg failed to encode the sample video')


if __name__ == '__main__':
    OUT.mkdir(exist_ok=True)
    build_slides()
    build_video()
    print('Created editable 3-slide deck, poster and 8-second 1080p motion graphic.')
