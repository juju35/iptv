import Foundation

/// Adding, editing and removing providers, and their clients.
extension AppStore {
    func addProvider(_ provider: Provider) {
        endDemo()
        providers.append(provider)
        if selectedProviderID == nil { selectedProviderID = provider.id }
    }

    func updateProvider(_ provider: Provider) {
        guard let index = providers.firstIndex(where: { $0.id == provider.id }) else { return }
        providers[index] = provider
        clients[provider.id] = nil
        CatalogCache.remove(providerID: provider.id)
        if provider.id == selectedProviderID { Task { await reload(force: true) } }
    }

    func removeProvider(_ provider: Provider) {
        guard provider.id != Demo.provider.id else { return endDemo() }
        providers.removeAll { $0.id == provider.id }
        syncStore.forgetSecrets(of: provider.id)
        clients[provider.id] = nil
        CatalogCache.remove(providerID: provider.id)
        if selectedProviderID == provider.id {
            selectedProviderID = providers.first?.id
        }
    }

    func client(for provider: Provider) -> IPTVClient {
        if let existing = clients[provider.id] { return existing }
        let client: IPTVClient = Demo.isOn ? DemoClient() : IPTVClientFactory.client(for: syncStore.withSecrets(provider))
        clients[provider.id] = client
        return client
    }
}
