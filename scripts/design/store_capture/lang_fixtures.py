#!/usr/bin/env python3
"""Write one language's chats, itinerary, sheet and document under build/store-iphone/langs/<lang>/."""
import json, re, sys
from pathlib import Path
from openpyxl import Workbook
from openpyxl.styles import Font, PatternFill, Alignment
from docx import Document
from docx.shared import RGBColor, Inches
ROOT = Path(__file__).resolve().parents[3]
F = ROOT / 'docs/design/store-screenshots/sources/fixtures'
ALL = json.loads((F / 'localized.json').read_text())
FENCE = chr(96) * 3

def fence(lang, obj):
    return f'{FENCE}{lang}\n{json.dumps(obj, ensure_ascii=False)}\n{FENCE}'

def chats(L):
    t, f, i = L['trip'], L['flight'], L['image']
    days = [('2026-11-14', [('activity', '09:00'), ('food', '13:00'), ('activity', '18:00')]),
            ('2026-11-15', [('train', '08:30'), ('activity', '10:00')]),
            ('2026-11-16', [('hotel', '10:00'), ('flight', '17:30')])]
    trip = {'title': t['card_title'], 'days': [
        {'date': date, 'label': d['label'], 'items': [{'kind': k, 'time': h, 'title': title}
            for (k, h), title in zip(items, d['items'], strict=True)]}
        for (date, items), d in zip(days, t['days'], strict=True)]}
    check = {'title': t['checklist_title'], 'items': [
        {'title': x, 'done': n < 2} for n, x in enumerate(t['checklist'])]}
    flight = {'kind': 'flight', 'carrier': f['carrier'], 'id': 'KA 58', 'status': 'scheduled',
              'eta': '2026-11-16T10:40:00-08:00', 'from': 'KIX', 'to': 'SFO', 'events': [],
              'checked_at': '2026-11-01T09:12:00+09:00'}
    text = lambda role, value: {'role': role, 'parts': [{'type': 'text', 'value': value}]}
    return [
        {'id': 'store-en-request', 'title': L['itinerary']['title'], 'messages': [text('user', i['user'])]},
        {'id': 'store-en-image', 'title': i['title'], 'messages': [text('user', i['user']),
            text('assistant', f"{i['reply']}\n\n![{i['alt']}](senko://attachments/travel-friends.png)")]},
        {'id': 'store-en-trip', 'title': t['title'], 'messages': [text('user', t['user']),
            text('assistant', f"{t['reply']}\n\n{fence('trip', trip)}\n\n{fence('checklist', check)}")]},
        {'id': 'store-en-flight', 'title': f['title'], 'messages': [text('user', f['user']),
            text('assistant', f"{f['reply']}\n\n{fence('track', flight)}")]},
    ]

def itinerary(L, lang):
    s = (F / 'itinerary.html').read_text()
    it = L['itinerary']
    def config(match):
        c = json.loads(match.group(1))
        c.update({k: it[k] for k in ('title', 'kicker', 'itineraryHeading', 'days', 'periods', 'areas', 'sources')})
        return 'const c=' + json.dumps(c, ensure_ascii=False) + ';'
    s, n = re.subn(r'const c=(\{.*?\});const places=', lambda m: config(m) + 'const places=', s, flags=re.S)
    assert n == 1
    s, n = re.subn(r"const places=\[\[.*?\]\];", lambda m: 'const places=' + json.dumps(it['places'], ensure_ascii=False) + ';', s, flags=re.S)
    assert n == 1
    return s.replace('<html lang="en">', f'<html lang="{lang}"' + (' dir="rtl">' if lang in ('ar',) else '>')).replace('<title>Kyoto itinerary</title>', f"<title>{it['title']}</title>")

def sheet(L, out):
    S = L['sheet']
    wb = Workbook(); ws = wb.active; ws.title = S['tab']
    ws['A1'] = S['title']; ws['A1'].font = Font(bold=True, size=16, color='AA421D')
    for c, v in enumerate(S['headers'], 1):
        x = ws.cell(row=3, column=c, value=v)
        x.font = Font(bold=True, color='FFFFFF'); x.fill = PatternFill('solid', fgColor='AA421D'); x.alignment = Alignment(horizontal='center')
    spend = [(1, 48000), (1, 500), (1, 2400), (1, 1800), (2, 1200), (2, 6000), (2, 7500), (3, 0), (3, 5000), (3, 3600)]
    fill = PatternFill('solid', fgColor='F7F3E9')
    for i, (name, (day, yen)) in enumerate(zip(S['rows'], spend, strict=True), 4):
        ws.cell(row=i, column=1, value=name); ws.cell(row=i, column=2, value=day)
        ws.cell(row=i, column=3, value=yen).number_format = '#,##0'
        ws.cell(row=i, column=4, value=f'=ROUND(C{i}/150,2)').number_format = '$#,##0.00'
        if i % 2 == 0:
            for col in range(1, 5): ws.cell(row=i, column=col).fill = fill
    e = 4 + len(spend)
    ws.cell(row=e, column=1, value=S['total']).font = Font(bold=True)
    for col, letter, fmt in ((3, 'C', '#,##0'), (4, 'D', '$#,##0.00')):
        x = ws.cell(row=e, column=col, value=f'=SUM({letter}4:{letter}{e-1})'); x.font = Font(bold=True); x.number_format = fmt
    ws.column_dimensions['A'].width = 24
    wb.save(out / f"{S['file']}.xlsx")

def document(L, out):
    D = L['docs']; d = Document()
    t = d.add_heading(D['heading'], 0)
    for r in t.runs: r.font.color.rgb = RGBColor(0xAA, 0x42, 0x1D)
    d.add_paragraph(D['intro'])
    d.add_picture(str(F / 'kyoto-pagoda.png'), width=Inches(6.2))
    d.add_heading(D['day1'], 1); d.add_paragraph(D['day1_text'])
    for b in D['bullets']: d.add_paragraph(b, style='List Bullet')
    d.add_heading(D['day2'], 1); d.add_paragraph(D['day2_text'])
    d.save(out / f"{D['file']}.docx")

for lang in sys.argv[1:] or list(ALL):
    L = ALL[lang]; out = ROOT / 'build/store-iphone/langs' / lang; out.mkdir(parents=True, exist_ok=True)
    (out / 'chats.json').write_text(json.dumps(chats(L), ensure_ascii=False, indent=1))
    (out / 'itinerary.html').write_text(itinerary(L, lang))
    sheet(L, out); document(L, out)
    print(lang, 'ok')
