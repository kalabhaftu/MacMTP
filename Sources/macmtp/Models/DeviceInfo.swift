import Foundation


public enum MTPStorageType: String, Codable, Sendable, CaseIterable {
    case `internal` = "Internal Storage"
    case sdCard = "SD Card"
    case unknown = "Unknown Storage"

    public static func fromMTPCode(_ code: UInt16) -> MTPStorageType {
        switch code {
        case 0x0001, 0x0003:
            return .internal
        case 0x0002, 0x0004:
            return .sdCard
        default:
            return .unknown
        }
    }

    public var iconName: String {
        switch self {
        case .internal:
            return "internaldrive.fill"
        case .sdCard:
            return "sdcard.fill"
        case .unknown:
            return "questionmark.folder.fill"
        }
    }
}


public struct MTPStorageInfo: Identifiable, Codable, Hashable, Sendable {

    public let storageId: UInt32

    public let description: String

    public let totalCapacity: UInt64

    public let freeSpace: UInt64

    public let storageType: MTPStorageType


    public var id: UInt32 { storageId }

    // Devices can return all bits set for unknown storage metrics.
    var statusTotalBytes: Int64? { Int64(exactly: totalCapacity) }
    var statusFreeBytes: Int64? { Int64(exactly: freeSpace) }


    public var formattedTotal: String {
        guard let total = statusTotalBytes else { return "Unknown" }
        return FormatUtils.formatBytes(total)
    }

    public var formattedFree: String {
        guard let free = statusFreeBytes else { return "Unknown" }
        return FormatUtils.formatBytes(free)
    }

    public var formattedUsed: String {
        guard statusTotalBytes != nil, statusFreeBytes != nil else { return "Unknown" }
        let used = totalCapacity >= freeSpace ? totalCapacity - freeSpace : 0
        return FormatUtils.formatBytes(used)
    }

    public var usagePercent: Double {
        guard totalCapacity > 0, statusTotalBytes != nil, statusFreeBytes != nil else { return 0.0 }
        let used = Double(totalCapacity - min(freeSpace, totalCapacity))
        return used / Double(totalCapacity)
    }

    public var usageSummary: String {
        let pct = (usagePercent * 100.0)
        return "\(formattedUsed) / \(formattedTotal) used (\(String(format: "%.1f", pct))%)"
    }

    public static func processRawStorages(_ raw: [MTPStorageInfo]) -> [MTPStorageInfo] {
        guard !raw.isEmpty else { return [] }

        var uniqueStorages: [MTPStorageInfo] = []
        for storage in raw {
            let isDuplicate = uniqueStorages.contains { existing in
                existing.storageType == storage.storageType
                    && existing.totalCapacity == storage.totalCapacity
                    && existing.freeSpace == storage.freeSpace
                    && (existing.totalCapacity > 0 || existing.storageId == storage.storageId)
                    && existing.description.trimmingCharacters(in: .whitespacesAndNewlines)
                        .caseInsensitiveCompare(storage.description.trimmingCharacters(in: .whitespacesAndNewlines)) == .orderedSame
            }
            if !isDuplicate {
                uniqueStorages.append(storage)
            }
        }

        var descriptionCounts: [String: Int] = [:]
        for storage in uniqueStorages {
            let key = storage.description.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            descriptionCounts[key, default: 0] += 1
        }

        var seenCounts: [String: Int] = [:]
        return uniqueStorages.map { storage in
            let key = storage.description.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            if (descriptionCounts[key] ?? 0) > 1 {
                let index = (seenCounts[key] ?? 0) + 1
                seenCounts[key] = index
                return MTPStorageInfo(
                    storageId: storage.storageId,
                    description: "\(storage.description) (\(index))",
                    totalCapacity: storage.totalCapacity,
                    freeSpace: storage.freeSpace,
                    storageType: storage.storageType
                )
            }
            return storage
        }
    }
}


#if DEBUG
extension MTPStorageInfo {
    public static let mockInternal = MTPStorageInfo(
        storageId: 0x0001_0001,
        description: "Internal shared storage",
        totalCapacity: 128_849_018_880,
        freeSpace: 34_359_738_368,
        storageType: .internal
    )

    public static let mockSDCard = MTPStorageInfo(
        storageId: 0x0002_0001,
        description: "SD Card",
        totalCapacity: 64_424_509_440,
        freeSpace: 55_834_574_848,
        storageType: .sdCard
    )
}
#endif


public struct MTPDeviceInfo: Identifiable, Codable, Hashable, Sendable {

    public let manufacturer: String

    public let model: String

    public let serialNumber: String

    public let deviceVersion: String

    public var storages: [MTPStorageInfo]


    public var id: String {
        "\(manufacturer)_\(model)_\(serialNumber)"
    }


    public var displayName: String {
        if manufacturer.isEmpty { return model }
        if model.isEmpty { return manufacturer }
        if model.localizedCaseInsensitiveContains(manufacturer) {
            return model
        }
        return "\(manufacturer) \(model)"
    }

    private func storageSum(_ metric: KeyPath<MTPStorageInfo, UInt64>) -> UInt64 {
        var sum: UInt64 = 0
        for storage in storages {
            let (next, overflow) = sum.addingReportingOverflow(storage[keyPath: metric])
            guard !overflow else { return .max }
            sum = next
        }
        return sum
    }

    public var totalCapacity: UInt64 {
        storageSum(\.totalCapacity)
    }

    public var totalFreeSpace: UInt64 {
        storageSum(\.freeSpace)
    }

    public var formattedTotalCapacity: String {
        guard let total = Int64(exactly: totalCapacity) else { return "Unknown" }
        return FormatUtils.formatBytes(total)
    }

    public var formattedTotalFreeSpace: String {
        guard let free = Int64(exactly: totalFreeSpace) else { return "Unknown" }
        return FormatUtils.formatBytes(free)
    }

    public var hasStorage: Bool {
        !storages.isEmpty
    }

    public var summary: String {
        var parts = [displayName]
        if !deviceVersion.isEmpty {
            parts.append("v\(deviceVersion)")
        }
        return parts.joined(separator: " – ")
    }
}


#if DEBUG
extension MTPDeviceInfo {
    public static let mock = MTPDeviceInfo(
        manufacturer: "Google",
        model: "Pixel 8 Pro",
        serialNumber: "A1B2C3D4E5F6",
        deviceVersion: "14.0",
        storages: [
            .mockInternal,
            .mockSDCard,
        ]
    )

    public static let mockNoStorage = MTPDeviceInfo(
        manufacturer: "Samsung",
        model: "Galaxy S24 Ultra",
        serialNumber: "Z9Y8X7W6V5U4",
        deviceVersion: "One UI 6.1",
        storages: []
    )
}
#endif
