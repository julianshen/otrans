import Foundation

public struct PageCache {
    private var entries: [(String, [Dialogue])] = []
    private let capacity: Int

    public init(capacity: Int = 24) { self.capacity = capacity }

    public mutating func lookup(_ hash: String) -> [Dialogue]? {
        guard let index = entries.firstIndex(where: { $0.0 == hash }) else { return nil }
        let entry = entries.remove(at: index)
        entries.append(entry)
        return entry.1
    }

    public mutating func save(_ translations: [Dialogue], for hash: String) {
        entries.removeAll { $0.0 == hash }
        entries.append((hash, translations))
        if entries.count > capacity { entries.removeFirst() }
    }
}
