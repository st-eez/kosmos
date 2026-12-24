import Testing
@testable import KosmosRecovery

@Suite struct AdoptionTests {
    @Test func admittingAWindowClearsItsWindowAndAppFromUnadmitted() {
        var adoption = Adoption(hiddenApps: [10, 20], minimizedOwners: [101: 10, 301: 30])
        #expect(!adoption.isEmpty)
        adoption.admitted(101, pid: 10)
        #expect(adoption.unadmittedApps == [20])
        #expect(adoption.unadmittedWindows == [301: 30])
        adoption.admitted(301, pid: 30)
        #expect(adoption.unadmittedWindows.isEmpty)
    }

    @Test func revealReturnsOnlyUnadmittedEntriesStillConcealed() {
        var adoption = Adoption(hiddenApps: [10, 20, 40], minimizedOwners: [101: 10, 301: 30, 501: 50])
        adoption.admitted(101, pid: 10)
        let (apps, windows) = adoption.reveal(isAppConcealed: { $0 != 40 }, isWindowMinimized: { $0 != 501 })
        #expect(apps == [20])
        #expect(windows == [301])
    }
}
