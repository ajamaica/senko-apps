"""Export the complete History review board and check its destructive/edit flows."""
from pathlib import Path
from html import escape
from playwright.sync_api import sync_playwright, expect
ROOT=Path(__file__).resolve().parent
OUT=ROOT/'screenshots'/'history-states'

def main():
 OUT.mkdir(parents=True,exist_ok=True)
 with sync_playwright() as p:
  browser=p.chromium.launch(channel='chrome')
  page=browser.new_page(viewport={'width':390,'height':844},device_scale_factor=2,reduced_motion='reduce')
  errors=[]
  page.on('pageerror',lambda e: errors.append(str(e)))
  def visit(state='list',theme='light'):
   page.goto((ROOT/'index.html').as_uri()+f'?screen=history&state={state}&theme={theme}')
   page.evaluate('document.fonts.ready')
  visit()
  states=page.evaluate('historyStates')
  for theme in ('light','dark'):
   for name,title,description,group in states:
    visit(name,theme)
    page.evaluate("if(document.activeElement?.tagName==='BUTTON') document.activeElement.blur()")
    page.locator('#history').screenshot(path=str(OUT/f'{name}-{theme}.png'))
  # Rename: blank cannot save; cancel retains data; save updates title only.
  visit('rename-empty')
  expect(page.get_by_role('button',name='Save',exact=True)).to_be_disabled()
  page.get_by_role('textbox',name='Conversation title',exact=True).fill('Studio website')
  page.get_by_role('button',name='Save',exact=True).click()
  expect(page.get_by_role('button',name='Open Studio website',exact=True)).to_be_visible()
  visit('rename')
  page.get_by_role('textbox',name='Conversation title',exact=True).fill('Discard this')
  page.get_by_role('button',name='Cancel',exact=True).click()
  expect(page.get_by_role('button',name='Open Give the studio a home',exact=True)).to_be_visible()
  # No deletion before measurements; cancel and confirm have distinct outcomes.
  visit('delete-preparing')
  expect(page.get_by_role('button',name='Delete',exact=True)).to_be_disabled()
  visit('delete')
  page.get_by_role('button',name='Cancel',exact=True).click()
  expect(page.locator('#history .chat-row')).to_have_count(6)
  visit('delete')
  page.get_by_role('button',name='Delete',exact=True).click()
  expect(page.locator('#history .chat-row')).to_have_count(5)
  visit('delete-many')
  page.get_by_role('dialog').get_by_role('button',name='Delete',exact=True).click()
  expect(page.locator('#history .chat-row')).to_have_count(4)
  visit('swipe-right')
  page.get_by_role('button',name='Pin conversation',exact=True).click()
  assert page.evaluate("state.chats.find(c=>c.id==='costs').pin")
  visit('swipe-unpin')
  page.get_by_role('button',name='Unpin conversation',exact=True).click()
  assert not page.evaluate("state.chats.find(c=>c.id==='site').pin")
  visit('selection-empty')
  expect(page.get_by_role('button',name='Export',exact=True)).to_be_disabled()
  for width in (320,430):
   page.set_viewport_size({'width':width,'height':844})
   for name in ('list','swipe-left','rename','delete-many','group-picker','selection'):
    visit(name)
    assert page.locator('#history').evaluate('e=>e.scrollWidth<=e.clientWidth+1'),(name,width)
  assert not errors,errors
  browser.close()
 # A dedicated visual board makes states visible without hunting through menus.
 sections=[]
 for group in dict.fromkeys(row[3] for row in states):
  cards=[]
  for name,title,description,section in states:
   if section!=group:continue
   cards.append(f'<article><a class="screen-link" href="index.html?screen=history&state={name}" data-state="{name}"><img loading="lazy" src="screenshots/history-states/{name}-light.png" alt="{escape(title)} mock"></a><h3>{escape(title)}</h3><p>{escape(description)}</p></article>')
  sections.append(f'<section id="{group.lower().replace(" ","-")}"><h2>{escape(group)}</h2><div class="state-grid">'+''.join(cards)+'</div></section>')
 html='''<!doctype html><html lang="en"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"><title>Senko — History states</title><link rel="stylesheet" href="style.css"><style>
 body{padding:36px clamp(20px,4vw,64px);max-width:1600px;margin:auto}.gallery-head{display:flex;justify-content:space-between;gap:24px;align-items:end;margin-bottom:24px}.gallery-head h1{font-size:clamp(34px,5vw,64px);letter-spacing:-2px;font-weight:500;margin:12px 0}.gallery-head p{max-width:560px;font-size:14px;line-height:1.7;color:var(--muted)}.gallery-head a{font-size:13px}.gallery-head button{border:1px solid #bdb19e;border-radius:24px;padding:12px 20px;min-height:48px;white-space:nowrap}.gallery-nav{display:flex;gap:20px;flex-wrap:wrap;padding:20px 0;border-top:1px solid #cfc6b6;border-bottom:1px solid #cfc6b6;margin-bottom:42px;font-size:13px}.state-grid{display:grid;grid-template-columns:repeat(auto-fit,minmax(230px,1fr));gap:32px 24px}section{margin-bottom:56px}section h2{font-size:24px;font-weight:500;letter-spacing:-.6px;margin-bottom:24px}.state-grid article{max-width:360px}.state-grid img{width:100%;border-radius:24px;border:1px solid var(--rule);display:block}.state-grid h3{font-size:16px;font-weight:500;margin:16px 0 7px}.state-grid p{font-size:12px;line-height:1.7;color:var(--muted);margin:0}.screen-link{display:block}.screen-link:focus-visible{outline:3px solid var(--accent);outline-offset:5px}footer{padding:24px 0;border-top:1px solid #cfc6b6;font-size:12px;color:var(--muted)}@media(max-width:600px){.gallery-head{display:block}.state-grid{grid-template-columns:repeat(2,minmax(0,1fr));gap:24px 12px}.state-grid img{border-radius:16px}.state-grid h3{font-size:14px}.state-grid p{font-size:11px}}
 </style></head><body><header class="gallery-head"><div><a href="index.html">← Files + History</a><h1>History, in every state.</h1><p>The same interactions, dressed for Senko. Tap any screen to try it. Sample data only; native History is unchanged.</p></div><button id="gallery-theme">View dark appearance</button></header><nav class="gallery-nav">'''
 html+=''.join(f'<a href="#{g.lower().replace(" ","-")}">{g}</a>' for g in dict.fromkeys(row[3] for row in states))+'</nav>'+''.join(sections)
 html+='''<footer>Review mocks · iOS phone states. Platform-specific actions remain conditional. No cloud requests, exports or real deletion.</footer><script>let dark=false;document.querySelector('#gallery-theme').onclick=()=>{dark=!dark;const theme=dark?'dark':'light';document.querySelectorAll('[data-state]').forEach(a=>{a.href='index.html?screen=history&state='+a.dataset.state+'&theme='+theme;a.querySelector('img').src='screenshots/history-states/'+a.dataset.state+'-'+theme+'.png'});document.querySelector('#gallery-theme').textContent=dark?'View light appearance':'View dark appearance'};</script></body></html>'''
 (ROOT/'history.html').write_text(html)
 print(f'PASS: {len(states)} History states in light/dark; rename, swipe, selection, deletion safeguards, 320/430px layouts. Gallery: {ROOT / "history.html"}')
if __name__=='__main__':main()
