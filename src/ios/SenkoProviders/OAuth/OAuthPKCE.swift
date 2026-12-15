import Foundation
import CryptoKit
import Security

enum OAuthPKCE {
    static func base64URL(_ data: Data) -> String {
        data.base64EncodedString().replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
    }
    static func challenge(verifier: String) -> String { base64URL(Data(SHA256.hash(data: Data(verifier.utf8)))) }
    static func randomURLString(byteCount: Int) throws -> String { base64URL(try randomBytes(count: byteCount)) }
    static func randomBytes(count: Int) throws -> Data {
        var bytes = [UInt8](repeating: 0, count: count)
        let status = SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes)
        guard status == errSecSuccess else { throw LLMError.unknown(underlying: NSError(domain: NSOSStatusErrorDomain, code: Int(status))) }
        return Data(bytes)
    }
}
