import SwiftUI
import UIKit
import XCTest
@testable import Senko

/// iOS chat input delta (section 4 entry 3, #784): a sent attachment belongs
/// to its own chat. Two chats hold the same relative path with different
/// bytes; the session comes from `\.chatSessionId`, and the active session is
/// only the fallback.
///
/// Device-dependent: hosted in a 390 pt window on the iPhone Duo simulator
/// (iOS 27.1).
@MainActor
final class ChatAttachmentSessionCharacterizationTests: XCTestCase {
    private var host: ChatScreenHost!
    private var savedActive: String?
    private var cleanup: [URL] = []

    override func setUp() async throws {
        host = ChatScreenHost()
        try await host.waitForScene()
        savedActive = AIChatViewModel.activeSessionId
    }

    override func tearDown() async throws {
        host.tearDown()
        host = nil
        AIChatViewModel.activeSessionId = savedActive
        cleanup.forEach { try? FileManager.default.removeItem(at: $0) }
        cleanup = []
    }

    // MARK: - Fixtures

    private func newSession() -> String { "char-att-\(UUID().uuidString)" }

    private func write(_ data: Data, session: String, name: String) throws {
        let sessionDir = AIChatViewModel.senkoPersistentBase.appendingPathComponent(session, isDirectory: true)
        let url = sessionDir.appendingPathComponent("attachments/uploads/\(name)")
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: url)
        if !cleanup.contains(sessionDir) { cleanup.append(sessionDir) }
    }

    private func png(_ color: UIColor) throws -> Data {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let image = UIGraphicsImageRenderer(size: CGSize(width: 8, height: 8), format: format).image { context in
            color.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 8, height: 8))
        }
        return try XCTUnwrap(image.pngData())
    }

    private func meta(_ name: String) -> AttachmentMeta {
        AttachmentMeta(path: "/var/senko/attachments/uploads/\(name)", size: 1, modified: .distantPast)
    }

    /// Two chats, red in `active`, blue in `other`, under one attachment name.
    private func twoChats() throws -> (active: String, other: String, name: String) {
        let active = newSession(), other = newSession(), name = "same-\(UUID().uuidString.prefix(6)).png"
        try write(try png(.red), session: active, name: name)
        try write(try png(.blue), session: other, name: name)
        AIChatViewModel.activeSessionId = active
        return (active, other, name)
    }

    /// The first pixel's red and blue channels.
    private func redBlue(_ image: UIImage?) throws -> (red: UInt8, blue: UInt8) {
        let cgImage = try XCTUnwrap(try XCTUnwrap(image).cgImage)
        var pixel = [UInt8](repeating: 0, count: 4)
        let context = try XCTUnwrap(CGContext(data: &pixel, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                                              space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                              bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.draw(cgImage, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        return (pixel[0], pixel[2])
    }

    private func assertBlue(_ image: UIImage?, _ message: String, line: UInt = #line) throws {
        let pixel = try redBlue(image)
        XCTAssertGreaterThan(pixel.blue, 200, message, line: line)
        XCTAssertLessThan(pixel.red, 50, message, line: line)
    }

    private func assertRed(_ image: UIImage?, _ message: String, line: UInt = #line) throws {
        let pixel = try redBlue(image)
        XCTAssertGreaterThan(pixel.red, 200, message, line: line)
        XCTAssertLessThan(pixel.blue, 50, message, line: line)
    }

    private final class Opened {
        var gallery: GalleryPresentation?
        var urls: [URL] = []
    }

    /// Hosts the list and returns its window. Each opened thing lands in `opened`.
    private func list(_ attachments: [AttachmentMeta], chat: String?, opened: Opened) -> UIWindow {
        host.host(UserAttachmentList(attachments: attachments)
            .environment(\.chatSessionId, chat)
            .environment(\.openImageGallery, OpenImageGalleryAction { opened.gallery = $0 })
            .environment(\.openURL, OpenURLAction {
                opened.urls.append($0)
                return .handled
            }))
    }

    private func tapFirstButton(in window: UIWindow) throws {
        let buttons = host.nodes(in: window).filter { $0.traits.contains(.button) }
        let button = try XCTUnwrap(buttons.first, "\(host.nodes(in: window).map(\.label))")
        _ = button.object.accessibilityActivate()
        host.settle(window, 0.2)
    }

    // MARK: - Gallery

    func testTheGalleryShowsTheEnvironmentChatsBytes() async throws {
        let chats = try twoChats()
        let attachment = meta(chats.name)
        let opened = Opened()
        let window = list([attachment], chat: chats.other, opened: opened)
        try tapFirstButton(in: window)

        let gallery = try XCTUnwrap(opened.gallery)
        XCTAssertEqual(gallery.items.count, 1)
        XCTAssertEqual(gallery.items[0].id, senkoMediaCacheKey(for: attachment.senkoURL, sessionID: chats.other))
        XCTAssertTrue(gallery.items[0].id.hasPrefix("\(chats.other)|senko://attachments/uploads/\(chats.name)|"),
                      gallery.items[0].id)
        try assertBlue(await gallery.items[0].load(), "the non-active chat's file")
    }

    func testAnOpenGalleryKeepsItsChatWhenTheActiveChatChanges() async throws {
        let chats = try twoChats()
        let opened = Opened()
        let window = list([meta(chats.name)], chat: chats.other, opened: opened)
        try tapFirstButton(in: window)
        let gallery = try XCTUnwrap(opened.gallery)

        AIChatViewModel.activeSessionId = newSession()
        try assertBlue(await gallery.items[0].load(), "paging stays in the chat that opened it")
    }

    func testWithoutAnEnvironmentChatTheActiveChatIsUsed() async throws {
        let chats = try twoChats()
        let opened = Opened()
        let window = list([meta(chats.name)], chat: nil, opened: opened)
        try tapFirstButton(in: window)

        let gallery = try XCTUnwrap(opened.gallery)
        try assertRed(await gallery.items[0].load(), "the fallback for tests and previews")
    }

    func testTheGalleryOpensOnAllImagesAtTheTappedOne() async throws {
        let chat = newSession()
        let first = "a-\(UUID().uuidString.prefix(6)).png", second = "b-\(UUID().uuidString.prefix(6)).png"
        try write(try png(.red), session: chat, name: first)
        try write(try png(.blue), session: chat, name: second)
        AIChatViewModel.activeSessionId = newSession()
        let opened = Opened()
        let window = list([meta(first), meta(second)], chat: chat, opened: opened)
        let buttons = host.nodes(in: window).filter { $0.traits.contains(.button) }
        XCTAssertEqual(buttons.count, 2)
        _ = buttons.last?.object.accessibilityActivate()
        host.settle(window, 0.2)

        let gallery = try XCTUnwrap(opened.gallery)
        XCTAssertEqual(gallery.items.count, 2)
        XCTAssertEqual(gallery.startIndex, 1)
    }

    // MARK: - File tile

    func testTappingAFileTileOpensItsSenkoURL() throws {
        let chats = try twoChats()
        let name = "report-\(UUID().uuidString.prefix(6)).pdf"
        try write(Data("%PDF".utf8), session: chats.other, name: name)
        let opened = Opened()
        let window = list([meta(name)], chat: chats.other, opened: opened)
        try tapFirstButton(in: window)

        XCTAssertEqual(opened.urls.map(\.absoluteString), ["senko://attachments/uploads/\(name)"])
    }

    /// Runs the menu item titled `title` from the first context menu under `window`.
    private func runMenuItem(_ title: String, in window: UIWindow) -> Bool {
        func interactions(_ view: UIView) -> [(UIView, UIContextMenuInteraction)] {
            view.interactions.compactMap { ($0 as? UIContextMenuInteraction).map { (view, $0) } }
                + view.subviews.flatMap(interactions)
        }
        let targets = host.nodes(in: window).map { CGPoint(x: $0.frame.midX, y: $0.frame.midY) }
        for (view, interaction) in interactions(window) {
            let points = targets.map { view.convert($0, from: nil) } + [CGPoint(x: view.bounds.midX, y: view.bounds.midY)]
            guard let config = points.lazy.compactMap({
                interaction.delegate?.contextMenuInteraction(interaction, configurationForMenuAtLocation: $0)
            }).first, let raw = config.value(forKey: "actionProvider") as AnyObject? else { continue }
            typealias Provider = @convention(block) (NSArray) -> UIMenu?
            guard let menu = unsafeBitCast(raw, to: Provider.self)([]) else { continue }
            func find(_ element: UIMenuElement) -> UIAction? {
                if let action = element as? UIAction, action.title == title { return action }
                return (element as? UIMenu)?.children.lazy.compactMap(find).first
            }
            guard let action = find(menu) else { continue }
            action.perform(NSSelectorFromString("performWithSender:target:"), with: nil, with: nil)
            return true
        }
        return false
    }

    /// The page exists only in the non-active chat, so a sheet appears only
    /// when "Add to Home Screen" resolves there.
    func testAddToHomeScreenResolvesInTheEnvironmentChat() throws {
        let chats = try twoChats()
        let name = "page-\(UUID().uuidString.prefix(6)).html"
        try write(Data("<html></html>".utf8), session: chats.other, name: name)
        let window = list([meta(name)], chat: chats.other, opened: Opened())
        guard runMenuItem("Add to Home Screen", in: window) else {
            throw XCTSkip("the tile's context menu could not be driven in this host")
        }
        host.settle(window, 0.8)
        XCTAssertNotNil(window.rootViewController?.presentedViewController)
    }

    func testAddToHomeScreenDoesNothingWhenThePageIsNotInThisChat() throws {
        let chats = try twoChats()
        let name = "page-\(UUID().uuidString.prefix(6)).html"
        try write(Data("<html></html>".utf8), session: chats.active, name: name)
        let window = list([meta(name)], chat: chats.other, opened: Opened())
        guard runMenuItem("Add to Home Screen", in: window) else {
            throw XCTSkip("the tile's context menu could not be driven in this host")
        }
        host.settle(window, 0.8)
        XCTAssertNil(window.rootViewController?.presentedViewController)
    }
}
