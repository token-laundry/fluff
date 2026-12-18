import Foundation
import Testing

@testable import FluffKit

/// A ticked path inside a ticked path of another finding counts once.
@Suite struct CleanUpNestedPathsTests {
    typealias F = CleanUpFixtures

    private func finding(_ id: String, _ paths: [(String, Int64)]) -> Finding {
        let items = paths.enumerated().map { index, entry in
            Item(url: F.home.appendingPathComponent(entry.0), bytes: entry.1, inode: UInt64(index + 1), modified: nil)
        }
        return Finding(
            rule: F.rule(id, tier: .review), items: items, bytes: items.reduce(0) { $0 + $1.bytes }, lastUsed: nil,
            preselected: false, variant: nil)
    }

    @Test func theInnerPathIsLeftOutWhileItsEnclosingPathIsTicked() {
        let worktrees = finding("worktrees", [("work/app-a", 500), ("work/app-b", 300)])
        let modules = finding("modules", [("work/app-a/node_modules", 200), ("work/site/node_modules", 50)])
        var selection = CleanUpSelection()
        selection.reconcile(with: [worktrees, modules])
        selection.set(worktrees.id, selected: true)
        selection.set(modules.id, selected: true)

        let chosen = selection.selected(in: [worktrees, modules])
        #expect(chosen.map(\.id) == [worktrees.id, modules.id])
        #expect(chosen[1].items.map(\.url.lastPathComponent) == ["node_modules"])
        #expect(chosen[1].items[0].url.path.hasSuffix("work/site/node_modules"))
        #expect(selection.totals(in: [worktrees, modules]).bytes == 850, "500 + 300 + 50, not 1050")

        // Without its worktree the inner path counts again.
        selection.set(item: worktrees.items[0].id, of: worktrees, selected: false)
        #expect(selection.totals(in: [worktrees, modules]).bytes == 550, "300 + 200 + 50")

        // By itself it is untouched.
        selection.set(worktrees.id, selected: false)
        #expect(selection.selected(in: [worktrees, modules]) == [modules])
    }

    @Test func aFindingWithOnlyInnerPathsIsLeftOutAsAWhole() {
        let worktrees = finding("worktrees", [("work/app-a", 500)])
        let modules = finding("modules", [("work/app-a/web/node_modules", 200)])
        var selection = CleanUpSelection()
        selection.reconcile(with: [worktrees, modules])
        selection.set(worktrees.id, selected: true)
        selection.set(modules.id, selected: true)
        #expect(selection.selected(in: [worktrees, modules]).map(\.id) == [worktrees.id])
        #expect(selection.totals(in: [worktrees, modules]) == CleanUpTotals(count: 1, bytes: 500))
    }

    @Test func pathsOfOneFindingAndSiblingsAreKept() {
        let one = finding("one", [("work/app", 100), ("work/app/inner", 40)])
        let other = finding("other", [("work/app-old", 70), ("work/application", 30)])
        #expect(CleanUpSelection.withoutNested([one, other]) == [one, other], "a name that only starts the same is not inside")
        #expect(CleanUpSelection.withoutNested([one]) == [one])
    }
}
