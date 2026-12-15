import Foundation
import PanoStore

/// Detects secrets in a copied string so they get the short retention rule and are masked
/// in the list (docs/03-data-model.md). Runs over the text form only, before the row is written.
///
/// A heuristic on purpose: a false positive means "this expired sooner than you expected", a
/// false negative means a key sits in the database for a month. The trade favours over-detection.
public enum SensitiveScanner {
    public static func classify(_ text: String?) -> Clip.Sensitivity {
        guard let text, !text.isEmpty else { return .none }
        let sample = bounded(text)

        if looksLikeAPIKey(sample) || looksLikeJWT(sample) {
            return .secret
        }
        if containsPEMPrivateKey(sample) || containsCredentialedURI(sample) {
            return .secret
        }
        if containsPaymentCard(sample) || containsIBAN(sample) {
            return .financial
        }
        return .none
    }

    // MARK: API keys

    /// Known prefixes plus a length/charset sanity check on each extracted token, so a sentence
    /// mentioning "sk-" does not trip it while exports, headers, and `.env` lines still match.
    static func looksLikeAPIKey(_ text: String) -> Bool {
        candidateTokens(in: text).contains(where: isAPIKeyToken)
    }

    private static func isAPIKeyToken(_ token: Substring) -> Bool {
        let prefixes = [
            "sk-", "sk_", "pk_", "rk_", "ghp_", "gho_", "ghu_", "ghs_", "github_pat_",
            "xoxb-", "xoxp-", "xoxa-", "AKIA", "ASIA", "AIza", "ya29.", "glpat-",
        ]
        for prefix in prefixes where token.hasPrefix(prefix) {
            let body = token.dropFirst(prefix.count)
            let ok = body.count >= 12 && body.allSatisfy { $0.isLetter || $0.isNumber || $0 == "_" || $0 == "-" }
            if ok { return true }
        }
        return false
    }

    // MARK: JWT

    /// Three base64url segments separated by dots, the first decoding to a JSON object with "alg".
    static func looksLikeJWT(_ text: String) -> Bool {
        candidateTokens(in: text).contains(where: isJWTToken)
    }

    private static func isJWTToken(_ token: Substring) -> Bool {
        let parts = token.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 3, parts.allSatisfy({ !$0.isEmpty }) else { return false }
        guard let header = base64urlDecode(String(parts[0])),
            let json = try? JSONSerialization.jsonObject(with: header) as? [String: Any]
        else { return false }
        return json["alg"] != nil
    }

    // MARK: PEM private keys & credentialed URIs

    static func containsPEMPrivateKey(_ text: String) -> Bool {
        guard let regex = pemPrivateKeyRegex else { return false }
        let range = NSRange(text.startIndex..., in: text)
        return regex.firstMatch(in: text, range: range) != nil
    }

    static func containsCredentialedURI(_ text: String) -> Bool {
        guard let regex = credentialedURIRegex else { return false }
        let range = NSRange(text.startIndex..., in: text)
        return regex.firstMatch(in: text, range: range) != nil
    }

    // MARK: Payment cards

    /// Bounded 13–19 digit run (single spaces or dashes allowed as separators) passing Luhn.
    static func containsPaymentCard(_ text: String) -> Bool {
        guard let regex = paymentCardRegex else { return false }
        let range = NSRange(text.startIndex..., in: text)
        let ibanRanges = ibanRegex?.matches(in: text, range: range).map(\.range) ?? []
        for match in regex.matches(in: text, range: range) {
            if ibanRanges.contains(where: { NSIntersectionRange($0, match.range).length > 0 }) {
                continue
            }
            guard let matchRange = Range(match.range, in: text) else { continue }
            let digits = String(text[matchRange].filter(\.isNumber))
            guard (13...19).contains(digits.count) else { continue }
            if luhnValid(digits) { return true }
        }
        return false
    }

    static func luhnValid(_ digits: String) -> Bool {
        var sum = 0
        for (offset, char) in digits.reversed().enumerated() {
            guard let d = char.wholeNumberValue else { return false }
            if offset.isMultiple(of: 2) {
                sum += d
            } else {
                let doubled = d * 2
                sum += doubled > 9 ? doubled - 9 : doubled
            }
        }
        return sum % 10 == 0
    }

    // MARK: IBAN

    /// Two-letter country code, a length matching the country's table, and a mod-97 checksum of 1.
    static func containsIBAN(_ text: String) -> Bool {
        guard let regex = ibanRegex else { return false }
        let range = NSRange(text.startIndex..., in: text)
        for match in regex.matches(in: text, range: range) {
            guard let matchRange = Range(match.range, in: text) else { continue }
            let span = text[matchRange]
            let country = String(span.prefix(2)).uppercased()
            guard let expected = ibanLengths[country],
                let candidate = extractBoundedIBAN(from: span, expectedLength: expected)
            else { continue }
            if ibanMod97(candidate) == 1 { return true }
        }
        return false
    }

    private static func extractBoundedIBAN(from span: Substring, expectedLength: Int) -> String? {
        var normalized = ""
        normalized.reserveCapacity(expectedLength)
        var index = span.startIndex
        while index < span.endIndex && normalized.count < expectedLength {
            let char = span[index]
            if char.isLetter || char.isNumber {
                normalized.append(char.uppercased())
            }
            index = span.index(after: index)
        }
        guard normalized.count == expectedLength else { return nil }
        if index < span.endIndex {
            let next = span[index]
            if next.isLetter || next.isNumber { return nil }
        }
        return normalized
    }

    static func ibanMod97(_ iban: String) -> Int {
        let rearranged = iban.dropFirst(4) + iban.prefix(4)
        var remainder = 0
        for char in rearranged {
            let value: Int
            if let digit = char.wholeNumberValue, char.isNumber {
                value = digit
            } else if let ascii = char.asciiValue, char.isLetter {
                value = Int(ascii - 65) + 10  // A=10 … Z=35
            } else {
                return -1
            }
            for d in "\(value)" { remainder = (remainder * 10 + (d.wholeNumberValue ?? 0)) % 97 }
        }
        return remainder
    }

    private static let ibanLengths: [String: Int] = [
        "TR": 26, "DE": 22, "GB": 22, "FR": 27, "NL": 18, "ES": 24, "IT": 27,
        "CH": 21, "BE": 16, "AT": 20, "IE": 22, "PT": 25, "PL": 28, "SE": 24,
    ]

    // MARK: helpers

    private static let maxScanLength = 65_536

    private static let paymentCardRegex = try? NSRegularExpression(
        pattern: #"(?<![0-9A-Za-z])(?:\d[ -]?){12,18}\d(?![0-9A-Za-z])"#
    )

    private static let ibanRegex = try? NSRegularExpression(
        pattern: #"(?<![0-9A-Za-z])(?:TR|DE|GB|FR|NL|ES|IT|CH|BE|AT|IE|PT|PL|SE)\d{2}"#
            + #"(?:[ -]?[0-9A-Za-z]){12,30}(?![0-9A-Za-z])"#,
        options: .caseInsensitive
    )

    private static let pemPrivateKeyRegex = try? NSRegularExpression(
        pattern: #"-----BEGIN [A-Z0-9 ]{0,40}PRIVATE KEY-----"#
    )

    private static let credentialedURIRegex = try? NSRegularExpression(
        pattern: #"[a-zA-Z][a-zA-Z0-9+.-]{0,31}://[^/\s:@]+:[^/\s@]+@[^\s/]"#
    )

    private static let tokenDelimiters: Set<Character> = [
        "=", ":", "\"", "'", "`", "(", ")", "[", "]", "{", "}", "<", ">", ",", ";",
    ]

    private static func bounded(_ text: String) -> String {
        guard text.utf8.count > maxScanLength else { return text }
        return String(text.prefix(maxScanLength))
    }

    private static func candidateTokens(in text: String) -> [Substring] {
        text.split(whereSeparator: { $0.isWhitespace || tokenDelimiters.contains($0) })
    }

    private static func base64urlDecode(_ s: String) -> Data? {
        var b = s.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        while b.count % 4 != 0 { b += "=" }
        return Data(base64Encoded: b)
    }
}
