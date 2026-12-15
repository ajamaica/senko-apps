import Foundation

enum ModelDiscoveryEndpoint {
    static func base(_ raw: String, appendV1: Bool) -> String {
        var base = raw
        while base.hasSuffix("/") { base.removeLast() }
        if appendV1 && base.hasSuffix("/v1") { base.removeLast(3) }
        return base
    }

    static func models(_ base: String, appendV1: Bool) -> URL? {
        URL(string: appendV1 ? URLBuilding.join(base, "/v1/models") : URLBuilding.join(base, "/models"))
    }
}
