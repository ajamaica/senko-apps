#if DEBUG && targetEnvironment(simulator)
import Foundation

/// With `--uitest-files`, Home opens the browser on a throwaway host folder, so UI tests get a
/// known listing without booting the runtime or touching a person's files.
enum FileBrowserUITestFixture {
    static let root: URL? = ProcessInfo.processInfo.arguments.contains("--uitest-files") ? seed() : nil

    private static func seed() -> URL? {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("uitest-files", isDirectory: true)
        let home = root.appendingPathComponent("var/senko", isDirectory: true)
        do {
            try? fm.removeItem(at: root)
            for folder in ["a", "notes", "project/src"] {
                try fm.createDirectory(at: home.appendingPathComponent(folder), withIntermediateDirectories: true)
            }
            let files = ["README.md", "build.sh", "photo.png", "report.pdf",
                         "A long quarterly planning document that needs truncating in the middle of the row.txt"]
            for file in files { try Data("fixture\n".utf8).write(to: home.appendingPathComponent(file)) }
            try fm.createSymbolicLink(at: home.appendingPathComponent("latest"),
                                      withDestinationURL: home.appendingPathComponent("project"))
            return root
        } catch {
            return nil
        }
    }
}
#endif
