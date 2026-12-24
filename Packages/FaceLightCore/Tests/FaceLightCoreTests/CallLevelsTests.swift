// Copyright 2026 Gavin Carothers
// SPDX-License-Identifier: Apache-2.0

import Foundation
import Testing
@testable import FaceLightCore

// Reference values come from suncalc 1.9 (what amaran-cli uses) for San Francisco, test data only.
private let sf = Coordinate(latitude: 37.7749, longitude: -122.4194)
private func date(_ string: String) -> Date { ISO8601DateFormatter().date(from: string)! }

@Test(arguments: [("2026-06-21T19:00:00Z", 69.008), ("2026-12-21T17:00:00Z", 14.534),
                  ("2026-12-21T21:30:00Z", 25.830), ("2026-03-20T15:00:00Z", 8.257),
                  ("2026-12-22T06:00:00Z", -59.119)])
func altitudeMatchesSuncalc(_ time: String, _ degrees: Double) {
    let altitude = SunPosition.altitudeDegrees(at: date(time), latitude: sf.latitude, longitude: sf.longitude)
    #expect(abs(altitude - degrees) < 0.05)
}

@Test func solarNoonMatchesSuncalc() {
    let noon = SunPosition.solarNoon(near: date("2026-12-21T17:00:00Z"), latitude: sf.latitude, longitude: sf.longitude)
    #expect(abs(noon.timeIntervalSince(date("2026-12-21T20:09:05Z"))) < 30)
}

@Test func curvePositionIsAltitudeOverNoonAltitude() {
    #expect(abs(CallLevels.curvePosition(at: date("2026-12-21T17:00:00Z"), location: sf) - 14.534 / 28.786) < 0.005)
}

@Test func sunBelowHorizonIsZero() {
    #expect(CallLevels.curvePosition(at: date("2026-12-22T06:00:00Z"), location: sf) == 0)
}

@Test func polarNightIsZero() {
    let tromso = Coordinate(latitude: 69.65, longitude: 18.96)
    #expect(CallLevels.curvePosition(at: date("2026-12-21T10:43:00Z"), location: tromso) == 0)
}

@Test func levelsAtPositions() {
    #expect(CallLevels.levels(position: 0) == Settings.nightLevels)
    #expect(CallLevels.levels(position: 1) == Settings.dayLevels)
    #expect(CallLevels.levels(position: 0.5049) == LightLevels(keyPercent: 30, fillPercent: 13, kelvin: 4110))
    #expect(CallLevels.levels(position: 0.9120) == LightLevels(keyPercent: 34, fillPercent: 15, kelvin: 5250))
    #expect(CallLevels.levels(position: 1.7) == Settings.dayLevels)
    #expect(CallLevels.levels(position: -0.3) == Settings.nightLevels)
}

@Test func noLocationUsesNightLevels() {
    let result = CallLevels.levels(at: date("2026-06-21T19:00:00Z"), location: nil)
    #expect(result.levels == Settings.nightLevels)
    #expect(result.usedNightFallback)
}

@Test func withLocationNoFallback() {
    let result = CallLevels.levels(at: date("2026-06-21T19:00:00Z"), location: sf)
    #expect(result.usedNightFallback == false)
    #expect(result.levels == CallLevels.levels(position: CallLevels.curvePosition(at: date("2026-06-21T19:00:00Z"), location: sf)))
}

@Test func settingsMatchTheSpec() {
    #expect(Settings.keyLightName == "Left")
    #expect(Settings.fillLightName == "Right")
    #expect(Settings.appAddress == 0x7FFC)
    #expect(Settings.amaranCliMeshFileURL.path.hasSuffix("/Library/Application Support/amaran-cli/ble/mesh.json"))
    #expect(MeshKeychain.app.service == "name.carothers.FaceLight.mesh")
}
