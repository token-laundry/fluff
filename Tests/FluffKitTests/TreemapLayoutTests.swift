import CoreGraphics
import Foundation
import Testing

@testable import FluffKit

@Suite struct TreemapLayoutTests {
    private let bounds = CGRect(x: 10, y: 20, width: 800, height: 500)

    // MARK: Helpers

    private func area(_ rect: CGRect) -> Double {
        Double(rect.width) * Double(rect.height)
    }

    private func overlapArea(_ a: CGRect, _ b: CGRect) -> Double {
        let overlap = a.intersection(b)
        return overlap.isNull ? 0 : area(overlap)
    }

    /// Checks the three layout properties for any input: proportional areas, no overlaps, fills the rect.
    private func expectValidTreemapLayout(
        _ tiles: [TreemapLayout.Tile],
        sizes: [Int64],
        in rect: CGRect,
        sourceLocation: SourceLocation = #_sourceLocation
    ) {
        let total = Double(sizes.filter { $0 > 0 }.reduce(0, +))
        let rectArea = area(rect)
        let tolerance = rectArea * 1e-9 + 1e-6

        // Areas proportional to sizes.
        for tile in tiles {
            let expected = Double(tile.size) / total * rectArea
            #expect(abs(area(tile.rect) - expected) <= max(tolerance, expected * 1e-6), sourceLocation: sourceLocation)
            #expect(tile.rect.width >= 0 && tile.rect.height >= 0, sourceLocation: sourceLocation)
        }

        // Every tile inside the rect.
        let grown = rect.insetBy(dx: -1e-6, dy: -1e-6)
        for tile in tiles {
            #expect(grown.contains(tile.rect), "tile \(tile.rect) outside \(rect)", sourceLocation: sourceLocation)
        }

        // No overlaps.
        for i in tiles.indices {
            for j in tiles.indices where j > i {
                #expect(overlapArea(tiles[i].rect, tiles[j].rect) <= tolerance, sourceLocation: sourceLocation)
            }
        }

        // Together the tiles fill the rect.
        let covered = tiles.reduce(0.0) { $0 + area($1.rect) }
        #expect(abs(covered - rectArea) <= rectArea * 1e-9, sourceLocation: sourceLocation)
    }

    /// A fixed pseudo random sequence so failures reproduce.
    private func treemapSampleSizes(count: Int, seed: UInt64) -> [Int64] {
        var state = seed
        return (0..<count).map { _ in
            state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            let exponent = Int((state >> 33) % 10)
            return Int64(1 + (state >> 40) % 1000) * Int64(pow(10.0, Double(exponent)))
        }
    }

    // MARK: Properties

    @Test func areasAreProportionalAndTilesFillTheRect() {
        let sizes: [Int64] = [6, 6, 4, 3, 2, 2, 1]
        let tiles = TreemapLayout.squarify(sizes: sizes, in: bounds)
        #expect(tiles.count == sizes.count)
        #expect(Set(tiles.compactMap(\.index)) == Set(sizes.indices))
        expectValidTreemapLayout(tiles, sizes: sizes, in: bounds)
    }

    @Test(arguments: [1, 2, 3, 17, 250, 2_000])
    func randomInputsStayValid(count: Int) {
        let sizes = treemapSampleSizes(count: count, seed: UInt64(count))
        let tiles = TreemapLayout.squarify(sizes: sizes, in: bounds)
        #expect(tiles.count == count)
        expectValidTreemapLayout(tiles, sizes: sizes, in: bounds)
    }

    @Test func tilesComeLargestFirstWithTheirOwnSize() {
        let sizes: [Int64] = [3, 9, 1, 5]
        let tiles = TreemapLayout.squarify(sizes: sizes, in: bounds)
        #expect(tiles.compactMap(\.index) == [1, 3, 0, 2])
        #expect(tiles.map(\.size) == [9, 5, 3, 1])
    }

    @Test func singleItemFillsTheRect() {
        let tiles = TreemapLayout.squarify(sizes: [42], in: bounds)
        #expect(tiles.count == 1)
        #expect(tiles[0].rect == bounds)
    }

    @Test func squarifiedTilesAreNotSlivers() {
        // Equal sizes in a square should give near square tiles.
        let square = CGRect(x: 0, y: 0, width: 400, height: 400)
        let tiles = TreemapLayout.squarify(sizes: Array(repeating: 1, count: 16), in: square)
        for tile in tiles {
            let ratio = max(tile.rect.width / tile.rect.height, tile.rect.height / tile.rect.width)
            #expect(ratio < 1.5)
        }
    }

    @Test func layoutIsDeterministic() {
        let sizes = treemapSampleSizes(count: 300, seed: 7)
        #expect(TreemapLayout.squarify(sizes: sizes, in: bounds) == TreemapLayout.squarify(sizes: sizes, in: bounds))
    }

    @Test func equalSizesKeepInputOrder() {
        let tiles = TreemapLayout.squarify(sizes: [5, 5, 5], in: bounds)
        #expect(tiles.compactMap(\.index) == [0, 1, 2])
    }

    // MARK: Zero, tiny and empty input

    @Test func emptyInputGivesNoTiles() {
        #expect(TreemapLayout.squarify(sizes: [], in: bounds).isEmpty)
        #expect(TreemapLayout.squarify(sizes: [0, 0, 0], in: bounds).isEmpty)
        #expect(TreemapLayout.squarify(sizes: [-4, 0], in: bounds).isEmpty)
    }

    @Test func emptyRectGivesNoTiles() {
        #expect(TreemapLayout.squarify(sizes: [1, 2], in: .zero).isEmpty)
        #expect(TreemapLayout.squarify(sizes: [1, 2], in: CGRect(x: 0, y: 0, width: 100, height: 0)).isEmpty)
    }

    @Test func zeroSizesGetNoTileAndDoNotDisturbTheRest() {
        let sizes: [Int64] = [0, 10, 0, 5, 0]
        let tiles = TreemapLayout.squarify(sizes: sizes, in: bounds)
        #expect(tiles.compactMap(\.index).sorted() == [1, 3])
        expectValidTreemapLayout(tiles, sizes: sizes, in: bounds)
    }

    @Test func tinyItemsNextToHugeOnesStayFinite() {
        let sizes: [Int64] = [Int64(1) << 50, 1, 1, 2, Int64(1) << 40]
        let tiles = TreemapLayout.squarify(sizes: sizes, in: bounds)
        #expect(tiles.count == sizes.count)
        for tile in tiles {
            #expect(tile.rect.origin.x.isFinite && tile.rect.origin.y.isFinite)
            #expect(tile.rect.width.isFinite && tile.rect.height.isFinite)
        }
        expectValidTreemapLayout(tiles, sizes: sizes, in: bounds)
    }

    @Test func negativeOriginAndFlippedRectWork() {
        let flipped = CGRect(x: 100, y: 100, width: -50, height: -80)
        let sizes: [Int64] = [3, 2, 1]
        let tiles = TreemapLayout.squarify(sizes: sizes, in: flipped)
        expectValidTreemapLayout(tiles, sizes: sizes, in: flipped.standardized)
    }

    // MARK: Merging small items

    @Test func smallItemsAreMergedIntoOneOtherTile() {
        // 4 big items and 50 tiny ones. Total area 400_000, minimum area 0.5 percent of it.
        let sizes: [Int64] = [4_000, 3_000, 2_000, 1_000] + Array(repeating: 1, count: 50)
        let minimumArea = area(bounds) * 0.005
        let tiles = TreemapLayout.squarify(sizes: sizes, in: bounds, minimumArea: minimumArea)

        let others = tiles.filter { $0.index == nil }
        #expect(others.count == 1)
        #expect(tiles.count == 5)
        guard case .other(let merged) = others.first?.content else {
            Issue.record("no other tile")
            return
        }
        #expect(Set(merged) == Set(4..<54))
        #expect(others[0].size == 50)
        expectValidTreemapLayout(tiles, sizes: sizes, in: bounds)
    }

    @Test func otherTileIsPlacedByItsTotalSize() {
        // The merged tile is larger than the smallest kept item, so it comes before it.
        let sizes: [Int64] = [1_000, 300] + Array(repeating: 2, count: 200)
        let tiles = TreemapLayout.squarify(sizes: sizes, in: bounds, minimumArea: area(bounds) * 0.005)
        #expect(tiles.map(\.size) == [1_000, 400, 300])
        #expect(tiles[1].index == nil)
    }

    @Test func aLoneSmallItemKeepsItsOwnTile() {
        let sizes: [Int64] = [10_000, 1]
        let tiles = TreemapLayout.squarify(sizes: sizes, in: bounds, minimumArea: area(bounds) * 0.005)
        #expect(tiles.compactMap(\.index) == [0, 1])
    }

    @Test func everythingSmallBecomesOneTile() {
        let sizes: [Int64] = Array(repeating: 1, count: 10)
        let tiles = TreemapLayout.squarify(sizes: sizes, in: bounds, minimumArea: area(bounds))
        #expect(tiles.count == 1)
        #expect(tiles[0].rect == bounds)
        #expect(tiles[0].size == 10)
    }

    @Test func keepLargestKeepsTheBiggestSmallItems() {
        // 500 equal items are each under the minimum, so without keepLargest they become one tile.
        let sizes: [Int64] = Array(repeating: 10, count: 500)
        let minimumArea = area(bounds) * 0.005
        #expect(TreemapLayout.squarify(sizes: sizes, in: bounds, minimumArea: minimumArea).count == 1)

        let tiles = TreemapLayout.squarify(
            sizes: sizes, in: bounds, minimumArea: minimumArea, keepLargest: 12, keptMinimumArea: minimumArea / 4)
        #expect(tiles.count == 13)
        #expect(tiles.filter { $0.index == nil }.count == 1)
        #expect(tiles.compactMap(\.index) == Array(0..<12))
        expectValidTreemapLayout(tiles, sizes: sizes, in: bounds)
    }

    @Test func keptItemsBelowTheirFloorAreMergedAfterAll() {
        // One huge item and ten tiny ones: the tiny ones would be slivers, so they merge.
        let sizes: [Int64] = [1_000_000] + Array(repeating: 1, count: 10)
        let minimumArea = area(bounds) * 0.005
        let tiles = TreemapLayout.squarify(
            sizes: sizes, in: bounds, minimumArea: minimumArea, keepLargest: 12, keptMinimumArea: minimumArea / 4)
        #expect(tiles.count == 2)
        #expect(tiles[0].index == 0)
        #expect(tiles[1].index == nil)
        expectValidTreemapLayout(tiles, sizes: sizes, in: bounds)
    }

    @Test func keepLargestDoesNotKeepMoreThanThereAre() {
        let sizes: [Int64] = [3, 2, 1]
        let tiles = TreemapLayout.squarify(sizes: sizes, in: bounds, minimumArea: area(bounds), keepLargest: 10)
        #expect(tiles.compactMap(\.index) == [0, 1, 2])
        expectValidTreemapLayout(tiles, sizes: sizes, in: bounds)
    }

    @Test func manyItemsAreLaidOutQuickly() {
        let sizes = treemapSampleSizes(count: 200_000, seed: 3)
        let clock = ContinuousClock()
        let elapsed = clock.measure {
            let tiles = TreemapLayout.squarify(sizes: sizes, in: bounds, minimumArea: area(bounds) * 0.005)
            #expect(!tiles.isEmpty)
        }
        // Generous bound for slow CI machines. The real cost is a few milliseconds.
        #expect(elapsed < .seconds(2))
    }
}
