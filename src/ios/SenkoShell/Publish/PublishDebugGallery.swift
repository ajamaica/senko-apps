#if DEBUG
import SwiftUI

/// Debug builds only: shows one publishing screen with made-up data, so it can be looked at and
/// screenshotted without a backend. Launch with `-publishGallery <name>`.
struct PublishDebugGallery: View {
    let name: String

    static var requested: PublishDebugGallery? {
        UserDefaults.standard.string(forKey: "publishGallery").map(PublishDebugGallery.init)
    }

    private static let long = "A very long app name that keeps going to see how the row copes with it at any text size"

    private static let sampleApps: [[String: Any]] = [
        ["id": "1", "name": "Trip planner", "url": "https://trip-planner-abc234.senko.website", "status": "active"],
        ["id": "2", "name": "Guest book", "url": "https://guest-book-x7k2m9.senko.website", "status": "paused", "paused_reason": "owner"],
        ["id": "3", "name": long, "url": "https://a-very-long-app-name-that-keeps-going-q1w2e3.senko.website", "status": "paused", "paused_reason": "plan"],
        ["id": "4", "name": "Quiz night", "url": "https://quiz-night-p0o9i8.senko.website", "status": "blocked"],
    ]

    /// A model whose backend answers `GET /v1/apps` with `reply` (nil: no answer) and refuses the rest.
    private static func model(_ reply: [String: Any]?, status: Int = 200) -> PublishedAppsModel {
        let body = reply.flatMap { try? JSONSerialization.data(withJSONObject: $0) } ?? Data()
        var environment = PublishTool.Environment.tapped(chat: "")
        environment.backend = PublishBackend(dependencies: .init(
            prepareBackend: {}, baseURL: { URL(string: "https://example.invalid") }, accessToken: { "debug" },
            send: { request in
                guard reply != nil, request.httpMethod == "GET" else { throw URLError(.notConnectedToInternet) }
                return (body, HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil)!)
            }))
        return PublishedAppsModel(environment: environment)
    }

    private func listing(_ apps: [[String: Any]], canPublish: Bool = true) -> [String: Any] {
        ["apps": apps, "limit": canPublish ? 10 : 0, "terms_accepted": true, "can_publish": canPublish]
    }

    private func request(_ kind: PublishConsentRequest.Kind, terms: Bool = false) -> PublishConsentRequest {
        PublishConsentRequest(kind: kind, chat: "debug", name: "Trip planner", folder: "/var/senko/workspace/trip",
                              files: 12, bytes: 348_200, showsTerms: terms)
    }

    var body: some View {
        switch name {
        case "apps": list(Self.model(listing(Self.sampleApps)))
        case "apps-empty": list(Self.model(listing([])))
        case "apps-nosub": list(Self.model(listing([], canPublish: false)))
        case "apps-ended": list(Self.model(listing(Array(Self.sampleApps.prefix(2)), canPublish: false)))
        case "apps-unavailable": list(Self.model(nil))
        case "apps-live": NavigationStack { PublishedAppsView() }
        case "home": home
        case "apps-sheet": SenkoColor.paper.ignoresSafeArea().sheet(isPresented: .constant(true)) {
            PublishedAppsSheet { Self.model(listing(Self.sampleApps)) }
        }
        case "result-published": result(.done(url: "https://trip-planner-abc234.senko.website", updated: false))
        case "result-updated": result(.done(url: "https://trip-planner-abc234.senko.website", updated: true))
        case "result-failed": result(.failed(message: AppLocalized("Publishing is not available right now.")))
        case "result-working": result(.working)
        case "sheet-publish": sheet(request(.publish, terms: true))
        case "sheet-replace": sheet(request(.replace(url: "https://trip-planner-abc234.senko.website")))
        case "sheet-delete": sheet(request(.delete(url: "https://trip-planner-abc234.senko.website")))
        default: Text(verbatim: "Unknown gallery: \(name)")
        }
    }

    /// Home's section as it sits under other Home content.
    private var home: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                Text(verbatim: "Home").senkoType(.title).foregroundStyle(SenkoColor.secondary)
                    .frame(minHeight: 96, alignment: .leading)
                SenkoHomePublishedApps(store: PublishedAppsHomeStore(preview: Self.sampleApps.compactMap { PublishedApp(json: $0) }))
            }.padding(.horizontal, 22)
        }.background(SenkoColor.paper)
    }

    private func result(_ state: PublishFromPreview.State) -> some View {
        SenkoColor.paper.ignoresSafeArea()
            .safeAreaInset(edge: .bottom, spacing: 0) { PublishResultBar(model: PublishFromPreview(showing: state)) }
    }

    private func list(_ model: @autoclosure @escaping () -> PublishedAppsModel) -> some View {
        NavigationStack { PublishedAppsView(model: model()) }
    }

    private func sheet(_ request: PublishConsentRequest) -> some View {
        SenkoColor.paper.ignoresSafeArea()
            .sheet(isPresented: .constant(true)) { PublishConsentSheet(request: request) { _ in } }
    }
}
#endif
