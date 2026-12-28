import SwiftUI
import PhotosUI
import UniformTypeIdentifiers

struct ImagesEditorView: View {
    @Bindable var model: ImagesEditorModel
    /// Tests: the Duo side rail as given instead of the window's (`WindowMetrics.hasSideRail`), as OfficeEditorView's.
    var sideRailOverride: Bool? = nil
    let onClose: () -> Void
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.displayScale) private var displayScale
    @ScaledMetric(relativeTo:.caption) private var toolHeight: CGFloat = 56
    @ScaledMetric(relativeTo:.caption) private var toolWidth: CGFloat = 64
    @ScaledMetric(relativeTo:.title3) private var toolIcon: CGFloat = 24
    @State private var addingImage = false
    @State private var pickingPhoto = false
    @State private var photo: PhotosPickerItem?
    @Environment(\.windowSize) private var windowSize
    @State private var sharing: ImagesExportFile?
    @State private var pendingWarnings: [String] = []
    @State private var renaming = false
    @State private var sizing = false
    @State private var deleting = false
    @State private var showingHistory = false
    /// The wide panel's upper half (Properties | History); kept while the layout switches, as every sheet here is.
    @State private var panelTab: ImagesPanelTab = .properties
    /// The colour pair's picker (wide tool column). Presented from the editor, not the chip, so a fold or rotation
    /// that hides the column leaves it open.
    @State private var pickingColor: ImagesColorSlot?
    @State private var inspectorHeight: CGFloat = 232
    @State private var stripWidth: CGFloat = 0
    /// The hinge (foldable iPhone): half-open with the inner display in landscape lays the editor out on the fold.
    @State private var hinge: HingePosture = .unavailable
    /// Where the editor's area sits in its window (whole points), measured off the body so a move of the area doesn't
    /// re-run it: with the hinge and the window size it places the crease.
    @State private var areaOrigin: CGPoint = .zero
    /// The editor's leading and trailing safe-area insets (a landscape notch, a folded Duo's edges): the header's bar
    /// lays its items out inside them.
    @State private var headerInsets: (leading: CGFloat, trailing: CGFloat) = (0, 0)
    /// iPhone Duo's outer display: the header's buttons stack in the side rail, as the Docs editor's (see `tracksSideRail`).
    @State private var sideRail = WindowMetrics.hasSideRail()
    /// Bumped when the keyboard-shortcut host may have lost the first responder (a sheet closed, typing ended, the
    /// scene came back, the canvas was touched): it takes the keys back unless a text input on screen holds them.
    @State private var keyReclaim = 0
    /// The phone panel's scroll (reset per tool): Layers typing on a fold scrolls its rows into view.
    @State private var panelScroll = ScrollPosition(edge: .top)
    /// Lets go of Ask Senko when the editor really leaves (ImagesEditorHost holds the editor strongly).
    @State private var askTeardown = ImagesAskTeardown()

    /// The glyph box inside a toolbar button: the system adds ~14pt of padding, so 30 measures a 44pt-wide target.
    private static let headerGlyphWidth: CGFloat = 30
    /// Tabletop while typing: the room the open panel keeps above the keyboard (a few rows and the field).
    private static let tabletopTypingPanel: CGFloat = 220
    /// Where Ask Senko's phone sheet rests (global): the picture fits above it, so its result is in view while you read.
    @State private var askSheetTop: CGFloat?
    /// A bottom inset above this is an on-screen keyboard (the home indicator and a hardware keyboard's shortcut bar
    /// stay under it).
    private static let keyboardInset: CGFloat = 100

    var body: some View {
        NavigationStack {
            // The editor, with Ask Senko's panel over it (phone sheet) or beside it (side column, the editor moved over).
            ZStack {
                GeometryReader { geometry in
                    // A pure function of the area: switching never touches the document, tool, zoom or an open transform,
                    // and the canvas keeps its place (and identity) in the row whichever arrangement shows.
                    // The bottom inset counts: an on-screen keyboard (typing a layer name) must not flip the layout to compact.
                    // Tabletop (a half-open fold) keys off the crease, which sits at the window's midline.
                    let area = CGSize(width: geometry.size.width, height: geometry.size.height + geometry.safeAreaInsets.bottom)
                    let crease = ImagesLayout.crease(posture: hinge, windowSize: windowSize.orKeyWindowSize,
                                                     frameInWindow: CGRect(origin: areaOrigin, size: area))
                    let layout = ImagesLayout.mode(width: area.width, height: area.height,
                                                   accessibility: typeSize.isAccessibilitySize, crease: crease,
                                                   minWidth: ImagesLayout.debugWideMinWidth)
                    let wide = layout == .wide
                    let tabletop = layout == .tabletop
                    // Tabletop: the upright half (above the crease) holds the title row and the canvas with its floating
                    // toolbar; the flat half holds the open tool's panel, the Move or Crop bar, and the tool strip. Nothing
                    // spans the crease. The same views as the phone's, in the same slots: only their frames change, so a
                    // posture change keeps the canvas, an open panel and any rename or transform in progress.
                    // Typing (a layer's inline rename): the keyboard rises over the flat half. When what is left below the
                    // crease can't hold the panel, the canvas gives up height so the panel, and the field in it, stay above
                    // the keyboard; the tool strip steps aside meanwhile. The split returns when the keyboard goes.
                    let stripHeight = toolHeight + 16
                    // A hardware keyboard covers nothing: the strip stays (the inset is the home indicator or the shortcut bar).
                    let keyboardUp = geometry.safeAreaInsets.bottom > Self.keyboardInset
                    let typing = tabletop && model.textEditing && keyboardUp
                    let squeezed = typing && geometry.size.height - (crease ?? 0) < stripHeight + Self.tabletopTypingPanel
                    let upperHeight: CGFloat? = !tabletop ? nil
                        : squeezed ? max(0, min(crease ?? 0, geometry.size.height - Self.tabletopTypingPanel)) : crease
                    let flatHeight = max(0, geometry.size.height - (upperHeight ?? 0))
                    // Ask Senko's sheet over the phone's tool area (or the fold's flat half): the strip under it steps aside,
                    // keeping its room, so the canvas doesn't resize (Slides' S4 #16).
                    let askCovers = !wide && model.askOpen && askPlacement == .sheet
                    let stripHidden = typing || askCovers
                    VStack(spacing: 0) {
                        VStack(spacing: 0) {
                            header(wide: wide)
                            HStack(spacing: 0) {
                                if wide { toolColumn }
                                // The canvas and the bar under it are one rounded panel, a hairline between them.
                                VStack(spacing: 0) {
                                    // Clipped to its frame: squeezed on a fold while typing, its floating toolbar must not
                                    // draw over the title row.
                                    ImagesCanvas(model: model, sheetTop: askCovers ? askSheetTop : nil,
                                                 addPhoto: { pickingPhoto = true }, addFile: { addingImage = true }).clipped()
                                    // A phone with Layers open: the bar steps aside (the panel has its own +), the canvas
                                    // takes its room.
                                    if ImagesCanvasBarRules.shows(layout: layout, tool: model.selectedTool) {
                                        hairline
                                        ImagesCanvasBar(model: model, wide: wide, addPhoto: { pickingPhoto = true }, addFile: { addingImage = true })
                                    }
                                }
                                .clipShape(RoundedRectangle(cornerRadius: Self.panelRadius, style: .continuous))
                                .padding(Self.panelInset)
                                if wide { widePanel(height: geometry.size.height) }
                            }
                        }
                        .frame(height: upperHeight)
                        .clipped()
                        if !wide {
                            VStack(spacing: 0) {
                                if model.selectedTool == .move {
                                    // Move keeps the canvas: its context bar stands in for the panel.
                                    ImagesMoveBar(model: model, compact: true).transition(.opacity)
                                } else if model.selectedTool == .crop {
                                    ImagesCropBar(model: model, compact: true).transition(.opacity)
                                } else if model.selectedTool != nil {
                                    // Layers: P3's wide arrangement (Blend + Opacity, the rows in their own scroller, the icon
                                    // toolbar), header included at most 45% of the editor yet three rows in view while the
                                    // canvas keeps 30%; the layer's extras scroll in under it. On a fold, the rows take what the flat half leaves over the
                                    // strip; typing there (the panel squeezed over the keyboard), as little as one row, so the
                                    // rename field stays above the keyboard.
                                    let layers = model.selectedTool == .layers
                                    // Other tools' panel (Adjust's too: its Dials and Looks pages fit it): a share of the
                                    // editor (the rest scrolls). On a fold, Adjust decides from the flat half's room whether
                                    // its looks row fits above the dials or waits behind the header's Looks.
                                    let toolPanelMax = max(88, min(280, geometry.size.height * 0.42 - 48))
                                    let adjustRoom: CGFloat? = tabletop ? flatHeight - stripHeight - Self.panelHeaderHeight - 24 : nil
                                    let rowsMax = !tabletop ? ImagesLayersPanel.phoneRowsMaxHeight(editor: geometry.size.height, strip: stripHeight)
                                        : typing ? max(ImagesLayersPanel.rowHeight, flatHeight - ImagesLayersPanel.phoneChrome)
                                        : max(ImagesLayersPanel.rowHeight * 3, flatHeight - ImagesLayersPanel.phoneChrome - stripHeight)
                                    VStack(spacing: 0) {
                                        inspectorHeader(tool: model.selectedTool, closable: true, adjustRoom: adjustRoom)
                                        // As tall as the tool's controls, up to a share of the screen; the rest scrolls.
                                        ScrollView {
                                            inspector(model.selectedTool, layersRowsMax: rowsMax, adjustRoom: adjustRoom)
                                                .padding(.horizontal, layers ? 0 : 16)
                                                // Adjust's ruler carries its own air below the knob.
                                                .padding(.bottom, layers ? 0 : model.selectedTool == .adjustments ? 4 : 16)
                                                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { inspectorHeight = $0 }
                                        }.id(model.selectedTool)
                                            .scrollBounceBehavior(.basedOnSize)
                                            // Room under the last row, so it scrolls clear of the tool strip's edge.
                                            .contentMargins(.bottom, 8, for: .scrollContent)
                                            .scrollPosition($panelScroll)
                                            // A rename on a fold, the panel squeezed over the keyboard: the rows (and the field in
                                            // them, which their own scroller keeps in view) come up past the Blend line.
                                            .onChange(of: typing && layers) { _, renaming in
                                                if renaming { panelScroll.scrollTo(y: ImagesLayersPanel.blendLineHeight) }
                                            }
                                            // Layers: its 45% (less the header above); other tools a smaller share.
                                            // On a fold the panel has the flat half above the strip to itself.
                                            .frame(height: tabletop ? nil : min(inspectorHeight + 8, max(88, layers
                                                ? ImagesLayersPanel.phoneMaxHeight(editor: geometry.size.height, strip: stripHeight) - Self.panelHeaderHeight
                                                : toolPanelMax)))
                                            .frame(maxHeight: tabletop ? .infinity : nil)
                                            .accessibilityIdentifier("images.inspector")
                                    }
                                        .background(SenkoColor.surface)
                                        .overlay(alignment: .top) { hairline }
                                        // A fade in place: a sliding panel would move its buttons under a tap.
                                        .transition(.opacity)
                                }
                                ScrollViewReader { proxy in
                                    // Whole tiles only: the visible width holds a whole number of slots and scrolling snaps
                                    // to them, so no label is ever cut mid-word. The scroll indicator says there is more.
                                    ScrollView(.horizontal) { tools(vertical: false, slot: stripSlot, compact: true).scrollTargetLayout() }
                                        .contentMargins(.horizontal, 8, for: .scrollContent)
                                        .scrollTargetBehavior(.viewAligned(limitBehavior: .never))
                                        .scrollIndicatorsFlash(onAppear: true)
                                        .frame(height: typing ? 0 : stripHeight)
                                        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { stripWidth = $0 }
                                        .accessibilityLabel("Image tools").accessibilityIdentifier("images.tools")
                                        .onChange(of: model.selectedTool) { _, tool in
                                            guard let tool else { return }
                                            withSenkoAnimation(.standard, reduceMotion: reduceMotion) { proxy.scrollTo(tool) }
                                        }
                                }
                                .background(SenkoColor.surface)
                                .overlay(alignment: .top) { hairline }
                                .opacity(stripHidden ? 0 : 1).allowsHitTesting(!stripHidden).disabled(askCovers).accessibilityHidden(stripHidden)
                            }
                            // On a fold, the flat half from the crease down: the bars sit by the strip, near the hands.
                            .frame(height: tabletop ? flatHeight : nil, alignment: .bottom)
                            .background(alignment: .top) {
                                // No tool open: the flat half shows wide Properties' Add and Image, scrolling above the
                                // strip. Kept out of the panel's if-chain, whose branches hold the inspector a rename is
                                // typed into.
                                if tabletop {
                                    SenkoColor.surface.overlay(alignment: .top) {
                                        if ImagesNoToolPane.shows(layout: layout, tool: model.selectedTool) {
                                            ScrollView {
                                                noToolPane.padding(.horizontal, 16).padding(.top, 12).padding(.bottom, 12)
                                            }
                                            .scrollBounceBehavior(.basedOnSize)
                                            .scrollIndicatorsFlash(onAppear: true)
                                            .overlay(alignment: .bottom) { scrollFade }
                                            .padding(.bottom, stripHidden ? 0 : stripHeight)
                                        }
                                    }
                                }
                            }
                            .overlay(alignment: .top) { if tabletop { hairline } }
                        }
                    }
                    .animation(SenkoMotion.animation(.standard, reduceMotion: reduceMotion), value: model.askOpen)
                    .animation(SenkoMotion.animation(.standard, reduceMotion: reduceMotion), value: model.selectedTool == nil)
                    // The hardware keyboard's shortcuts (src/shared/images/shortcuts/cases.json): one host behind every
                    // arrangement (compact, wide, tabletop), so a fold or rotation keeps it.
                    .background(ImagesKeyCommandHost(model: model, reclaim: keyReclaim))
                    .foregroundStyle(SenkoColor.ink)
                    // History stays open as a sheet if it was (the wide layout's tab shows the same list).
                    .onChange(of: layout, initial: true) { _, value in model.layoutMode = value }
                    .onHingePostureChange { hinge = $0 }
                    .onGeometryChange(for: CGPoint.self) { proxy in
                        let origin = proxy.frame(in: .global).origin
                        return CGPoint(x: origin.x.rounded(), y: origin.y.rounded())
                    } action: { areaOrigin = $0 }
                    .onGeometryChange(for: [CGFloat].self) { proxy in
                        [proxy.safeAreaInsets.leading.rounded(), proxy.safeAreaInsets.trailing.rounded()]
                    } action: { headerInsets = ($0[0], $0[1]) }
                    // In the GeometryReader, so the bar follows the same computed layout as the body (no frame of lag).
                    .toolbar {
                        // Duo's outer display with the panel open: Close and the header's buttons move into the side rail
                        // around the panel's model and ✕ (`askOnRail`), so the bar keeps nothing the system would put there.
                        if !askOnRail {
                            // On the Duo the system moves this plain item into the rail in its own circle: ink there,
                            // not the editor's ember tint, like every other screen's rail ✕ (as the Docs editor's).
                            ToolbarItem(placement: .topBarLeading) {
                                if sideRail {
                                    closeButton(Image(systemName: "xmark").foregroundStyle(SenkoColor.ink)).tint(SenkoColor.ink)
                                } else {
                                    closeButton(SenkoJoinedClose { Image(systemName: "xmark") })
                                        .opensInWindow(ownsSurface: false, leave: {
                                            guard await model.close() else { return false }
                                            onClose()
                                            return true
                                        }, route: {
                                            .images(projectURL: await model.coordinator.projectURL(model.id))
                                        })
                                }
                            }
                        }
                        // Wide: one header line, Close followed by the title row's name, save state, size and zoom.
                        if wide {
                            ToolbarItem(placement: .topBarLeading) { titleLine(wide: true).padding(.horizontal, 8) }
                                .sharedBackgroundVisibility(.hidden)
                        }
                        if askOnRail {
                            // In the side rail (railClose, railTools).
                        } else if sideRail {
                            // iPhone Duo's outer display: a group, as the Docs editor's, which the system stacks in the
                            // side rail under the clock (a single HStack item stays in the bar).
                            ToolbarItemGroup(placement: .topBarTrailing) {
                                ForEach(headerItems, id: \.self) { item in headerButton(item, wide: false) }
                            }
                        } else {
                            // One item, one capsule: the buttons sit side by side with no gaps (P4 fix round 1), so every
                            // item stays in the bar on every phone.
                            ToolbarItem(placement: .topBarTrailing) {
                                HStack(spacing: 0) {
                                    ForEach(headerItems, id: \.self) { item in headerButton(item, wide: wide) }
                                }
                                .padding(.horizontal, ImagesChrome.pillInset)
                            }
                        }
                    }
                }
                .padding(.trailing, askSideWidth)
                askPanel
            }
            .onPreferenceChange(EditorChatSheetTopKey.self) { askSheetTop = $0 }
            .animation(SenkoMotion.animation(.standard, reduceMotion: reduceMotion), value: model.askOpen)
            .tracksSideRail($sideRail)
            // Duo's rail while the panel is open (`askOnRail`): Close on top, the panel's model and Minimize next (its
            // `railTopInset`), then the header's buttons.
            .sideRailActions(askOnRail) { railClose }
            .sideRailActions(askOnRail, topInset: railStep * 3) { railTools }
            .background(SenkoColor.paper)
            #if DEBUG
            // `-imagesDebugKeyboardHeight <points>`: a stand-in on-screen keyboard while a field has focus, for the
            // simulators, which attach a hardware keyboard (no software keyboard rises). It takes the bottom of the
            // area exactly as the keyboard's safe area does.
            .safeAreaInset(edge: .bottom, spacing: 0) {
                let height = UserDefaults.standard.double(forKey: "imagesDebugKeyboardHeight")
                if height > 0, model.textEditing {
                    SenkoColor.secondary.opacity(0.5).frame(height: height).accessibilityElement()
                        .accessibilityIdentifier("images.debug.keyboard")
                }
            }
            #endif
            // The title row under the bar shows the name in full; the bar's own copy (which the actions
            // squeeze to "Untitl…") is removed, but the screen keeps its title for VoiceOver and presentation.
            .navigationTitle(model.snapshot.title)
            .toolbar(removing: .title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(SenkoColor.paper, for: .navigationBar)
            .toolbarBackground(.visible, for: .navigationBar)
        }
        #if DEBUG
        .frame(maxWidth: ImagesChrome.debugEditorWidth ?? .infinity, maxHeight: ImagesChrome.debugEditorHeight ?? .infinity,
               alignment: .top)
        #endif
        .tint(SenkoColor.ember)
        .interactiveDismissDisabled()
        .task { await model.observe() }
        .onAppear {
            askTeardown.model = model
            // A document chat tapped in the chat list opened the image here with Ask Senko's panel (ImagesProjectScreen).
            if model.askOnAppear {
                model.askOnAppear = false
                model.openAsk(withSelection: false)
            }
        }
        .onChange(of: scenePhase) { _, phase in
            // Going to the background applies a layer name being typed, then saves (Android's ON_STOP). Inactive (Control
            // Center, the app switcher) only saves: a rename in progress stays open.
            switch phase {
            case .background:
                // Ask's squash and the save run under a background-task assertion, so iOS gives them time to finish.
                let assertion = EditorBackgroundAssertion()
                Task {
                    await model.enteredBackground()
                    assertion.end()
                }
            case .inactive: Task { await model.save() }
            default: keyReclaim += 1
            }
        }
        .onChange(of: presentationKey) { _, _ in keyReclaim += 1 }
        .onChange(of: model.textEditing) { _, typing in if !typing { keyReclaim += 1 } }
        .onChange(of: model.selectedTool) { _, _ in keyReclaim += 1; panelScroll = ScrollPosition(edge: .top) }
        .environment(\.imagesReclaimKeys, { keyReclaim += 1 })
        .photosPicker(isPresented:$pickingPhoto, selection:$photo, matching:.images, preferredItemEncoding:.compatible)
        .onChange(of:photo) { _, item in
            guard let item else { return }
            Task {
                defer { photo = nil }
                do {
                    let image = try await ImagesImportedImage.loadPhoto(item)
                    await model.addImage(image)
                } catch { model.error = ImagesEditorModel.message(error) }
            }
        }
        .fileImporter(isPresented:$addingImage, allowedContentTypes:[.image, .data]) { result in
            switch result {
            case .success(let url): Task { await model.addImage(from:url) }
            case .failure(let error):
                let cocoa = error as NSError
                if cocoa.domain != NSCocoaErrorDomain || cocoa.code != NSUserCancelledError { model.error = ImagesEditorModel.message(error) }
            }
        }
        .sheet(item: $sharing, onDismiss: {
            if !pendingWarnings.isEmpty { model.error = pendingWarnings.joined(separator: "\n"); pendingWarnings = [] }
        }) { file in
            ImagesActivityView(url: file.url) { sharing = nil }
                .presentationDetents([.medium, .large]).ignoresSafeArea()
                // The export was written for this sheet only; once it is gone, so is the file.
                .onDisappear { file.remove() }
        }
        .sheet(isPresented: $renaming) {
            OfficeRenameSheet(title: model.snapshot.title, heading: "Rename Image") { title in Task { await model.rename(to: title) } }
        }
        .sheet(isPresented: $showingHistory) { ImagesHistorySheet(model: model) }
        .sheet(isPresented: $model.positioning) { ImagesMovePositionSheet(model: model) }
        .sheet(item: $pickingColor) { slot in
            ImagesColorPickerSheet(color: slot == .foreground ? $model.brushColor : $model.secondaryColor,
                                   title: slot == .foreground ? "Foreground color" : "Background color") { pickingColor = nil }
        }
        .sheet(isPresented: $sizing) {
            ImagesImageSizeSheet(width: model.snapshot.width, height: model.snapshot.height, busy: model.busy) { w, h in Task { await model.resize(width: w, height: h) } }
        }
        .alert("Delete Image?", isPresented: $deleting) {
            Button("Delete", role: .destructive) { Task { if await model.delete() { onClose() } } }
            Button("Cancel", role: .cancel) {}
        } message: { Text("“\(model.snapshot.title)” will be permanently deleted. The source file is unchanged.") }
        .task(id: [model.agentNotice ? 1 : 0, Int(model.snapshot.agentRevision ?? 0)]) {
            guard model.agentNotice else { return }
            try? await Task.sleep(for: ImagesEditorModel.agentNoticeSeconds)
            if !Task.isCancelled { model.agentNotice = false }
        }
        .sheet(item: $model.selectedCommand) { command in
            // Half height with the canvas live behind it, so the form's preview shows on the image (undimmed); the
            // canvas only pans and zooms meanwhile.
            ImagesCommandForm(model:model, command:command)
                .presentationDetents([.medium, .large])
                .presentationBackgroundInteraction(.enabled(upThrough: .medium))
        }
        .alert("Images", isPresented: Binding(get: { model.error != nil }, set: { if !$0 { model.error = nil } })) {
            Button("OK", role: .cancel) {}
        } message: { Text(model.error ?? "") }
    }

    /// Ask Senko in the header: the Senko mark on phones, a pill with its name on wide windows. It opens the panel with the
    /// selection on its chip when there is one (P4 Task 5 ruling; Slides' bar opens it empty). While Senko works with the
    /// panel minimized, the ember ring turns around the mark.
    @ViewBuilder private func askButton(wide: Bool) -> some View {
        let open = { model.openAsk(withSelection: true) }
        let working = model.askMinimized && model.askWorking
        if wide {
            Button(action: open) {
                HStack(spacing: 6) {
                    SenkoMark.scaledImage(base: .large, relativeTo: .body, upTo: .display).accessibilityHidden(true)
                        .askSenkoWorkingRing(working, inset: -5)
                    Text(AppLocalized("Ask Senko")).lineLimit(1)
                }
                .senkoType(.body, emphasis: true)
                .padding(.horizontal, SenkoSpace.s12)
                .frame(minHeight: 44)
                .foregroundStyle(SenkoColor.ember)
                .background(SenkoColor.ember.opacity(SenkoOpacity.toneFill), in: Capsule())
                .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .hoverEffect(.highlight)
            .accessibilityAddTraits(model.askOpen ? .isSelected : [])
            .askSenkoWorkingValue(working)
            .accessibilityIdentifier("images.ask")
        } else {
            Button(action: open) {
                SenkoMark.image(size: .large).askSenkoWorkingRing(working, inset: -7)
                    .frame(width: ImagesChrome.headerButton, height: ImagesChrome.headerButton)
                    .contentShape(Rectangle())
            }
            .foregroundStyle(SenkoColor.ember)
            .accessibilityLabel(AppLocalized("Ask Senko"))
            .accessibilityAddTraits(model.askOpen ? .isSelected : [])
            .askSenkoWorkingValue(working)
            .accessibilityIdentifier("images.ask")
        }
    }

    /// Where Ask Senko's panel sits (the panel resolves the same): the phone's sheet, or a side column in an expanded
    /// window, where the editor makes room for it. Tabletop uses this placement too (phase 4 plan: the shared placement
    /// has no horizontal-hinge input yet).
    private var askPlacement: EditorChatPanelPlacement {
        EditorChatPanelPlacement.resolve(windowSize: windowSize.orKeyWindowSize, idiom: UIDevice.current.userInterfaceIdiom,
                                         hasSideRail: hasSideRail)
    }

    /// iPhone Duo's outer display with the panel open: the editor's bar and the panel's model and ✕ share the side rail
    /// as one column (`railClose`, the panel, `railTools`).
    private var hasSideRail: Bool { sideRailOverride ?? sideRail }

    private var askOnRail: Bool { model.askOpen && hasSideRail && askPlacement == .sheet }

    /// The side column's width while the panel is open there; 0 otherwise.
    private var askSideWidth: CGFloat {
        guard model.askOpen, case .side(let width) = askPlacement else { return 0 }
        return width
    }

    /// Ask Senko's chat panel while it is open: the phone's sheet over the tool area, or the column beside the editor.
    @ViewBuilder private var askPanel: some View {
        if model.askOpen, let session = model.askSession, let host = model.askHost {
            // Close keeps the rail's first slot; model and Minimize go under it (Minimize, not a second ✕: the panel hides
            // and Senko keeps working; Ask brings it back). Both give the key host its first responder back.
            EditorChatPanel(session: session, state: host.state, idPrefix: "images.ask", sideRail: sideRailOverride, railTopInset: askOnRail ? railStep : 0,
                            onOpenSettings: openAISettings, onMinimize: {
                                model.minimizeAsk()
                                keyReclaim += 1
                            }) {
                model.closeAsk()
                keyReclaim += 1
            }
            .id(host.projectID)
            .transition(reduceMotion ? .opacity : .move(edge: .bottom).combined(with: .opacity))
        }
    }

    /// Close: usable while Ask Senko holds the image (close() stops it and waits for its squash first).
    private func closeButton<Label: View>(_ label: Label) -> some View {
        Button { Task { if await model.close() { onClose() } } } label: { label }
            .accessibilityLabel("Close")
            .disabled(model.busy && !model.askHolding).accessibilityIdentifier("images.editor.done")
    }

    /// iPhone Duo's outer display with Ask Senko's panel open: Close keeps the rail's first slot (the panel's model and ✕
    /// go under it); the header's Undo, Redo, Share and ⋯ follow (`railTools`).
    private var railClose: some View {
        closeButton(SenkoCircleLabel(symbol: "xmark")).buttonStyle(.plain)
    }

    @ViewBuilder private var railTools: some View {
        Button { Task { model.agentNotice = false; await model.apply(.undo) } } label: { SenkoCircleLabel(symbol: "arrow.uturn.backward") }
            .buttonStyle(.senkoCircle)
            .accessibilityLabel("Undo").accessibilityIdentifier("images.undo").disabled(!model.canUndoNow || model.busy)
        Button { Task { await model.apply(.redo) } } label: { SenkoCircleLabel(symbol: "arrow.uturn.forward") }
            .buttonStyle(.senkoCircle)
            .accessibilityLabel("Redo").accessibilityIdentifier("images.redo").disabled(!model.canRedoNow || model.busy)
        Menu { shareFormats } label: { SenkoCircleLabel(symbol: "square.and.arrow.up") }
            .menuStyle(.button).buttonStyle(.plain)
            .accessibilityLabel("Share").accessibilityIdentifier("images.editor.share").disabled(model.busy)
        Menu { actionsMenu(wide: false) } label: { SenkoCircleLabel(symbol: "ellipsis") }
            .menuStyle(.button).buttonStyle(.plain)
            .accessibilityLabel("Image actions").accessibilityIdentifier("images.editor.actions").disabled(model.busy)
    }

    /// One rail item and the gap under it: the system's slot height plus 12 (WindowMetrics.sideRailSlot).
    private var railStep: CGFloat {
        (WindowMetrics.keyWindow.map { WindowMetrics.sideRailSlot($0).height } ?? SenkoControl.hitArea) + 12
    }

    /// "Open AI Settings" (the panel's no-model route): the editor closes (every change is saved, Ask stops) and
    /// Settings › Providers opens, as Slides.
    private func openAISettings() {
        Task {
            guard await model.close() else { return }
            onClose()
            try? await Task.sleep(for: .milliseconds(500))
            await UIApplication.shared.open(EditorChatSettings.url)
        }
    }

    /// What is presented over the editor: a change may hand the keys back to the shortcut host.
    private var presentationKey: [Bool] {
        [sharing != nil, renaming, sizing, deleting, showingHistory, pickingColor != nil, model.positioning,
         model.selectedCommand != nil, model.error != nil, addingImage, pickingPhoto]
    }

    /// One tile's slot in the phone strip: the strip's width split into the most whole tiles that fit,
    /// or the natural width when every tool fits.
    private var stripSlot: CGFloat {
        ImagesChrome.toolSlot(available: stripWidth - 16, natural: toolWidth, count: ImagesTool.visible(compact: true).count)
    }

    private func tools(vertical: Bool, slot: CGFloat, compact: Bool) -> some View {
        let layout = vertical ? AnyLayout(VStackLayout(spacing: 4)) : AnyLayout(HStackLayout(spacing: 0))
        return layout {
            ForEach(ImagesTool.visible(compact: compact)) { tool in
                let selected = model.selectedTool == tool.id
                Button { model.openTool(selected ? nil : tool.id) } label: {
                    if vertical {
                        // The wide column's 52-pt tile (Videos' wide column): icon over a small label, the open tool on
                        // `raised` with the ember tint.
                        VStack(spacing: 2) {
                            Image(systemName: tool.symbol).senkoIcon(SenkoIconSize.control, weight: selected ? .semibold : .regular).frame(height: 22)
                            Text(LocalizedStringKey(tool.title)).senkoType(.micro, emphasis: true)
                                .lineLimit(2).multilineTextAlignment(.center).senkoFit(.strong)
                        }
                        .foregroundStyle(selected ? SenkoColor.ember : SenkoColor.secondary)
                        .frame(width: Self.columnTile).frame(minHeight: Self.columnTile)
                        .background(selected ? SenkoColor.raised : .clear, in: RoundedRectangle(cornerRadius: SenkoRadius.md))
                        .contentShape(RoundedRectangle(cornerRadius: SenkoRadius.md))
                    } else {
                        // One icon box for every symbol, so the labels share a baseline.
                        VStack(spacing: 4) {
                            Image(systemName: tool.symbol).senkoIcon(SenkoIconSize.control, weight: selected ? .semibold : .regular)
                                .frame(width: toolIcon + 8, height: toolIcon)
                            Text(LocalizedStringKey(tool.title)).senkoType(.micro, emphasis: true).lineLimit(1).senkoFit(.moderate)
                        }
                        .foregroundStyle(selected ? SenkoColor.ember : SenkoColor.secondary)
                        .frame(width: max(1, slot - 2)).frame(minHeight:toolHeight)
                        .background(selected ? SenkoColor.ember.opacity(SenkoOpacity.toneFill) : .clear, in: RoundedRectangle(cornerRadius: SenkoRadius.md))
                        .contentShape(RoundedRectangle(cornerRadius: SenkoRadius.md))
                    }
                }.buttonStyle(.plain).hoverEffect(.highlight)
                    .frame(width: vertical ? nil : slot)
                    .accessibilityIdentifier("images.tool.\(tool.id.rawValue)")
                    .accessibilityAddTraits(selected ? .isSelected : [])
            }
            if vertical { Spacer() }
        }.padding(.vertical, 8).padding(.horizontal, vertical ? (Self.columnWidth - Self.columnTile) / 2 : 0)
    }

    /// The wide tool column: 60pt, a 52pt tile per tool (icon over its short label), as Videos'.
    private static let columnWidth: CGFloat = 60
    private static let columnTile: CGFloat = 52
    /// The canvas panel (the canvas and its bar): its corner radius and its inset from the editor's edges.
    private static let panelRadius: CGFloat = 12
    private static let panelInset: CGFloat = 8
    /// The wide panel beside the canvas.
    private static let panelWidth: CGFloat = 300
    /// `ImagesPanelHeader`'s height (44pt row and 12pt above it).
    private static let panelHeaderHeight: CGFloat = 56
    /// The wide Layers panel's Blend + Opacity line, hairline and toolbar around its rows.
    private static let wideLayersChrome: CGFloat = 44 + 1 + 44 + 12 + 8

    /// The bottom edge of a wide panel's scroll region: content fades into the surface, so a row cut by the edge reads
    /// as "more below" rather than a clipped control.
    private var scrollFade: some View {
        LinearGradient(colors: [SenkoColor.surface.opacity(0), SenkoColor.surface], startPoint: .top, endPoint: .bottom)
            .frame(height: 24).allowsHitTesting(false).accessibilityHidden(true)
    }

    /// The wide layout's left column: every tool the wide layout has (Erase; not Layers, whose panel is always open),
    /// then the foreground/background colour pair.
    private var toolColumn: some View {
        VStack(spacing: 0) {
            ScrollView { tools(vertical: true, slot: Self.columnTile, compact: false) }
                .scrollBounceBehavior(.basedOnSize)
                .accessibilityLabel("Image tools").accessibilityIdentifier("images.tools")
            hairline
            ImagesColorPair(model: model) { pickingColor = $0 }
        }
        .frame(width: Self.columnWidth).background(SenkoColor.surface)
        .overlay(alignment: .trailing) { SenkoColor.line.frame(width: 1 / displayScale) }
    }

    /// The wide layout's right panel: Properties | History over the Layers panel, which is always open.
    private func widePanel(height: CGFloat) -> some View {
        // Layers on Properties is the panel below: the tab says what any other tool would.
        let tool = model.selectedTool == .layers ? nil : model.selectedTool
        // The tabs, the 48-pt controls and the body-size labels share a short column: the tabs sit close to the top and
        // to the tool's header (which brings its own 12 above), and the tool's rows sit 8 apart, so the first slider
        // shows whole above Layers on the Duo's inner display.
        return VStack(spacing: 0) {
            ImagesPanelTabs(selection: $panelTab).padding(.horizontal, SenkoSpace.s12).padding(.top, SenkoSpace.s2)
            Group {
                switch panelTab {
                case .properties:
                    VStack(spacing: 0) {
                        inspectorHeader(tool: tool, closable: false, wide: true)
                        ScrollView {
                            VStack(alignment: .leading, spacing: SenkoSpace.s12) {
                                inspector(tool, wide: true)
                                // The selected layer's extras (adjustment settings, mask view, Smart Object) are its
                                // properties, under their own header (Android's wide Properties).
                                if model.snapshot.document?.active != nil {
                                    sectionLabel("Layer")
                                    layerProperties
                                }
                            }
                            .frame(maxWidth: .infinity, alignment: .leading).disabled(model.busy)
                            .padding(.horizontal, 16).padding(.bottom, 20)
                        }.id(tool)
                            .scrollIndicatorsFlash(onAppear: true)
                            .accessibilityIdentifier("images.inspector")
                            .overlay(alignment: .bottom) { scrollFade }
                    }
                case .history:
                    // The panel scrolls to its current row through this ScrollView.
                    ScrollView { ImagesHistoryPanel(model: model).padding(.horizontal, 12).padding(.vertical, 8) }
                        .accessibilityIdentifier("images.panel.history")
                }
            }
            .frame(maxHeight: .infinity)
            hairline
            VStack(spacing: 0) {
                ImagesPanelHeader(tool: ImagesTool.supported.first { $0.id == .layers }, title: "Layers", closable: false) {}
                // Blend and Opacity, the rows (only they scroll; three at least), the icon toolbar: about half the panel.
                ImagesLayersPanel(model: model, addPhoto: { pickingPhoto = true }, addFile: { addingImage = true },
                                  rowsMaxHeight: max(ImagesLayersPanel.rowHeight * 3, height * 0.5 - Self.panelHeaderHeight - Self.wideLayersChrome))
                    // A row drag outlives the rename it commits as it starts (Android keeps it the same way).
                    .disabled(model.busy && !model.layerDragActive)
                    .padding(.bottom, 8)
            }
        }
        // The column's width bounds its controls: the swatch row and sliders fit it, never spill past the screen.
        .frame(width: Self.panelWidth).clipped().background(SenkoColor.surface)
        .overlay(alignment: .leading) { SenkoColor.line.frame(width: 1 / displayScale) }
    }

    /// The width the header lays out in: the window's inside its horizontal safe-area insets (ImagesChrome.headerWidth),
    /// or, in UI tests, `-imagesDebugEditorWidth` when that is narrower.
    private var headerWidth: CGFloat {
        let safe = ImagesChrome.headerWidth(window: windowSize.orKeyWindowSize.width, leading: headerInsets.leading,
                                            trailing: headerInsets.trailing)
        #if DEBUG
        if let debug = ImagesChrome.debugEditorWidth { return min(debug, safe) }
        #endif
        return safe
    }

    /// The side rail has room for every item; the bar folds Redo into ⋯ when narrow.
    private var headerItems: [ImagesHeaderItem] {
        sideRail ? ImagesChrome.allHeaderItems : ImagesChrome.headerItems(width: headerWidth)
    }

    /// One trailing header button: a 44pt square (the Senko pill on wide windows).
    @ViewBuilder private func headerButton(_ item: ImagesHeaderItem, wide: Bool) -> some View {
        let box = ImagesChrome.headerButton
        switch item {
        case .undo:
            Button { Task { model.agentNotice = false; await model.apply(.undo) } } label: {
                Image(systemName: "arrow.uturn.backward").frame(width: box, height: box).contentShape(Rectangle())
            }
            .accessibilityLabel("Undo").accessibilityIdentifier("images.undo").disabled(!model.canUndoNow || model.busy)
        case .redo:
            Button { Task { await model.apply(.redo) } } label: {
                Image(systemName: "arrow.uturn.forward").frame(width: box, height: box).contentShape(Rectangle())
            }
            .accessibilityLabel("Redo").accessibilityIdentifier("images.redo").disabled(!model.canRedoNow || model.busy)
        case .ask:
            askButton(wide: wide)
        case .share:
            Menu { shareFormats } label: {
                Image(systemName: "square.and.arrow.up").frame(width: box, height: box).contentShape(Rectangle())
            }
            .accessibilityLabel("Share").accessibilityIdentifier("images.editor.share").disabled(model.busy)
        case .more:
            Menu { actionsMenu(wide: wide) } label: {
                Image(systemName: "ellipsis").frame(width: box, height: box).contentShape(Rectangle())
            }
            .accessibilityLabel("Image actions").accessibilityIdentifier("images.editor.actions").disabled(model.busy)
        }
    }

    @ViewBuilder private var shareFormats: some View {
        ForEach(ImagesChrome.shareFormats, id: \.self) { format in
            Button(format.uppercased(), systemImage: "photo") { share(format) }
                .accessibilityIdentifier("images.share.\(format)")
        }
    }

    @ViewBuilder private func actionsMenu(wide: Bool) -> some View {
        // The narrowest bars keep Redo here (ImagesChrome.redoMinWidth), as Slides' phone bar does.
        if !headerItems.contains(.redo) {
            Button("Redo", systemImage: "arrow.uturn.forward") { Task { await model.apply(.redo) } }
                .disabled(!model.canRedoNow).accessibilityIdentifier("images.menu.redo")
        }
        Button("Rename…", systemImage: "pencil") { renaming = true }.accessibilityIdentifier("images.menu.rename")
        Button("Image Size…", systemImage: "arrow.up.left.and.arrow.down.right") { sizing = true }.accessibilityIdentifier("images.menu.imageSize")
        if !wide {
            Button("History…", systemImage: "clock.arrow.circlepath") { showingHistory = true }.accessibilityIdentifier("images.menu.history")
        }
        Menu("Image", systemImage: "photo") {
            ForEach(ImagesCommand.supported.filter { $0.inspector == .image }) { command in
                Button(LocalizedStringKey(command.title), systemImage: command.symbol) { Task { await model.apply(command.operation) } }
                    .accessibilityIdentifier("images.menu.\(command.id)")
            }
        }.accessibilityIdentifier("images.menu.image")
        addImageSources.accessibilityIdentifier("images.menu.addImage")
        if !model.snapshot.isSaved {
            Button("Save", systemImage: "square.and.arrow.down") { Task { await model.save() } }.accessibilityIdentifier("images.menu.save")
        }
        if !headerItems.contains(.share) {
            Menu("Share", systemImage: "square.and.arrow.up") { shareFormats }.accessibilityIdentifier("images.menu.share")
        }
        Divider()
        Button("Delete Image…", systemImage: "trash", role: .destructive) { deleting = true }.accessibilityIdentifier("images.menu.delete")
    }

    /// The title row and the mode banners, as the Docs editor's header: title and save state,
    /// the canvas size trailing, and any mode the canvas is in as an inset banner below.
    private func header(wide: Bool) -> some View {
        VStack(spacing: 0) {
            // Wide layouts carry the title row in the bar (`titleLine(wide: true)`).
            if !wide {
                titleLine(wide: false).padding(.horizontal, 20).padding(.bottom, 2)
            }
            headerBanners
        }
    }

    /// The title (tap to rename), the save state and the canvas size; wide layouts add the zoom ("· 38%").
    private func titleLine(wide: Bool) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Button { renaming = true } label: {
                HStack(spacing: 6) {
                    Text(model.snapshot.title).senkoType(wide ? .headline : .title, emphasis: true).lineLimit(1).truncationMode(.middle)
                        // Beside the save state the title stops growing at accessibility 1, as the panel header's title
                        // (the large content viewer has it), so the largest size still shows its start.
                        .dynamicTypeSize(...DynamicTypeSize.accessibility1)
                        // In the bar the line is sized to fit, not squeezed: a long name stops at 280pt.
                        .frame(maxWidth: wide ? 280 : .infinity, alignment: .leading).fixedSize(horizontal: wide, vertical: false)
                    Image(systemName: "pencil").senkoIcon(SenkoIconSize.small, weight: .semibold).foregroundStyle(SenkoColor.secondary).accessibilityHidden(true)
                }.frame(minHeight: 44).contentShape(Rectangle())
            }
            .buttonStyle(.plain).disabled(model.busy)
            .accessibilityLabel(Text(model.snapshot.title)).accessibilityHint("Rename Image")
            .accessibilityAddTraits(.isHeader).accessibilityIdentifier("images.editor.title")
            .accessibilityShowsLargeContentViewer { Text(model.snapshot.title) }
            Text(ImagesChrome.saveState(busy: model.busy, saved: model.snapshot.isSaved, failed: model.saveFailed)).senkoType(.footnote).foregroundStyle(SenkoColor.secondary).lineLimit(1)
                .contentTransition(.opacity)
                .accessibilityIdentifier("images.saveState")
            if !wide { Spacer(minLength: 8) }
            // One formatter with the no-tool pane's Size row.
            Text(verbatim: ImagesNoToolPane.sizeText(width: model.snapshot.width, height: model.snapshot.height)).senkoType(.footnote).monospacedDigit()
                .foregroundStyle(SenkoColor.secondary).lineLimit(1).layoutPriority(1)
                .accessibilityIdentifier("images.dimensions")
            if wide {
                Text(verbatim: "·").senkoType(.footnote).foregroundStyle(SenkoColor.secondary).accessibilityHidden(true)
                Text(verbatim: ImagesCanvasTools.percent(zoom: model.zoom, fitScale: model.fitScale)).senkoType(.footnote).monospacedDigit()
                    .foregroundStyle(SenkoColor.secondary).lineLimit(1).layoutPriority(1)
                    .accessibilityLabel("Zoom").accessibilityValue(ImagesCanvasTools.percent(zoom: model.zoom, fitScale: model.fitScale))
                    .accessibilityIdentifier("images.zoomPercent")
            }
        }
        .fixedSize(horizontal: wide, vertical: false)
    }

    @ViewBuilder private var headerBanners: some View {
        if let parent = model.snapshot.document?.contentsParent {
            SenkoBanner(text: Text("Contents · \(parent)"), symbol: "square.stack.3d.up") {
                Button { Task { await model.run("senko.closeContents") } } label: {
                    Label("Back to image", systemImage:"arrow.uturn.backward").labelStyle(.titleAndIcon).frame(minHeight:44)
                }.accessibilityIdentifier("images.contents.back").disabled(model.busy)
            }
        }
        if let mask = model.snapshot.document?.layerMaskView {
            SenkoBanner(text: mask.mode == "gray" ? Text("Editing mask · Grayscale") : Text("Editing mask · Overlay"), symbol: "circle.square") {
                Button { Task { await model.run("view.layerMask",["mode":.string("off")]) } } label: { Label("Image", systemImage:"photo").labelStyle(.titleAndIcon) }.frame(minHeight:44)
            }
        } else if model.snapshot.document?.quickMask == true,model.snapshot.document?.channels?.target.kind == "composite" {
            SenkoBanner(text: Text("Editing Quick Mask"), symbol: "wand.and.rays") {
                command("Finish selection", "select.editInQuickMaskMode", ["on":.bool(false)], symbol:"checkmark").labelStyle(.titleAndIcon)
            }
        } else if let target = model.snapshot.document?.channels?.targetName {
            SenkoBanner(text: Text("Editing \(target)"), symbol: "rectangle.split.3x1.fill") {
                command(model.snapshot.document?.quickMask == true ? "Composite" : "Image", "channel.target", ["channel":.string("composite")], symbol:"photo")
                    .labelStyle(.titleAndIcon)
            }
        }
        if model.agentNotice {
            SenkoBanner(text: Text("Updated by Senko"), symbol: nil) {
                Button { Task { model.agentNotice = false; await model.apply(.undo) } } label: { Label("Undo", systemImage:"arrow.uturn.backward").labelStyle(.titleAndIcon) }
                    .frame(minHeight:44).accessibilityIdentifier("images.agentNotice.undo")
                Button { model.agentNotice = false } label: { Image(systemName:"xmark").frame(minWidth:44, minHeight:44) }
                    .accessibilityLabel("Dismiss update")
            }
        }
    }

    private var hairline: some View { SenkoColor.line.frame(height: 1 / displayScale) }

    private func inspectorTitle(_ tool: ImagesTool.Inspector?) -> LocalizedStringKey {
        switch tool {
        case .text: model.snapshot.document?.active?.text == nil ? "Add text" : "Edit text"
        case .commands: "More"
        case nil: "Image tools"
        case let tool?: LocalizedStringKey(ImagesTool.supported.first { $0.id == tool }?.title ?? "")
        }
    }

    /// The open tool's name, fixed above its scrolling controls; on a phone, with a way to put the tool away. Adjust adds
    /// its Reset and Done (Apply on wide) — panel controls, so on the Duo they stay here, not in the side rail.
    /// `adjustRoom`: on a tabletop, the flat half's room for Adjust's content (ImagesAdjustPanel.available); nil elsewhere.
    @ViewBuilder private func inspectorHeader(tool: ImagesTool.Inspector?, closable: Bool, wide: Bool = false,
                                              adjustRoom: CGFloat? = nil) -> some View {
        let symbol = ImagesTool.supported.first { $0.id == tool }
        if tool == .adjustments {
            ImagesPanelHeader(tool: symbol, title: inspectorTitle(tool), closable: closable, onClose: { model.openTool(nil) }) {
                ImagesAdjustHeaderActions(model: model, wide: wide, tabletop: adjustRoom != nil,
                                          available: adjustRoom ?? .infinity)
            }
        } else {
            ImagesPanelHeader(tool: symbol, title: inspectorTitle(tool), closable: closable) { model.openTool(nil) }
        }
    }

    /// Properties with no tool open: Add and Image (wide panel, fold's flat half).
    private var noToolPane: some View {
        ImagesNoToolPane(model: model, addPhoto: { pickingPhoto = true }, addFile: { addingImage = true },
                         imageSize: { sizing = true })
    }

    private var addImageSources: some View { addImageSources(title:"Add Image") }
    private func addImageSources(title: LocalizedStringKey) -> some View {
        Menu(title, systemImage:"photo.badge.plus") {
            Button("From Photos", systemImage:"photo.on.rectangle") { pickingPhoto = true }
            Button("From Files", systemImage:"folder") { addingImage = true }
        }
    }
    /// The active layer's own controls under the Layers rows: its adjustment, mask view and smart-object action.
    @ViewBuilder private var layerProperties: some View {
        if let layer = model.snapshot.document?.active {
            if let kind = layer.adjustmentKind,
               let original = model.commands.first(where:{ $0.id == "layer.newAdjustmentLayer.\(kind)" }) {
                Button {
                    model.selectedCommand = .init(id:"layer.setAdjustment", label:original.label,
                        menu:original.menu, params:original.params, enabled:true, disabledReason:nil, journal:true)
                } label: { Label("Edit \(original.title)", systemImage:"slider.horizontal.3") }
                    .buttonStyle(.senkoTool).accessibilityIdentifier("images.layer.adjustment")
            }
            if layer.hasMask {
                sectionLabel("Mask view")
                HStack(spacing: 8) {
                    chip("Image", "view.layerMask", ["layer":.number(Double(layer.id)),"mode":.string("off")], symbol:"photo")
                        .accessibilityIdentifier("images.maskView.off")
                    chip("Mask", "view.layerMask", ["layer":.number(Double(layer.id)),"mode":.string("gray")], symbol:"circle.square")
                        .accessibilityIdentifier("images.maskView.gray")
                    chip("Overlay", "view.layerMask", ["layer":.number(Double(layer.id)),"mode":.string("overlay")], symbol:"square.on.square")
                        .accessibilityIdentifier("images.maskView.overlay")
                }
                hint("In Mask or Overlay view, the brush edits the mask. White reveals; black hides.")
            }
            command(layer.kind == "Smart Object" ? "Edit contents" : "Convert to Smart Object",
                layer.kind == "Smart Object" ? "layer.smartObjects.editContents" : "layer.smartObjects.convertToSmartObject",
                ["layer":.number(Double(layer.id))], symbol:"square.stack.3d.up")
        }
    }

    /// `tool`'s controls (the open tool's, or the wide panel's Properties).
    /// `layersRowsMax`: the phone Layers panel's rows at most (they scroll on their own). `wide`: the wide Properties
    /// column (Adjust's rows); `adjustRoom`: on a tabletop, the flat half's room for Adjust's content; nil elsewhere.
    @ViewBuilder private func inspector(_ tool: ImagesTool.Inspector?, layersRowsMax: CGFloat = .infinity, wide: Bool = false,
                                        adjustRoom: CGFloat? = nil) -> some View {
        // The wide pane's rows sit closer (its column is short beside Layers; see `widePanel`).
        VStack(alignment: .leading, spacing: wide ? SenkoSpace.s8 : SenkoSpace.s12) {
            switch tool {
            case .layers:
                // The phone's Layers (the wide layout's is always open under Properties): the panel, then the layer's extras.
                ImagesLayersPanel(model: model, addPhoto: { pickingPhoto = true }, addFile: { addingImage = true }, rowsMaxHeight: layersRowsMax)
                layerProperties.padding(.horizontal, 16)
            case .channels:
                hint("Select a channel to edit it. Quick Mask turns brush strokes into a selection.")
                if model.snapshot.document?.layerMaskView != nil {
                    command("Return to image view", "view.layerMask", ["mode":.string("off")], symbol:"photo")
                }
                if let channels = model.snapshot.document?.channels {
                    VStack(spacing: 2) {
                        channelRow(channels.composite, visible: channels.compositeVisible, visibility: nil,
                                   target: .string("composite"), selected: channels.target.kind == "composite", symbol: "photo")
                        ForEach(channels.colors.indices, id:\.self) { index in
                            let channel = channels.colors[index]
                            channelRow(channel.name, visible: channel.visible, visibility: .string(channel.name), target: .string(channel.name),
                                       selected: channels.target.kind == "color" && channels.target.index == index, symbol: "rectangle.split.3x1")
                        }
                        ForEach(channels.alpha) { channel in
                            channelRow(channel.name, visible: channel.visible, visibility: .number(Double(channel.index)), target: .number(Double(channel.index)),
                                       selected: channels.target.kind == "alpha" && channels.target.index == channel.index, symbol: "circle.dotted")
                        }
                    }.disabled(model.snapshot.document?.layerMaskView != nil)
                    HStack(spacing: 8) {
                        command("New alpha channel", "channel.new", symbol:"plus")
                        command(model.snapshot.document?.quickMask == true ? "Finish selection" : "Quick Mask", "select.editInQuickMaskMode",
                            ["on":.bool(model.snapshot.document?.quickMask != true)],symbol:"wand.and.rays")
                    }.disabled(model.snapshot.document?.layerMaskView != nil)
                }
            case .move:
                ImagesMoveBar(model: model, compact: false)
            case .crop:
                ImagesCropBar(model: model, compact: false)
            case .paint, .erase:
                Picker("Brush mode", selection:$model.erasing) {
                    Label("Paint", systemImage:"paintbrush.pointed").tag(false)
                    Label("Erase", systemImage:"eraser").tag(true)
                }.pickerStyle(.segmented).frame(minHeight: 44).accessibilityIdentifier("images.panel.brush.mode")
                ImagesSwatchRow(color:$model.brushColor, swatches:ImagesSwatchRow.standard, allowsOpacity:false, sampling:model.samplingBinding(.brush))
                SenkoSliderRow("Size", spokenAs:"Brush size", value:$model.brushSize, in:1...500, step:1, format:{ "\(Int($0)) px" }).withTextRole(.body)
                SenkoSliderRow("Hardness", value:$model.brushHardness, in:0...1, format:EditorSliderRow.percent).withTextRole(.body)
                SenkoSliderRow("Opacity", value:$model.brushOpacity, in:0...1, format:EditorSliderRow.percent).withTextRole(.body)
                DisclosureGroup {
                    VStack(alignment:.leading, spacing:4) {
                        SenkoSliderRow("Flow", value:$model.brushFlow, in:0...1, format:EditorSliderRow.percent).withTextRole(.body)
                        SenkoSliderRow("Spacing", value:$model.brushSpacing, in:0.01...2, format:EditorSliderRow.percent).withTextRole(.body)
                        SenkoSliderRow("Smoothing", value:$model.brushSmoothing, in:0...1, format:EditorSliderRow.percent).withTextRole(.body)
                        row("Blend") {
                            Menu {
                                ForEach(ImagesBlendMode.all.filter { $0.brush != nil }) { mode in
                                    Button { model.brushBlend = mode.brush ?? "normal" } label: {
                                        if model.brushBlend == mode.brush { Label(mode.displayTitle, systemImage:"checkmark") } else { Text(mode.displayTitle) }
                                    }
                                }
                            } label: {
                                HStack(spacing: 6) {
                                    Image(systemName: "square.2.layers.3d").foregroundStyle(SenkoColor.secondary).accessibilityHidden(true)
                                    menuLabel(ImagesBlendMode.forBrush(model.brushBlend)?.displayTitle ?? "Normal (blend mode)")
                                }
                            }
                                .accessibilityLabel("Brush blend").accessibilityValue(ImagesBlendMode.forBrush(model.brushBlend)?.displayTitle ?? "Normal (blend mode)")
                        }
                    }.padding(.top, 4)
                } label: {
                    Label("Flow, spacing, smoothing, blend", systemImage:"slider.horizontal.3").senkoType(.body)
                }.tint(SenkoColor.secondary).accessibilityIdentifier("images.panel.brush.more")
                command("Fill layer", "edit.fill", ["color":.string(model.colorHex)], symbol:"drop.fill")
                hint("Draw directly on the canvas. Pinch to zoom.")
            case .selection:
                hint("Drag across the canvas to select an area.")
                HStack(spacing: 8) { command("All", "select.all", symbol:"checkmark.rectangle"); command("None", "select.deselect", symbol:"xmark.rectangle") }
                command("Invert selection", "select.inverse", symbol:"rectangle.inset.filled")
            case .text:
                SenkoField("Your text", showsLabel: false) {
                    TextField("Your text", text:$model.text, axis:.vertical).lineLimit(2...5).padding(.vertical, SenkoSpace.s10)
                }
                ImagesSwatchRow(color:$model.textColor, swatches:ImagesSwatchRow.standard, allowsOpacity:true, sampling:model.samplingBinding(.text))
                SenkoSliderRow("Size", spokenAs:"Text size", value:$model.textSize, in:0.5...max(300,model.textSize), format:{ "\(Int($0)) pt" }).withTextRole(.body)
                if model.toolVersion != model.snapshot.version { hint("The image changed. Reopen Text to use the latest layer.") }
                Button { Task { await model.commitText() } } label: { Label("Apply", systemImage:"checkmark") }.buttonStyle(.senko(.primary))
                    .disabled(model.toolVersion != model.snapshot.version)
                    .accessibilityIdentifier("images.text.apply")
            case .paths:
                ImagesPathControls(model:model)
            case .image:
                LazyVGrid(columns: [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)], spacing: 8) {
                    ForEach(ImagesCommand.supported.filter { $0.inspector == .image }) { command in
                        operation(command.title,symbol:command.symbol,id:command.id,command.operation)
                    }
                }
            case .adjustments:
                if model.adjustListOpen {
                    // "All adjustments": today's list and forms, unchanged (Invert first); a form commits pending dial
                    // values before it opens.
                    Button { model.adjustListOpen = false } label: { Label("Back", systemImage: "chevron.backward") }
                        .buttonStyle(.senkoTool)
                        .accessibilityIdentifier("images.adjust.back")
                    ForEach(ImagesCommand.supported.filter { $0.inspector == tool }) { command in
                        operation(command.title, symbol: command.symbol, id: command.id, command.operation)
                    }
                    catalog(prefix:"image.adjustments")
                } else {
                    ImagesAdjustPanel(model: model, wide: wide, tabletop: adjustRoom != nil, available: adjustRoom ?? .infinity,
                                      allEffects: { model.openTool(.effects) })
                }
            case .effects:
                catalog(prefix:"filter.")
            case .commands:
                SenkoSearchField(text: $model.commandSearch, prompt: "Search tools")
                    .submitLabel(.search).autocorrectionDisabled()
                    .accessibilityIdentifier("images.tools.search")
                catalog(prefix:"")
            case nil:
                // Wide Properties with no tool open (the phone never asks for it; the fold's flat half shows it itself).
                noToolPane
            }
        }.frame(maxWidth: .infinity, alignment: .leading)
        // A Layers row drag outlives the rename it commits as it starts.
        .disabled(model.busy && !(tool == .layers && model.layerDragActive))
    }
    /// A labelled row: the name leading, its control trailing, at a full touch height.
    private func row<Control: View>(_ title: LocalizedStringKey, @ViewBuilder control: () -> Control) -> some View {
        HStack { Text(title).senkoType(.headline, plain: true); Spacer(minLength: SenkoSpace.s8); control() }.frame(minHeight: 44)
    }
    private func menuLabel(_ value: LocalizedStringKey) -> some View {
        HStack(spacing: 4) { Text(value).senkoType(.headline, plain: true); Image(systemName: "chevron.up.chevron.down").senkoIcon(SenkoIconSize.small, weight: .semibold) }
            .foregroundStyle(SenkoColor.ember).frame(minHeight:44).contentShape(Rectangle())
    }
    private func sectionLabel(_ title: LocalizedStringKey) -> some View {
        Text(title).senkoType(.footnote, emphasis: true).foregroundStyle(SenkoColor.secondary).padding(.top, SenkoSpace.s4)
            .accessibilityAddTraits(.isHeader)
    }
    private func hint(_ text: LocalizedStringKey) -> some View {
        Text(text).senkoType(.footnote).foregroundStyle(SenkoColor.secondary).fixedSize(horizontal: false, vertical: true)
    }
    /// A channel as the Layers rows: its visibility, then the channel itself, highlighted while it is the one edited.
    private func channelRow(_ name: String, visible: Bool, visibility: ImagesJSON?, target: ImagesJSON, selected: Bool, symbol: String) -> some View {
        HStack(spacing: 4) {
            if let visibility {
                Button { Task { await model.run("channel.setVisible", ["channel":visibility,"visible":.bool(!visible)]) } } label: {
                    Image(systemName: visible ? "eye" : "eye.slash").senkoIcon(SenkoIconSize.control)
                        .foregroundStyle(visible ? SenkoColor.ink : SenkoColor.secondary)
                        .frame(width: 44, height: 44).contentShape(Rectangle())
                }.buttonStyle(.plain).accessibilityLabel(visible ? "Hide \(name)" : "Show \(name)")
            } else {
                Color.clear.frame(width: 44, height: 44).accessibilityHidden(true)
            }
            Button { Task { await model.run("channel.target", ["channel":target]) } } label: {
                Label(name, systemImage: symbol).senkoType(.headline, plain: true).foregroundStyle(visible ? SenkoColor.ink : SenkoColor.secondary)
                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading).contentShape(Rectangle())
            }.buttonStyle(.plain).accessibilityAddTraits(selected ? .isSelected : [])
        }
        .padding(.trailing, 8)
        .background(selected ? SenkoColor.ember.opacity(SenkoOpacity.toneFill) : .clear, in: RoundedRectangle(cornerRadius: SenkoRadius.md))
        .overlay {
            if selected {
                RoundedRectangle(cornerRadius: SenkoRadius.md).strokeBorder(SenkoColor.ember.opacity(0.35), lineWidth: SenkoBorder.regular)
            }
        }
    }
    /// One of a row of equal chips (the Mask view's): its label never breaks inside a word (EditorChipLabel).
    private func chip(_ label: LocalizedStringKey, _ id: String, _ params: [String:ImagesJSON], symbol: String) -> some View {
        Button { Task { await model.run(id, params) } } label: { EditorChipLabel(title: label, symbol: symbol) }
            .buttonStyle(SenkoChipButtonStyle(fillsWidth: true))
    }
    private func command(_ label: LocalizedStringKey, _ id: String, _ params: [String:ImagesJSON] = [:], symbol: String, role: ButtonRole? = nil) -> some View {
        Button(role: role) { Task { await model.run(id, params) } } label: { Label(label, systemImage:symbol) }
            .buttonStyle(.senkoTool)
    }
    /// The engine's commands under a prefix, grouped by the part of their menu path the panel doesn't
    /// already say ("Blur", "Sharpen" under Effects; "Layer › Arrange" under More). Each opens its settings. Rows are the
    /// shared list row, led by their group's category icon (ImagesCommandIcons).
    @ViewBuilder private func catalog(prefix: String) -> some View {
        let items = model.commands.filter { $0.id.hasPrefix(prefix) && $0.listable
            && ImagesCommandLabels.shared.matches($0, query: model.commandSearch) }
        if items.isEmpty, !model.commandSearch.isEmpty {
            hint("No tools match “\(model.commandSearch)”.")
        }
        ForEach(ImagesCommandCatalog.groups(items, prefix: prefix)) { group in
            VStack(alignment: .leading, spacing: 0) {
                if !group.heading.isEmpty { sectionLabel(LocalizedStringKey(group.heading)).padding(.bottom, 2) }
                ForEach(group.items) { item in
                    Button { model.selectedCommand = item } label: {
                        ImagesListRow(symbol: ImagesCommandIcons.symbol(menu: item.menu, id: item.id),
                                      title: ImagesCommandLabels.shared.titleText(for: item),
                                      reason: item.enabled ? nil : item.displayReason)
                    }
                    .buttonStyle(.plain).hoverEffect(.highlight)
                    .disabled(!item.enabled).accessibilityIdentifier("images.command.\(item.id)")
                }
            }
        }
    }
    /// `title` is an English catalog key (ImagesCommand titles), looked up here.
    private func operation(_ title: String, symbol: String, id: String, _ operation: ImagesOperation) -> some View {
        Button { Task { await model.apply(operation) } } label: { Label(LocalizedStringKey(title), systemImage: symbol) }
            .buttonStyle(.senkoTool)
            .accessibilityIdentifier("images.operation.\(id)")
    }
    private func share(_ format: String) {
        guard !model.busy else { return }
        Task {
            // Share exports what the canvas shows: an open free transform and Adjust's pending values are committed first.
            guard await model.prepareForExport(), !model.busy else { return }
            model.busy = true
            defer { model.finishWork() }
            do {
                let result = try await model.coordinator.export(model.id, format:format)
                let file = try ImagesExportFile(ImagesExport(bytes:result.bytes, format:format, title:model.snapshot.title, warnings:result.warnings))
                pendingWarnings = file.warnings
                sharing = file
            }
            catch { model.error = ImagesEditorModel.message(error) }
        }
    }
}

/// The canvas's band and the Fit it gives, compared together so a band change sees the Fit before and after it.
private struct FitBand: Equatable { let band: CGFloat; let fit: CGFloat }

struct ImagesCheckerboard: View {
    var square: CGFloat = ImagesCanvasStyle.square
    /// Where this frame's top-left sits on the pattern (a frame showing part of a larger checkerboard: the canvas draws
    /// only the document's visible part, its squares anchored to the document's corner).
    var phase: CGPoint = .zero
    var body: some View {
        Canvas { context, size in
            context.fill(Path(CGRect(origin: .zero, size: size)), with: .color(ImagesCanvasStyle.checkerA))
            // One path for every B square: a single fill however many squares the frame holds.
            var squares = Path()
            let firstRow = Int(floor(phase.y / square)), firstColumn = Int(floor(phase.x / square))
            let lastRow = Int(ceil((phase.y + size.height) / square)), lastColumn = Int(ceil((phase.x + size.width) / square))
            for row in firstRow..<max(firstRow, lastRow) {
                for column in firstColumn..<max(firstColumn, lastColumn) where (row + column).isMultiple(of: 2) {
                    squares.addRect(CGRect(x: CGFloat(column) * square - phase.x, y: CGFloat(row) * square - phase.y,
                                           width: square, height: square))
                }
            }
            context.fill(squares, with: .color(ImagesCanvasStyle.checkerB))
        }.accessibilityHidden(true)
    }
}

private struct ImagesCanvas: View {
    @Bindable var model: ImagesEditorModel
    /// Where a sheet over the canvas starts (global): the image fits above it. Nil: nothing covers the canvas.
    var sheetTop: CGFloat?
    /// The blank slot's Add menu: the editor's photo picker and file importer.
    let addPhoto: () -> Void
    let addFile: () -> Void
    /// The slot's drawn height (its width is `ImagesBlankRule.slotWidth`), and VoiceOver's requests for its menu.
    @State private var slotHeight: CGFloat = 0
    @State private var slotRequest = 0
    @State private var points: [CGPoint] = []
    /// What the Pencil reported at each of `points` (nil from a finger).
    @State private var stylus: [CanvasStylus?] = []
    @State private var gestureVersion: ImagesVersion?
    @State private var gesturePath: ImagesVectorPath?
    @State private var gestureHit: ImagesVectorPath.Hit?
    /// Move's drag in progress, and a released one drawn until the engine answers.
    @State private var moveDrag: MoveDrag?
    @State private var moveHeld: ImagesMoveFrame?
    @State private var moveHeldID = UUID()
    /// Crop's drag in progress: which handle it holds (nil moves the frame) and the frame when the finger landed.
    @State private var cropDrag: CropDrag?
    /// One finger that landed outside the crop frame pans the canvas (view points, the last location).
    @State private var cropPan: CGPoint?
    /// A finished stroke or marquee stays drawn until the engine's answer replaces it.
    @State private var pending: [CGPoint] = []
    @State private var pendingID = UUID()
    /// The canvas menu's presses (a newer one, or the menu ending, makes earlier ones stale).
    @State private var menuPresses = ImagesCanvasMenu.Presses()
    @State private var hover = CanvasHover()
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.imagesReclaimKeys) private var reclaimKeys
    var body: some View {
        GeometryReader { geometry in
            // The floating toolbar owns the bottom band while it shows: the image fits above it and centres in what is
            // left. With no toolbar the image fits the whole canvas.
            // Ask Senko's sheet covers the bottom of the canvas: the image fits above it too.
            let covered = sheetTop.map { max(0, geometry.frame(in: .global).maxY - $0) } ?? 0
            let band = ImagesCanvasTools.band(
                ImagesCanvasTools.band(optionsShown: ImagesCanvasTools.hasOptions(tool: model.selectedTool, sampling: model.sampling != nil)),
                covered: covered, height: geometry.size.height)
            let fit = ImagesCanvasTools.fit(canvas: geometry.size, image: CGSize(width: model.snapshot.width, height: model.snapshot.height), band: band)
            let lift = ImagesCanvasTools.lift(band: band)
            let zoom = ImagesCanvasTools.clamp(model.zoom)
            ZStack {
                ImagesCanvasStyle.pasteboard
                // A Move drag or pending transform shows its staged render until the committed snapshot replaces it.
                if let image = model.staged.image ?? model.image {
                    // The document's edge and shadow sit just outside its pixels and its checkerboard under them, all
                    // following pan and zoom; the pixels draw on top.
                    ImagesDocumentBacking(
                        document: CGRect(x: geometry.size.width/2 + model.pan.width - CGFloat(image.width)*fit*zoom/2,
                                         y: geometry.size.height/2 + lift + model.pan.height - CGFloat(image.height)*fit*zoom/2,
                                         width: CGFloat(image.width)*fit*zoom, height: CGFloat(image.height)*fit*zoom),
                        viewport: CGRect(origin: .zero, size: geometry.size))
                    Color.clear
                        .overlay { Image(decorative: image, scale: 1).resizable().interpolation(.none) }
                        .frame(width: CGFloat(image.width) * fit, height: CGFloat(image.height) * fit)
                        .scaleEffect(zoom)
                        .offset(x: model.pan.width, y: model.pan.height + lift)
                        .accessibilityElement().accessibilityLabel("Image canvas")
                        .accessibilityValue("\(model.snapshot.width) by \(model.snapshot.height) pixels")
                        .accessibilityIdentifier("images.canvas")
                }
                // A command form's staged preview may differ from the snapshot (size, selection): no overlays over it.
                if !formPreviewShown {
                ImagesEditingOverlay(model:model,scale:fit*zoom,
                    origin:CGPoint(x:geometry.size.width/2+model.pan.width-CGFloat(model.snapshot.width)*fit*zoom/2,
                                   y:geometry.size.height/2+lift+model.pan.height-CGFloat(model.snapshot.height)*fit*zoom/2))
                ImagesCanvasOverlay(model:model,scale:fit*zoom,
                    origin:CGPoint(x:geometry.size.width/2+model.pan.width-CGFloat(model.snapshot.width)*fit*zoom/2,
                                   y:geometry.size.height/2+lift+model.pan.height-CGFloat(model.snapshot.height)*fit*zoom/2),
                    points:shown, inFlight:inFlight, move:moveFrame,
                    visible:Self.visible(size:geometry.size, scale:fit*zoom,
                        origin:CGPoint(x:geometry.size.width/2+model.pan.width-CGFloat(model.snapshot.width)*fit*zoom/2,
                                       y:geometry.size.height/2+lift+model.pan.height-CGFloat(model.snapshot.height)*fit*zoom/2)),
                    crop:cropFrame, cropDragging:cropDrag != nil)
                }
            }
            .animation(SenkoMotion.animation(.standard, reduceMotion: reduceMotion), value: covered)
            .frame(width: geometry.size.width, height: geometry.size.height).clipped().contentShape(Rectangle())
            // The wide header's zoom percentage is the real scale, so it needs the fit as well as the zoom.
            .onChange(of: fit, initial: true) { _, value in model.fitScale = value }
            // The band came or went (a tool with options opened or closed): Fit refits; any other zoom keeps its real scale.
            .onChange(of: FitBand(band: band, fit: fit)) { old, new in
                guard old.band != new.band else { return }
                model.zoom = ImagesCanvasTools.keepScale(zoom: model.zoom, pan: model.pan, from: old.fit, to: new.fit)
            }
            .overlay {
                if model.selectedTool == .paint || model.selectedTool == .erase {
                    CanvasHoverRing(hover: hover, diameter: max(4, model.brushSize * fit * zoom)).clipped()
                }
            }
            .overlay {
                ImagesCanvasTouchSurface(
                    identity: "\(model.snapshot.version)-\(String(describing:model.selectedTool))-\(model.pathName)-\(model.transformKey)-\(model.busy)-\(model.sampling != nil)-\(model.selectedCommand != nil)",
                    edits: edits,
                    single: { phase, location, sample in
                        if phase == .cancelled {
                            // A pinch that began on the crop frame puts the frame back (not when the image changed under it).
                            if let drag = cropDrag, let version = gestureVersion { model.restoreCrop(drag.draft, base:drag.base, version:version) }
                            cancelGesture();return
                        }
                        guard !model.busy else {cancelGesture();return}
                        let scale = Double(fit*zoom)
                        let origin = CGPoint(x:geometry.size.width/2 + model.pan.width - CGFloat(model.snapshot.width)*fit*zoom/2,
                            y:geometry.size.height/2 + lift + model.pan.height - CGFloat(model.snapshot.height)*fit*zoom/2)
                        let point = CGPoint(x:(location.x-origin.x)/(fit*zoom),y:(location.y-origin.y)/(fit*zoom))
                        if phase == .began {
                            model.gestureBegan()
                            gestureVersion = model.snapshot.version
                            if model.sampling == nil, model.selectedTool == .paths { gesturePath = model.vectorPath;gestureHit = gesturePath?.hit(point,radius:24/(fit*zoom),selected:model.selectedKnot) }
                            if model.sampling == nil, model.selectedTool == .move {
                                beginMove(at:point, scale:scale, visible:Self.visible(size:geometry.size, scale:fit*zoom, origin:origin))
                            }
                            if model.sampling == nil, model.selectedTool == .crop {
                                beginCrop(at:point, scale:scale)
                                if cropDrag == nil { cropPan = location }
                            }
                        }
                        guard gestureVersion == model.snapshot.version else {cancelGesture();return}
                        points.append(point);stylus.append(sample)
                        if phase == .moved, moveDrag != nil { updateMove(to:point, scale:scale) }
                        if phase == .moved, cropDrag != nil { updateCrop(to:point) }
                        if phase == .moved, let from = cropPan {
                            model.pan.width += location.x - from.x;model.pan.height += location.y - from.y
                            cropPan = location
                        }
                        if phase == .ended { commit(at:point, scale:scale) }
                    }, viewport: { factor, delta in
                        model.zoom = ImagesCanvasTools.clamp(model.zoom*factor)
                        model.pan.width += delta.width;model.pan.height += delta.height
                    }, doubleTapFits: doubleTapFits, onDoubleTap: {
                        withSenkoAnimation(.standard, reduceMotion: reduceMotion) { model.zoom = 1; model.pan = .zero }
                    }, menuEnabled: menuEnabled, onMenu: { location in
                        let scale = fit*zoom
                        let origin = CGPoint(x:geometry.size.width/2 + model.pan.width - CGFloat(model.snapshot.width)*scale/2,
                            y:geometry.size.height/2 + lift + model.pan.height - CGFloat(model.snapshot.height)*scale/2)
                        let point = CGPoint(x:(location.x-origin.x)/scale,y:(location.y-origin.y)/scale)
                        let inside = CGRect(x:0,y:0,width:model.snapshot.width,height:model.snapshot.height).contains(point)
                        return ImagesCanvasMenu.configuration(model:model, at:inside ? point : nil, presses:menuPresses)
                    }, onMenuEnd: { menuPresses.invalidate() },
                    // Touching the canvas finishes a layer name being typed (applied, as a tap elsewhere)
                    // and hands the keyboard shortcuts back to the editor.
                    onTouch: {
                        model.commitLayerRename()
                        if !(SlidesFirstResponder.current is ImagesKeyCommandHost.HostView) { reclaimKeys() }
                    },
                    onPencil: { model.pencil($0) },
                    onHover: { hover.location = $0 },
                    slot: slotFrame(size: geometry.size, fit: fit, zoom: zoom, lift: lift),
                    slotShown: slotShownFrame(size: geometry.size, fit: fit, zoom: zoom, lift: lift),
                    slotMenu: { ImagesAddMenu.uiMenu(model: model, addPhoto: addPhoto, addFile: addFile) },
                    slotRequest: slotRequest
                ).accessibilityHidden(true)
            }
            // A blank image's Add slot, centred on the document. It is only drawn: the surface below takes every touch
            // and opens the Add menu for a tap on it (`slotFrame`), so every other gesture works as on the bare canvas.
            .overlay {
                if let width = slotWidth(fit: fit, zoom: zoom), let image = model.image {
                    ImagesBlankSlot(compact: CGFloat(image.width) * fit * zoom < 220 || CGFloat(image.height) * fit * zoom < 140) {
                        slotRequest += 1
                    }
                    .frame(width: width)
                    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { slotHeight = $0 }
                    .position(x: geometry.size.width/2 + model.pan.width, y: geometry.size.height/2 + lift + model.pan.height)
                }
            }
            // The image is content: its pan offset, overlays and touches are physical (the toolbar below mirrors).
            .keepsLeftToRight()
            .overlay(alignment: .bottom) {
                ImagesCanvasTools(model: model).padding(12)
            }
        }
    }
    /// The gesture's end: runs what the tool (or the armed eyedropper) does with it, then resets.
    private func commit(at point: CGPoint, scale: Double) {
        defer { cancelGesture(abandon:false) }
        // The armed eyedropper takes the tap (or the drag's end) whatever the tool.
        if model.sampling != nil { Task { await model.pickSample(at:point) }; return }
        guard let version = gestureVersion, let first = points.first, let last = points.last else { return }
        switch model.selectedTool {
        case .paint, .erase:
            let stroke = points, samples = stylus, id = hold(stroke)
            Task { await model.stroke(stroke, stylus:samples, expected:version); release(id) }
        case .selection:
            let id = hold(points)
            Task { await model.select(from:first, to:last, expected:version); release(id) }
        case .paths:
            guard let path = gesturePath else { return }
            let hit = gestureHit
            Task { await model.pathGesture(from:first, to:last, path:path, hit:hit, expected:version) }
        case .move:
            finishMove(from:first, to:last, scale:scale)
        case .crop:
            if cropDrag != nil { updateCrop(to:last) }
        default: break
        }
    }

    // MARK: Crop

    struct CropDrag {
        let handle: ImagesHandle?
        let rect: CGRect
        let start: CGPoint
        /// The draft and Straighten's base when the finger landed: a cancelled drag (a pinch) restores them.
        let draft: ImagesCropDraft
        let base: CGRect?
    }
    private var cropFrame: ImagesCropDraft? {
        guard model.selectedTool == .crop, model.sampling == nil else { return nil }
        return model.crop
    }
    /// A touch on a handle resizes the frame, inside it moves it; outside it pans the canvas (Crop has no rotate knob).
    private func beginCrop(at point: CGPoint, scale: Double) {
        guard let draft = model.crop else { return }
        let hit = ImagesCanvasGeometry.hit(point, rect: draft.rect, angle: draft.angle, scale: scale)
        if let hit, hit != .rotate {
            cropDrag = CropDrag(handle: hit, rect: draft.rect, start: point, draft: draft, base: model.cropBase); return
        }
        if Self.contains(draft.rect, angle: draft.angle, point) {
            cropDrag = CropDrag(handle: nil, rect: draft.rect, start: point, draft: draft, base: model.cropBase)
        }
    }
    private func updateCrop(to point: CGPoint) {
        guard let drag = cropDrag, let draft = model.crop else { return }
        let moved = ImagesCanvasGeometry.drag(drag.handle, from: drag.start, to: point, rect: drag.rect, angle: draft.angle,
                                              lockAspect: draft.aspect != nil)
        model.setCropRect(moved.rect, slide: drag.handle == nil)
    }

    // MARK: Move

    /// A Move drag: the target and its box when the finger landed, which handle it holds (nil moves the box), and the
    /// box now. `picks`: it landed outside the selected layer with Auto-Select on, so the layer under it is picked
    /// when it ends (the live outline follows that layer's bounds meanwhile).
    struct MoveDrag {
        let target: ImagesTransformTarget?
        let layer: UInt64?
        let handle: ImagesHandle?
        let rect: CGRect
        let angle: Double
        let picks: Bool
        var frame: ImagesMoveFrame?
    }

    /// What the overlay draws for Move: the drag, a released drag waiting for its answer, else the target's box.
    private var moveFrame: ImagesMoveFrame? {
        guard model.selectedTool == .move, model.sampling == nil else { return nil }
        if let moveDrag { return moveDrag.frame }
        if let moveHeld { return moveHeld }
        guard model.moveHandlesShown, let target = model.transformTarget else { return nil }
        let box = model.moveBox(target)
        return ImagesMoveFrame(rect: box.rect, angle: box.angle)
    }

    /// The document area the pane at `size` shows, inset by a handle's radius (Move's handles stay on screen inside it).
    static func visible(size: CGSize, scale: CGFloat, origin: CGPoint) -> CGRect {
        guard scale > 0 else { return .null }
        let inset: CGFloat = 8
        return CGRect(x: (inset - origin.x) / scale, y: (inset - origin.y) / scale,
                      width: max(0, size.width - 2 * inset) / scale, height: max(0, size.height - 2 * inset) / scale)
    }

    private func beginMove(at point: CGPoint, scale: Double, visible: CGRect) {
        // A locked layer never moves: its drag does nothing, though with Auto-Select a tap or drag still picks another layer.
        if model.moveLocked, !model.autoSelect { return }
        if !model.moveLocked, let target = model.transformTarget, model.snapshot.document?.active != nil {
            let box = model.moveBox(target)
            let handle = model.moveHandlesHidden ? nil : ImagesCanvasGeometry.hit(point, rect: box.rect, angle: box.angle, scale: scale, visible: visible)
            if handle != nil || Self.contains(box.rect, angle: box.angle, point) || !model.autoSelect {
                moveDrag = MoveDrag(target: target, layer: target.layer, handle: handle, rect: box.rect, angle: box.angle, picks: false,
                                    frame: ImagesMoveFrame(rect: box.rect, angle: box.angle))
                return
            }
        }
        let under = model.snapshot.document?.layerBounds?.first { $0.pickable && $0.rect.contains(point) }
        moveDrag = MoveDrag(target: nil, layer: under?.id, handle: nil, rect: under?.rect ?? .null, angle: 0, picks: true,
                            frame: under.map { ImagesMoveFrame(rect: $0.rect, angle: 0) })
    }

    private func updateMove(to point: CGPoint, scale: Double) {
        guard var drag = moveDrag, let first = points.first, !drag.rect.isNull else { return }
        var (rect, angle) = ImagesCanvasGeometry.drag(drag.handle, from: first, to: point, rect: drag.rect, angle: drag.angle, lockAspect: true)
        var guides: [ImagesGuide] = []
        if drag.handle == nil, angle == 0, model.snapEnabled {
            let others = (model.snapshot.document?.layerBounds ?? []).filter { $0.id != drag.layer }.map(\.rect)
            let snap = ImagesCanvasGeometry.snap(rect, canvas: CGSize(width: model.snapshot.width, height: model.snapshot.height),
                                                 others: others, scale: scale)
            rect = rect.offsetBy(dx: snap.delta.dx, dy: snap.delta.dy)
            guides = snap.guides
        }
        drag.frame = ImagesMoveFrame(rect: rect, angle: angle, guides: guides)
        moveDrag = drag
        if let target = drag.target { model.previewMove(target, to: rect, angle: angle, final: false) }
    }

    /// The release: a tap picks (or, on no layer at all, puts the handles away); a drag commits a move, opens or
    /// updates the pending transform, or — started on another layer — picks that layer and moves it.
    private func finishMove(from first: CGPoint, to last: CGPoint, scale: Double) {
        guard let drag = moveDrag else { return }
        if hypot(Double(last.x - first.x), Double(last.y - first.y)) * scale < 4 {
            if let pending = model.pending {
                // Back to the open transform's frame (a jitter of the finger may have staged another).
                model.previewMove(pending.target, to: pending.rect, angle: pending.angle, final: true)
                // A tap inside the open transform keeps it; outside commits it (and may pick another layer).
                if Self.contains(pending.rect, angle: pending.angle, first) { return }
            }
            if model.pending == nil { model.staged.cancel() }
            Task {
                if model.pending != nil { await model.commitPending() }
                guard model.autoSelect else { return }
                let picked = await model.pick(at: first)
                if !picked, model.snapshot.document?.layerBounds?.contains(where: { $0.rect.contains(first) }) != true {
                    model.moveHandlesHidden = true
                }
            }
            return
        }
        guard let frame = drag.frame else { return }
        let id = UUID()
        moveHeld = frame; moveHeldID = id
        if let target = drag.target {
            Task { await model.finishMove(target, to: frame.rect, angle: frame.angle); releaseMove(id) }
        } else if drag.picks {
            let dx = frame.rect.minX - drag.rect.minX, dy = frame.rect.minY - drag.rect.minY
            Task {
                if await model.pick(at: first), let target = model.transformTarget {
                    await model.finishMove(target, to: target.rect.offsetBy(dx: dx, dy: dy), angle: 0)
                }
                releaseMove(id)
            }
        }
    }
    private func releaseMove(_ id: UUID) { if moveHeldID == id { moveHeld = nil } }

    /// Whether `point` is inside `rect` rotated `angle` degrees about its centre.
    static func contains(_ rect: CGRect, angle: Double, _ point: CGPoint) -> Bool {
        ImagesCanvasGeometry.contains(rect, angle: angle, point)
    }
    private var edits: Bool {
        // A command form is open over the canvas (previewing on it): a finger only pans and zooms.
        guard model.selectedCommand == nil else { return false }
        guard model.sampling == nil else { return true }
        guard let tool = model.selectedTool else { return false }
        return [ImagesTool.Inspector.move, .crop, .paint, .erase, .selection, .paths].contains(tool)
    }
    /// A double tap fits only where a tap doesn't edit: two quick Paths taps are two anchors, and a single tap's
    /// commit isn't held back waiting for a second.
    private var doubleTapFits: Bool {
        guard model.sampling == nil else { return false }
        guard let tool = model.selectedTool else { return true }
        return ![ImagesTool.Inspector.move, .crop, .paint, .erase, .selection, .paths, .text].contains(tool)
    }
    /// The canvas menu opens where a long press doesn't draw: no tool, Move, and the panels; never with the eyedropper
    /// armed or a command form open.
    private var menuEnabled: Bool {
        // Ask Senko holds the image: nothing in the menu could run (and it would wait out the whole request to load).
        guard model.sampling == nil, model.selectedCommand == nil, !model.askHolding else { return false }
        guard let tool = model.selectedTool else { return true }
        return ![ImagesTool.Inspector.crop, .paint, .erase, .selection, .paths, .text].contains(tool)
    }
    private var formPreviewShown: Bool { model.selectedCommand != nil && model.stagedImage != nil }
    /// The slot's width while it is drawn (a blank image, no form preview, a document big enough on screen).
    private func slotWidth(fit: CGFloat, zoom: CGFloat) -> CGFloat? {
        guard model.isBlank, !formPreviewShown, let image = model.image else { return nil }
        return ImagesBlankRule.slotWidth(document: CGSize(width: CGFloat(image.width) * fit * zoom, height: CGFloat(image.height) * fit * zoom))
    }
    /// Where a tap opens the Add menu: the slot, while it takes taps (no canvas tool open, the eyedropper not armed, no
    /// command form open). nil otherwise: with Brush open a stroke that starts on it draws.
    private func slotFrame(size: CGSize, fit: CGFloat, zoom: CGFloat, lift: CGFloat) -> CGRect? {
        guard ImagesBlankRule.slotTakesTouches(tool: model.selectedTool), model.sampling == nil, model.selectedCommand == nil
        else { return nil }
        return slotShownFrame(size: size, fit: fit, zoom: zoom, lift: lift)
    }
    /// The slot's frame while it is drawn, whatever tool is open: VoiceOver's "Add a photo" opens the menu here.
    private func slotShownFrame(size: CGSize, fit: CGFloat, zoom: CGFloat, lift: CGFloat) -> CGRect? {
        guard let width = slotWidth(fit: fit, zoom: zoom), slotHeight > 0 else { return nil }
        return CGRect(x: size.width/2 + model.pan.width - width/2, y: size.height/2 + lift + model.pan.height - slotHeight/2,
                      width: width, height: slotHeight)
    }
    private var shown: [CGPoint] { points.isEmpty ? pending : points }
    private var inFlight: Bool { !points.isEmpty || !pending.isEmpty }
    private func hold(_ stroke: [CGPoint]) -> UUID {
        let id = UUID(); pending = stroke; pendingID = id; return id
    }
    private func release(_ id: UUID) { if pendingID == id { pending = [] } }
    /// Resets the gesture. `abandon`: it was cancelled (a pinch, the image changed), so a Move drag's staged render
    /// goes back to the open transform's, or away.
    private func cancelGesture(abandon: Bool = true) {
        if abandon, moveDrag != nil {
            if let pending = model.pending { model.previewMove(pending.target, to:pending.rect, angle:pending.angle, final:true) }
            else { model.staged.cancel() }
        }
        points.removeAll(keepingCapacity:true);stylus.removeAll(keepingCapacity:true);gestureVersion = nil;gesturePath = nil;gestureHit = nil;moveDrag = nil;cropDrag = nil;cropPan = nil
        model.gestureEnded()
    }

}

struct ImagesLayerOpacity: View {
    let layer: ImagesDocument.Layer
    @Bindable var model: ImagesEditorModel
    @State private var value = 1.0
    @State private var dragging = false
    @State private var draftVersion: ImagesVersion?
    private func editingChanged(_ editing: Bool) {
        dragging = editing
        if editing { draftVersion = model.snapshot.version }
        else if let expected = draftVersion {
            let opacity = value
            Task { await model.run("layer.setProps", ["layer":.number(Double(layer.id)),"opacity":.number(opacity)],expected:expected) }
        }
    }
    var body: some View {
        // The slider and its value only, beside Blend (VoiceOver still reads "Layer opacity").
        HStack(spacing: 4) {
            SenkoSliderRow("Layer opacity", value: $value, in: 0...1, format: EditorSliderRow.percent,
                           onEditingChanged: editingChanged).hidingLabel()
                .accessibilityIdentifier("images.panel.layers.opacity")
            Text(verbatim: EditorSliderRow.percent(value)).senkoType(.footnote).monospacedDigit().foregroundStyle(SenkoColor.secondary)
                .lineLimit(1).frame(minWidth: 36, alignment: .trailing).accessibilityHidden(true)
        }
        .disabled(model.busy)
        .onAppear { value = layer.opacity }
        .onChange(of:layer.opacity) { _, opacity in if !dragging { value = opacity } }
    }
}

/// Tracks the Layers rows' scroll view for the panel's drag (`ImagesLayersRowsScroller`): its position, its geometry (in
/// a plain box, so scrolling never re-renders the panel) and the coordinate space the rows' frames are measured in.
struct ImagesLayersRowsScrolling: ViewModifier {
    @Binding var position: ScrollPosition
    let box: ImagesLayersRowsScrollBox
    func body(content: Content) -> some View {
        let position = $position, box = box
        content
            .scrollPosition(position)
            .onScrollGeometryChange(for: ScrollGeometry.self, of: { $0 }) { _, value in box.geometry = value }
            .coordinateSpace(.named(ImagesLayersRowsScroller.space))
    }
}
