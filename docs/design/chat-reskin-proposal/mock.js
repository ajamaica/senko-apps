/* Visual review only. No network, storage, recording, or native app calls. */
const PATHS={back:'m15 5-7 7 7 7',down:'m7 10 5 5 5-5',up:'m7 14 5-5 5 5',right:'m9 5 7 7-7 7',more:'M5 12h.01M12 12h.01M19 12h.01',plus:'M12 5v14M5 12h14',x:'m6 6 12 12M18 6 6 18',send:'M12 20V4m-7 7 7-7 7 7',stop:'M6 6h12v12H6z',queue:'M4 5h12M4 10h8M4 15h5M17 13v8m-4-4h8',mic:'M9 5a3 3 0 0 1 6 0v7a3 3 0 0 1-6 0zM5 10v2a7 7 0 0 0 14 0v-2M12 19v3m-3 0h6',check:'m5 12 4 4L19 6',file:'M6 3h8l4 4v14H6zM14 3v5h4M9 12h6M9 16h6',sheet:'M4 4h16v16H4zM4 10h16M10 4v16M4 15h16',terminal:'M3 4h18v16H3zM7 9l3 3-3 3m6 0h4',copy:'M9 9h11v12H9zM15 9V3H3v12h6',edit:'m4 16 12-12 4 4L8 20H4zm9-9 4 4',retry:'M4 10a8 8 0 1 1 1 8M4 4v6h6',trash:'M3 6h18M9 6V3h6v3M6 6l1 15h10l1-15M10 10v7m4-7v7',photo:'M3 4h18v16H3zM3 17l5-5 4 4 3-3 6 6M8 8h.01',camera:'M3 7h4l2-3h6l2 3h4v14H3zM16 13a4 4 0 1 1-8 0 4 4 0 0 1 8 0',folder:'M3 5h7l2 3h9v12H3z',globe:'M21 12a9 9 0 1 1-18 0 9 9 0 0 1 18 0M3 12h18M12 3c5 5 5 13 0 18-5-5-5-13 0-18',speaker:'M4 9h4l5-4v14l-5-4H4zM16 8c3 2 3 6 0 8m3-11c5 4 5 10 0 14',sliders:'M4 6h7m4 0h5M4 18h3m4 0h9M11 3v6M7 15v6',info:'M12 11v6m0-10h.01M21 12a9 9 0 1 1-18 0 9 9 0 0 1 18 0',clock:'M12 7v5l3 2M21 12a9 9 0 1 1-18 0 9 9 0 0 1 18 0',pause:'M8 5v14M16 5v14',keyboard:'M2 5h20v14H2zM6 9h.01m4 0h.01m4 0h.01m4 0h.01M6 13h.01m4 0h.01m4 0h.01m4 0h.01M8 16h8',gear:'m9 3-1 3-3 1 1 4-2 2 2 4 3-1 3 3 3-2 4 1 1-4-2-3 1-3-4-1-2-3zM15 12a3 3 0 1 1-6 0 3 3 0 0 1 6 0',brain:'M12 4c-4-4-8 0-6 4-5 2-3 8 0 8-1 5 6 6 6 2V4m0 0c4-4 8 0 6 4 5 2 3 8 0 8 1 5-6 6-6 2M7 9l5 3m5-3-5 3',lock:'M5 10h14v11H5zM8 10V6a4 4 0 0 1 8 0v4',wifi:'M3 9c5-5 13-5 18 0M6 12c3-3 9-3 12 0m-9 3c2-2 4-2 6 0m-3 3h.01',signal:'M3 20v-4m5 4v-8m5 8V8m5 12V4'};
PATHS.download='M12 3v12m-5-5 5 5 5-5M4 17v4h16v-4';
PATHS.share='M12 16V3m-4 4 4-4 4 4M7 10H4v11h16V10h-3';
PATHS.print='M6 8V3h12v5M6 17H3V9h18v8h-3M6 14h12v8H6z';
PATHS.takeover='M8 12V5a2 2 0 0 1 4 0v6m0-2 3 1 3 1 2 2v5l-3 4H9l-5-7a2 2 0 0 1 3-2l1 1M16 3a5 5 0 0 1 5 5';
const icon=n=>n==='more'?'<svg class="icon" viewBox="0 0 24 24" aria-hidden="true"><circle cx="5" cy="12" r="1.6" fill="currentColor" stroke="none"/><circle cx="12" cy="12" r="1.6" fill="currentColor" stroke="none"/><circle cx="19" cy="12" r="1.6" fill="currentColor" stroke="none"/></svg>':`<svg class="icon" viewBox="0 0 24 24" aria-hidden="true"><path d="${PATHS[n]||PATHS.file}"/></svg>`;
const esc=s=>String(s).replace(/[&<>"']/g,c=>({'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;',"'":'&#39;'}[c]));
const btn=(name,glyph,action,cls='circle',extra='')=>`<button class="${cls}" aria-label="${esc(name)}" data-action="${action}" ${extra}>${icon(glyph)}${cls.includes('circle')?'':esc(name)}</button>`;
const STATES=[
 ['ready','01 · Finished reply','Results stay in the conversation. Existing artifact Open action; long-press/right-click the user message for its menu.'],
 ['working','02 · Working / Stop','Tool details remain expandable. An empty composer shows Stop while Senko is working.'],
 ['queue','03 · Draft / Queue','Typing during a reply changes the same action to Add to queue. Queued messages keep Withdraw.'],
 ['attachments','04 · Attachment + keyboard','The file is a draft attachment. Remove, preview, +, microphone and Send remain in place. Keyboard is a schematic system placeholder.'],
 ['attachment-menu','05 · Add attachment','The existing three sources: Take photo, Photos & videos, Choose file.'],
 ['message-actions','06 · Message actions','Existing context-menu actions and availability rules remain. Destructive actions still confirm.'],
 ['editing','07 · Edit message','Editing remains in the composer. The exit-edit control stays beside +.'],
 ['error','08 · Failed reply','Error details, Copy Error and Retry stay visible and actionable.'],
 ['interrupted','09 · Interrupted reply','Resume remains an explicit action; the mock never silently retries.'],
 ['thinking','10 · Thinking animation','The existing small waiting indicator: assistant name and three gently moving dots. Stop stays available; Reduce Motion keeps the dots still.'],
 ['tool-detail','11 · Tool details','Existing detail sheet, output and contextual actions. This sample shows a completed command.'],
 ['options','12 · Chat options','Same hierarchy: options, On this phone, Chat details, Advanced.'],
 ['voice','13 · Conversational voice','Voice stays inside the composer with Pause, transcript editing and settings. No recording in this mock.'],
 ['empty','14 · New chat','No new welcome dashboard, tabs or suggestions. Existing focus and keyboard behavior must remain.'],
 ['waiting','15 · Scheduled wait','Waiting remains distinct from streaming. Expand to see the reason and Cancel.'],
 ['scrolled','16 · Reading earlier','Existing earlier-turn and return-to-bottom controls remain separate from the composer.']
];
STATES.push(...COMPUTER_STATES,...CARD_STATES,...MEDIA_STATES,
 ['reply-usage','62 · Reply usage / iOS','iOS: tap blank space near the bottom of a reply to reveal or hide its existing ctx/in/out/cache capsule. Hidden by default.'],
 ['token-usage','63 · Token usage / iOS','Existing Chat options → Chat details → Token usage sheet. iOS Output Speed shows tok/s; Android keeps its existing fields.'],
 ['card-history','59 · Card / history gate','Existing Enable actions gate on history-backed command cards.'],
 ['card-action-error','60 · Card / action error','Existing inline action error; keep retry availability and previous state.'],
 ['card-action-busy','61 · Card / busy','Affected card controls remain disabled while the existing action is in flight.']);
const query=new URLSearchParams(location.search);let dark=query.get('theme')==='dark';
const initial=query.get('state');const models=[];
const prompt='Make a simple budget for the studio launch. Keep it under $2,000.';
function tool(label,live=false,time=''){return `<button class="tool ${live?'active':''}" data-action="tool-detail">${icon(live?'terminal':'check')}<span class="label">${esc(label)}</span>${time?`<small>${time}</small>`:''}${icon('right')}</button>`;}
function user(text=prompt){return `<div class="user" tabindex="0" aria-label="Your message; long-press or right-click for actions">${esc(text)}</div>`;}
function artifact(){return `<div class="artifact"><div class="artifact-preview"><div class="sheet-preview"><div><span>Studio launch</span><span>Qty</span><span>Total</span></div><div><span>Print & signage</span><span>1</span><span>$480</span></div><div><span>Website</span><span>1</span><span>$240</span></div><div><span>Opening event</span><span>1</span><span>$920</span></div><div><span>Total</span><span></span><span>$1,640</span></div></div></div><div class="artifact-foot">${icon('sheet')}<div class="file"><strong>Studio budget</strong><small>Studio-budget.xlsx</small></div><button data-action="open-artifact">Open</button></div></div>`;}
function completed(m){return `${user()}<div class="assistant"><div class="tool-stack">${tool('Created Studio-budget.xlsx',false,'2.4s')}</div><p>Your launch comes to <strong>$1,640</strong>, leaving $360 in reserve.</p>${artifact()}<div class="usage-tap-area" tabindex="0" aria-label="Toggle reply token usage"><p>I included editable costs and a total that updates as you make changes.</p>${m?.showUsage?'<div class="reply-usage"><span>ctx:8.4k</span><span>in:1.2k</span><span>out:186</span><span>cache:640</span></div>':''}</div></div>`;}
function transcript(m){
 const s=m.state;
 if(MEDIA_STATES.some(x=>x[0]===s))return mediaTranscript(m);
 if(s==='thinking')return user()+thinkingIndicator();
 if(COMPUTER_STATES.some(x=>x[0]===s)||s.startsWith('card-'))return extraTranscript(m);
 if(s==='empty'||s==='attachment-menu')return '';
 if(s==='attachments')return `${user('Can you turn my notes into a launch budget?')}<div class="assistant"><p>Of course. Attach your notes and I’ll organize the costs into a spreadsheet.</p></div>`;
 if(['ready','message-actions','editing','options','scrolled','tool-detail','reply-usage','token-usage'].includes(s))return completed(m);
 if(s==='voice')return `${user('What’s left in the launch budget?')}<div class="assistant"><p>You have <strong>$360 remaining</strong>. The largest item is the opening event at $920.</p><p>We can adjust the quantities or set aside part of that reserve.</p></div>`;
 if(s==='waiting')return `${user('Wait until 3:40 PM, then remind me to check the print quote.')}<div class="assistant"><p>I’ll resume at 3:40 PM to check in about the print quote.</p></div>`;
 let out=`${user()}<div class="assistant"><p>I’ll group the launch costs and leave room for a small reserve.</p><div class="tool-stack">${tool('Read launch-notes.txt',false,'0.8s')}`;
 out+=tool('Build studio budget',!['error','interrupted'].includes(s),['error','interrupted'].includes(s)?'':'Running')+'</div>';
 if(s==='error')out+=`<div class="state-box error"><strong>The reply failed</strong><p>The connection was interrupted before the reply finished.</p><div class="actions">${btn('Copy Error','copy','copy-error','')}${btn('Retry','retry','retry','primary')}</div></div>`;
 else if(s==='interrupted')out+=`<div class="state-box"><p>Interrupted — tap Resume to continue</p>${btn('Resume','retry','retry','')}</div>`;
 else out+=`<p class="progress-copy">${s==='queue'?'I’m checking the totals before saving the spreadsheet.':'I’m building the spreadsheet with editable quantities and costs.'}</p>`;
 out+='</div>';
 if(m.queued)out+=`<div class="queued">${user(m.queued)}${btn('Withdraw queued message','x','withdraw')}</div><div class="queued-caption">Queued</div>`;
 return out;
}
function keyboard(){return `<div class="keyboard" aria-hidden="true"><div class="keys">${[...'QWERTYUIOP'].map(x=>`<span>${x}</span>`).join('')}</div><div class="keys">${[...'ASDFGHJKL'].map(x=>`<span>${x}</span>`).join('')}</div><div class="keys">${['⇧',...'ZXCVBNM','⌫'].map(x=>`<span>${x}</span>`).join('')}</div><div class="keys bottom"><span>123</span><span>☺</span><span class="space">space</span><span class="return">return</span></div><div class="system-note">System keyboard · illustrative only</div></div>`;}
function composer(m){
 const speech=m.state==='voice';
 return `<div class="composer-wrap"><div class="composer">${m.edit?'<div class="edit-strip">Editing message</div>':''}${composerMedia(m)}${m.attachment?`<div class="attachment">${icon('file')}<button class="file" data-action="preview-attachment"><strong>Launch-notes.txt</strong></button>${btn('Remove attachment','x','remove-attachment')}</div>`:''}${speech?`<div class="voice-controls">${btn(m.paused?'Start dictation':'Pause conversation',m.paused?'mic':'pause','pause-voice')}<div class="wave" aria-label="${m.paused?'Paused':'Listening'}">${[7,14,23,11,31,18,9,25,35,17,12,26,8].map(h=>`<i style="height:${m.paused?4:h}px"></i>`).join('')}</div>${btn('Edit text','edit','voice-edit')}${btn('Voice settings','gear','voice-settings')}</div><div class="voice-caption">${m.paused?'Paused':'Listening'}</div>`:''}<textarea aria-label="Message" placeholder="Ask Senko…" rows="${m.draft.length>45?2:1}">${esc(m.draft)}</textarea><div class="composer-controls">${btn('Add attachment','plus','attach')}${m.edit?btn('Cancel editing','x','cancel-edit'):''}<span class="spacer"></span>${btn(speech?'Switch to text':'Voice input',speech?'keyboard':'mic','voice')}<button class="circle primary send" data-action="send"></button></div></div></div>${m.state==='attachments'||m.state==='empty'?keyboard():''}`;
}
function sheetHead(title){return `<div class="grabber"></div><div class="sheet-head"><h2>${title}</h2>${btn('Close sheet','x','dismiss')}</div>`;}
function menuButton(label,glyph,action,cls=''){return btn(label,glyph,action,cls);}
function overlay(m){
 let type=m.overlay;if(!type)return '';
 if(type==='media-viewer'||type==='media-file'||type==='media-draft-preview')return mediaOverlay(m);
 if(type==='computer')return computerSheet(m);
 let content='';
 if(type==='attachment-menu')content=sheetHead('Add attachment')+`<div class="menu-list">${menuButton('Take photo','camera','source-camera')}${menuButton('Photos & videos','photo','source-photos')}${menuButton('Choose file','file','source-file')}</div>`;
 if(type==='message-actions')content=`<div class="menu-list">${menuButton('Copy','copy','copy')}${menuButton('Copy Screenshot','camera','copy-shot')}${menuButton('Edit','edit','edit')}${menuButton('Retry','retry','retry')}${menuButton('Delete From Here','trash','confirm-delete','danger')}${menuButton('Compact Above','sliders','compact')}</div>`;
 if(type==='confirm-delete')content=sheetHead('Delete from here?')+'<p>This message and all messages after it will be deleted. This cannot be undone.</p>'+`<div class="menu-list">${menuButton('Cancel','back','dismiss')}${menuButton('Delete','trash','delete','danger')}</div>`;
 if(type==='tool-detail')content=sheetHead('Build studio budget')+`<div class="tool-meta">${icon(m.busy?'terminal':'check')} ${m.busy?'Running':'Completed'} <span>${m.busy?'':'2.4s'}</span></div><p class="section-label">COMMAND</p><pre>python create_budget.py</pre><p class="section-label">OUTPUT</p><pre>${m.busy?'Reading launch-notes.txt\nChecking budget totals…':'Created Studio-budget.xlsx\n3 budget items\nTotal: $1,640\nReserve: $360'}</pre><div class="menu-list">${menuButton('Copy Tool Details','copy','copy-tool')}${menuButton('Re-run From Here','retry','rerun')}</div>`;
 if(type==='options')content=sheetHead('Chat options')+`<div class="menu-list">${menuButton('New chat','plus','new-chat')}<button role="switch" aria-checked="${!!m.spoken}" data-action="spoken">${icon('speaker')}Spoken replies<span style="margin-left:auto">${m.spoken?'On':'Off'}</span></button></div><p class="section-label">ON THIS PHONE</p><div class="shortcut-row">${menuButton('Terminal','terminal','open-terminal')}${menuButton('Browser','globe','open-browser')}${menuButton('Files','folder','open-files')}</div><p class="section-label">CONVERSATION</p><div class="menu-list">${menuButton('Chat details','info','details')}${menuButton('Advanced','sliders','advanced')}${menuButton('Clear chat','trash','clear','danger')}</div>`;
 if(type==='details')content=sheetHead('Chat details')+`<div class="menu-list">${['Skills','Connected services','Memory','Token usage'].map(n=>menuButton(n,'info','detail-'+n)).join('')}</div>`;
 if(type==='advanced')content=sheetHead('Advanced')+`<div class="menu-list">${['Compact messages','Fast mode','Enhanced cache','Sync now','Download latest messages','Copy requests','Copy session data'].map(n=>menuButton(n,'sliders','detail-'+n)).join('')}</div>`;
 if(type==='model')content=sheetHead('Change model')+'<p>Current model</p><div class="menu-list"><button data-action="dismiss">'+icon('check')+'Senko</button></div><p>The existing provider and model picker stays intact. Available models depend on your configuration.</p>';
 if(type==='voice-settings')content=sheetHead('Voice settings')+`<div class="menu-list"><button role="switch" aria-checked="${!m.reviewVoice}" data-action="conversation">Conversational mode<span style="margin-left:auto">${m.reviewVoice?'Off':'On'}</span></button></div><p>Send when you finish speaking, hear the reply, then listen again. Turn off to review each message before sending.</p><div class="menu-list">${menuButton('Speech recognition','mic','voice-provider')}</div>`;
 if(type==='token-usage')content=sheetHead('Token usage')+`<div class="usage-sections"><h3>Context</h3>${rows([['Context Used','8.4k'],['Context Window','128k'],['Max Output','16k']])}<h3>Tokens (Session Total)</h3>${rows([['Input (incl. cache)','1.8k'],['Output','186']])}<h3>Cache (Session Total)</h3>${rows([['Cache Read','640'],['Cache Write','0'],['Cache Hit Rate','34.8%']])}<h3>Speed</h3>${rows([['Output Speed','42.3 tok/s']])}<h3>Agent Loop</h3>${rows([['Total Loops','2']])}</div>`;
 if(type==='wait-detail')content=sheetHead('Waiting')+'<p>Check the print quote.</p><p>Waiting · resumes 3:40 PM</p>'+menuButton('Cancel','x','cancel-wait','wide');
 if(type==='message-actions')return `<div class="overlay context-overlay"><section class="context-menu" role="dialog" aria-label="Message actions">${content}</section></div>`;
 return `<div class="overlay"><section class="sheet" role="dialog" aria-modal="true" aria-label="${esc(type)}">${content}</section></div>`;
}
function baseState(s){return {state:s,draft:s==='queue'?'Make a second version with a $1,500 limit.':s==='attachments'?'Use these notes for the budget.':s==='editing'?prompt:s==='voice'?'Can we lower the event cost?':'',busy:['working','queue','thinking'].includes(s),queued:s==='queue'?'Add a column for actual costs.':'',attachment:s==='attachments',edit:s==='editing',overlay:['attachment-menu','message-actions','tool-detail','options'].includes(s)?s:null};}
function makeState(s){
 const m=baseState(s);
 m.toolCount=3;m.computerKind=undefined;m.toolLive=false;m.step=2;m.memoryAction=undefined;
 initMedia(m);
 m.showUsage=s==='reply-usage';
 if(s==='token-usage')m.overlay='token-usage';
 if(s==='tool-detail'){m.overlay='computer';m.computerKind='terminal';m.step=2;m.toolLive=false;}
 const special=COMPUTER_STATES.some(x=>x[0]===s);
 if(special){m.step=s.startsWith('browser')||s==='activity-browser'?1:s==='file-read'?0:2;m.toolLive=['terminal-live','browser-live','browser-loading','activity-browser','activity-terminal'].includes(s);m.busy=m.toolLive;m.overlay=s.startsWith('activity-')?null:'computer';}
 return m;
}
function render(m){
 const phone=m.element;
 const y=m.element.querySelector('.transcript')?.scrollTop||0;
 phone.className='phone'+(dark?' dark':'');
 phone.innerHTML=`<div class="status"><span>9:41</span><span class="signals">${icon('signal')}${icon('wifi')}<span class="battery"></span></span></div><div class="topbar">${btn('Back','back','back')}<button class="model" aria-label="Change model" data-action="model"><strong>Senko</strong><span>Senko ${icon('down')}</span></button>${btn('More options','more','options')}</div><div class="transcript">${transcript(m)}</div>${m.state==='scrolled'?`<div class="scroll-jumps">${btn('Earlier turn','up','earlier')}${btn('Jump to bottom','down','bottom')}</div>`:''}${m.state==='waiting'?`<button class="wait" data-action="wait-detail">${icon('clock')}Waiting · resumes 3:40 PM${icon('down')}</button>`:''}${m.state.startsWith('activity-')?activityBar(m):''}${composer(m)}<div class="home-indicator"></div>${overlay(m)}`;
 phone.querySelector('.transcript').scrollTop=m.showUsage?phone.querySelector('.transcript').scrollHeight:y;
 updateSend(m);
 const backdrop=phone.querySelector('.overlay');
 if(backdrop)backdrop.addEventListener('click',e=>{if(e.target===backdrop){m.overlay=null;render(m)}});
 phone.onkeydown=e=>{if(e.key==='Escape'&&m.overlay){m.overlay=null;render(m)}};
 phone.querySelector('textarea').addEventListener('input',e=>{m.draft=e.target.value;updateSend(m)});
 phone.querySelectorAll('.user').forEach(el=>{let hold;el.addEventListener('contextmenu',e=>{e.preventDefault();m.overlay='message-actions';render(m)});el.addEventListener('pointerdown',()=>hold=setTimeout(()=>{if(!m.busy){m.overlay='message-actions';render(m)}},600));['pointerup','pointercancel','pointermove'].forEach(n=>el.addEventListener(n,()=>clearTimeout(hold)));el.addEventListener('keydown',e=>{if(e.key==='ContextMenu'||(e.shiftKey&&e.key==='F10')){e.preventDefault();m.overlay='message-actions';render(m)}})});
 const usageArea=phone.querySelector('.usage-tap-area');
 if(usageArea){usageArea.addEventListener('click',e=>{if(e.target!==usageArea)return;m.showUsage=!m.showUsage;render(m)});usageArea.addEventListener('keydown',e=>{if(e.key==='Enter'||e.key===' '){e.preventDefault();m.showUsage=!m.showUsage;render(m)}});}
 phone.querySelectorAll('.rich-card').forEach(card=>{
 card.addEventListener('click',e=>{if(e.target.closest('button,select,label,a'))return;const key=card.dataset.card;if(!['clock','countdown','choices','checklist','home','document','spreadsheet','image-project','slide-project','artifact','contact','receipt'].includes(key))toast(m,'Mock only: opens the existing '+key+' detail view.');});
 card.querySelectorAll('.receipt-controls select').forEach(input=>input.onchange=()=>{const tip=Number(card.querySelector('[aria-label="Tip"]').value.replace('%',''))/100;const people=Number(card.querySelector('[aria-label="People"]').value);card.querySelector('.receipt-total strong').textContent='$'+(168*(1+tip)/people).toFixed(2)});
 });
 bindMedia(m);
 phone.querySelectorAll('[data-action]').forEach(b=>b.addEventListener('click',event=>act(m,b.dataset.action,event)));
}
function updateSend(m){const b=m.element.querySelector('.send');const loading=m.media?.some(x=>x.kind==='loading');const content=!!m.draft.trim()||m.attachment||m.media?.some(x=>x.ready);const type=m.busy?(m.draft.trim()?'queue':'stop'):'send';b.innerHTML=icon(type);b.disabled=!m.busy&&(!content||loading);b.setAttribute('aria-label',type==='queue'?'Add to queue':type==='stop'?'Stop generating':'Send');b.dataset.mode=type;}
function toast(m,text){m.element.querySelector('.toast')?.remove();const t=document.createElement('div');t.className='toast';t.setAttribute('role','status');t.innerHTML=`<span>${esc(text)}</span>${btn('Dismiss notice','x','toast-close')}`;t.querySelector('button').onclick=()=>t.remove();m.element.append(t);}
function setState(m,s){Object.assign(m,makeState(s));m.select.value=s;m.note.textContent=STATES.find(x=>x[0]===s)[2];render(m);}
function act(m,a,event){
 if(mediaAction(m,a))return;
 if(a==='detail-Token usage'){m.overlay='token-usage';render(m);return;}
 if(a==='computer'){m.overlay='computer';m.computerKind=undefined;render(m);return;}
 if(['step-back','step-next','activity-back','activity-next'].includes(a)){m.step=Math.max(0,Math.min((m.toolCount||3)-1,m.step+(a.endsWith('back')?-1:1)));m.computerKind=computerKind(m);m.toolLive=m.step===(m.agentSequence?m.liveAgentStep:m.state.includes('browser')?1:2)&&m.busy;if(m.agentSequence)m.memoryAction=m.step===0?'Read':'Write';render(m);return;}
 if(a==='card-tick'){const b=event?.target?.closest('button');if(b){const checked=b.getAttribute('aria-pressed')!=='true';b.setAttribute('aria-pressed',String(checked));b.querySelector('.icon').outerHTML=icon(checked?'check':'plus');const card=b.closest('.rich-card');card.querySelector('.rich-caption').textContent=card.querySelectorAll('[aria-pressed="true"]').length+' / 3 complete';}return;}
 if(a==='card-enable'){m.cardEnabled=true;render(m);return;}
 if(a.startsWith('card-')){toast(m,'Mock only: keeps the existing '+a.slice(5)+' action and permission checks. No real action is performed.');return;}
 if(a==='takeover'){toast(m,'Mock only: existing iOS browser takeover pauses agent control and opens the same session.');return;}

 if(a==='dismiss'){m.overlay=null;render(m);return;}
 if(['options','model','tool-detail','details','advanced','voice-settings','wait-detail'].includes(a)){m.overlay=a;render(m);return;}
 if(a==='attach'){m.overlay='attachment-menu';render(m);return;}
 if(a==='remove-attachment'){m.attachment=false;render(m);return;}
 if(a==='send'){
  if(m.busy&&!m.draft.trim()){setState(m,'interrupted');return;}
  if(m.busy){m.queued=m.draft;m.draft='';m.attachment=false;m.media=[];render(m);return;}
  toast(m,'Mock only: Send would submit this draft through the existing Chat flow.');return;
 }
 if(a==='withdraw'){m.queued='';render(m);toast(m,'Mock: queued message withdrawn. Native queue handling stays unchanged.');return;}
 if(a==='edit'){setState(m,'editing');return;}
 if(a==='cancel-edit'){setState(m,'ready');return;}
 if(a==='retry'){m.overlay=null;toast(m,'Mock only: the existing retry/resume handler would run.');return;}
 if(a==='confirm-delete'){m.overlay=a;render(m);return;}
 if(a==='delete'){setState(m,'empty');return;}
 if(a==='clear'){toast(m,'Mock only: uses the existing Clear chat flow and confirmation.');return;}
 if(a==='new-chat'){setState(m,'empty');return;}
 if(a==='spoken'){m.spoken=!m.spoken;render(m);return;}
 if(a==='conversation'){m.reviewVoice=!m.reviewVoice;render(m);return;}
 if(a==='voice'){const draft=m.draft;const attachment=m.attachment;const media=m.media;setState(m,m.state==='voice'?'ready':'voice');m.draft=draft;m.attachment=attachment;m.media=media;render(m);return;}
 if(a==='pause-voice'){m.paused=!m.paused;render(m);return;}
 if(a==='voice-edit'){m.paused=true;render(m);m.element.querySelector('textarea').focus();return;}
 if(a==='bottom'){setState(m,'ready');return;}
 if(a==='cancel-wait'){setState(m,'empty');return;}
 const messages={'source-camera':'Opens the existing camera, with its existing permission handling.','source-photos':'Opens the existing system photo and video picker.','source-file':'Opens the existing file picker.','open-artifact':'Opens Studio-budget.xlsx in the existing viewer/editor.','preview-attachment':'Opens the existing attachment preview.','back':'Uses the current back navigation and preserves the draft.','rerun':'Keeps the existing Re-run From Here confirmation.','compact':'Keeps the existing Compact Above flow.','earlier':'Moves to the previous user turn using the existing scroll behavior.'};
 toast(m,messages[a]||`Mock only: ${a.startsWith('copy')?'the existing copy action':a.startsWith('open-')?'opens the existing '+a.slice(5)+' workspace':'the existing '+a.replace('detail-','')+' flow'} stays unchanged.`);
}
function mount(s,i){const item=document.createElement('section');item.className='study';item.innerHTML=`<div class="study-head"><strong>CHAT ${String(i+1).padStart(2,'0')}</strong><select aria-label="State for preview ${i+1}">${STATES.map(([k,v])=>`<option value="${k}">${v}</option>`).join('')}</select></div><div class="phone"></div><p class="study-note"></p>`;document.querySelector('#board').append(item);const m={...makeState(s),element:item.querySelector('.phone'),select:item.querySelector('select'),note:item.querySelector('.study-note')};m.select.value=s;m.note.textContent=STATES.find(x=>x[0]===s)[2];m.select.onchange=()=>setState(m,m.select.value);models.push(m);render(m);}
if(initial){document.body.classList.add('single');if(query.has('compact'))document.body.classList.add('compact');if(query.has('large'))document.body.classList.add('large');mount(STATES.some(x=>x[0]===initial)?initial:'ready',0);}else (query.get('view')==='media'?['media-draft-mixed','media-reply-image','agent-running']:query.get('view')==='computer'?['terminal-live','browser-live','thinking']:['ready','working','attachments']).forEach(mount);
document.querySelector('#theme').onclick=()=>{dark=!dark;document.querySelector('#theme').textContent=dark?'Light appearance':'Dark appearance';models.forEach(render)};
