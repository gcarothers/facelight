// Copyright 2026 Gavin Carothers
// SPDX-License-Identifier: Apache-2.0

import Foundation

/// The one thing light control needs from the mesh: send an Amaran payload to a light, and read a
/// light's state. `MeshSession` is the real one.
@MainActor public protocol LightLink: AnyObject {
    func readState(of address: UInt16) async throws -> FixtureState
    func send(_ payload: Data, to address: UInt16) async throws
}

public enum LinkError: Error, Equatable {
    case bluetoothOff
    case bluetoothDenied
    case noProxyFound
    case connectFailed
    case noReply

    /// The text the menu shows under a light that failed.
    public var reason: String {
        switch self {
        case .bluetoothOff: "Bluetooth is off"
        case .bluetoothDenied: "Bluetooth permission denied"
        case .noProxyFound: "no light found nearby"
        case .connectFailed: "could not connect"
        case .noReply: "did not respond"
        }
    }
}
