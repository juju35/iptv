import os

/// Guide diagnostics, in Xcode's console and Console.app (subsystem me.jstephan.iptv, category EPG):
/// what each guide answered for a channel and which programme ends up on now.
enum EPGLog {
    static let logger = Logger(subsystem: "me.jstephan.iptv", category: "EPG")

    static func describe(_ entries: [EPGEntry]) -> String {
        entries.prefix(6).map { entry in
            "\(entry.start.formatted(date: .omitted, time: .shortened))–"
                + "\(entry.end.formatted(date: .omitted, time: .shortened)) \(entry.title)"
        }.joined(separator: " | ") + (entries.count > 6 ? " | … (\(entries.count))" : "")
    }
}
