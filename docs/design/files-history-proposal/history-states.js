// Reviewable History states. All operations use disposable, in-memory sample data.
function renameHistory(root,id,blank=false){
 const c=state.chats.find(c=>c.id===id);
 sheet(root,'Rename chat',`<form id="rename-history" data-form="rename" data-id="${id}" class="edit-form"><label for="history-title">Conversation title</label><input id="history-title" class="sheet-input" aria-label="Conversation title" value="${blank?'':esc(c.title)}" autocomplete="off" required></form>`);
 root.querySelector('.sheet-head').innerHTML=`<button class="quiet" data-action="close-sheet">Cancel</button><h3>Rename chat</h3><button class="quiet save-action" type="submit" form="rename-history" ${blank?'disabled':''}>Save</button>`;
 root.querySelector('.overlay').classList.add('edit-overlay');
 root.querySelector('#history-title').focus();
}
function deleteHistory(root,ids,preparing=false,group=false){
 const attached=[...new Set(ids.map(id=>state.chats.find(c=>c.id===id)?.file).filter(Boolean))].map(id=>state.files.find(f=>f.id===id)?.name).filter(Boolean);
 const title=group?'Delete group and chats?':ids.length===1?'Delete chat?':`Delete ${ids.length} chats?`;
 sheet(root,title,`${preparing?'<div class="preparing" role="status">'+icon('refresh')+'Preparing…</div>':`<p class="delete-copy">${ids.length===1?'This chat and its messages':'These chats and their messages'} will be permanently deleted. This can’t be undone.</p>${attached.length?`<div class="attached-warning">${icon('Docs')}<div><strong>${attached.length} attached ${attached.length===1?'file':'files'} will also be deleted</strong><p>${attached.map(esc).join(', ')}</p></div></div>`:''}`}<div class="confirm-actions"><button data-action="close-sheet">Cancel</button><button class="danger-button" data-action="${group?'confirm-group-delete':'confirm-delete'}" data-id="history|${ids.join(',')}" ${preparing?'disabled':''}>Delete</button></div>`);
 root.querySelector('.overlay').classList.add('delete-overlay');
}
function exportHistory(root,preview=false,busy=false){
 if(busy){sheet(root,'Export',`<div class="preparing">${icon('refresh')}Preparing export…<small>1 / 2 conversations</small></div>`);return}
 if(!preview){sheet(root,'Export conversations',action('Docs','JSON','history-export-preview')+action('Docs','Plain text','history-export-preview'));return}
 sheet(root,'Export preview',`<div class="export-summary"><p class="field-label">2 conversations · Sample export</p>${['Give the studio a home','A budget that adds up'].map(title=>`<div class="export-item">${icon('history')}<span>${title}</span>${icon('check')}</div>`).join('')}<div class="export-item">${icon('files')}<span>Attached files included</span></div></div><div class="confirm-actions"><button data-action="export">${icon('share')}Share</button><button data-action="export">${icon('download')}Save</button></div>`);
}
function historyGroupPicker(root,ids){
 state.groupTarget=ids;
 sheet(root,'Move to group',`<form data-form="group" class="group-form"><label class="field-label" for="group-name">New group</label><input id="group-name" class="sheet-input" aria-label="Group name" placeholder="Group name" required><input class="sheet-input" aria-label="Description (optional)" placeholder="Description (optional)"><div class="group-form-actions"><button type="button" data-action="suggest-group">${icon('refresh')}Suggest group</button><button type="submit">Create</button></div></form><p class="field-label">Groups</p>${action('close','Remove from group','assign-group',ids.join(',')+'|')}${state.groups.map(g=>`<button class="group-choice" data-action="assign-group" data-id="${ids.join(',')}|${esc(g)}">${icon('files')}<span><strong>${esc(g)}</strong><small>${state.chats.filter(c=>c.group===g).length} conversations</small></span>${icon('chevron')}</button>`).join('')}`);
}
function historyGroupRemoval(root){sheet(root,`Remove ${state.group}?`,`<p class="delete-copy">Keep its conversations in History, or delete the group and its conversations.</p><button class="full choice-button" data-action="dissolve-group">Keep conversations</button><button class="full choice-button danger-text" data-action="review-group-delete">Delete group and conversations</button><button class="full choice-button" data-action="close-sheet">Cancel</button>`)}
document.addEventListener('input',e=>{if(e.target.id==='history-title'){const save=historyRoot.querySelector('.save-action');if(save)save.disabled=!e.target.value.trim()}});
document.addEventListener('click',e=>{const button=e.target.closest('[data-action]');if(!button)return;const root=button.closest('.phone');switch(button.dataset.action){case 'history-export-preview':exportHistory(root,true);break;case 'review-group-delete':deleteHistory(root,state.chats.filter(c=>c.group===state.group).map(c=>c.id),false,true);break}});

const historyStates=[
 ['list','History','The compact list, with existing search and filters.','Browse'],
 ['search','Search messages','Results retain the matching conversation and snippet.','Browse'],
 ['no-results','No matches','Clear search and filters without leaving History.','Browse'],
 ['empty','First conversation','An empty History with its existing start action.','Browse'],
 ['long-title','Long titles','Two lines for a longer title, without pushing actions off-screen.','Browse'],
 ['swipe-left','More & Delete','The cell slides left; actions stay behind the cell. No full-swipe deletion.','Swipe'],
 ['swipe-right','Pin','Swipe right to pin an unpinned conversation.','Swipe'],
 ['swipe-unpin','Unpin','The action reflects the current pin state.','Swipe'],
 ['actions','Conversation actions','Rename, regenerate, duplicate, group, export and platform actions.','Edit'],
 ['rename','Rename chat','Existing Cancel / Save flow; category is preserved.','Edit'],
 ['rename-empty','Empty title','Save stays disabled until the title contains text.','Edit'],
 ['renamed','Title saved','The updated title returns to the same list.','Edit'],
 ['regenerating','Generating a title','The regenerate action is disabled while work is in progress.','Edit'],
 ['selection-empty','Select chats','Selection mode with actions disabled until a chat is selected.','Selection'],
 ['selection','Two selected','Export, Move and Delete; row geometry stays stable.','Selection'],
 ['export','Export format','JSON or plain text from the existing selection action.','Selection'],
 ['export-busy','Preparing export','Progress while the existing export is prepared.','Selection'],
 ['export-preview','Export preview','Review the export before sharing or saving.','Selection'],
 ['group-picker','Move to group','Existing groups, counts, new group and optional description.','Groups'],
 ['group-new','New group','A name and description, with the existing suggestion action.','Groups'],
 ['group-options','Group options','Pin, rename, start a chat, remove or delete.','Groups'],
 ['group-rename','Rename group','Editing the existing group name.','Groups'],
 ['group-remove','Remove group','Keep conversations or explicitly choose deletion.','Groups'],
 ['group-delete','Delete group & chats','Destructive confirmation includes affected chats and attachments.','Groups'],
 ['delete-preparing','Checking attachments','Delete stays disabled while the app measures affected files.','Delete'],
 ['delete','Delete one chat','Clear consequence, attached filenames, Cancel and Delete.','Delete'],
 ['delete-many','Delete selected chats','The count and affected files reflect the selection.','Delete'],
 ['deleted','After deletion','The list updates; no misleading undo for permanent deletion.','Delete'],
 ['locked','Locked conversation','Existing iOS lock state and remove-lock action.','Platform states'],
 ['sync','iCloud actions','Sync and restore appear only when iCloud is enabled.','Platform states'],
];
function showHistoryState(name){
 const root=historyRoot;
 switch(name){
 case 'search':state.historyQuery='budget';renderHistory();break;
 case 'no-results':state.historyQuery='invoice from August';renderHistory();break;
 case 'empty':state.empty=true;renderHistory();break;
 case 'long-title':state.chats[0].title='Give the studio a home, with a clear story and room for every project';renderHistory();break;
 case 'swipe-left':root.querySelector('[data-chat-row="site"]').classList.add('actions-visible');break;
 case 'swipe-right':root.querySelector('[data-chat-row="costs"]').classList.add('actions-visible','leading-actions');break;
 case 'swipe-unpin':root.querySelector('[data-chat-row="site"]').classList.add('actions-visible','leading-actions');break;
 case 'actions':chatMenu(root,'site');break;
 case 'rename':renameHistory(root,'site');break;
 case 'rename-empty':renameHistory(root,'site',true);break;
 case 'renamed':state.chats[0].title='Offbeat studio website';renderHistory();break;
 case 'regenerating':chatMenu(root,'site');{const b=root.querySelector('[data-action="regenerate"]');b.disabled=true;b.querySelector('span').textContent='Generating title…';}break;
 case 'selection-empty':state.historySelection=true;renderHistory();break;
 case 'selection':case 'delete-many':case 'export':case 'export-busy':case 'export-preview':state.historySelection=true;state.selectedChats=new Set(['site','costs']);renderHistory();if(name==='delete-many')deleteHistory(root,['site','costs']);if(name.startsWith('export'))exportHistory(root,name==='export-preview',name==='export-busy');break;
 case 'group-picker':case 'group-new':historyGroupPicker(root,['site']);if(name==='group-new'){root.querySelector('[aria-label="Group name"]').value='Studio launch';root.querySelector('[aria-label="Description (optional)"]').value='The website, budget and first presentation.';}break;
 case 'group-options':case 'group-rename':case 'group-remove':case 'group-delete':state.group='Offbeat studio';renderHistory();if(name==='group-options')root.querySelector('[data-action="group-options"]').click();if(name==='group-rename'){root.querySelector('[data-action="group-options"]').click();root.querySelector('[data-action="rename-group"]').click();}if(name==='group-remove')historyGroupRemoval(root);if(name==='group-delete')deleteHistory(root,state.chats.filter(c=>c.group===state.group).map(c=>c.id),false,true);break;
 case 'delete-preparing':deleteHistory(root,['site'],true);break;
 case 'delete':deleteHistory(root,['site']);break;
 case 'deleted':state.chats=state.chats.filter(c=>c.id!=='site');renderHistory();break;
 case 'locked':state.chats[0].locked=true;renderHistory();chatMenu(root,'site');break;
 case 'sync':state.sync=true;renderHistory();chatMenu(root,'site');break;
 }
}
if(params.has('state'))showHistoryState(params.get('state'));
