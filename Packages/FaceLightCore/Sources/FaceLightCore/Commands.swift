// Copyright 2026 Gavin Carothers
// SPDX-License-Identifier: Apache-2.0

import Foundation

/// Turns what Gavin asked for (Lights On, Lights Off, a slider value) into light targets.
/// Targets are always ordered key light, then fill light.
public enum Commands {
    public static func onTargets(_ levels: LightLevels, key: MeshFile.Light, fill: MeshFile.Light) -> [LightTarget] {
        [
            LightTarget(name: key.name, address: key.address, kelvin: levels.kelvin, intensity: levels.keyPercent * 10),
            LightTarget(name: fill.name, address: fill.address, kelvin: levels.kelvin, intensity: levels.fillPercent * 10),
        ]
    }

    /// Intensity 0 (the Ace 25c ignores power commands), keeping each light's last known color
    /// temperature, or the night color temperature when it is unknown.
    public static func offTargets(key: MeshFile.Light, fill: MeshFile.Light, lastKelvin: [UInt16: Int]) -> [LightTarget] {
        [key, fill].map {
            LightTarget(name: $0.name, address: $0.address,
                        kelvin: lastKelvin[$0.address] ?? Settings.nightLevels.kelvin, intensity: 0)
        }
    }

    /// A color temperature slider value, rounded to the lights' 10K unit and clamped to their range.
    public static func manualKelvin(_ value: Double) -> Int {
        let rounded = Int((value / 10).rounded()) * 10
        return min(Settings.kelvinRange.upperBound, max(Settings.kelvinRange.lowerBound, rounded))
    }

    /// A brightness slider value in percent, rounded to a whole percent, as intensity (0-1000).
    public static func intensity(percent: Double) -> Int {
        Int(min(100, max(0, percent)).rounded()) * 10
    }
}
