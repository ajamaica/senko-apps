"""Export mockups and exercise review interactions. Never touches native app data."""
from pathlib import Path
import html
from playwright.sync_api import sync_playwright, expect

ROOT=Path(__file__).resolve().parent
OUT=ROOT/'screenshots'


def main():
    OUT.mkdir(exist_ok=True)
    with sync_playwright() as p:
        browser=p.chromium.launch(channel='chrome')
        page=browser.new_page(viewport={'width':1710,'height':1200},device_scale_factor=2,reduced_motion='reduce')
        errors=[]
        page.on('pageerror',lambda e:errors.append(str(e)))
        def go(query=''):
            page.goto((ROOT/'index.html').as_uri()+query)
            page.evaluate('document.fonts.ready')
        # Capture actual local sample-page renderings for the square tab previews.
        preview=browser.new_page(viewport={'width':390,'height':650},device_scale_factor=2)
        for sample in ('offbeat','guide','type'):
            preview.goto((ROOT/'index.html').as_uri()+f'?samplePage={sample}')
            preview.evaluate('document.fonts.ready')
            preview.screenshot(path=str(ROOT/'assets'/f'browser-{sample}.png'))
        preview.close()
        go()
        states=page.evaluate('STATES')
        page.screenshot(path=str(OUT/'00-overview-light.png'),full_page=True)
        page.get_by_role('button',name='Dark appearance',exact=True).click()
        page.screenshot(path=str(OUT/'00-overview-dark.png'),full_page=True)
        cards=[]
        for app,choices in states.items():
            for mode,label in choices:
                for theme in ('light','dark'):
                    go(f'?app={app}&state={mode}&theme={theme}')
                    phone=page.locator('#'+app)
                    phone.locator(':focus').evaluate_all('nodes=>nodes.forEach(n=>n.blur())')
                    filename=f'{app}-{mode}-{theme}.png'
                    assert phone.locator('img').evaluate_all('images=>images.every(i=>i.complete&&i.naturalWidth>0)'),filename
                    phone.screenshot(path=str(OUT/filename))
                    cards.append((app,mode,label,theme,filename))
        # Current file access remains direct; context actions preserve rename, duplicate, deletion.
        go('?app=office&state=docs')
        office=page.locator('#office')
        office.get_by_role('button',name='Open Studio brief',exact=True).click()
        expect(office.get_by_role('status')).to_contain_text('existing Docs editor directly')
        office.get_by_role('button',name='Open Studio brief',exact=True).click(button='right')
        office.get_by_role('button',name='Rename',exact=True).click()
        office.get_by_role('textbox',name='Name',exact=True).fill('A|B & <notes>')
        office.get_by_role('button',name='Save',exact=True).click()
        expect(office.get_by_role('button',name='Open A|B & <notes>',exact=True)).to_be_visible()
        office.get_by_role('button',name='Open A|B & <notes>',exact=True).click(button='right')
        office.get_by_role('button',name='Delete',exact=True).click()
        office.get_by_role('button',name='Cancel',exact=True).click()
        expect(office.get_by_role('button',name='Open A|B & <notes>',exact=True)).to_be_visible()
        office.get_by_role('button',name='Open A|B & <notes>',exact=True).click(button='right')
        office.get_by_role('button',name='Delete',exact=True).click()
        office.get_by_role('button',name='Delete',exact=True).click()
        expect(office.get_by_role('button',name='Open A|B & <notes>',exact=True)).to_have_count(0)
        # Preserve Terminal as one workspace without a create or delete control.
        go('?app=production&state=terminal')
        prod=page.locator('#production')
        expect(prod.get_by_role('button',name='New or import',exact=True)).to_have_count(0)
        expect(prod.get_by_role('button',name='Terminal Work with commands')).to_be_visible()
        # Voice never records; its visible stop/pause and language states remain testable.
        go('?app=voice&state=translate')
        voice=page.locator('#voice')
        voice.get_by_role('button',name='Start listening',exact=True).click()
        expect(voice.get_by_role('button',name='Pause listening',exact=True)).to_be_visible()
        voice.get_by_role('button',name='Pause listening',exact=True).click()
        voice.get_by_role('button',name='Notes',exact=True).click()
        voice.get_by_role('button',name='Start listening',exact=True).click()
        expect(voice.get_by_role('button',name='Stop',exact=True)).to_be_visible()
        voice.get_by_role('button',name='Stop',exact=True).click()
        voice.get_by_role('button',name='Create notes',exact=True).click()
        expect(voice.get_by_role('heading',name='A clear direction.')).to_be_visible()
        # Thumbnail rows share the Files action affordance and still open directly.
        go('?app=production&state=images')
        prod=page.locator('#production')
        prod.get_by_role('button',name='Actions for Orange study',exact=True).click()
        expect(prod.get_by_role('button',name='Export',exact=True)).to_be_visible()
        go('?app=production&state=image-new')
        prod.locator('select[name=format]').select_option('custom')
        expect(prod.get_by_role('spinbutton',name='Width in pixels')).to_be_visible()
        go('?app=voice&state=senko')
        voice.get_by_role('button',name='Start listening',exact=True).click()
        expect(voice.get_by_role('heading',name='Senko',exact=True)).to_be_visible()
        expect(voice.get_by_role('button',name='Pause listening',exact=True)).to_be_visible()
        go('?app=voice&state=recording')
        expect(voice.get_by_role('button',name='Create notes',exact=True)).to_be_disabled()
        go('?app=browser&state=agent')
        browser_phone=page.locator('#browser')
        expect(browser_phone.get_by_role('textbox',name='Website address')).to_be_disabled()
        expect(browser_phone.get_by_role('button',name='Close tabs and clear data')).to_be_disabled()
        expect(browser_phone.get_by_role('button',name='Browser menu')).to_be_enabled()
        browser_phone.get_by_role('button',name='Take over').click()
        expect(browser_phone.get_by_role('textbox',name='Website address')).to_be_enabled()
        browser_phone.get_by_role('button',name='Close tabs and clear data').click()
        browser_phone.get_by_role('button',name='Cancel',exact=True).click()
        expect(browser_phone.get_by_role('button',name='Show tabs')).to_have_text('3')
        # Tab thumbnails open their matching page; Settings choices persist in this mock.
        go('?app=browser&state=tabs')
        browser_phone=page.locator('#browser')
        expect(browser_phone.locator('.tab-preview img')).to_have_count(3)
        browser_phone.get_by_role('button',name='Open Paper & print guide',exact=True).click()
        expect(browser_phone.get_by_role('textbox',name='Website address')).to_have_value('fieldnotes.example')
        expect(browser_phone.locator('.paper-site')).to_be_visible()
        browser_phone.get_by_role('button',name='Show tabs').click()
        expect(browser_phone.get_by_role('button',name='Open Paper & print guide')).to_have_attribute('aria-pressed','true')
        browser_phone.get_by_role('button',name='Close Type specimen',exact=True).click()
        expect(browser_phone.locator('.tab-card')).to_have_count(2)
        go('?app=browser&state=settings')
        browser_phone.get_by_role('button',name='Browser identity Mobile Safari').click()
        browser_phone.get_by_role('button',name='Desktop Safari',exact=True).click()
        browser_phone.get_by_role('button',name='Back to settings').click()
        expect(browser_phone.get_by_role('button',name='Browser identity Desktop Safari')).to_be_visible()
        browser_phone.get_by_role('button',name='Page size Automatic · follows browser identity').click()
        browser_phone.get_by_role('button',name='Custom',exact=True).click()
        browser_phone.get_by_role('button',name='Laptop',exact=True).click()
        browser_phone.get_by_role('button',name='Apply size',exact=True).click()
        expect(browser_phone.get_by_role('button',name='Page size 1280 × 800')).to_be_visible()
        browser_phone.get_by_role('button',name='Cookies & storage 12 cookies · 3 websites').click()
        browser_phone.get_by_role('textbox',name='Filter websites').fill('offbeat')
        expect(browser_phone.locator('.cookie-row:visible')).to_have_count(1)
        browser_phone.get_by_role('button',name='Delete data for offbeat.studio').click()
        browser_phone.get_by_role('button',name='Cancel',exact=True).click()
        expect(browser_phone.locator('.cookie-row')).to_have_count(3)
        # Translate keeps inputs fixed while listening, and typing stays in the conversation.
        for width in (320,390,430):
            page.set_viewport_size({'width':width,'height':844})
            go('?app=voice&state=translate')
            voice=page.locator('#voice')
            paused_inputs=voice.locator('.translate-inputs').bounding_box()
            voice.get_by_role('button',name='Start listening',exact=True).click()
            listening_inputs=voice.locator('.translate-inputs').bounding_box()
            assert abs(paused_inputs['y']-listening_inputs['y'])<1
            assert voice.locator('.speaker-entry').evaluate_all("nodes=>nodes.every(n=>{const r=n.getBoundingClientRect(),p=n.closest('.phone').getBoundingClientRect();return r.top>=p.top&&r.bottom<=p.bottom})")
            for lang in ('English','Spanish'):
                voice.get_by_role('button',name='Type in '+lang,exact=True).click()
                expect(voice.get_by_role('dialog')).to_have_count(0)
                expect(voice.get_by_role('heading',name='Translate',exact=True)).to_be_visible()
                expect(voice.locator('.translate-result')).to_have_count(2)
                expect(voice.get_by_role('button',name='Pause listening',exact=True)).to_have_count(0)
                editor=voice.get_by_role('textbox',name='Text to translate in '+lang)
                expect(editor).to_be_visible()
                assert editor.evaluate("n=>{const r=n.getBoundingClientRect(),k=n.closest('.phone').querySelector('.mock-keyboard').getBoundingClientRect();return r.bottom<=k.top}")
                expect(editor).to_have_value('')
                editor.fill('Keep this draft')
                voice.get_by_role('button',name='Finish typing',exact=True).click()
                expect(voice.locator('.mock-keyboard')).to_have_count(0)
            voice.get_by_role('button',name='Type in English',exact=True).click()
            expect(voice.get_by_role('textbox',name='Text to translate in English')).to_have_value('Keep this draft')
            voice.get_by_role('button',name='Finish typing',exact=True).click()
            go('?app=voice&state=translate-empty')
            voice.get_by_role('button',name='Start listening',exact=True).click()
            expect(voice.locator('.translate-result')).to_have_count(0)
            voice.get_by_role('button',name='Type in English',exact=True).click()
            voice.get_by_role('textbox',name='Text to translate in English').fill('Hello')
            voice.get_by_role('button',name='Translate text',exact=True).click()
            expect(voice.locator('.translate-result')).to_have_count(1)
            expect(voice.locator('.translate-result .source')).to_have_text('Hello')
        # All four surfaces fit a narrow phone, including their menu and form states.
        for width in (320,390,430):
            page.set_viewport_size({'width':width,'height':844})
            for app,choices in states.items():
                for mode,_ in choices:
                    go(f'?app={app}&state={mode}')
                    assert page.evaluate('document.documentElement.scrollWidth <= innerWidth'),(app,mode,width)
                    assert page.locator('#'+app).evaluate('e=>e.scrollWidth<=e.clientWidth+1'),(app,mode,width)
        assert not errors,errors
        browser.close()
    sections=[]
    for theme in ('light','dark'):
        for app in states:
            items=[c for c in cards if c[0]==app and c[3]==theme]
            sections.append(f'<header class="review"><div><p class="eyebrow">{app.upper()} / {theme.upper()}</p><h1>{app.title()} states</h1></div></header><div class="state-board">'+''.join(f'<a href="index.html?app={app}&amp;state={mode}&amp;theme={theme}"><img src="screenshots/{file}" loading="lazy" alt="{html.escape(label)} in {theme}"><h3>{html.escape(label)}</h3></a>' for _,mode,label,_,file in items)+'</div>')
    (ROOT/'states.html').write_text('<!doctype html><html lang="en"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"><title>Senko suite · State review</title><link rel="stylesheet" href="style.css"></head><body><header class="review"><div><p class="eyebrow">MOCKUPS FOR APPROVAL</p><h1>Every surface. The same language.</h1><p>Selected interaction states for review. Sample content; native editors and system pickers remain separate.</p></div><a class="review-link" href="index.html">Open interactive board ↗</a></header>'+''.join(sections)+'</body></html>')
    print(f'PASS: {len(cards)} light/dark captures, direct file opening, rename/delete/cancel, Voice pause/stop, Terminal boundary, and all states at 320/390/430px.')

if __name__=='__main__':main()
