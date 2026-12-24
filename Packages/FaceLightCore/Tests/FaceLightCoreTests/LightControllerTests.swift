// Copyright 2026 Gavin Carothers
// SPDX-License-Identifier: Apache-2.0

import Foundation
import Testing
@testable import FaceLightCore

private let left = LightTarget(name: "Left", address: 8, kelvin: 4110, intensity: 300)
private let right = LightTarget(name: "Right", address: 3, kelvin: 4110, intensity: 130)

private func confirmed(_ target: LightTarget) -> LightResult {
    .confirmed(name: target.name, state: FixtureState(asleep: false, mode: .cct, intensity: target.intensity,
                                                      kelvin: target.kelvin))
}

@MainActor @Test func confirmsBoth() async {
    let link = SimulatedLink()
    let results = await LightController(link: link, settleDelay: .zero).apply([left, right])
    #expect(results == [confirmed(left), confirmed(right)])
    #expect(link.log == ["send 8 4110K 300", "send 3 4110K 130", "read 8", "read 3"])
}

@MainActor @Test func resendsOnlyTheLightThatMismatched() async {
    let link = SimulatedLink()
    link.ignoreSends[3] = 1
    let results = await LightController(link: link, settleDelay: .zero).apply([left, right])
    #expect(results == [confirmed(left), confirmed(right)])
    #expect(link.log == ["send 8 4110K 300", "send 3 4110K 130", "read 8", "read 3", "send 3 4110K 130", "read 3"])
}

@MainActor @Test func bothLightsShareOneSettleWait() async {
    let link = SimulatedLink()
    let clock = ContinuousClock()
    let start = clock.now
    _ = await LightController(link: link, settleDelay: .milliseconds(300)).apply([left, right])
    // One light at a time would wait the settle delay twice, 600 ms.
    #expect(clock.now - start < .milliseconds(500))
}

@MainActor @Test func connectionDropWhileSendingFailsEveryUnconfirmedLight() async {
    let link = SimulatedLink()
    link.connectionErrorOnSendTo = 3
    let results = await LightController(link: link, settleDelay: .zero).apply([left, right])
    #expect(results == [.failed(name: "Left", reason: "could not connect"), .failed(name: "Right", reason: "could not connect")])
    #expect(link.log == ["send 8 4110K 300"])
}

@MainActor @Test func resendsOnceOnMismatch() async {
    let link = SimulatedLink()
    link.ignoreSends[8] = 1
    let results = await LightController(link: link, settleDelay: .zero).apply([left])
    #expect(results == [confirmed(left)])
    #expect(link.log == ["send 8 4110K 300", "read 8", "send 8 4110K 300", "read 8"])
}

@MainActor @Test func failsAfterSecondMismatch() async {
    let link = SimulatedLink()
    link.ignoreSends[8] = 2
    let results = await LightController(link: link, settleDelay: .zero).apply([left])
    #expect(results == [.failed(name: "Left", reason: "did not confirm the change")])
}

@MainActor @Test func unreachableLightFailsAndOtherStillSet() async {
    let link = SimulatedLink()
    link.unreachable = [8]
    let results = await LightController(link: link, settleDelay: .zero).apply([left, right])
    #expect(results == [.failed(name: "Left", reason: "did not respond"), confirmed(right)])
}

@MainActor @Test func connectionFailureFailsBothAfterOneAttempt() async {
    let link = SimulatedLink()
    link.connectionError = .noProxyFound
    let controller = LightController(link: link, settleDelay: .zero)
    let failedBoth: [LightResult] = [.failed(name: "Left", reason: "no light found nearby"),
                                    .failed(name: "Right", reason: "no light found nearby")]
    #expect(await controller.apply([left, right]) == failedBoth)
    #expect(link.connectAttempts == 1)
    #expect(await controller.read([MeshFile.Light(name: "Left", address: 8, deviceKey: nil),
                                   MeshFile.Light(name: "Right", address: 3, deviceKey: nil)]) == failedBoth)
    #expect(link.connectAttempts == 2)
}

@MainActor @Test func concurrentAppliesDoNotInterleave() async {
    let link = SimulatedLink()
    let controller = LightController(link: link, settleDelay: .zero)
    let warm = [LightTarget(name: "Left", address: 8, kelvin: 2700, intensity: 240),
                LightTarget(name: "Right", address: 3, kelvin: 2700, intensity: 100)]
    async let first = controller.apply([left, right])
    async let second = controller.apply(warm)
    _ = await (first, second)
    let a = ["send 8 4110K 300", "send 3 4110K 130", "read 8", "read 3"]
    let b = ["send 8 2700K 240", "send 3 2700K 100", "read 8", "read 3"]
    #expect(link.log == a + b || link.log == b + a)
}

private func left(_ intensity: Int) -> LightTarget {
    LightTarget(name: "Left", address: 8, kelvin: 4110, intensity: intensity)
}

@MainActor @Test func dragDoesNotRead() async {
    let link = SimulatedLink()
    let controller = LightController(link: link, settleDelay: .zero)
    controller.drag([left, right])
    await controller.waitForDrags()
    #expect(link.log == ["send 8 4110K 300", "send 3 4110K 130"])
}

@MainActor @Test func dragSendsOnlyTheNewestPendingValue() async {
    let link = SimulatedLink()
    let controller = LightController(link: link, settleDelay: .zero)
    controller.drag([left(100)])
    controller.drag([left(200)])
    controller.drag([left(300)])
    await controller.waitForDrags()
    #expect(link.log == ["send 8 4110K 300"])
}

@MainActor @Test func dragNeverDropsTheLastValue() async throws {
    let link = SimulatedLink()
    let controller = LightController(link: link, settleDelay: .zero, dragInterval: .milliseconds(200))
    controller.drag([left(100)])
    try await Task.sleep(for: .milliseconds(30))  // the first send is out; the next waits for the interval
    controller.drag([left(200)])
    controller.drag([left(300)])
    await controller.waitForDrags()
    #expect(link.log == ["send 8 4110K 100", "send 8 4110K 300"])
}

@MainActor @Test func dragSendsAtMostOncePerInterval() async throws {
    let link = SimulatedLink()
    let controller = LightController(link: link, settleDelay: .zero, dragInterval: .milliseconds(200))
    let start = ContinuousClock.now
    controller.drag([left(100)])
    try await Task.sleep(for: .milliseconds(30))  // the first send is done well within the interval
    controller.drag([left(300)])
    await controller.waitForDrags()
    #expect(link.log == ["send 8 4110K 100", "send 8 4110K 300"])
    #expect(ContinuousClock.now - start >= .milliseconds(200))
}

@MainActor @Test func dragKeepsEachLightsNewestValue() async {
    let link = SimulatedLink()
    let controller = LightController(link: link, settleDelay: .zero)
    controller.drag([left(100), right])
    controller.drag([left(200)])
    await controller.waitForDrags()
    #expect(link.log == ["send 8 4110K 200", "send 3 4110K 130"])
}

@MainActor @Test func applyReplacesThePendingDragAndConfirms() async {
    let link = SimulatedLink()
    let controller = LightController(link: link, settleDelay: .zero)
    controller.drag([left(100)])
    controller.drag([left(200)])
    let results = await controller.apply([left(400)])
    await controller.waitForDrags()
    #expect(link.log == ["send 8 4110K 400", "read 8"])
    #expect(results == [confirmed(left(400))])
}

/// A Shortcut's Lights On arriving while a drag value waits for the interval must not be undone
/// by that older drag value afterwards.
@MainActor @Test func applyDuringADragIsNotUndoneByIt() async throws {
    let link = SimulatedLink()
    let controller = LightController(link: link, settleDelay: .zero, dragInterval: .milliseconds(200))
    controller.drag([left(100)])
    try await Task.sleep(for: .milliseconds(30))
    controller.drag([left(200)])
    _ = await controller.apply([left(400)])
    await controller.waitForDrags()
    #expect(link.log == ["send 8 4110K 100", "send 8 4110K 400", "read 8"])
    #expect(link.states[8]?.intensity == 400)
}

@MainActor @Test func dragAfterApplyIsStillThrottled() async throws {
    let link = SimulatedLink()
    let controller = LightController(link: link, settleDelay: .zero, dragInterval: .milliseconds(200))
    controller.drag([left(100)])
    try await Task.sleep(for: .milliseconds(30))
    _ = await controller.apply([left(400)])
    controller.drag([left(500)])
    try await Task.sleep(for: .milliseconds(30))
    controller.drag([left(600)])
    await controller.waitForDrags()
    #expect(link.log == ["send 8 4110K 100", "send 8 4110K 400", "read 8", "send 8 4110K 600"])
}

@MainActor @Test func readReportsEachLight() async {
    let link = SimulatedLink()
    link.unreachable = [3]
    let results = await LightController(link: link, settleDelay: .zero)
        .read([MeshFile.Light(name: "Left", address: 8, deviceKey: nil), MeshFile.Light(name: "Right", address: 3, deviceKey: nil)])
    #expect(results == [.confirmed(name: "Left", state: FixtureState(asleep: false, mode: .cct, intensity: 0, kelvin: 3600)),
                        .failed(name: "Right", reason: "did not respond")])
}

@MainActor @Test func confirmationUsesTheRoundingTheLightApplies() async {
    // 4114K is sent as 4110K, so a light reporting 4110K has confirmed it.
    let link = SimulatedLink()
    let odd = LightTarget(name: "Left", address: 8, kelvin: 4114, intensity: 300)
    let results = await LightController(link: link, settleDelay: .zero).apply([odd])
    #expect(results == [confirmed(left)])
}

@MainActor @Test func applyDoesNotWaitOutTheDragInterval() async throws {
    let link = SimulatedLink()
    let controller = LightController(link: link, settleDelay: .zero, dragInterval: .seconds(2))
    let start = ContinuousClock.now
    controller.drag([left(100)])
    try await Task.sleep(for: .milliseconds(30))
    let results = await controller.apply([left(400)])
    #expect(ContinuousClock.now - start < .seconds(1))
    #expect(link.log == ["send 8 4110K 100", "send 8 4110K 400", "read 8"])
    #expect(results == [confirmed(left(400))])
}

@Test func resultNamesItsLight() {
    #expect(confirmed(left).name == "Left")
    #expect(LightResult.failed(name: "Right", reason: "could not connect").name == "Right")
}
