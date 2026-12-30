import Foundation

public struct SavedSearch: Identifiable, Equatable, Codable, Sendable {
    public let id: UUID
    public let library: Library
    public let name: String
    public let query: LibraryQuery
}

public enum SearchError: Error { case empty, duplicate, missing, invalid }

public struct SearchBook: Codable, Equatable, Sendable {
    public private(set) var entries: [SavedSearch] = []

    public init() {}

    public func entry(_ id: UUID) -> SavedSearch? { entries.first { $0.id == id } }

    @discardableResult
    public mutating func save(_ query: LibraryQuery, name: String, in library: Library,
                              replacing id: UUID? = nil) throws -> UUID {
        guard query.problem == nil else { throw SearchError.invalid }
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw SearchError.empty }
        guard !entries.contains(where: {
            $0.library == library && $0.id != id &&
            $0.name.compare(trimmed, options: [.caseInsensitive, .widthInsensitive]) == .orderedSame
        }) else { throw SearchError.duplicate }
        let record = SavedSearch(id: id ?? UUID(), library: library, name: trimmed, query: query)
        if let id {
            guard let index = entries.firstIndex(where: { $0.id == id && $0.library == library })
            else { throw SearchError.missing }
            entries[index] = record
        } else { entries.append(record) }
        return record.id
    }

    public mutating func delete(_ id: UUID) { entries.removeAll { $0.id == id } }
}
