import Foundation
import Testing
@testable import FaceLightCore

/// Stands in for the two lights so the controller's own logic can be tested: it applies CCT
/// payloads to an in-memory state per address the way a light does, and records every call.
@MainActor private final class SimulatedLink: LightLink {
    var states: [UInt16: FixtureState] = [
        8: FixtureState(asleep: false, mode: .cct, intensity: 0, kelvin: 3600),
        3: FixtureState(asleep: false, mode: .cct, intensity: 0, kelvin: 3600),
    ]
    /// Drops this many sends to an address before applying any.
    var ignoreSends: [UInt16: Int] = [:]
    var unreachable: Set<UInt16> = []
    var log: [String] = []

    func send(_ payload: Data, to address: UInt16) async throws {
        try await Task.sleep(for: .milliseconds(5))
        if unreachable.contains(address) { throw LinkError.noProxyFound }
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
        if unreachable.contains(address) { throw LinkError.noProxyFound }
        log.append("read \(address)")
        return states[address]!
    }
}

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
    #expect(link.log == ["send 8 4110K 300", "read 8", "send 3 4110K 130", "read 3"])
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
    #expect(results == [.failed(name: "Left", reason: "no light found nearby"), confirmed(right)])
}

@MainActor @Test func concurrentAppliesDoNotInterleave() async {
    let link = SimulatedLink()
    let controller = LightController(link: link, settleDelay: .zero)
    let warm = [LightTarget(name: "Left", address: 8, kelvin: 2700, intensity: 240),
                LightTarget(name: "Right", address: 3, kelvin: 2700, intensity: 100)]
    async let first = controller.apply([left, right])
    async let second = controller.apply(warm)
    _ = await (first, second)
    let a = ["send 8 4110K 300", "read 8", "send 3 4110K 130", "read 3"]
    let b = ["send 8 2700K 240", "read 8", "send 3 2700K 100", "read 3"]
    #expect(link.log == a + b || link.log == b + a)
}

@MainActor @Test func sendUnconfirmedDoesNotRead() async {
    let link = SimulatedLink()
    await LightController(link: link, settleDelay: .zero).sendUnconfirmed([left, right])
    #expect(link.log == ["send 8 4110K 300", "send 3 4110K 130"])
}

@MainActor @Test func readReportsEachLight() async {
    let link = SimulatedLink()
    link.unreachable = [3]
    let results = await LightController(link: link, settleDelay: .zero)
        .read([MeshFile.Light(name: "Left", address: 8, deviceKey: nil), MeshFile.Light(name: "Right", address: 3, deviceKey: nil)])
    #expect(results == [.confirmed(name: "Left", state: FixtureState(asleep: false, mode: .cct, intensity: 0, kelvin: 3600)),
                        .failed(name: "Right", reason: "no light found nearby")])
}

@MainActor @Test func confirmationUsesTheRoundingTheLightApplies() async {
    // 4114K is sent as 4110K, so a light reporting 4110K has confirmed it.
    let link = SimulatedLink()
    let odd = LightTarget(name: "Left", address: 8, kelvin: 4114, intensity: 300)
    let results = await LightController(link: link, settleDelay: .zero).apply([odd])
    #expect(results == [confirmed(left)])
}
