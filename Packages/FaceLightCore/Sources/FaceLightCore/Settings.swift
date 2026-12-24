// Copyright 2026 Gavin Carothers
// SPDX-License-Identifier: Apache-2.0

import Foundation

/// Light levels for a call: brightness in percent for each light, and one color temperature.
public struct LightLevels: Equatable, Sendable {
    public let keyPercent: Int
    public let fillPercent: Int
    public let kelvin: Int

    public init(keyPercent: Int, fillPercent: Int, kelvin: Int) {
        self.keyPercent = keyPercent
        self.fillPercent = fillPercent
        self.kelvin = kelvin
    }
}

public struct Coordinate: Equatable, Sendable, Codable {
    public let latitude: Double
    public let longitude: Double

    public init(latitude: Double, longitude: Double) {
        self.latitude = latitude
        self.longitude = longitude
    }
}

/// FaceLight's fixed configuration. Changing any of these is a code change by design.
public enum Settings {
    public static let keyLightName = "Left"
    public static let fillLightName = "Right"

    /// Levels with the sun down, and at today's highest sun. Lights On interpolates between them.
    public static let nightLevels = LightLevels(keyPercent: 24, fillPercent: 10, kelvin: 2700)
    public static let dayLevels = LightLevels(keyPercent: 35, fillPercent: 15, kelvin: 5500)

    /// The range the Color temp slider covers. The Ace 25c accepts 2300-10000K, but past its white
    /// LEDs' range the mixed light did not look right to Gavin, so the slider keeps to 2700-6500K.
    public static let kelvinRange = 2700...6500

    /// FaceLight's own mesh unicast address. 0x7FFE belongs to the amaran-cli daemon, 0x7FFD to the
    /// spike, and 0x0001 to Amaran Desktop; reusing any of them would collide sequence numbers.
    public static let appAddress: UInt16 = 0x7FFC

    /// Must never change: NordicMesh persists FaceLight's sequence number under this UUID, and the
    /// lights' replay protection drops messages whose sequence number goes backwards.
    public static let meshUUID = UUID(uuidString: "3F6A2C1E-8B4D-4E9A-B7C2-5D1E0F9A6B42")!
    public static let provisionerUUID = UUID(uuidString: "C81D4E2F-6A3B-4F7C-9E10-2B5A7D8C3E91")!

    /// amaran-cli's private mesh configuration. Read once, when FaceLight's keychain item does not
    /// exist yet, to import the keys into it.
    public static var amaranCliMeshFileURL: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appending(path: "Library/Application Support/amaran-cli/ble/mesh.json")
    }
}
