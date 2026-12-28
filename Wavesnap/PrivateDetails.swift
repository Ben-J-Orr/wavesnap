import CoreGraphics
import Foundation
import Vision

/// Reads the words in a picture, and finds the ones that shouldn't be shared. All of it happens on
/// this Mac, with the text recognition that is part of macOS.
enum PrivateDetails {
    enum Kind: String, CaseIterable, Identifiable {
        case email, card, address, key
        var id: String { rawValue }

        var name: String {
            switch self {
            case .email: "Email addresses"
            case .card: "Card numbers"
            case .address: "IP addresses"
            case .key: "Passwords and keys"
            }
        }
    }

    // MARK: In text

    /// The private parts of a line of text.
    static func find(_ kinds: Set<Kind>, in line: String) -> [Range<String.Index>] {
        var found: [Range<String.Index>] = []
        if kinds.contains(.email) { found += matches(email, line) }
        if kinds.contains(.card) { found += matches(card, line).filter { isCard(line[$0]) } }
        if kinds.contains(.address) { found += matches(v4, line) + matches(v6, line) }
        if kinds.contains(.key) {
            found += matches(knownKey, line) + matches(secret, line, group: 1) + matches(secret, line, group: 2) + matches(secret, line, group: 3)
            found += matches(bearer, line, group: 1) + matches(signInAddress, line, group: 1)
            found += matches(longWord, line).filter { isRandom(line[$0]) }
        }
        // Overlapping finds become one.
        return found.sorted { $0.lowerBound < $1.lowerBound }.reduce(into: []) { all, next in
            if let last = all.last, next.lowerBound <= last.upperBound {
                all[all.count - 1] = last.lowerBound..<max(last.upperBound, next.upperBound)
            } else {
                all.append(next)
            }
        }
    }

    private static func pattern(_ text: String) -> NSRegularExpression { try! NSRegularExpression(pattern: text) }

    // Reading a picture sometimes puts a space beside the @.
    private static let email = pattern(#"[A-Za-z0-9._%+\-]+ ?@ ?[A-Za-z0-9\-]+(?:\.[A-Za-z0-9\-]+)*\.[A-Za-z]{2,}"#)
    private static let card = pattern(#"(?<![\d.])\d(?:[ \-]?\d){12,18}(?![\d.])"#)
    private static let v4 = pattern(#"(?<![\d.])(?:(?:25[0-5]|2[0-4]\d|1?\d?\d)\.){3}(?:25[0-5]|2[0-4]\d|1?\d?\d)(?![\d.]*\d)"#)
    private static let v6 = pattern(#"(?<![0-9A-Fa-f:])(?:(?:[0-9A-Fa-f]{1,4}:){4,7}[0-9A-Fa-f]{1,4}|(?:[0-9A-Fa-f]{1,4}:){1,6}(?::[0-9A-Fa-f]{1,4}){1,6})(?![0-9A-Fa-f:])"#)
    private static let knownKey = pattern(
        #"(?:sk-|pk-|[srp]k_(?:live|test)_|gh[pousr]_|github_pat_|glpat-|xox[abeprs]-|AKIA|ASIA|AIza|ya29\.|eyJ|SG\.|hf_|npm_|shpat_)[A-Za-z0-9_\-.]{10,}"#)
    // The label may be part of a longer name: DB_PASS, SECRET_KEY, "accessToken". What follows is
    // hidden up to the closing quote; after a colon, where people write whole phrases, to the end
    // of the line; and after an equals sign up to the first space.
    private static let secret = pattern(
        #"(?i)(?:password|passcode|passphrase|(?<![A-Za-z])(?:pass|passwd|pwd)|secret|token|(?:api|access|private|signing|encryption)[ _\-]?key)"#
            + #"(?:key)?(?:[_\-][A-Za-z0-9_\-]*)?["'“”‘’]?\s*(?:[:=]\s*["“”]([^"“”]{4,})|:\s*([^\s"“”].{2,}\S)|=\s*(\S{4,}))"#)
    private static let bearer = pattern(#"(?i)\bbearer\s+([A-Za-z0-9._~+/=\-]{8,})"#)
    /// The password in postgres://name:password@host.
    private static let signInAddress = pattern(#"://[^\s/:@]*:([^\s/@]+)@"#)
    private static let longWord = pattern(#"(?<![A-Za-z0-9_\-+/=])[A-Za-z0-9_\-+/=]{24,}(?![A-Za-z0-9_\-+/=])"#)

    private static func matches(_ pattern: NSRegularExpression, _ line: String, group: Int = 0) -> [Range<String.Index>] {
        pattern.matches(in: line, range: NSRange(line.startIndex..., in: line)).compactMap { Range($0.range(at: group), in: line) }
    }

    /// Card numbers carry a check digit. Four groups of four count even if it's wrong, since one
    /// digit may have been misread.
    private static func isCard(_ text: Substring) -> Bool {
        let groups = text.split { $0 == " " || $0 == "-" }.map(\.count)
        if groups == [4, 4, 4, 4] || groups == [4, 6, 5] { return true }
        let digits = text.compactMap(\.wholeNumberValue)
        let sum = digits.reversed().enumerated().reduce(0) { sum, next in
            let (place, digit) = next
            return sum + (place % 2 == 0 ? digit : digit * 2 > 9 ? digit * 2 - 9 : digit * 2)
        }
        return sum % 10 == 0 && Set(digits).count > 1
    }

    /// Long words that look made by a machine: letters and digits all mixed up. A web address's
    /// "a-long-list-of-words-2026" isn't one.
    private static func isRandom(_ text: Substring) -> Bool {
        let digits = text.filter(\.isNumber).count, letters = text.filter(\.isLetter).count
        guard digits >= 4, letters >= 4 else { return false }
        var changes = 0
        for (one, two) in zip(text, text.dropFirst()) where one.isNumber != two.isNumber || (one.isLetter && two.isLetter && one.isUppercase != two.isUppercase) {
            changes += 1
        }
        return Double(changes) / Double(text.count) > 0.2
    }

    // MARK: In pictures

    /// Where the private details are, in the picture's pixels from its top left.
    static func find(_ kinds: Set<Kind>, in picture: CGImage) async throws -> [CGRect] {
        guard !kinds.isEmpty else { return [] }
        let size = CGSize(width: picture.width, height: picture.height)
        return try await read(picture, correcting: false).flatMap { line -> [CGRect] in
            find(kinds, in: line.string).compactMap { range in
                guard let box = try? line.boundingBox(for: range)?.boundingBox else { return nil }
                let area = CGRect(x: box.minX * size.width, y: (1 - box.maxY) * size.height,
                                  width: box.width * size.width, height: box.height * size.height)
                // The box follows the letters closely: a little more, so no edge of one peeps out.
                return area.insetBy(dx: -area.height * 0.12, dy: -area.height * 0.1)
                    .intersection(CGRect(origin: .zero, size: size)).integral
            }
        }
    }

    /// All the words in the picture, line by line from the top.
    static func text(in picture: CGImage) async throws -> String {
        try await read(picture, correcting: true).map(\.string).joined(separator: "\n")
    }

    private static func read(_ picture: CGImage, correcting: Bool) async throws -> [VNRecognizedText] {
        try await Task.detached(priority: .userInitiated) {
            let request = VNRecognizeTextRequest()
            request.recognitionLevel = .accurate
            // Correcting spelling helps with prose and does harm to keys and addresses.
            request.usesLanguageCorrection = correcting
            request.automaticallyDetectsLanguage = true
            try VNImageRequestHandler(cgImage: picture).perform([request])
            return (request.results ?? []).compactMap { $0.topCandidates(1).first }
        }.value
    }
}
