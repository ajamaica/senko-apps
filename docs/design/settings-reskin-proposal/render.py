"""Export review-only mockups locally and verify their interactions, not native functionality."""
from pathlib import Path
from html import escape
from playwright.sync_api import sync_playwright, expect
ROOT=Path(__file__).resolve().parent
OUT=ROOT/'screenshots'
def main():
    OUT.mkdir(exist_ok=True)
    with sync_playwright() as p:
        browser=p.chromium.launch(channel='chrome')
        page=browser.new_page(viewport={'width':1320,'height':1150},device_scale_factor=2,reduced_motion='reduce')
        errors=[];page.on('pageerror',lambda e:errors.append(str(e)))
        def go(state='',theme='light',platform='ios',extra=''):
            page.goto((ROOT/'index.html').as_uri()+f'?state={state}&theme={theme}&platform={platform}{extra}')
            page.evaluate('document.fonts.ready')
            page.evaluate('Promise.all([...document.images].map(i=>i.decode()))')
        go();page.screenshot(path=str(OUT/'00-overview-light.png'),full_page=True)
        page.get_by_role('button',name='Dark appearance',exact=True).click()
        page.screenshot(path=str(OUT/'00-overview-dark.png'),full_page=True)
        states=page.evaluate('STATES');exports=[]
        for platform in ('ios','android'):
            for state,label,note in states:
                for theme in ('light','dark'):
                    go(state,theme,platform)
                    assert page.locator('.phone').evaluate('(e)=>e.scrollWidth<=e.clientWidth'),(state,theme,'phone overflow')
                    assert page.locator('.scroller').evaluate('(e)=>e.scrollWidth<=e.clientWidth'),(state,theme,'content overflow')
                    filename=f'{platform}-{state}-{theme}.png'
                    page.locator('.phone').screenshot(path=str(OUT/filename))
                    exports.append((filename,label,note,platform,theme))
        go('settings');page.get_by_role('button',name='AI connection').click()
        expect(page.locator('.topbar h2')).to_have_text('AI connection')
        page.get_by_role('button',name='Back',exact=True).click()
        expect(page.locator('.topbar h2')).to_have_text('Settings')
        go('appearance');page.locator('[data-themechoice="Dark"]').click()
        expect(page.locator('.phone')).to_have_class('phone dark')
        page.get_by_role('button',name='Senko',exact=True).click()
        expect(page.get_by_role('button',name='Senko',exact=True)).to_have_attribute('aria-pressed','true')
        go('provider');expect(page.locator('[data-field="key"]')).to_have_attribute('type','password')
        page.get_by_role('button',name='Reveal API key').click()
        expect(page.locator('[data-field="key"]')).to_have_attribute('type','text')
        page.get_by_role('button',name='Delete Provider',exact=True).click()
        expect(page.get_by_role('dialog',name='Confirm deletion')).to_be_visible()
        page.get_by_role('button',name='Close sheet',exact=True).click()
        expect(page.locator('[data-field="providerName"]')).to_have_value('Studio')
        go('integrations');page.get_by_role('textbox',name='Find an integration').fill('zzzz')
        expect(page.get_by_text('No matching integrations',exact=True)).to_be_visible()
        page.get_by_role('textbox',name='Find an integration').fill('GitHub')
        expect(page.locator('.integration-row')).to_have_count(1)
        go('integration');expect(page.get_by_role('button',name='Connect GitHub',exact=True)).to_be_disabled()
        page.locator('[data-field="token"]').fill('local-review-only')
        expect(page.get_by_role('button',name='Connect GitHub',exact=True)).to_be_enabled()
        go('mcp-form');expect(page.get_by_role('button',name='Save service',exact=True)).to_be_disabled()
        page.locator('[data-field="name"]').fill('studio-tools')
        page.locator('[data-field="url"]').fill('https://tools.example/mcp')
        expect(page.get_by_role('button',name='Save service',exact=True)).to_be_enabled()
        page.locator('[data-field="transport"]').select_option('STDIO')
        expect(page.get_by_role('button',name='Save service',exact=True)).to_be_disabled()
        page.locator('[data-field="command"]').fill('node')
        page.locator('[data-field="transport"]').select_option('HTTP')
        expect(page.locator('[data-field="url"]')).to_have_value('https://tools.example/mcp')
        expect(page.locator('[data-field="name"]')).to_have_value('studio-tools')
        for state in ('settings','appearance','mcp-form'):
            go(state,extra='&large=1')
            assert page.locator('.scroller').evaluate('(e)=>e.scrollWidth<=e.clientWidth')
            page.locator('.phone').screenshot(path=str(OUT/f'large-{state}.png'))
        go('advanced',platform='android');expect(page.get_by_role('button',name='iCloud sync')).to_have_count(0)
        go('advanced',platform='ios');expect(page.get_by_role('button',name='iCloud sync')).to_have_count(1)
        go('settings');page.get_by_role('button',name='Close Settings').click()
        expect(page.get_by_role('status')).to_contain_text('Nothing was changed')
        assert not errors,errors
        browser.close()
    cards=''.join(f'<figure><a href="index.html?state={f.split("-",1)[1].rsplit("-",1)[0]}&platform={platform}&theme={theme}"><img loading="lazy" src="screenshots/{f}" alt="{escape(label)} {platform} {theme}"></a><figcaption>{escape(label)} · {platform} · {theme}<p>{escape(note)}</p></figcaption></figure>' for f,label,note,platform,theme in exports)
    (ROOT/'gallery.html').write_text('''<!doctype html><html lang="en"><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"><title>Settings · All states</title><link rel="stylesheet" href="style.css"><style>main{display:grid;grid-template-columns:repeat(auto-fill,minmax(240px,1fr));gap:28px;padding:24px;max-width:1500px;margin:auto}figure{margin:0}img{width:100%;border-radius:22px}figcaption{font-size:13px;margin-top:12px}figcaption p{color:var(--muted);font-size:11px;margin-top:5px}</style><header class="review"><div><p class="eyebrow">SENKO / SETTINGS MOCKS</p><h1>Every state.</h1><p>Review specimens. No native app changes.</p></div><a href="index.html">Open interactive proposal</a></header><main>'''+cards+'</main></html>')
    print(f'PASS: {len(exports)} screen captures + 2 overviews + 3 large-text specimens; mock checks pass.')
if __name__=='__main__':main()
