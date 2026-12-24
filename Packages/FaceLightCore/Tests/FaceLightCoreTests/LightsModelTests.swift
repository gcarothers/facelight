// Copyright 2026 Gavin Carothers
// SPDX-License-Identifier: Apache-2.0

import Foundation
import Testing
@testable import FaceLightCore

private let leftLight = MeshFile.Light(name: "Left", address: 8, deviceKey: nil)
private let rightLight = MeshFile.Light(name: "Right", address: 3, deviceKey: nil)

@MainActor private func model(_ link: SimulatedLink, settleDelay: Duration = .zero) -> LightsModel {
    LightsModel(controller: LightController(link: link, settleDelay: settleDelay), key: leftLight, fill: rightLight)
}

@MainActor private func percents(_ model: LightsModel) -> [Double] { model.rows.map(\.percent) }

@MainActor @Test func refreshShowsWhatTheLightsReport() async {
    let link = SimulatedLink()
    link.states[8] = FixtureState(asleep: false, mode: .cct, intensity: 320, kelvin: 3900)
    link.states[3] = FixtureState(asleep: false, mode: .cct, intensity: 140, kelvin: 3900)
    let model = model(link)
    await model.refresh()
    #expect(percents(model) == [32, 14])
    #expect(model.kelvin == 3900)
    #expect(model.anyLit)
    #expect(!model.hasWarning)
}

@MainActor @Test func sliderShowsTheKeyLightsColorTemperatureWhenTheyDiffer() async {
    let link = SimulatedLink()
    link.states[8] = FixtureState(asleep: false, mode: .cct, intensity: 0, kelvin: 3000)
    link.states[3] = FixtureState(asleep: false, mode: .cct, intensity: 0, kelvin: 5000)
    let model = model(link)
    await model.refresh()
    #expect(model.kelvin == 3000)
}

@MainActor @Test func lightsOnWithoutLocationUsesNightLevelsAndSaysSo() async {
    let link = SimulatedLink()
    let model = model(link)
    _ = await model.lightsOn(location: nil)
    #expect(percents(model) == [24, 10])
    #expect(model.kelvin == 2700)
    #expect(model.notice == "No location; using night levels")
}

@MainActor @Test func lightsOnWithLocationUsesTheTimeOfDay() async {
    let link = SimulatedLink()
    let model = model(link)
    _ = await model.lightsOn(location: nil)
    let sf = Coordinate(latitude: 37.7749, longitude: -122.4194)
    let noon = ISO8601DateFormatter().date(from: "2026-06-21T19:00:00Z")!
    let expected = CallLevels.levels(at: noon, location: sf).levels
    _ = await model.lightsOn(location: sf, at: noon)
    #expect(model.notice == nil)
    #expect(link.states[8] == FixtureState(asleep: false, mode: .cct, intensity: expected.keyPercent * 10, kelvin: expected.kelvin))
    #expect(link.states[3] == FixtureState(asleep: false, mode: .cct, intensity: expected.fillPercent * 10, kelvin: expected.kelvin))
}

@MainActor @Test func lightsOffKeepsEachLightsColorTemperature() async {
    let link = SimulatedLink()
    link.states[8] = FixtureState(asleep: false, mode: .cct, intensity: 320, kelvin: 3900)
    link.states[3] = FixtureState(asleep: false, mode: .cct, intensity: 140, kelvin: 4200)
    let model = model(link)
    await model.refresh()
    let results = await model.lightsOff()
    #expect(results.allSatisfy { if case .confirmed = $0 { true } else { false } })
    #expect(link.states[8] == FixtureState(asleep: false, mode: .cct, intensity: 0, kelvin: 3900))
    #expect(link.states[3] == FixtureState(asleep: false, mode: .cct, intensity: 0, kelvin: 4200))
    #expect(!model.anyLit)
}

@MainActor @Test func brightnessReleaseSetsOnlyThatLight() async {
    let link = SimulatedLink()
    let model = model(link)
    await model.refresh()
    await model.brightnessChanged("Left", percent: 40, editing: false)
    #expect(link.states[8]?.intensity == 400)
    #expect(link.states[3]?.intensity == 0)
    #expect(percents(model) == [40, 0])
}

@MainActor @Test func colorTemperatureReleaseSetsBothLightsAtTheirBrightness() async {
    let link = SimulatedLink()
    link.states[8] = FixtureState(asleep: false, mode: .cct, intensity: 320, kelvin: 3900)
    link.states[3] = FixtureState(asleep: false, mode: .cct, intensity: 140, kelvin: 3900)
    let model = model(link)
    await model.refresh()
    model.kelvin = 4500
    await model.kelvinChanged(4500, editing: false)
    #expect(link.states[8] == FixtureState(asleep: false, mode: .cct, intensity: 320, kelvin: 4500))
    #expect(link.states[3] == FixtureState(asleep: false, mode: .cct, intensity: 140, kelvin: 4500))
}

/// A release's read-back that lands after the slider has moved again must not move it back.
@MainActor @Test func staleReadBackDoesNotMoveTheSliderBack() async throws {
    let link = SimulatedLink()
    let model = model(link, settleDelay: .milliseconds(100))
    let release = Task { await model.brightnessChanged("Left", percent: 40, editing: false) }
    try await Task.sleep(for: .milliseconds(20))
    model.rows[0].percent = 60  // what the slider binding does as it moves
    await model.brightnessChanged("Left", percent: 60, editing: true)
    await release.value
    #expect(model.rows[0].percent == 60)
}

@MainActor @Test func unreachableLightShowsWhyAndWarns() async {
    let link = SimulatedLink()
    link.unreachable = [3]
    let model = model(link)
    await model.refresh()
    #expect(model.rows[0].failure == nil)
    #expect(model.rows[1].failure == "did not respond")
    #expect(model.hasWarning)
}

@MainActor @Test func setupProblemIsShownAndEveryCommandFailsWithIt() async {
    let model = LightsModel(setupProblem: "mesh.json has no light named Left")
    #expect(!model.controlsEnabled)
    #expect(model.notice == "mesh.json has no light named Left")
    #expect(await model.lightsOn(location: nil) == [.failed(name: "Left", reason: "mesh.json has no light named Left"),
                                                     .failed(name: "Right", reason: "mesh.json has no light named Left")])
    #expect(model.notice == "mesh.json has no light named Left")
}
