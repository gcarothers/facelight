// Copyright 2026 Gavin Carothers
// SPDX-License-Identifier: Apache-2.0
// Portions ported from amaran-cli (MIT License); see NOTICE.

import Foundation

/// The time-of-day levels Lights On uses.
public enum CallLevels {
    /// 0 with the sun at or below the horizon (or never above it today); otherwise the sun's
    /// altitude as a fraction of today's solar-noon altitude.
    public static func curvePosition(at date: Date, location: Coordinate) -> Double {
        let altitude = SunPosition.altitudeDegrees(at: date, latitude: location.latitude, longitude: location.longitude)
        let noon = SunPosition.solarNoon(near: date, latitude: location.latitude, longitude: location.longitude)
        let noonAltitude = SunPosition.altitudeDegrees(at: noon, latitude: location.latitude, longitude: location.longitude)
        guard altitude > 0, noonAltitude > 0 else { return 0 }
        return min(1, max(0, altitude / noonAltitude))
    }

    /// Interpolates linearly from night to day levels; kelvin is rounded to the lights' 10K unit.
    public static func levels(position: Double) -> LightLevels {
        let p = min(1, max(0, position))
        let night = Settings.nightLevels
        let day = Settings.dayLevels
        func lerp(_ a: Int, _ b: Int) -> Double { Double(a) + Double(b - a) * p }
        return LightLevels(
            keyPercent: Int(lerp(night.keyPercent, day.keyPercent).rounded()),
            fillPercent: Int(lerp(night.fillPercent, day.fillPercent).rounded()),
            kelvin: Int((lerp(night.kelvin, day.kelvin) / 10).rounded()) * 10
        )
    }

    /// Levels for now. With no location, the night levels, flagged so the menu can say so.
    public static func levels(at date: Date, location: Coordinate?) -> (levels: LightLevels, usedNightFallback: Bool) {
        guard let location else { return (Settings.nightLevels, true) }
        return (levels(position: curvePosition(at: date, location: location)), false)
    }
}
