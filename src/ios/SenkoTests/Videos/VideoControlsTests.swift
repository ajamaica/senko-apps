import SwiftUI
import UIKit
import XCTest
@testable import Senko

/// The Videos control language (spec §4.5): which control each value gets, the value formats, timecode, the eyedropper's
/// mapping, the ember default, the compact monitor's text-size floor, and no text-only buttons in the Videos UI.
final class VideoControlsTests: XCTestCase {
    // MARK: Effect Apply is one step (V5 Task 9)

    /// The fixture opened in a new model with Tint on the matte, selected; `cleanup` closes it and removes the project.
    @MainActor
    private func tintedFixture() async throws -> (model: VideosModel, clip: VideoJSON, index: Int, cleanup: () async -> Void) {
        let project = try VideoPlaybackFixture.make(frame: 6)
        let model = VideosModel()
        model.open(project)
        let opened = await VideoPlaybackFixture.wait(10) { model.open && !model.busy }
        XCTAssertTrue(opened, model.error ?? "open timed out")
        let clip = try XCTUnwrap(model.tracks.flatMap { $0["items"].array }.first)["clip"]
        await model.run("timeline.select", ["clips": .array([clip])])?.value
        await model.run("effects.apply", ["clips": .array([clip]), "effect": .string("tint")])?.value
        XCTAssertNil(model.error)
        let index = try XCTUnwrap(model.selectedClip["effects"].array.lastIndex { $0["effect"].text == "tint" })
        let cleanup: () async -> Void = {
            _ = await VideoPlaybackFixture.wait(10) { !model.busy }
            model.close()
            _ = await VideoPlaybackFixture.wait(10) { !model.open && !model.busy }
            try? FileManager.default.removeItem(at: project.root)
        }
        return (model, clip, index, cleanup)
    }

    @MainActor
    private func tintValue(_ model: VideosModel, _ index: Int, _ param: String) -> VideoJSON {
        model.selectedClip["effects"].array[index]["params"][param]["value"]
    }

    /// Three changed parameters, Apply: one History step "Edit Tint" (adding an effect is "Apply …"), and one Undo puts all three back.
    @MainActor
    func testEffectApplyIsOneUndoStep() async throws {
        let (model, _, index, cleanup) = try await tintedFixture()
        let past = model.snapshot["history"]["past"].array.count
        let before = ["black", "white", "amount"].map { tintValue(model, index, $0) }
        let values: [String: VideoJSON] = ["black": .array([.number(0.1), .number(0.2), .number(0.3), .number(1)]),
                                           "white": .array([.number(0.9), .number(0.8), .number(0.7), .number(1)]),
                                           "amount": .number(42)]
        var applied = false
        model.applyEffectParams(values, effect: index, keyframe: false) { applied = true }
        let done = await VideoPlaybackFixture.wait(10) { applied && !model.busy }
        XCTAssertTrue(done, model.error ?? "apply timed out")
        XCTAssertEqual(model.snapshot["history"]["past"].array.count, past + 1, "one step")
        XCTAssertEqual(model.snapshot["history"]["past"].array.last?.text, "Edit Tint")
        XCTAssertEqual(tintValue(model, index, "amount").double, 42, accuracy: 0.001)
        XCTAssertNotEqual(tintValue(model, index, "black"), before[0])
        XCTAssertNotEqual(tintValue(model, index, "white"), before[1])
        await model.run("edit.undo")?.value
        XCTAssertEqual(model.snapshot["history"]["past"].array.count, past)
        XCTAssertEqual(["black", "white", "amount"].map { tintValue(model, index, $0) }, before, "one Undo restores all three")
        await cleanup()
    }

    /// One changed parameter keeps the label; none sends nothing; a failing parameter applies nothing (all or nothing).
    @MainActor
    func testEffectApplyOneNoneAndFailure() async throws {
        let (model, _, index, cleanup) = try await tintedFixture()
        let past = model.snapshot["history"]["past"].array.count
        await model.applyEffectParams(["amount": .number(30)], effect: index, keyframe: false)?.value
        XCTAssertEqual(model.snapshot["history"]["past"].array.count, past + 1)
        XCTAssertEqual(model.snapshot["history"]["past"].array.last?.text, "Edit Tint")
        let revision = model.snapshot["revision"]
        var dismissed = false
        XCTAssertNil(model.applyEffectParams([:], effect: index, keyframe: false) { dismissed = true }, "no changes: nothing is sent")
        XCTAssertTrue(dismissed)
        XCTAssertEqual(model.snapshot["revision"], revision)
        let black = tintValue(model, index, "black")
        // Black goes first (paramInfo order) and is fine; Amount fails.
        await model.applyEffectParams(["black": .array([.number(0.5), .number(0.5), .number(0.5), .number(1)]), "amount": .string("bogus")],
                                      effect: index, keyframe: false)?.value
        XCTAssertNotNil(model.error, "the failure shows")
        XCTAssertEqual(model.snapshot["history"]["past"].array.count, past + 1, "nothing applied")
        XCTAssertEqual(tintValue(model, index, "black"), black, "the good parameter didn't land either")
        await cleanup()
    }

    func testAudioGainUsesSlider() throws {
        let gain = try XCTUnwrap(VideoCommandLabels.param("clip.audioGain", "db"))
        XCTAssertEqual(gain.control, .slider)
        XCTAssertEqual(gain.min, -96)
        XCTAssertEqual(gain.max, 15)
        XCTAssertEqual(gain.step, 0.5)
        XCTAssertEqual(gain.unit, "dB")
        XCTAssertEqual(VideoValueFormat.text(-6.5, step: gain.step, unit: gain.unit), "-6.5\u{00A0}dB")
        XCTAssertEqual(VideoValueFormat.snapped(-6.74, range: -96...15, step: 0.5), -6.5)
        XCTAssertEqual(VideoValueFormat.snapped(40, range: -96...15, step: 0.5), 15)
        XCTAssertEqual(try XCTUnwrap(VideoCommandLabels.param("clip.audioGain", "mode")).control, .menu)
        XCTAssertEqual(try XCTUnwrap(VideoCommandLabels.param("clip.audioGain", "clips")).control, .hidden)
    }

    func testEffectFloatUsesParamInfoRange() {
        let blur = VideoJSON.object(["id": .string("radius"), "label": .string("Blurriness"), "type": .string("float"),
                                     "min": .number(0), "max": .number(250), "unit": .string("px")])
        XCTAssertEqual(VideoEffectControl.control(blur), .slider(range: 0...250, step: 1, unit: "px", limit: 0...250))
        let fine = VideoJSON.object(["type": .string("float"), "min": .number(0), "max": .number(1), "unit": .string("")])
        XCTAssertEqual(VideoEffectControl.control(fine), .slider(range: 0...1, step: 0.01, unit: nil, limit: 0...1))
        // The soft range is the track, the hard range what may be typed, the decimals the step (Motion's Scale).
        let scale = VideoJSON.object(["type": .string("float"), "min": .number(0), "max": .number(10_000), "softMin": .number(0),
                                      "softMax": .number(100), "decimals": .integer(1), "unit": .string("")])
        XCTAssertEqual(VideoEffectControl.control(scale), .slider(range: 0...100, step: 0.1, unit: nil, limit: 0...10_000))
        XCTAssertEqual(VideoEffectControl.control(.object(["type": .string("angle")])), .slider(range: -180...180, step: 1, unit: "°", limit: -36_000...36_000))
        XCTAssertEqual(VideoValueFormat.number("250 %"), 250)
        XCTAssertEqual(VideoValueFormat.number("−12.5"), -12.5)
        XCTAssertNil(VideoValueFormat.number("abc"))
        XCTAssertEqual(VideoEffectControl.control(.object(["type": .string("bool")])), .toggle)
        XCTAssertEqual(VideoEffectControl.control(.object(["type": .string("choice"), "options": .array([.string("Normal"), .string("Add")])])),
                       .menu(["Normal", "Add"]))
        XCTAssertEqual(VideoEffectControl.control(.object(["type": .string("color")])), .swatch)
        XCTAssertEqual(VideoEffectControl.control(.object(["type": .string("point")])), .point)
        XCTAssertEqual(VideoValueFormat.text(90, step: 1, unit: "°"), "90°")
        XCTAssertEqual(VideoValueFormat.text(12.25, step: 0.01, unit: "%"), "12.25%")
    }

    /// The engine's own effect list: every parameter gets a native control, never a free number or a type picker.
    @MainActor
    func testEveryEngineEffectParameterHasAControl() async throws {
        let project = try VideoPlaybackFixture.make(frame: 6)
        defer { try? FileManager.default.removeItem(at: project.root) }
        let model = VideosModel()
        model.open(project)
        let opened = await VideoPlaybackFixture.wait(10) { model.open && !model.busy }
        XCTAssertTrue(opened, model.error ?? "open timed out")
        let effects = model.snapshot["effects"].array
        XCTAssertGreaterThan(effects.count, 10)
        var floats = 0
        for effect in effects {
            for info in effect["paramInfo"].array {
                let control = VideoEffectControl.control(info)
                if info["type"].text == "float" {
                    floats += 1
                    let name = "\(effect["id"].text).\(info["id"].text)"
                    guard case .slider(let range, let step, _, let limit) = control else { return XCTFail("\(name) is a slider") }
                    XCTAssertEqual(range.lowerBound, info["softMin"].double, "\(name) slider from the soft range")
                    XCTAssertEqual(range.upperBound, info["softMax"].double, "\(name) slider to the soft range")
                    XCTAssertEqual(limit, info["min"].double...info["max"].double, "\(name) typed within the hard range")
                    XCTAssertEqual(step, pow(10, -Double(info["decimals"].int)), accuracy: 1e-9, "\(name) step")
                    XCTAssertLessThanOrEqual((range.upperBound - range.lowerBound) / step, 100_000, "\(name) usable track")
                }
                if info["type"].text == "color" { XCTAssertEqual(control, .swatch) }
            }
        }
        XCTAssertGreaterThan(floats, 20)
        model.close()
        _ = await VideoPlaybackFixture.wait(10) { !model.open && !model.busy }
    }

    func testColorUsesSwatches() throws {
        XCTAssertEqual(try XCTUnwrap(VideoCommandLabels.param("file.newColorMatte", "color")).control, .swatch)
        // Every color the curated forms show is a swatch row: no hex text field.
        for (id, entry) in VideoCommandLabels.table {
            for (name, param) in entry.params where name.lowercased().contains("color") {
                XCTAssertEqual(param.control, .swatch, "\(id).\(name)")
            }
        }
        XCTAssertEqual(VideoColor.hex(VideoColor.color(hex: "#3E5566")), "#3E5566")
        XCTAssertEqual(VideoColor.hex(VideoColor.color(rgba: [.number(1), .number(0), .number(0), .number(1)])), "#FF0000")
        let source = try String(contentsOf: Self.uiDirectory.appendingPathComponent("VideoTools.swift"), encoding: .utf8)
        let curated = try XCTUnwrap(source.range(of: "private struct VideoCuratedForm")).lowerBound
        let raw = try XCTUnwrap(source.range(of: "private struct VideoRawForm")).lowerBound
        XCTAssertFalse(source[curated..<raw].contains("Hex color"), "the curated form has no hex field")
        XCTAssertFalse(source[curated..<raw].contains("VideoFieldControl"), "the curated form has no generic field")
    }

    func testDefaultColorIsEmber() {
        XCTAssertEqual(VideoColor.defaultHex, "#AA421D")
        let color = VideoField(name: "color", kind: "color", optional: false, choices: [], children: [], defaultValue: .null)
        XCTAssertEqual(color.initial, .string("#AA421D"))
        XCTAssertEqual(VideoColor.hex(Color(UIColor(SenkoColor.ember).resolvedColor(with: UITraitCollection(userInterfaceStyle: .light)))), "#AA421D")
    }

    /// Final review I3 (T6 N1, N2): leaving the field with the text it showed, or the same value, writes nothing; a typed
    /// number snaps into the hard range; the track widens to a value outside the slider's range. Twin of Android
    /// VideoControlsTest.sliderFocusRoundTripWritesNothing.
    func testSliderFocusRoundTripWritesNothing() {
        let scale = VideoSliderModel(range: 0...100, step: 0.1, limit: 0...10_000)
        XCTAssertNil(scale.commit(typed: "33.3", shown: "33.3", current: 33.333), "the shown text, unchanged")
        XCTAssertNil(scale.commit(typed: " 33.3 ", shown: "33.3", current: 33.333))
        XCTAssertNil(scale.commit(typed: "abc", shown: "33.3", current: 33.333), "not a number")
        XCTAssertNil(scale.commit(typed: "50", shown: "33.3", current: 50), "the same value")
        XCTAssertEqual(scale.commit(typed: "250", shown: "33.3", current: 33.333), 250)
        XCTAssertEqual(scale.commit(typed: "20000", shown: "33.3", current: 33.333), 10_000, "kept within the hard range")
        XCTAssertEqual(scale.track(250), 0...250)
        XCTAssertEqual(scale.track(50), 0...100)
    }

    /// Tour item 16: pan fills from its centre, not from the track's start.
    func testBipolarFillRunsFromTheOrigin() {
        XCTAssertEqual(VideoSliderModel.fill(value: 50, origin: 0, track: -100...100), 0.5...0.75)
        XCTAssertEqual(VideoSliderModel.fill(value: -100, origin: 0, track: -100...100), 0...0.5)
        XCTAssertEqual(VideoSliderModel.fill(value: 0, origin: 0, track: -100...100), 0.5...0.5)
    }

    /// Pan draws its own track: the whole line inactive on both sides of the centre, ember from the centre to the value.
    func testBipolarFillDrawsBothSides() {
        let track: ClosedRange<Double> = -100...100
        XCTAssertEqual(VideoSliderModel.fill(value: -50, origin: 0, track: track), 0.25...0.5, "L50")
        XCTAssertEqual(VideoSliderModel.fill(value: 50, origin: 0, track: track), 0.5...0.75, "R50")
        let left = VideoBipolarTrack.segments(value: -50, origin: 0, track: track)
        let right = VideoBipolarTrack.segments(value: 50, origin: 0, track: track)
        XCTAssertEqual(left.inactive, 0...1, "the inactive line spans the whole track at L50")
        XCTAssertEqual(right.inactive, 0...1, "and at R50")
        XCTAssertEqual(left.active, 0.25...0.5)
        XCTAssertEqual(right.active, 0.5...0.75)
        XCTAssertTrue(left.inactive.contains(0.75), "the inactive track shows right of the centre at L50")
        XCTAssertTrue(right.inactive.contains(0.25), "and left of it at R50")
    }

    func testTimecode() {
        XCTAssertEqual(VideoTimecode.text(frames: 0, fps: 30), "00:00:00:00")
        XCTAssertEqual(VideoTimecode.text(frames: 30 * 61 + 12, fps: 30), "00:01:01:12")
        XCTAssertEqual(VideoTimecode.text(frames: 5, fps: 24, signed: true), "+00:00:00:05")
        XCTAssertEqual(VideoTimecode.text(frames: -5, fps: 24, signed: true), "−00:00:00:05")
        XCTAssertEqual(VideoTimecode.frames("00:01:01:12", fps: 30), 30 * 61 + 12)
        XCTAssertEqual(VideoTimecode.frames("1:00", fps: 24), 24)
        XCTAssertEqual(VideoTimecode.frames("48", fps: 24), 48)
        XCTAssertEqual(VideoTimecode.frames("−00:00:00:05", fps: 24), -5)
        XCTAssertEqual(VideoTimecode.frames("+2:00", fps: 30), 60)
        XCTAssertNil(VideoTimecode.frames("1:x", fps: 30))
        XCTAssertNil(VideoTimecode.frames("", fps: 30))
        XCTAssertNil(VideoTimecode.frames("1:2:3:4:5", fps: 30))
    }

    func testMixerChoices() {
        let strips: [VideoJSON] = [
            .object(["ref": .string("A1"), "name": .string("Audio 1"), "kind": .string("audio")]),
            .object(["ref": .string("S1"), "name": .string(""), "kind": .string("submix")]),
            .object(["ref": .string("S2"), "name": .string("Music"), "kind": .string("submix")]),
            .object(["ref": .string("Mix"), "name": .string("Mix"), "kind": .string("mix")]),
        ]
        XCTAssertEqual(VideoMixerChoices.strips(strips).map(\.value), ["A1", "S1", "S2", "Mix"])
        XCTAssertEqual(VideoMixerChoices.outputs(strips, editing: "A1").map(\.value), ["Mix", "S1", "S2"])
        XCTAssertEqual(VideoMixerChoices.outputs(strips, editing: "S1").map(\.value), ["Mix", "S2"], "a submix never outputs to itself")
    }

    /// The eyedropper: a tap maps to the picture's pixel (scaled to fit, centred), and reads its color.
    func testEyedropperSamplesThePicture() throws {
        XCTAssertEqual(VideosChrome.imagePixel(tap: CGPoint(x: 200, y: 100), view: CGSize(width: 400, height: 200), image: CGSize(width: 1920, height: 1080)),
                       CGPoint(x: 960, y: 540))
        XCTAssertNil(VideosChrome.imagePixel(tap: CGPoint(x: 5, y: 100), view: CGSize(width: 400, height: 200), image: CGSize(width: 1080, height: 1080)),
                     "the black surround picks nothing")
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: 20, height: 10), format: { let f = UIGraphicsImageRendererFormat(); f.scale = 1; return f }())
        let image = renderer.image { context in
            UIColor.red.setFill(); context.fill(CGRect(x: 0, y: 0, width: 10, height: 10))
            UIColor.blue.setFill(); context.fill(CGRect(x: 10, y: 0, width: 10, height: 10))
        }
        let left = try XCTUnwrap(VideosChrome.sampleColor(image, at: CGPoint(x: 5, y: 5), in: CGSize(width: 20, height: 10)))
        let right = try XCTUnwrap(VideosChrome.sampleColor(image, at: CGPoint(x: 15, y: 5), in: CGSize(width: 20, height: 10)))
        XCTAssertEqual(VideoColor.hex(Color(left)), "#FF0000")
        XCTAssertEqual(VideoColor.hex(Color(right)), "#0000FF")
    }

    /// The model's eyedropper: a tap on the black surround picks nothing and stays armed; a tap on the picture picks its
    /// color and disarms; Cancel disarms without picking.
    @MainActor
    func testEyedropperArmsPicksAndCancels() throws {
        let model = VideosModel()
        let format = UIGraphicsImageRendererFormat(); format.scale = 1
        model.preview = UIGraphicsImageRenderer(size: CGSize(width: 20, height: 10), format: format).pngData { context in
            UIColor.red.setFill(); context.fill(CGRect(x: 0, y: 0, width: 20, height: 10))
        }
        var picked: [UIColor] = []
        model.beginSampling("row") { picked.append($0) }
        XCTAssertEqual(model.samplingID, "row")
        // A 20 × 20 monitor shows the 20 × 10 picture from y 5 to 15.
        XCTAssertFalse(model.sample(at: CGPoint(x: 10, y: 1), in: CGSize(width: 20, height: 20)), "the surround")
        XCTAssertEqual(model.samplingID, "row", "still armed")
        XCTAssertTrue(model.sample(at: CGPoint(x: 10, y: 10), in: CGSize(width: 20, height: 20)))
        XCTAssertNil(model.samplingID)
        XCTAssertEqual(picked.map { VideoColor.hex(Color($0)) }, ["#FF0000"])
        model.beginSampling("row") { picked.append($0) }
        model.endSampling()
        XCTAssertNil(model.samplingID)
        XCTAssertFalse(model.sample(at: CGPoint(x: 10, y: 10), in: CGSize(width: 20, height: 20)), "disarmed picks nothing")
        XCTAssertEqual(picked.count, 1)
    }

    /// The frame steps wait (dim) on an empty sequence, as Play does, and while work runs or a voice-over records.
    func testFrameStepsDisabledOnEmptySequence() {
        XCTAssertFalse(VideoTransport.stepsEnabled(durationFrames: 0, locked: false), "nothing to step through")
        XCTAssertTrue(VideoTransport.stepsEnabled(durationFrames: 1, locked: false))
        XCTAssertTrue(VideoTransport.stepsEnabled(durationFrames: 144, locked: false))
        XCTAssertFalse(VideoTransport.stepsEnabled(durationFrames: 144, locked: true), "locked")
    }

    /// Larger text needs a taller timeline: the compact monitor gives way (Android's font-scale floor).
    func testCompactMonitorFollowsTextSize() {
        XCTAssertEqual(VideosLayout.compactTimelineMin(textScale: 1), VideosLayout.compactTimelineMin)
        XCTAssertGreaterThan(VideosLayout.compactTimelineMin(textScale: 1.35), VideosLayout.compactTimelineMin(textScale: 1))
        let standard = VideosLayout.compactMonitorHeight(width: 402, height: 560)
        let large = VideosLayout.compactMonitorHeight(width: 402, height: 560, textScale: 1.35)
        XCTAssertLessThan(large, standard)
        XCTAssertGreaterThanOrEqual(560 - large - VideosLayout.viewerBarHeight - 24, VideosLayout.compactTimelineMin(textScale: 1.35) - 0.01)
    }

    /// Every Videos button carries an icon: a string-titled Button names a `systemImage`, and a closure-labelled one draws an
    /// Image, Label or picture. Only alert actions (system-drawn) are text.
    func testNoTextOnlyButtons() throws {
        let allowlist = [
            #"Button("OK") { model.error = nil }"#,
            #"Button("Delete", role: .destructive) { model.delete(project) }"#,
            #"Button("Delete", role: .destructive) { model.deleteOpenProject() }"#,
            #"Button("Cancel", role: .cancel) {}"#,
        ]
        // A view that draws a picture: `Image(`, `Label(`/`Label {`, a `systemImage:`, or a picture view — not
        // `.accessibilityLabel` or `Text`.
        let picture = try NSRegularExpression(pattern: #"(?<![.\w])(Image\(|Label\s*[({]|systemImage:|VideoProjectThumbnail\(|VideoCameraPreview\(|EditorChipLabel\(|SenkoCircleLabel\(|SenkoMark\.(?:scaled)?[iI]mage\(|VideoToolTile\()"#)
        func drawsPicture(_ text: String) -> Bool { picture.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) != nil }
        let files = try FileManager.default.contentsOfDirectory(at: Self.uiDirectory, includingPropertiesForKeys: nil).filter { $0.pathExtension == "swift" }
        XCTAssertGreaterThanOrEqual(files.count, 8)
        var failures: [String] = []
        var checked = 0
        for file in files {
            let source = try String(contentsOf: file, encoding: .utf8)
            var search = source.startIndex
            while let found = source.range(of: "Button", range: search..<source.endIndex) {
                search = found.upperBound
                // `Button(` or `Button {`, not `SenkoCircleButton` or `toolButton(`.
                if found.lowerBound > source.startIndex, let before = source[source.index(before: found.lowerBound)...].first, before.isLetter || before == "." { continue }
                let rest = source[found.upperBound...]
                guard let next = rest.first(where: { !$0.isWhitespace }), next == "(" || next == "{" else { continue }
                checked += 1
                let line = String(source[found.lowerBound...].prefix { $0 != "\n" })
                if allowlist.contains(where: { line.contains($0) }) { continue }
                var cursor = rest.drop { $0.isWhitespace }
                var args = ""
                if next == "(" { args = Self.balanced(cursor, open: "(", close: ")"); cursor = cursor.dropFirst(args.count).drop { $0.isWhitespace } }
                let closureForm = next == "{" || args.dropFirst().drop { $0.isWhitespace }.hasPrefix("action:")
                    || args.dropFirst().drop { $0.isWhitespace }.hasPrefix("role:")
                if !closureForm {
                    // `Button("Title", systemImage: …)`: the call's own arguments name the image.
                    if !args.contains("systemImage:") && !args.contains("image:") { failures.append("\(file.lastPathComponent): \(line.trimmingCharacters(in: .whitespaces))") }
                    continue
                }
                // `Button(action: x) { label }` (the trailing closure is the label), else `Button { action } label: { label }`.
                var label = ""
                if args.contains("action:") {
                    label = Self.balanced(cursor, open: "{", close: "}")
                } else {
                    let action = Self.balanced(cursor, open: "{", close: "}")
                    let after = cursor.dropFirst(action.count).drop { $0.isWhitespace }
                    if after.hasPrefix("label:") { label = Self.balanced(after.dropFirst(6).drop { $0.isWhitespace }, open: "{", close: "}") }
                }
                if !drawsPicture(label) { failures.append("\(file.lastPathComponent): \(line.trimmingCharacters(in: .whitespaces))") }
            }
        }
        XCTAssertGreaterThan(checked, 40, "the scan found the buttons")
        XCTAssertEqual(failures, [], "text-only buttons")
    }

    // MARK: - Helpers

    private static var uiDirectory: URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Videos/UI")
    }

    /// The balanced `open … close` group that starts `text` (empty when it doesn't start with `open`).
    private static func balanced(_ text: Substring, open: Character, close: Character) -> String {
        guard text.first == open else { return "" }
        var depth = 0, out = ""
        for character in text {
            out.append(character)
            if character == open { depth += 1 } else if character == close { depth -= 1; if depth == 0 { break } }
        }
        return out
    }
}
