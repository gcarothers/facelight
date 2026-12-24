import Foundation

/// Parses a hex string such as "0e00ff" into bytes. Test inputs are trusted, so bad hex traps.
func hex(_ string: String) -> Data {
    var data = Data()
    var index = string.startIndex
    while index < string.endIndex {
        let next = string.index(index, offsetBy: 2)
        data.append(UInt8(string[index..<next], radix: 16)!)
        index = next
    }
    return data
}

/// Recomputes the Amaran checksum (byte 0 = sum of bytes 1-9 mod 256) after a test edits a payload.
func withChecksum(_ bytes: [UInt8]) -> Data {
    var bytes = bytes
    bytes[0] = UInt8(bytes[1...].reduce(0) { $0 + Int($1) } & 0xFF)
    return Data(bytes)
}
