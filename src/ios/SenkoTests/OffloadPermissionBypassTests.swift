import Foundation
import XCTest
@testable import Senko

@MainActor
final class OffloadPermissionBypassTests: XCTestCase {
    func testRegistryUsesUniqueExecutableBasenames() {
        let names = OffloadPermissionManager.allCommands.map(\.name)
        XCTAssertEqual(Set(names).count, names.count)
        for name in names {
            XCTAssertFalse(name.isEmpty)
            XCTAssertFalse(name.contains("/"))
            XCTAssertFalse(name.contains(where: \.isWhitespace))
        }
    }

    func testDirectToolPathsResolveToCanonicalNames() {
        let names = ["apple-healthkit", "apple-calendar", "apple-reminders", "apple-contacts", "apple-photos",
                     "apple-location", "apple-homekit", "apple-clipboard", "apple-sensors", "apple-speak",
                     "apple-speech", "apple-player", "apple-media", "apple-device", "apple-notification",
                     "apple-alarm", "apple-open", "apple-maps", "apple-weather", "apple-nlp", "apple-vision"]
        for name in names {
            for prefix in ["", "./", "../tools/", "/usr/local/bin/", "/arbitrary/nested/"] {
                for suffix in ["", " inspect --format json"] {
                    let input = " \t" + prefix + name + suffix + "\n"
                    XCTAssertEqual(OffloadPermissionManager.extractOffloadCommand(from: input), name, input)
                }
            }
        }
    }

    func testEditorToolsUseTheirDispatchGateForEveryPathSpelling() {
        for name in ["senko-docs", "senko-sheets", "senko-slides", "senko-videos", "senko-images", "senko-code"] {
            for prefix in ["", "./", "../tools/", "/usr/local/bin/"] {
                XCTAssertNil(OffloadPermissionManager.extractOffloadCommand(from: prefix + name + " update fixture"))
            }
        }
    }

    func testUnregisteredAndIndirectFirstTokensAreNotReclassified() {
        let commands = ["", " \n\t", "echo apple-calendar", "apple-calendar-extra list", "Apple-calendar list",
                        "apple-calendar.py", "/tools/not-apple-calendar", "sh -c apple-calendar",
                        "bash -c apple-calendar", "env apple-calendar", "wrapper apple-calendar"]
        for input in commands {
            XCTAssertNil(OffloadPermissionManager.extractOffloadCommand(from: input), input)
        }
    }

    func testContactsRemainsVisibleInPrivacySettings() throws {
        let item = try XCTUnwrap(OffloadPermissionManager.allCommands.first { $0.name == "apple-contacts" })
        XCTAssertEqual(item.category, .privacy)
        XCTAssertTrue(item.showInSettings)
        XCTAssertEqual(item.defaultLevel, .bypass)
        XCTAssertFalse(item.checkedAtDispatch)
    }

    private func preservingLevels(_ body: () -> Void) {
        let keys = OffloadPermissionManager.allCommands.map { "offloadPermission.\($0.name)" }
        let saved = keys.map { UserDefaults.standard.object(forKey: $0) }
        defer {
            for (key, value) in zip(keys, saved) {
                if let value { UserDefaults.standard.set(value, forKey: key) } else { UserDefaults.standard.removeObject(forKey: key) }
            }
        }
        body()
    }

    func testSenkoDocsDefaultsToAskOnceAndIsCheckedAtDispatch() {
        let info = OffloadPermissionManager.allCommands.first { $0.name == "senko-docs" }
        XCTAssertEqual(info?.displayLabel, "Documents")
        XCTAssertEqual(info?.category, .privacy)
        XCTAssertEqual(info?.showInSettings, true)
        XCTAssertEqual(info?.defaultLevel, .askOnce)
        XCTAssertEqual(info?.checkedAtDispatch, true)
        // Editable native project tools ask at dispatch; other commands keep Bypass.
        // Flag off and on (`senko-code` is the Code flag's one project tool).
        for code in [false, true] {
            let commands = OffloadPermissionManager.commands(code: code)
            let projectTools = ["senko-docs","senko-sheets","senko-slides","senko-images","senko-videos"] + (code ? ["senko-code"] : [])
            // Website scripts run by default; their row is checked when the browser runs one.
            let scripts = "senko-browser-script"
            XCTAssertEqual(commands.filter(\.checkedAtDispatch).map(\.name).sorted(), (projectTools + [scripts]).sorted(), "code: \(code)")
            for project in commands where projectTools.contains(project.name) {
                XCTAssertEqual(project.defaultLevel, .askOnce, project.name)
                XCTAssertTrue(project.checkedAtDispatch, project.name)
            }
            for other in commands where !projectTools.contains(other.name) {
                XCTAssertEqual(other.defaultLevel, .bypass, other.name)
                XCTAssertEqual(other.checkedAtDispatch, other.name == scripts, other.name)
            }
        }
        preservingLevels {
            UserDefaults.standard.removeObject(forKey: "offloadPermission.senko-docs")
            XCTAssertEqual(OffloadPermissionManager.shared.permissionLevel(for: "senko-docs"), .askOnce)
            UserDefaults.standard.removeObject(forKey: "offloadPermission.apple-photos")
            XCTAssertEqual(OffloadPermissionManager.shared.permissionLevel(for: "apple-photos"), .bypass)
            OffloadPermissionManager.shared.setAllBypass()
            XCTAssertEqual(OffloadPermissionManager.shared.permissionLevel(for: "senko-docs"), .bypass)
            OffloadPermissionManager.shared.setPermissionLevel(.notAllowed, for: "senko-docs")
            XCTAssertEqual(OffloadPermissionManager.shared.permissionLevel(for: "senko-docs"), .notAllowed)
        }
    }

    /// Reads never prompt, so the shell gate leaves senko-docs to its dispatch-time check (writes only).
    func testSenkoDocsIsNotCheckedBeforeDispatch() {
        XCTAssertNil(OffloadPermissionManager.extractOffloadCommand(from: "senko-docs read X"))
        XCTAssertNil(OffloadPermissionManager.extractOffloadCommand(from: "/usr/local/bin/senko-docs create X"))
    }

    func testSenkoImagesDefaultsToAskOnceAndIsCheckedAtDispatch() {
        let info = OffloadPermissionManager.allCommands.first { $0.name == "senko-images" }
        XCTAssertEqual(info?.displayLabel,"Images")
        XCTAssertEqual(info?.category,.privacy)
        XCTAssertEqual(info?.showInSettings,true)
        XCTAssertEqual(info?.defaultLevel,.askOnce)
        XCTAssertEqual(info?.checkedAtDispatch,true)
        XCTAssertNil(OffloadPermissionManager.extractOffloadCommand(from:"senko-images inspect X"))
        XCTAssertNil(OffloadPermissionManager.extractOffloadCommand(from:"/usr/local/bin/senko-images edit X"))
    }
    func testConcurrentToolsDoNotReplacePromptsAndQueuedTimeoutsDoNotGrant() async throws {
        let manager = OffloadPermissionManager.shared, sid = UUID().uuidString
        let images = manager.permissionLevel(for:"senko-images"), videos = manager.permissionLevel(for:"senko-videos")
        manager.setPermissionLevel(.askOnce,for:"senko-images");manager.setPermissionLevel(.askOnce,for:"senko-videos")
        defer {manager.setPermissionLevel(images,for:"senko-images");manager.setPermissionLevel(videos,for:"senko-videos");manager.resetSessionGrants(for:sid)}
        let first = Task {await manager.checkPermission(for:"senko-images",sessionId:sid,timeout:1)}
        while manager.pendingRequest == nil {await Task.yield()}
        let id = try XCTUnwrap(manager.pendingRequest?.id)
        let second = Task {await manager.checkPermission(for:"senko-videos",sessionId:sid,timeout:0.02)}
        if case .allowed = await second.value {XCTFail("Expired queued request granted")}
        XCTAssertEqual(manager.pendingRequest?.id,id)
        manager.respond(to:id,allowed:true)
        if case .denied = await first.value {XCTFail("Visible request denied")}
        let retry = Task {await manager.checkPermission(for:"senko-videos",sessionId:sid,timeout:1)}
        while manager.pendingRequest == nil {await Task.yield()}
        XCTAssertEqual(manager.pendingRequest?.commandName,"senko-videos")
        manager.respond(to:try XCTUnwrap(manager.pendingRequest?.id),allowed:false)
        if case .allowed = await retry.value {XCTFail("Queued timeout cached a grant")}
    }

    func testExpiredVisiblePermissionIgnoresLateGrant() async throws {
        let manager = OffloadPermissionManager.shared,sid = UUID().uuidString
        let previous = manager.permissionLevel(for:"senko-images")
        manager.setPermissionLevel(.askOnce,for:"senko-images")
        defer {manager.setPermissionLevel(previous,for:"senko-images");manager.resetSessionGrants(for:sid)}
        let request = Task {await manager.checkPermission(for:"senko-images",sessionId:sid,timeout:0.02)}
        while manager.pendingRequest == nil {await Task.yield()}
        let expired = try XCTUnwrap(manager.pendingRequest?.id)
        if case .allowed = await request.value {XCTFail("Timed out request allowed")}
        XCTAssertNil(manager.pendingRequest)
        manager.respond(to:expired,allowed:true)
        let retry = Task {await manager.checkPermission(for:"senko-images",sessionId:sid,timeout:1)}
        while manager.pendingRequest == nil {await Task.yield()}
        let fresh = try XCTUnwrap(manager.pendingRequest?.id)
        XCTAssertNotEqual(expired,fresh)
        manager.respond(to:fresh,allowed:false)
        if case .allowed = await retry.value {XCTFail("Late response cached a grant")}
    }

}
