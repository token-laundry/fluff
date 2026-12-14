import Foundation

/// The parts of `diskutil info -plist` the health model uses.
public struct DiskInfo: Sendable, Equatable {
    /// Raw `SMARTStatus` value, nil when the key is missing.
    public let smartStatusText: String?
    public let isInternal: Bool?
    /// Physical stores of an APFS volume, for example `disk0s2`.
    public let physicalStores: [String]

    public init(smartStatusText: String?, isInternal: Bool?, physicalStores: [String]) {
        self.smartStatusText = smartStatusText
        self.isInternal = isInternal
        self.physicalStores = physicalStores
    }

    public var smart: SmartStatus? {
        smartStatusText.map(DiskInfo.smartStatus(from:))
    }

    public enum ParseError: Error, Equatable {
        case notAPropertyList
    }

    /// Parses the property list printed by `diskutil info -plist <device>`.
    public static func parse(_ data: Data) throws -> DiskInfo {
        let object: Any
        do {
            object = try PropertyListSerialization.propertyList(from: data, options: [], format: nil)
        } catch {
            throw ParseError.notAPropertyList
        }
        guard let dict = object as? [String: Any] else { throw ParseError.notAPropertyList }
        let stores = (dict["APFSPhysicalStores"] as? [[String: Any]] ?? [])
            .compactMap { $0["APFSPhysicalStore"] as? String }
        return DiskInfo(
            smartStatusText: dict["SMARTStatus"] as? String,
            isInternal: dict["Internal"] as? Bool,
            physicalStores: stores
        )
    }

    /// Maps the `SMARTStatus` text. diskutil prints `Verified`, `Failing` or `Not Supported`.
    /// Anything that mentions failing is treated as failing, anything else unknown as unsupported.
    public static func smartStatus(from text: String) -> SmartStatus {
        let value = text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if value == "verified" { return .verified }
        if value.contains("fail") { return .failing }
        return .unsupported
    }
}

/// Reads the SMART status of the disk behind the boot volume through `diskutil`.
public struct SmartStatusReader: Sendable {
    public static let diskutil = URL(fileURLWithPath: "/usr/sbin/diskutil")

    private let runner: any CommandRunning
    private let executable: URL

    public init(runner: any CommandRunning, executable: URL = SmartStatusReader.diskutil) {
        self.runner = runner
        self.executable = executable
    }

    /// SMART status for the device holding `target` (a mount point or device id).
    /// Falls back to the APFS physical store when the volume itself has no status.
    public func status(for target: String = "/") async -> SmartStatus {
        guard let info = await info(for: target) else { return .unsupported }
        if let smart = info.smart { return smart }
        for store in info.physicalStores {
            if let smart = await self.info(for: store)?.smart { return smart }
        }
        return .unsupported
    }

    private func info(for target: String) async -> DiskInfo? {
        guard let output = try? await runner.runInBackground(Command(.path(executable.path), arguments: ["info", "-plist", target])),
            output.exitCode == 0
        else { return nil }
        return try? DiskInfo.parse(output.stdoutBytes)
    }
}
