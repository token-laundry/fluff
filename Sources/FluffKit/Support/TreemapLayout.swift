import CoreGraphics

/// Squarified treemap layout (Bruls, Huizing, van Wijk). A pure function: sizes and a rectangle
/// in, one rectangle per tile out. Used by the Explore screen.
///
/// - Every tile's area is proportional to its size, and the tiles together fill the rectangle.
/// - Tiles never overlap. The last tile of each row and the last row take what is left, so
///   floating point drift does not leave gaps.
/// - Zero and negative sizes get no tile.
/// - Items whose tile would be smaller than `minimumArea` are merged into one "other" tile, so
///   a folder with thousands of tiny files costs one tile, not thousands.
public enum TreemapLayout {
    /// One rectangle of the layout.
    public struct Tile: Sendable, Equatable {
        /// What the tile stands for.
        public enum Content: Sendable, Equatable {
            /// The item at this index of the input.
            case item(Int)
            /// Several small items merged into one tile, by index into the input, largest first.
            case other([Int])
        }

        public let content: Content
        public let rect: CGRect
        /// The item's size, or the sum of the merged items.
        public let size: Int64

        public init(content: Content, rect: CGRect, size: Int64) {
            self.content = content
            self.rect = rect
            self.size = size
        }

        /// The input index for a single item, nil for the "other" tile.
        public var index: Int? {
            if case .item(let index) = content { return index }
            return nil
        }
    }

    /// Lays out `sizes` in `rect`.
    ///
    /// - Parameters:
    ///   - sizes: One size per item, in any order. The result refers to items by index.
    ///   - rect: The area to fill.
    ///   - minimumArea: Items whose tile would be smaller than this (in the units of `rect`,
    ///     squared) are merged into one "other" tile. A lone small item keeps its own tile.
    ///   - keepLargest: How many of the largest items keep their own tile even when they are
    ///     under `minimumArea`, so a folder of many equal small items does not become one tile.
    ///   - keptMinimumArea: The smallest tile one of those kept items may have. Below it the
    ///     item is merged after all, so one huge item does not leave a row of slivers.
    /// - Returns: Tiles from largest to smallest, the "other" tile placed by its total size.
    ///   Empty when nothing has a positive size or `rect` has no area.
    public static func squarify(
        sizes: [Int64], in rect: CGRect, minimumArea: Double = 0, keepLargest: Int = 0, keptMinimumArea: Double = 0
    ) -> [Tile] {
        let bounds = rect.standardized
        let boundsArea = Double(bounds.width) * Double(bounds.height)
        guard boundsArea > 0, boundsArea.isFinite else { return [] }

        var total = 0.0
        for size in sizes where size > 0 { total += Double(size) }
        guard total > 0 else { return [] }

        // Split first, sort after: a folder of very many tiny items is then one pass, and
        // only what gets a tile of its own is sorted. Largest first, ties by input order.
        let areaPerUnit = boundsArea / total
        func largerFirst(_ a: Int, _ b: Int) -> Bool { sizes[a] != sizes[b] ? sizes[a] > sizes[b] : a < b }
        var large: [Int] = []
        var small: [Int] = []
        for index in sizes.indices where sizes[index] > 0 {
            if Double(sizes[index]) * areaPerUnit < minimumArea {
                small.append(index)
            } else {
                large.append(index)
            }
        }
        large.sort(by: largerFirst)

        // The largest of the small ones keep a tile while fewer than `keepLargest` have one.
        // Every large item ranks before every small one, so only the rest of the quota is open.
        let open = keepLargest - large.count
        if open > 0, !small.isEmpty {
            var candidates = small.filter { Double(sizes[$0]) * areaPerUnit >= keptMinimumArea }
            if candidates.count > open {
                candidates.sort(by: largerFirst)
                candidates.removeSubrange(open...)
            } else {
                candidates.sort(by: largerFirst)
            }
            if !candidates.isEmpty {
                let kept = Set(candidates)
                small.removeAll { kept.contains($0) }
                large += candidates
            }
        }
        var entries: [(content: Tile.Content, size: Int64)] = large.map { (.item($0), sizes[$0]) }
        if small.count == 1 {
            entries.append((.item(small[0]), sizes[small[0]]))
        } else if small.count > 1 {
            let merged = small.reduce(Int64(0)) { $0 + sizes[$1] }
            let at = entries.firstIndex { $0.size < merged } ?? entries.count
            entries.insert((.other(small), merged), at: at)
        }

        let areas = entries.map { Double($0.size) * areaPerUnit }
        let rects = squarify(areas: areas, in: bounds)
        return zip(entries, rects).map { Tile(content: $0.content, rect: $1, size: $0.size) }
    }

    // MARK: Private

    /// Lays out areas that sum to the area of `bounds`, largest first.
    private static func squarify(areas: [Double], in bounds: CGRect) -> [CGRect] {
        var result: [CGRect] = []
        result.reserveCapacity(areas.count)

        var x = Double(bounds.minX), y = Double(bounds.minY)
        var width = Double(bounds.width), height = Double(bounds.height)
        var start = 0

        while start < areas.count {
            let side = min(width, height)
            // Grow the row while the worst aspect ratio in it improves.
            var end = start + 1
            var rowSum = areas[start]
            var worst = worstRatio(sum: rowSum, largest: areas[start], smallest: areas[start], side: side)
            while end < areas.count {
                let candidateSum = rowSum + areas[end]
                let candidate = worstRatio(sum: candidateSum, largest: areas[start], smallest: areas[end], side: side)
                if candidate > worst { break }
                rowSum = candidateSum
                worst = candidate
                end += 1
            }

            let isLastRow = end == areas.count
            if width >= height {
                // Column on the left, items stacked top to bottom.
                let thickness = isLastRow ? width : min(width, safeDivide(rowSum, height))
                var offset = y
                for index in start..<end {
                    let length = index == end - 1 ? (y + height) - offset : safeDivide(areas[index], thickness)
                    result.append(CGRect(x: x, y: offset, width: thickness, height: max(0, length)))
                    offset += length
                }
                x += thickness
                width -= thickness
            } else {
                // Row along the top, items placed left to right.
                let thickness = isLastRow ? height : min(height, safeDivide(rowSum, width))
                var offset = x
                for index in start..<end {
                    let length = index == end - 1 ? (x + width) - offset : safeDivide(areas[index], thickness)
                    result.append(CGRect(x: offset, y: y, width: max(0, length), height: thickness))
                    offset += length
                }
                y += thickness
                height -= thickness
            }
            start = end
        }
        return result
    }

    /// The worst aspect ratio of a row with this sum laid along `side`. Lower is better.
    private static func worstRatio(sum: Double, largest: Double, smallest: Double, side: Double) -> Double {
        guard sum > 0, side > 0, smallest > 0 else { return .infinity }
        let sideSquared = side * side
        let sumSquared = sum * sum
        return max(sideSquared * largest / sumSquared, sumSquared / (sideSquared * smallest))
    }

    private static func safeDivide(_ value: Double, _ divisor: Double) -> Double {
        divisor > 0 ? value / divisor : 0
    }
}
