import Foundation

/// Pure, diacritic-folded fuzzy and substring matcher used as Tier 2 fallback behind FTS5.
///
/// Scoring tiers per query token (highest to lowest):
/// 1. Contiguous substring (with bonus for text prefix or word/camelCase boundary)
/// 2. CamelCase / identifier segment boundary match (e.g. `pm` or `pmod` in `PanelModel`)
/// 3. Damerau-Levenshtein distance 1 typo tolerance (for tokens of length >= 4)
/// 4. Ordered subsequence within a single word/identifier
public struct FuzzyMatcher: Sendable {
    private static let contiguousBaseScore = 1_000
    private static let prefixBonus = 100
    private static let boundaryBonus = 50
    private static let camelBoundaryScore = 700
    private static let typoScore = 400
    private static let subsequenceBaseScore = 200
    private static let fullQueryContiguousBonus = 50

    public init() {}

    /// Scores how well `query` matches `content` and/or `ocrText`.
    /// Returns `nil` when `query` is empty or any whitespace-separated token fails to match.
    public func score(query: String, content: String?, ocrText: String?) -> Int? {
        Self.score(query: query, content: content, ocrText: ocrText)
    }

    /// Scores how well `query` matches `content` and/or `ocrText`.
    /// Returns `nil` when `query` is empty or any whitespace-separated token fails to match.
    public static func score(query: String, content: String?, ocrText: String?) -> Int? {
        let prepared = PreparedQuery(raw: query)
        return prepared.score(content: content, ocrText: ocrText)
    }

    /// Pre-normalized query reused across a batch of candidates during Tier 2 scanning.
    struct PreparedQuery: Sendable {
        let foldedFull: String
        let tokens: [Token]

        struct Token: Sendable {
            let folded: String
            let chars: [Character]
        }

        var isEmpty: Bool { tokens.isEmpty }

        init(raw: String) {
            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            self.foldedFull = FuzzyMatcher.normalize(trimmed)
            self.tokens = trimmed.split(whereSeparator: \.isWhitespace).compactMap { piece in
                let folded = FuzzyMatcher.normalize(String(piece))
                guard !folded.isEmpty else { return nil }
                return Token(folded: folded, chars: Array(folded))
            }
        }

        func score(content: String?, ocrText: String?) -> Int? {
            guard !tokens.isEmpty else { return nil }

            let fields: [PreparedField] = [content, ocrText].compactMap { raw in
                guard let raw, !raw.isEmpty else { return nil }
                return PreparedField(raw: raw)
            }
            guard !fields.isEmpty else { return nil }

            var total = 0
            for token in tokens {
                var bestForToken: Int?
                for field in fields {
                    if let s = field.score(token: token) {
                        if let current = bestForToken {
                            if s > current { bestForToken = s }
                        } else {
                            bestForToken = s
                        }
                    }
                }
                guard let matched = bestForToken else { return nil }
                total += matched
            }

            if tokens.count > 1, !foldedFull.isEmpty {
                if fields.contains(where: { $0.folded.contains(foldedFull) }) {
                    total += FuzzyMatcher.fullQueryContiguousBonus
                }
            }
            return total
        }
    }

    private struct PreparedField {
        let raw: String
        let folded: String
        let words: [Word]

        struct Word {
            let folded: String
            let chars: [Character]
            let segments: [[Character]]
        }

        init(raw: String) {
            self.raw = raw
            self.folded = FuzzyMatcher.normalize(raw)
            let rawWords = raw.split(whereSeparator: \.isWhitespace)
            let foldedWords = folded.split(whereSeparator: \.isWhitespace)
            if rawWords.count == foldedWords.count {
                self.words = zip(rawWords, foldedWords).compactMap { rawWord, foldedWord in
                    guard !foldedWord.isEmpty else { return nil }
                    let foldedStr = String(foldedWord)
                    let segments = FuzzyMatcher.camelSegments(of: rawWord).map(Array.init)
                    return Word(folded: foldedStr, chars: Array(foldedStr), segments: segments)
                }
            } else {
                self.words = rawWords.compactMap { rawWord in
                    let foldedStr = FuzzyMatcher.normalize(String(rawWord))
                    guard !foldedStr.isEmpty else { return nil }
                    let segments = FuzzyMatcher.camelSegments(of: rawWord).map(Array.init)
                    return Word(folded: foldedStr, chars: Array(foldedStr), segments: segments)
                }
            }
        }

        func score(token: PreparedQuery.Token) -> Int? {
            // Tier 1: Contiguous substring
            if let range = folded.range(of: token.folded) {
                if range.lowerBound == folded.startIndex {
                    return FuzzyMatcher.contiguousBaseScore + FuzzyMatcher.prefixBonus
                }
                let startsAtBoundary = words.contains { word in
                    word.folded.hasPrefix(token.folded)
                        || word.segments.contains { seg in
                            seg.count >= token.chars.count
                                && seg.prefix(token.chars.count).elementsEqual(token.chars)
                        }
                }
                return FuzzyMatcher.contiguousBaseScore + (startsAtBoundary ? FuzzyMatcher.boundaryBonus : 0)
            }

            // Tier 2: CamelCase / identifier segment boundary match
            if token.chars.count >= 2 {
                for word in words where word.segments.count >= 2 {
                    if FuzzyMatcher.matchesCamelBoundary(token: token.chars, segments: word.segments) {
                        return FuzzyMatcher.camelBoundaryScore
                    }
                }
            }

            // Tier 3: 1-edit Damerau-Levenshtein typo tolerance (tokens of length >= 4)
            if token.chars.count >= 4 {
                for word in words {
                    if FuzzyMatcher.isWithinOneEdit(token.chars, word.chars) {
                        return FuzzyMatcher.typoScore
                    }
                    for segment in word.segments where segment.count >= 3 {
                        if FuzzyMatcher.isWithinOneEdit(token.chars, segment) {
                            return FuzzyMatcher.typoScore
                        }
                    }
                }
            }

            // Tier 4: Ordered subsequence within a single word/identifier
            if token.chars.count >= 2 {
                var bestSubsequence: Int?
                for word in words where word.chars.count > token.chars.count {
                    if let compactness = FuzzyMatcher.subsequenceCompactness(token: token.chars, in: word.chars) {
                        let candidate = FuzzyMatcher.subsequenceBaseScore + compactness
                        if let current = bestSubsequence {
                            if candidate > current { bestSubsequence = candidate }
                        } else {
                            bestSubsequence = candidate
                        }
                    }
                }
                if let bestSubsequence { return bestSubsequence }
            }

            return nil
        }
    }

    static func normalize(_ text: String) -> String {
        if text.utf8.allSatisfy({ $0 < 128 }) {
            var bytes = Array(text.utf8)
            var changed = false
            for idx in bytes.indices where bytes[idx] >= 65 && bytes[idx] <= 90 {
                bytes[idx] &+= 32
                changed = true
            }
            return changed ? String(decoding: bytes, as: UTF8.self) : text
        }
        return text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
    }

    /// Splits a raw whitespace-free token into normalized camelCase and punctuation-delimited segments.
    /// Examples: `"PanelModel"` -> `["panel", "model"]`, `"URLSession"` -> `["url", "session"]`,
    /// `"my_clip-id"` -> `["my", "clip", "id"]`.
    static func camelSegments(of rawWord: Substring) -> [String] {
        let chars = Array(rawWord)
        guard !chars.isEmpty else { return [] }

        var segments: [String] = []
        var current: [Character] = []

        func flush() {
            guard !current.isEmpty else { return }
            let normalized = normalize(String(current))
            if !normalized.isEmpty { segments.append(normalized) }
            current.removeAll(keepingCapacity: true)
        }

        for index in chars.indices {
            let ch = chars[index]
            if !ch.isLetter && !ch.isNumber {
                flush()
                continue
            }
            if !current.isEmpty, let prev = current.last {
                let prevIsLowerOrDigit = prev.isLowercase || prev.isNumber
                let startsNewCamel = prevIsLowerOrDigit && ch.isUppercase
                let endsAcronym =
                    prev.isUppercase && ch.isUppercase
                    && index + 1 < chars.count && chars[index + 1].isLowercase
                if startsNewCamel || endsAcronym {
                    flush()
                }
            }
            current.append(ch)
        }
        flush()
        return segments
    }

    /// Matches `token` across the starts of at least two ordered segments of an identifier.
    private static func matchesCamelBoundary(token: [Character], segments: [[Character]]) -> Bool {
        guard segments.count >= 2, segments.count <= 16, token.count <= 32 else { return false }

        func dfs(tokenIndex: Int, segmentIndex: Int, matchedSegments: Int) -> Bool {
            if tokenIndex == token.count {
                return matchedSegments >= 2
            }
            guard segmentIndex < segments.count else { return false }

            let segment = segments[segmentIndex]
            if !segment.isEmpty, segment[0] == token[tokenIndex] {
                var matchedLen = 0
                let maxLen = min(segment.count, token.count - tokenIndex)
                while matchedLen < maxLen, segment[matchedLen] == token[tokenIndex + matchedLen] {
                    matchedLen += 1
                }
                for len in stride(from: matchedLen, through: 1, by: -1) {
                    if dfs(
                        tokenIndex: tokenIndex + len,
                        segmentIndex: segmentIndex + 1,
                        matchedSegments: matchedSegments + 1
                    ) {
                        return true
                    }
                }
            }

            return dfs(tokenIndex: tokenIndex, segmentIndex: segmentIndex + 1, matchedSegments: matchedSegments)
        }

        return dfs(tokenIndex: 0, segmentIndex: 0, matchedSegments: 0)
    }

    /// Exact O(n) check for Damerau-Levenshtein distance <= 1 (substitution, insertion, deletion,
    /// or adjacent transposition).
    static func isWithinOneEdit(_ a: [Character], _ b: [Character]) -> Bool {
        let m = a.count
        let n = b.count
        if abs(m - n) > 1 { return false }

        var i = 0
        let minLen = min(m, n)
        while i < minLen, a[i] == b[i] {
            i += 1
        }
        if i == minLen {
            return true
        }

        if m == n {
            // Substitution at i
            if suffixesEqual(a, from: i + 1, b, from: i + 1) {
                return true
            }
            // Adjacent transposition at (i, i + 1)
            if i + 1 < m, a[i] == b[i + 1], a[i + 1] == b[i] {
                return suffixesEqual(a, from: i + 2, b, from: i + 2)
            }
            return false
        } else if m == n + 1 {
            // Deletion from a at i
            return suffixesEqual(a, from: i + 1, b, from: i)
        } else {
            // Insertion into a at i (deletion from b at i)
            return suffixesEqual(a, from: i, b, from: i + 1)
        }
    }

    private static func suffixesEqual(_ a: [Character], from aStart: Int, _ b: [Character], from bStart: Int) -> Bool {
        let aRem = a.count - aStart
        let bRem = b.count - bStart
        guard aRem == bRem else { return false }
        for offset in 0..<aRem {
            if a[aStart + offset] != b[bStart + offset] { return false }
        }
        return true
    }

    /// Returns a compactness bonus in `0..<50` if `token` is an ordered subsequence of `word`,
    /// or `nil` if it is not.
    private static func subsequenceCompactness(token: [Character], in word: [Character]) -> Int? {
        var tokenIndex = 0
        var firstMatch: Int?
        var lastMatch = 0

        for wordIndex in word.indices {
            if word[wordIndex] == token[tokenIndex] {
                if firstMatch == nil { firstMatch = wordIndex }
                lastMatch = wordIndex
                tokenIndex += 1
                if tokenIndex == token.count {
                    let span = lastMatch - (firstMatch ?? 0) + 1
                    return min(49, (token.count * 49) / max(span, 1))
                }
            }
        }
        return nil
    }
}
