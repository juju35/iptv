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

    /// Each id once, where the provider first lists it, with the lists of all its entries: an item listed again
    /// in another list belongs to both, so hiding either one hides it. One pass; an item is only copied when it
    /// comes again with a list it isn't in yet.
    static func mergingDuplicates(_ items: [MediaItem]) -> [MediaItem] {
        var merged: [MediaItem] = []
        merged.reserveCapacity(items.count)
        var position: [String: Int] = [:]
        position.reserveCapacity(items.count)
        for item in items {
            guard let index = position[item.id] else {
                position[item.id] = merged.count
                merged.append(item)
                continue
            }
            let known = merged[index].categoryIds
            let added = item.categoryIds.filter { !known.contains($0) }
            if !added.isEmpty { merged[index].otherCategoryIds = (merged[index].otherCategoryIds ?? []) + added }
        }
        return merged
    }
}
