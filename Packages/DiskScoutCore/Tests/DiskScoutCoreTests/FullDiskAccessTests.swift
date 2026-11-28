import Foundation
import Testing
@testable import DiskScoutCore

@Suite("Full Disk Access probe")
struct FullDiskAccessTests {
    private func probe(_ results: [String: Int32]) -> FullDiskAccessProbe {
        FullDiskAccessProbe(probePaths: ["a", "b", "c"]) { results[$0] ?? ENOENT }
    }

    @Test func grantedWhenAProtectedFileOpens() {
        #expect(probe(["a": 0]).check() == .granted)
    }

    @Test func deniedOnPermissionErrors() {
        #expect(probe(["a": EPERM]).check() == .denied)
        #expect(probe(["a": EACCES]).check() == .denied)
    }

    @Test func missingFilesAreSkipped() {
        #expect(probe(["a": ENOENT, "b": 0]).check() == .granted)
        #expect(probe(["a": ENOENT, "b": EPERM]).check() == .denied)
    }

    @Test func undeterminedWhenNothingExists() {
        #expect(probe([:]).check() == .undetermined)
    }

    @Test func realProbeDoesNotCrash() {
        let status = FullDiskAccessProbe().check()
        #expect([.granted, .denied, .undetermined].contains(status))
    }
}
