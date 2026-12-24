import Foundation
import Testing
@testable import FaceLightCore

private let leftLight = MeshFile.Light(name: "Left", address: 8, deviceKey: nil)
private let rightLight = MeshFile.Light(name: "Right", address: 3, deviceKey: nil)

@Test func onTargetsUseLevels() {
    let targets = Commands.onTargets(LightLevels(keyPercent: 30, fillPercent: 13, kelvin: 4110), key: leftLight, fill: rightLight)
    #expect(targets == [LightTarget(name: "Left", address: 8, kelvin: 4110, intensity: 300),
                        LightTarget(name: "Right", address: 3, kelvin: 4110, intensity: 130)])
}

@Test func offTargetsKeepLastKelvinOrDefault() {
    let targets = Commands.offTargets(key: leftLight, fill: rightLight, lastKelvin: [8: 3900])
    #expect(targets == [LightTarget(name: "Left", address: 8, kelvin: 3900, intensity: 0),
                        LightTarget(name: "Right", address: 3, kelvin: 2700, intensity: 0)])
}

@Test func manualKelvinClampsAndSteps() {
    #expect(Commands.manualKelvin(3904.9) == 3900)
    #expect(Commands.manualKelvin(3905.1) == 3910)
    #expect(Commands.manualKelvin(100) == 2300)
    #expect(Commands.manualKelvin(12000) == 10000)
}

@Test func percentToIntensity() {
    #expect(Commands.intensity(percent: 32.4) == 320)
    #expect(Commands.intensity(percent: 150) == 1000)
    #expect(Commands.intensity(percent: -5) == 0)
}

@Test func throttleAllowsFourPerSecond() {
    var throttle = SendThrottle()
    let start = ContinuousClock.now
    let pattern = [0.0, 0.1, 0.26, 0.3, 0.52].map { throttle.shouldSend(at: start + .milliseconds(Int($0 * 1000))) }
    #expect(pattern == [true, false, true, false, true])
}
