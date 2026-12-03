import Foundation

/// The demo started from the welcome screen ("Try the demo"): the made-up provider of the screenshot mode, so the
/// app can be tried (and reviewed) without a subscription. Nothing it does is saved, and it ends as soon as a
/// provider is added, its own is deleted or the user's providers arrive from iCloud.
extension AppStore {
    func startDemo() {
        guard !Demo.isOn else { return }
        Demo.isOn = true
        clients.removeAll()
        providers = [Demo.provider]
        selectedProviderID = Demo.provider.id
    }

    func endDemo() {
        guard Demo.isOn else { return }
        Demo.isOn = false
        clients.removeAll()
        // Back to the saved providers, without saving them again (`isLeavingDemo`): iCloud's may not have arrived.
        isLeavingDemo = true
        providers = syncStore.load()
        isLeavingDemo = false
        let saved = UserDefaults.standard.string(forKey: Self.selectedKey).flatMap(UUID.init(uuidString:))
        selectedProviderID = providers.contains { $0.id == saved } ? saved : providers.first?.id
        // Favorites, filters and list names as saved, whatever was changed meanwhile.
        favoriteIDs = favoritesSync.load()
        listNameRemovals = listNameRemovalsSync.load()
        applyExternal(filterSync.load())
    }
}
