#include "senko_decks.h"
#include <assert.h>
#include <stdlib.h>
#include <string.h>
#include <stdio.h>

static SdResult call(unsigned action, unsigned long long id, unsigned long long revision, const char *json) {
    return sd_call(action, id, revision, (const unsigned char *)json, json ? strlen(json) : 0);
}
static void release(SdResult result) { if (result.buffer) { sd_call(SD_RELEASE,result.buffer,0,NULL,0); sd_call(SD_RELEASE,result.buffer,0,NULL,0); } }
int main(void) {
    SdResult created = call(SD_CREATE,0,0,"{}");
    assert(created.status == 0 && created.session && created.revision);
    const uint64_t session = created.session, revision = created.revision;
    release(created);
    SdResult original = call(SD_SAVE,session,revision,NULL);
    assert(original.status == 0 && original.len > 4 && memcmp(original.data,"PK",2) == 0);
    SdResult prepared = call(SD_PREPARE,session,revision,"[{\"id\":\"slide.notes\",\"params\":{\"text\":\"C ABI notes\"}}]");
    assert(prepared.status == 0 && prepared.len > 4);
    SdResult unchanged = call(SD_SAVE,session,revision,NULL);
    assert(unchanged.status == 0 && unchanged.len == original.len && memcmp(unchanged.data,original.data,original.len) == 0);
    release(unchanged); release(original); release(prepared);
    SdResult stale = call(SD_COMMIT,session,revision+1,NULL); assert(stale.status != 0); release(stale);
    SdResult committed = call(SD_COMMIT,session,revision,NULL); assert(committed.status == 0 && committed.revision > revision); release(committed);
    SdResult png = call(SD_PREVIEW,session,0,"{\"maxSide\":320}"); assert(png.status == 0 && png.len > 8 && memcmp(png.data,"\211PNG\r\n\032\n",8) == 0); release(png);
    SdResult pptx = call(SD_EXPORT,session,0,"{\"format\":\"pptx\"}"); assert(pptx.status == 0 && pptx.len > 4 && memcmp(pptx.data,"PK",2) == 0); release(pptx);
    SdResult info = call(SD_INSPECT,session,0,NULL); assert(info.status == 0); uint64_t live = info.revision; release(info);
    SdResult saved = call(SD_SAVE,session,0,NULL); assert(saved.status == 0);
    SdResult gesture = call(SD_GESTURE_PREVIEW,session,live,"{\"ops\":[{\"kind\":\"tool\",\"tool\":{\"kind\":\"select\"}},{\"kind\":\"pointer\",\"event\":{\"kind\":\"down\",\"x\":50,\"y\":50,\"tol\":4}}],\"maxSide\":128}");
    assert(gesture.status == 0 && gesture.len>8); release(gesture);
    SdResult gestureInfo = call(SD_GESTURE_INFO,session,live,NULL); assert(gestureInfo.status == 0 && gestureInfo.revision==live); release(gestureInfo);
    SdResult afterPreview = call(SD_SAVE,session,0,NULL); assert(afterPreview.len==saved.len && memcmp(afterPreview.data,saved.data,saved.len)==0);release(afterPreview);release(saved);
    SdResult copied = call(SD_PREPARE,session,live,"[{\"id\":\"insert.textBox\",\"params\":{\"text\":\"Rich clipboard\"}},{\"id\":\"format.bold\",\"params\":{}},{\"id\":\"edit.copy\",\"params\":{}}]");assert(copied.status==0);release(copied);
    SdResult copyCommit = call(SD_COMMIT,session,live,NULL);assert(copyCommit.status==0);live=copyCommit.revision;release(copyCommit);
    SdResult clipboard = call(SD_CLIPBOARD_READ,session,0,NULL);assert(clipboard.status==0 && clipboard.len>4 && memcmp(clipboard.data,"PK",2)==0);
    SdResult second = call(SD_CREATE,0,0,"{}");assert(second.status==0);uint64_t secondId=second.session,secondRevision=second.revision;release(second);
    SdResult imported = sd_call(SD_CLIPBOARD_WRITE,secondId,secondRevision,clipboard.data,clipboard.len);assert(imported.status==0);release(imported);release(clipboard);
    SdResult paste = call(SD_PREPARE,secondId,secondRevision,"[{\"id\":\"edit.paste\",\"params\":{}}]");assert(paste.status==0);release(paste);release(call(SD_CANCEL,secondId,0,NULL));release(call(SD_CLOSE,secondId,0,NULL));
    SdResult show = call(SD_SHOW,session,live,"{\"action\":\"start\"}");assert(show.status==0);release(show);
    SdResult frame = call(SD_SHOW_FRAME,session,live,"{\"maxSide\":128}");assert(frame.status==0 && frame.len>8);release(frame);
    release(call(SD_SHOW,session,live,"{\"action\":\"end\"}"));
    SdResult paused = call(SD_MEDIA_CONTROL,session,live,"{\"action\":\"pauseAll\"}");assert(paused.status==0);release(paused);
    SdResult pcm = call(SD_AUDIO_PCM,session,live,"{\"frames\":4800,\"rate\":48000}");assert(pcm.status==0 && pcm.len==4800*2*4);for(size_t i=0;i<pcm.len;i++) assert(pcm.data[i]==0);release(pcm);
    SdResult badText = call(SD_NATIVE_TEXT,session,live,"{}");assert(badText.status!=0);release(badText);
    release(call(SD_CLOSE,session,0,NULL));
    SdResult closed = call(SD_INSPECT,session,0,NULL); assert(closed.status != 0); release(closed);
    puts("DeckCraft C ABI: create, buffer lifetime, prepare, stale rejection, commit, render, export, gesture isolation, rich clipboard, presenter, PCM, malformed native text, close passed");
    return 0;
}
