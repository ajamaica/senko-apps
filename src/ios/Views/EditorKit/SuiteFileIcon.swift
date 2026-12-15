import Foundation

/// The file-type icon for a file or folder name: Files' rows and Code's tree share it. `symbol` is the filled folder
/// for a folder (rows draw outlines through `outline`) and a kind's glyph for a file.
enum SuiteFileIcon {
    static func symbol(fileName: String, directory: Bool) -> String {
        directory ? "folder.fill" : FileKind(fileName: fileName).symbol
    }

    /// The outline form a row draws.
    static func outline(fileName: String, directory: Bool) -> String {
        let symbol = symbol(fileName: fileName, directory: directory)
        return symbol.hasSuffix(".fill") ? String(symbol.dropLast(".fill".count)) : symbol
    }
}

/// Coarse kinds used for row icons.
enum FileKind: Equatable {
    case text, shell, python, code, image, audio, video, archive, pdf, other

    init(fileName: String) {
        let ext = (fileName as NSString).pathExtension.lowercased()
        switch ext {
        case "md", "markdown", "txt", "log", "json", "xml", "yaml", "yml", "toml", "ini", "conf", "cfg", "csv", "tsv",
             "rtf", "env", "diff", "patch": self = .text
        case "sh", "bash", "zsh", "fish", "command": self = .shell
        case "py", "pyw", "pyi", "ipynb": self = .python
        case "swift", "c", "cc", "cpp", "cxx", "h", "hh", "hpp", "m", "mm", "js", "mjs", "cjs", "ts", "tsx", "jsx",
             "go", "rs", "java", "kt", "kts", "rb", "php", "pl", "lua", "r", "sql", "css", "scss", "less", "html",
             "htm", "vue", "svelte", "dart", "ex", "exs", "erl", "hs", "ml", "scala", "clj", "groovy", "gradle":
            self = .code
        case "png", "jpg", "jpeg", "gif", "heic", "heif", "webp", "bmp", "tif", "tiff", "svg", "ico": self = .image
        case "mp3", "m4a", "wav", "aac", "flac", "ogg", "opus", "aif", "aiff", "caf": self = .audio
        case "mp4", "mov", "m4v", "mkv", "webm", "avi", "3gp": self = .video
        case "zip", "tar", "gz", "tgz", "bz2", "xz", "7z", "rar", "zst", "apk", "deb": self = .archive
        case "pdf": self = .pdf
        default: self = .other
        }
    }

    var symbol: String {
        switch self {
        case .text: "doc.text"
        case .shell: "terminal"
        case .python: "chevron.left.forwardslash.chevron.right"
        case .code: "curlybraces"
        case .image: "photo"
        case .audio: "music.note"
        case .video: "film"
        case .archive: "doc.zipper"
        case .pdf: "doc.richtext"
        case .other: "doc"
        }
    }
}
