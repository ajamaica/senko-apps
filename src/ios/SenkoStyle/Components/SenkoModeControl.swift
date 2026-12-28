import SwiftUI

/// Shared by Voice and the Office/Production libraries. These are modes inside a workspace.
struct SenkoMode<Value: Hashable>: Identifiable {
    let id: Value
    let title: String
    let symbol: String
    var accessibilityID = ""
    /// Draws the ember Senko mark instead of `symbol` (a Senko surface's mode, such as Code's Senko tab).
    var senkoMark = false
}

/// The last mode each switcher showed, keyed by its modes. Production builds a new switcher inside each
/// segment's screen, so a switcher that appears for another mode slides its pill over from here.
@MainActor private var senkoModeMemory: [String: AnyHashable] = [:]

struct SenkoModeControl<Value: Hashable>: View {
    let modes: [SenkoMode<Value>]
    @Binding var selection: Value
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.senkoReduceMotion) private var reduceMotion
    /// The selection pill slides between modes instead of jumping.
    @Namespace private var pill
    /// Where the pill is drawn; nil follows `selection`.
    @State private var shown: Value?
    #if targetEnvironment(macCatalyst)
    @State private var hoveredID: Value?
    #endif
    private var pillValue: Value { shown ?? selection }
    private var memoryKey: String { modes.map { "\($0.id)" }.joined(separator: "|") }

    var body: some View {
        HStack(spacing: SenkoSpace.s4) {
            ForEach(modes) { mode in
                Button {
                    withSenkoAnimation(.emphasized, reduceMotion: reduceMotion) { selection = mode.id }
                } label: {
                    VStack(spacing: SenkoSpace.s4) {
                        if mode.senkoMark {
                            SenkoMark.image(size: .mode).foregroundStyle(SenkoColor.ember)
                        } else {
                            Image(systemName: mode.symbol).font(.system(size: SenkoIconSize.large - 4, weight: .regular))
                        }
                        Text(verbatim: mode.title).font(SenkoType.manrope(SenkoType.micro.size, relativeTo: .caption, medium: true))
                            .multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
                    }
                    .foregroundStyle(SenkoColor.ink)
                    #if targetEnvironment(macCatalyst)
                    .frame(maxWidth: .infinity, minHeight: 48)
                    .padding(.vertical, SenkoSpace.s4)
                    #else
                    .frame(maxWidth: .infinity, minHeight: SenkoControl.ModeControl.height)
                    .padding(.vertical, typeSize.isAccessibilitySize ? 8 : 0)
                    #endif
                    .background {
                        if pillValue == mode.id {
                            RoundedRectangle(cornerRadius: SenkoControl.ModeControl.pillRadius).fill(SenkoColor.raised)
                                .overlay(RoundedRectangle(cornerRadius: SenkoControl.ModeControl.pillRadius).strokeBorder(SenkoColor.line, lineWidth: SenkoBorder.regular))
                                .matchedGeometryEffect(id: "selection", in: pill)
                        } else {
                            #if targetEnvironment(macCatalyst)
                            if hoveredID == mode.id {
                                RoundedRectangle(cornerRadius: SenkoControl.ModeControl.pillRadius)
                                    .fill(SenkoColor.raised.opacity(0.55))
                            }
                            #endif
                        }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                #if targetEnvironment(macCatalyst)
                .onHover { isOver in
                    if isOver { hoveredID = mode.id }
                    else if hoveredID == mode.id { hoveredID = nil }
                }
                #endif
                .accessibilityLabel(mode.title)
                .accessibilityAddTraits(selection == mode.id ? [.isSelected] : [])
                .accessibilityIdentifier(mode.accessibilityID)
            }
        }
        .accessibilityElement(children: .contain)
        .padding(SenkoSpace.s4 + 1)
        .background(SenkoColor.surface, in: RoundedRectangle(cornerRadius: SenkoControl.ModeControl.radius))
        .overlay(RoundedRectangle(cornerRadius: SenkoControl.ModeControl.radius).strokeBorder(SenkoColor.line, lineWidth: SenkoBorder.regular))
        .onAppear {
            let previous = senkoModeMemory[memoryKey]?.base as? Value
            senkoModeMemory[memoryKey] = AnyHashable(selection)
            guard !reduceMotion, let previous, previous != selection, modes.contains(where: { $0.id == previous }) else { return }
            shown = previous
            Task { @MainActor in
                withSenkoAnimation(.emphasized, reduceMotion: reduceMotion) { shown = nil }
            }
        }
        .onChange(of: selection) { _, value in senkoModeMemory[memoryKey] = AnyHashable(value) }
    }
}
