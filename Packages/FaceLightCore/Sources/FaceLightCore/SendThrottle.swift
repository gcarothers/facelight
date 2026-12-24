import Foundation

/// Limits how often a slider drag sends to the lights, so the mesh is not flooded.
public struct SendThrottle {
    private let interval: Duration
    private var lastSent: ContinuousClock.Instant?

    public init(interval: Duration = .milliseconds(250)) {
        self.interval = interval
    }

    /// True, and counts as a send, when at least `interval` has passed since the last send.
    public mutating func shouldSend(at instant: ContinuousClock.Instant) -> Bool {
        if let lastSent, instant - lastSent < interval { return false }
        lastSent = instant
        return true
    }
}
