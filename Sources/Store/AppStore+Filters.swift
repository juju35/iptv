import Foundation

/// What the filters read from the provider's list names.
extension AppStore {
    /// List id → the language tag in its name ("FR | Movies" → FR).
    func categoryLanguages() -> [String: String] {
        let all = [catalog.liveCategories, catalog.movieCategories, catalog.seriesCategories]
        return Dictionary(all.joined().compactMap { category in
            ContentTags.language(of: category.name).map { (category.id, $0) }
        }, uniquingKeysWith: { first, _ in first })
    }

    /// Lists hidden through their language ("EN | Movies" with English hidden), as "<kind>-<list id>": Xtream
    /// numbers live, movie and series lists separately.
    func listsHiddenByLanguage(_ hiddenLanguages: Set<String>) -> Set<String> {
        let kindLists: [(MediaKind, [ContentCategory])] = [(.live, catalog.liveCategories),
                                                           (.movie, catalog.movieCategories),
                                                           (.series, catalog.seriesCategories)]
        return Set(kindLists.flatMap { kind, categories in
            categories.filter { ContentTags.language(of: $0.name).map(hiddenLanguages.contains) ?? false }
                .map { "\(kind.rawValue)-\($0.id)" }
        })
    }
}
