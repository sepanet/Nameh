import Foundation

/// Does the work for every item, a few at a time, and gives the answers in the order of the items. The first
/// failure ends the rest.
func inParallel<Item: Sendable, Answer: Sendable>(
    _ items: [Item], limit: Int, _ work: @escaping @Sendable (Item) async throws -> Answer
) async throws -> [Answer] {
    guard items.count > 1 else {
        guard let only = items.first else { return [] }
        return [try await work(only)]
    }
    return try await withThrowingTaskGroup(of: (Int, Answer).self) { group in
        var answers = [Answer?](repeating: nil, count: items.count)
        var next = 0
        func start() {
            guard next < items.count else { return }
            let (index, item) = (next, items[next])
            next += 1
            group.addTask { (index, try await work(item)) }
        }
        for _ in 0..<max(1, limit) { start() }
        while let (index, answer) = try await group.next() {
            answers[index] = answer
            start()
        }
        return answers.compactMap { $0 }
    }
}

/// How a long text is divided for a translation service: every request small enough to be answered quickly, so
/// several of them can run at once.
enum TranslationGroups {
    /// Puts neighbouring pieces together until a group is full. A piece longer than a group gets one of its own.
    static func make(_ pieces: [String], maxCharacters: Int, maxPieces: Int = .max) -> [Range<Int>] {
        var groups: [Range<Int>] = []
        var start = 0
        var size = 0
        for i in pieces.indices {
            let length = pieces[i].count + 1
            if i > start, size + length > maxCharacters || i - start >= maxPieces {
                groups.append(start..<i)
                start = i
                size = 0
            }
            size += length
        }
        if start < pieces.count { groups.append(start..<pieces.count) }
        return groups
    }

    /// Newsletters repeat the same words many times ("Read more", "Shop now"): each text is sent once.
    static func unique(_ pieces: [String]) -> (texts: [String], place: [Int]) {
        var texts: [String] = []
        var known: [String: Int] = [:]
        let place = pieces.map { piece -> Int in
            if let i = known[piece] { return i }
            known[piece] = texts.count
            texts.append(piece)
            return texts.count - 1
        }
        return (texts, place)
    }

    /// Reads "⟦12⟧ text" lines back. A line without a marker belongs to the piece before it.
    static func markedLines(_ output: String) -> [Int: String] {
        var found: [Int: String] = [:]
        var current: Int?
        for line in output.components(separatedBy: "\n") {
            let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.hasPrefix("⟦"), let end = trimmed.firstIndex(of: "⟧"),
               let number = Int(trimmed[trimmed.index(after: trimmed.startIndex)..<end].trimmingCharacters(in: .whitespaces)) {
                let text = trimmed[trimmed.index(after: end)...].trimmingCharacters(in: .whitespaces)
                current = number
                found[number] = text
            } else if let i = current, !trimmed.isEmpty {
                found[i] = found[i].map { $0.isEmpty ? trimmed : $0 + " " + trimmed }
            }
        }
        return found.filter { !$0.value.isEmpty }
    }
}
