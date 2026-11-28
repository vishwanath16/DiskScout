import Testing
@testable import DiskScoutCore

@Suite("Memory layout")
struct LayoutSizeTests {
    /// Documented as 72 bytes per item (README/CONTRIBUTING); also part of the cache format.
    @Test func fileNodeStride() {
        #expect(MemoryLayout<FileNode>.stride == 72)
    }
}
