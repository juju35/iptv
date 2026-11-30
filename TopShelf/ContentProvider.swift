import TVServices

/// The Top Shelf: the row the Apple TV shows above its apps when IPTV's icon is focused. Continue Watching, as the
/// app last wrote it (`TopShelfSnapshot`); with nothing started, the static Top Shelf image.
final class ContentProvider: TVTopShelfContentProvider {
    override func loadTopShelfContent(completionHandler: @escaping (TVTopShelfContent?) -> Void) {
        guard let snapshot = TopShelfSnapshot.load(), !snapshot.entries.isEmpty else {
            completionHandler(nil)
            return
        }
        let items = snapshot.entries.map { entry in
            let item = TVTopShelfSectionedItem(identifier: entry.itemId)
            item.title = entry.title
            item.imageShape = .poster
            item.setImageURL(entry.imageURL, for: [.screenScale1x, .screenScale2x])
            item.playbackProgress = entry.progress
            // Select: the title's page. Play/Pause: resume where it was left.
            item.displayAction = TopShelfSnapshot.link(itemId: entry.itemId, play: false).map(TVTopShelfAction.init(url:))
            item.playAction = TopShelfSnapshot.link(itemId: entry.itemId, play: true).map(TVTopShelfAction.init(url:))
            return item
        }
        let section = TVTopShelfItemCollection(items: items)
        section.title = snapshot.title
        completionHandler(TVTopShelfSectionedContent(sections: [section]))
    }
}
