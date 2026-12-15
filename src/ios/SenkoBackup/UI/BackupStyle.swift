import SwiftUI

extension BackupCategory {
    var displayName: String {
        switch self {
        case .chats: return AppLocalized("Chats")
        case .sharedFiles: return AppLocalized("Shared files")
        case .skills: return AppLocalized("Skills")
        case .memory: return AppLocalized("Memory")
        case .providers: return AppLocalized("AI providers")
        case .mcpServers: return AppLocalized("Connected services")
        case .voiceCorrections: return AppLocalized("Voice corrections")
        case .environmentVariables: return AppLocalized("Environment variables")
        }
    }

    var symbol: String {
        switch self {
        case .chats: return "bubble.left.and.bubble.right"
        case .sharedFiles: return "folder"
        case .skills: return "puzzlepiece.extension"
        case .memory: return "brain.head.profile"
        case .providers: return "cpu"
        case .mcpServers: return "point.3.connected.trianglepath.dotted"
        case .voiceCorrections: return "waveform"
        case .environmentVariables: return "terminal"
        }
    }
}

/// A category glyph in the plain ink icon column used by every other Settings list.
struct BackupCategoryBadge: View {
    let category: BackupCategory
    var body: some View {
        SenkoRowGlyph(category.symbol, size: SenkoIconSize.inline, width: .settings, square: true)
            .foregroundStyle(SenkoColor.ink)
            .accessibilityHidden(true)
    }
}

/// The standard Senko settings row: ember icon, title, optional detail.
struct BackupRowLabel: View {
    let title: String
    let icon: String
    var detail: String?
    var tint: Color = SenkoColor.ember
    var body: some View {
        HStack(spacing: 14) {
            SenkoRowGlyph(icon).foregroundStyle(tint).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text(title).foregroundStyle(SenkoColor.ink).fixedSize(horizontal: false, vertical: true)
                if let detail {
                    Text(detail).senkoType(.body).foregroundStyle(SenkoColor.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .frame(minHeight: 44)
    }
}

/// A label/value row for summaries.
struct BackupFactRow: View {
    let label: String
    let value: String
    var valueColor: Color = SenkoColor.secondary

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text(label).foregroundStyle(SenkoColor.ink)
            Spacer(minLength: 12)
            Text(value).foregroundStyle(valueColor).multilineTextAlignment(.trailing)
        }
        .accessibilityElement(children: .combine)
    }
}

/// An icon-led notice line, used for warnings and failures.
struct BackupNotice: View {
    enum Tone { case warning, problem, info }
    let text: String
    var tone: Tone = .warning

    var body: some View {
        Label {
            Text(text).foregroundStyle(SenkoColor.ink).fixedSize(horizontal: false, vertical: true)
        } icon: {
            Image(systemName: tone == .problem ? "exclamationmark.octagon" : tone == .warning ? "exclamationmark.triangle" : "info.circle")
                .foregroundStyle(tone == .problem ? SenkoColor.error : tone == .warning ? SenkoColor.warning : SenkoColor.secondary)
        }
    }
}

enum BackupFormatting {
    static func bytes(_ count: Int64) -> String { ByteCountFormatter.string(fromByteCount: count, countStyle: .file) }

    static func date(_ date: Date) -> String { date.formatted(date: .abbreviated, time: .shortened) }

    static func duration(_ seconds: TimeInterval) -> String { BackupExporter.duration(seconds) }
}
