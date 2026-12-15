import SwiftUI
import UIKit

/// One writable characteristic of one accessory; the unit of the in-flight guard.
struct HomeControl: Hashable {
    let index: Int
    let characteristic: String
}

/// Which controls an accessory row offers. Only characteristics in `writable` get a control
/// (`writable` is [] for read-only and same-name accessories), and none for unreachable ones.
enum HomeControls {
    /// Inline rows have one trailing control (power, else lock); full screen offers every writable one.
    static func shown(for a: HomeAccessory, expanded: Bool) -> [String] {
        guard a.reachable else { return [] }
        let all = HomeBlock.writableKeys.filter { a.canWrite($0) && a.hasValue(for: $0) }
        if expanded { return all }
        return all.filter { $0 == "power" || $0 == "lock_target" }.prefix(1).map { $0 }
    }
}

/// State of one ```home card: optimistic writes that apply the reported value or revert.
///
/// In-flight guard (per control = accessory + characteristic): a second write to a control
/// whose write is still pending is IGNORED (returns false, runs nothing); controls of the same
/// accessory are independent, and a revert restores only the field that write changed.
/// Unlocking is refused unless the caller passes `confirmed: true` (the view asks the user first).
@MainActor
final class HomeCardModel: ObservableObject {
    typealias Runner = @MainActor (_ command: String, _ args: [String]) async -> (output: String, exitCode: Int)?

    let home: String?
    let room: String?
    let scenes: [String]
    @Published private(set) var accessories: [HomeAccessory]
    /// Controls with a command in flight.
    @Published private(set) var pending: Set<HomeControl> = []
    @Published private(set) var runningScene: String?
    @Published private(set) var lastScene: String?
    private let runner: Runner

    init(block: HomeBlock, runner: @escaping Runner) {
        home = block.home
        room = block.room
        scenes = block.scenes
        accessories = block.accessories
        self.runner = runner
    }

    /// Unlocking needs an explicit confirmation; locking does not.
    static func requiresConfirmation(locked: Bool) -> Bool { !locked }

    func isPending(_ index: Int) -> Bool { pending.contains { $0.index == index } }

    func canControl(_ index: Int, _ characteristic: String) -> Bool {
        accessories.indices.contains(index) && accessories[index].reachable
            && accessories[index].canWrite(characteristic)
            && !pending.contains(HomeControl(index: index, characteristic: characteristic))
    }

    @discardableResult
    func setPower(_ index: Int, _ on: Bool) async -> Bool {
        guard canControl(index, "power") else { return false }
        return await change(index, "power", \.power, optimistic: on,
                            args: HomeCommand.power(accessories[index].name, on)) { r in
            if case let .bool(b) = r { return b }
            return nil
        }
    }

    @discardableResult
    func setBrightness(_ index: Int, _ value: Int) async -> Bool {
        guard canControl(index, "brightness") else { return false }
        let v = min(100, max(0, value))
        return await change(index, "brightness", \.brightness, optimistic: v,
                            args: HomeCommand.brightness(accessories[index].name, v)) { r in
            if case let .number(n) = r { return HomeBlock.validBrightness(n) }
            return nil
        }
    }

    @discardableResult
    func setTargetTemperature(_ index: Int, _ celsius: Double) async -> Bool {
        guard canControl(index, "target_temperature") else { return false }
        let v = HomeCommand.snappedTarget(celsius)
        return await change(index, "target_temperature", \.targetTempC, optimistic: v,
                            args: HomeCommand.targetTemperature(accessories[index].name, v)) { r in
            if case let .number(n) = r { return HomeBlock.validTemp(n) }
            return nil
        }
    }

    @discardableResult
    func setLocked(_ index: Int, _ locked: Bool, confirmed: Bool = false) async -> Bool {
        guard canControl(index, "lock_target") else { return false }
        if Self.requiresConfirmation(locked: locked) && !confirmed { return false }
        return await change(index, "lock_target", \.lock, optimistic: locked ? .locked : .unlocked,
                            args: HomeCommand.lock(accessories[index].name, locked: locked)) { r in
            if case let .number(n) = r { return n == 1 ? .locked : .unlocked }
            return nil
        }
    }

    @discardableResult
    func trigger(_ scene: String) async -> Bool {
        guard scenes.contains(scene), runningScene == nil else { return false }
        runningScene = scene
        defer { runningScene = nil }
        guard let result = await runner(HomeCommand.command, HomeCommand.scene(scene)), result.exitCode == 0 else { return false }
        lastScene = scene
        return true
    }

    private func change<T>(_ index: Int, _ characteristic: String, _ field: WritableKeyPath<HomeAccessory, T?>,
                           optimistic: T, args: [String], confirm: (HomeResultValue) -> T?) async -> Bool {
        let key = HomeControl(index: index, characteristic: characteristic)
        let before = accessories[index][keyPath: field]
        accessories[index][keyPath: field] = optimistic
        pending.insert(key)
        defer { pending.remove(key) }
        guard let result = await runner(HomeCommand.command, args), result.exitCode == 0 else {
            accessories[index][keyPath: field] = before
            return false
        }
        if let reported = HomeCommand.resultValue(result.output), let value = confirm(reported) {
            accessories[index][keyPath: field] = value
        }
        return true
    }
}

/// Inline ```home card (iOS only). Contract: src/shared/blocks/home/README.md.
final class HomeAttachment: HostedCardAttachment {
    /// Rows and the footer hold a 48 Style control (a lock button, a scene, Enable actions).
    static let paddingHeight: CGFloat = 12, headerHeight: CGFloat = 36, rowHeight: CGFloat = 48, footerHeight: CGFloat = 48

    let block: HomeBlock
    /// Kept across re-renders of the cached attachment so optimistic state survives scrolling.
    @MainActor private var model: HomeCardModel?

    init(block: HomeBlock) {
        self.block = block
        super.init(language: HomeBlockRenderer.language, cardHeight: Self.height(for: block))
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    /// Fixed height from the parsed block; never re-measured.
    static func height(for block: HomeBlock) -> CGFloat {
        let rows = min(block.accessories.count, HomeBlock.inlineAccessories)
        return paddingHeight + headerHeight + CGFloat(rows) * rowHeight
            + (block.scenes.isEmpty ? 0 : rowHeight) + footerHeight
    }

    override func makeContent(container: CardContainerView) -> AnyView {
        let actions = cardActions()
        // Commands go through the current actions, so a model kept across a message change uses the new one.
        let model = self.model ?? HomeCardModel(block: block) { [weak self] in await self?.cardActions().run($0, $1) }
        self.model = model
        return AnyView(HomeCardView(model: model, actions: actions, onOpen: { [weak container] in
            container?.presentFullScreen(HomeFullScreenView(model: model, actions: actions))
        }, confirmUnlock: { [weak container] name, confirm in
            container?.presentConfirmation(title: AppLocalized("Unlock “\(name)”?"), confirmTitle: AppLocalized("Unlock"),
                                           cancelTitle: AppLocalized("Cancel"), onConfirm: confirm) ?? false
        }))
    }
}

enum HomeBlockRenderer: RichBlockRenderer {
    static let language = HomeBlock.language
    static let maxBytes = HomeBlock.maxBytes
    static func makeAttachment(body: String, context: RichBlockContext) -> HostedCardAttachment? {
        HomeBlock.parse(body).map(HomeAttachment.init(block:))
    }
}

extension HomeLockState {
    var label: String {
        switch self {
        case .locked: return AppLocalized("Locked")
        case .unlocked: return AppLocalized("Unlocked")
        case .jammed: return AppLocalized("Jammed")
        case .unknown: return AppLocalized("Unknown")
        }
    }
}

/// °C value in the user's locale units.
func homeTemperature(_ celsius: Double) -> String {
    Measurement(value: celsius, unit: UnitTemperature.celsius)
        .formatted(.measurement(width: .narrow, usage: .weather, numberFormatStyle: .number.precision(.fractionLength(0...1))))
}

private func homeTitle(_ model: HomeCardModel) -> String {
    let parts = [model.home, model.room].compactMap { $0 }
    return parts.isEmpty ? AppLocalized("Home") : parts.joined(separator: " · ")
}

private func homeSummary(_ a: HomeAccessory) -> String {
    if !a.reachable { return AppLocalized("Unreachable") }
    var parts: [String] = []
    if let p = a.power { parts.append(p ? AppLocalized("On") : AppLocalized("Off")) }
    if let b = a.brightness, a.power != false { parts.append("\(b)%") }
    if let c = a.currentTempC { parts.append(homeTemperature(c)) }
    if let t = a.targetTempC { parts.append("→ " + homeTemperature(t)) }
    if let l = a.lock { parts.append(l.label) }
    return parts.joined(separator: " · ")
}

private func homeSymbol(_ a: HomeAccessory) -> String {
    switch a.category {
    case "light": return "lightbulb.fill"
    case "fan": return "fan.fill"
    case "thermostat": return "thermometer.medium"
    case "lock": return a.lock == .unlocked ? "lock.open.fill" : "lock.fill"
    case "door": return "door.left.hand.closed" // direction: absolute (physical door glyph)
    case "sensor": return "sensor.fill"
    case "switch": return "switch.2"
    case "outlet": return "poweroutlet.type.b.fill"
    case "camera": return "video.fill"
    case "speaker": return "hifispeaker.fill"
    case "blind": return "blinds.vertical.closed"
    case "sprinkler": return "sprinkler.and.droplets.fill"
    default: return "square.grid.2x2.fill"
    }
}

struct HomeCardView: View {
    @ObservedObject var model: HomeCardModel
    @ObservedObject var actions: RichCardActions
    let onOpen: () -> Void
    let confirmUnlock: HomeUnlockConfirmation

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button(action: onOpen) {
                HStack(spacing: 6) {
                    Image(systemName: "house.fill").senkoIcon(SenkoIconSize.inline).foregroundStyle(SenkoColor.secondary)
                    Text(homeTitle(model)).senkoType(.body, emphasis: true).lineLimit(1)
                    Spacer()
                    Image(systemName: "arrow.up.left.and.arrow.down.right").senkoIcon(SenkoIconSize.small)
                        .foregroundStyle(SenkoColor.secondary)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Text(homeTitle(model)))
            .accessibilityHint(Text(AppLocalized("Home controls")))
            .frame(height: HomeAttachment.headerHeight)
            ForEach(0..<min(model.accessories.count, HomeBlock.inlineAccessories), id: \.self) { i in
                HomeAccessoryRow(model: model, index: i, locked: actions.needsEnable, expanded: false, confirmUnlock: confirmUnlock)
                    .frame(height: HomeAttachment.rowHeight)
            }
            if !model.scenes.isEmpty {
                HomeScenesRow(model: model, locked: actions.needsEnable).frame(height: HomeAttachment.rowHeight)
            }
            HStack {
                if actions.needsEnable {
                    Button { actions.enable() } label: { Label(AppLocalized("Enable actions"), systemImage: "bolt.fill") }
                        .buttonStyle(.senko(.secondary, size: .compact, fullWidth: false))
                        .accessibilityHint(AppLocalized("Lets this card run commands."))
                } else if let error = actions.lastError {
                    CardErrorLine(text: error)
                } else if model.accessories.count > HomeBlock.inlineAccessories {
                    Text(AppLocalized("\(model.accessories.count - HomeBlock.inlineAccessories) more"))
                        .senkoType(.caption).foregroundStyle(SenkoColor.secondary)
                }
                Spacer(minLength: 0)
            }
            .frame(height: HomeAttachment.footerHeight)
        }
        .padding(.horizontal, 12).padding(.vertical, HomeAttachment.paddingHeight / 2)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .chatRichCardSurface()
    }
}

/// Asks the user to confirm an unlock (accessory name, then the action to run on confirm).
/// Returns false when it could not be presented, so the caller falls back to a SwiftUI dialog.
typealias HomeUnlockConfirmation = ((String, @escaping () -> Void) -> Bool)?

struct HomeAccessoryRow: View {
    @ObservedObject var model: HomeCardModel
    let index: Int
    /// History card whose actions aren't enabled yet: show state, block writes.
    let locked: Bool
    /// Full screen: also show brightness and target-temperature sliders.
    let expanded: Bool
    /// nil in full screen, which is a properly presented controller and uses `.confirmationDialog`.
    var confirmUnlock: HomeUnlockConfirmation = nil
    @State private var confirmingUnlock = false
    /// A slider's dragged value, shown until its write settles (each slider writes once, on release).
    @State private var brightnessDraft: Double?
    @State private var temperatureDraft: Double?

    var body: some View {
        let a = model.accessories[index]
        let controls = HomeControls.shown(for: a, expanded: expanded)
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 10) {
                SenkoRowGlyph(homeSymbol(a), width: .large)
                    .foregroundStyle(a.power == true ? SenkoColor.warning : SenkoColor.secondary)
                VStack(alignment: .leading, spacing: 1) {
                    Text(a.name).senkoType(.body).lineLimit(1)
                    Text(homeSummary(a)).senkoType(.caption).foregroundStyle(SenkoColor.secondary).lineLimit(1)
                }
                Spacer(minLength: 4)
                if model.isPending(index) { SenkoSpinner(.small) }
                if controls.contains("power"), let on = a.power {
                    Toggle(a.name, isOn: Binding(get: { on }, set: { v in Task { await model.setPower(index, v) } }))
                        .labelsHidden()
                        .disabled(!enabled("power"))
                }
                if controls.contains("lock_target"), let lock = a.lock {
                    lockButton(lock)
                }
            }
            if expanded {
                if controls.contains("brightness"), let b = a.brightness {
                    slider(AppLocalized("Brightness"), value: Double(b), draft: $brightnessDraft, range: 0...100, step: 1,
                           format: { "\(Int($0))%" }, enabled: enabled("brightness")) { v in
                        await model.setBrightness(index, Int(v))
                    }
                }
                if controls.contains("target_temperature"), let t = a.targetTempC {
                    slider(AppLocalized("Target temperature"), value: t, draft: $temperatureDraft, range: HomeBlock.targetRangeC,
                           step: 0.5, format: homeTemperature, enabled: enabled("target_temperature")) { v in
                        await model.setTargetTemperature(index, v)
                    }
                }
            }
        }
        .opacity(a.reachable ? 1 : 0.45)
        .confirmationDialog(AppLocalized("Unlock “\(a.name)”?"), isPresented: $confirmingUnlock, titleVisibility: .visible) {
            Button(AppLocalized("Unlock"), role: .destructive) { Task { await model.setLocked(index, false, confirmed: true) } }
            Button(AppLocalized("Cancel"), role: .cancel) {}
        }
    }

    /// The Style slider row, writing once on release; the dragged value stays shown until the write settles.
    private func slider(_ title: String, value: Double, draft: Binding<Double?>, range: ClosedRange<Double>, step: Double,
                        format: @escaping (Double) -> String, enabled: Bool,
                        commit: @escaping (Double) async -> Void) -> some View {
        SenkoSliderRow(verbatim: title, value: Binding(get: { draft.wrappedValue ?? value }, set: { draft.wrappedValue = $0 }),
                       in: range, step: step, format: format, onEditingChanged: { editing in
                           if !editing, let d = draft.wrappedValue {
                               guard d != value else { draft.wrappedValue = nil; return }   // unchanged: no write
                               Task {
                                   await commit(d)
                                   draft.wrappedValue = nil
                               }
                           }
                       })
            .disabled(!enabled)
    }

    private func enabled(_ characteristic: String) -> Bool {
        !locked && model.canControl(index, characteristic)
    }

    private func lockButton(_ lock: HomeLockState) -> some View {
        let unlocking = lock == .locked
        return Button {
            if HomeCardModel.requiresConfirmation(locked: !unlocking) {
                let name = model.accessories[index].name
                let confirm = { Task { await model.setLocked(index, false, confirmed: true) }; return }
                if confirmUnlock?(name, confirm) != true { confirmingUnlock = true }
            } else {
                Task { await model.setLocked(index, true) }
            }
        } label: {
            Label(unlocking ? AppLocalized("Unlock") : AppLocalized("Lock"), systemImage: unlocking ? "lock.open" : "lock")
        }
        .buttonStyle(.senko(.secondary, size: .compact, fullWidth: false))
        .accessibilityLabel(Text(verbatim: "\(unlocking ? AppLocalized("Unlock") : AppLocalized("Lock")) \(model.accessories[index].name)"))
        .disabled(!enabled("lock_target"))
    }
}

struct HomeScenesRow: View {
    @ObservedObject var model: HomeCardModel
    let locked: Bool

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(model.scenes, id: \.self) { scene in
                    Button {
                        Task { await model.trigger(scene) }
                    } label: {
                        // The scene's own name; a checkmark once it last ran, the spinner while it runs.
                        Label(scene, systemImage: model.lastScene == scene ? "checkmark" : "play.fill").lineLimit(1)
                    }
                    .buttonStyle(.senko(.secondary, size: .compact, fullWidth: false))
                    .senkoLoading(model.runningScene == scene)
                    .disabled(locked || model.runningScene != nil)
                }
            }
        }
    }
}

struct HomeFullScreenView: View {
    @ObservedObject var model: HomeCardModel
    @ObservedObject var actions: RichCardActions

    var body: some View {
        NavigationStack {
            List {
                if actions.needsEnable || actions.lastError != nil {
                    Section {
                        if actions.needsEnable {
                            Button { actions.enable() } label: { Label(AppLocalized("Enable actions"), systemImage: "bolt.fill") }
                                .buttonStyle(.senko(.secondary, size: .compact, fullWidth: false))
                                .accessibilityHint(AppLocalized("Lets this card run commands."))
                        }
                        CardErrorLine(text: actions.lastError)
                    }
                }
                Section {
                    ForEach(model.accessories.indices, id: \.self) { i in
                        HomeAccessoryRow(model: model, index: i, locked: actions.needsEnable, expanded: true)
                    }
                }
                if !model.scenes.isEmpty {
                    Section(AppLocalized("Scenes")) {
                        HomeScenesRow(model: model, locked: actions.needsEnable)
                    }
                }
            }
            .navigationTitle(homeTitle(model))
            .navigationBarTitleDisplayMode(.inline)
            .richCardDetailBar()
        }
    }
}
