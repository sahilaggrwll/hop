import Foundation

/// A login or payment code found in a notification.
public struct OneTimeCode: Equatable {
    public let code: String
    /// The same text with every number that could be the code covered up.
    public let hidden: String

    // Said near a code, in the languages these messages usually come in.
    private static let hint = try! NSRegularExpression(
        pattern: #"\b(otp|one[- ]?time|pass ?code|code|verif\w*|2fa|tan|pin|c[oó]digo|codice|kod|कोड|ओटीपी)\b"#,
        options: .caseInsensitive)
    // 4 to 8 digits, 123-456, G-123456, or a mix like 7KX2P9. Not part of a longer number,
    // a price, a time or a date.
    private static let number = try! NSRegularExpression(
        pattern: #"(?<![\w.,:/+*₹$€£-])(?:[A-Z]{1,3}-)?(\d{3}[- ]\d{3}|\d{4,8}|(?=[A-Z0-9]*\d)(?=[A-Z0-9]*[A-Z])[A-Z0-9]{5,8})(?![\w/:]|[.,]\d|-\d)"#)
    // What comes just before an amount or an account number.
    private static let other = try! NSRegularExpression(
        pattern: #"(\b(rs\.?|inr|usd|eur|gbp|ending( in| with)?|a/c( no\.?)?|acct|account|card( no\.?)?)|[x*]{2,})\s*$"#,
        options: .caseInsensitive)

    public init?(in text: String) {
        let all = NSRange(text.startIndex..., in: text)
        let hints = Self.hint.matches(in: text, range: all).map(\.range)
        guard !hints.isEmpty else { return nil }
        let string = text as NSString
        let numbers = Self.number.matches(in: text, range: all).map { $0.range(at: 1) }.filter {
            Self.other.firstMatch(in: string.substring(to: $0.location), range: NSRange(location: 0, length: $0.location)) == nil
        }
        // The code is the number closest to a word like "code".
        func distance(_ range: NSRange) -> Int {
            hints.map { max(range.location - NSMaxRange($0), $0.location - NSMaxRange(range), 0) }.min()!
        }
        guard let best = numbers.min(by: { distance($0) < distance($1) }) else { return nil }
        code = string.substring(with: best).filter { $0 != " " && $0 != "-" }
        let covered = NSMutableString(string: text)
        for range in numbers.reversed() {
            covered.replaceCharacters(in: range, with: String(repeating: "•", count: 6))
        }
        hidden = covered as String
    }
}
