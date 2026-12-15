import Foundation

/// Which copy of a group stays when the others are ticked.
public enum DuplicateKeepStrategy: String, Sendable, CaseIterable {
    /// Keep the copy modified last.
    case keepNewest
    /// Keep the copy modified first.
    case keepOldest
}

/// A selection would remove every copy of at least one group.
public struct DuplicateSelectionError: Error, Sendable, Equatable {
    /// The groups that would be left without a copy.
    public let groups: [DuplicateGroup]

    public init(groups: [DuplicateGroup]) {
        self.groups = groups
    }
}

/// Picks copies to remove. Pure: it reads no disk and removes nothing.
public enum DuplicateSelection {
    /// The copy `strategy` keeps. Copies with the same date are told apart by path, so the
    /// answer is the same every time. Nil for a group without copies.
    public static func kept(in group: DuplicateGroup, strategy: DuplicateKeepStrategy) -> DuplicateCopy? {
        group.copies.min { left, right in
            if left.modified != right.modified {
                return strategy == .keepNewest ? left.modified > right.modified : left.modified < right.modified
            }
            return left.url.path < right.url.path
        }
    }

    /// Every copy of `group` except the one `strategy` keeps, in the order of the group.
    /// It never returns all copies.
    public static func copiesToRemove(in group: DuplicateGroup, strategy: DuplicateKeepStrategy) -> [DuplicateCopy] {
        guard let kept = kept(in: group, strategy: strategy) else { return [] }
        return group.copies.filter { $0.url != kept.url }
    }

    /// The groups of which `selection` holds every copy.
    public static func groupsLosingEveryCopy(_ selection: [URL], in groups: [DuplicateGroup]) -> [DuplicateGroup] {
        let selected = Set(selection.map(\.comparablePath))
        return groups.filter { group in
            !group.copies.isEmpty && group.copies.allSatisfy { selected.contains($0.url.comparablePath) }
        }
    }

    /// Refuses a selection that would remove every copy of a group. Callers run this before
    /// they build a plan, whatever the screen already enforces.
    public static func validate(_ selection: [URL], in groups: [DuplicateGroup]) throws(DuplicateSelectionError) {
        let losing = groupsLosingEveryCopy(selection, in: groups)
        guard losing.isEmpty else { throw DuplicateSelectionError(groups: losing) }
    }
}
