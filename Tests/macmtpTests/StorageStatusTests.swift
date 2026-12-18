import Testing
@testable import macmtp

@Test
func storageStatusOmitsUnrepresentableMetricsIndependently() {
    func storage(total: UInt64, free: UInt64) -> MTPStorageInfo {
        MTPStorageInfo(storageId: 1, description: "Phone", totalCapacity: total,
                       freeSpace: free, storageType: .internal)
    }

    let unknownTotal = storage(total: .max, free: 1024)
    #expect(unknownTotal.statusTotalBytes == nil)
    #expect(unknownTotal.statusFreeBytes == 1024)

    let unknownFree = storage(total: UInt64(Int64.max), free: UInt64(Int64.max) + 1)
    #expect(unknownFree.statusTotalBytes == Int64.max)
    #expect(unknownFree.statusFreeBytes == nil)
    #expect(storage(total: 4096, free: 0).statusFreeBytes == 0)

    let device = MTPDeviceInfo(manufacturer: "", model: "", serialNumber: "", deviceVersion: "",
                               storages: [storage(total: .max, free: .max), storage(total: 4096, free: 1)])
    #expect(device.totalCapacity == UInt64.max)
    #expect(device.totalFreeSpace == UInt64.max)
    #expect(device.formattedTotalCapacity == "Unknown")
    #expect(device.formattedTotalFreeSpace == "Unknown")
}
