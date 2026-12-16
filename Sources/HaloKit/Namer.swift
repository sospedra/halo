import Foundation

/// Names an agent node from its hints. A pure function.
public enum Namer {
    /// The first hint that exists (decision 9.9): the name the person set, the agent's current name, the title the
    /// agent generated, a slug of the first prompt, the folder name.
    /// A name already taken in the project gets the first free suffix, such as "web-perf-2".
    public static func name(_ hints: NameHints, taken: Set<String> = []) -> String {
        unique(pick(hints) ?? "session", taken)
    }

    /// Two or three words of a prompt, lowercased and joined by dashes. Filler words are left out.
    public static func slug(_ prompt: String) -> String? {
        let words = prompt.lowercased()
            .split { !$0.isLetter && !$0.isNumber }
            .map(String.init)
            .filter { !filler.contains($0) }
        return words.isEmpty ? nil : words.prefix(3).joined(separator: "-")
    }

    static func pick(_ hints: NameHints) -> String? {
        let candidates = [hints.chosen, hints.agent, hints.title, hints.prompt.flatMap(slug), hints.folder.map(lastComponent)]
        return candidates.lazy.compactMap { $0.map(tidy) }.first { !$0.isEmpty }
    }

    static func unique(_ base: String, _ taken: Set<String>) -> String {
        guard taken.contains(base) else { return base }
        return (2...).lazy.map { "\(base)-\($0)" }.first { !taken.contains($0) } ?? base
    }

    static func tidy(_ text: String) -> String {
        text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    static func lastComponent(_ folder: String) -> String {
        folder.split(separator: "/").last.map(String.init) ?? folder
    }

    static let filler: Set<String> = [
        "a", "an", "the", "and", "or", "for", "of", "to", "in", "on", "at", "by", "with", "from", "into", "as",
        "is", "it", "this", "that", "my", "our", "your", "me", "i", "we", "you", "please", "can", "could", "be",
    ]
}
