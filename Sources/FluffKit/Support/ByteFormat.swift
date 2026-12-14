import Foundation

/// Formats byte counts the way the app shows them.
///
/// Decimal units, as Finder uses: 1 KB is 1000 bytes. Below 100 of a unit the value keeps
/// one decimal (`1.7 GB`, `14.0 GB`), from 100 up it is a whole number (`460 GB`).
/// The output does not depend on the user's locale, so the UI and the CLI read the same.
public enum ByteFormat {
    private static let units = ["KB", "MB", "GB", "TB", "PB", "EB"]

    /// `0 bytes`, `1 byte`, `999 bytes`, `1.0 KB`, `72.4 GB`, `460 GB`.
    /// Negative values get a leading minus sign.
    public static func string(_ bytes: Int64) -> String {
        if bytes < 0 {
            // Int64.min has no positive counterpart, so work on the magnitude as UInt64.
            return "-" + format(magnitude: bytes.magnitude)
        }
        return format(magnitude: UInt64(bytes))
    }

    /// Like `string(_:)`, with a `+` in front of positive values. For growth figures.
    public static func signedString(_ bytes: Int64) -> String {
        bytes > 0 ? "+" + string(bytes) : string(bytes)
    }

    private static func format(magnitude: UInt64) -> String {
        if magnitude < 1000 {
            return magnitude == 1 ? "1 byte" : "\(magnitude) bytes"
        }
        var value = Double(magnitude) / 1000
        var unitIndex = 0
        while unitIndex < units.count - 1, rounded(value) >= 1000 {
            value /= 1000
            unitIndex += 1
        }
        let shown = rounded(value)
        let number = shown < 100
            ? String(format: "%.1f", locale: Locale(identifier: "en_US_POSIX"), shown)
            : String(Int64(shown.rounded()))
        return "\(number) \(units[unitIndex])"
    }

    /// The value as it will be printed: one decimal below 100, whole from 100 up.
    private static func rounded(_ value: Double) -> Double {
        let oneDecimal = (value * 10).rounded() / 10
        return oneDecimal < 100 ? oneDecimal : value.rounded()
    }
}
