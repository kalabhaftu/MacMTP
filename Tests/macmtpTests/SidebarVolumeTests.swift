import Foundation
import Testing
@testable import macmtp

@Test @MainActor
func sidebarVolumeDiscoveryRunsOffMainThread() async {
    let result = await performVolumeWorkOffMain {
        [SidebarItem(
            id: Thread.isMainThread ? "main" : "background",
            name: "Test volume",
            iconName: "externaldrive.fill",
            path: "/",
            isVolume: true
        )]
    }

    #expect(result.first?.id == "background")
}

@Test @MainActor
func sidebarVolumeWorkFinishesBeforeRefreshingOnMain() async {
    let ranOnMain = await performVolumeWorkOffMain { Thread.isMainThread }
    #expect(!ranOnMain)
    MainActor.assertIsolated()
}
