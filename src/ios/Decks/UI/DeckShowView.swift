import SwiftUI

struct DeckShowView: View {
    @Bindable var model: DeckModel
    @State private var notes = true
    @State private var slides = false
    @Environment(\.openURL) private var openURL
    var body: some View {
        GeometryReader { geometry in
            let wide = geometry.size.width > 800
            VStack(spacing: 0) {
                ViewThatFits(in: .horizontal) {
                    HStack { endButton; showTitle; elapsed; notesButton }
                    // The largest text sizes: the buttons on a row of their own, whole words (they wrapped mid-word).
                    VStack(alignment: .leading, spacing: SenkoSpace.s0) {
                        HStack { endButton; Spacer(minLength: SenkoSpace.s8); notesButton }
                        HStack { showTitle; elapsed }
                    }
                }.padding(.horizontal, SenkoSpace.s16)
                HStack {
                    showImage.frame(maxWidth: .infinity, maxHeight: .infinity)
                    if wide && notes { presenterNotes.frame(width: min(320, geometry.size.width * 0.3)) }
                }
                if !wide && notes { presenterNotes.frame(maxHeight: geometry.size.height * 0.28) }
                if model.showSnapshot?.state["ended"].flag == true { Text("End of presentation. Tap Next to close.").padding() }
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack {
                        Button("Previous") { Task { await model.show("previous") } }
                        Button("Next") { Task { await model.show("next") } }.keyboardShortcut(.space, modifiers: [])
                        Button("Black screen") { Task { await model.show("black") } }.keyboardShortcut("b", modifiers: [])
                        Button("White screen") { Task { await model.show("white") } }.keyboardShortcut("w", modifiers: [])
                        Button(model.presenterPen ? AppLocalized("Pointer") : AppLocalized("Pen")) { model.presenterPen.toggle() }
                        Button("Clear ink") { Task { await model.show("clearInk") } }
                        Button("All slides") { slides.toggle() }
                    // style: exception (Camera and media overlays: the presenter's slideshow controls keep their tinted ember buttons)
                    }.buttonStyle(.bordered).frame(minHeight: 56).padding(.horizontal, SenkoSpace.s16)
                }
            }.background(SenkoColor.paper).foregroundStyle(SenkoColor.ink)
        }.tint(SenkoColor.ember).interactiveDismissDisabled()
            .task {
                while model.presenting && !Task.isCancelled {
                    await model.show("tick")
                    try? await Task.sleep(for: .milliseconds(80))
                }
            }
            .onAppear { notes = !model.reading; DeckExternalDisplay.shared.start(model) }
            .onDisappear { DeckExternalDisplay.shared.stop() }
            .onChange(of: model.showURL) { _, url in if let url { openURL(url); model.showURL = nil } }
            .sheet(isPresented: $slides) {
                NavigationStack {
                    List(Array(model.state["document"]["slides"].array.enumerated()), id: \.offset) { index, slide in
                        Button("\(index + 1). \(slide["title"].text)") { slides = false; Task { await model.show("goto", slide: index) } }.frame(minHeight: 48)
                    // style: exception (System alerts, menus and lists: Close in the show's Go to slide sheet, in its own navigation bar, not the editor's)
                    }.senkoNavigationTitle(Text("Go to slide")).toolbar { ToolbarItem(placement: .cancellationAction) { Button("Close") { slides = false } } }
                }
            }
    }
    private var endButton: some View {
        Button("End") { Task { await model.show("end") } }.fixedSize()
            .frame(minWidth: SenkoControl.hitArea, minHeight: SenkoControl.hitArea)
    }
    /// Gives way to the buttons and the time (its ideal width is none, so the one-row bar fits while they do).
    private var showTitle: some View {
        Text(model.showSnapshot?.state["title"].text ?? AppLocalized("Slide show")).lineLimit(1)
            .frame(minWidth: 0, idealWidth: 0, maxWidth: .infinity, alignment: .leading)
    }
    private var elapsed: some View {
        Text(time(model.showSnapshot?.state["elapsed"].number ?? 0)).monospacedDigit().fixedSize().accessibilityLabel("Elapsed time")
    }
    private var notesButton: some View {
        Button(notes ? AppLocalized("Hide notes") : AppLocalized("Notes")) { notes.toggle() }.fixedSize()
            .frame(minHeight: SenkoControl.hitArea)
    }
    // style: exception (Camera and media overlays: the presenter's slide on its black stage)
    private var showImage: some View { DeckShowCanvas(model: model).padding(12).background(.black) }
    private var presenterNotes: some View {
        ScrollView { VStack(alignment: .leading, spacing: 12) {
            Text("Speaker notes").senkoType(.headline)
            Text(model.showSnapshot?.state["notes"].text ?? "").senkoType(.headline, plain: true).frame(maxWidth: .infinity, alignment: .leading)
            if let png = model.showSnapshot?.next, let image = UIImage(data: png) { Text("Next slide").senkoType(.headline); Image(uiImage: image).resizable().scaledToFit().accessibilityLabel("Next slide preview") }
        }.padding(16) }
    }
    private func time(_ seconds: Double) -> String { let t = max(0, Int(seconds)); return String(format: "%02d:%02d", t / 60, t % 60) }
}

/// The same audience content can be hosted on a connected display without presenter notes.
struct DeckShowCanvas: View {
    @Bindable var model: DeckModel
    var interactive = true
    @State private var points: [CGPoint] = []
    var body: some View {
        GeometryReader { geometry in
            if let png = model.showSnapshot?.png, let image = UIImage(data: png) {
                let aspect = image.size.width / image.size.height
                let width = min(geometry.size.width, geometry.size.height * aspect), height = width / aspect
                let scale = width / max(1, CGFloat(model.showSnapshot?.state["slideSize"].array.first?.number ?? 960))
                ZStack(alignment: .topLeading) {
                    Image(uiImage: image).resizable().frame(width: width, height: height)
                    Canvas { context, _ in
                        guard model.showSnapshot?.state["blank"] == .null else { return }
                        var paths = model.showSnapshot?.state["ink"].array.map { $0.array.map { CGPoint(x: CGFloat($0.array[0].number) * scale, y: CGFloat($0.array[1].number) * scale) } } ?? []
                        paths.append(points)
                        for points in paths { var path = Path(); if let first = points.first { path.move(to: first); for point in points.dropFirst() { path.addLine(to: point) } }; context.stroke(path, with: .color(SenkoColor.ember), style: StrokeStyle(lineWidth: max(2, 2.5 * scale), lineCap: .round)) }
                    }.allowsHitTesting(false)
                }.frame(width: width, height: height).contentShape(Rectangle())
                    .gesture(DragGesture(minimumDistance: 0).onChanged { event in
                        if interactive && model.presenterPen && points.count < 2000 { if points.isEmpty { points.append(event.startLocation) }; points.append(event.location) }
                    }.onEnded { event in
                        guard interactive else { return }
                        if model.presenterPen {
                            let path = points + [event.location]; points = []
                            let values = path.map { DeckValue.array([.number(Double($0.x / scale)), .number(Double($0.y / scale))]) }
                            Task { await model.show("ink", params: ["points": .array(values)]) }
                        } else if hypot(event.translation.width, event.translation.height) < 20 {
                            Task { await model.show("click", params: ["x": .number(Double(event.location.x / scale)), "y": .number(Double(event.location.y / scale))]) }
                        }
                    })
                    .position(x: geometry.size.width / 2, y: geometry.size.height / 2)
                    .accessibilityLabel("Slide \(Int(model.showSnapshot?.state["slide"].number ?? 0) + 1)")
            }
        }
    }
}
