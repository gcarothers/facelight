import Foundation

/// One light and the color temperature and intensity it should end up at.
public struct LightTarget: Equatable, Sendable {
    public let name: String
    public let address: UInt16
    public let kelvin: Int
    /// Tenths of a percent, 0-1000.
    public let intensity: Int

    public init(name: String, address: UInt16, kelvin: Int, intensity: Int) {
        self.name = name
        self.address = address
        self.kelvin = kelvin
        self.intensity = intensity
    }
}

public enum LightResult: Equatable, Sendable {
    /// The light reported this state back.
    case confirmed(name: String, state: FixtureState)
    case failed(name: String, reason: String)

    public var name: String {
        switch self {
        case .confirmed(let name, _), .failed(let name, _): name
        }
    }
}

/// Changes lights and only reports a change once the light has read it back.
///
/// Every call runs to completion before the next one starts, in call order, so a Shortcut firing
/// during a slider drag, or a double press, never interleaves messages to the lights.
@MainActor public final class LightController {
    static let notConfirmed = "did not confirm the change"

    private let link: LightLink
    private let settleDelay: Duration
    private let dragInterval: Duration
    private var tail: Task<Void, Never>?
    /// The newest drag target per light not yet sent, in the order the lights were first dragged.
    private var pendingDrags: [LightTarget] = []
    private var dragPump: Task<Void, Never>?

    public init(link: LightLink, settleDelay: Duration = .milliseconds(700),
                dragInterval: Duration = .milliseconds(250)) {
        self.link = link
        self.settleDelay = settleDelay
        self.dragInterval = dragInterval
    }

    /// Sets each target in order: send, wait for the light to settle, read back; on a mismatch,
    /// send and read once more. A light that fails does not stop the next one.
    public func apply(_ targets: [LightTarget]) async -> [LightResult] {
        await serialized { [self] in
            var results: [LightResult] = []
            for target in targets { results.append(await set(target)) }
            return results
        }
    }

    public func read(_ lights: [MeshFile.Light]) async -> [LightResult] {
        await serialized { [self] in
            var results: [LightResult] = []
            for light in lights {
                do {
                    results.append(.confirmed(name: light.name, state: try await link.readState(of: light.address)))
                } catch {
                    results.append(.failed(name: light.name, reason: Self.reason(for: error)))
                }
            }
            return results
        }
    }

    /// For slider drags. Keeps only the newest target per light and sends it as soon as the
    /// lights are free, at most once per `dragInterval`, so a fast drag never queues up stale
    /// values and the last position is never dropped. Sends without reading back, ignoring errors.
    public func drag(_ targets: [LightTarget]) {
        for target in targets {
            if let index = pendingDrags.firstIndex(where: { $0.address == target.address }) {
                pendingDrags[index] = target
            } else {
                pendingDrags.append(target)
            }
        }
        if dragPump == nil { dragPump = Task { await pumpDrags() } }
    }

    /// Ends a drag: the release values replace any drag not yet sent, and are confirmed like `apply`.
    public func release(_ targets: [LightTarget]) async -> [LightResult] {
        pendingDrags.removeAll { pending in targets.contains { $0.address == pending.address } }
        dragPump?.cancel()  // cuts short the wait between sends; a send already started still finishes
        await waitForDrags()
        return await apply(targets)
    }

    func waitForDrags() async {
        await dragPump?.value
    }

    private func pumpDrags() async {
        while !pendingDrags.isEmpty {
            let batch = pendingDrags
            pendingDrags = []
            await serialized { [self] in
                for target in batch {
                    try? await link.send(AmaranPayload.cct(kelvin: target.kelvin, intensity: target.intensity), to: target.address)
                }
            }
            // Waits even when nothing is pending, so a move right after this send also waits.
            try? await Task.sleep(for: dragInterval)
        }
        dragPump = nil
    }

    private func set(_ target: LightTarget) async -> LightResult {
        let payload = AmaranPayload.cct(kelvin: target.kelvin, intensity: target.intensity)
        do {
            for _ in 0..<2 {
                try await link.send(payload, to: target.address)
                try await Task.sleep(for: settleDelay)
                let state = try await link.readState(of: target.address)
                if matches(state, target) { return .confirmed(name: target.name, state: state) }
            }
            return .failed(name: target.name, reason: Self.notConfirmed)
        } catch {
            return .failed(name: target.name, reason: Self.reason(for: error))
        }
    }

    /// Compares against what `AmaranPayload.cct` actually sent, after its clamping and rounding.
    private func matches(_ state: FixtureState, _ target: LightTarget) -> Bool {
        state.mode == .cct
            && state.intensity == min(1000, max(0, target.intensity))
            && state.kelvin == AmaranPayload.roundedKelvin(target.kelvin)
    }

    private static func reason(for error: Error) -> String {
        (error as? LinkError)?.reason ?? "could not connect"
    }

    /// Runs `work` after every earlier call has finished.
    private func serialized<T: Sendable>(_ work: @escaping @MainActor () async -> T) async -> T {
        let previous = tail
        let task = Task { @MainActor in
            await previous?.value
            return await work()
        }
        tail = Task { _ = await task.value }
        return await task.value
    }
}
