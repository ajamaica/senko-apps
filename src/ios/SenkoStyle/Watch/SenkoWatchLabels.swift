#if os(watchOS)
import SwiftUI

/// A row's content: an ember symbol and a title that wraps.
struct SenkoWatchTaskLabel: View {
    let title: String
    let icon: String

    var body: some View {
        HStack(spacing: SenkoSpace.s10) {
            Image(systemName: icon)
                .senkoType(.body)
                .foregroundStyle(SenkoColor.ember)
                .frame(width: SenkoIconSize.large)
                .accessibilityHidden(true)
            Text(title)
                .senkoType(.body)
                .foregroundStyle(SenkoColor.ink)
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: SenkoSpace.s0)
        }
    }
}

/// A short status line: something the wearer should know, not act on. `alert` is for a failure.
struct SenkoWatchNote: View {
    enum Tone { case quiet, alert }

    let text: String
    let icon: String
    var tone = Tone.quiet

    var body: some View {
        // A Label keeps its title on one line here; the note has to wrap.
        HStack(alignment: .firstTextBaseline, spacing: SenkoSpace.s6) {
            Image(systemName: icon).accessibilityHidden(true)
            Text(text).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: SenkoSpace.s0)
        }
        .senkoType(.footnote)
        .foregroundStyle(tone == .alert ? SenkoColor.ember : SenkoColor.secondary)
    }
}

#Preview {
    VStack(alignment: .leading) {
        SenkoWatchTaskLabel(title: "Recent chats", icon: "clock.arrow.circlepath")
        SenkoWatchNote(text: "iPhone out of reach. Showing the last update.", icon: "iphone.slash")
        SenkoWatchNote(text: "Couldn’t confirm delivery.", icon: "exclamationmark.circle", tone: .alert)
    }
}
#endif
