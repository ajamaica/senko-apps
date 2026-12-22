package com.usesenko.app.videos.ask

import com.usesenko.app.decks.ask.SlidesAsk
import com.usesenko.app.decks.office.SlidesSharedCases
import com.usesenko.app.videos.VideoPreviewTarget
import com.usesenko.app.videos.VideoTitleTarget
import org.json.JSONArray
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * Ask Senko in Videos, the pure parts (plan 2026-10-21 V5 Task 3): the shared prompt texts word for word, the scope, the
 * first message, the outline and the command list against src/shared/videos/ask-cases.json, the refused ids and the edit
 * batch's parsing. iOS twin: SenkoTests/Videos/VideosAskTests.swift.
 */
class VideosAskTest {
    private fun prompts() = SlidesSharedCases.read("shared/videos/agent-prompts.json")
    private fun cases() = SlidesSharedCases.read("shared/videos/ask-cases.json")
    private fun keys(o: JSONObject) = o.keys().asSequence().filter { !it.startsWith("_") }.toSet()
    private fun strings(a: JSONArray) = List(a.length()) { a.getString(it) }
    private fun objects(a: JSONArray) = List(a.length()) { a.getJSONObject(it) }

    // Prompts

    @Test fun promptsMatchSharedJson() {
        val f = prompts()
        assertEquals(setOf("askSystemPrompt", "askTool", "askFirstMessage", "askOutline", "intrinsicEffects", "notes", "refusals"), keys(f))
        assertEquals(f.getString("askSystemPrompt"), VideosAsk.SYSTEM_PROMPT)
        val spec = f.getJSONObject("askTool")
        val tool = VideosAsk.TOOL
        assertEquals(spec.getString("name"), VideosAsk.TOOL_NAME)
        assertEquals(spec.getString("name"), tool.name)
        assertEquals(spec.getString("description"), tool.description)
        val params = objects(spec.getJSONArray("parameters"))
        assertEquals("the parameters, in order", params.map { it.getString("name") }, tool.parameters.keys.toList())
        assertEquals("the property ordering", params.map { it.getString("name") }, tool.propertyOrdering)
        for (p in params) {
            val mine = tool.parameters.getValue(p.getString("name"))
            assertEquals(p.getString("type"), mine.type)
            assertEquals(p.getString("description"), mine.description)
            assertEquals(p.optJSONArray("enum")?.let(::strings), mine.enumValues)
        }
        assertEquals(strings(spec.getJSONArray("required")), tool.required)

        val message = mapOf(
            "project" to VideosAsk.PROJECT_LINE, "format" to VideosAsk.FORMAT_LINE, "playhead" to VideosAsk.PLAYHEAD_LINE,
            "scopeTitle" to VideosAsk.SCOPE_TITLE_LINE, "scopeClip" to VideosAsk.SCOPE_CLIP_LINE, "scopeRange" to VideosAsk.SCOPE_RANGE_LINE,
            "scopeClips" to VideosAsk.SCOPE_CLIPS_LINE, "scopeClipsItem" to VideosAsk.SCOPE_CLIPS_ITEM, "scopeClipsMore" to VideosAsk.SCOPE_CLIPS_MORE,
            "scopeSequence" to VideosAsk.SCOPE_SEQUENCE_LINE, "clips" to VideosAsk.CLIPS_LINE, "noClips" to VideosAsk.NO_CLIPS_LINE,
            "clipItem" to VideosAsk.CLIP_ITEM, "clipEffects" to VideosAsk.CLIP_EFFECTS, "clipTransitions" to VideosAsk.CLIP_TRANSITIONS,
            "titleEffect" to VideosAsk.TITLE_EFFECT, "transitionIn" to VideosAsk.TRANSITION_IN, "transitionOut" to VideosAsk.TRANSITION_OUT,
            "listSeparator" to VideosAsk.LIST_SEPARATOR, "clipMore" to VideosAsk.CLIP_MORE, "request" to VideosAsk.REQUEST_LINE,
        )
        val first = f.getJSONObject("askFirstMessage")
        assertEquals(message.keys, keys(first))
        message.forEach { (key, mine) -> assertEquals(key, first.getString(key), mine) }
        val outline = mapOf(
            "inOut" to VideosAsk.IN_OUT_LINE, "track" to VideosAsk.TRACK_LINE, "trackLocked" to VideosAsk.TRACK_LOCKED,
            "trackOff" to VideosAsk.TRACK_OFF, "trackMuted" to VideosAsk.TRACK_MUTED,
            "media" to VideosAsk.MEDIA_LINE, "mediaItem" to VideosAsk.MEDIA_ITEM, "mediaLength" to VideosAsk.MEDIA_LENGTH,
            "mediaBin" to VideosAsk.MEDIA_BIN, "mediaUnused" to VideosAsk.MEDIA_UNUSED,
            "mediaMore" to VideosAsk.MEDIA_MORE, "markers" to VideosAsk.MARKERS_LINE,
            "markerItem" to VideosAsk.MARKER_ITEM, "markerEnd" to VideosAsk.MARKER_END,
            "markerText" to VideosAsk.MARKER_TEXT, "markerMore" to VideosAsk.MARKER_MORE,
        )
        val outlineSpec = f.getJSONObject("askOutline")
        assertEquals(outline.keys, keys(outlineSpec))
        outline.forEach { (key, mine) -> assertEquals(key, outlineSpec.getString(key), mine) }
        assertEquals(strings(f.getJSONArray("intrinsicEffects")).toSet(), VideosAsk.INTRINSIC_EFFECTS)
        val notes = mapOf(
            "outlineCut" to VideosAsk.Notes.OUTLINE_CUT, "commandsCut" to VideosAsk.Notes.COMMANDS_CUT, "commandNames" to VideosAsk.Notes.COMMAND_NAMES,
            "outputsCut" to VideosAsk.Notes.OUTPUTS_CUT, "inspectCut" to VideosAsk.Notes.INSPECT_CUT,
        )
        assertEquals(notes.keys, keys(f.getJSONObject("notes")))
        notes.forEach { (key, mine) -> assertEquals(key, f.getJSONObject("notes").getString(key), mine) }
        val refusals = mapOf(
            "unknownTool" to VideosAsk.Refusals.UNKNOWN_TOOL, "badCommands" to VideosAsk.Refusals.BAD_COMMANDS,
            "notAllowed" to VideosAsk.Refusals.NOT_ALLOWED, "editFailed" to VideosAsk.Refusals.EDIT_FAILED,
            "inspectFailed" to VideosAsk.Refusals.INSPECT_FAILED, "staleRetry" to VideosAsk.Refusals.STALE_RETRY, "staleStop" to VideosAsk.Refusals.STALE_STOP,
        )
        assertEquals(refusals.keys, keys(f.getJSONObject("refusals")))
        refusals.forEach { (key, mine) -> assertEquals(key, f.getJSONObject("refusals").getString(key), mine) }
        // The prompt's required content (the JSON comparison alone would not notice a phrase dropped from both).
        for (phrase in listOf("only through the senko_videos", "can't make new media", "Scope line", "don't delete clips, titles or tracks beyond", "Each request stands alone", "you need and change nothing", "{\"seconds\":2}", "timeline.select", "one step the user can undo")) {
            assertTrue(phrase, VideosAsk.SYSTEM_PROMPT.contains(phrase))
        }
        assertEquals(8, VideosAsk.MAX_TURNS)
        assertEquals(24_000, VideosAsk.READ_CAP)
        assertEquals(40, VideosAsk.CLIP_CAP)
    }

    // Scope and first message (shared cases)

    private fun target(value: Any?): VideoPreviewTarget? {
        val o = value as? JSONObject ?: return null
        val clip = o.getLong("clip")
        return when (o.getString("kind")) {
            "layer" -> VideoPreviewTarget.Layer(clip, o.getInt("layer"))
            "clip" -> VideoPreviewTarget.Clip(clip)
            "mask" -> VideoPreviewTarget.Mask(clip, o.getInt("effect"), o.getInt("mask"))
            "point" -> VideoPreviewTarget.Point(clip, o.getInt("effect"), o.getString("param"))
            else -> null
        }
    }

    private fun scope(o: JSONObject): VideosAskScope = when (o.getString("kind")) {
        "title" -> VideosAskScope.Title(VideoTitleTarget(o.getLong("clip"), o.getInt("layer")), o.getString("text"))
        "clip" -> VideosAskScope.Clip(o.getLong("id"), o.getString("name"))
        "clips" -> VideosAskScope.Clips(objects(o.getJSONArray("clips")).map { VideosAskScope.Clip(it.getLong("id"), it.getString("name")) })
        "range" -> VideosAskScope.Range(o.getLong("in"), o.getLong("out"))
        else -> VideosAskScope.Sequence
    }

    /** The case's snapshot (a copy) with its selection. */
    private fun snapshot(file: JSONObject, item: JSONObject): JSONObject {
        val snapshot = JSONObject(file.getJSONObject("snapshots").getJSONObject(item.getString("snapshot")).toString())
        snapshot.getJSONObject("sequence").put("selection", item.getJSONArray("selection"))
        return snapshot
    }

    @Test fun scopeMatchesSharedCases() {
        val file = cases()
        val all = objects(file.getJSONArray("cases"))
        assertFalse(all.isEmpty())
        for (item in all) {
            val got = VideosAsk.scope(snapshot(file, item), target(item.opt("previewTarget")), item.optBoolean("chipOn"))
            assertEquals(item.getString("name"), scope(item.getJSONObject("scope")), got)
        }
    }

    @Test fun batchSelectionMatchesSharedCases() {
        val file = cases()
        val pinned = objects(file.getJSONArray("cases")).filter { it.has("batchSelection") }
        assertFalse(pinned.isEmpty())
        for (item in pinned) {
            val want = item.getJSONArray("batchSelection").let { a -> List(a.length()) { a.getLong(it) } }
            assertEquals(item.getString("name"), want, VideosAsk.batchSelection(snapshot(file, item), scope(item.getJSONObject("scope"))))
        }
    }

    @Test fun firstMessageMatchesSharedCases() {
        val file = cases()
        for (item in objects(file.getJSONArray("cases"))) {
            val message = VideosAsk.firstMessage(snapshot(file, item), scope(item.getJSONObject("scope")), item.getString("request"))
            assertEquals(item.getString("name"), item.getString("firstMessage"), message)
        }
    }

    @Test fun outlineMatchesSharedCases() {
        val file = cases()
        val outlines = file.getJSONObject("outlines")
        assertFalse(outlines.keySet().isEmpty())
        for (name in outlines.keys()) {
            assertEquals(name, outlines.getString(name), VideosAsk.outline(file.getJSONObject("snapshots").getJSONObject(name)))
        }
    }

    /** Title > clip > range > sequence; the chip off is always the whole sequence (plan ruling 2). */
    @Test fun scopePriority() {
        val main = cases().getJSONObject("snapshots").getJSONObject("main")
        fun with(selection: List<Long>, marks: Boolean = true): JSONObject {
            val s = JSONObject(main.toString())
            s.getJSONObject("sequence").put("selection", JSONArray(selection))
            if (!marks) s.put("inPoint", JSONObject.NULL).put("outPoint", JSONObject.NULL)
            return s
        }
        val layer = VideoPreviewTarget.Layer(20, 1)
        assertEquals(VideosAskScope.Title(VideoTitleTarget(20, 1), "Day one\nat the beach"), VideosAsk.scope(with(listOf(12)), layer, true))
        assertEquals(VideosAskScope.Clip(12, "Sunset.mov"), VideosAsk.scope(with(listOf(12)), null, true))
        assertEquals(VideosAskScope.Range(30, 120), VideosAsk.scope(with(emptyList()), null, true))
        assertEquals(VideosAskScope.Sequence, VideosAsk.scope(with(emptyList(), marks = false), null, true))
        assertEquals(VideosAskScope.Sequence, VideosAsk.scope(with(listOf(12)), layer, false))
        assertEquals(VideosAskScope.Sequence, VideosAsk.scope(with(listOf(12)), null, false))
    }

    // Outline

    /** 200 clips with long names and effects: the outline stays within readCap and ends with the cut note. */
    @Test fun outlineCapsWithNote() {
        val long = "\u00C4".repeat(140)
        val items = JSONArray()
        for (n in 0 until 200) {
            val effects = JSONArray()
            listOf("motion", "gaussian_blur", "black_white", "lumetri").forEach { effects.put(JSONObject().put("effect", it)) }
            items.put(
                JSONObject().put("clip", 1_000L + n).put("name", "$long $n.mov").put("startFrame", n * 30L)
                    .put("endFrame", n * 30L + 30).put("effects", effects),
            )
        }
        val snapshot = JSONObject().put("project", JSONObject().put("name", "Big")).put("inPoint", JSONObject.NULL).put("outPoint", JSONObject.NULL)
            .put(
                "sequence",
                JSONObject()
                    .put("settings", JSONObject().put("width", 1920).put("height", 1080).put("frame_rate", JSONObject().put("num", 25).put("den", 1)))
                    .put("durationFrames", 6_000).put("playhead", 0).put("selection", JSONArray())
                    .put("video", JSONArray().put(JSONObject().put("name", "Video 1").put("items", items).put("transitions", JSONArray())))
                    .put("audio", JSONArray()),
            )
        val outline = VideosAsk.outline(snapshot)
        assertTrue(outline.length <= VideosAsk.READ_CAP)
        assertTrue("fills the cap before cutting", outline.length > VideosAsk.READ_CAP - 400)
        val shown = outline.split("\n- clip ").size - 1
        assertTrue(shown in 1 until 200)
        assertTrue(outline.takeLast(120), outline.endsWith("Showing clips 1-$shown of 200; the rest didn't fit."))
    }

    // Commands

    private fun command(id: String, label: String = "", enabled: Boolean = true, supported: Boolean = true, fields: JSONArray = JSONArray()) =
        JSONObject().put("id", id).put("label", label.ifEmpty { id }).put("supported", supported).put("enabled", enabled)
            .put("reason", if (enabled) JSONObject.NULL else "No clip selected").put("fields", fields)

    /** ask-cases.json `commands`: the registry in, the exact JSON out (the 60 cap, the readCap cut, escaping, cuts). */
    @Test fun commandsMatchSharedCases() {
        val all = objects(cases().getJSONArray("commands"))
        assertFalse(all.isEmpty())
        for (item in all) {
            val filter = item.opt("filter") as? String
            assertEquals(item.getString("name"), item.getString("output"), VideosAsk.commands(item.getJSONArray("registry"), filter))
        }
    }

    /** The text rules on their own (agent-prompts.json `_textRule`). */
    @Test fun textRules() {
        assertEquals("a b", VideosAsk.oneLine("a\r\n\r\nb  "))
        assertEquals("x y", VideosAsk.oneLine("\n\u2028x\u0085\u000By\r"))
        assertEquals("\ttab", VideosAsk.oneLine(" \ttab "))
        // U+0020 is trimmed by scalar: a combining mark after a leading space stays, the space goes.
        assertEquals("\u0301x", VideosAsk.oneLine(" \u0301x "))
        assertEquals("x\u0301", VideosAsk.oneLine("x\u0301 "))
        assertEquals("y \u0301", VideosAsk.oneLine("y \u0301"))
        assertEquals("", VideosAsk.oneLine(" \n "))
        assertEquals("A__B", VideosAsk.mediaName("6f9619ff-8b86-d011-b42d-00c04fc964ff__A__B"))
        assertEquals("", VideosAsk.mediaName("6F9619FF-8B86-D011-B42D-00C04FC964FF__"))
        assertEquals("6F9619FF08B86-D011-B42D-00C04FC964FF__A", VideosAsk.mediaName("6F9619FF08B86-D011-B42D-00C04FC964FF__A"))
        assertEquals("6G9619FF-8B86-D011-B42D-00C04FC964FF__A", VideosAsk.mediaName("6G9619FF-8B86-D011-B42D-00C04FC964FF__A"))
        assertEquals("6F9619FF-8B86-D011-B42D-00C04FC964FF_A", VideosAsk.mediaName("6F9619FF-8B86-D011-B42D-00C04FC964FF_A"))
        assertEquals("A".repeat(99) + "\u2026", VideosAsk.name("A".repeat(99) + "\uD83D\uDE00"))
        assertEquals("T".repeat(80), VideosAsk.title("T".repeat(80)))
    }

    @Test fun commandsFilterAllowedAndCap() {
        val clips = JSONObject().put("name", "clips").put("kind", "clipList").put("optional", false).put("choices", JSONArray()).put("children", JSONArray())
        val effect = JSONObject().put("name", "effect").put("kind", "choice").put("optional", true)
            .put("choices", JSONArray(listOf("blur", "tint"))).put("children", JSONArray())
        val list = JSONArray(
            listOf(
                command("edit.undo"), command("file.newBin"), command("history.list"), command("multicam.switchAngle"),
                command("effects.apply", label = "Add effect", fields = JSONArray(listOf(clips, effect))), command("timeline.razor", enabled = false),
                command("clip.hidden", supported = false),
            ),
        )
        val small = JSONObject(VideosAsk.commands(list, null))
        val rows = objects(small.getJSONArray("commands"))
        assertEquals(listOf("effects.apply", "timeline.razor"), rows.map { it.getString("id") })
        assertEquals("clips: clipList, effect: choice? (blur|tint)", rows[0].getString("fields"))
        assertEquals("No clip selected", rows[1].getString("reason"))
        assertFalse(small.has("note"))
        val filtered = JSONObject(VideosAsk.commands(list, " ADD "))
        assertEquals("the filter matches labels in any case", listOf("effects.apply"), objects(filtered.getJSONArray("commands")).map { it.getString("id") })
        val decomposed = JSONArray().put(command("effects.look", label = "Cafe\u0301 look"))
        val byScalar = JSONObject(VideosAsk.commands(decomposed, "cafe"))
        assertEquals("the filter matches by scalar", listOf("effects.look"), objects(byScalar.getJSONArray("commands")).map { it.getString("id") })

        // More than fit with their fields: every name is still there, by group.
        val fields = JSONArray(listOf(clips, effect))
        val big = JSONObject(VideosAsk.commands(JSONArray((0 until 400).map { command("timeline.op$it", fields = fields) } + command("markers.add") + command("markers.clear")), null))
        assertEquals(listOf("markers: add clear", "timeline: " + (0 until 400).joinToString(" ") { "op$it" }), strings(big.getJSONArray("commands")))
        assertEquals("Names only, grouped by how their ids start (group.name): 402 commands. Use filter to get their fields.", big.getString("note"))
    }

    // Allowed ids and the edit batch

    @Test fun allowedRefusesHistoryUndoAndFile() {
        for (id in listOf(
            "edit.undo", "edit.redo", "edit.purge", " Edit.Undo ", "\u2003edit.redo\n", "file.\u0301x", "history.\u0301x", "senko.\u0301x", "history.jump", "history.list", "file.newBin",
            "senko.anything", "project.rename", "record.start", "multicam.switchAngle",
        )) {
            assertFalse(id, VideosAsk.allowed(id))
        }
        for (id in listOf("timeline.razor", "effects.apply", "graphics.setText", "edit.clear", "sequence.addEdit", "mixer.setStrip", "edit.purgeless")) {
            assertTrue(id, VideosAsk.allowed(id))
        }
    }

    private fun refusal(args: JSONObject): SlidesAsk.Refusal? = (VideosAsk.parseEdit(args) as? SlidesAsk.Parsed.No)?.refusal

    @Test fun parseEditRejectsEmptyAndOver100() {
        val bad = SlidesAsk.Refusal("invalid", VideosAsk.Refusals.BAD_COMMANDS)
        assertEquals(bad, refusal(JSONObject()))
        assertEquals(bad, refusal(JSONObject().put("commands", "[]")))
        assertEquals(bad, refusal(JSONObject().put("commands", JSONArray())))
        assertEquals(bad, refusal(JSONObject().put("commands", "not json")))
        assertEquals("an id is required", bad, refusal(JSONObject().put("commands", JSONArray().put(JSONObject().put("params", JSONObject())))))
        assertEquals("a blank id", bad, refusal(JSONObject().put("commands", JSONArray().put(JSONObject().put("id", " \n")))))
        assertEquals(
            "params is an object", bad,
            refusal(JSONObject().put("commands", JSONArray().put(JSONObject().put("id", "timeline.razor").put("params", JSONArray(listOf(1, 2)))))),
        )
        val over = JSONArray((0 until 101).map { JSONObject().put("id", "timeline.razor") })
        assertEquals(bad, refusal(JSONObject().put("commands", over)))
        assertEquals(
            SlidesAsk.Refusal("not_allowed", "edit.undo isn't available here. Use the editing commands that commands lists."),
            refusal(JSONObject().put("commands", JSONArray().put(JSONObject().put("id", "timeline.razor")).put(JSONObject().put("id", "edit.undo")))),
        )

        val hundred = VideosAsk.parseEdit(JSONObject().put("commands", JSONArray((0 until 100).map { JSONObject().put("id", "timeline.razor") })))
        assertEquals(100, (hundred as SlidesAsk.Parsed.Ok).value.size)
        val parsed = VideosAsk.parseEdit(
            JSONObject().put(
                "commands",
                """[{"id":"effects.apply","params":{"clips":[12],"effect":"gaussian_blur"}},{"id":"sequence.addEdit","params":null}]""",
            ),
        )
        val steps = (parsed as SlidesAsk.Parsed.Ok).value
        assertEquals(listOf("effects.apply", "sequence.addEdit"), steps.map { it.id })
        assertEquals("""{"clips":[12],"effect":"gaussian_blur"}""", SlidesAsk.text(steps[0].params))
        assertEquals("{}", SlidesAsk.text(steps[1].params))
        val batch = VideosAsk.batch(steps)
        assertEquals(
            """{"commands":[{"id":"effects.apply","params":{"clips":[12],"effect":"gaussian_blur"}},{"id":"sequence.addEdit","params":{}}],"label":"Senko Edit","op":"batch"}""",
            SlidesAsk.text(batch),
        )
        val asked = VideosAsk.batch(steps, selection = listOf(12, 11))
        assertTrue(asked.getBoolean("ask"))
        assertEquals("[12,11]", asked.getJSONArray("selection").toString())
        assertEquals("nothing selected is said too", "[]", VideosAsk.batch(steps, selection = emptyList()).getJSONArray("selection").toString())
    }

    // Inspect and outputs

    @Test fun inspectTakesAClipOrAnEffect() {
        fun inspect(vararg args: Pair<String, Any>) = SlidesAsk.text(VideosAsk.inspect(JSONObject(args.toMap())))
        assertEquals("""{"clip":12,"op":"askInspect"}""", inspect("clip" to 12))
        assertEquals("""{"clip":12,"op":"askInspect"}""", inspect("clip" to "12"))
        assertEquals("""{"effect":"tint","op":"askInspect"}""", inspect("clip" to 12, "effect" to "tint"))
        assertEquals("""{"op":"askInspect"}""", inspect())
        val long = VideosAsk.inspected(JSONObject().put("a", "x".repeat(30_000)))
        assertTrue(long.length <= VideosAsk.READ_CAP)
        assertTrue(long.endsWith("\u2026\n" + VideosAsk.Notes.INSPECT_CUT))
    }

    /** A long output is cut and said to be; it never takes the others with it. */
    @Test fun longOutputsAreCutWithANote() {
        fun outputs(vararg list: Any): JSONObject {
            val text = VideosAsk.edited(JSONArray(list.toList()), changed = true)
            assertTrue(text.length <= VideosAsk.READ_CAP)
            return JSONObject(text)
        }
        val small = JSONObject().put("clip", 3)
        val big = "x".repeat(9_000)
        val short = outputs(small, JSONObject())
        assertEquals("""[{"clip":3},{}]""", short.getJSONArray("outputs").toString())
        assertFalse(short.has("note"))
        val cut = outputs(small, big, small)
        assertEquals(3, cut.getJSONArray("outputs").length())
        assertEquals(VideosAsk.OUTPUT_CAP + 1, cut.getJSONArray("outputs").getString(1).length)
        assertEquals(3, cut.getJSONArray("outputs").getJSONObject(2).getInt("clip"))
        assertEquals(VideosAsk.Notes.OUTPUTS_CUT, cut.getString("note"))
        val many = outputs(*Array<Any>(10) { big })
        assertEquals(3, many.getJSONArray("outputs").length())
        assertEquals(VideosAsk.Notes.OUTPUTS_CUT, many.getString("note"))
    }
}
