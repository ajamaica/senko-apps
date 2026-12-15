package com.usesenko.app.images

import android.app.Application
import android.graphics.BitmapFactory
import androidx.test.core.app.ApplicationProvider
import androidx.test.core.app.ActivityScenario
import androidx.lifecycle.ViewModelProvider
import androidx.core.content.FileProvider
import com.usesenko.app.images.core.PhotoCraftSession
import com.usesenko.app.images.ui.ImagesActivity
import org.junit.Assert.*
import org.junit.Test
import java.io.ByteArrayOutputStream
import java.io.DataOutputStream
import java.io.File
import java.util.UUID
import java.util.zip.CRC32
import java.util.zip.DeflaterOutputStream

class ImagesNativeTest {
    @Test fun permissionTimeoutAndLateResponsesDoNotWriteImages() {
        val app=ApplicationProvider.getApplicationContext<Application>()
        val manager=com.usesenko.app.offload.OffloadPermissionManager
        manager.init(app)
        val prior=manager.getLevel("images")
        val sid="images-timeout-${UUID.randomUUID()}"
        val folder=File(app.filesDir,"senko-global/shared/Images")
        val before=folder.list().orEmpty().sorted()
        manager.setLevel("images",com.usesenko.app.offload.OffloadPermissionManager.PermissionLevel.ASK_ONCE)
        fun pending():com.usesenko.app.offload.OffloadPermissionManager.PermissionRequest {
            val deadline=System.nanoTime()+2_000_000_000L
            while(manager.pendingRequest.value==null&&System.nanoTime()<deadline)Thread.sleep(2)
            return checkNotNull(manager.pendingRequest.value)
        }
        try {
            val result=java.util.concurrent.CompletableFuture<com.usesenko.app.sandbox.NativeOffloadResult>()
            kotlin.concurrent.thread {
                try {
                    result.complete(com.usesenko.app.sandbox.offload.ImagesOffloadHandler(app,100).handle(
                        com.usesenko.app.sandbox.NativeOffloadRequest(0,listOf("senko-images","create","--name","Expired","--width","8","--height","8"),emptyMap(),"/var/senko")))
                } catch(e:Throwable) {result.completeExceptionally(e)}
            }
            val expired=pending().id
            assertEquals(126,result.get(2,java.util.concurrent.TimeUnit.SECONDS).exitCode)
            assertNull(manager.pendingRequest.value);assertEquals(before,folder.list().orEmpty().sorted())
            val retry=java.util.concurrent.CompletableFuture<Boolean?>()
            kotlin.concurrent.thread {
                try {retry.complete(kotlinx.coroutines.runBlocking{manager.ask("images","senko-images",sid,2000)})}
                catch(e:Throwable){retry.completeExceptionally(e)}
            }
            val fresh=pending().id
            assertNotEquals(expired,fresh)
            manager.respondToRequest(com.usesenko.app.offload.OffloadPermissionManager.Response.ALLOW_SESSION,expired)
            assertEquals(fresh,manager.pendingRequest.value?.id);assertFalse(retry.isDone)
            manager.respondToRequest(com.usesenko.app.offload.OffloadPermissionManager.Response.DENY_SESSION,fresh)
            assertEquals(false,retry.get(2,java.util.concurrent.TimeUnit.SECONDS))
            assertEquals(before,folder.list().orEmpty().sorted())
        } finally {
            manager.pendingRequest.value?.let{manager.respondToRequest(com.usesenko.app.offload.OffloadPermissionManager.Response.DENY_SESSION,it.id)}
            manager.setLevel("images",prior);manager.clearSessionGrants(sid)
        }
    }
    @Test fun pathsAndTransformsUseSharedNativeHistoryAndRejectAgentStaleDrafts() {
        val app=ApplicationProvider.getApplicationContext<Application>()
        val root=File(app.filesDir,"images-vector-test-${UUID.randomUUID()}")
        val model=ImagesModel(app,root)
        fun flush() {model.submit{}.get();assertNull(model.state.value.error)}
        try {
            model.submit{}.get();model.create("Vector",32,24);flush()
            model.inspector(ImagesTools.Inspector.PATHS)
            for(point in listOf(VectorPoint(4.0,4.0),VectorPoint(12.0,4.0),VectorPoint(4.0,12.0))) {
                val state=model.state.value;model.pathGesture(point,point,state.path(),null,state.identity);flush()
            }
            val path=model.state.value.path()
            val geometry=org.json.JSONObject(path.geometry.toString())
            geometry.getJSONArray("subpaths").getJSONObject(0).put("closed",true)
            model.replacePath(path.copy(geometry=geometry));flush()
            model.run("shape.create",org.json.JSONObject().put("kind","path").put("path",geometry).put("fill","#ff0000"));flush()
            val before=checkNotNull(model.state.value.preview)
            // Move drives the shape layer's transform now (the Transform panel is gone): a drag commits on release.
            model.inspector(ImagesTools.Inspector.MOVE)
            val target=checkNotNull(model.state.value.transformTarget())
            val opened=checkNotNull(model.state.value.identity)
            model.finishMove(target,target.rect.offset(4.0,0.0),0.0,opened);flush()
            assertNull(model.state.value.pending)
            assertFalse(before.sameAs(model.state.value.preview))
            model.apply("""{"op":"undo"}""");flush()
            assertTrue(before.sameAs(model.state.value.preview))
            val live=checkNotNull(model.state.value.identity)
            model.submit {model.editForAgent(live.project,live.revision,"""[{"id":"edit.transform","params":{"matrix":[1,0,0,1,0,4]}}]""",model.versionForAgent(live.project))}.get()
            val agent=checkNotNull(model.state.value.identity);val pixels=checkNotNull(model.state.value.preview)
            // A drag that began before the agent's edit is stale: refused, nothing written over it.
            model.finishMove(target,target.rect.offset(4.0,0.0),0.0,live);model.submit{}.get()
            assertNotNull(model.state.value.error);assertEquals(agent,model.state.value.identity)
            assertTrue(pixels.sameAs(model.state.value.preview))
            model.error(null)
            val dialogOpenedOn=checkNotNull(model.state.value.identity)
            model.submit {model.editForAgent(agent.project,agent.revision,"""[{"id":"edit.transform","params":{"matrix":[1,0,0,1,4,0]}}]""",model.versionForAgent(agent.project))}.get()
            val latest=model.state.value.identity
            model.resize(16,12,dialogOpenedOn);model.submit{}.get()
            assertNotNull(model.state.value.error);assertEquals(latest,model.state.value.identity)
        } finally {model.library();model.submit{}.get();model.shutdown();root.deleteRecursively()}
    }

    @Test fun failedSaveRollsBackAgentAndRetainsManualPixelsForRetry() {
        val app=ApplicationProvider.getApplicationContext<Application>()
        val root=File(app.filesDir,"images-save-test-${UUID.randomUUID()}")
        val model=ImagesModel(app,root)
        try {
            val project=model.submit {model.importForAgent("Failure.png",png()).first.also{model.openForAgent(it.id)}}.get()
            val identity=checkNotNull(model.state.value.identity)
            val before=checkNotNull(model.state.value.preview)
            val file=File(root,"${project.id}.pcraft");val persisted=file.readBytes()
            android.system.Os.chmod(root.path,320) // 0500: a real failed write to this test folder only.
            try {
                model.submit {model.editForAgent(project.id,identity.revision,"""[{"id":"image.adjustments.invert","params":{}}]""",model.versionForAgent(project.id))}.get()
                fail("Agent save succeeded in read-only storage")
            } catch(_:java.util.concurrent.ExecutionException) {}
            assertEquals(identity,model.state.value.identity);assertTrue(before.sameAs(model.state.value.preview))
            assertArrayEquals(persisted,file.readBytes())
            model.run("image.adjustments.invert");model.submit{}.get()
            assertNotNull(model.state.value.error);assertTrue(model.state.value.dirty)
            val manual=checkNotNull(model.state.value.identity);val pixels=checkNotNull(model.state.value.preview)
            assertFalse(before.sameAs(pixels));assertArrayEquals(persisted,file.readBytes())
            android.system.Os.chmod(root.path,448) // 0700: retry the same in-memory edit.
            model.save();model.submit{}.get()
            assertNull(model.state.value.error);assertFalse(model.state.value.dirty);assertEquals(manual,model.state.value.identity)
            model.library();model.submit{}.get();model.submit{model.openForAgent(project.id)}.get()
            assertTrue(pixels.sameAs(model.state.value.preview))
            assertFalse(root.list().orEmpty().any{it.endsWith(".tmp")})
        } finally {
            if(root.exists())android.system.Os.chmod(root.path,448)
            model.library();model.submit{}.get();model.shutdown();root.deleteRecursively()
        }
    }

    companion object {
        /** Independent RGB PNG fixture, no production seed or platform codec assumptions. */
        fun png(): ByteArray {
            val bytes = ByteArrayOutputStream(); val out = DataOutputStream(bytes)
            out.write(byteArrayOf(-119, 80, 78, 71, 13, 10, 26, 10))
            fun chunk(type: String, value: ByteArray) {
                val name = type.toByteArray(Charsets.US_ASCII)
                out.writeInt(value.size); out.write(name); out.write(value)
                val crc = CRC32(); crc.update(name); crc.update(value); out.writeInt(crc.value.toInt())
            }
            val header = ByteArrayOutputStream(); DataOutputStream(header).apply { writeInt(2); writeInt(1); write(byteArrayOf(8, 2, 0, 0, 0)) }
            chunk("IHDR", header.toByteArray())
            val data = ByteArrayOutputStream(); DeflaterOutputStream(data).use { it.write(byteArrayOf(0, -1, 0, 0, 0, -1, 0)) }
            chunk("IDAT", data.toByteArray()); chunk("IEND", byteArrayOf()); return bytes.toByteArray()
        }
    }
    @Test fun rowPreviewBrushOpacityAndQuickMaskPreserveExportedComposite() {
        val app = ApplicationProvider.getApplicationContext<Application>()
        val model = ImagesModel(app)
        var project: ImageProject? = null
        try {
            model.submit {
                PhotoCraftSession.create("""{"name":"Brush","width":64,"height":64,"background":"transparent"}""").use { native ->
                    project = model.importForAgent("Brush.pcraft",native.saveNative().bytes).first
                }
                model.openForAgent(checkNotNull(project).id)
            }.get()
            assertEquals(0,model.state.value.preview!!.getPixel(32,32) ushr 24)
            model.brushOpacity = 0.25f
            model.stroke(listOf(16f to 32f,48f to 32f),16f,"#ff0000",false); model.submit { }.get()
            assertEquals(64f,(model.state.value.preview!!.getPixel(32,32) ushr 24).toFloat(),1f)
            model.apply("""{"op":"undo"}"""); model.submit { }.get()
            assertEquals(0,model.state.value.preview!!.getPixel(32,32) ushr 24)
            fun run(id:String,params:String = "{}") { model.run(id,org.json.JSONObject(params)); model.submit { }.get(); assertNull(model.state.value.error) }
            run("edit.fill","""{"color":"#0000ff"}""")
            run("select.rect","""{"x":0,"y":0,"width":32,"height":64}""")
            run("select.editInQuickMaskMode","""{"on":true}""")
            assertTrue(model.state.value.document!!.getBoolean("quickMask"))
            assertEquals(0xff800080.toInt(),model.state.value.preview!!.getPixel(32,32))
            val png = model.submit { model.exportForAgent(checkNotNull(project).id,"png").first }.get()
            val image = BitmapFactory.decodeByteArray(png,0,png.size)
            try { assertEquals(0xff0000ff.toInt(),image.getPixel(32,32)) } finally { image.recycle() }
            run("select.editInQuickMaskMode","""{"on":false}""")
            assertEquals("[0,0,32,64]",model.state.value.document!!.getJSONArray("selectionBounds").toString())
        } finally {
            model.library(); model.submit { }.get()
            project?.let { model.delete(it); model.submit { }.get() }
            model.shutdown()
        }
    }
    @Test fun maskCanvasAndReadonlyProjectPreviewReturnFromSmartContents() {
        PhotoCraftSession(png(),false).use { native ->
            fun run(id: String,params: String = "{}") = native.run("""{"id":"$id","params":$params}""",native.inspect().revision)
            val original = native.preview().bytes
            run("layer.layerMask.revealAll")
            run("view.layerMask","""{"mode":"gray"}""")
            assertArrayEquals(ByteArray(8) { -1 },native.preview().bytes)
            assertArrayEquals(original,native.projectPreview().bytes)
            run("view.layerMask","""{"mode":"off"}""")
            run("layer.smartObjects.convertToSmartObject")
            run("layer.smartObjects.editContents")
            assertFalse(org.json.JSONObject(native.inspect().bytes.toString(Charsets.UTF_8)).isNull("contentsParent"))
            native.apply("""{"op":"invert"}""",native.inspect().revision)
            val contents = native.preview().bytes
            val before = native.inspect().bytes
            assertArrayEquals(contents,native.projectPreview().bytes)
            assertArrayEquals(before,native.inspect().bytes)
            run("senko.closeContents")
            assertTrue(org.json.JSONObject(native.inspect().bytes.toString(Charsets.UTF_8)).isNull("contentsParent"))
            assertArrayEquals(contents,native.preview().bytes)
            native.apply("""{"op":"undo"}""",native.inspect().revision)
            assertArrayEquals(original,native.preview().bytes)
        }
    }
    @Test fun realNativeDestroyReopenEditExportAndSourcePreservation() {
        val app = ApplicationProvider.getApplicationContext<Application>()
        val root = File(app.cacheDir.canonicalFile, "images-test-${UUID.randomUUID()}")
        try {
            val store = ImagesStore(root)
            val original = png(); val source = original.clone()
            lateinit var project: ImageProject
            var firstSession = 0L
            PhotoCraftSession(original, false).use { native ->
                val first = native.preview(); firstSession = first.session
                native.apply("""{"op":"invert"}""", first.revision)
                val edited = native.preview()
                native.apply("""{"op":"undo"}""", edited.revision)
                native.apply("""{"op":"redo"}""", native.preview().revision)
                project = store.create(native.saveNative().bytes, "Roundtrip")
            }
            PhotoCraftSession(store.read(project.id), true).use { reopened ->
                val snapshot = reopened.preview()
                assertNotEquals(firstSession, snapshot.session); assertEquals(1L, snapshot.revision)
                reopened.apply("""{"op":"flip_horizontal"}""", snapshot.revision)
                val exported = reopened.exportPNG().bytes
                val bitmap = BitmapFactory.decodeByteArray(exported, 0, exported.size)
                assertEquals(2, bitmap.width); assertEquals(1, bitmap.height)
                assertEquals(0xffff00ff.toInt(), bitmap.getPixel(0, 0))
                assertEquals(0xff00ffff.toInt(), bitmap.getPixel(1, 0))
            }
            assertArrayEquals(source, original)
        } finally { root.deleteRecursively() }
    }
    @Test fun embeddedPlacementPrepareCommitUndoAndReopen() {
        val source = png(); val original = source.clone()
        PhotoCraftSession.create("""{"name":"Collage","width":32,"height":24,"background":"transparent"}""").use { native ->
            val before = native.preview()
            val prepared = native.preparePlace(source,"Photo.png",before.revision)
            assertArrayEquals(before.bytes,native.preview().bytes)
            assertEquals(before.revision,native.inspect().revision)
            PhotoCraftSession(prepared.bytes,true).use {
                assertEquals(2,org.json.JSONObject(it.inspect().bytes.toString(Charsets.UTF_8)).getJSONArray("layers").length())
            }
            val committed = native.commitEdit(before.revision)
            val edited = native.preview()
            assertNotEquals(before.revision,committed.revision)
            assertFalse(before.bytes.contentEquals(edited.bytes))
            native.apply("""{"op":"undo"}""",edited.revision)
            assertArrayEquals(before.bytes,native.preview().bytes)
            native.apply("""{"op":"redo"}""",native.inspect().revision)
            PhotoCraftSession(native.saveNative().bytes,true).use { assertArrayEquals(edited.bytes,it.preview().bytes) }
            assertArrayEquals(original,source)
        }
    }

    @Test fun agentVersionProtectsClosedAndLiveProjectsAndEditsAreOneUndo() {
        val app = ApplicationProvider.getApplicationContext<Application>()
        val model = ImagesModel(app)
        var project: ImageProject? = null
        try {
            model.submit { }.get()
            model.submit {
                project = model.importForAgent("Agent.png",png()).first
                val id = checkNotNull(project).id
                val before = model.inspectForAgent(id)
                val version = before.getString("version")
                model.editForAgent(id,before.getLong("revision"),"""[{"id":"image.adjustments.invert","params":{}}]""",version)
                assertTrue(runCatching { model.editForAgent(id,1,"""[{"id":"image.adjustments.invert","params":{}}]""",version) }.isFailure)
                model.openForAgent(id)
                val live = model.inspectForAgent(id)
                assertTrue(live.getString("version").startsWith("live:"))
                val original = model.state.value.preview!!.getPixel(0,0)
                model.editForAgent(id,live.getLong("revision"),"""[{"id":"image.adjustments.invert","params":{}}]""",live.getString("version"))
                assertTrue(model.state.value.updatedBySenko)
                assertNotEquals(original,model.state.value.preview!!.getPixel(0,0))
                assertTrue(runCatching { model.placeForAgent(id,model.state.value.identity!!.revision,"Photo.png",png(),live.getString("version")) }.isFailure)
            }.get()
            model.apply("""{"op":"undo"}""")
            model.submit { }.get()
            assertEquals(0xff00ffff.toInt(),model.state.value.preview!!.getPixel(0,0))
            model.library(); model.submit { }.get()
            model.delete(checkNotNull(project)); model.submit { }.get()
        } finally { model.shutdown() }
    }

    @Test fun agentSmartContentsPersistThroughNativeModelAndUndo() {
        val app = ApplicationProvider.getApplicationContext<Application>()
        val model = ImagesModel(app)
        var project: ImageProject? = null
        try {
            model.submit { }.get()
            model.submit {
                project = model.importForAgent("Smart.png",png()).first
                val id = checkNotNull(project).id
                model.openForAgent(id)
                val original = model.state.value.preview!!.getPixel(0,0)
                val before = model.inspectForAgent(id)
                model.editForAgent(id,before.getLong("revision"),"""[
                    {"id":"layer.smartObjects.convertToSmartObject","params":{}},
                    {"id":"layer.smartObjects.editContents","params":{}},
                    {"id":"image.adjustments.invert","params":{}}
                ]""",before.getString("version"))
                assertNotEquals(original,model.state.value.preview!!.getPixel(0,0))
                assertEquals("Smart Object",model.state.value.document!!.getJSONArray("layers").getJSONObject(0).getString("kind"))
                assertFalse(model.state.value.dirty)
                val persisted = File(app.filesDir,"senko-global/shared/Images/$id.pcraft").readBytes()
                PhotoCraftSession(persisted,true).use {
                    assertEquals("Smart Object",org.json.JSONObject(it.inspect().bytes.toString(Charsets.UTF_8)).getJSONArray("layers").getJSONObject(0).getString("kind"))
                }
            }.get()
            model.apply("""{"op":"undo"}"""); model.submit { }.get()
            assertEquals(0xffff0000.toInt(),model.state.value.preview!!.getPixel(0,0))
            assertNotEquals("Smart Object",model.state.value.document!!.getJSONArray("layers").getJSONObject(0).getString("kind"))
        } finally {
            model.library(); model.submit { }.get()
            project?.let { model.delete(it); model.submit { }.get() }
            model.shutdown()
        }
    }

    @Test fun closedAgentLayerIdsAndReadonlyContentsWorkThroughTheNativeBridge() {
        val app = ApplicationProvider.getApplicationContext<Application>()
        val model = ImagesModel(app)
        var project: ImageProject? = null
        try {
            model.submit { }.get()
            model.submit {
                project = model.importForAgent("Contents.png",png()).first
                val id = checkNotNull(project).id
                val inspected = model.inspectForAgent(id)
                val layer = inspected.getJSONArray("layers").getJSONObject(0).getLong("id")
                model.editForAgent(id,inspected.getLong("revision"),"""[
                    {"id":"layer.setProps","params":{"layer":$layer,"name":"Targeted"}},
                    {"id":"layer.smartObjects.convertToSmartObject","params":{}}
                ]""",inspected.getString("version"))
                val root = model.inspectForAgent(id)
                assertEquals("Targeted",root.getJSONArray("layers").getJSONObject(0).getString("name"))
                val file = File(app.filesDir,"senko-global/shared/Images/$id.pcraft")
                val unchanged = file.readBytes()
                val contents = model.inspectForAgent(id,"[[0]]")
                assertTrue(contents.getBoolean("readOnlyContentsInspection"))
                assertEquals(root.getString("version"),contents.getString("version"))
                assertEquals("[0]",contents.getJSONArray("layers").getJSONObject(0).getJSONArray("layerPath").toString())
                assertArrayEquals(unchanged,file.readBytes())
                model.openForAgent(id)
                val before = model.state.value.identity
                val live = model.inspectForAgent(id)
                assertEquals(live.getString("version"),model.inspectForAgent(id,"[[0]]").getString("version"))
                assertEquals(before,model.state.value.identity)
                model.editForAgent(id,live.getLong("revision"),"""[
                    {"id":"layer.smartObjects.editContents","params":{"layerPath":[0]}},
                    {"id":"image.adjustments.invert","params":{"layerPath":[0]}}
                ]""",live.getString("version"))
                assertEquals(0xff00ffff.toInt(),model.state.value.preview!!.getPixel(0,0))
            }.get()
            model.apply("""{"op":"undo"}"""); model.submit { }.get()
            assertEquals(0xffff0000.toInt(),model.state.value.preview!!.getPixel(0,0))
        } finally {
            model.library(); model.submit { }.get()
            project?.let { model.delete(it); model.submit { }.get() }
            model.shutdown()
        }
    }

    @Test fun manualSettingsDraftCannotOverwriteALaterAgentEdit() {
        val app = ApplicationProvider.getApplicationContext<Application>()
        val model = ImagesModel(app)
        var project: ImageProject? = null
        try {
            model.submit { }.get()
            val draft = model.submit {
                project = model.importForAgent("Draft.png",png()).first
                val id = checkNotNull(project).id
                model.openForAgent(id)
                val before = model.state.value.identity!!
                val inspected = model.inspectForAgent(id)
                model.editForAgent(id,inspected.getLong("revision"),"""[{"id":"image.adjustments.invert","params":{}}]""",inspected.getString("version"))
                before
            }.get()
            val agent = model.state.value.identity!!
            val file = File(app.filesDir,"senko-global/shared/Images/${checkNotNull(project).id}.pcraft")
            val unchanged = file.readBytes()
            model.run("image.adjustments.invert",draft = draft); model.submit { }.get()
            model.stroke(listOf(0f to 0f,1f to 0f),24f,"#000000",false,draft = draft); model.submit { }.get()
            model.select(0f to 0f,1f to 1f,draft = draft); model.submit { }.get()
            assertEquals(agent,model.state.value.identity)
            assertEquals(0xff00ffff.toInt(),model.state.value.preview!!.getPixel(0,0))
            assertArrayEquals(unchanged,file.readBytes())
            assertTrue(model.state.value.error!!.startsWith("stale_revision"))
            model.run("image.adjustments.invert",draft = agent); model.submit { }.get()
            assertNull(model.state.value.error)
            assertEquals(0xffff0000.toInt(),model.state.value.preview!!.getPixel(0,0))
        } finally {
            model.library(); model.submit { }.get()
            project?.let { model.delete(it); model.submit { }.get() }
            model.shutdown()
        }
    }

    @Test fun rejectedImportAndClosedSessionDoNotExhaustNativeRegistry() {
        repeat(8) { assertTrue(runCatching { PhotoCraftSession(byteArrayOf(1), false) }.isFailure) }
        repeat(8) {
            val native = PhotoCraftSession(png(), false); native.close()
            assertTrue(runCatching { native.preview() }.isFailure)
        }
        PhotoCraftSession(png(), false).use { assertEquals(2, it.preview().width) }
    }

    @Test fun filesReuseCanonicalProjectsAndImportAttachmentsWithoutChangingSource() {
        val app = ApplicationProvider.getApplicationContext<Application>()
        val model = ImagesModel(app)
        val source = File(File(app.cacheDir,"images-export").apply { mkdirs() },"${UUID.randomUUID()}.pcraft")
        val owned = mutableListOf<ImageProject>()
        try {
            model.submit { }.get()
            val project = model.submit { model.importForAgent("Files.png",png()).first }.get().also { owned += it }
            val canonical = File(app.filesDir,"senko-global/shared/Images/${project.id}.pcraft")
            model.openProjectFile(canonical).get()
            val original = model.state.value.identity
            model.openProjectFile(canonical).get()
            assertEquals(original,model.state.value.identity)
            assertEquals(project.id,model.state.value.project!!.id)
            source.writeBytes(canonical.readBytes())
            val unchanged = source.readBytes()
            assertTrue(runCatching { model.openProjectFile(source).get() }.isFailure)
            assertEquals(original,model.state.value.identity)
            model.library(); model.submit { }.get()
            model.openProjectFile(source).get()
            val imported = model.state.value.project!!.also { owned += it }
            assertNotEquals(project.id,imported.id)
            assertEquals(2,model.state.value.preview!!.width)
            assertArrayEquals(unchanged,source.readBytes())
            model.library(); model.submit { }.get()
        } finally {
            model.library(); model.submit { }.get()
            owned.forEach { model.delete(it); model.submit { }.get() }
            model.shutdown(); source.delete()
        }
    }

    @Test fun filesListAndResolveSharedStorageWithoutRootfsPlaceholders() {
        val app = ApplicationProvider.getApplicationContext<Application>()
        val root = File(app.cacheDir,"files-root-${UUID.randomUUID()}")
        val initial = File(root,"var/senko").apply { mkdirs() }
        val shared = File(app.filesDir,"senko-global/shared").apply { mkdirs() }
        try {
            val browser = com.usesenko.app.ui.sandbox.FileBrowserViewModel(root,initial,linuxRootPath = "/",appContext = app)
            fun idle() {
                val deadline = System.currentTimeMillis()+5000
                while (browser.uiState.value.isLoading && System.currentTimeMillis()<deadline) Thread.sleep(25)
                assertFalse(browser.uiState.value.isLoading)
                assertNull(browser.uiState.value.errorMessage)
            }
            idle()
            val entry = browser.uiState.value.items.single { it.name == "shared" }
            assertTrue(entry.isDirectory)
            browser.navigateTo(entry); idle()
            assertEquals(shared.absolutePath,browser.uiState.value.currentPath)
            assertEquals("/var/senko/shared",browser.uiState.value.currentLinuxPath)
            assertFalse(File(initial,"shared").exists())
        } finally { root.deleteRecursively() }
    }

    @Test fun deniedAgentWritesStopBeforeParsingPathsOrChangingProjects() {
        val app = ApplicationProvider.getApplicationContext<Application>()
        val permissions = com.usesenko.app.offload.OffloadPermissionManager
        val prefs = app.getSharedPreferences("offload_permissions",Application.MODE_PRIVATE)
        val original = prefs.getString("level_images",null)
        val shared = File(app.filesDir,"senko-global/shared/Images")
        fun listing() = shared.listFiles().orEmpty().associate { it.name to it.readBytes().contentHashCode() }
        val before = listing()
        try {
            permissions.setLevel("images",com.usesenko.app.offload.OffloadPermissionManager.PermissionLevel.NOT_ALLOWED)
            val handler = com.usesenko.app.sandbox.offload.ImagesOffloadHandler(app)
            for (action in listOf("create","import","edit","place","export")) {
                val request = com.usesenko.app.sandbox.NativeOffloadRequest(
                    pid = 0,argv = listOf("senko-images",action,"--file","/outside/missing.png"),
                    env = emptyMap(),cwd = "/",sessionId = UUID.randomUUID().toString())
                val denied = handler.handle(request)
                assertEquals(126,denied.exitCode)
                assertTrue(denied.output.contains("permission_denied"))
            }
            assertEquals(before,listing())
        } finally {
            prefs.edit().apply { if (original == null) remove("level_images") else putString("level_images",original) }.commit()
        }
    }
    @Test fun recreationPreservesNativeSessionUndoAndInspectorDrafts() {
        val app = ApplicationProvider.getApplicationContext<Application>()
        val folder = File(app.cacheDir, "images-export").apply { mkdirs() }
        val fixture = File(folder, "${UUID.randomUUID()}.png").apply { writeBytes(png()) }
        val uri = FileProvider.getUriForFile(app, "${app.packageName}.fileprovider", fixture)
        var model: ImagesModel? = null
        var project: ImageProject? = null
        try {
            ActivityScenario.launch(ImagesActivity::class.java).use { scenario ->
                scenario.onActivity { model = ImagesModel.get(it.application) }
                fun idle() {
                    val deadline = System.currentTimeMillis() + 30000
                    while (model!!.state.value.busy && System.currentTimeMillis() < deadline) Thread.sleep(25)
                    assertFalse("worker timed out", model!!.state.value.busy)
                    assertNull(model!!.state.value.error)
                }
                idle()
                scenario.onActivity { model!!.import(uri) }; idle()
                project = model!!.state.value.project
                scenario.onActivity { model!!.apply("""{"op":"invert"}""") }; idle()
                val before = model!!.state.value
                scenario.recreate()
                scenario.onActivity { assertSame(model, ImagesModel.get(it.application)) }
                assertEquals(before.identity, model!!.state.value.identity)
                assertEquals(1, model!!.state.value.undo)
                scenario.onActivity { model!!.apply("""{"op":"undo"}""") }; idle()
                assertEquals(0xffff0000.toInt(), model!!.state.value.preview!!.getPixel(0, 0))
                scenario.onActivity { model!!.library() }; idle()
                scenario.onActivity { model!!.delete(checkNotNull(project)) }; idle()
            }
        } finally { fixture.delete() }
    }

    /** iOS twin: ImagesTests.testSampleColorReturnsPaintedPixel (+ testSamplingKeepsTextDraftAndSavedState: a plain sample is a read). */
    @Test fun sampleColorReturnsPaintedPixel() {
        val app=ApplicationProvider.getApplicationContext<Application>()
        val root=File(app.filesDir,"images-sample-test-${UUID.randomUUID()}")
        val model=ImagesModel(app,root)
        fun flush() {model.submit{}.get();assertNull(model.state.value.error)}
        try {
            model.submit{}.get();model.create("Sample",64,64);flush()
            model.brushOpacity=1f
            model.stroke(listOf(16f to 32f,48f to 32f),16f,"#ff0000",false);flush()
            val painted=checkNotNull(model.state.value)
            val color=checkNotNull(kotlinx.coroutines.runBlocking {model.sampleColor(32f,32f)})
            assertEquals(1f,color.red,2f/255);assertEquals(0f,color.green,2f/255)
            assertEquals(0f,color.blue,2f/255);assertEquals(1f,color.alpha,2f/255)
            assertNull(model.state.value.error)
            // Off the stroke the transparent canvas samples transparent.
            val empty=checkNotNull(kotlinx.coroutines.runBlocking {model.sampleColor(4f,4f)})
            assertEquals(0f,empty.alpha,2f/255)
            // A plain sample is a read: same revision, still saved, nothing dirty.
            val after=model.state.value
            assertEquals(painted.identity,after.identity)
            assertEquals(painted.saved,after.saved)
            assertFalse(after.dirty)
            assertFalse(after.busy)
        } finally {model.library();model.submit{}.get();model.shutdown();root.deleteRecursively()}
    }

    @Test fun sampleWhileArmedDeliversTheColourAndDisarms() {
        val app=ApplicationProvider.getApplicationContext<Application>()
        val root=File(app.filesDir,"images-pick-test-${UUID.randomUUID()}")
        val model=ImagesModel(app,root)
        fun flush() {model.submit{}.get();assertNull(model.state.value.error)}
        try {
            model.submit{}.get();model.create("Pick",16,16);flush()
            model.run("edit.fill",org.json.JSONObject().put("color","#00ff00"));flush()
            val identity=model.state.value.identity
            var picked:androidx.compose.ui.graphics.Color?=null
            model.sampling=ImagesSampling("text") {picked=it}
            kotlinx.coroutines.runBlocking {model.pickSample(4f,4f)}
            assertNull(model.sampling)
            assertEquals(1f,checkNotNull(picked).green,2f/255);assertEquals(0f,picked!!.red,2f/255)
            assertEquals(identity,model.state.value.identity);assertFalse(model.state.value.dirty)
        } finally {model.library();model.submit{}.get();model.shutdown();root.deleteRecursively()}
    }

    /** iOS twin: ImagesTests.testEllipseAndSubtractReachEngine. */
    @Test fun ellipseAndSubtractReachEngine() {
        val app=ApplicationProvider.getApplicationContext<Application>()
        val root=File(app.filesDir,"images-marquee-test-${UUID.randomUUID()}")
        val model=ImagesModel(app,root)
        fun flush() {model.submit{}.get();assertNull(model.state.value.error)}
        fun bounds()=checkNotNull(model.state.value.document?.optJSONArray("selectionBounds")).let {a->(0 until a.length()).map {a.getDouble(it)}}
        try {
            model.submit{}.get();model.create("Marquee",64,64);flush()
            model.selectEllipse=true;model.selectMode="replace"
            model.select(8f to 8f,56f to 56f);flush()
            val outline=checkNotNull(model.state.value.document?.optJSONArray("selectionOutline"))
            assertTrue((0 until outline.length()).sumOf {outline.getJSONArray(it).length()/2}>8)
            val before=bounds()
            model.selectEllipse=false;model.selectMode="subtract"
            model.select(32f to 0f,64f to 64f);flush()
            val after=bounds()
            assertTrue("$after vs $before",after[2]<before[2])
            assertEquals(before[0],after[0],0.0)
        } finally {model.library();model.submit{}.get();model.shutdown();root.deleteRecursively()}
    }

    /** A floating piece up: the engine drops it first (a revisioned edit), so the sample publishes and saves the new revision. */
    @Test fun sampleWithAFloatingPieceTakesTheEditAndSaves() {
        val app=ApplicationProvider.getApplicationContext<Application>()
        val root=File(app.filesDir,"images-float-sample-test-${UUID.randomUUID()}")
        val model=ImagesModel(app,root)
        fun flush() {model.submit{}.get();assertNull(model.state.value.error)}
        try {
            model.submit{}.get();model.create("Float",32,32);flush()
            model.run("edit.fill",org.json.JSONObject().put("color","#ff0000"));flush()
            model.select(4f to 4f,12f to 12f);flush()
            model.run("select.float",org.json.JSONObject().put("dx",5).put("dy",0));flush()
            val before=checkNotNull(model.state.value.identity)
            assertFalse(model.state.value.dirty)
            val color=kotlinx.coroutines.runBlocking {model.sampleColor(10f,6f)}
            assertNotNull(color)
            assertNull(model.state.value.error)
            val after=model.state.value
            assertEquals(before.revision+1,checkNotNull(after.identity).revision)
            assertEquals(before.session,after.identity!!.session)
            // Published and saved like any edit: the receipt is for the new revision.
            assertEquals(after.identity,after.saved?.identity)
            assertFalse(after.dirty);assertFalse(after.busy)
            // With nothing floating the next sample is a read again.
            kotlinx.coroutines.runBlocking {model.sampleColor(1f,1f)}
            assertEquals(after.identity,model.state.value.identity)
        } finally {model.library();model.submit{}.get();model.shutdown();root.deleteRecursively()}
    }

    /**
     * Two filled layers on a transparent 64×64 canvas: A at (4,4)–(20,20) and B (top-most, active) at (40,40)–(56,56).
     * iOS twin: ImagesTests.twoLayerModel.
     */
    private fun twoLayers(model:ImagesModel,title:String):Pair<Long,Long> {
        fun flush() {model.submit{}.get();assertNull(model.state.value.error)}
        model.submit{}.get();model.create(title,64,64);flush()
        val a=checkNotNull(model.state.value.document).getLong("activeLayer")
        model.run("select.rect",org.json.JSONObject().put("x",4).put("y",4).put("width",16).put("height",16));flush()
        model.run("edit.fill",org.json.JSONObject().put("color","#ff0000"));flush()
        model.run("layer.new.layer");flush()
        model.run("select.rect",org.json.JSONObject().put("x",40).put("y",40).put("width",16).put("height",16));flush()
        model.run("edit.fill",org.json.JSONObject().put("color","#0000ff"));flush()
        model.run("select.deselect");flush()
        val b=checkNotNull(model.state.value.document).getLong("activeLayer")
        assertNotEquals(a,b)
        return a to b
    }
    private fun bounds(model:ImagesModel,layer:Long)=model.state.value.layerBounds().first {it.id==layer}.rect
    private fun history(model:ImagesModel)=model.state.value.document?.optJSONArray("history")?.length()?:0
    private fun pick(model:ImagesModel,x:Double,y:Double):Boolean {
        val result=java.util.concurrent.CompletableFuture<Boolean>()
        model.pick(x,y) {result.complete(it)}
        return result.get(10,java.util.concurrent.TimeUnit.SECONDS)
    }

    /** Move's Auto-Select (iOS twin: testPickSelectsTopmostLayerAndIgnoresEmptyArea): a tap picks the top-most layer with pixels there. */
    @Test fun pickSelectsTopmostLayerAndIgnoresEmptyArea() {
        val app=ApplicationProvider.getApplicationContext<Application>()
        val root=File(app.filesDir,"images-pick-layer-test-${UUID.randomUUID()}")
        val model=ImagesModel(app,root)
        try {
            val (a,b)=twoLayers(model,"Pick")
            model.inspector(ImagesTools.Inspector.MOVE)
            assertTrue(pick(model,10.0,10.0))
            assertEquals(a,model.state.value.document?.getLong("activeLayer"))
            assertTrue(pick(model,48.0,48.0))
            assertEquals(b,model.state.value.document?.getLong("activeLayer"))
            // Asking which layer is under the finger is a read: a tap on nothing, or on the selected layer, leaves the
            // image saved and its revision as it was.
            val identity=model.state.value.identity
            assertFalse(model.state.value.dirty)
            assertFalse(pick(model,30.0,4.0))
            assertEquals("A tap on nothing keeps the layer",b,model.state.value.document?.getLong("activeLayer"))
            assertTrue(pick(model,48.0,48.0))
            assertEquals(identity,model.state.value.identity)
            assertFalse(model.state.value.dirty)
            assertNull(model.state.value.error)
            model.library();model.submit{}.get()
            // A locked Background under the finger is never picked: the empty layer above stays the one selected.
            model.create("Locked",32,32,background = "white");model.submit{}.get()
            val background=model.state.value.layerBounds().first()
            assertTrue(background.background);assertFalse(background.pickable)
            model.run("layer.new.layer");model.submit{}.get()
            val top=model.state.value.document?.getLong("activeLayer")
            assertFalse(pick(model,16.0,16.0))
            assertEquals(top,model.state.value.document?.getLong("activeLayer"))
        } finally {model.library();model.submit{}.get();model.shutdown();root.deleteRecursively()}
    }

    /** iOS twin: testTranslateCommitsOnReleaseAsOneUndoStep (+ testBackgroundMovesAsOneStep). */
    @Test fun translateCommitsOnReleaseAsOneUndoStep() {
        val app=ApplicationProvider.getApplicationContext<Application>()
        val root=File(app.filesDir,"images-translate-test-${UUID.randomUUID()}")
        val model=ImagesModel(app,root)
        fun flush() {model.submit{}.get();assertNull(model.state.value.error)}
        try {
            val (_,b)=twoLayers(model,"Translate")
            model.inspector(ImagesTools.Inspector.MOVE)
            val target=checkNotNull(model.state.value.transformTarget())
            assertEquals(b,target.layer)
            val before=bounds(model,b);val steps=history(model)
            model.finishMove(target,target.rect.offset(10.0,0.0),0.0,model.state.value.identity);flush()
            assertNull("A move never waits for ✓",model.state.value.pending)
            assertEquals(steps+1,history(model))
            val after=bounds(model,b)
            assertEquals(before.x+10,after.x,0.5);assertEquals(before.maxX+10,after.maxX,0.5);assertEquals(before.y,after.y,0.5)
            assertFalse(model.state.value.dirty)
            // A fractional drag lands on whole pixels: the content keeps its exact size (no resampling).
            val moved=checkNotNull(model.state.value.transformTarget())
            model.finishMove(moved,moved.rect.offset(3.4,-2.6),0.0,model.state.value.identity);flush()
            val whole=bounds(model,b)
            assertEquals(after.x+3,whole.x,0.0);assertEquals(after.y-3,whole.y,0.0)
            assertEquals(after.w,whole.w,0.0);assertEquals(after.h,whole.h,0.0)
            model.library();model.submit{}.get()
            // A fresh photo's Background (position-locked) still moves, as one step.
            model.create("Background move",32,24,background = "white");flush()
            model.inspector(ImagesTools.Inspector.MOVE)
            assertFalse(model.state.value.moveLocked());assertTrue(model.state.value.moveHandlesShown())
            val ground=checkNotNull(model.state.value.transformTarget());val count=history(model)
            model.finishMove(ground,ground.rect.offset(6.0,0.0),0.0,model.state.value.identity);flush()
            assertNull(model.state.value.pending);assertEquals(count+1,history(model))
        } finally {model.library();model.submit{}.get();model.shutdown();root.deleteRecursively()}
    }

    /**
     * iOS twin: testPendingTransformCommitsOrCancelsOnEveryExit. Scaling a raster layer opens a pending transform (a staged
     * preview, no history) that ✓ commits once and ✕, Undo or an agent edit cancel; Save, Share, Done and leaving Move commit it.
     */
    @Test fun pendingTransformCommitsOrCancelsOnEveryExit() {
        val app=ApplicationProvider.getApplicationContext<Application>()
        val root=File(app.filesDir,"images-pending-test-${UUID.randomUUID()}")
        val model=ImagesModel(app,root)
        fun flush() {model.submit{}.get();assertNull(model.state.value.error)}
        try {
            val (_,b)=twoLayers(model,"Pending")
            model.inspector(ImagesTools.Inspector.MOVE)
            val target=checkNotNull(model.state.value.transformTarget())
            val pixels=checkNotNull(model.state.value.preview);val steps=history(model);val identity=model.state.value.identity
            val bigger=ImagesRect(target.rect.x,target.rect.y,target.rect.w*2,target.rect.h*2)
            model.finishMove(target,bigger,0.0,identity);flush()
            assertNotNull(model.state.value.pending)
            assertEquals("A pending transform is not an edit",identity,model.state.value.identity)
            assertEquals(steps,history(model))
            // The staged render shows it (from the original pixels) without touching the document.
            val deadline=System.nanoTime()+5_000_000_000L
            while(model.staged.image.value==null&&System.nanoTime()<deadline)Thread.sleep(10)
            assertFalse(checkNotNull(model.staged.image.value).sameAs(pixels))
            // ✕
            model.cancelPending()
            assertNull(model.state.value.pending)
            assertNull(model.staged.image.value)
            assertTrue(pixels.sameAs(model.state.value.preview))
            // ✓: exactly one new step.
            model.finishMove(target,bigger,0.0,identity);flush()
            model.commitPending();flush()
            assertNull(model.state.value.pending)
            assertEquals(steps+1,history(model))
            val scaled=bounds(model,b)
            // 16 px doubled; bicubic resampling may spread a pixel of edge on each side.
            assertEquals(32.0,scaled.w,2.5)
            // Undo cancels the pending transform and adds nothing.
            val next=checkNotNull(model.state.value.transformTarget());val committed=history(model)
            val inset=ImagesRect(next.rect.x+4,next.rect.y+4,next.rect.w-8,next.rect.h-8)
            model.finishMove(next,inset,0.0,model.state.value.identity);flush()
            assertNotNull(model.state.value.pending)
            model.apply("""{"op":"undo"}""");flush()
            assertNull(model.state.value.pending)
            assertEquals(committed,history(model))
            // Saving (as Share, Done and going to the background do) commits it first.
            val outset=ImagesRect(next.rect.x-2,next.rect.y-2,next.rect.w+4,next.rect.h+4)
            model.finishMove(next,outset,0.0,model.state.value.identity);flush()
            assertNotNull(model.state.value.pending)
            model.save();flush()
            assertNull(model.state.value.pending)
            assertEquals(committed+1,history(model))
            assertFalse(model.state.value.dirty)
            // Leaving Move commits it.
            var target2=checkNotNull(model.state.value.transformTarget())
            model.finishMove(target2,target2.rect,15.0,model.state.value.identity);flush()
            assertNotNull(model.state.value.pending)
            model.inspector(ImagesTools.Inspector.LAYERS);flush()
            assertNull(model.state.value.pending)
            assertEquals(committed+2,history(model))
            // Another edit (here a flip from the context bar's menu) lands on the committed pixels: one step each.
            model.inspector(ImagesTools.Inspector.MOVE)
            target2=checkNotNull(model.state.value.transformTarget())
            model.finishMove(target2,target2.rect,10.0,model.state.value.identity);flush()
            model.transformLayer(ImagesMoveAction.FLIP_HORIZONTAL);flush()
            assertNull(model.state.value.pending)
            assertEquals(committed+4,history(model))
            // An agent edit arriving cancels it.
            target2=checkNotNull(model.state.value.transformTarget())
            model.finishMove(target2,target2.rect,15.0,model.state.value.identity);flush()
            assertNotNull(model.state.value.pending)
            val live=checkNotNull(model.state.value.identity)
            model.submit {model.editForAgent(live.project,live.revision,"""[{"id":"image.adjustments.invert"}]""",model.versionForAgent(live.project))}.get()
            assertNull(model.state.value.pending)
            assertNotEquals(live,model.state.value.identity)
            // Done (back to the library) commits an open one before closing.
            target2=checkNotNull(model.state.value.transformTarget())
            model.finishMove(target2,target2.rect,20.0,model.state.value.identity);flush()
            val project=checkNotNull(model.state.value.project);val layer=checkNotNull(target2.layer);val unrotated=bounds(model,layer)
            model.library();model.submit{}.get()
            assertNull(model.state.value.project)
            model.open(project);flush()
            // The layer was turned before (10°, 15°), so 20° more changes its bounds either way.
            assertNotEquals("The saved file holds the rotation",unrotated,bounds(model,layer))
        } finally {model.library();model.submit{}.get();model.shutdown();root.deleteRecursively()}
    }

    /**
     * Position & size filled its fields from the open transform's box; once that transform is committed (here as going to
     * the background does) or dropped, its Apply would turn the already-turned pixels again: refused as stale, no step.
     */
    @Test fun positionApplyIsRefusedAfterThePendingTransformChanged() {
        val app=ApplicationProvider.getApplicationContext<Application>()
        val root=File(app.filesDir,"images-position-test-${UUID.randomUUID()}")
        val model=ImagesModel(app,root)
        fun flush() {model.submit{}.get();assertNull(model.state.value.error)}
        try {
            twoLayers(model,"Position")
            model.inspector(ImagesTools.Inspector.MOVE)
            val target=checkNotNull(model.state.value.transformTarget())
            model.finishMove(target,target.rect,15.0,model.state.value.identity);flush()
            val open=checkNotNull(model.state.value.pending)
            // The dialog opens on this identity with the transform open.
            val opened=model.state.value.identity
            model.commitPending();flush()
            val steps=history(model);val identity=model.state.value.identity
            model.applyPosition(open.rect,open.angle,target.key,opened,pendingOpen = true);model.submit{}.get()
            assertNotNull(model.state.value.error)
            assertEquals(steps,history(model));assertEquals(identity,model.state.value.identity)
            model.error(null)
            // Opened on the image as it is now, Apply moves the box exactly, as one step.
            val now=checkNotNull(model.state.value.transformTarget())
            model.applyPosition(now.rect.offset(3.0,0.0),0.0,now.key,model.state.value.identity,pendingOpen = false);flush()
            assertEquals(steps+1,history(model))
        } finally {model.library();model.submit{}.get();model.shutdown();root.deleteRecursively()}
    }

    /** Rotation or a fold recreates the Activity (it stops on the way): the transform stays open; a real stop commits it. */
    @Test fun recreationKeepsThePendingTransformAndStoppingCommitsIt() {
        var model: ImagesModel? = null
        ActivityScenario.launch(ImagesActivity::class.java).use { scenario ->
            scenario.onActivity { model = ImagesModel.get(it.application) }
            val m = checkNotNull(model)
            fun idle() {
                m.submit {}.get()
                val deadline = System.currentTimeMillis() + 30000
                while (m.state.value.busy && System.currentTimeMillis() < deadline) Thread.sleep(25)
                assertFalse("worker timed out", m.state.value.busy)
                assertNull(m.state.value.error)
            }
            idle()
            if (m.state.value.project != null) { m.library(); idle() }
            m.create("Recreate", 64, 64); idle()
            val project = checkNotNull(m.state.value.project)
            try {
                m.run("select.rect", org.json.JSONObject().put("x", 8).put("y", 8).put("width", 16).put("height", 16)); idle()
                m.run("edit.fill", org.json.JSONObject().put("color", "#ff0000")); idle()
                m.run("select.deselect"); idle()
                scenario.onActivity { m.inspector(ImagesTools.Inspector.MOVE) }
                val target = checkNotNull(m.state.value.transformTarget())
                m.finishMove(target, target.rect, 15.0, m.state.value.identity); idle()
                assertNotNull(m.state.value.pending)
                val steps = history(m)
                scenario.recreate(); idle()
                assertNotNull("A configuration change keeps the transform open", m.state.value.pending)
                assertEquals(steps, history(m))
                scenario.moveToState(androidx.lifecycle.Lifecycle.State.CREATED); idle()
                assertNull("Going to the background commits it", m.state.value.pending)
                assertEquals(steps + 1, history(m))
                scenario.moveToState(androidx.lifecycle.Lifecycle.State.RESUMED)
            } finally {
                m.library(); idle()
                m.delete(project); idle()
            }
        }
    }

    /**
     * iOS twin: testCropAppliesAspectAndStraighten. The draft opens on the whole canvas; 1:1 on 400×300 frames 300×300 and ✓
     * is one undo step; a 10° straighten shrinks the frame inside the rotated canvas and is one step too. Undo or leaving
     * the tool drops an unapplied draft.
     */
    @Test fun cropAppliesAspectAndStraighten() {
        val app=ApplicationProvider.getApplicationContext<Application>()
        val root=File(app.filesDir,"images-crop-test-${UUID.randomUUID()}")
        val model=ImagesModel(app,root)
        fun flush() {model.submit{}.get();assertNull(model.state.value.error)}
        fun state()=model.state.value
        try {
            model.submit{}.get();model.create("Crop",400,300);flush()
            model.inspector(ImagesTools.Inspector.CROP)
            assertEquals(ImagesRect(0.0,0.0,400.0,300.0),state().crop?.rect)
            assertFalse("The full canvas at 0° is nothing to apply",state().cropCanApply())
            model.setCropAspect("1x1")
            assertEquals(300.0,state().crop!!.rect.w,0.0);assertEquals(300.0,state().crop!!.rect.h,0.0)
            assertTrue(state().cropCanApply())
            val steps=history(model)
            model.applyCrop(state().identity);flush()
            assertEquals(300,state().snapshot!!.bitmap.width);assertEquals(300,state().snapshot!!.bitmap.height)
            assertEquals(steps+1,history(model))
            assertEquals("A fresh draft frames the new canvas",ImagesRect(0.0,0.0,300.0,300.0),state().crop?.rect)
            // Undo brings the 400×300 canvas back.
            model.apply("""{"op":"undo"}""");flush()
            assertEquals(400,state().snapshot!!.bitmap.width)
            // Straighten 10°: the frame shrinks to fit inside the rotated canvas, and applying it is one step.
            model.inspector(ImagesTools.Inspector.NONE);model.inspector(ImagesTools.Inspector.CROP)
            model.setCropAngle(10.0)
            val draft=checkNotNull(state().crop)
            assertEquals(10.0,draft.angle,0.0)
            assertTrue(draft.rect.w<400&&draft.rect.h<300)
            val before=history(model)
            model.applyCrop(state().identity);flush()
            assertEquals(before+1,history(model))
            val bitmap=state().snapshot!!.bitmap
            assertTrue(bitmap.width*bitmap.height<400*300)
            // The frame stays a pixel inside the canvas edge, so the size is within a few pixels of the draft's.
            assertEquals(Math.round(draft.rect.w).toDouble(),bitmap.width.toDouble(),4.0)
            // An unapplied draft is dropped by Undo (which then steps back no further) and by leaving the tool.
            model.setCropAspect("1x1")
            val count=history(model)
            model.apply("""{"op":"undo"}""");flush()
            assertEquals(count,history(model))
            assertFalse(state().cropCanApply())
            model.setCropAspect("1x1")
            model.inspector(ImagesTools.Inspector.PAINT)
            assertNull(state().crop)
            assertEquals(count,history(model))
        } finally {model.library();model.submit{}.get();model.shutdown();root.deleteRecursively()}
    }

    /**
     * An off-centre frame straightened and applied keeps every corner inside the canvas after the engine rounds it: the cropped
     * image has no transparent band (every pixel opaque).
     */
    @Test fun offCentreStraightenedCropHasNoTransparentBand() {
        val app=ApplicationProvider.getApplicationContext<Application>()
        val root=File(app.filesDir,"images-crop-band-test-${UUID.randomUUID()}")
        val model=ImagesModel(app,root)
        fun flush() {model.submit{}.get();assertNull(model.state.value.error)}
        fun state()=model.state.value
        try {
            model.submit{}.get();model.create("Band",400,300);flush()
            model.run("select.all");flush()
            model.run("edit.fill",org.json.JSONObject().put("color","#3366cc"));flush()
            model.run("select.deselect");flush()
            for ((rect,angle) in listOf(ImagesRect(230.0,150.0,170.0,150.0) to 15.0, ImagesRect(0.0,0.0,171.0,131.0) to -21.7,
                ImagesRect(120.0,100.0,201.0,99.0) to 7.3, ImagesRect(0.0,0.0,400.0,300.0) to 44.0)) {
                model.inspector(ImagesTools.Inspector.NONE);model.inspector(ImagesTools.Inspector.CROP)
                model.setCropRect(rect);model.setCropAngle(angle)
                assertTrue("angle $angle",state().cropCanApply())
                model.applyCrop(state().identity);flush()
                val bitmap=checkNotNull(state().snapshot).bitmap
                val pixels=IntArray(bitmap.width*bitmap.height).also {bitmap.getPixels(it,0,bitmap.width,0,0,bitmap.width,bitmap.height)}
                val clear=pixels.count {(it ushr 24)!=255}
                val where=pixels.indices.filter {(pixels[it] ushr 24)!=255}.take(6).map {"(${it%bitmap.width},${it/bitmap.width}) a=${pixels[it] ushr 24}"}
                assertEquals("angle $angle: ${bitmap.width}x${bitmap.height} has $clear non-opaque pixels $where frame ${state().crop}",0,clear)
                model.apply("""{"op":"undo"}""");flush()
                assertEquals(400,state().snapshot!!.bitmap.width)
            }
        } finally {model.library();model.submit{}.get();model.shutdown();root.deleteRecursively()}
    }

    /**
     * A pinch that starts on the frame: its first finger drags the frame, the second cancels the drag, and the frame goes back
     * to what it was (restoreCrop with the draft captured at the drag's start). A drag that ends because the image changed
     * under it restores nothing: the new revision already reset the frame.
     */
    @Test fun aCancelledCropDragPutsTheFrameBackButAStaleOneDoesNot() {
        val app=ApplicationProvider.getApplicationContext<Application>()
        val root=File(app.filesDir,"images-crop-cancel-test-${UUID.randomUUID()}")
        val model=ImagesModel(app,root)
        fun flush() {model.submit{}.get();assertNull(model.state.value.error)}
        fun state()=model.state.value
        try {
            model.submit{}.get();model.create("Cancel",400,300);flush()
            model.inspector(ImagesTools.Inspector.CROP)
            model.setCropAspect("4x3");model.setCropRect(ImagesRect(40.0,30.0,200.0,150.0));model.setCropAngle(10.0)
            val began=checkNotNull(state().crop);val identity=state().identity
            // The first finger moves the frame...
            model.setCropRect(began.rect.offset(30.0,20.0),slide=true)
            assertNotEquals(began.rect,state().crop!!.rect)
            // ...then a second lands: back to where the drag found it, base and angle included.
            model.restoreCrop(began,identity)
            assertEquals(began,state().crop)
            // A drag whose image changed under it is not restored over the reset frame.
            model.run("select.all");flush()
            val fresh=checkNotNull(state().crop)
            assertEquals(ImagesRect(0.0,0.0,400.0,300.0),fresh.rect)
            model.restoreCrop(began,identity)
            assertEquals(fresh,state().crop)
        } finally {model.library();model.submit{}.get();model.shutdown();root.deleteRecursively()}
    }

    private fun layerOrder(model:ImagesModel,vararg ids:Long):List<Long> {
        fun flattened(array:org.json.JSONArray?):List<Long> = buildList {
            if(array!=null)for(i in 0 until array.length()) {val l=array.getJSONObject(i);add(l.getLong("id"));addAll(flattened(l.optJSONArray("children")))}
        }
        return flattened(model.state.value.document?.optJSONArray("layers")).filter {it in ids}
    }
    private fun prepareMenu(model:ImagesModel,x:Double?,y:Double?):Boolean {
        val result=java.util.concurrent.CompletableFuture<Boolean>()
        model.prepareMenu(x,y) {result.complete(it)}
        return result.get(10,java.util.concurrent.TimeUnit.SECONDS)
    }

    /** iOS twin: testArrangeAndDuplicateFromMenuActions. A press in Move picks first; each menu item is one undo step. */
    @Test fun arrangeAndDuplicateFromMenuActions() {
        val app=ApplicationProvider.getApplicationContext<Application>()
        val root=File(app.filesDir,"images-menu-test-${UUID.randomUUID()}")
        val model=ImagesModel(app,root)
        fun flush() {model.submit{}.get();assertNull(model.state.value.error)}
        try {
            val (a,b)=twoLayers(model,"Menu")
            val start=layerOrder(model,a,b)
            model.inspector(ImagesTools.Inspector.MOVE)
            assertTrue(prepareMenu(model,10.0,10.0))
            assertEquals("A press in Move with Auto-Select picks the layer under it",a,model.state.value.document?.getLong("activeLayer"))
            var steps=history(model)
            assertTrue(ImagesMenu.enabled(model.state.value,ImagesMenuAction.BRING_TO_FRONT))
            model.menuAction(ImagesMenuAction.BRING_TO_FRONT);flush()
            assertEquals("A is now above B",start.reversed(),layerOrder(model,a,b))
            assertEquals(steps+1,history(model));steps++
            fun count()=model.state.value.layerBounds().size
            val layers=count()
            model.menuAction(ImagesMenuAction.DUPLICATE);flush()
            assertEquals(layers+1,count())
            assertEquals(steps+1,history(model))
            assertFalse("Edit Contents is for Smart Objects",ImagesMenuAction.EDIT_CONTENTS in ImagesMenu.items(model.state.value))
            // Copy stays enabled (the engine gates only Cut by pixels); Delete has another layer to leave.
            assertTrue(ImagesMenu.enabled(model.state.value,ImagesMenuAction.COPY))
            assertTrue(ImagesMenu.enabled(model.state.value,ImagesMenuAction.DELETE))
            // Opening the menu (and dismissing it) with nothing pending adds nothing.
            val identity=model.state.value.identity;val before=history(model)
            assertTrue(prepareMenu(model,null,null))
            assertEquals(identity,model.state.value.identity);assertEquals(before,history(model))
            // A press that went stale before it ran touches nothing.
            val stale=java.util.concurrent.CompletableFuture<Boolean>()
            model.prepareMenu(10.0,10.0,live={false}) {stale.complete(it)}
            assertFalse(stale.get(10,java.util.concurrent.TimeUnit.SECONDS))
            model.library();model.submit{}.get()
            // The last layer can't be deleted.
            model.create("One",16,16);flush()
            assertTrue(prepareMenu(model,null,null))
            assertFalse(ImagesMenu.enabled(model.state.value,ImagesMenuAction.DELETE))
        } finally {model.library();model.submit{}.get();model.shutdown();root.deleteRecursively()}
    }

    /**
     * iOS twin: testMenuPressInsidePendingFrameKeepsItUntilAnItemRuns. A press inside an open free transform's frame neither
     * commits nor picks; the item that runs commits it first (two steps). A press outside commits it, like a tap.
     */
    @Test fun menuPressInsidePendingFrameKeepsItUntilAnItemRuns() {
        val app=ApplicationProvider.getApplicationContext<Application>()
        val root=File(app.filesDir,"images-menu-pending-test-${UUID.randomUUID()}")
        val model=ImagesModel(app,root)
        fun flush() {model.submit{}.get();assertNull(model.state.value.error)}
        try {
            val (_,b)=twoLayers(model,"Menu pending")
            model.inspector(ImagesTools.Inspector.MOVE)
            val target=checkNotNull(model.state.value.transformTarget())
            val bigger=ImagesRect(target.rect.x-4,target.rect.y-4,target.rect.w+8,target.rect.h+8)
            model.finishMove(target,bigger,20.0,model.state.value.identity);flush()
            assertNotNull(model.state.value.pending)
            val steps=history(model);val identity=model.state.value.identity
            assertTrue(prepareMenu(model,bigger.midX,bigger.midY))
            assertNotNull("A press inside the frame keeps the transform open",model.state.value.pending)
            assertEquals(identity,model.state.value.identity)
            assertEquals(steps,history(model))
            assertEquals(b,model.state.value.document?.getLong("activeLayer"))
            model.menuAction(ImagesMenuAction.DUPLICATE);flush()
            assertNull(model.state.value.pending)
            assertEquals("The transform, then the duplicate",steps+2,history(model))
            // Outside: committed (and Auto-Select picks the layer there).
            val next=checkNotNull(model.state.value.transformTarget())
            model.finishMove(next,ImagesRect(next.rect.x-2,next.rect.y-2,next.rect.w+4,next.rect.h+4),0.0,model.state.value.identity);flush()
            assertNotNull(model.state.value.pending)
            val before=history(model)
            assertTrue(prepareMenu(model,1.0,1.0))
            assertNull(model.state.value.pending)
            assertEquals(before+1,history(model))
            // A press that waited past its deadline behind a long worker job (an agent batch, a heavy filter) is dropped:
            // no commit, no pick, no menu.
            val again=checkNotNull(model.state.value.transformTarget())
            model.finishMove(again,ImagesRect(again.rect.x-2,again.rect.y-2,again.rect.w+4,again.rect.h+4),0.0,model.state.value.identity);flush()
            assertNotNull(model.state.value.pending)
            val active=model.state.value.document?.getLong("activeLayer");val held=history(model);val heldIdentity=model.state.value.identity
            var clock=0L
            val presses=ImagesMenuPresses(clock={clock},timeoutMillis=100)
            val press=presses.press()
            model.submit {Thread.sleep(300);clock=500}
            val late=java.util.concurrent.CompletableFuture<Boolean>()
            model.prepareMenu(1.0,1.0,live={press.live}) {late.complete(it)}
            assertFalse(late.get(10,java.util.concurrent.TimeUnit.SECONDS))
            assertNotNull("The late press commits nothing",model.state.value.pending)
            assertEquals(heldIdentity,model.state.value.identity);assertEquals(held,history(model))
            assertEquals("...and picks nothing",active,model.state.value.document?.getLong("activeLayer"))
        } finally {model.library();model.submit{}.get();model.shutdown();root.deleteRecursively()}
    }

    /** iOS twin: testLivePreviewDoesNotTouchHistoryUntilApply. A form's preview is a staged render; Apply is one step, Cancel none. */
    @Test fun livePreviewDoesNotTouchHistoryUntilApply() {
        val app=ApplicationProvider.getApplicationContext<Application>()
        val root=File(app.filesDir,"images-preview-test-${UUID.randomUUID()}")
        val model=ImagesModel(app,root)
        fun flush() {model.submit{}.get();assertNull(model.state.value.error)}
        fun staged():Boolean {
            val deadline=System.nanoTime()+5_000_000_000L
            while(model.staged.image.value==null&&System.nanoTime()<deadline)Thread.sleep(10)
            return model.staged.image.value!=null
        }
        try {
            twoLayers(model,"Preview")
            val identity=model.state.value.identity;val steps=history(model);val pixels=checkNotNull(model.state.value.preview)
            model.previewCommand("image.adjustments.invert",org.json.JSONObject())
            assertTrue("The staged preview renders",staged())
            assertFalse(checkNotNull(model.staged.image.value).sameAs(pixels))
            assertEquals(identity,model.state.value.identity)
            assertEquals(steps,history(model))
            assertFalse(model.state.value.dirty)
            assertTrue(pixels.sameAs(model.state.value.preview))
            // Cancel: back to the live pixels, nothing recorded.
            model.cancelCommandPreview()
            assertNull(model.staged.image.value)
            assertEquals(steps,history(model))
            // Apply: one step, and the staged frame gives way to the committed image.
            model.previewCommand("image.adjustments.invert",org.json.JSONObject())
            assertTrue(staged())
            // Apply keeps the staged frame up until its revision lands (no flash of the original), then it gives way.
            val gate=java.util.concurrent.CountDownLatch(1)
            model.submit {gate.await(10,java.util.concurrent.TimeUnit.SECONDS)}
            model.run("image.adjustments.invert",org.json.JSONObject(),draft=identity)
            Thread.sleep(200)
            assertNotNull("Still the preview while Apply waits",model.staged.image.value)
            assertEquals(identity,model.state.value.identity)
            gate.countDown();flush()
            assertNull(model.staged.image.value)
            assertEquals(steps+1,history(model))
            // A pending Move transform owns the staged frame: a form preview is refused meanwhile.
            model.inspector(ImagesTools.Inspector.MOVE)
            val target=checkNotNull(model.state.value.transformTarget())
            model.finishMove(target,target.rect,15.0,model.state.value.identity);flush()
            assertNotNull(model.state.value.pending)
            assertTrue(staged());val moving=model.staged.image.value
            model.previewCommand("image.adjustments.invert",org.json.JSONObject())
            model.cancelCommandPreview()
            Thread.sleep(300)
            assertSame("The form never replaces or clears Move's frame",moving,model.staged.image.value)
            model.cancelPending()
            // A command that resizes the canvas has no live preview (its frame would be drawn in the live one).
            model.previewCommand("image.imageSize",org.json.JSONObject().put("width",32).put("height",32))
            Thread.sleep(300)
            assertNull(model.staged.image.value)
        } finally {model.library();model.submit{}.get();model.shutdown();root.deleteRecursively()}
    }
    /**
     * Every group heading the Effects, All adjustments and More lists show for the engine's registry has its own category
     * icon in src/shared/images/ui/command-icons.json (iOS twin: ImagesChromeTests.testCommandIconsCoverEveryCatalogGroup).
     */
    @Test fun commandIconsCoverEveryCatalogGroupOfTheEngine() {
        val app=ApplicationProvider.getApplicationContext<Application>()
        val root=File(app.filesDir,"images-icons-test-${UUID.randomUUID()}")
        val model=ImagesModel(app,root)
        try {
            model.submit{}.get();model.create("Icons",8,8);model.submit{}.get()
            val commands=model.state.value.commands
            val catalog=com.usesenko.app.images.ui.ImagesCommandCatalogRules
            val missing=sortedSetOf<String>();var shown=0
            for(prefix in listOf("filter.","image.adjustments.","")) {
                for(group in catalog.groups(commands.filter{it.getString("id").startsWith(prefix)&&catalog.listable(it)},prefix)) {
                    shown++
                    // Commands outside the menus (an empty path) show under no heading; they take their family's icon.
                    val menu=catalog.menu(group.items.first()).takeIf{it.isNotEmpty()}?:continue
                    val key=com.usesenko.app.images.ui.ImagesCommandIcons.key(menu)
                    if(key !in com.usesenko.app.images.ui.ImagesCommandIcons.categories) missing+=key
                }
            }
            assertTrue("groups shown: $shown",shown>10)
            assertEquals("Catalog groups with no category icon",emptyList<String>(),missing.toList())
        } finally { model.library();model.submit{}.get();model.shutdown();root.deleteRecursively() }
    }
}
