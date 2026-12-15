import Foundation

extension ProviderSetupSession.Services {
    @MainActor static var live: Self {
        Self(existing: { ProviderConfigStore.shared.instances }, login: { type, id in
            let instance = ProviderInstance(id: id, label: "", providerType: type, credentialType: .oauth)
            try await ProviderDetailAccount.read(instance).login()
            return storedToken(type, id)
        }, token: { type, id in storedToken(type, id) }, discard: { id in
            ProviderKeychainHelper.deleteAPIKey(instanceId: id)
            ProviderKeychainHelper.deleteOAuthToken(instanceId: id)
            for account in ["oauth-email", "oauth-gcp-project", "oauth-base-url", "manual-oauth-token"] {
                ProviderKeychainHelper.deleteOAuthString(instanceId: id, account: account)
            }
        }, save: { plan in
            switch plan.secret {
            case .none: break
            case .key(let value): ProviderKeychainHelper.saveAPIKey(value, instanceId: plan.instance.id)
            case .bearer(let value):
                ProviderKeychainHelper.saveOAuthString(value, instanceId: plan.instance.id, account: "manual-oauth-token")
            }
            ProviderConfigStore.shared.addInstance(plan.instance)
        })
    }

    /// All supported native OAuth token records encode this field. Decoding a
    /// projection avoids coupling the form to each vendor's refresh metadata.
    private struct Access: Decodable { let accessToken: String }
    @MainActor private static func storedToken(_ type: ProviderType, _ id: String) -> String? {
        let value: String?
        if type == .openRouter { value = ProviderKeychainHelper.loadAPIKey(instanceId: id) }
        else { value = ProviderKeychainHelper.loadRawOAuthToken(instanceId: id)
            .flatMap { try? JSONDecoder().decode(Access.self, from: $0).accessToken } }
        return value.flatMap { $0.isEmpty ? nil : ClaudeOAuthManager.maskToken($0) }
    }
}
