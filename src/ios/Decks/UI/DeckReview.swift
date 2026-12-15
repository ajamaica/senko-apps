import SwiftUI

struct DeckReview: View {
    @Bindable var model: DeckModel
    var body: some View {
        VStack(alignment: .leading, spacing: SenkoSpace.s8) {
            Text("Review").senkoType(.headline)
            ForEach([(AppLocalized("Comments"), "comment.list"), (AppLocalized("Check accessibility"), "review.accessibility"),
                     (AppLocalized("Check spelling"), "review.spelling"), (AppLocalized("Animation order"), "animation.get")], id: \.1) { label, id in
                Button(label) { Task { await model.review(id) } }.frame(minHeight: 48).disabled(model.busy)
            }
            if !model.reviewKind.isEmpty && model.reviewResult.array.isEmpty { Text("No results.").senkoType(.headline, plain: true).foregroundStyle(SenkoColor.secondary) }
            ForEach(Array(model.reviewResult.array.enumerated()), id: \.offset) { index, item in
                VStack(alignment: .leading, spacing: 8) {
                    if model.reviewKind == "comment.list" {
                        Text(item["author"].text).senkoType(.caption)
                        Text(item["text"].text).senkoType(.headline, plain: true)
                        ForEach(item["replies"].array, id: \.self) { Text($0["text"].text).senkoType(.headline, plain: true) }
                        HStack {
                            Button(item["resolved"].flag ? AppLocalized("Reopen") : AppLocalized("Resolve")) { Task { await model.command("comment.resolve", ["index": .number(Double(index)), "resolved": .bool(!item["resolved"].flag)]); await model.review("comment.list") } }
                            Button("Delete", role: .destructive) { Task { await model.command("comment.delete", ["index": .number(Double(index))]); await model.review("comment.list") } }
                        }.frame(minHeight: 48)
                    } else if model.reviewKind == "animation.get" {
                        Text("\(index + 1). \(item["effect"].text)").senkoType(.headline)
                        Text("\(item["start"].text) · \(Int(item["durationMs"].number)) ms").senkoType(.caption)
                    } else {
                        Text(item["issue"].text.isEmpty ? item["word"].text : item["issue"].text).senkoType(.headline, plain: true)
                        Button("Go to slide \(Int(item["slide"].number) + 1)") { Task { await model.batch([.object(["id": .string("slide.go"), "params": .object(["index": item["slide"]])]), .object(["id": .string("edit.select"), "params": .object(["ids": .array([item["shape"]])])])]) } }.frame(minHeight: 48)
                    }
                }
                Divider()
            }
        }
    }
}
