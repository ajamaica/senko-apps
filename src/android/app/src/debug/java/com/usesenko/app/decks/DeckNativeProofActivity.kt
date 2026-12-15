package com.usesenko.app.decks

import android.os.Bundle
import android.graphics.pdf.PdfRenderer
import android.os.ParcelFileDescriptor
import androidx.activity.ComponentActivity
import androidx.activity.compose.setContent
import androidx.compose.material3.Text
import androidx.compose.foundation.layout.padding
import androidx.compose.ui.Modifier
import androidx.compose.ui.unit.dp
import androidx.compose.runtime.mutableStateOf
import androidx.lifecycle.lifecycleScope
import kotlinx.coroutines.*
import org.json.JSONArray
import org.json.JSONObject
import java.io.File

/** Debug-only device proof through the production model, executor, JNI and shared core. */
class DeckNativeProofActivity : ComponentActivity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        val status=mutableStateOf("Running native Slides proof…")
        setContent {Text(status.value,Modifier.padding(24.dp))}
        val model=DeckModel.get(application)
        lifecycleScope.launch {
            suspend fun idle() {while(model.busy) delay(20);check(model.error==null) {model.error ?: "Native edit failed."}}
            suspend fun <T> worker(block:()->T):T=withContext(Dispatchers.IO) {model.submit(block).get()}
            var a:JSONObject?=null;var b:JSONObject?=null
            try {
                a=worker {model.agentCreate("Android native proof A")};b=worker {model.agentCreate("Android native proof B")}
                val aid=a.getString("project");val bid=b.getString("project")
                val ops=JSONArray("""[{"id":"insert.textBox","params":{"text":"Assistant 日本語 🙂","rect":[40,40,600,100]}},{"id":"format.bold","params":{}},{"id":"insert.table","params":{"rows":2,"cols":3,"rect":[40,160,300,120]}},{"id":"insert.chart","params":{"type":"column","rect":[380,160,300,250],"categories":["A","B","C"],"series":[{"name":"Revenue","values":[10,20,30]}]}},{"id":"slide.notes","params":{"text":"Project A speaker notes"}}]""")
                val before=a.getJSONObject("document").getJSONObject("slide").getJSONArray("shapes").length()
                worker {model.agentEdit(aid,a.getLong("revision"),a.getString("version"),ops)}
                val stale=worker {runCatching {model.agentEdit(aid,a.getLong("revision"),a.getString("version"),ops)}.exceptionOrNull()}
                check(stale?.message?.contains("stale_revision")==true) {"Stale assistant edit was accepted."}
                worker {model.agentOpen(aid)}
                check(model.state.getJSONObject("slide").getJSONArray("shapes").length()==before+3)
                model.command("edit.undo");idle();check(model.state.getJSONObject("slide").getJSONArray("shapes").length()==before)
                model.command("edit.redo");idle();check(model.state.getJSONObject("slide").getJSONArray("shapes").length()==before+3)
                val shapes=model.state.getJSONObject("slide").getJSONArray("shapes")
                val textId=(0 until shapes.length()).map {shapes.getJSONObject(it)}.first {it.optString("text")=="Assistant 日本語 🙂"}.getLong("id")
                model.beginText(JSONObject().put("id",textId));idle()
                val edited="Assistant 日本語 🙂 edited";model.saveText(edited,edited.length,0);idle();check(model.textDraft.getString("text")=="Assistant 日本語 🙂 edited")
                model.command("text.exit");idle();model.textEditing=false
                val other=worker {model.agentRead(bid,"inspect") as JSONObject}
                check(other.getJSONObject("document").getJSONObject("slide").getJSONArray("shapes").length()==before) {"An edit crossed project boundaries."}
                val output=File(cacheDir,"DeckNativeProof");check(output.mkdirs() || output.isDirectory)
                for(format in listOf("pptx","deckcraft","pdf")) File(output,"Presentation.$format").writeBytes(worker {model.agentExport(aid,format,JSONObject())})
                val notes=File(output,"Notes.pdf");notes.writeBytes(worker {model.agentExport(aid,"pdf",JSONObject().put("layout",JSONObject().put("kind","notes")))})
                PdfRenderer(ParcelFileDescriptor.open(notes,ParcelFileDescriptor.MODE_READ_ONLY)).use {check(it.pageCount==1)}
                model.command("slide.new",JSONObject().put("layout","blank"));idle()
                model.command("shape.insert",JSONObject().put("preset","rect"));idle()
                model.command("shape.line",JSONObject().put("cap","round").put("width",3));idle()
                val outline=worker {model.query("ui.formValues",JSONObject().put("id","shape.line")) as JSONObject}
                check(outline.optString("cap")=="round" && outline.optDouble("width")==3.0) {"Native outline sheet lost the current properties."}
                model.command("slide.go",JSONObject().put("index",0));idle()
                model.setView("Reading");idle();model.show("goto",slide=1);idle();model.show("end");idle()
                check(!model.presenting && !model.reading && model.viewMode=="Normal" && model.state.getJSONObject("document").getJSONObject("selection").getInt("slide")==1) {"Show exit did not restore the last slide in the editor."}
                File(output,"result.json").writeText(JSONObject().put("projectIsolation",true).put("assistantRevision",true).put("sharedUndoRedo",true).put("nativeUnicodeText",true).put("pptxNativePdfExport",true).put("pdfNotes",true).put("propertyPrefill",true).put("presenterReturn",true).toString())
                status.value="Native Slides proof passed: project isolation, stale assistant rejection, shared undo and redo, native Unicode text, PPTX/native/PDF export, PDF notes, property prefills, presenter return."
            } catch(failure:Exception) {status.value="Native Slides proof failed: ${failure.message}"}
            finally {
                model.back();runCatching {idle()}
                for(project in listOfNotNull(a,b)) {model.delete(DeckModel.Project(project.getString("project"),"QA",0,File("")));runCatching {idle()}}
            }
        }
    }
}
