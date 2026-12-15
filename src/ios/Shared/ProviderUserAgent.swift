import Foundation
import UIKit

enum SenkoUserAgent {
    static let `default`: String = {
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "?"
        return "Senko/\(version) (iOS \(UIDevice.current.systemVersion); \(UIDevice.current.model))"
    }()
}
