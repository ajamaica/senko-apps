"""Render review artifacts and check only the mock's visible interaction contract."""
from pathlib import Path
import html
from playwright.sync_api import sync_playwright, expect

ROOT = Path(__file__).resolve().parent
OUT = ROOT / 'screenshots'


def main():
    OUT.mkdir(exist_ok=True)
    with sync_playwright() as p:
        browser = p.chromium.launch(channel='chrome')
        page = browser.new_page(viewport={'width':1300,'height':1300}, device_scale_factor=2, reduced_motion='reduce')
        errors = []
        page.on('pageerror', lambda e: errors.append(str(e)))
        def go(state='', theme='light', extra=''):
            query = f'?state={state}&theme={theme}{extra}' if state else ''
            page.goto((ROOT / 'index.html').as_uri() + query)
            page.evaluate('document.fonts.ready')
        go()
        page.screenshot(path=str(OUT / '00-overview-light.png'), full_page=True)
        page.get_by_role('button', name='Dark appearance').click()
        page.screenshot(path=str(OUT / '00-overview-dark.png'), full_page=True)
        page.goto((ROOT / 'index.html').as_uri() + '?view=computer')
        page.evaluate('document.fonts.ready')
        page.screenshot(path=str(OUT / '00-computer-thinking-light.png'), full_page=True)
        page.get_by_role('button', name='Dark appearance').click()
        page.screenshot(path=str(OUT / '00-computer-thinking-dark.png'), full_page=True)
        specs = page.evaluate('Object.entries(CARD_SPECS).map(([key,s])=>({key,title:s.title,note:s.note,body:richCard(key)}))')
        assert len(specs) == 24, 'Cover every registered rich-card renderer'
        entries = ''.join(f'<article class="card-study"><h2><a href="index.html?state=card-{c["key"]}">{html.escape(c["title"])}</a></h2><div class="phone">{c["body"]}</div><p class="study-note">{html.escape(c["note"])}</p></article>' for c in specs)
        (ROOT / 'cards.html').write_text('''<!doctype html><html lang="en"><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"><title>Senko · All chat cards</title><link rel="stylesheet" href="style.css"><style>a{color:inherit}h1{font-size:44px;letter-spacing:-2px}header{max-width:1500px;margin:auto;padding:32px 28px 0}header p{color:var(--muted);margin:14px 0}header nav{display:flex;gap:16px;align-items:center;flex-wrap:wrap}</style><header><nav><a href="index.html">Chat proposal</a><a href="index.html?view=computer">Computer & Thinking</a><button id="gallery-theme">Dark appearance</button></nav><h1>Every card, still itself.</h1><p>24 registered card types · fictional sample data · visual specimens. Open a card title for the interactive Chat mock. Existing native actions and platform availability remain.</p></header><main class="card-grid">''' + entries + '''</main><script>document.querySelector('#gallery-theme').onclick=()=>{document.querySelectorAll('.phone').forEach(p=>p.classList.toggle('dark'));const dark=document.querySelector('.phone').classList.contains('dark');document.querySelector('#gallery-theme').textContent=dark?'Light appearance':'Dark appearance'};document.querySelectorAll('.card-grid button,.card-grid select').forEach(e=>{e.disabled=true;e.style.opacity='1'});</script></html>''')
        page.goto((ROOT / 'index.html').as_uri() + '?view=media')
        page.evaluate('document.fonts.ready')
        page.evaluate('Promise.all([...document.images].map(i=>i.decode()))')
        page.screenshot(path=str(OUT / '00-images-steps-light.png'), full_page=True)
        page.get_by_role('button', name='Dark appearance').click()
        page.screenshot(path=str(OUT / '00-images-steps-dark.png'), full_page=True)
        states = page.evaluate('STATES')
        cards = []
        for state, label, note in states:
            for theme in ('light', 'dark'):
                go(state, theme)
                page.evaluate('Promise.all([...document.images].map(i=>i.decode()))')
                phone = page.locator('.phone')
                assert phone.evaluate('(e) => e.scrollWidth <= e.clientWidth'), (state, theme, 'phone overflow')
                assert page.locator('.transcript').evaluate('(e) => e.scrollWidth <= e.clientWidth'), (state, theme, 'transcript overflow')
                filename = f'{label[:2]}-{state}-{theme}.png'
                phone.screenshot(path=str(OUT / filename))
                cards.append((state, label, note, theme, filename))
        for theme in ('light', 'dark'):
            go('ready', theme, '&compact=1&large=1')
            assert page.locator('.transcript').evaluate('(e)=>e.scrollWidth<=e.clientWidth')
            page.locator('.phone').screenshot(path=str(OUT / f'17-large-text-compact-{theme}.png'))
        # Critical stateful action: Stop -> Queue -> Stop without a rerender losing the draft.
        go('working')
        expect(page.get_by_role('button', name='Stop generating', exact=True)).to_be_enabled()
        page.get_by_role('textbox', name='Message', exact=True).fill('Keep a $400 reserve.')
        expect(page.get_by_role('button', name='Add to queue', exact=True)).to_be_enabled()
        page.get_by_role('button', name='More options', exact=True).click()
        page.get_by_role('button', name='Close sheet', exact=True).click()
        expect(page.get_by_role('textbox', name='Message', exact=True)).to_have_value('Keep a $400 reserve.')
        page.get_by_role('button', name='Add to queue', exact=True).click()
        expect(page.locator('.queued')).to_contain_text('Keep a $400 reserve.')
        expect(page.get_by_role('textbox', name='Message', exact=True)).to_have_value('')
        page.get_by_role('button', name='Withdraw queued message', exact=True).click()
        expect(page.locator('.queued')).to_have_count(0)
        page.get_by_role('button', name='Stop generating', exact=True).click()
        expect(page.get_by_role('button', name='Resume', exact=True)).to_be_visible()
        # Attachments alone remain sendable, removing the last content disables Send.
        go('attachments')
        page.get_by_role('textbox', name='Message', exact=True).fill('')
        expect(page.get_by_role('button', name='Send', exact=True)).to_be_enabled()
        page.get_by_role('button', name='Remove attachment', exact=True).click()
        expect(page.get_by_role('button', name='Send', exact=True)).to_be_disabled()
        page.get_by_role('button', name='Add attachment', exact=True).click()
        for label in ('Take photo', 'Photos & videos', 'Choose file'):
            expect(page.get_by_role('button', name=label, exact=True)).to_be_visible()
        # Native menu entry is long-press/right-click; cancel must not destroy content.
        go('ready')
        page.locator('.user').click(button='right')
        page.get_by_role('button', name='Delete From Here', exact=True).click()
        expect(page.get_by_text('This message and all messages after it will be deleted. This cannot be undone.')).to_be_visible()
        page.get_by_role('button', name='Cancel', exact=True).click()
        expect(page.locator('.artifact')).to_be_visible()
        go('voice')
        page.get_by_role('button', name='Pause conversation', exact=True).click()
        expect(page.get_by_text('Paused', exact=True)).to_be_visible()
        page.get_by_role('button', name='Voice settings', exact=True).click()
        page.get_by_role('switch', name='Conversational mode').click()
        expect(page.get_by_role('switch', name='Conversational mode')).to_have_attribute('aria-checked', 'false')
        page.get_by_role('button', name='Close sheet', exact=True).click()
        page.get_by_role('button', name='Switch to text', exact=True).click()
        expect(page.get_by_role('textbox', name='Message', exact=True)).to_have_value('Can we lower the event cost?')
        # Senko Computer: close preserves draft, steps change body, open is a boundary.
        go('terminal-live')
        expect(page.get_by_role('dialog', name='Senko Computer')).to_be_visible()
        expect(page.locator('.resource-ribbon')).to_contain_text('CPU')
        page.get_by_role('button', name='Previous step', exact=True).click()
        expect(page.locator('.web-preview')).to_be_visible()
        page.get_by_role('button', name='Next step', exact=True).click()
        expect(page.locator('.terminal-pane')).to_be_visible()
        page.get_by_role('button', name='Open terminal', exact=True).click()
        expect(page.get_by_role('status')).to_contain_text('existing terminal')
        go('browser-live')
        expect(page.get_by_role('button', name='Take over browser')).to_be_visible()
        go('thinking')
        expect(page.get_by_role('status')).to_have_attribute('aria-label', 'Senko is thinking')
        expect(page.get_by_role('button', name='Stop generating', exact=True)).to_be_enabled()
        assert page.locator('.thinking-dots i').first.evaluate('(e)=>getComputedStyle(e).animationName') == 'none'
        page.emulate_media(reduced_motion='no-preference')
        assert page.locator('.thinking-dots i').first.evaluate('(e)=>getComputedStyle(e).animationName') == 'thinking-dot'
        page.emulate_media(reduced_motion='reduce')
        go('card-history')
        page.get_by_role('button', name='Enable actions', exact=True).click()
        expect(page.get_by_role('button', name='Add to Calendar', exact=True)).to_be_visible()
        go('card-action-busy')
        expect(page.get_by_role('button', name='Adding…', exact=True)).to_be_disabled()
        go('card-checklist')
        page.get_by_role('button', name='Set up the studio', exact=True).click()
        expect(page.locator('.rich-caption')).to_have_text('2 / 3 complete')
        go('card-receipt')
        page.get_by_label('People', exact=True).select_option('2')
        expect(page.locator('.receipt-total')).to_contain_text('$84.00')
        # Media distinctions: local loading, independent removal, image-only send and gallery pairing.
        go('media-image-only')
        expect(page.get_by_role('button', name='Send', exact=True)).to_be_enabled()
        page.get_by_role('button', name='Remove Opening-poster.png', exact=True).click()
        expect(page.get_by_role('button', name='Send', exact=True)).to_be_disabled()
        go('media-loading')
        expect(page.get_by_role('button', name='Send', exact=True)).to_be_disabled()
        go('media-failed')
        page.get_by_role('button', name='Remove Photo', exact=True).click()
        expect(page.get_by_role('button', name='Preview Opening-poster.png', exact=True)).to_be_visible()
        expect(page.get_by_role('button', name='Send', exact=True)).to_be_enabled()
        go('media-draft-image')
        page.get_by_role('button', name='Preview Opening-poster.png', exact=True).click()
        expect(page.get_by_role('dialog', name='Attachment preview', exact=True)).to_be_visible()
        page.get_by_role('button', name='Close sheet', exact=True).click()
        expect(page.get_by_role('textbox', name='Message', exact=True)).to_have_value('Make a square version of this for opening night.')
        go('media-sent-images')
        page.get_by_role('button', name='Preview Orange-study.svg', exact=True).click()
        expect(page.locator('.viewer-caption')).to_have_text('Orange-study.svg')
        page.locator('.viewer-canvas').focus()
        page.keyboard.press('ArrowLeft')
        expect(page.locator('.viewer-caption')).to_have_text('Opening-poster.png')
        page.get_by_role('button', name='Close image', exact=True).click()
        expect(page.locator('.sent-media .media-item')).to_have_count(2)
        go('agent-running')
        expect(page.get_by_role('button', name='Stop this tool', exact=True)).to_be_visible()
        expect(page.get_by_role('button', name='Stop generating', exact=True)).to_be_visible()
        page.get_by_role('button', name='Read studio preferences', exact=False).click()
        expect(page.get_by_role('dialog', name='Senko Computer')).to_be_visible()
        expect(page.locator('.step-info')).to_contain_text('Read')
        # All new surfaces must also fit narrow phones; vertical scrolling remains available.
        for state in [s[0] for s in states if s[0].startswith(('card-','media-','agent-'))] + ['terminal-live','browser-live','thinking']:
            go(state, extra='&compact=1')
            assert page.locator('.phone').evaluate('(e)=>e.scrollWidth<=e.clientWidth'), state
            assert page.locator('.transcript').evaluate('(e)=>e.scrollWidth<=e.clientWidth'), state
        assert not errors, errors
        browser.close()
    items = ''.join(f'<article><a href="index.html?state={state}&theme={theme}"><img loading="lazy" src="screenshots/{filename}" alt="{html.escape(label)} — {theme}"></a><h2>{html.escape(label)} · {theme}</h2><p>{html.escape(note)}</p></article>' for state,label,note,theme,filename in cards)
    (ROOT / 'states.html').write_text('''<!doctype html><html lang="en"><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"><title>Senko Chat · All states</title><link rel="stylesheet" href="style.css"><style>main{max-width:1500px;margin:auto;padding:20px;display:grid;grid-template-columns:repeat(auto-fit,minmax(260px,1fr));gap:32px 24px}article img{width:100%;height:auto;display:block}article h2{font-size:15px;margin-top:16px}article p{font-size:12px;color:var(--muted);margin-top:8px}header a{color:inherit}header{padding:32px;max-width:1500px;margin:auto}</style><header><a href="index.html">← Interactive proposal</a> · <a href="computer.html">Computer & Thinking</a> · <a href="cards.html">All cards</a> · <a href="media.html">Images & steps</a><h1>Chat, in every state.</h1><p>Visual mocks only. Tap a screenshot to explore that state.</p></header><main>''' + items + '</main></html>')
    print(f'Exported {len(cards)+8} images; mock interaction and overflow checks passed.')

if __name__ == '__main__':
    main()
