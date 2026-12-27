import SwiftUI

/// The canvas slot: the view mode's content. The notes and the object list are in the shell's bottom strip.
struct DeckMainView: View {
    @Bindable var model: DeckModel
    @FocusState private var notesFocused: Bool
    var body: some View {
        VStack(spacing: 0) {
            switch model.viewMode {
            case "Sorter":
                SenkoChip("Select slides", systemImage: "checkmark.circle", isSelected: model.slideMultiselect) { model.slideMultiselect.toggle() }
                ScrollView {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 180))], spacing: 20) {
                        ForEach(Array(model.state["document"]["slides"].array.enumerated()), id: \.offset) { index, slide in
                            VStack(alignment: .leading, spacing: 8) {
                                Button { Task { if model.slideMultiselect {await model.toggleSlide(slide["id"])} else {await model.command("slide.go", ["index": .number(Double(index))]); await model.setView("Normal")} } } label: {
                                    VStack(alignment: .leading) { DeckThumbnail(model: model, index: index); if model.slideMultiselect {Image(systemName: model.state["document"]["selection"]["slides"].array.contains(slide["id"]) ? "checkmark.circle.fill":"circle").foregroundStyle(SenkoColor.ember)}; Text("\(index + 1). \(slide["title"].text)").lineLimit(2) }
                                }.buttonStyle(.plain)
                                HStack {
                                    Button("Move earlier") { Task { await model.command("slide.move", ["from": .number(Double(index)), "to": .number(Double(index - 1))]) } }.disabled(index == 0 || model.busy)
                                    Button("Move later") { Task { await model.command("slide.move", ["from": .number(Double(index)), "to": .number(Double(index + 1))]) } }.disabled(index + 1 == model.state["document"]["slides"].array.count || model.busy)
                                }.senkoType(.caption).frame(minHeight: 48)
                                if slide["hidden"].flag { Text("Hidden").senkoType(.caption).foregroundStyle(SenkoColor.secondary) }
                            }
                        }
                    }.padding(20)
                }
            case "Outline":
                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        ForEach(model.outline.array, id: \.self) { slide in
                            Text("\(Int(slide["index"].number) + 1). \(slide["title"].text)").senkoType(.headline)
                            ForEach(slide["items"].array, id: \.self) { item in
                                Button { Task {
                                    await model.command("slide.go", ["index": slide["index"]])
                                    await model.command("edit.select", ["ids": .array([item["id"]])])
                                    await model.beginText(["id": item["id"]])
                                } } label: { Text(item["text"].text.isEmpty ? AppLocalized("Add text") : item["text"].text).frame(maxWidth: .infinity, minHeight: 48, alignment: .leading) }.buttonStyle(.plain)
                            }
                            Divider()
                        }
                    }.padding(20)
                }.task(id: model.state["revision"]) { do { model.outline = try await model.worker.query("ui.outline", projectID:model.snapshot?.projectID) } catch { model.error = error.localizedDescription } }
            case "Notes page": // l10n-ok: view-mode id
                ScrollView {
                    VStack(alignment: .leading, spacing: 24) {
                        DeckThumbnail(model: model, index: Int(model.state["document"]["selection"]["slide"].number))
                        Text("Speaker notes").senkoType(.headline)
                        TextEditor(text: $model.draft).frame(minHeight: 200)
                            .focused($notesFocused)
                            .modifier(SlidesNotesFocus(model: model, focused: $notesFocused))
                            .accessibilityIdentifier("slides.notesPage.text")
                        Button("Save notes", systemImage: "checkmark") { Task { await model.command("slide.notes", ["text": .string(model.draft)]) } }.frame(minHeight: 48).disabled(model.busy)
                    }.padding(24).frame(maxWidth: 650).background(SenkoColor.surface).padding(16).frame(maxWidth: .infinity)
                }
            default: DeckCanvas(model: model)
            }
        }
    }
}
/// The speaker notes' field in the bottom strip (View › Speaker notes); Save writes them to the slide.
struct SlidesNotesField: View {
    @Bindable var model: DeckModel
    @FocusState private var focused: Bool

    var body: some View {
        HStack(spacing: SenkoSpace.s8) {
            TextField("Speaker notes", text: $model.draft, axis: .vertical)
                .senkoType(.body)
                .lineLimit(1...4)
                .focused($focused)
                .modifier(SlidesNotesFocus(model: model, focused: $focused))
                .accessibilityIdentifier("slides.notes")
            Button { Task { await model.command("slide.notes", ["text": .string(model.draft)]) } } label: { Label("Save", systemImage: "checkmark") }
                .buttonStyle(.senko(.secondary, size: .compact, fullWidth: false))
                .disabled(model.busy)
                .accessibilityIdentifier("slides.notes.save")
        }
        .padding(.horizontal, SenkoSpace.s12)
        .frame(minHeight: SenkoControl.hitArea)
        .background { SenkoColor.surface }
    }
}

/// Keeps a notes input's focus and `DeckModel.notesFocused` the same.
struct SlidesNotesFocus: ViewModifier {
    let model: DeckModel
    var focused: FocusState<Bool>.Binding

    func body(content: Content) -> some View {
        content
            .onChange(of: focused.wrappedValue) { _, now in model.notesFocused = now }
            .onChange(of: model.notesFocused) { _, now in if focused.wrappedValue != now { focused.wrappedValue = now } }
            .onDisappear { model.notesFocused = false }
    }
}
struct DeckThumbnail: View {
    let model: DeckModel
    let index: Int
    @State private var bytes = Data()
    var body: some View {
        Group { if let image = UIImage(data: bytes) { Image(uiImage: image).resizable().scaledToFit() } else { Rectangle().fill(SenkoColor.surface).aspectRatio(16/9, contentMode: .fit).overlay(SenkoSpinner()) } }
            .saturation(model.grayscale ? 0 : 1)
            .task(id: model.state["revision"]) { bytes = (try? await model.worker.thumbnail(index, projectID:model.snapshot?.projectID)) ?? Data() }
    }
}
struct DeckObjectList: View {
    @Bindable var model: DeckModel
    var body: some View {
        ScrollView {
            VStack(alignment: .leading) {
                Text("Objects").senkoType(.headline)
                ForEach(model.state["slide"]["shapes"].array, id: \.self) { item in
                    HStack {
                        Button { Task { await model.command("edit.select", ["ids": .array([item["id"]]), "toggle": .bool(model.multiselect)]) } } label: { Text(item["name"].text.isEmpty ? item["kind"].text : item["name"].text).frame(maxWidth: .infinity, minHeight: 48, alignment: .leading) }
                        Button(item["hidden"].flag ? AppLocalized("Show") : AppLocalized("Hide")) { Task { await model.command("shape.visible", ["id": item["id"], "visible": .bool(item["hidden"].flag)]) } }.frame(minHeight: 48)
                    }
                }
            }.padding(12)
        }
    }
}
struct DeckPreferences: View {
    @Bindable var model: DeckModel
    @State private var values: [String: DeckValue] = [:]
    var body: some View {
        NavigationStack {
            Form {
                Section("Editing") {
                    ForEach([(AppLocalized("Snap to grid"), "snapToGrid"), (AppLocalized("Smart guides"), "smartGuides"), (AppLocalized("AutoCorrect"), "autocorrect"),
                             (AppLocalized("Smart quotes"), "smartQuotes")], id: \.1) { title, key in Toggle(title, isOn: Binding(get: { values[key]?.flag ?? false }, set: { values[key] = .bool($0) })) }
                    TextField("Comment author", text: Binding(get: { values["author"]?.text ?? "" }, set: { values["author"] = .string(String($0.prefix(120))) }))
                    Stepper("Grid spacing: \(Int(values["gridSpacing"]?.number ?? 6)) pt", value: Binding(get: { values["gridSpacing"]?.number ?? 6 }, set: { values["gridSpacing"] = .number($0) }), in: 1...1000)
                    Stepper("Duplicate offset: \(Int(values["duplicateOffset"]?.number ?? 12)) pt", value: Binding(get: { values["duplicateOffset"]?.number ?? 12 }, set: { values["duplicateOffset"] = .number($0) }), in: 0...1000)
                    Stepper("Undo history: \(Int(values["undoLimit"]?.number ?? 100))", value: Binding(get: { values["undoLimit"]?.number ?? 100 }, set: { values["undoLimit"] = .number($0) }), in: 10...1000, step: 10)
                }
                Section { Text("Each edit saves on this device. Interface size follows your device settings; the theme follows Senko's Appearance setting.") }
            }.senkoNavigationTitle(Text("Preferences")).toolbar {
                // style: exception (System alerts, menus and lists: Cancel in the Preferences sheet's own navigation bar, not the editor's)
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { model.showingPreferences = false } }
                // style: exception (System alerts, menus and lists: Save in the Preferences sheet's own navigation bar, not the editor's)
                ToolbarItem(placement: .confirmationAction) { Button("Save") { let next = DeckValue.object(values); Task { await model.savePreferences(next) } } }
            }
        }.onAppear { if case .object(let existing) = model.preferences { values = existing } }
    }
}
struct DeckAbout: View {
    var body: some View {
        NavigationStack { List {
            Text("Senko Slides").senkoType(.title)
            Text("Powered by DeckCraft 0.20.0. Presentations and editing run on this device.")
            Link("DeckCraft", destination: URL(string: "https://getartcraft.com/apps/deckcraft")!)
            Link(AppLocalized("Source and license notices"), destination: URL(string: "https://github.com/storytold/deckcraft/tree/99f845c691382f9d6e38d224cd19b617ac49096d")!)
        }.senkoNavigationTitle(Text("About Slides")) }
    }
}
struct DeckCanvasGuides: View {
    let model: DeckModel
    let size: CGSize
    let scale: CGFloat
    var body: some View {
        Canvas { context, _ in
            var path = Path()
            if model.gridlines {
                let spacing = max(8, (model.preferences["gridSpacing"].number > 0 ? model.preferences["gridSpacing"].number : 6) * scale)
                for x in stride(from: CGFloat(0), through: size.width, by: spacing) { path.move(to: CGPoint(x:x,y:0)); path.addLine(to: CGPoint(x:x,y:size.height)) }
                for y in stride(from: CGFloat(0), through: size.height, by: spacing) { path.move(to: CGPoint(x:0,y:y)); path.addLine(to: CGPoint(x:size.width,y:y)) }
                // style: exception (Document and canvas content: the slide's gridlines)
                context.stroke(path, with: .color(.gray.opacity(0.2)), lineWidth: 0.5)
            }
            if model.guides {
                var center = Path(); center.move(to: CGPoint(x:size.width/2,y:0)); center.addLine(to: CGPoint(x:size.width/2,y:size.height)); center.move(to: CGPoint(x:0,y:size.height/2)); center.addLine(to: CGPoint(x:size.width,y:size.height/2))
                // The deck's own guides (View › Guides › Add Guide), drawn with the centre ones.
                for line in SlideGuideLines.lines(model.state["document"]["guides"], size: size, scale: scale) { center.move(to: line.from); center.addLine(to: line.to) }
                // style: exception (Document and canvas content: the slide's centre guides)
                context.stroke(center, with: .color(SenkoColor.ember.opacity(0.6)), style: StrokeStyle(lineWidth: 1, dash: [5,5]))
            }
            if model.ruler {
                // style: exception (Document and canvas content: the ruler's figures drawn on the slide)
                for x in stride(from: CGFloat(0), through: size.width, by: max(30,72*scale)) { context.draw(Text("\(Int(x/scale))").font(.system(size: 9)).foregroundStyle(.gray), at: CGPoint(x:x+12,y:8)) }
                // style: exception (Document and canvas content: the ruler's figures drawn on the slide)
                for y in stride(from: CGFloat(0), through: size.height, by: max(30,72*scale)) { context.draw(Text("\(Int(y/scale))").font(.system(size: 9)).foregroundStyle(.gray), at: CGPoint(x:12,y:y+8)) }
            }
        }.frame(width: size.width, height: size.height).allowsHitTesting(false).accessibilityHidden(true)
    }
}

struct DeckToolOverlay: View {
    let state: DeckValue
    let scale: CGFloat
    var body: some View {
        Canvas { context, _ in
            for guide in state["guides"].array {
                let pos = guide["pos"].number * scale, from = guide["from"].number * scale, to = guide["to"].number * scale
                var path = Path(); path.move(to: guide["vertical"].flag ? CGPoint(x: pos,y: from) : CGPoint(x: from,y: pos)); path.addLine(to: guide["vertical"].flag ? CGPoint(x: pos,y: to) : CGPoint(x: to,y: pos))
                // style: exception (Document and canvas content: a smart guide on the slide)
                context.stroke(path, with: .color(SenkoColor.ember), lineWidth: 1)
            }
            let points = state["path"].array.map { CGPoint(x: $0.array[0].number * scale, y: $0.array[1].number * scale) }
            var path = Path(); if let first = points.first { path.move(to: first); for point in points.dropFirst() { path.addLine(to: point) } }
            // style: exception (Document and canvas content: the path being drawn on the slide)
            context.stroke(path, with: .color(SenkoColor.ember), lineWidth: 2)
            for point in points { context.fill(Path(ellipseIn: CGRect(x: point.x-5, y: point.y-5, width: 10, height: 10)), with: .color(SenkoColor.ember)) }
            // style: exception (Document and canvas content: the connection sites on the slide)
            for point in state["sites"].array { let x = point.array[0].number * scale, y = point.array[1].number * scale; context.stroke(Path(ellipseIn: CGRect(x: x-5, y: y-5, width: 10, height: 10)), with: .color(SenkoColor.ember), lineWidth: 1) }
        }.allowsHitTesting(false).accessibilityHidden(true)
    }
}

struct DeckMasterRail: View {
    @Bindable var model: DeckModel
    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack {
                Text("Editing master").senkoType(.headline)
                Button("Close master") { Task { await model.command("view.closeMaster") } }.frame(minHeight: 48)
                ForEach(model.state["document"]["masters"].array, id: \.self) { master in
                    Menu(master["name"].text.isEmpty ? AppLocalized("Master \(Int(master["index"].number) + 1)") : master["name"].text) {
                        Button("Edit master") { Task { await model.command("view.slideMaster", ["master": master["index"]]) } }
                        ForEach(master["layouts"].array, id: \.self) { layout in Button(layout["name"].text) { Task { await model.command("view.slideMaster", ["master": master["index"], "layout": layout["index"]]) } } }
                    }.frame(minHeight: 48)
                }
            }.padding(.horizontal, 16)
        }.background(SenkoColor.surface)
    }
}
