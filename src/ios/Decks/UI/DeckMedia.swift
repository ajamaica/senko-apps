import SwiftUI

struct DeckMediaControls: View {
    @Bindable var model: DeckModel
    @State private var seek: [DeckValue:Double] = [:]
    var body: some View {
        VStack(alignment:.leading,spacing:SenkoSpace.s12) {
            Text("Media playback").senkoType(.headline).foregroundStyle(SenkoColor.ink)
            ForEach(model.state["gifs"].array, id: \.self) { gif in
                Button(gif["paused"].flag ? AppLocalized("Play \(gif["name"].text)") : AppLocalized("Pause \(gif["name"].text)")) {Task {await model.command("media.gifPlay",["id":gif["id"]])}}.frame(minHeight:48).disabled(model.busy)
            }
            ForEach(model.state["slide"]["shapes"].array.filter { ["audio","video"].contains($0["kind"].text) },id:\.self) { item in
                let id=item["id"]
                let status=model.mediaState["voices"].array.first { $0["id"]==id } ?? .null
                Text(item["name"].text).senkoType(.body)
                HStack {Button(status["state"].text == "playing" ? AppLocalized("Pause") : AppLocalized("Play")) {Task {await model.media("toggle",id:id)}};Button("Stop") {Task {await model.media("stop",id:id)}}}.frame(minHeight:48).disabled(model.busy)
                if status["durationMs"].number>0 {
                    // style: exception (Camera and media overlays: a player's position scrubber; SenkoSliderRow is not for media scrubbing)
                    Slider(value:Binding(get:{seek[id] ?? status["positionMs"].number},set:{seek[id]=$0}),in:0...status["durationMs"].number,onEditingChanged:{editing in if !editing {let ms=seek[id] ?? 0;seek.removeValue(forKey:id);Task {await model.media("seek",id:id,ms:ms)}}}).accessibilityLabel(AppLocalized("Seek \(item["name"].text)")).frame(minHeight:48).keepsLeftToRight() // a media scrubber
                    Text("\(Int(status["positionMs"].number/1000)) / \(Int(status["durationMs"].number/1000)) seconds").senkoType(.caption).monospacedDigit()
                }
                if !status["error"].text.isEmpty {Text(status["error"].text).senkoType(.headline, plain: true).foregroundStyle(SenkoColor.error)}
            }
        }
    }
}
