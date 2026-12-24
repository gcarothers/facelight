// Copyright 2026 Gavin Carothers
// SPDX-License-Identifier: Apache-2.0

import Foundation
import Testing
@testable import FaceLightCore

// Vectors were captured from Gavin's Ace 25c lights by the 2026-12-24 spike.

@Test func readStateVector() {
    #expect(AmaranPayload.readState() == hex("0e00000000000000000e"))
}

@Test func cctVectors() {
    #expect(AmaranPayload.cct(kelvin: 3900, intensity: 100) == hex("54000000004061181982"))
    #expect(AmaranPayload.cct(kelvin: 3900, intensity: 0) == hex("3b000000004061180082"))
}

@Test func cctClampsAndRounds() {
    #expect(AmaranPayload.cct(kelvin: 3904, intensity: 100) == AmaranPayload.cct(kelvin: 3900, intensity: 100))
    #expect(AmaranPayload.cct(kelvin: 1000, intensity: 0) == AmaranPayload.cct(kelvin: 2300, intensity: 0))
    #expect(AmaranPayload.cct(kelvin: 20000, intensity: 5000) == AmaranPayload.cct(kelvin: 10000, intensity: 1000))
}

@Test func decodesReplies() {
    #expect(AmaranPayload.decodeState(hex("da010000004081160002"))
        == FixtureState(asleep: false, mode: .cct, intensity: 0, kelvin: 3600))
    #expect(AmaranPayload.decodeState(hex("d5010000004061181902"))
        == FixtureState(asleep: false, mode: .cct, intensity: 100, kelvin: 3900))
    #expect(AmaranPayload.decodeState(hex("bc010000004061180002"))
        == FixtureState(asleep: false, mode: .cct, intensity: 0, kelvin: 3900))
}

@Test func roundTrip() {
    // A light replying with the CCT we sent: same field, awake bit set, mode byte 2 instead of type 0x82.
    var reply = [UInt8](AmaranPayload.cct(kelvin: 2700, intensity: 240))
    reply[1] |= 1
    reply[9] = 0x02
    let state = AmaranPayload.decodeState(withChecksum(reply))
    #expect(state?.intensity == 240)
    #expect(state?.kelvin == 2700)
    #expect(state?.asleep == false)
}

@Test func asleepWhenAwakeBitClear() {
    var reply = [UInt8](hex("d5010000004061181902"))
    reply[1] &= ~1
    #expect(AmaranPayload.decodeState(withChecksum(reply))?.asleep == true)
}

@Test func rejectsBadChecksumAndLength() {
    #expect(AmaranPayload.decodeState(hex("db010000004081160002")) == nil)
    #expect(AmaranPayload.decodeState(hex("da0100000040811600")) == nil)
}

@Test func rejectsExtendedCctEncoding() {
    // Bit 42 of the field is byte 5, bit 2.
    var reply = [UInt8](hex("d5010000004061181902"))
    reply[5] |= 0x04
    #expect(AmaranPayload.decodeState(withChecksum(reply)) == nil)
}

@Test func hsiModeHasNoKelvin() {
    var reply = [UInt8](hex("d5010000004061181902"))
    reply[9] = 0x01
    let state = AmaranPayload.decodeState(withChecksum(reply))
    #expect(state?.mode == .hsi)
    #expect(state?.kelvin == nil)
}
