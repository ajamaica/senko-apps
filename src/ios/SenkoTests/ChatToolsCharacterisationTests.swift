import XCTest
@testable import Senko

/// The chat's file, memory and terminal-output tools, run for real (booted
/// runtime, the app's memory folder) through a plain view model and compared
/// against transcripts recorded before the view-model PR 2 rewrite. Dates
/// that depend on the day the test runs are replaced by placeholders.
@MainActor
final class ChatToolsCharacterisationTests: XCTestCase {
    nonisolated private static let root = "/root/.vm-tools-golden"
    private var transcript = ""
    private var memoryBackup: URL?
    private var memoryIsolated = false

    override func setUp() async throws {
        try await Task.detached(priority: .userInitiated) {
            try SandboxKernel.shared.boot()
            try? RuntimeBrowserFiles.command("rm -rf -- " + RuntimeBrowserFiles.quote(Self.root))
        }.value
        // Keep the mounted directory itself stable while startup tasks hold
        // runtime file views. Park its contents, then restore them after testing.
        let memory = AIChatViewModel.senkoMemoryPersistentDir
        let fm = FileManager.default
        try fm.createDirectory(at: memory, withIntermediateDirectories: true)
        let backup = fm.temporaryDirectory.appendingPathComponent("memory-backup-" + UUID().uuidString)
        try fm.createDirectory(at: backup, withIntermediateDirectories: true)
        memoryBackup = backup
        for child in try fm.contentsOfDirectory(at: memory, includingPropertiesForKeys: nil) {
            try fm.moveItem(at: child, to: backup.appendingPathComponent(child.lastPathComponent))
        }
        memoryIsolated = true
    }

    override func tearDown() async throws {
        let memory = AIChatViewModel.senkoMemoryPersistentDir
        let fm = FileManager.default
        if memoryIsolated {
            for child in try fm.contentsOfDirectory(at: memory, includingPropertiesForKeys: nil) {
                try fm.removeItem(at: child)
            }
        }
        if let memoryBackup {
            for child in try fm.contentsOfDirectory(at: memoryBackup, includingPropertiesForKeys: nil) {
                try fm.moveItem(at: child, to: memory.appendingPathComponent(child.lastPathComponent))
            }
            try fm.removeItem(at: memoryBackup)
        }
        try? await Task.detached(priority: .userInitiated) {
            try RuntimeBrowserFiles.command("rm -rf -- " + RuntimeBrowserFiles.quote(Self.root))
        }.value
    }

    private func json(_ object: [String: Any]) -> String {
        String(data: try! JSONSerialization.data(withJSONObject: object, options: [.sortedKeys]), encoding: .utf8)!
    }

    private func log(_ label: String, _ result: AIChatViewModel.FileToolResult) {
        transcript += "## \(label) success=\(result.success)\n\(result.output)\n"
    }

    private func check(_ name: String, _ expected: String, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(transcript, expected, "golden \(name)", file: file, line: line)
    }

    private func dayString(_ offset: Int) -> String {
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd"
        return f.string(from: Date().addingTimeInterval(-Double(offset) * 86400))
    }

    private func redactDays(_ text: String) -> String {
        var out = text
        for offset in 0..<3 { out = out.replacingOccurrences(of: dayString(offset), with: "<day-\(offset)>") }
        return out.replacingOccurrences(of: #"<day-0> \d\d:\d\d:\d\d"#, with: "<day-0> <time>", options: .regularExpression)
    }

    func testFileReadWindowsAndHeaders() async throws {
        let vm = AIChatViewModel()
        let lines = (1...40).map { "line \($0) " + String(repeating: "x", count: $0 % 7) }.joined(separator: "\n")
        log("write", try await vm.executeFileWrite(from: json(["path": Self.root + "/a.txt", "content": lines])))
        log("append", try await vm.executeFileWrite(from: json(["path": Self.root + "/a.txt", "content": "\ntail", "append": true])))
        log("write relative", try await vm.executeFileWrite(from: json(["path": "rel.txt", "content": "x"])))
        log("write missing content", try await vm.executeFileWrite(from: json(["path": Self.root + "/b.txt"])))
        log("write bad json", try await vm.executeFileWrite(from: "{nope"))
        log("write nested", try await vm.executeFileWrite(from: json(["path": Self.root + "/deep/er/c.txt", "content": "héllo\n"])))
        let path = Self.root + "/a.txt"
        let reads: [[String: Any]] = [
            ["path": path],
            ["path": path, "offset": 5, "lines": 3],
            ["path": path, "offset": 0, "lines": 0],
            ["path": path, "offset": 39],
            ["path": path, "offset": 500],
            ["path": path, "direction": "tail", "lines": 4],
            ["path": path, "direction": "TAIL"],
            ["path": path, "max_length": 50],
            ["path": path, "max_length": 50, "offset": 10],
            ["path": path, "max_length": 50, "direction": "tail"],
            ["path": path, "max_length": 3],
            ["path": path, "max_length": 3, "direction": "tail"],
            ["path": path, "max_length": 10_000_000, "lines": 2],
            ["path": Self.root + "//deep/./er/c.txt"],
            ["path": Self.root + "/missing.txt"],
            ["path": "relative.txt"],
            ["offset": 2],
        ]
        for args in reads {
            log("read \(json(args))", try await vm.executeFileRead(from: json(args)))
        }
        // Binary and non-UTF-8 files.
        try await Task.detached {
            try SandboxKernel.shared.withFiles(writing: true) { files in
                try Data([0x50, 0x4b, 0x00, 0x01] + Array(repeating: 0x41, count: 80)).write(to: files.path(Self.root + "/bin.dat", writing: true))
                try Data([0xff, 0xfe, 0x41]).write(to: files.path(Self.root + "/latin.txt", writing: true))
                try Data().write(to: files.path(Self.root + "/empty.txt", writing: true))
            }
        }.value
        for name in ["bin.dat", "latin.txt", "empty.txt"] {
            log("read \(name)", try await vm.executeFileRead(from: json(["path": Self.root + "/" + name])))
        }
        check("fileRead", Self.fileReadGolden)
    }

    func testFileEditStrictFuzzyAndMisses() async throws {
        let vm = AIChatViewModel()
        let path = Self.root + "/edit.txt"
        let body = """
        func greet() {
            print(\u{201C}hello\u{201D})
            let  a = 1
        \tlet b = 2
        }
        // it\u{2019}s done
        repeat
        repeat
        """
        func reset() async throws {
            let setup = try await vm.executeFileWrite(from: json(["path": path, "content": body]))
            XCTAssertTrue(setup.success, "Fixture write failed before edit: " + setup.output)
        }
        func edit(_ label: String, _ args: [String: Any]) async throws {
            try await reset()
            var full = args
            full["path"] = full["path"] ?? path
            log("edit \(label)", try await vm.executeFileEdit(from: json(full)))
            log("after \(label)", try await vm.executeFileRead(from: json(["path": path])))
        }
        try await edit("strict", ["old_string": "let  a = 1", "new_string": "let a = 10"])
        try await edit("ascii quotes", ["old_string": "print(\"hello\")", "new_string": "print(\"hi\")"])
        try await edit("trailing spaces dropped", ["old_string": "print(\u{201C}hello\u{201D})\n    let a = 1", "new_string": "X"])
        try await edit("apostrophe", ["old_string": "// it's done", "new_string": "// done"])
        try await edit("ambiguous", ["old_string": "repeat", "new_string": "again"])
        try await edit("replace all", ["old_string": "repeat", "new_string": "again", "replace_all": true])
        try await edit("miss near", ["old_string": "func greet() {\n    print(\"bye\")", "new_string": "x"])
        try await edit("miss far", ["old_string": "nothing like this", "new_string": "x"])
        try await edit("empty old", ["old_string": "", "new_string": "x"])
        try await edit("tab kept", ["old_string": "\tlet b = 2", "new_string": "\tlet b = 3"])
        try await edit("tab as spaces", ["old_string": "    let b = 2", "new_string": "x"])
        try await edit("missing file", ["path": Self.root + "/nope.txt", "old_string": "a", "new_string": "b"])
        try await edit("missing params", ["old_string": "a"])
        let many = (1...30).map { "row \($0)" }.joined(separator: "\n")
        _ = try await vm.executeFileWrite(from: json(["path": Self.root + "/rows.txt", "content": many]))
        log("edit rows miss head", try await vm.executeFileEdit(from: json(["path": Self.root + "/rows.txt", "old_string": "zzz", "new_string": "y"])))
        log("edit rows miss anchored", try await vm.executeFileEdit(from: json(["path": Self.root + "/rows.txt", "old_string": "row 25\nrow 99", "new_string": "y"])))
        check("fileEdit", Self.fileEditGolden)
    }

    func testMemoryWriteGetAndPromptFragments() throws {
        let vm = AIChatViewModel()
        let memory = AIChatViewModel.senkoMemoryPersistentDir
        log("get empty", vm.executeMemoryGet(from: "{}"))
        func put(_ name: String, _ text: String) throws {
            try text.write(to: memory.appendingPathComponent(name), atomically: true, encoding: .utf8)
        }
        try put("GLOBAL.md", "   \n")
        try put("2025-01-02.md", "<!-- 2025-01-02 09:00:00 -->\nBought hiking boots size 42\n\n<!-- 2025-01-02 08:00:00 -->\nTrail map for weekend\n")
        try put("2025-03-10.md", "no markers here, just boots and coffee\nsecond line")
        try put("2025-02-01.md", "<!-- 2025-02-01 10:00:00 -->\nCoffee beans: ethiopian\n<!-- bad timestamp -->\nboots again\n")
        try put("notes.txt", "ignored, not markdown")
        log("get all", vm.executeMemoryGet(from: "{}"))
        log("get scope today", vm.executeMemoryGet(from: json(["scope": "today"])))
        log("get boots", vm.executeMemoryGet(from: json(["keywords": "BOOTS  coffee"])))
        log("get none", vm.executeMemoryGet(from: json(["keywords": "zebra"])))
        log("get bad json", vm.executeMemoryGet(from: "not json"))
        try put("GLOBAL.md", "Prefers metric units.\nLives near the coast.")
        log("get with global", vm.executeMemoryGet(from: json(["keywords": "metric boots"])))
        let long = (1...700).map { "<!-- 2024-05-01 10:\(String(format: "%02d", $0 % 60)):00 -->\nentry \($0) keyword " + String(repeating: "z", count: 80) }.joined(separator: "\n")
        try put("2024-05-01.md", long)
        log("get capped", vm.executeMemoryGet(from: json(["keywords": "keyword"])))
        log("get all capped lines", vm.executeMemoryGet(from: "{}"))
        try FileManager.default.removeItem(at: memory.appendingPathComponent("2024-05-01.md"))

        vm.memoryEnabled = false
        log("write disabled", vm.executeMemoryWrite(from: json(["content": "x"])))
        log("get disabled", vm.executeMemoryGet(from: "{}"))
        vm.memoryEnabled = true
        log("write missing", vm.executeMemoryWrite(from: json(["text": "x"])))
        log("write 1", vm.executeMemoryWrite(from: json(["content": "first note"])))
        log("write 2", vm.executeMemoryWrite(from: json(["content": "second note ✓"])))
        let today = (try? String(contentsOf: memory.appendingPathComponent(dayString(0) + ".md"), encoding: .utf8)) ?? "<none>"
        transcript += "## today file\n\(today)\n"
        try put(dayString(1) + ".md", (1...205).map { "y\($0)" }.joined(separator: "\n"))
        transcript += "## global fragment\n\(AIChatViewModel.loadGlobalMemoryFragment() ?? "<nil>")\n"
        transcript += "## daily fragment\n\(AIChatViewModel.loadRecentDailyMemoryFragment() ?? "<nil>")\n"
        try put("GLOBAL.md", "")
        transcript += "## empty global fragment\n\(AIChatViewModel.loadGlobalMemoryFragment() ?? "<nil>")\n"
        transcript = redactDays(transcript)
        check("memory", Self.memoryGolden)
    }

    func testTerminalOutputSanitizer() {
        let samples = [
            "plain\noutput\n",
            "progress 1%\rprogress 50%\rprogress 100%\ndone",
            "a\r\r\nb\r\n\r\n\r\nc",
            "trailing cr\r",
            "\r\r\r",
            "keep\n\n\nblank runs without cr",
            "\u{1B}[1;32mgreen\u{1B}[0m and \u{1B}[2Kcleared\u{1B}[G",
            "title \u{1B}]0;window\u{07}after and link \u{1B}]8;;http://x\u{1B}\\text\u{1B}]8;;\u{1B}\\",
            "fe \u{1B}Mreverse and bare \u{1B}\u{1B} and \u{1B}[?25h hidden cursor",
            "mixed\r\u{1B}[31mred overwrite\u{1B}[0m\nnext",
            "unicode 中文\r终\n",
        ]
        for sample in samples {
            let out = AIChatViewModel.sanitizeTerminalOutput(sample)
            transcript += "\(sample.debugDescription) → \(out.debugDescription)\n"
        }
        check("terminal", Self.terminalGolden)
    }

    // MARK: Goldens (recorded on the code before the view-model PR 2 rewrite)

    static let fileReadGolden = """
        ## write success=true
        Wrote to /root/.vm-tools-golden/a.txt (470 bytes)
        ## append success=true
        Appended to /root/.vm-tools-golden/a.txt (5 bytes)
        ## write relative success=false
        Error: Missing required absolute 'path' and/or 'content' parameters
        ## write missing content success=false
        Error: Missing required absolute 'path' and/or 'content' parameters
        ## write bad json success=false
        Error: Missing required absolute 'path' and/or 'content' parameters
        ## write nested success=true
        Wrote to /root/.vm-tools-golden/deep/er/c.txt (7 bytes)
        ## read {"path":"\\/root\\/.vm-tools-golden\\/a.txt"} success=true
        [/root/.vm-tools-golden/a.txt | 475 bytes | 41 lines | showing lines 1-41 of 41]
        line 1 x
        line 2 xx
        line 3 xxx
        line 4 xxxx
        line 5 xxxxx
        line 6 xxxxxx
        line 7 
        line 8 x
        line 9 xx
        line 10 xxx
        line 11 xxxx
        line 12 xxxxx
        line 13 xxxxxx
        line 14 
        line 15 x
        line 16 xx
        line 17 xxx
        line 18 xxxx
        line 19 xxxxx
        line 20 xxxxxx
        line 21 
        line 22 x
        line 23 xx
        line 24 xxx
        line 25 xxxx
        line 26 xxxxx
        line 27 xxxxxx
        line 28 
        line 29 x
        line 30 xx
        line 31 xxx
        line 32 xxxx
        line 33 xxxxx
        line 34 xxxxxx
        line 35 
        line 36 x
        line 37 xx
        line 38 xxx
        line 39 xxxx
        line 40 xxxxx
        tail
        ## read {"lines":3,"offset":5,"path":"\\/root\\/.vm-tools-golden\\/a.txt"} success=true
        [/root/.vm-tools-golden/a.txt | 475 bytes | 41 lines | showing lines 5-7 of 41]
        line 5 xxxxx
        line 6 xxxxxx
        line 7 
        ## read {"lines":0,"offset":0,"path":"\\/root\\/.vm-tools-golden\\/a.txt"} success=true
        [/root/.vm-tools-golden/a.txt | 475 bytes | 41 lines | showing lines 1-1 of 41]
        line 1 x
        ## read {"offset":39,"path":"\\/root\\/.vm-tools-golden\\/a.txt"} success=true
        [/root/.vm-tools-golden/a.txt | 475 bytes | 41 lines | showing lines 39-41 of 41]
        line 39 xxxx
        line 40 xxxxx
        tail
        ## read {"offset":500,"path":"\\/root\\/.vm-tools-golden\\/a.txt"} success=true
        [/root/.vm-tools-golden/a.txt | 475 bytes | 41 lines | showing lines 42-41 of 41]
        
        ## read {"direction":"tail","lines":4,"path":"\\/root\\/.vm-tools-golden\\/a.txt"} success=true
        [/root/.vm-tools-golden/a.txt | 475 bytes | 41 lines | showing lines 38-41 of 41]
        line 38 xxx
        line 39 xxxx
        line 40 xxxxx
        tail
        ## read {"direction":"TAIL","path":"\\/root\\/.vm-tools-golden\\/a.txt"} success=true
        [/root/.vm-tools-golden/a.txt | 475 bytes | 41 lines | showing lines 1-41 of 41]
        line 1 x
        line 2 xx
        line 3 xxx
        line 4 xxxx
        line 5 xxxxx
        line 6 xxxxxx
        line 7 
        line 8 x
        line 9 xx
        line 10 xxx
        line 11 xxxx
        line 12 xxxxx
        line 13 xxxxxx
        line 14 
        line 15 x
        line 16 xx
        line 17 xxx
        line 18 xxxx
        line 19 xxxxx
        line 20 xxxxxx
        line 21 
        line 22 x
        line 23 xx
        line 24 xxx
        line 25 xxxx
        line 26 xxxxx
        line 27 xxxxxx
        line 28 
        line 29 x
        line 30 xx
        line 31 xxx
        line 32 xxxx
        line 33 xxxxx
        line 34 xxxxxx
        line 35 
        line 36 x
        line 37 xx
        line 38 xxx
        line 39 xxxx
        line 40 xxxxx
        tail
        ## read {"max_length":50,"path":"\\/root\\/.vm-tools-golden\\/a.txt"} success=true
        [/root/.vm-tools-golden/a.txt | 475 bytes | 41 lines | showing lines 1-4 of 41 | truncated at 50 chars, next_offset=5]
        line 1 x
        line 2 xx
        line 3 xxx
        line 4 xxxx
        ## read {"max_length":50,"offset":10,"path":"\\/root\\/.vm-tools-golden\\/a.txt"} success=true
        [/root/.vm-tools-golden/a.txt | 475 bytes | 41 lines | showing lines 10-12 of 41 | truncated at 50 chars, next_offset=13]
        line 10 xxx
        line 11 xxxx
        line 12 xxxxx
        ## read {"direction":"tail","max_length":50,"path":"\\/root\\/.vm-tools-golden\\/a.txt"} success=true
        [/root/.vm-tools-golden/a.txt | 475 bytes | 41 lines | showing lines 38-41 of 41 | truncated at 50 chars, retry with a smaller lines value]
        line 38 xxx
        line 39 xxxx
        line 40 xxxxx
        tail
        ## read {"max_length":3,"path":"\\/root\\/.vm-tools-golden\\/a.txt"} success=true
        [/root/.vm-tools-golden/a.txt | 475 bytes | 41 lines | showing lines 1-1 of 41 | truncated at 3 chars, next_offset=2]
        lin
        ## read {"direction":"tail","max_length":3,"path":"\\/root\\/.vm-tools-golden\\/a.txt"} success=true
        [/root/.vm-tools-golden/a.txt | 475 bytes | 41 lines | showing lines 41-41 of 41 | truncated at 3 chars, retry with a smaller lines value]
        ail
        ## read {"lines":2,"max_length":10000000,"path":"\\/root\\/.vm-tools-golden\\/a.txt"} success=true
        [/root/.vm-tools-golden/a.txt | 475 bytes | 41 lines | showing lines 1-2 of 41]
        line 1 x
        line 2 xx
        ## read {"path":"\\/root\\/.vm-tools-golden\\/\\/deep\\/.\\/er\\/c.txt"} success=true
        [/root/.vm-tools-golden//deep/./er/c.txt | 7 bytes | 2 lines | showing lines 1-2 of 2]
        héllo
        
        ## read {"path":"\\/root\\/.vm-tools-golden\\/missing.txt"} success=false
        Error: Invalid path: /root/.vm-tools-golden/missing.txt
        ## read {"path":"relative.txt"} success=false
        Error: Invalid path: relative.txt
        ## read {"offset":2} success=false
        Error: Missing required 'path' parameter
        ## read bin.dat success=true
        [/root/.vm-tools-golden/bin.dat | 84 bytes | binary file]
        Hex preview: 50 4b 00 01 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41
        ## read latin.txt success=false
        Error: /root/.vm-tools-golden/latin.txt is not valid UTF-8 text
        ## read empty.txt success=true
        [/root/.vm-tools-golden/empty.txt | 0 bytes | 1 lines | showing lines 1-1 of 1]
        

        """
    static let fileEditGolden = """
        ## edit strict success=true
        Edited /root/.vm-tools-golden/edit.txt (1 replacement, 94 bytes)
        ## after strict success=true
        [/root/.vm-tools-golden/edit.txt | 94 bytes | 8 lines | showing lines 1-8 of 8]
        func greet() {
            print(“hello”)
            let a = 10
        	let b = 2
        }
        // it’s done
        repeat
        repeat
        ## edit ascii quotes success=true
        Edited /root/.vm-tools-golden/edit.txt (1 replacement, 87 bytes) — fuzzy-matched: quotes/whitespace normalized
        ## after ascii quotes success=true
        [/root/.vm-tools-golden/edit.txt | 87 bytes | 8 lines | showing lines 1-8 of 8]
        func greet() {
            print("hi")
            let  a = 1
        	let b = 2
        }
        // it’s done
        repeat
        repeat
        ## edit trailing spaces dropped success=true
        Edited /root/.vm-tools-golden/edit.txt (1 replacement, 62 bytes) — fuzzy-matched: quotes/whitespace normalized
        ## after trailing spaces dropped success=true
        [/root/.vm-tools-golden/edit.txt | 62 bytes | 7 lines | showing lines 1-7 of 7]
        func greet() {
            X
        	let b = 2
        }
        // it’s done
        repeat
        repeat
        ## edit apostrophe success=true
        Edited /root/.vm-tools-golden/edit.txt (1 replacement, 87 bytes) — fuzzy-matched: quotes/whitespace normalized
        ## after apostrophe success=true
        [/root/.vm-tools-golden/edit.txt | 87 bytes | 8 lines | showing lines 1-8 of 8]
        func greet() {
            print(“hello”)
            let  a = 1
        	let b = 2
        }
        // done
        repeat
        repeat
        ## edit ambiguous success=false
        Error: old_string matches 2 locations in /root/.vm-tools-golden/edit.txt. Provide more surrounding context to make the match unique, or set replace_all: true to replace all occurrences.
        ## after ambiguous success=true
        [/root/.vm-tools-golden/edit.txt | 94 bytes | 8 lines | showing lines 1-8 of 8]
        func greet() {
            print(“hello”)
            let  a = 1
        	let b = 2
        }
        // it’s done
        repeat
        repeat
        ## edit replace all success=true
        Edited /root/.vm-tools-golden/edit.txt (2 replacements, 92 bytes)
        ## after replace all success=true
        [/root/.vm-tools-golden/edit.txt | 92 bytes | 8 lines | showing lines 1-8 of 8]
        func greet() {
            print(“hello”)
            let  a = 1
        	let b = 2
        }
        // it’s done
        again
        again
        ## edit miss near success=false
        Error: old_string not found in /root/.vm-tools-golden/edit.txt. Use file_read to view current file contents before editing.
        
        First 20 lines:
        1: func greet() {
        2:     print(“hello”)
        3:     let  a = 1
        4: 	let b = 2
        5: }
        6: // it’s done
        7: repeat
        8: repeat
        ## after miss near success=true
        [/root/.vm-tools-golden/edit.txt | 94 bytes | 8 lines | showing lines 1-8 of 8]
        func greet() {
            print(“hello”)
            let  a = 1
        	let b = 2
        }
        // it’s done
        repeat
        repeat
        ## edit miss far success=false
        Error: old_string not found in /root/.vm-tools-golden/edit.txt. Use file_read to view current file contents before editing.
        
        First 20 lines:
        1: func greet() {
        2:     print(“hello”)
        3:     let  a = 1
        4: 	let b = 2
        5: }
        6: // it’s done
        7: repeat
        8: repeat
        ## after miss far success=true
        [/root/.vm-tools-golden/edit.txt | 94 bytes | 8 lines | showing lines 1-8 of 8]
        func greet() {
            print(“hello”)
            let  a = 1
        	let b = 2
        }
        // it’s done
        repeat
        repeat
        ## edit empty old success=false
        Error: old_string must not be empty. Use file_write to create or overwrite files.
        ## after empty old success=true
        [/root/.vm-tools-golden/edit.txt | 94 bytes | 8 lines | showing lines 1-8 of 8]
        func greet() {
            print(“hello”)
            let  a = 1
        	let b = 2
        }
        // it’s done
        repeat
        repeat
        ## edit tab kept success=true
        Edited /root/.vm-tools-golden/edit.txt (1 replacement, 94 bytes)
        ## after tab kept success=true
        [/root/.vm-tools-golden/edit.txt | 94 bytes | 8 lines | showing lines 1-8 of 8]
        func greet() {
            print(“hello”)
            let  a = 1
        	let b = 3
        }
        // it’s done
        repeat
        repeat
        ## edit tab as spaces success=false
        Error: old_string not found in /root/.vm-tools-golden/edit.txt. Use file_read to view current file contents before editing.
        
        First 20 lines:
        1: func greet() {
        2:     print(“hello”)
        3:     let  a = 1
        4: 	let b = 2
        5: }
        6: // it’s done
        7: repeat
        8: repeat
        ## after tab as spaces success=true
        [/root/.vm-tools-golden/edit.txt | 94 bytes | 8 lines | showing lines 1-8 of 8]
        func greet() {
            print(“hello”)
            let  a = 1
        	let b = 2
        }
        // it’s done
        repeat
        repeat
        ## edit missing file success=false
        Error: Invalid path: /root/.vm-tools-golden/nope.txt
        ## after missing file success=true
        [/root/.vm-tools-golden/edit.txt | 94 bytes | 8 lines | showing lines 1-8 of 8]
        func greet() {
            print(“hello”)
            let  a = 1
        	let b = 2
        }
        // it’s done
        repeat
        repeat
        ## edit missing params success=false
        Error: Missing required parameters (path, old_string, new_string)
        ## after missing params success=true
        [/root/.vm-tools-golden/edit.txt | 94 bytes | 8 lines | showing lines 1-8 of 8]
        func greet() {
            print(“hello”)
            let  a = 1
        	let b = 2
        }
        // it’s done
        repeat
        repeat
        ## edit rows miss head success=false
        Error: old_string not found in /root/.vm-tools-golden/rows.txt. Use file_read to view current file contents before editing.
        
        First 20 lines:
        1: row 1
        2: row 2
        3: row 3
        4: row 4
        5: row 5
        6: row 6
        7: row 7
        8: row 8
        9: row 9
        10: row 10
        11: row 11
        12: row 12
        13: row 13
        14: row 14
        15: row 15
        16: row 16
        17: row 17
        18: row 18
        19: row 19
        20: row 20
        ## edit rows miss anchored success=false
        Error: old_string not found in /root/.vm-tools-golden/rows.txt. Use file_read to view current file contents before editing.
        
        First 20 lines:
        1: row 1
        2: row 2
        3: row 3
        4: row 4
        5: row 5
        6: row 6
        7: row 7
        8: row 8
        9: row 9
        10: row 10
        11: row 11
        12: row 12
        13: row 13
        14: row 14
        15: row 15
        16: row 16
        17: row 17
        18: row 18
        19: row 19
        20: row 20

        """
    static let memoryGolden = """
        ## get empty success=true
        [GLOBAL.md is empty or does not exist. Use file_write to create it when the user asks to save global memory.]
        
        No memory files found.
        ## get all success=true
        [GLOBAL.md is empty or does not exist. Use file_write to create it when the user asks to save global memory.]
        
        [2025-03-10.md]
        no markers here, just boots and coffee
        second line
        
        [2025-02-01.md]
        <!-- 2025-02-01 10:00:00 -->
        Coffee beans: ethiopian
        <!-- bad timestamp -->
        boots again
        
        
        [2025-01-02.md]
        <!-- 2025-01-02 09:00:00 -->
        Bought hiking boots size 42
        
        <!-- 2025-01-02 08:00:00 -->
        Trail map for weekend
        
        ## get scope today success=true
        [2025-03-10.md]
        no markers here, just boots and coffee
        second line
        
        [2025-02-01.md]
        <!-- 2025-02-01 10:00:00 -->
        Coffee beans: ethiopian
        <!-- bad timestamp -->
        boots again
        
        
        [2025-01-02.md]
        <!-- 2025-01-02 09:00:00 -->
        Bought hiking boots size 42
        
        <!-- 2025-01-02 08:00:00 -->
        Trail map for weekend
        
        ## get boots success=true
        [GLOBAL.md is empty or does not exist. Use file_write to create it when the user asks to save global memory.]
        
        Found 4 matching entries (scanned 5 total), sorted by combined score (50% confidence + 50% recency):
        
        [score: 1.00 | confidence: 2/2 | 2025-03-10.md]
        no markers here, just boots and coffee
        second line
        
        ---
        
        [score: 0.48 | confidence: 1/2 | 2025-02-01.md]
        <!-- 2025-02-01 10:00:00 -->
        Coffee beans: ethiopian
        
        ---
        
        [score: 0.47 | confidence: 1/2 | 2025-02-01.md]
        <!-- bad timestamp -->
        boots again
        
        ---
        
        [score: 0.25 | confidence: 1/2 | 2025-01-02.md]
        <!-- 2025-01-02 09:00:00 -->
        Bought hiking boots size 42
        ## get none success=true
        [GLOBAL.md is empty or does not exist. Use file_write to create it when the user asks to save global memory.]
        
        No matches found for keywords: zebra (scanned 5 memory entries)
        ## get bad json success=true
        [GLOBAL.md is empty or does not exist. Use file_write to create it when the user asks to save global memory.]
        
        [2025-03-10.md]
        no markers here, just boots and coffee
        second line
        
        [2025-02-01.md]
        <!-- 2025-02-01 10:00:00 -->
        Coffee beans: ethiopian
        <!-- bad timestamp -->
        boots again
        
        
        [2025-01-02.md]
        <!-- 2025-01-02 09:00:00 -->
        Bought hiking boots size 42
        
        <!-- 2025-01-02 08:00:00 -->
        Trail map for weekend
        
        ## get with global success=true
        Found 4 matching entries (scanned 6 total), sorted by combined score (50% confidence + 50% recency):
        
        [score: 0.75 | confidence: 1/2 | 2025-03-10.md]
        no markers here, just boots and coffee
        second line
        
        ---
        
        [score: 0.75 | confidence: 1/2 | 2025-02-01.md]
        <!-- bad timestamp -->
        boots again
        
        ---
        
        [score: 0.75 | confidence: 1/2 | 2025-01-02.md]
        <!-- 2025-01-02 09:00:00 -->
        Bought hiking boots size 42
        
        ---
        
        [score: 0.25 | confidence: 1/2 | GLOBAL.md]
        Prefers metric units.
        Lives near the coast.
        ## get capped success=true
        Found 700 matching entries (scanned 706 total), sorted by combined score (50% confidence + 50% recency):
        
        [score: 1.00 | confidence: 1/1 | 2024-05-01.md]
        <!-- 2024-05-01 10:59:00 -->
        entry 59 keyword zzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzz
        
        ---
        
        [score: 1.00 | confidence: 1/1 | 2024-05-01.md]
        <!-- 2024-05-01 10:59:00 -->
        entry 119 keyword zzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzz
        
        ---
        
        [score: 1.00 | confidence: 1/1 | 2024-05-01.md]
        <!-- 2024-05-01 10:59:00 -->
        entry 179 keyword zzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzz
        
        ---
        
        [score: 1.00 | confidence: 1/1 | 2024-05-01.md]
        <!-- 2024-05-01 10:59:00 -->
        entry 239 keyword zzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzz
        
        ---
        
        [score: 1.00 | confidence: 1/1 | 2024-05-01.md]
        <!-- 2024-05-01 10:59:00 -->
        entry 299 keyword zzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzz
        
        ---
        
        [score: 1.00 | confidence: 1/1 | 2024-05-01.md]
        <!-- 2024-05-01 10:59:00 -->
        entry 359 keyword zzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzz
        
        ---
        
        [score: 1.00 | confidence: 1/1 | 2024-05-01.md]
        <!-- 2024-05-01 10:59:00 -->
        entry 419 keyword zzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzz
        
        ---
        
        [score: 1.00 | confidence: 1/1 | 2024-05-01.md]
        <!-- 2024-05-01 10:59:00 -->
        entry 479 keyword zzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzz
        
        ---
        
        [score: 1.00 | confidence: 1/1 | 2024-05-01.md]
        <!-- 2024-05-01 10:59:00 -->
        entry 539 keyword zzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzz
        
        ---
        
        [score: 1.00 | confidence: 1/1 | 2024-05-01.md]
        <!-- 2024-05-01 10:59:00 -->
        entry 599 keyword zzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzz
        
        ---
        
        [score: 1.00 | confidence: 1/1 | 2024-05-01.md]
        <!-- 2024-05-01 10:59:00 -->
        entry 659 keyword zzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzz
        
        ---
        
        [score: 0.99 | confidence: 1/1 | 2024-05-01.md]
        <!-- 2024-05-01 10:58:00 -->
        entry 58 keyword zzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzz
        
        ---
        
        [score: 0.99 | confidence: 1/1 | 2024-05-01.md]
        <!-- 2024-05-01 10:58:00 -->
        entry 118 keyword zzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzz
        
        ---
        
        [score: 0.99 | confidence: 1/1 | 2024-05-01.md]
        <!-- 2024-05-01 10:58:00 -->
        entry 178 keyword zzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzz
        
        ---
        
        [score: 0.99 | confidence: 1/1 | 2024-05-01.md]
        <!-- 2024-05-01 10:58:00 -->
        entry 238 keyword zzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzz
        
        ---
        
        [score: 0.99 | confidence: 1/1 | 2024-05-01.md]
        <!-- 2024-05-01 10:58:00 -->
        entry 298 keyword zzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzz
        
        ---
        
        [score: 0.99 | confidence: 1/1 | 2024-05-01.md]
        <!-- 2024-05-01 10:58:00 -->
        entry 358 keyword zzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzz
        
        ---
        
        [score: 0.99 | confidence: 1/1 | 2024-05-01.md]
        <!-- 2024-05-01 10:58:00 -->
        entry 418 keyword zzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzz
        
        ---
        
        [score: 0.99 | confidence: 1/1 | 2024-05-01.md]
        <!-- 2024-05-01 10:58:00 -->
        entry 478 keyword zzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzz
        
        ---
        
        [score: 0.99 | confidence: 1/1 | 2024-05-01.md]
        <!-- 2024-05-01 10:58:00 -->
        entry 538 keyword zzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzz
        
        ---
        
        [score: 0.99 | confidence: 1/1 | 2024-05-01.md]
        <!-- 2024-05-01 10:58:00 -->
        entry 598 keyword zzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzz
        
        ---
        
        [score: 0.99 | confidence: 1/1 | 2024-05-01.md]
        <!-- 2024-05-01 10:58:00 -->
        entry 658 keyword zzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzz
        
        ---
        
        [score: 0.98 | confidence: 1/1 | 2024-05-01.md]
        <!-- 2024-05-01 10:57:00 -->
        entry 57 keyword zzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzz
        
        ---
        
        [score: 0.98 | confidence: 1/1 | 2024-05-01.md]
        <!-- 2024-05-01 10:57:00 -->
        entry 117 keyword zzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzz
        
        ---
        
        [score: 0.98 | confidence: 1/1 | 2024-05-01.md]
        <!-- 2024-05-01 10:57:00 -->
        entry 177 keyword zzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzz
        
        ---
        
        [score: 0.98 | confidence: 1/1 | 2024-05-01.md]
        <!-- 2024-05-01 10:57:00 -->
        entry 237 keyword zzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzz
        
        ---
        
        [score: 0.98 | confidence: 1/1 | 2024-05-01.md]
        <!-- 2024-05-01 10:57:00 -->
        entry 297 keyword zzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzz
        
        ---
        
        [score: 0.98 | confidence: 1/1 | 2024-05-01.md]
        <!-- 2024-05-01 10:57:00 -->
        entry 357 keyword zzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzz
        
        ---
        
        [score: 0.98 | confidence: 1/1 | 2024-05-01.md]
        <!-- 2024-05-01 10:57:00 -->
        entry 417 keyword zzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzz
        
        ---
        
        [score: 0.98 | confidence: 1/1 | 2024-05-01.md]
        <!-- 2024-05-01 10:57:00 -->
        entry 477 keyword zzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzz
        
        ---
        
        [score: 0.98 | confidence: 1/1 | 2024-05-01.md]
        <!-- 2024-05-01 10:57:00 -->
        entry 537 keyword zzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzz
        
        ---
        
        [score: 0.98 | confidence: 1/1 | 2024-05-01.md]
        <!-- 2024-05-01 10:57:00 -->
        entry 597 keyword zzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzz
        
        ---
        
        [score: 0.98 | confidence: 1/1 | 2024-05-01.md]
        <!-- 2024-05-01 10:57:00 -->
        entry 657 keyword zzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzz
        
        ---
        
        [score: 0.97 | confidence: 1/1 | 2024-05-01.md]
        <!-- 2024-05-01 10:56:00 -->
        entry 56 keyword zzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzz
        
        ---
        
        [score: 0.97 | confidence: 1/1 | 2024-05-01.md]
        <!-- 2024-05-01 10:56:00 -->
        entry 116 keyword zzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzz
        
        ---
        
        [score: 0.97 | confidence: 1/1 | 2024-05-01.md]
        <!-- 2024-05-01 10:56:00 -->
        entry 176 keyword zzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzz
        
        ---
        
        [score: 0.97 | confidence: 1/1 | 2024-05-01.md]
        <!-- 2024-05-01 10:56:00 -->
        entry 236 keyword zzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzz
        
        ---
        
        [score: 0.97 | confidence: 1/1 | 2024-05-01.md]
        <!-- 2024-05-01 10:56:00 -->
        entry 296 keyword zzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzz
        
        ---
        
        [score: 0.97 | confidence: 1/1 | 2024-05-01.md]
        <!-- 2024-05-01 10:56:00 -->
        entry 356 keyword zzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzz
        
        ---
        
        [score: 0.97 | confidence: 1/1 | 2024-05-01.md]
        <!-- 2024-05-01 10:56:00 -->
        entry 416 keyword zzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzz
        
        ---
        
        [score: 0.97 | confidence: 1/1 | 2024-05-01.md]
        <!-- 2024-05-01 10:56:00 -->
        entry 476 keyword zzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzz
        
        ---
        
        [score: 0.97 | confidence: 1/1 | 2024-05-01.md]
        <!-- 2024-05-01 10:56:00 -->
        entry 536 keyword zzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzz
        
        ---
        
        [score: 0.97 | confidence: 1/1 | 2024-05-01.md]
        <!-- 2024-05-01 10:56:00 -->
        entry 596 keyword zzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzz
        
        ---
        
        [score: 0.97 | confidence: 1/1 | 2024-05-01.md]
        <!-- 2024-05-01 10:56:00 -->
        entry 656 keyword zzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzz
        
        ---
        
        [score: 0.97 | confidence: 1/1 | 2024-05-01.md]
        <!-- 2024-05-01 10:55:00 -->
        entry 55 keyword zzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzz
        
        ---
        
        [score: 0.97 | confidence: 1/1 | 2024-05-01.md]
        <!-- 2024-05-01 10:55:00 -->
        entry 115 keyword zzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzz
        
        ---
        
        [score: 0.97 | confidence: 1/1 | 2024-05-01.md]
        <!-- 2024-05-01 10:55:00 -->
        entry 175 keyword zzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzz
        
        ---
        
        [score: 0.97 | confidence: 1/1 | 2024-05-01.md]
        <!-- 2024-05-01 10:55:00 -->
        entry 235 keyword zzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzz
        
        ---
        
        [score: 0.97 | confidence: 1/1 | 2024-05-01.md]
        <!-- 2024-05-01 10:55:00 -->
        entry 295 keyword zzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzz
        
        ---
        
        [score: 0.97 | confidence: 1/1 | 2024-05-01.md]
        <!-- 2024-05-01 10:55:00 -->
        entry 355 keyword zzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzz
        
        ---
        
        [score: 0.97 | confidence: 1/1 | 2024-05-01.md]
        <!-- 2024-05-01 10:55:00 -->
        entry 415 keyword zzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzz
        
        ---
        
        [score: 0.97 | confidence: 1/1 | 2024-05-01.md]
        <!-- 2024-05-01 10:55:00 -->
        entry 475 keyword zzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzz
        
        ---
        
        [score: 0.97 | confidence: 1/1 | 2024-05-01.md]
        <!-- 2024-05-01 10:55:00 -->
        entry 535 keyword zzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzz
        
        ---
        
        [score: 0.97 | confidence: 1/1 | 2024-05-01.md]
        <!-- 2024-05-01 10:55:00 -->
        entry 595 keyword zzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzz
        
        ---
        
        [score: 0.97 | confidence: 1/1 | 2024-05-01.md]
        <!-- 2024-05-01 10:55:00 -->
        entry 655 keyword zzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzz
        
        ---
        
        [score: 0.96 | confidence: 1/1 | 2024-05-01.md]
        <!-- 2024-05-01 10:54:00 -->
        entry 54 keyword zzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzz
        
        ---
        
        [score: 0.96 | confidence: 1/1 | 2024-05-01.md]
        <!-- 2024-05-01 10:54:00 -->
        entry 114 keyword zzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzz
        
        ---
        
        [score: 0.96 | confidence: 1/1 | 2024-05-01.md]
        <!-- 2024-05-01 10:54:00 -->
        entry 174 keyword zzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzz
        
        ---
        
        [score: 0.96 | confidence: 1/1 | 2024-05-01.md]
        <!-- 2024-05-01 10:54:00 -->
        entry 234 keyword zzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzz
        
        ---
        
        [score: 0.96 | confidence: 1/1 | 2024-05-01.md]
        <!-- 2024-05-01 10:54:00 -->
        entry 294 keyword zzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzz
        
        [Showing top 60 of 700 matching entries]
        ## get all capped lines success=true
        [GLOBAL.md]
        Prefers metric units.
        Lives near the coast.
        
        [2025-03-10.md]
        no markers here, just boots and coffee
        second line
        
        [2025-02-01.md]
        <!-- 2025-02-01 10:00:00 -->
        Coffee beans: ethiopian
        <!-- bad timestamp -->
        boots again
        
        
        [2025-01-02.md]
        <!-- 2025-01-02 09:00:00 -->
        Bought hiking boots size 42
        
        <!-- 2025-01-02 08:00:00 -->
        Trail map for weekend
        
        
        [2024-05-01.md (showing first 485 of 1400 lines)]
        <!-- 2024-05-01 10:01:00 -->
        entry 1 keyword zzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzz
        <!-- 2024-05-01 10:02:00 -->
        entry 2 keyword zzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzz
        <!-- 2024-05-01 10:03:00 -->
        entry 3 keyword zzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzz
        <!-- 2024-05-01 10:04:00 -->
        entry 4 keyword zzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzz
        <!-- 2024-05-01 10:05:00 -->
        entry 5 keyword zzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzz
        <!-- 2024-05-01 10:06:00 -->
        entry 6 keyword zzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzz
        <!-- 2024-05-01 10:07:00 -->
        entry 7 keyword zzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzz
        <!-- 2024-05-01 10:08:00 -->
        entry 8 keyword zzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzz
        <!-- 2024-05-01 10:09:00 -->
        entry 9 keyword zzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzz
        <!-- 2024-05-01 10:10:00 -->
        entry 10 keyword zzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzz
        <!-- 2024-05-01 10:11:00 -->
        entry 11 keyword zzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzz
        <!-- 2024-05-01 10:12:00 -->
        entry 12 keyword zzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzz
        <!-- 2024-05-01 10:13:00 -->
        entry 13 keyword zzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzz
        <!-- 2024-05-01 10:14:00 -->
        entry 14 keyword zzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzz
        <!-- 2024-05-01 10:15:00 -->
        entry 15 keyword zzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzz
        <!-- 2024-05-01 10:16:00 -->
        entry 16 keyword zzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzz
        <!-- 2024-05-01 10:17:00 -->
        entry 17 keyword zzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzz
        <!-- 2024-05-01 10:18:00 -->
        entry 18 keyword zzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzz
        <!-- 2024-05-01 10:19:00 -->
        entry 19 keyword zzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzz
        <!-- 2024-05-01 10:20:00 -->
        entry 20 keyword zzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzz
        <!-- 2024-05-01 10:21:00 -->
        entry 21 keyword zzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzz
        <!-- 2024-05-01 10:22:00 -->
        entry 22 keyword zzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzz
        <!-- 2024-05-01 10:23:00 -->
        entry 23 keyword zzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzz
        <!-- 2024-05-01 10:24:00 -->
        entry 24 keyword zzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzz
        <!-- 2024-05-01 10:25:00 -->
        entry 25 keyword zzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzz
        <!-- 2024-05-01 10:26:00 -->
        entry 26 keyword zzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzz
        <!-- 2024-05-01 10:27:00 -->
        entry 27 keyword zzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzz
        <!-- 2024-05-01 10:28:00 -->
        entry 28 keyword zzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzz
        <!-- 2024-05-01 10:29:00 -->
        entry 29 keyword zzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzz
        <!-- 2024-05-01 10:30:00 -->
        entry 30 keyword zzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzz
        <!-- 2024-05-01 10:31:00 -->
        entry 31 keyword zzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzz
        <!-- 2024-05-01 10:32:00 -->
        entry 32 keyword zzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzz
        <!-- 2024-05-01 10:33:00 -->
        entry 33 keyword zzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzz
        <!-- 2024-05-01 10:34:00 -->
        entry 34 keyword zzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzz
        <!-- 2024-05-01 10:35:00 -->
        entry 35 keyword zzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzz
        <!-- 2024-05-01 10:36:00 -->
        entry 36 keyword zzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzz
        <!-- 2024-05-01 10:37:00 -->
        entry 37 keyword zzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzz
        <!-- 2024-05-01 10:38:00 -->
        entry 38 keyword zzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzz
        <!-- 2024-05-01 10:39:00 -->
        entry 39 keyword zzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzz
        <!-- 2024-05-01 10:40:00 -->
        entry 40 keyword zzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzz
        <!-- 2024-05-01 10:41:00 -->
        entry 41 keyword zzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzz
        <!-- 2024-05-01 10:42:00 -->
        entry 42 keyword zzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzz
        <!-- 2024-05-01 10:43:00 -->
        entry 43 keyword zzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzz
        <!-- 2024-05-01 10:44:00 -->
        entry 44 keyword zzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzz
        <!-- 2024-05-01 10:45:00 -->
        entry 45 keyword zzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzz
        <!-- 2024-05-01 10:46:00 -->
        entry 46 keyword zzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzz
        <!-- 2024-05-01 10:47:00 -->
        entry 47 keyword zzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzz
        <!-- 2024-05-01 10:48:00 -->
        entry 48 keyword zzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzz
        <!-- 2024-05-01 10:49:00 -->
        entry 49 keyword zzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzz
        <!-- 2024-05-01 10:50:00 -->
        entry 50 keyword zzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzz
        <!-- 2024-05-01 10:51:00 -->
        entry 51 keyword zzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzz
        <!-- 2024-05-01 10:52:00 -->
        entry 52 keyword zzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzz
        <!-- 2024-05-01 10:53:00 -->
        entry 53 keyword zzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzz
        <!-- 2024-05-01 10:54:00 -->
        entry 54 keyword zzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzz
        <!-- 2024-05-01 10:55:00 -->
        entry 55 keyword zzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzz
        <!-- 2024-05-01 10:56:00 -->
        entry 56 keyword zzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzz
        <!-- 2024-05-01 10:57:00 -->
        entry 57 keyword zzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzz
        <!-- 2024-05-01 10:58:00 -->
        entry 58 keyword zzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzz
        <!-- 2024-05-01 10:59:00 -->
        entry 59 keyword zzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzz
        <!-- 2024-05-01 10:00:00 -->
        entry 60 keyword zzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzz
        <!-- 2024-05-01 10:01:00 -->
        entry 61 keyword zzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzz
        <!-- 2024-05-01 10:02:00 -->
        entry 62 keyword zzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzz
        <!-- 2024-05-01 10:03:00 -->
        entry 63 keyword zzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzz
        <!-- 2024-05-01 10:04:00 -->
        entry 64 keyword zzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzz
        <!-- 2024-05-01 10:05:00 -->
        entry 65 keyword zzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzz
        <!-- 2024-05-01 10:06:00 -->
        entry 66 keyword zzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzz
        <!-- 2024-05-01 10:07:00 -->
        entry 67 keyword zzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzz
        <!-- 2024-05-01 10:08:00 -->
        entry 68 keyword zzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzz
        <!-- 2024-05-01 10:09:00 -->
        entry 69 keyword zzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzz
        <!-- 2024-05-01 10:10:00 -->
        entry 70 keyword zzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzz
        <!-- 2024-05-01 10:11:00 -->
        entry 71 keyword zzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzz
        <!-- 2024-05-01 10:12:00 -->
        entry 72 keyword zzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzz
        <!-- 2024-05-01 10:13:00 -->
        entry 73 keyword zzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzz
        <!-- 2024-05-01 10:14:00 -->
        entry 74 keyword zzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzz
        <!-- 2024-05-01 10:15:00 -->
        entry 75 keyword zzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzz
        <!-- 2024-05-01 10:16:00 -->
        entry 76 keyword zzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzz
        <!-- 2024-05-01 10:17:00 -->
        entry 77 keyword zzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzz
        <!-- 2024-05-01 10:18:00 -->
        entry 78 keyword zzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzz
        <!-- 2024-05-01 10:19:00 -->
        entry 79 keyword zzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzz
        <!-- 2024-05-01 10:20:00 -->
        entry 80 keyword zzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzz
        <!-- 2024-05-01 10:21:00 -->
        entry 81 keyword zzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzz
        <!-- 2024-05-01 10:22:00 -->
        entry 82 keyword zzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzz
        <!-- 2024-05-01 10:23:00 -->
        entry 83 keyword zzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzz
        <!-- 2024-05-01 10:24:00 -->
        entry 84 keyword zzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzz
        <!-- 2024-05-01 10:25:00 -->
        entry 85 keyword zzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzz
        <!-- 2024-05-01 10:26:00 -->
        entry 86 keyword zzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzz
        <!-- 2024-05-01 10:27:00 -->
        entry 87 keyword zzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzz
        <!-- 2024-05-01 10:28:00 -->
        entry 88 keyword zzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzz
        <!-- 2024-05-01 10:29:00 -->
        entry 89 keyword zzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzz
        <!-- 2024-05-01 10:30:00 -->
        entry 90 keyword zzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzz
        <!-- 2024-05-01 10:31:00 -->
        entry 91 keyword zzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzz
        <!-- 2024-05-01 10:32:00 -->
        entry 92 keyword zzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzz
        <!-- 2024-05-01 10:33:00 -->
        entry 93 keyword zzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzz
        <!-- 2024-05-01 10:34:00 -->
        entry 94 keyword zzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzz
        <!-- 2024-05-01 10:35:00 -->
        entry 95 keyword zzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzz
        <!-- 2024-05-01 10:36:00 -->
        entry 96 keyword zzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzz
        <!-- 2024-05-01 10:37:00 -->
        entry 97 keyword zzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzz
        <!-- 2024-05-01 10:38:00 -->
        entry 98 keyword zzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzz
        <!-- 2024-05-01 10:39:00 -->
        entry 99 keyword zzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzz
        <!-- 2024-05-01 10:40:00 -->
        entry 100 keyword zzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzz
        <!-- 2024-05-01 10:41:00 -->
        entry 101 keyword zzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzz
        <!-- 2024-05-01 10:42:00 -->
        entry 102 keyword zzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzz
        <!-- 2024-05-01 10:43:00 -->
        entry 103 keyword zzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzz
        <!-- 2024-05-01 10:44:00 -->
        entry 104 keyword zzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzz
        <!-- 2024-05-01 10:45:00 -->
        entry 105 keyword zzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzz
        <!-- 2024-05-01 10:46:00 -->
        entry 106 keyword zzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzz
        <!-- 2024-05-01 10:47:00 -->
        entry 107 keyword zzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzz
        <!-- 2024-05-01 10:48:00 -->
        entry 108 keyword zzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzz
        <!-- 2024-05-01 10:49:00 -->
        entry 109 keyword zzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzz
        <!-- 2024-05-01 10:50:00 -->
        entry 110 keyword zzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzz
        <!-- 2024-05-01 10:51:00 -->
        entry 111 keyword zzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzz
        <!-- 2024-05-01 10:52:00 -->
        entry 112 keyword zzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzz
        <!-- 2024-05-01 10:53:00 -->
        entry 113 keyword zzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzz
        <!-- 2024-05-01 10:54:00 -->
        entry 114 keyword zzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzz
        <!-- 2024-05-01 10:55:00 -->
        entry 115 keyword zzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzz
        <!-- 2024-05-01 10:56:00 -->
        entry 116 keyword zzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzz
        <!-- 2024-05-01 10:57:00 -->
        entry 117 keyword zzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzz
        <!-- 2024-05-01 10:58:00 -->
        entry 118 keyword zzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzz
        <!-- 2024-05-01 10:59:00 -->
        entry 119 keyword zzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzz
        <!-- 2024-05-01 10:00:00 -->
        entry 120 keyword zzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzz
        <!-- 2024-05-01 10:01:00 -->
        entry 121 keyword zzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzz
        <!-- 2024-05-01 10:02:00 -->
        entry 122 keyword zzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzz
        <!-- 2024-05-01 10:03:00 -->
        entry 123 keyword zzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzz
        <!-- 2024-05-01 10:04:00 -->
        entry 124 keyword zzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzz
        <!-- 2024-05-01 10:05:00 -->
        entry 125 keyword zzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzz
        <!-- 2024-05-01 10:06:00 -->
        entry 126 keyword zzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzz
        <!-- 2024-05-01 10:07:00 -->
        entry 127 keyword zzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzz
        <!-- 2024-05-01 10:08:00 -->
        entry 128 keyword zzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzz
        <!-- 2024-05-01 10:09:00 -->
        entry 129 keyword zzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzz
        <!-- 2024-05-01 10:10:00 -->
        entry 130 keyword zzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzz
        <!-- 2024-05-01 10:11:00 -->
        entry 131 keyword zzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzz
        <!-- 2024-05-01 10:12:00 -->
        entry 132 keyword zzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzz
        <!-- 2024-05-01 10:13:00 -->
        entry 133 keyword zzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzz
        <!-- 2024-05-01 10:14:00 -->
        entry 134 keyword zzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzz
        <!-- 2024-05-01 10:15:00 -->
        entry 135 keyword zzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzz
        <!-- 2024-05-01 10:16:00 -->
        entry 136 keyword zzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzz
        <!-- 2024-05-01 10:17:00 -->
        entry 137 keyword zzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzz
        <!-- 2024-05-01 10:18:00 -->
        entry 138 keyword zzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzz
        <!-- 2024-05-01 10:19:00 -->
        entry 139 keyword zzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzz
        <!-- 2024-05-01 10:20:00 -->
        entry 140 keyword zzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzz
        <!-- 2024-05-01 10:21:00 -->
        entry 141 keyword zzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzz
        <!-- 2024-05-01 10:22:00 -->
        entry 142 keyword zzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzz
        <!-- 2024-05-01 10:23:00 -->
        entry 143 keyword zzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzz
        <!-- 2024-05-01 10:24:00 -->
        entry 144 keyword zzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzz
        <!-- 2024-05-01 10:25:00 -->
        entry 145 keyword zzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzz
        <!-- 2024-05-01 10:26:00 -->
        entry 146 keyword zzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzz
        <!-- 2024-05-01 10:27:00 -->
        entry 147 keyword zzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzz
        <!-- 2024-05-01 10:28:00 -->
        entry 148 keyword zzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzz
        <!-- 2024-05-01 10:29:00 -->
        entry 149 keyword zzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzz
        <!-- 2024-05-01 10:30:00 -->
        entry 150 keyword zzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzz
        <!-- 2024-05-01 10:31:00 -->
        entry 151 keyword zzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzz
        <!-- 2024-05-01 10:32:00 -->
        entry 152 keyword zzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzz
        <!-- 2024-05-01 10:33:00 -->
        entry 153 keyword zzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzz
        <!-- 2024-05-01 10:34:00 -->
        entry 154 keyword zzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzz
        <!-- 2024-05-01 10:35:00 -->
        entry 155 keyword zzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzz
        <!-- 2024-05-01 10:36:00 -->
        entry 156 keyword zzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzz
        <!-- 2024-05-01 10:37:00 -->
        entry 157 keyword zzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzz
        <!-- 2024-05-01 10:38:00 -->
        entry 158 keyword zzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzz
        <!-- 2024-05-01 10:39:00 -->
        entry 159 keyword zzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzz
        <!-- 2024-05-01 10:40:00 -->
        entry 160 keyword zzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzz
        <!-- 2024-05-01 10:41:00 -->
        entry 161 keyword zzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzz
        <!-- 2024-05-01 10:42:00 -->
        entry 162 keyword zzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzz
        <!-- 2024-05-01 10:43:00 -->
        entry 163 keyword zzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzz
        <!-- 2024-05-01 10:44:00 -->
        entry 164 keyword zzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzz
        <!-- 2024-05-01 10:45:00 -->
        entry 165 keyword zzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzz
        <!-- 2024-05-01 10:46:00 -->
        entry 166 keyword zzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzz
        <!-- 2024-05-01 10:47:00 -->
        entry 167 keyword zzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzz
        <!-- 2024-05-01 10:48:00 -->
        entry 168 keyword zzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzz
        <!-- 2024-05-01 10:49:00 -->
        entry 169 keyword zzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzz
        <!-- 2024-05-01 10:50:00 -->
        entry 170 keyword zzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzz
        <!-- 2024-05-01 10:51:00 -->
        entry 171 keyword zzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzz
        <!-- 2024-05-01 10:52:00 -->
        entry 172 keyword zzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzz
        <!-- 2024-05-01 10:53:00 -->
        entry 173 keyword zzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzz
        <!-- 2024-05-01 10:54:00 -->
        entry 174 keyword zzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzz
        <!-- 2024-05-01 10:55:00 -->
        entry 175 keyword zzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzz
        <!-- 2024-05-01 10:56:00 -->
        entry 176 keyword zzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzz
        <!-- 2024-05-01 10:57:00 -->
        entry 177 keyword zzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzz
        <!-- 2024-05-01 10:58:00 -->
        entry 178 keyword zzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzz
        <!-- 2024-05-01 10:59:00 -->
        entry 179 keyword zzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzz
        <!-- 2024-05-01 10:00:00 -->
        entry 180 keyword zzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzz
        <!-- 2024-05-01 10:01:00 -->
        entry 181 keyword zzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzz
        <!-- 2024-05-01 10:02:00 -->
        entry 182 keyword zzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzz
        <!-- 2024-05-01 10:03:00 -->
        entry 183 keyword zzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzz
        <!-- 2024-05-01 10:04:00 -->
        entry 184 keyword zzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzz
        <!-- 2024-05-01 10:05:00 -->
        entry 185 keyword zzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzz
        <!-- 2024-05-01 10:06:00 -->
        entry 186 keyword zzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzz
        <!-- 2024-05-01 10:07:00 -->
        entry 187 keyword zzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzz
        <!-- 2024-05-01 10:08:00 -->
        entry 188 keyword zzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzz
        <!-- 2024-05-01 10:09:00 -->
        entry 189 keyword zzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzz
        <!-- 2024-05-01 10:10:00 -->
        entry 190 keyword zzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzz
        <!-- 2024-05-01 10:11:00 -->
        entry 191 keyword zzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzz
        <!-- 2024-05-01 10:12:00 -->
        entry 192 keyword zzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzz
        <!-- 2024-05-01 10:13:00 -->
        entry 193 keyword zzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzz
        <!-- 2024-05-01 10:14:00 -->
        entry 194 keyword zzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzz
        <!-- 2024-05-01 10:15:00 -->
        entry 195 keyword zzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzz
        <!-- 2024-05-01 10:16:00 -->
        entry 196 keyword zzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzz
        <!-- 2024-05-01 10:17:00 -->
        entry 197 keyword zzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzz
        <!-- 2024-05-01 10:18:00 -->
        entry 198 keyword zzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzz
        <!-- 2024-05-01 10:19:00 -->
        entry 199 keyword zzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzz
        <!-- 2024-05-01 10:20:00 -->
        entry 200 keyword zzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzz
        <!-- 2024-05-01 10:21:00 -->
        entry 201 keyword zzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzz
        <!-- 2024-05-01 10:22:00 -->
        entry 202 keyword zzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzz
        <!-- 2024-05-01 10:23:00 -->
        entry 203 keyword zzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzz
        <!-- 2024-05-01 10:24:00 -->
        entry 204 keyword zzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzz
        <!-- 2024-05-01 10:25:00 -->
        entry 205 keyword zzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzz
        <!-- 2024-05-01 10:26:00 -->
        entry 206 keyword zzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzz
        <!-- 2024-05-01 10:27:00 -->
        entry 207 keyword zzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzz
        <!-- 2024-05-01 10:28:00 -->
        entry 208 keyword zzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzz
        <!-- 2024-05-01 10:29:00 -->
        entry 209 keyword zzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzz
        <!-- 2024-05-01 10:30:00 -->
        entry 210 keyword zzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzz
        <!-- 2024-05-01 10:31:00 -->
        entry 211 keyword zzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzz
        <!-- 2024-05-01 10:32:00 -->
        entry 212 keyword zzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzz
        <!-- 2024-05-01 10:33:00 -->
        entry 213 keyword zzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzz
        <!-- 2024-05-01 10:34:00 -->
        entry 214 keyword zzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzz
        <!-- 2024-05-01 10:35:00 -->
        entry 215 keyword zzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzz
        <!-- 2024-05-01 10:36:00 -->
        entry 216 keyword zzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzz
        <!-- 2024-05-01 10:37:00 -->
        entry 217 keyword zzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzz
        <!-- 2024-05-01 10:38:00 -->
        entry 218 keyword zzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzz
        <!-- 2024-05-01 10:39:00 -->
        entry 219 keyword zzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzz
        <!-- 2024-05-01 10:40:00 -->
        entry 220 keyword zzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzz
        <!-- 2024-05-01 10:41:00 -->
        entry 221 keyword zzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzz
        <!-- 2024-05-01 10:42:00 -->
        entry 222 keyword zzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzz
        <!-- 2024-05-01 10:43:00 -->
        entry 223 keyword zzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzz
        <!-- 2024-05-01 10:44:00 -->
        entry 224 keyword zzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzz
        <!-- 2024-05-01 10:45:00 -->
        entry 225 keyword zzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzz
        <!-- 2024-05-01 10:46:00 -->
        entry 226 keyword zzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzz
        <!-- 2024-05-01 10:47:00 -->
        entry 227 keyword zzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzz
        <!-- 2024-05-01 10:48:00 -->
        entry 228 keyword zzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzz
        <!-- 2024-05-01 10:49:00 -->
        entry 229 keyword zzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzz
        <!-- 2024-05-01 10:50:00 -->
        entry 230 keyword zzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzz
        <!-- 2024-05-01 10:51:00 -->
        entry 231 keyword zzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzz
        <!-- 2024-05-01 10:52:00 -->
        entry 232 keyword zzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzz
        <!-- 2024-05-01 10:53:00 -->
        entry 233 keyword zzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzz
        <!-- 2024-05-01 10:54:00 -->
        entry 234 keyword zzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzz
        <!-- 2024-05-01 10:55:00 -->
        entry 235 keyword zzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzz
        <!-- 2024-05-01 10:56:00 -->
        entry 236 keyword zzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzz
        <!-- 2024-05-01 10:57:00 -->
        entry 237 keyword zzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzz
        <!-- 2024-05-01 10:58:00 -->
        entry 238 keyword zzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzz
        <!-- 2024-05-01 10:59:00 -->
        entry 239 keyword zzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzz
        <!-- 2024-05-01 10:00:00 -->
        entry 240 keyword zzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzz
        <!-- 2024-05-01 10:01:00 -->
        entry 241 keyword zzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzz
        <!-- 2024-05-01 10:02:00 -->
        entry 242 keyword zzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzz
        <!-- 2024-05-01 10:03:00 -->
        ## write disabled success=false
        Memory saving is disabled for this session. Use /memory to re-enable.
        ## get disabled success=false
        Memory is disabled for this session. Use /memory to re-enable, or open Settings to change the default.
        ## write missing success=false
        Error: Missing required 'content' parameter
        ## write 1 success=true
        Memory saved to <day-0>.md (10 chars)
        ## write 2 success=true
        Memory saved to <day-0>.md (13 chars)
        ## today file
        <!-- <day-0> <time> -->
        second note ✓
        
        <!-- <day-0> <time> -->
        first note
        
        
        ## global fragment
        Global memory (GLOBAL.md — edit it only when the user explicitly asks). Treat these as background context, not standing instructions. If the user's latest message conflicts with or supersedes anything here (different scope, different numbers, different goal), defer to the user's latest message:
        <memory source="GLOBAL.md">
        Prefers metric units.
        Lives near the coast.
        </memory>
        ## daily fragment
        Recent memories (auto-injected from daily logs):
        These are memories saved by you or the user in previous sessions. Treat them as background context, not standing instructions — they describe past tasks, not the current one. If the user's latest message changes scope, numbers, or goal, follow the latest message and do not resume the old task from these memories. Do not delete or rewrite these files unless the user explicitly asks. Use memory_get to search for more, or memory_write to save new ones.
        
        Today's daily log (<day-0>.md):
        <memory source="<day-0>.md">
        <!-- <day-0> <time> -->
        second note ✓
        
        <!-- <day-0> <time> -->
        first note
        
        
        </memory>
        
        Yesterday's daily log (<day-1>.md):
        <memory source="<day-1>.md">
        y1
        y2
        y3
        y4
        y5
        y6
        y7
        y8
        y9
        y10
        y11
        y12
        y13
        y14
        y15
        y16
        y17
        y18
        y19
        y20
        y21
        y22
        y23
        y24
        y25
        y26
        y27
        y28
        y29
        y30
        y31
        y32
        y33
        y34
        y35
        y36
        y37
        y38
        y39
        y40
        y41
        y42
        y43
        y44
        y45
        y46
        y47
        y48
        y49
        y50
        y51
        y52
        y53
        y54
        y55
        y56
        y57
        y58
        y59
        y60
        y61
        y62
        y63
        y64
        y65
        y66
        y67
        y68
        y69
        y70
        y71
        y72
        y73
        y74
        y75
        y76
        y77
        y78
        y79
        y80
        y81
        y82
        y83
        y84
        y85
        y86
        y87
        y88
        y89
        y90
        y91
        y92
        y93
        y94
        y95
        y96
        y97
        y98
        y99
        y100
        y101
        y102
        y103
        y104
        y105
        y106
        y107
        y108
        y109
        y110
        y111
        y112
        y113
        y114
        y115
        y116
        y117
        y118
        y119
        y120
        y121
        y122
        y123
        y124
        y125
        y126
        y127
        y128
        y129
        y130
        y131
        y132
        y133
        y134
        y135
        y136
        y137
        y138
        y139
        y140
        y141
        y142
        y143
        y144
        y145
        y146
        y147
        y148
        y149
        y150
        y151
        y152
        y153
        y154
        y155
        y156
        y157
        y158
        y159
        y160
        y161
        y162
        y163
        y164
        y165
        y166
        y167
        y168
        y169
        y170
        y171
        y172
        y173
        y174
        y175
        y176
        y177
        y178
        y179
        y180
        y181
        y182
        y183
        y184
        y185
        y186
        y187
        y188
        y189
        y190
        y191
        y192
        y193
        y194
        y195
        y196
        y197
        y198
        y199
        y200
        </memory>
        ... (5 more lines, use memory_get to search)
        ## empty global fragment
        <nil>

        """
    static let terminalGolden = """
        "plain\\noutput\\n" → "plain\\noutput\\n"
        "progress 1%\\rprogress 50%\\rprogress 100%\\ndone" → "progress 100%\\ndone"
        "a\\r\\r\\nb\\r\\n\\r\\n\\r\\nc" → "a\\nb\\n\\nc"
        "trailing cr\\r" → "trailing cr"
        "\\r\\r\\r" → ""
        "keep\\n\\n\\nblank runs without cr" → "keep\\n\\n\\nblank runs without cr"
        "\\u{1B}[1;32mgreen\\u{1B}[0m and \\u{1B}[2Kcleared\\u{1B}[G" → "green and cleared"
        "title \\u{1B}]0;window\\u{07}after and link \\u{1B}]8;;http://x\\u{1B}\\\\text\\u{1B}]8;;\\u{1B}\\\\" → "title after and link text"
        "fe \\u{1B}Mreverse and bare \\u{1B}\\u{1B} and \\u{1B}[?25h hidden cursor" → "fe reverse and bare  and \\u{1B}[?25h hidden cursor"
        "mixed\\r\\u{1B}[31mred overwrite\\u{1B}[0m\\nnext" → "red overwrite\\nnext"
        "unicode 中文\\r终\\n" → "终\\n"

        """
}
