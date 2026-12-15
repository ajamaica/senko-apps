import SwiftUI
import UIKit

extension ChecklistTickStore {
    /// Recipe ticks: the checklist store format under its own key (recipe contract, "Ticking").
    static let recipes = ChecklistTickStore(key: "senko.recipe.ticks.v1")
}

/// Recipe tick state that outlives re-created card views (owned by the attachment).
@MainActor
final class RecipeCardModel: ObservableObject {
    let block: RecipeBlock
    let body: String
    private let store: ChecklistTickStoring
    @Published private(set) var ticks: [Int: Bool]

    init(block: RecipeBlock, body: String, store: ChecklistTickStoring) {
        self.block = block
        self.body = body
        self.store = store
        ticks = store.overrides(forBody: body)
    }

    func ingredientDone(_ i: Int) -> Bool { ticks[i] ?? false }
    func stepDone(_ j: Int) -> Bool { ticks[RecipeBlock.stepTickBase + j] ?? false }

    func toggleIngredient(_ i: Int) { if block.ingredients.indices.contains(i) { toggle(i) } }
    func toggleStep(_ j: Int) { if block.steps.indices.contains(j) { toggle(RecipeBlock.stepTickBase + j) } }

    private func toggle(_ index: Int) {
        let value = !(ticks[index] ?? false)
        ticks[index] = value
        store.set(value, index: index, body: body)
    }

    var doneSteps: Int { block.steps.indices.filter { stepDone($0) }.count }

    /// Index of the first unticked step; nil when every step is done (or there are none).
    var nextStep: Int? { Self.nextStep(count: block.steps.count) { stepDone($0) } }

    nonisolated static func nextStep(count: Int, done: (Int) -> Bool) -> Int? {
        (0..<count).first { !done($0) }
    }

    /// 12 vertical padding + 40 header + 20 counts, plus 44 for the next-step line when there are steps.
    nonisolated static func cardHeight(for block: RecipeBlock) -> CGFloat {
        12 + 40 + 20 + (block.steps.isEmpty ? 0 : 44)
    }
}

/// Inline ```recipe card. Contract: src/shared/blocks/recipe/README.md.
final class RecipeAttachment: HostedCardAttachment {
    let block: RecipeBlock
    let body: String
    private var model: RecipeCardModel?

    init(block: RecipeBlock, body: String) {
        self.block = block
        self.body = body
        super.init(language: RecipeBlockRenderer.language, cardHeight: RecipeCardModel.cardHeight(for: block))
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func makeContent(container: CardContainerView) -> AnyView {
        let model = self.model ?? RecipeCardModel(block: block, body: body, store: ChecklistTickStore.recipes)
        self.model = model
        let actions = cardActions()
        return AnyView(RecipeCardView(model: model) { [weak container] in
            container?.presentFullScreen(RecipeFullScreenView(model: model, actions: actions))
        })
    }
}

enum RecipeBlockRenderer: RichBlockRenderer {
    static let language = RecipeBlock.language
    static let maxBytes = RecipeBlock.maxBytes
    static func makeAttachment(body: String, context: RichBlockContext) -> HostedCardAttachment? {
        RecipeBlock.parse(body).map { RecipeAttachment(block: $0, body: body) }
    }
}

private struct RecipeHeader: View {
    let block: RecipeBlock
    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "fork.knife").foregroundStyle(SenkoColor.secondary)
            VStack(alignment: .leading, spacing: 0) {
                Text(block.title).senkoType(.body, emphasis: true).lineLimit(1)
                if let meta = block.meta {
                    Text(meta).senkoType(.caption).foregroundStyle(SenkoColor.secondary).lineLimit(1)
                }
            }
            Spacer(minLength: 0)
        }
    }
}

struct RecipeCardView: View {
    @ObservedObject var model: RecipeCardModel
    let onOpen: () -> Void

    var body: some View {
        let block = model.block
        VStack(alignment: .leading, spacing: 0) {
            RecipeHeader(block: block).frame(height: 40)
            Text(AppLocalized("Ingredients: \(block.ingredients.count) · Steps: \(block.steps.count)"))
                .senkoType(.caption).foregroundStyle(SenkoColor.secondary).lineLimit(1).frame(height: 20)
            if !block.steps.isEmpty {
                VStack(alignment: .leading, spacing: 1) {
                    if let next = model.nextStep {
                        Text(AppLocalized("Step \(next + 1) of \(block.steps.count)")).senkoType(.micro).foregroundStyle(SenkoColor.ember)
                        Text(block.steps[next]).senkoType(.footnote).lineLimit(2)
                    } else {
                        Text(AppLocalized("All steps done")).senkoType(.footnote, emphasis: true)
                    }
                }
                .frame(height: 44, alignment: .topLeading)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .chatRichCardSurface()
        .contentShape(Rectangle())
        .onTapGesture(perform: onOpen)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
        .accessibilityHint(AppLocalized("Open recipe"))
    }
}

private struct RecipeTickRow: View {
    let text: String
    let done: Bool
    let toggle: () -> Void

    var body: some View {
        Button(action: toggle) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Image(systemName: done ? "checkmark.circle.fill" : "circle")
                    .foregroundStyle(done ? SenkoColor.ember : SenkoColor.secondary)
                Text(text).strikethrough(done).foregroundStyle(done ? SenkoColor.secondary : SenkoColor.ink)
                Spacer(minLength: 0)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(done ? .isSelected : [])
    }
}

struct RecipeFullScreenView: View {
    @ObservedObject var model: RecipeCardModel
    @ObservedObject var actions: RichCardActions
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let block = model.block
        NavigationStack {
            List {
                Section { RecipeHeader(block: block) }
                if !block.ingredients.isEmpty {
                    Section(AppLocalized("Ingredients")) {
                        ForEach(block.ingredients.indices, id: \.self) { i in
                            RecipeTickRow(text: block.ingredients[i], done: model.ingredientDone(i)) { model.toggleIngredient(i) }
                        }
                    }
                }
                if !block.steps.isEmpty {
                    Section {
                        ForEach(block.steps.indices, id: \.self) { j in
                            RecipeTickRow(text: "\(j + 1). \(block.steps[j])", done: model.stepDone(j)) { model.toggleStep(j) }
                        }
                    } header: {
                        HStack {
                            Text(AppLocalized("Steps"))
                            Spacer()
                            Text(verbatim: "\(model.doneSteps)/\(block.steps.count)").monospacedDigit()
                        }
                    }
                }
                if let url = block.sourceURL {
                    Section {
                        Button {
                            openThenDismiss(url)
                        } label: {
                            Label(AppLocalized("Open recipe page"), systemImage: "safari")
                        }
                        if actions.lastError != nil { CardErrorLine(text: actions.lastError) }
                    }
                }
            }
            .navigationTitle(block.title)
            .navigationBarTitleDisplayMode(.inline)
            .richCardDetailBar()
        }
    }

    /// The chat presents links behind this sheet, so close it first.
    private func openThenDismiss(_ url: URL) {
        dismiss()
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(400))
            _ = await actions.open(url)
        }
    }
}
