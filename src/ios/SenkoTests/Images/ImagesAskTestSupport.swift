import XCTest
@testable import Senko

/// An editor on a fresh image in a temporary store (closed at teardown), with the autosave held off.
@MainActor
func imagesAskEditor(_ test: XCTestCase, width: Int = 64, height: Int = 64, background: String = "white") async throws -> ImagesEditorModel {
    let root = FileManager.default.temporaryDirectory.resolvingSymlinksInPath().appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    let coordinator = ImagesCoordinator(store: ImagesStore(root: root)), owner = UUID()
    let initial = try await coordinator.create(title: "Ask", width: width, height: height, background: background, owner: owner)
    let model = ImagesEditorModel(snapshot: initial, owner: owner, coordinator: coordinator)
    model.autosaveSleep = { _ in try await Task.sleep(for: .seconds(3600)) }
    test.addTeardownBlock {
        await MainActor.run { model.dropAsk() }
        try? await coordinator.close(initial.version.project, owner: owner, saving: false)
        try? FileManager.default.removeItem(at: root)
    }
    return model
}

extension ImagesEditorModel {
    /// Test reads: the layers top first, the history's labels, and the layer named `name`.
    var askLayers: [ImagesDocument.Layer] { snapshot.document?.flattenedLayers ?? [] }
    var askHistory: [String] { snapshot.document?.history ?? [] }
    func askLayer(named name: String) -> ImagesDocument.Layer? { askLayers.first { $0.name == name } }
    var askAlphaChannels: Int { snapshot.document?.channels?.alpha.count ?? 0 }
}
