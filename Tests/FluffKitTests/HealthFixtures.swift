import Foundation

/// Recorded command output used by the health tests. Volume UUIDs, the system
/// snapshot hash and the device tree path are replaced with placeholders.
enum HealthFixtures {
    /// `diskutil info -plist /` on an internal Apple silicon SSD.
    static let diskutilInfoBootVolume = #"""
        <?xml version="1.0" encoding="UTF-8"?>
        <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
        <plist version="1.0">
        <dict>
            <key>AESHardware</key>
            <true/>
            <key>APFSContainerFree</key>
            <integer>74641305600</integer>
            <key>APFSContainerReference</key>
            <string>disk3</string>
            <key>APFSContainerSize</key>
            <integer>494384795648</integer>
            <key>APFSPhysicalStores</key>
            <array>
                <dict>
                    <key>APFSPhysicalStore</key>
                    <string>disk0s2</string>
                </dict>
            </array>
            <key>APFSSnapshot</key>
            <true/>
            <key>APFSSnapshotName</key>
            <string>com.apple.os.update-SNAPSHOT-HASH-PLACEHOLDER</string>
            <key>APFSSnapshotUUID</key>
            <string>00000000-0000-0000-0000-000000000001</string>
            <key>APFSVolumeGroupID</key>
            <string>00000000-0000-0000-0000-000000000002</string>
            <key>Bootable</key>
            <true/>
            <key>BooterDeviceIdentifier</key>
            <string>disk3s4</string>
            <key>BusProtocol</key>
            <string>Apple Fabric</string>
            <key>CanBeMadeBootable</key>
            <false/>
            <key>CanBeMadeBootableRequiresDestroy</key>
            <false/>
            <key>CapacityInUse</key>
            <integer>12640673792</integer>
            <key>Content</key>
            <string>41504653-0000-11AA-AA11-00306543ECAC</string>
            <key>DeviceBlockSize</key>
            <integer>4096</integer>
            <key>DeviceIdentifier</key>
            <string>disk3s3s1</string>
            <key>DeviceNode</key>
            <string>/dev/disk3s3s1</string>
            <key>DeviceTreePath</key>
            <string>IODeviceTree:/DEVICE-TREE-PATH-PLACEHOLDER</string>
            <key>DiskUUID</key>
            <string>00000000-0000-0000-0000-000000000001</string>
            <key>Ejectable</key>
            <false/>
            <key>EjectableMediaAutomaticUnderSoftwareControl</key>
            <false/>
            <key>EjectableOnly</key>
            <false/>
            <key>Encryption</key>
            <true/>
            <key>EncryptionThisVolumeProper</key>
            <false/>
            <key>FileVault</key>
            <true/>
            <key>FilesystemName</key>
            <string>APFS</string>
            <key>FilesystemType</key>
            <string>apfs</string>
            <key>FilesystemUserVisibleName</key>
            <string>APFS</string>
            <key>FreeSpace</key>
            <integer>0</integer>
            <key>GlobalPermissionsEnabled</key>
            <true/>
            <key>IOKitSize</key>
            <integer>494384795648</integer>
            <key>IORegistryEntryName</key>
            <string>com.apple.os.update-SNAPSHOT-HASH-PLACEHOLDER</string>
            <key>Internal</key>
            <true/>
            <key>Locked</key>
            <false/>
            <key>MacOSSystemAPFSEFIDriverVersion</key>
            <integer>2811160007702004</integer>
            <key>MediaName</key>
            <string></string>
            <key>MediaType</key>
            <string>Generic</string>
            <key>MountPoint</key>
            <string>/</string>
            <key>OSInternalMedia</key>
            <false/>
            <key>ParentWholeDisk</key>
            <string>disk3</string>
            <key>PartitionMapPartition</key>
            <false/>
            <key>RAIDMaster</key>
            <false/>
            <key>RAIDSlice</key>
            <false/>
            <key>RecoveryDeviceIdentifier</key>
            <string>disk3s5</string>
            <key>Removable</key>
            <false/>
            <key>RemovableMedia</key>
            <false/>
            <key>RemovableMediaOrExternalDevice</key>
            <false/>
            <key>SMARTDeviceSpecificKeysMayVaryNotGuaranteed</key>
            <dict>
                <key>AVAILABLE_SPARE</key>
                <integer>100</integer>
                <key>AVAILABLE_SPARE_THRESHOLD</key>
                <integer>99</integer>
                <key>CONTROLLER_BUSY_TIME_0</key>
                <integer>0</integer>
                <key>CONTROLLER_BUSY_TIME_1</key>
                <integer>0</integer>
                <key>DATA_UNITS_READ_0</key>
                <integer>144928170</integer>
                <key>DATA_UNITS_READ_1</key>
                <integer>0</integer>
                <key>DATA_UNITS_WRITTEN_0</key>
                <integer>87948425</integer>
                <key>DATA_UNITS_WRITTEN_1</key>
                <integer>0</integer>
                <key>HOST_READ_COMMANDS_0</key>
                <integer>4932747169</integer>
                <key>HOST_READ_COMMANDS_1</key>
                <integer>0</integer>
                <key>HOST_WRITE_COMMANDS_0</key>
                <integer>2345017417</integer>
                <key>HOST_WRITE_COMMANDS_1</key>
                <integer>0</integer>
                <key>MEDIA_ERRORS_0</key>
                <integer>0</integer>
                <key>MEDIA_ERRORS_1</key>
                <integer>0</integer>
                <key>NUM_ERROR_INFO_LOG_ENTRIES_0</key>
                <integer>0</integer>
                <key>NUM_ERROR_INFO_LOG_ENTRIES_1</key>
                <integer>0</integer>
                <key>PERCENTAGE_USED</key>
                <integer>1</integer>
                <key>POWER_CYCLES_0</key>
                <integer>301</integer>
                <key>POWER_CYCLES_1</key>
                <integer>0</integer>
                <key>POWER_ON_HOURS_0</key>
                <integer>1750</integer>
                <key>POWER_ON_HOURS_1</key>
                <integer>0</integer>
                <key>TEMPERATURE</key>
                <integer>312</integer>
                <key>UNSAFE_SHUTDOWNS_0</key>
                <integer>14</integer>
                <key>UNSAFE_SHUTDOWNS_1</key>
                <integer>0</integer>
            </dict>
            <key>SMARTStatus</key>
            <string>Verified</string>
            <key>Sealed</key>
            <string>Yes</string>
            <key>Size</key>
            <integer>494384795648</integer>
            <key>SolidState</key>
            <true/>
            <key>SupportsGlobalPermissionsDisable</key>
            <true/>
            <key>SystemImage</key>
            <false/>
            <key>TotalSize</key>
            <integer>494384795648</integer>
            <key>VolumeAllocationBlockSize</key>
            <integer>4096</integer>
            <key>VolumeName</key>
            <string>Macintosh HD</string>
            <key>VolumeSize</key>
            <integer>0</integer>
            <key>VolumeUUID</key>
            <string>00000000-0000-0000-0000-000000000001</string>
            <key>WholeDisk</key>
            <false/>
            <key>Writable</key>
            <false/>
            <key>WritableMedia</key>
            <false/>
            <key>WritableVolume</key>
            <false/>
        </dict>
        </plist>
        """#

    /// Same command with the internal disk reporting a failing SMART status.
    static var diskutilInfoFailing: String {
        diskutilInfoBootVolume.replacingOccurrences(
            of: "<string>Verified</string>",
            with: "<string>Failing</string>"
        )
    }

    /// `diskutil info -plist` for a USB disk that does not pass SMART through.
    static let diskutilInfoExternalNotSupported = #"""
        <?xml version="1.0" encoding="UTF-8"?>
        <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
        <plist version="1.0">
        <dict>
            <key>BusProtocol</key>
            <string>USB</string>
            <key>DeviceIdentifier</key>
            <string>disk4</string>
            <key>Internal</key>
            <false/>
            <key>SMARTStatus</key>
            <string>Not Supported</string>
            <key>WholeDisk</key>
            <true/>
        </dict>
        </plist>
        """#

    /// An APFS volume plist without a SMARTStatus key, pointing at its physical store.
    static let diskutilInfoVolumeWithoutSmart = #"""
        <?xml version="1.0" encoding="UTF-8"?>
        <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
        <plist version="1.0">
        <dict>
            <key>APFSPhysicalStores</key>
            <array>
                <dict>
                    <key>APFSPhysicalStore</key>
                    <string>disk0s2</string>
                </dict>
            </array>
            <key>DeviceIdentifier</key>
            <string>disk3s3s1</string>
            <key>Internal</key>
            <true/>
        </dict>
        </plist>
        """#

    /// `tmutil listlocalsnapshots /` with no local snapshots.
    static let tmutilNoSnapshots = """
        Snapshots for disk /:

        """

    /// `tmutil listlocalsnapshots /` with three local snapshots.
    static let tmutilThreeSnapshots = """
        Snapshots for disk /:
        com.apple.TimeMachine.2026-12-08-101500.local
        com.apple.TimeMachine.2026-12-09-111500.local
        com.apple.TimeMachine.2026-12-10-121500.local

        """

    /// Older `tmutil` output without the header line.
    static let tmutilLegacyNoHeader = """
        com.apple.TimeMachine.2026-12-09-111500
        com.apple.TimeMachine.2026-12-10-121500

        """
}
