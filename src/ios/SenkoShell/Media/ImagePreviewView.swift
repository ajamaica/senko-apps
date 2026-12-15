import SwiftUI

/// Full-screen preview of one image.
struct ImagePreviewView: View {
    let image: UIImage
    @Environment(\.dismiss) private var dismiss
    @StateObject private var actions = ImagePreviewActions()
    @State private var sideRail = WindowMetrics.hasSideRail()

    private var sharing: Binding<Bool> {
        Binding(get: { actions.shareURL != nil }, set: { if !$0 { actions.clearShare() } })
    }

    var body: some View {
        ZStack(alignment: .top) {
            // style: exception (Camera and media overlays: the image preview's black backdrop)
            Color.black.ignoresSafeArea()
            ImagePreviewContent(image: image, onDismiss: { dismiss() }).ignoresSafeArea()
            if !sideRail { ImagePreviewBar(image: image, actions: actions, close: { dismiss() }) }
        }
        // On iPhone Duo's side rail the whole control row moves there, ✕ first, as rail circles.
        .sideRailActions(sideRail) { ImagePreviewBar(image: image, actions: actions, close: { dismiss() }) }
        .tracksSideRail($sideRail)
        .sheet(isPresented: sharing, onDismiss: { actions.clearShare() }) {
            if let url = actions.shareURL { SenkoShareSheet(url: url) }
        }
        .alert("Unable to share image", isPresented: $actions.shareFailed) {
            Button("OK", role: .cancel) {}
        }
        .photosAccessAlert(actions)
        .task(id: actions.copied) {
            guard actions.copied else { return }
            do {
                try await Task.sleep(for: .milliseconds(1500))
                actions.copied = false
            } catch {}
        }
        .task(id: actions.saveState) {
            guard actions.saveState == .saved else { return }
            do {
                try await Task.sleep(for: .seconds(2))
                actions.resetSaveFeedback()
            } catch {}
        }
        .onDisappear { actions.clearShare() }
    }
}

private struct ImagePreviewBar: View {
    let image: UIImage
    @ObservedObject var actions: ImagePreviewActions
    let close: () -> Void
    @Environment(\.isInSideRail) private var inSideRail

    private var saveTitle: LocalizedStringKey {
        switch actions.saveState {
        case .ready: "Save"
        case .saving: "Saving"
        case .saved: "Saved"
        case .failed: "Retry save"
        case .denied: "Photos access"
        }
    }

    var body: some View {
        if inSideRail {
            button("Close", icon: "xmark", id: "close", perform: close)
            actionButtons
        } else {
            HStack(spacing: 8) {
                button("Close", icon: "xmark", id: "close", perform: close)
                Spacer(minLength: 8)
                actionButtons
            }
            .padding(.horizontal).padding(.top, 7)
        }
    }

    @ViewBuilder private var actionButtons: some View {
        button(actions.copied ? "Copied" : "Copy", icon: actions.copied ? "checkmark" : "doc.on.doc", id: "copy") {
            actions.copy(image)
        }
        .disabled(actions.copied)
        button(saveTitle, icon: actions.saveState.symbol, id: "save") {
            Task { await actions.save(image) }
        }
        .disabled(actions.saveState == .saving || actions.saveState == .saved)
        button("Print", icon: "printer", id: "print") {
            PrintHelper.printImage(image, jobName: AppLocalized("Image"))
        }
        button("Share", icon: "square.and.arrow.up", id: "share") {
            Task { await actions.share(image) }
        }
    }

    @ViewBuilder private func button(_ title: LocalizedStringKey, icon: String, id: String,
                                     perform: @escaping () -> Void) -> some View {
        if inSideRail {
            Button(action: perform) { Label(title, systemImage: icon).labelStyle(.iconOnly).sideRailCircle() }
                .buttonStyle(.plain).accessibilityIdentifier("image.\(id)")
        } else {
            Button(action: perform) {
                Label(title, systemImage: icon).labelStyle(.iconOnly)
                    // style: exception (Camera and media overlays: the preview's glass controls over the image)
                    .font(.system(size: SenkoControl.Circle.glyph))
                    .frame(width: SenkoControl.Circle.diameter, height: SenkoControl.Circle.diameter)
                    .background(.ultraThinMaterial, in: Circle())
                    .frame(width: SenkoControl.hitArea, height: SenkoControl.hitArea)
                    .contentShape(Rectangle())
            }
            // style: exception (Camera and media overlays: white controls over the image)
            .foregroundStyle(.white).accessibilityIdentifier("image.\(id)").colorScheme(.dark)
        }
    }
}

extension View {
    /// Explains that Photos access is off and offers the app's Settings page.
    func photosAccessAlert(_ actions: ImagePreviewActions) -> some View {
        modifier(PhotosAccessAlert(actions: actions))
    }
}

private struct PhotosAccessAlert: ViewModifier {
    @ObservedObject var actions: ImagePreviewActions

    func body(content: Content) -> some View {
        content.alert("Photos access is off", isPresented: $actions.asksForPhotosAccess) {
            Button("Open Settings") { actions.openPhotosSettings() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("To save images, allow Senko to add photos in Settings.")
        }
    }
}
