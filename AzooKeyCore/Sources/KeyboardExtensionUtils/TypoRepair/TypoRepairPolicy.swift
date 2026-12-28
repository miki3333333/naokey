import Foundation
import KanaKanjiConverterModule

/// A correction proposed by the language model: another romaji spelling and its score (higher is better).
public struct TypoProposal: Sendable, Equatable {
    public var correctedInput: String
    public var score: Float

    public init(correctedInput: String, score: Float) {
        self.correctedInput = correctedInput
        self.score = score
    }
}

/// Decides which part of the romaji being typed may be repaired, and how.
public enum TypoRepairPolicy {
    public static let minimumLength = 2
    /// Input that already reads as kana is only looked at from this length.
    public static let minimumReadableLength = 4
    public static let maximumLength = 48

    /// Latin words that are typed on purpose while the keyboard is in Japanese mode.
    public static let protectedWords: [String] = [
        "pc", "ok", "ng", "line", "wifi", "sns", "iphone", "ipad", "ios", "mac", "android", "google", "youtube",
        "web", "url", "usb", "pdf", "csv", "sms", "zoom", "slack", "discord", "netflix", "bluetooth", "html",
        "chatgpt", "claude", "github", "excel", "kindle", "switch", "gmail", "aws", "qr",
        "tv", "cd", "dvd", "dm", "kg", "cm", "km"
    ]

    public enum Plan: Equatable, Sendable {
        /// Latin letters are left inside the input: repair without asking.
        case repairNow(range: Range<Int>, letters: String)
        /// Latin letters only at the end, which is normal mid-typing: repair at conversion or commit.
        case repairOnCommit(range: Range<Int>, letters: String)
        /// Reads as kana already: keep it and only offer the repaired reading as the next candidate.
        case suggest(range: Range<Int>, letters: String)

        public var range: Range<Int> {
            switch self {
            case let .repairNow(range, _), let .repairOnCommit(range, _), let .suggest(range, _): range
            }
        }

        public var letters: String {
            switch self {
            case let .repairNow(_, letters), let .repairOnCommit(_, letters), let .suggest(_, letters): letters
            }
        }
    }

    private struct Segment {
        var range: Range<Int>
        var letters: String
        var isFollowedBySeparator: Bool
    }

    public static func isRomajiLetter(_ character: Character) -> Bool {
        character.isASCII && (character.isLetter || character == "-")
    }

    public static func kana(_ letters: String) -> String {
        var text = ComposingText()
        text.insertAtCursorPosition(String(letters.map(keyboardCharacter)), inputStyle: .roman2kana)
        return text.convertTarget
    }

    /// The keyboard's long vowel key types "ー", while the model knows it as the "-" of romaji.
    public static func romajiCharacter(_ typed: Character) -> Character {
        typed == "ー" ? "-" : typed
    }

    /// The inverse of `romajiCharacter`: what the keyboard would have typed.
    public static func keyboardCharacter(_ romaji: Character) -> Character {
        romaji == "-" ? "ー" : romaji
    }

    /// Whether romaji is left unconverted. A single final "n" still waits for its vowel and does not count.
    public static func leavesLatin(_ kanaText: String) -> Bool {
        var text = Substring(kanaText)
        if text.last == "n" {
            text = text.dropLast()
        }
        return text.contains { $0.isASCII && $0.isLetter }
    }

    /// - parameters:
    ///   - typed: one entry per input element, nil for an element that is not romaji input.
    ///   - start: elements before this index are settled and are not looked at again.
    ///   - isEnglishWord: asked for segments of three letters or more.
    public static func plan(typed: [Character?], from start: Int, isEnglishWord: (String) -> Bool) -> Plan? {
        let segments = self.segments(of: typed, from: start)
        for segment in segments {
            guard isEligible(segment.letters, isEnglishWord: isEnglishWord) else {
                continue
            }
            let converted = kana(segment.letters)
            guard leavesLatin(converted) else {
                continue
            }
            if segment.isFollowedBySeparator {
                return .repairNow(range: segment.range, letters: segment.letters)
            }
            // The segment being typed: leave the unfinished letters at its end alone.
            let unfinished = converted.reversed().prefix { $0.isASCII && $0.isLetter }.count
            let core = String(segment.letters.dropLast(unfinished))
            if unfinished > 0,
               kana(core) + segment.letters.suffix(unfinished) == converted,
               leavesLatin(kana(core)) {
                return .repairNow(range: segment.range.lowerBound ..< segment.range.upperBound - unfinished, letters: core)
            }
            if leavesLatin(String(converted.dropLast(unfinished))) {
                return .repairNow(range: segment.range, letters: segment.letters)
            }
            return .repairOnCommit(range: segment.range, letters: segment.letters)
        }
        if let last = segments.last,
           last.letters.count >= minimumReadableLength,
           isEligible(last.letters, isEnglishWord: isEnglishWord),
           !leavesLatin(kana(last.letters)) {
            return .suggest(range: last.range, letters: last.letters)
        }
        return nil
    }

    /// Picks the proposal to use for a plan, or nil to leave the input as typed.
    public static func choose(_ proposals: [TypoProposal], for plan: Plan) -> String? {
        let letters = plan.letters
        let ranked = proposals.sorted { $0.score > $1.score }.map(\.correctedInput)
        func isAcceptable(_ candidate: String) -> Bool {
            candidate != letters
                && !candidate.isEmpty
                && candidate.allSatisfy(isRomajiLetter)
                && candidate == candidate.lowercased()
                && abs(candidate.count - letters.count) <= max(2, letters.count / 4)
                && !leavesLatin(kana(candidate))
        }
        switch plan {
        case .repairNow, .repairOnCommit:
            return ranked.first(where: isAcceptable)
        case .suggest:
            // Offer a repair only when the model ranks it above what was typed.
            let typedRank = ranked.firstIndex(of: letters) ?? ranked.endIndex
            return ranked[..<typedRank].first(where: isAcceptable)
        }
    }

    /// Text that was typed as latin on purpose.
    public static func isProtected(_ letters: String, isEnglishWord: (String) -> Bool) -> Bool {
        guard letters == letters.lowercased() else {
            return true // capital letters are never typed by accident on this layout
        }
        // Laughter: "w" or "www" after readable Japanese.
        if letters.hasSuffix("w"), letters.hasSuffix("ww") || !leavesLatin(kana(String(letters.dropLast()))) {
            return true
        }
        if letters.count >= 3, isEnglishWord(letters) {
            return true
        }
        let converted = kana(letters)
        for word in protectedWords {
            var searchStart = letters.startIndex
            while let found = letters.range(of: word, range: searchStart ..< letters.endIndex) {
                // The word must start and end on syllable boundaries, otherwise it is part of Japanese
                // romaji ("ok" in "okane").
                let before = kana(String(letters[..<found.lowerBound]))
                let head = kana(String(letters[..<found.upperBound]))
                let tail = kana(String(letters[found.upperBound...]))
                if !leavesLatin(before), head + tail == converted {
                    return true
                }
                searchStart = letters.index(after: found.lowerBound)
            }
        }
        return false
    }

    private static func isEligible(_ letters: String, isEnglishWord: (String) -> Bool) -> Bool {
        (minimumLength ... maximumLength).contains(letters.count) && !isProtected(letters, isEnglishWord: isEnglishWord)
    }

    private static func segments(of typed: [Character?], from start: Int) -> [Segment] {
        var segments: [Segment] = []
        var begin: Int?
        var letters = ""
        for index in max(0, start) ..< max(start, typed.count) {
            if let character = typed[index], isRomajiLetter(character) {
                begin = begin ?? index
                letters.append(character)
            } else if let first = begin {
                segments.append(Segment(range: first ..< index, letters: letters, isFollowedBySeparator: true))
                begin = nil
                letters = ""
            }
        }
        if let first = begin {
            segments.append(Segment(range: first ..< typed.count, letters: letters, isFollowedBySeparator: false))
        }
        return segments
    }
}
