/* Media and agent-step review fixtures. Never import, upload, execute, save or send. */
const MEDIA_STATES=[
 ['media-draft-image','64 · Compose / image','Ready image thumbnail in the existing composer. Tap to preview; × removes only this attachment.'],
 ['media-draft-files','65 · Compose / files','Existing compact file tiles show type and filename. Text and attachments remain an unsent draft.'],
 ['media-draft-mixed','66 · Compose / mixed','Images and files share the existing wrapping attachment area; native reorder remains unchanged.'],
 ['media-loading','67 · Compose / preparing','Local photo preparation, not upload progress. Pending item has no remove control; Send waits for preparation.'],
 ['media-failed','68 · Compose / failed item','Failed item is removable. Successfully prepared siblings remain available. No invented Retry upload action.'],
 ['media-sent-images','69 · Sent images','Sent thumbnails remain 64-point tiles above the right-aligned message; tap opens its existing image gallery.'],
 ['media-sent-files','70 · Sent files','Sent file tiles stay above the message, retaining filenames and direct preview behavior.'],
 ['media-reply-image','71 · Image reply','An image embedded in the assistant reply. Tap opens the existing viewer; no extra AI buttons added.'],
 ['media-reply-images','72 · Multiple image reply','Inline images keep their order. Tapping either starts the same-message gallery at that image.'],
 ['media-gallery','73 · Image gallery / iOS','Existing black viewer, filename and Copy / Download / Print / Share. Swipe between same-message images.'],
 ['media-image-only','74 · Compose / image only','A ready image is enough to enable Send; no text is required.'],
 ['media-queued','75 · Queued image + text','Queued attachment preview stays paired with its text and existing Withdraw action.'],
 ['media-reply-file','76 · File reply','A file returned by Senko uses its existing artifact/link opener. It does not become a sent attachment tile.'],
 ['agent-thinking','77 · Agent / thinking','The compact waiting animation appears while a request is out and nothing has returned for that round.'],
 ['agent-memory','78 · Agent / memory','Memory access appears as the existing tool capsule, with its detail sheet available on tap.'],
 ['agent-running','79 · Agent / steps running','Completed steps and the active tool retain order, individual tool Stop and whole-turn Stop.'],
 ['agent-complete','80 · Agent / steps complete','Finished memory/read/run/write steps remain inspectable. Conditional memory-write Undo stays in its existing menu.'],
 ['media-file-preview','81 · File preview','Existing attachment preview route, with circular dismissal styling; no new file editor.']
];
const MEDIA_ITEMS={
 poster:{id:'poster',name:'Opening-poster.png',kind:'image',src:'assets/offbeat-poster.png',ready:true},
 orange:{id:'orange',name:'Orange-study.svg',kind:'image',src:'assets/orange.svg',ready:true},
 brief:{id:'brief',name:'Launch-brief.pdf',kind:'file',ready:true},
 notes:{id:'notes',name:'Studio-notes.txt',kind:'file',ready:true},
 loading:{id:'loading',name:'Preparing photo',kind:'loading',ready:false},
 failed:{id:'failed',name:'Photo',kind:'failed',ready:false}
};
function initMedia(m){
 m.media=[];m.galleryItems=[];m.galleryIndex=0;m.viewerChrome=true;m.viewerZoom=false;m.queuedMedia=[];m.queuedText='';m.filePreviewName='Launch-brief.pdf';m.agentSequence=null;
 const pick=ids=>ids.map(id=>({...MEDIA_ITEMS[id]}));
 const drafts={
 'media-draft-image':['poster'],'media-draft-files':['brief','notes'],'media-draft-mixed':['poster','orange','brief','notes'],
 'media-loading':['poster','loading'],'media-failed':['poster','failed'],'media-image-only':['poster']
 };
 if(drafts[m.state]){m.media=pick(drafts[m.state]);m.draft=m.state==='media-image-only'?'':m.state==='media-draft-files'?'Use these files to prepare a launch plan.':'Make a square version of this for opening night.';}
 if(m.state==='media-queued'){m.busy=true;m.queuedMedia=pick(['poster']);m.queuedText='Use this artwork for the cover.';}
 if(m.state==='media-gallery'){m.galleryItems=pick(['poster','orange']);m.overlay='media-viewer';}
 if(m.state==='media-file-preview')m.overlay='media-file';
 if(['media-sent-images','media-sent-files','media-file-preview'].includes(m.state))m.busy=true;
 if(m.state.startsWith('agent-')){m.busy=m.state!=='agent-complete';m.agentSequence=['memory','file','terminal','memory'];m.step=m.state==='agent-memory'?0:2;m.toolCount=m.state==='agent-complete'?4:m.state==='agent-memory'?1:3;m.toolLive=m.busy;m.liveAgentStep=m.state==='agent-memory'?0:2;}
}
function mediaTile(item,draft=false,index=0){
 if(item.kind==='loading')return `<div class="media-tile pending" role="status" aria-label="Preparing photo"><span class="static-spinner"></span></div>`;
 const failed=item.kind==='failed';
 const visual=item.kind==='image'?`<img src="${item.src}" alt="">`:failed?`${icon('info')}<small>Failed</small>`:`${icon('file')}<small>${esc(item.name)}</small>`;
 return `<div class="media-item ${failed?'failed':''}"><button class="media-tile ${item.kind==='image'?'image-tile':''}" ${failed?'disabled':''} aria-label="Preview ${esc(item.name)}" data-action="media-${draft?'draft':'sent'}-${index}">${visual}</button>${draft?btn('Remove '+item.name,'x','media-remove-'+item.id,'circle media-remove'):''}</div>`;
}
function composerMedia(m){return m.media?.length?`<div class="composer-media">${m.media.map((item,i)=>mediaTile(item,true,i)).join('')}</div>`:'';}
function sentMedia(items){return `<div class="sent-media">${items.map((item,i)=>mediaTile(item,false,i)).join('')}</div>`;}
function mediaReplyImage(item,index){return `<button class="reply-image" data-action="media-reply-${index}" aria-label="Preview ${esc(item.name)}"><img src="${item.src}" alt="${esc(item.name)}"></button>`;}
function agentPill(m,index,label,glyph){const live=m.busy&&index===m.liveAgentStep;return `<div class="agent-tool-row"><button class="tool ${live?'active':''}" data-action="agent-step-${index}">${icon(glyph)}<span class="label">${label}</span>${live?'<span class="static-spinner" aria-label="Running"></span>':icon('check')}${icon('right')}</button>${live?btn('Stop this tool','stop','agent-stop-tool'):''}</div>`;}
function agentTranscript(m){
 const ask='Use my studio preferences to make a launch plan. Remember that we picked matte paper.';
 if(m.state==='agent-thinking')return user(ask)+thinkingIndicator();
 let body=user(ask)+`<div class="assistant"><p>I’ll check your saved preferences and the launch brief.</p>${agentPill(m,0,'Read studio preferences','brain')}`;
 if(m.state!=='agent-memory')body+=agentPill(m,1,'Read launch-brief.pdf','file')+agentPill(m,2,'Create launch plan','terminal');
 if(m.state==='agent-complete')body+=agentPill(m,3,'Remember matte paper preference','brain')+`<p>Your launch plan is ready. I used your saved preferences and noted the matte paper choice.</p><div class="rich-card"><div class="artifact-compact">${icon('file')}<div><strong>Studio launch plan</strong><small>launch-plan.docx</small></div>${richAction('Open','open')}</div></div>`;
 else if(m.state==='agent-running')body+='<p>I’m putting the plan together with the budget and print details.</p>';
 return body+'</div>';
}
function mediaTranscript(m){
 if(m.state.startsWith('agent-'))return agentTranscript(m);
 if(m.state.startsWith('media-draft')||['media-loading','media-failed','media-image-only'].includes(m.state))return `<div class="assistant"><p>Send me the artwork or files you’d like to work with.</p></div>`;
 if(m.state==='media-sent-images')return sentMedia([MEDIA_ITEMS.poster,MEDIA_ITEMS.orange])+user('Use these two images for the studio launch.')+thinkingIndicator();
 if(m.state==='media-sent-files'||m.state==='media-file-preview')return sentMedia([MEDIA_ITEMS.brief,MEDIA_ITEMS.notes])+user('Make a launch plan from these files.')+thinkingIndicator();
 if(m.state==='media-queued')return user('Prepare the studio launch plan.')+`<div class="assistant"><p>I’m organizing the brief into a plan.</p>${tool('Read launch-brief.pdf',true,'Running')}</div>${m.queuedMedia.length?`<div class="queued-media-row"><div>${sentMedia(m.queuedMedia)}${user(m.queuedText)}</div>${btn('Withdraw queued message','x','media-withdraw')}</div><div class="queued-caption">Queued</div>`:''}`;
 if(m.state==='media-reply-file')return user('Turn the launch plan into a PDF.')+`<div class="assistant"><p>Here’s the PDF, ready to share.</p><div class="rich-card"><div class="artifact-compact">${icon('file')}<div><strong>Studio launch plan</strong><small>launch-plan.pdf</small></div><button data-action="media-file-open">Open</button></div><p>The schedule, budget and print checklist in one document.</p></div></div>`;
 const multiple=m.state==='media-reply-images'||m.state==='media-gallery';
 return user(multiple?'Show me the artwork options for opening night.':'Show me the opening-night artwork.')+`<div class="assistant"><p>${multiple?'Here are the two artwork options.':'Here’s the artwork for opening night.'}</p>${mediaReplyImage(MEDIA_ITEMS.poster,0)}${multiple?mediaReplyImage(MEDIA_ITEMS.orange,1):''}<p>${multiple?'The poster and orange study are ready to review.':'I kept the bold title and warm orange background.'}</p></div>`;
}
function mediaOverlay(m){
 if(m.overlay==='media-draft-preview'){const item=m.galleryItems[0]||MEDIA_ITEMS.poster;return `<div class="overlay"><section class="sheet draft-preview-sheet" role="dialog" aria-label="Attachment preview">${sheetHead(esc(item.name))}<div class="draft-image-preview"><img src="${item.src}" alt="${esc(item.name)}"></div></section></div>`;}
 if(m.overlay==='media-file')return `<div class="overlay"><section class="sheet file-preview-sheet" role="dialog" aria-label="File preview">${sheetHead(esc(m.filePreviewName))}<div class="document-preview"><small>OFFBEAT STUDIO</small><h2>Launch brief</h2><p>Opening night<br>Friday, November 6 · 6–9 PM</p><h3>The idea</h3><p>A welcoming evening of art, music and a little something different.</p><h3>Print checklist</h3><p>Posters · Flyers · Welcome cards</p><h3>Budget</h3><p>Keep the launch under $2,000.</p></div></section></div>`;
 const item=m.galleryItems[m.galleryIndex]||MEDIA_ITEMS.poster;
 return `<section class="media-viewer ${m.viewerChrome?'':'chrome-hidden'}" role="dialog" aria-modal="true" aria-label="Image preview"><div class="viewer-toolbar">${btn('Close image','x','dismiss')}${btn('Copy image','copy','media-copy')}${btn('Download image','download','media-download')}${btn('Print image','print','media-print')}${btn('Share image','share','media-share')}</div><div class="viewer-canvas ${m.viewerZoom?'zoomed':''}" tabindex="0" aria-label="Image; swipe to browse, double click to zoom"><img src="${item.src}" alt="${esc(item.name)}"></div><div class="viewer-caption">${esc(item.name)}</div></section>`;
}
function mediaAction(m,a){
 if(a.startsWith('media-remove-')){m.media=m.media.filter(x=>x.id!==a.slice(13));render(m);return true;}
 if(a==='media-withdraw'){m.queuedMedia=[];m.queuedText='';render(m);return true;}
 if(a.startsWith('media-draft-')||a.startsWith('media-sent-')||a.startsWith('media-reply-')){
  const index=Number(a.split('-').pop());const draft=a.startsWith('media-draft-');const files=m.state==='media-sent-files'||m.state==='media-file-preview';
  const all=draft?m.media:files?[MEDIA_ITEMS.brief,MEDIA_ITEMS.notes]:m.state==='media-queued'?m.queuedMedia:m.state==='media-reply-image'?[MEDIA_ITEMS.poster]:[MEDIA_ITEMS.poster,MEDIA_ITEMS.orange];
  const item=all[index];if(!item)return true;
  if(item.kind==='file'){m.filePreviewName=item.name;m.overlay='media-file';}
  else {m.galleryItems=draft?[item]:all.filter(x=>x.kind==='image');m.galleryIndex=m.galleryItems.findIndex(x=>x.id===item.id);m.overlay=draft?'media-draft-preview':'media-viewer';m.viewerChrome=true;m.viewerZoom=false;}
  render(m);return true;
 }
 if(a==='media-file-open'){m.filePreviewName='launch-plan.pdf';m.overlay='media-file';render(m);return true;}
 if(['media-copy','media-download','media-print','media-share'].includes(a)){toast(m,'Mock only: uses the existing '+a.slice(6)+' action for this image, with its current permissions and feedback.');return true;}
 if(a.startsWith('agent-step-')){m.step=Number(a.slice(11));m.computerKind=m.agentSequence[m.step];m.memoryAction=m.step===0?'Read':'Write';m.toolLive=m.busy&&m.step===m.liveAgentStep;m.overlay='computer';render(m);return true;}
 if(a==='agent-stop-tool'){toast(m,'Mock only: stops this tool through its existing handler. The separate composer Stop still cancels the turn.');return true;}
 return false;
}
function bindMedia(m){
 const canvas=m.element.querySelector('.viewer-canvas');if(!canvas)return;
 let start=null;canvas.addEventListener('pointerdown',e=>{start={x:e.clientX,y:e.clientY};});
 canvas.addEventListener('pointerup',e=>{if(!start)return;const dx=e.clientX-start.x,dy=e.clientY-start.y;start=null;if(m.viewerZoom)return;if(dy>80&&Math.abs(dy)>Math.abs(dx)){m.overlay=null;render(m);return;}if(Math.abs(dx)>45&&Math.abs(dx)>Math.abs(dy)){m.galleryIndex=Math.max(0,Math.min(m.galleryItems.length-1,m.galleryIndex+(dx<0?1:-1)));render(m);return;}if(Math.abs(dx)<5&&Math.abs(dy)<5){m.viewerChrome=!m.viewerChrome;m.element.querySelector('.media-viewer').classList.toggle('chrome-hidden',!m.viewerChrome);}});
 canvas.addEventListener('dblclick',()=>{m.viewerZoom=!m.viewerZoom;render(m);});
 canvas.addEventListener('keydown',e=>{if(['ArrowLeft','ArrowRight'].includes(e.key)){e.preventDefault();m.galleryIndex=Math.max(0,Math.min(m.galleryItems.length-1,m.galleryIndex+(e.key==='ArrowRight'?1:-1)));render(m);m.element.querySelector('.viewer-canvas').focus();}});
}
