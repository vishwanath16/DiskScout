import Foundation

public enum ByteFormat {
    /// Decimal units, matching Finder ("245.1 GB").
    public static func string(_ bytes: Int64) -> String {
        bytes == 0 ? "0 bytes" : bytes.formatted(.byteCount(style: .file))
    }
}
