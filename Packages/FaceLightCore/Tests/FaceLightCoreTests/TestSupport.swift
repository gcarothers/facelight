// Copyright 2026 Gavin Carothers
// SPDX-License-Identifier: Apache-2.0

import Foundation
@testable import FaceLightCore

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

/// Stands in for the two lights so the controller's own logic can be tested: it applies CCT
/// payloads to an in-memory state per address the way a light does, and records every call.
@MainActor final class SimulatedLink: LightLink {
    var states: [UInt16: FixtureState] = [
        8: FixtureState(asleep: false, mode: .cct, intensity: 0, kelvin: 3600),
        3: FixtureState(asleep: false, mode: .cct, intensity: 0, kelvin: 3600),
    ]
    /// Drops this many sends to an address before applying any.
    var ignoreSends: [UInt16: Int] = [:]
    /// Lights that are unpowered: the mesh accepts sends to them, but they never reply.
    var unreachable: Set<UInt16> = []
    /// When set, the link itself is down (no proxy, Bluetooth off): every call throws it.
    var connectionError: LinkError?
    /// When set, the connection drops (`connectFailed`) as a send to this address starts.
    var connectionErrorOnSendTo: UInt16?
    private(set) var connectAttempts = 0
    var log: [String] = []

    func send(_ payload: Data, to address: UInt16) async throws {
        try await Task.sleep(for: .milliseconds(5))
        if let connectionError { connectAttempts += 1; throw connectionError }
        if connectionErrorOnSendTo == address { throw LinkError.connectFailed }
        if unreachable.contains(address) { return }
        var reply = [UInt8](payload)
        reply[1] |= 1
        reply[9] = 0x02
        let state = AmaranPayload.decodeState(withChecksum(reply))!
        log.append("send \(address) \(state.kelvin!)K \(state.intensity)")
        if let remaining = ignoreSends[address], remaining > 0 {
            ignoreSends[address] = remaining - 1
            return
        }
        states[address] = state
    }

    func readState(of address: UInt16) async throws -> FixtureState {
        try await Task.sleep(for: .milliseconds(5))
        if let connectionError { connectAttempts += 1; throw connectionError }
        if unreachable.contains(address) { throw LinkError.noReply }
        log.append("read \(address)")
        return states[address]!
    }
}
