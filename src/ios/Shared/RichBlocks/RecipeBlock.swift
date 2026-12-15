import Foundation

/// Parsed ```recipe block (model-authored, untrusted). Contract and limits: src/shared/blocks/recipe/README.md.
struct RecipeBlock: Equatable {
    static let language = "recipe"
    static let maxBytes = 16_384, maxTitle = 80, maxMeta = 40
    static let maxIngredients = 40, maxIngredient = 120, maxSteps = 30, maxStep = 500
    /// Tick index of step `j` is `stepTickBase + j`; ingredient `i` is `i`.
    static let stepTickBase = 1000

    var title: String
    var servings: String?
    var time: String?
    var ingredients: [String]
    var steps: [String]
    var sourceURL: URL?

    /// `servings · time`, or whichever is known.
    var meta: String? {
        let parts = [servings, time].compactMap { $0 }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    static func parse(_ text: String) -> RecipeBlock? {
        guard let obj = BlockJSON.object(text, maxBytes: maxBytes),
              let title = (obj["title"] as? String)?.trimmedTruncated(maxTitle) else { return nil }
        func strings(_ key: String, cut: Int, cap: Int) -> [String] {
            Array(((obj[key] as? [Any]) ?? []).compactMap { ($0 as? String)?.trimmedTruncated(cut) }.prefix(cap))
        }
        let ingredients = strings("ingredients", cut: maxIngredient, cap: maxIngredients)
        let steps = strings("steps", cut: maxStep, cap: maxSteps)
        guard !ingredients.isEmpty || !steps.isEmpty else { return nil }
        return RecipeBlock(title: title,
                           servings: (obj["servings"] as? String)?.trimmedTruncated(maxMeta),
                           time: (obj["time"] as? String)?.trimmedTruncated(maxMeta),
                           ingredients: ingredients, steps: steps,
                           sourceURL: TrackBlock.safeURL(obj["source_url"] as? String))
    }
}
