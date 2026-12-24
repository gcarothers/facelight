// Copyright 2026 Gavin Carothers
// SPDX-License-Identifier: Apache-2.0
// Portions ported from amaran-cli (MIT License); see NOTICE.

import Foundation

/// A light's state as it reported it in a reply.
public struct FixtureState: Equatable, Sendable {
    public enum Mode: Equatable, Sendable {
        case cct, hsi, effect
        case other(Int)
    }

    public let asleep: Bool
    public let mode: Mode
    /// Tenths of a percent, 0-1000.
    public let intensity: Int
    /// Set only in `.cct` mode.
    public let kelvin: Int?

    public init(asleep: Bool, mode: Mode, intensity: Int, kelvin: Int?) {
        self.asleep = asleep
        self.mode = mode
        self.intensity = intensity
        self.kelvin = kelvin
    }
}

/// The Amaran lighting payload carried in mesh access messages with opcode 0x26.
///
/// Ten bytes: a 72-bit little-endian field (bytes 0-7 are its low 64 bits, byte 8 bits 64-71),
/// a type byte at 9, and a checksum written over byte 0 last (sum of bytes 1-9 mod 256).
/// Ported from amaran-cli's `src/ble/packets.ts` and `src/ble/telink.ts`.
public enum AmaranPayload {
    public static let opCode: UInt32 = 0x26
    public static let replyOpCodes: Set<UInt32> = [0x26, 0x27]

    static let kelvinRange = 2300...10000
    static let intensityRange = 0...1000

    public static func readState() -> Data {
        payload(type: 0x0E, field: Field())
    }

    /// Sets color temperature and intensity. Kelvin is clamped to the Ace 25c's range and rounded
    /// to 10K, the light's unit; intensity is clamped to 0-1000. G/M tint is always neutral.
    public static func cct(kelvin: Int, intensity: Int) -> Data {
        var field = Field()
        field.set(UInt64(clamp(intensity, intensityRange)), at: 62, width: 10)
        field.set(UInt64(roundedKelvin(kelvin) / 10), at: 52, width: 10)
        field.set(10, at: 45, width: 7)  // tint: 10 means G/M 0
        return payload(type: 0x82, field: field)
    }

    /// The kelvin value `cct(kelvin:intensity:)` actually sends for a requested kelvin.
    public static func roundedKelvin(_ kelvin: Int) -> Int {
        clamp(Int((Double(kelvin) / 10).rounded()) * 10, kelvinRange)
    }

    /// Decodes a state reply's 10 parameter bytes. Returns nil for a wrong length, a bad checksum,
    /// or the extended-CCT encoding, which these lights are not expected to send.
    public static func decodeState(_ data: Data) -> FixtureState? {
        let bytes = [UInt8](data)
        guard bytes.count == 10, checksum(bytes) == bytes[0] else { return nil }
        let field = Field(bytes: bytes)
        let modeByte = Int(bytes[9] & 0x7F)
        let mode: FixtureState.Mode = switch modeByte {
        case 2: .cct
        case 1: .hsi
        case 7: .effect
        default: .other(modeByte)
        }
        var kelvin: Int?
        if mode == .cct {
            guard field.get(at: 42, width: 1) == 0 else { return nil }
            kelvin = Int(field.get(at: 52, width: 10)) * 10
        }
        return FixtureState(asleep: bytes[1] & 1 == 0, mode: mode,
                            intensity: Int(field.get(at: 62, width: 10)), kelvin: kelvin)
    }

    private static func payload(type: UInt8, field: Field) -> Data {
        var bytes = field.bytes
        bytes[9] = type
        bytes[0] = checksum(bytes)
        return Data(bytes)
    }

    private static func checksum(_ bytes: [UInt8]) -> UInt8 {
        UInt8(bytes[1...].reduce(0) { $0 + Int($1) } & 0xFF)
    }

    private static func clamp(_ value: Int, _ range: ClosedRange<Int>) -> Int {
        min(range.upperBound, max(range.lowerBound, value))
    }
}

/// The 72-bit field: `low` holds bits 0-63, `high` bits 64-71.
private struct Field {
    var low: UInt64 = 0
    var high: UInt8 = 0

    init() {}

    init(bytes: [UInt8]) {
        for i in 0..<8 { low |= UInt64(bytes[i]) << (8 * UInt64(i)) }
        high = bytes[8]
    }

    var bytes: [UInt8] {
        var bytes = (0..<8).map { UInt8((low >> (8 * UInt64($0))) & 0xFF) }
        bytes.append(high)
        bytes.append(0)
        return bytes
    }

    func get(at offset: Int, width: Int) -> UInt64 {
        var value: UInt64 = 0
        for bit in 0..<width where self.bit(offset + bit) { value |= 1 << UInt64(bit) }
        return value
    }

    mutating func set(_ value: UInt64, at offset: Int, width: Int) {
        for bit in 0..<width { setBit(offset + bit, value >> UInt64(bit) & 1 == 1) }
    }

    private func bit(_ index: Int) -> Bool {
        index < 64 ? low >> UInt64(index) & 1 == 1 : high >> UInt8(index - 64) & 1 == 1
    }

    private mutating func setBit(_ index: Int, _ on: Bool) {
        if index < 64 {
            if on { low |= 1 << UInt64(index) } else { low &= ~(1 << UInt64(index)) }
        } else {
            if on { high |= 1 << UInt8(index - 64) } else { high &= ~(1 << UInt8(index - 64)) }
        }
    }
}
