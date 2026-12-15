import Foundation

@main struct ArchiveHarness {
    static func packet(_ entries: [SkillArchive.Entry]) -> Data {
        var result = Data("SKA1".utf8)
        func number(_ value: Int) { for shift in stride(from: 0, to: 32, by: 8) { result.append(UInt8((value >> shift) & 255)) } }
        number(entries.count)
        for entry in entries {
            number(entry.name.utf8.count); number(entry.data.count)
            result.append(contentsOf: entry.name.utf8); result.append(entry.data)
        }
        return result
    }
    static func main() throws {
        let directory = URL(fileURLWithPath: CommandLine.arguments[1])
        let lines = try String(contentsOf: directory.appendingPathComponent("manifest.tsv"), encoding: .utf8).split(separator: "\n")
        for line in lines {
            let fields = line.split(separator: "\t"), name = String(fields[0])
            let data = try Data(contentsOf: directory.appendingPathComponent(name + ".zip"))
            if fields[1] == "error" {
                do { _ = try SkillArchive.decode(data); fatalError("Accepted \(name)") } catch { }
            } else {
                let entries = try SkillArchive.decode(data)
                let expected = try Data(contentsOf: directory.appendingPathComponent(name + ".packet"))
                precondition(packet(entries) == expected, name)
                let written = try SkillArchive.encode(files: entries.map { ($0.name, $0.data) })
                let roundTrip = try SkillArchive.decode(written)
                precondition(packet(roundTrip) == expected, name)
                try written.write(to: directory.appendingPathComponent(name + ".swift.zip"))
            }
        }
        if CommandLine.arguments.count > 2 {
            let packages = try FileManager.default.contentsOfDirectory(at: URL(fileURLWithPath: CommandLine.arguments[2]), includingPropertiesForKeys: nil).filter { $0.pathExtension == "zip" }
            for url in packages {
                let entries = try SkillArchive.decode(Data(contentsOf: url))
                precondition(entries.contains { $0.name == "SKILL.md" && !$0.data.isEmpty })
            }
            print("Swift: \(packages.count) catalog archives passed")
        }
        print("Swift: \(lines.count) shared archive cases passed")
    }
}
