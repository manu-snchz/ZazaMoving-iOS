import Foundation

/// Minúsculas, sin tildes ni signos: "Pza. La Ermita" y "pza la ermita" se comparan igual.
public enum TextNormalizer {
    public static func normalize(_ text: String) -> String {
        let folded = text.lowercased().folding(options: [.diacriticInsensitive], locale: nil)
        var result = ""
        var lastWasSpace = true
        for scalar in folded.unicodeScalars {
            let isAlnum = (scalar.value >= 97 && scalar.value <= 122) || (scalar.value >= 48 && scalar.value <= 57)
            if isAlnum {
                result.unicodeScalars.append(scalar)
                lastWasSpace = false
            } else if !lastWasSpace {
                result.append(" ")
                lastWasSpace = true
            }
        }
        return result.trimmingCharacters(in: .whitespaces)
    }
}

/// Utilidades de expresiones regulares sobre `NSRegularExpression`.
enum Rx {
    static func make(_ pattern: String, dotAll: Bool = false, ignoreCase: Bool = false) -> NSRegularExpression {
        var options: NSRegularExpression.Options = []
        if dotAll { options.insert(.dotMatchesLineSeparators) }
        if ignoreCase { options.insert(.caseInsensitive) }
        // Los patrones son constantes del código: si no compilan es un error de programación.
        return try! NSRegularExpression(pattern: pattern, options: options)
    }

    static func groups(_ match: NSTextCheckingResult, in text: String) -> [String] {
        let ns = text as NSString
        return (0..<match.numberOfRanges).map { index in
            let range = match.range(at: index)
            return range.location == NSNotFound ? "" : ns.substring(with: range)
        }
    }

    static func first(_ regex: NSRegularExpression, in text: String) -> [String]? {
        let range = NSRange(location: 0, length: (text as NSString).length)
        guard let match = regex.firstMatch(in: text, options: [], range: range) else { return nil }
        return groups(match, in: text)
    }

    static func all(_ regex: NSRegularExpression, in text: String) -> [[String]] {
        let range = NSRange(location: 0, length: (text as NSString).length)
        return regex.matches(in: text, options: [], range: range).map { groups($0, in: text) }
    }

    static func matches(_ regex: NSRegularExpression, _ text: String) -> Bool {
        first(regex, in: text) != nil
    }

    /// Sustituye todas las coincidencias (`$1`… en la plantilla).
    static func replace(_ pattern: String, in text: String, with template: String, dotAll: Bool = false, ignoreCase: Bool = false) -> String {
        replace(make(pattern, dotAll: dotAll, ignoreCase: ignoreCase), in: text, with: template)
    }

    static func replace(_ regex: NSRegularExpression, in text: String, with template: String) -> String {
        let range = NSRange(location: 0, length: (text as NSString).length)
        return regex.stringByReplacingMatches(in: text, options: [], range: range, withTemplate: template)
    }
}
