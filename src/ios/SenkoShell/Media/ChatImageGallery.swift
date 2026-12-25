import SwiftUI
import UIKit

@MainActor
struct MessageImageGallery: View {
    let items: [GalleryItem]
    let startIndex: Int
    @Environment(\.dismiss) private var dismiss
    @StateObject private var cache = GalleryImageCache<UIImage>()
    @State private var selected: Int
    @State private var chrome = true
    @State private var sideRail = WindowMetrics.hasSideRail()

    init(items: [GalleryItem], startIndex: Int) {
        self.items = items
        self.startIndex = startIndex
        _selected = State(initialValue: GallerySelection.index(startIndex, count: items.count))
    }
    private var current: GalleryItem? { items.indices.contains(selected) ? items[selected] : nil }
    var body: some View {
        ZStack {
            // style: exception (Camera and media overlays: the gallery's black backdrop)
            Color.black.ignoresSafeArea()
            TabView(selection: $selected) {
                ForEach(items.indices, id: \.self) { index in
                    let item = items[index]
                    Group {
                        if let image = cache.images[item.id] {
                            ImagePreviewContent(image: image, onDismiss: { dismiss() }, horizontalDragLocked: true,
                                onSingleTap: { chrome.toggle() })
                        // style: exception (Camera and media overlays: a white spinner on the black backdrop)
                        } else { ProgressView().tint(.white) }
                    }.frame(maxWidth: .infinity, maxHeight: .infinity).tag(index)
                        .task(id: item.id) { await cache.load(id: item.id, using: item.load) }
                }
            }.tabViewStyle(.page(indexDisplayMode: .never)).ignoresSafeArea()
            VStack {
                if !sideRail {
                    GalleryImageControls(image: current.flatMap { cache.images[$0.id] }, close: { dismiss() })
                        .id(current?.id).padding(.top, 12)
                }
                Spacer()
                if let title = current?.title {
                    // style: exception (Camera and media overlays: the photo's name on glass over the photo)
                    Text(title).font(.system(size: 13, weight: .semibold)).lineLimit(1).truncationMode(.middle)
                        .padding(.horizontal, 16).padding(.vertical, 8).background(.ultraThinMaterial, in: Capsule())
                        .padding(.horizontal, 24).padding(.bottom, 24).allowsHitTesting(false)
                }
            // style: exception (Camera and media overlays: white controls over the photo)
            }.foregroundStyle(.white).opacity(chrome ? 1 : 0).allowsHitTesting(chrome)
                .senkoAnimation(.standard, value: chrome)
        }
        // On iPhone Duo's side rail the controls stack there, ✕ first, as rail circles (always shown: the rail is
        // outside the photo).
        .sideRailActions(sideRail) {
            GalleryImageControls(image: current.flatMap { cache.images[$0.id] }, close: { dismiss() }).id(current?.id)
        }
        .tracksSideRail($sideRail)
        .statusBarHidden(true)
            .onChange(of: items.map(\.id)) { _, _ in selected = GallerySelection.index(selected, count: items.count) }
            .onDisappear { cache.stop() }
    }
}

@MainActor
private struct GalleryImageControls: View {
    let image: UIImage?
    let close: () -> Void
    @StateObject private var actions = ImagePreviewActions()
    @State private var copyFeedback: Task<Void, Never>?
    @Environment(\.isInSideRail) private var inSideRail
    var body: some View {
        // In iPhone Duo's side rail the column is the rail's own VStack.
        let layout = inSideRail ? AnyLayout(VStackLayout(spacing: 12)) : AnyLayout(HStackLayout(spacing: 12))
        layout {
            control("Close", icon: "xmark", action: close)
            control("Copy", icon: actions.copied ? "checkmark" : "doc.on.doc", enabled: image != nil && !actions.copied) {
                guard let image else { return }
                actions.copy(image)
                copyFeedback?.cancel()
                copyFeedback = Task { @MainActor in
                    try? await Task.sleep(for: .milliseconds(1500))
                    if !Task.isCancelled { actions.copied = false }
                }
            // style: exception (Camera and media overlays: the gallery's Copy control and its done tick over the photo)
            }.foregroundStyle(actions.copied ? .green : .white)
            control("Download", icon: actions.saveState.symbol, enabled: image != nil && (actions.saveState == .ready || actions.saveState == .failed || actions.saveState == .denied)) {
                guard let image else { return }
                // A requested save belongs to this image even after the user pages away.
                Task { @MainActor [actions] in
                    await actions.save(image)
                    try? await Task.sleep(for: .seconds(2))
                    if !Task.isCancelled { actions.resetSaveFeedback() }
                }
            }
            control("Print", icon: "printer", enabled: image != nil) {
                if let image { PrintHelper.printImage(image, jobName: AppLocalized("Image")) }
            }
            control("Share", icon: "square.and.arrow.up", enabled: image != nil) {
                if let image { Task { await actions.share(image) } }
            }
        }.padding(.horizontal, inSideRail ? 0 : 16)
            .sheet(isPresented: Binding(get: { actions.shareURL != nil }, set: { if !$0 { actions.clearShare() } })) {
                if let url = actions.shareURL { SenkoShareSheet(url: url) }
            }
            .photosAccessAlert(actions)
            .onDisappear { copyFeedback?.cancel(); actions.clearShare() }
    }
    private func control(_ title: LocalizedStringKey, icon: String, enabled: Bool = true, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            if inSideRail {
                Label(title, systemImage: icon).labelStyle(.iconOnly).sideRailCircle()
            } else {
                // style: exception (Camera and media overlays: the gallery's glass controls over the photo)
                Label(title, systemImage: icon).labelStyle(.iconOnly).font(.system(size: 20, weight: .semibold))
                    .frame(width: 48, height: 48).background(.ultraThinMaterial, in: Circle())
            }
        }.disabled(!enabled)
            // The rail circle dims itself.
            .opacity(enabled || inSideRail ? 1 : 0.45)
    }
}
