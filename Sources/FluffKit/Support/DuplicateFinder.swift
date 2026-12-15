import CryptoKit
import Foundation

/// One file of a group of exact duplicates.
public struct DuplicateCopy: Sendable, Equatable, Identifiable {
    public var id: String { url.path }
    public let url: URL
    /// Bytes the file occupies on disk.
    public let allocatedBytes: Int64
    /// Inode, logical size and modification time when the content was hashed. Removal
    /// compares this with the disk first, see `DuplicateFinder.isUnchanged`.
    public let identity: FileStamp

    public init(url: URL, allocatedBytes: Int64, identity: FileStamp) {
        self.url = url
        self.allocatedBytes = allocatedBytes
        self.identity = identity
    }

    public var logicalBytes: Int64 { identity.size }
    public var inode: UInt64 { identity.inode }
    public var modified: Date { identity.modified }

    /// The same file as a manual pick, for `ManualTrash`.
    public var item: Item { Item(url: url, bytes: allocatedBytes, inode: inode, modified: modified) }
}

/// Files with the same content, byte for byte.
public struct DuplicateGroup: Sendable, Equatable, Identifiable {
    public var id: String { digest }
    /// SHA-256 of the content, in lowercase hex.
    public let digest: String
    /// Length of the content every copy holds.
    public let logicalBytes: Int64
    /// At least two, sorted by path.
    public let copies: [DuplicateCopy]

    public init(digest: String, logicalBytes: Int64, copies: [DuplicateCopy]) {
        self.digest = digest
        self.logicalBytes = logicalBytes
        self.copies = copies
    }

    /// The most that removing all copies but one can free: the allocated bytes of every copy
    /// except the smallest. It is an upper bound. APFS clones share their blocks, so removing
    /// a clone frees little or nothing, and the allocated size of a file counts shared blocks
    /// in full.
    public var reclaimableBytes: Int64 {
        let sizes = copies.map(\.allocatedBytes)
        return sizes.reduce(0, +) - (sizes.min() ?? 0)
    }
}

/// Why a candidate was left out of the comparison.
public enum DuplicateSkipReason: String, Sendable, Codable {
    /// It could not be found, opened or read.
    case unreadable
    /// A cloud placeholder. Reading it would download the content.
    case dataless
    /// It changed while it was read, so its hash describes nothing.
    case changed
}

public struct DuplicateSkippedFile: Sendable, Equatable {
    public let url: URL
    public let reason: DuplicateSkipReason

    public init(url: URL, reason: DuplicateSkipReason) {
        self.url = url
        self.reason = reason
    }
}

/// How far a duplicate search has got.
public struct DuplicateProgress: Sendable, Equatable {
    /// Files that are settled: hashed in full, or told apart by their first or last block.
    public let filesHashed: Int
    /// Bytes of the settled files plus what was read of the file in work. A file told apart
    /// early counts with its whole size, so this reaches `totalBytes` at the end.
    public let bytesHashed: Int64
    /// Files that share their size with another file. Only these are read at all.
    public let totalFiles: Int
    public let totalBytes: Int64

    public init(filesHashed: Int, bytesHashed: Int64, totalFiles: Int, totalBytes: Int64) {
        self.filesHashed = filesHashed
        self.bytesHashed = bytesHashed
        self.totalFiles = totalFiles
        self.totalBytes = totalBytes
    }
}

public struct DuplicateScanResult: Sendable, Equatable {
    /// Largest `reclaimableBytes` first.
    public let groups: [DuplicateGroup]
    /// Candidates that were not compared, sorted by path. Never a reason to fail.
    public let skipped: [DuplicateSkippedFile]

    public init(groups: [DuplicateGroup], skipped: [DuplicateSkippedFile]) {
        self.groups = groups
        self.skipped = skipped
    }

    /// Sum over the groups. An upper bound, see `DuplicateGroup.reclaimableBytes`.
    public var reclaimableBytes: Int64 { groups.reduce(0) { $0 + $1.reclaimableBytes } }
}

/// Finds files with identical content. It reads file contents, so it runs on demand only.
/// Nothing is written, moved or removed here.
public struct DuplicateFinder: Sendable {
    /// A file takes part from this logical size up. It is the floor of the scan tree, so
    /// everything the scan lists by itself can be compared.
    public static let minimumBytes: Int64 = FileCandidates.scanFloorBytes
    /// Length of the first and the last block that are hashed before the whole file is.
    public static let edgeBlockBytes = 64 * 1024
    /// Size of the one buffer a file is streamed through.
    public static let bufferBytes = 1024 * 1024

    let reader: any DuplicateFileReading
    let minimumBytes: Int64

    public init(reader: any DuplicateFileReading = PosixDuplicateFileReader(), minimumBytes: Int64 = DuplicateFinder.minimumBytes) {
        self.reader = reader
        self.minimumBytes = minimumBytes
    }

    /// The files of a scan the finder compares: the same exclusions as the large files list.
    /// The tree knows allocated sizes only, so a file that occupies less than `minimumBytes`
    /// on disk (sparse or compressed) is not a candidate whatever its length.
    public static func candidates(
        in tree: SizeTree, matched: [URL], home: URL, minimumBytes: Int64 = DuplicateFinder.minimumBytes
    ) -> [URL] {
        FileCandidates.files(in: tree, matched: matched, home: home, minimumBytes: minimumBytes).map(\.url)
    }

    /// Compares `candidates` and returns the groups of identical files.
    ///
    /// Steps, each only for files the step before could not tell apart: same logical size,
    /// one entry per inode (hard links are one file and free nothing), same first block, same
    /// last block, same SHA-256 of the whole content. A file that cannot be read is skipped
    /// and reported.
    ///
    /// The work is synchronous and reads the disk: call it from a detached task. Cancelling
    /// that task ends it with `CancellationError` between two buffers at the latest.
    public func find(
        _ candidates: [URL], progress: (@Sendable (DuplicateProgress) -> Void)? = nil
    ) async throws -> DuplicateScanResult {
        var skipped: [DuplicateSkippedFile] = []

        // Size, and one entry per inode.
        var bySize: [Int64: [Entry]] = [:]
        var seenPaths = Set<String>()
        var seenInodes = Set<InodeKey>()
        for url in candidates.sorted(by: { $0.path < $1.path }) where seenPaths.insert(url.path).inserted {
            try Task.checkCancellation()
            guard let info = try? reader.info(of: url) else {
                skipped.append(DuplicateSkippedFile(url: url, reason: .unreadable))
                continue
            }
            guard info.isRegularFile, info.stamp.size >= minimumBytes, info.stamp.size > 0 else { continue }
            guard !info.isDataless else {
                skipped.append(DuplicateSkippedFile(url: url, reason: .dataless))
                continue
            }
            guard seenInodes.insert(InodeKey(device: info.device, inode: info.stamp.inode)).inserted else { continue }
            bySize[info.stamp.size, default: []].append(Entry(url: url, info: info))
        }
        let sizeGroups = bySize.values.filter { $0.count > 1 }.sorted { $0[0].info.stamp.size > $1[0].info.stamp.size }

        var meter = Meter(
            totalFiles: sizeGroups.reduce(0) { $0 + $1.count },
            totalBytes: sizeGroups.reduce(0) { $0 + Int64($1.count) * $1[0].info.stamp.size },
            report: progress)
        meter.emit()

        var groups: [DuplicateGroup] = []
        for sizeGroup in sizeGroups {
            let size = sizeGroup[0].info.stamp.size
            let edge = Int64(Self.edgeBlockBytes)

            var alike = try split([sizeGroup], size: size, meter: &meter, skipped: &skipped) { entry in
                try digest(entry.url, offset: 0, length: min(edge, size))
            }
            if size > edge {
                alike = try split(alike, size: size, meter: &meter, skipped: &skipped) { entry in
                    try digest(entry.url, offset: size - edge, length: edge)
                }
            }
            for bucket in alike {
                var byDigest: [String: [Entry]] = [:]
                for entry in bucket {
                    let base = meter.bytes
                    do {
                        let hex = try digest(entry.url, offset: 0, length: nil) { read in
                            meter.bytes = base + min(read, size)
                            meter.emit()
                        }
                        // The hash is only worth something when the file stood still meanwhile.
                        if (try? reader.info(of: entry.url))?.stamp == entry.info.stamp {
                            byDigest[hex, default: []].append(entry)
                        } else {
                            skipped.append(DuplicateSkippedFile(url: entry.url, reason: .changed))
                        }
                    } catch is CancellationError {
                        throw CancellationError()
                    } catch {
                        skipped.append(DuplicateSkippedFile(url: entry.url, reason: .unreadable))
                    }
                    meter.settle(1, bytes: size, from: base)
                }
                for (hex, entries) in byDigest where entries.count > 1 {
                    let copies = entries.map {
                        DuplicateCopy(url: $0.url, allocatedBytes: $0.info.allocatedBytes, identity: $0.info.stamp)
                    }
                    groups.append(DuplicateGroup(digest: hex, logicalBytes: size, copies: copies))
                }
            }
        }

        groups.sort {
            $0.reclaimableBytes != $1.reclaimableBytes ? $0.reclaimableBytes > $1.reclaimableBytes : $0.copies[0].url.path < $1.copies[0].url.path
        }
        return DuplicateScanResult(groups: groups, skipped: skipped.sorted { $0.url.path < $1.url.path })
    }

    /// Whether `copy` is still the file that was hashed: same inode, same logical size, same
    /// modification time, and still a regular file. Removal asks this right before it acts.
    /// A file that cannot be read counts as changed.
    public func isUnchanged(_ copy: DuplicateCopy) -> Bool {
        guard let info = try? reader.info(of: copy.url) else { return false }
        return info.isRegularFile && info.stamp == copy.identity
    }

    // MARK: - Steps

    private struct Entry {
        let url: URL
        let info: DuplicateFileInfo
    }

    private struct InodeKey: Hashable {
        let device: Int32
        let inode: UInt64
    }

    /// Counts settled files and bytes and reports them.
    private struct Meter {
        var files = 0
        var bytes: Int64 = 0
        let totalFiles: Int
        let totalBytes: Int64
        let report: (@Sendable (DuplicateProgress) -> Void)?

        func emit() {
            report?(DuplicateProgress(filesHashed: files, bytesHashed: bytes, totalFiles: totalFiles, totalBytes: totalBytes))
        }

        /// `count` files of `bytes` each are done. `from` is the byte count before the file
        /// in work was started, so partial reads are not counted twice.
        mutating func settle(_ count: Int, bytes each: Int64, from base: Int64? = nil) {
            files += count
            bytes = (base ?? bytes) + Int64(count) * each
            emit()
        }
    }

    /// Splits every bucket by a key read from each file and keeps the parts that still hold
    /// two or more. Files that drop out are settled: they have no duplicate.
    private func split(
        _ buckets: [[Entry]], size: Int64, meter: inout Meter, skipped: inout [DuplicateSkippedFile],
        key: (Entry) throws -> String
    ) throws -> [[Entry]] {
        var result: [[Entry]] = []
        for bucket in buckets {
            var byKey: [String: [Entry]] = [:]
            for entry in bucket {
                do {
                    byKey[try key(entry), default: []].append(entry)
                } catch is CancellationError {
                    throw CancellationError()
                } catch {
                    skipped.append(DuplicateSkippedFile(url: entry.url, reason: .unreadable))
                    meter.settle(1, bytes: size)
                }
            }
            for part in byKey.values {
                if part.count > 1 {
                    result.append(part)
                } else {
                    meter.settle(part.count, bytes: size)
                }
            }
        }
        return result
    }

    /// SHA-256 over a range of a file, streamed through one buffer. A range that ends before
    /// its length is an error: the file is shorter than its size said.
    private func digest(_ url: URL, offset: Int64, length: Int64?, onRead: ((Int64) -> Void)? = nil) throws -> String {
        var hasher = SHA256()
        var read: Int64 = 0
        try reader.read(url, offset: offset, length: length, bufferSize: Self.bufferBytes) { bytes in
            try Task.checkCancellation()
            hasher.update(bufferPointer: bytes)
            read += Int64(bytes.count)
            onRead?(read)
        }
        if let length, read != length { throw DuplicateReadError(code: EIO) }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }
}
