import SwiftUI

/// The standard Senko settings row for the sync screens: an 18 pt ember icon,
/// a title and an optional detail line, at least 48 pt tall.
struct SyncRowLabel: View {
    let title: String
    let icon: String
    var detail: String?
    var value: String?
    var tint: Color = SenkoColor.ember
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        HStack(spacing: 14) {
            SenkoRowGlyph(icon).foregroundStyle(tint).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text(title).foregroundStyle(SenkoColor.ink).fixedSize(horizontal: false, vertical: true)
                if let detail {
                    Text(detail).senkoType(.body).foregroundStyle(SenkoColor.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                // Large text: the value goes under the title instead of squeezing it.
                if let value, typeSize.isAccessibilitySize {
                    Text(value).foregroundStyle(SenkoColor.secondary).fixedSize(horizontal: false, vertical: true)
                }
            }
            if let value, !typeSize.isAccessibilitySize {
                Spacer(minLength: 12)
                Text(value).foregroundStyle(SenkoColor.secondary).multilineTextAlignment(.trailing)
            }
        }
        .frame(minHeight: 48)
        .accessibilityElement(children: .combine)
    }
}

/// A label/value row with an icon.
struct SyncFactRow: View {
    let title: String
    let icon: String
    let value: String
    var valueColor: Color = SenkoColor.secondary
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        HStack(spacing: 14) {
            SenkoRowGlyph(icon).foregroundStyle(SenkoColor.ember).accessibilityHidden(true)
            if typeSize.isAccessibilitySize {
                VStack(alignment: .leading, spacing: 3) {
                    Text(title).foregroundStyle(SenkoColor.ink).fixedSize(horizontal: false, vertical: true)
                    Text(value).foregroundStyle(valueColor).fixedSize(horizontal: false, vertical: true)
                }
            } else {
                Text(title).foregroundStyle(SenkoColor.ink)
                Spacer(minLength: 12)
                Text(value).foregroundStyle(valueColor).multilineTextAlignment(.trailing)
            }
        }
        .frame(minHeight: 48)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title)
        .accessibilityValue(value)
    }
}

/// An icon-led notice line for warnings and problems.
struct SyncNotice: View {
    enum Tone { case info, warning, problem }
    let text: String
    var tone: Tone = .info

    var body: some View {
        Label {
            Text(text).senkoType(.body).foregroundStyle(SenkoColor.ink).fixedSize(horizontal: false, vertical: true)
        } icon: {
            Image(systemName: symbol).foregroundStyle(color)
        }
        .padding(.vertical, 4)
    }

    private var symbol: String {
        switch tone {
        case .info: return "info.circle"
        case .warning: return "exclamationmark.triangle"
        case .problem: return "exclamationmark.octagon"
        }
    }

    private var color: Color {
        switch tone {
        case .info: return SenkoColor.secondary
        case .warning: return SenkoColor.ember
        case .problem: return SenkoColor.error
        }
    }
}

enum SyncText {
    /// "Just now" under a minute, else a short relative time.
    static func relative(_ date: Date?, now: Date = Date()) -> String {
        guard let date else { return AppLocalized("Never") }
        if abs(now.timeIntervalSince(date)) < 60 { return AppLocalized("Just now") }
        let formatter = RelativeDateTimeFormatter()
        formatter.unitsStyle = .short
        return formatter.localizedString(for: date, relativeTo: now)
    }

    /// Time left until `date`, e.g. "2 hr, 5 min".
    static func remaining(until date: Date, now: Date = Date()) -> String {
        let formatter = DateComponentsFormatter()
        formatter.unitsStyle = .short
        formatter.allowedUnits = [.day, .hour, .minute, .second]
        formatter.maximumUnitCount = 2
        return formatter.string(from: max(1, date.timeIntervalSince(now))) ?? ""
    }

    static func count(_ value: Int) -> String {
        value.formatted(.number)
    }

    static func categoryTitle(_ category: UploadPolicy.Category) -> String {
        switch category {
        case .chatSessions: return AppLocalized("Conversations")
        case .sessionFiles: return AppLocalized("Conversation files")
        case .skills: return AppLocalized("Skills")
        case .providers: return AppLocalized("AI providers")
        case .envVars: return AppLocalized("Environment variables")
        case .memory: return AppLocalized("Memory")
        case .mcpServers: return AppLocalized("Connected services")
        case .soul: return AppLocalized("Assistant identity")
        }
    }

    /// An upload-category raw value from another device; unknown values are
    /// shown as sent.
    static func categoryTitle(rawValue: String) -> String {
        UploadPolicy.Category(rawValue: rawValue).map(categoryTitle) ?? rawValue
    }

    static func network(_ network: SyncCore.NetworkClass) -> String {
        switch network {
        case .wifi: return AppLocalized("Wi-Fi")
        case .cellular: return AppLocalized("Cellular")
        case .other: return AppLocalized("Other")
        }
    }

    static func eta(_ eta: SyncETA) -> String {
        switch eta {
        case .done: return AppLocalized("Done")
        case .unknown: return "—"
        case .underMinute: return AppLocalized("Less than a minute")
        case .minutes(let n): return String(format: AppLocalized("About %lld min"), Int64(n))
        case .hours(let n): return String(format: AppLocalized("About %lld hr"), Int64(n))
        case .days(let n): return String(format: AppLocalized("About %lld days"), Int64(n))
        }
    }

    static func phase(_ phase: MigrationPhase) -> String {
        switch phase {
        case .detect, .v1FullFetch: return AppLocalized("Getting ready")
        case .v2ZonesCreate: return AppLocalized("Preparing iCloud")
        case .v2InitialPush: return AppLocalized("Uploading history")
        case .v1ZoneDelete: return AppLocalized("Removing the old copy")
        case .lock, .completed: return AppLocalized("Finishing")
        }
    }

    static func status(_ status: MigrationStatus) -> String {
        switch status {
        case .pending: return AppLocalized("Waiting to start")
        case .inProgress: return AppLocalized("In progress")
        case .completed: return AppLocalized("Done")
        case .failed: return AppLocalized("Failed")
        }
    }
}
