import Foundation

/// Reads a size out of a tool's output.
public enum CommandSizeParser {
    /// The size in `output`.
    ///
    /// JSON output, either one object per line or an array of objects: the objects whose fields equal
    /// `filter` are selected and their `field` values summed. Text output: the size after `field:` on
    /// the first line that starts with it, or the first size anywhere when `field` is nil.
    /// Returns nil when no size can be found.
    public static func size(in output: String, field: String?, filter: [String: String]?) -> Int64? {
        if let objects = jsonObjects(output) {
            guard let field else { return nil }
            let selected = objects.filter { object in
                (filter ?? [:]).allSatisfy { key, value in object[key].map(stringValue) == value }
            }
            guard !selected.isEmpty else { return nil }
            var total: Int64 = 0
            for object in selected {
                guard let raw = object[field] else { return nil }
                if let number = raw as? NSNumber, !(raw is String) {
                    total += number.int64Value
                } else if let size = ByteSize.first(in: stringValue(raw)) {
                    total += size
                } else {
                    return nil
                }
            }
            return total
        }
        guard let field else { return ByteSize.first(in: output) }
        for line in output.split(whereSeparator: \.isNewline) {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            guard trimmed.hasPrefix(field) else { continue }
            let rest = trimmed.dropFirst(field.count).trimmingCharacters(in: .whitespaces)
            guard rest.hasPrefix(":") else { continue }
            return ByteSize.first(in: String(rest.dropFirst()))
        }
        return nil
    }

    /// Every string stored under `field` in JSON `output`, at any depth, in the order found.
    /// Nil when the output is not one JSON value. An empty list means the tool listed nothing.
    public static func paths(in output: String, field: String) -> [String]? {
        let trimmed = output.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let value = try? JSONSerialization.jsonObject(with: Data(trimmed.utf8)) else { return nil }
        guard value is [String: Any] || value is [Any] else { return nil }
        var found: [String] = []
        func walk(_ value: Any) {
            if let object = value as? [String: Any] {
                for key in object.keys.sorted() {
                    if key == field, let path = object[key] as? String { found.append(path) } else if let child = object[key] { walk(child) }
                }
            } else if let array = value as? [Any] {
                array.forEach(walk)
            }
        }
        walk(value)
        return found
    }

    private static func jsonObjects(_ output: String) -> [[String: Any]]? {
        let trimmed = output.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let first = trimmed.first, first == "[" || first == "{" else { return nil }
        if first == "[" {
            guard let array = try? JSONSerialization.jsonObject(with: Data(trimmed.utf8)) as? [[String: Any]] else {
                return nil
            }
            return array
        }
        if let single = try? JSONSerialization.jsonObject(with: Data(trimmed.utf8)) as? [String: Any] {
            return [single]
        }
        var objects: [[String: Any]] = []
        for line in trimmed.split(whereSeparator: \.isNewline) where !line.allSatisfy(\.isWhitespace) {
            guard let object = try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any] else {
                return nil
            }
            objects.append(object)
        }
        return objects
    }

    private static func stringValue(_ value: Any) -> String {
        if let string = value as? String { return string }
        return String(describing: value)
    }
}
