import Foundation

/// Parses human readable sizes such as `500MB`, `3.972GB` or `12 KiB`.
///
/// `kB`, `MB`, `GB` and `TB` are decimal (powers of 1000), the way Finder and most tools print them.
/// `KiB`, `MiB`, `GiB` and `TiB` are binary. A number without a unit is bytes.
public enum ByteSize {
    private static let units: [String: Double] = [
        "b": 1,
        "k": 1e3, "kb": 1e3,
        "m": 1e6, "mb": 1e6,
        "g": 1e9, "gb": 1e9,
        "t": 1e12, "tb": 1e12,
        "kib": 1024, "mib": 1_048_576, "gib": 1_073_741_824, "tib": 1_099_511_627_776,
    ]

    /// Parses a whole string. Returns nil when it is not exactly one size.
    public static func parse(_ text: String) -> Int64? {
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        let numberPart = trimmed.prefix { $0.isASCII && ($0.isNumber || $0 == ".") }
        guard !numberPart.isEmpty, numberPart.filter({ $0 == "." }).count <= 1,
            let value = Double(numberPart), value.isFinite
        else { return nil }
        let unitPart = trimmed.dropFirst(numberPart.count).trimmingCharacters(in: .whitespaces).lowercased()
        let factor: Double
        if unitPart.isEmpty {
            factor = 1
        } else if let known = units[unitPart] {
            factor = known
        } else {
            return nil
        }
        let bytes = (value * factor).rounded()
        guard bytes < Double(Int64.max) else { return nil }
        return Int64(bytes)
    }

    /// Finds the first size in free text, such as `3.972GB` in `3.972GB (52%)` or `1.2 GB` in `Total: 1.2 GB`.
    /// A bare number counts only when nothing better is found.
    public static func first(in text: String) -> Int64? {
        let separators = CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: ":,;()[]{}\"'="))
        let tokens = text.components(separatedBy: separators).filter { !$0.isEmpty }
        var bareNumber: Int64?
        for (index, token) in tokens.enumerated() {
            guard let size = parse(token) else { continue }
            let hasUnit = token.contains { $0.isLetter }
            if hasUnit { return size }
            if index + 1 < tokens.count, let withUnit = parse(token + tokens[index + 1]) {
                return withUnit
            }
            if bareNumber == nil { bareNumber = size }
        }
        return bareNumber
    }
}
