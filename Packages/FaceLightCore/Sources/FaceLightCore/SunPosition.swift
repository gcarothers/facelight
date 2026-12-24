// Copyright 2026 Gavin Carothers
// SPDX-License-Identifier: Apache-2.0
// Portions ported from suncalc (BSD 2-Clause License); see NOTICE.

import Foundation

/// Sun altitude and solar noon, ported from suncalc 1.9 (`getPosition` and `getTimes().solarNoon`),
/// the library amaran-cli uses, so both tools agree on the sun.
public enum SunPosition {
    private static let rad = Double.pi / 180
    private static let dayMs = 1000.0 * 60 * 60 * 24
    private static let j1970 = 2440588.0
    private static let j2000 = 2451545.0
    private static let j0 = 0.0009
    private static let obliquity = rad * 23.4397

    public static func altitudeDegrees(at date: Date, latitude: Double, longitude: Double) -> Double {
        let lw = rad * -longitude
        let phi = rad * latitude
        let d = days(date)
        let longitudeOfSun = eclipticLongitude(solarMeanAnomaly(d))
        let dec = declination(longitudeOfSun)
        let hourAngle = siderealTime(d, lw) - rightAscension(longitudeOfSun)
        return asin(sin(phi) * sin(dec) + cos(phi) * cos(dec) * cos(hourAngle)) / rad
    }

    /// The solar noon of the day suncalc associates with `date` at this longitude.
    public static func solarNoon(near date: Date, latitude: Double, longitude: Double) -> Date {
        let lw = rad * -longitude
        let n = (days(date) - j0 - lw / (2 * .pi)).rounded()
        let ds = j0 + lw / (2 * .pi) + n
        let m = solarMeanAnomaly(ds)
        let l = eclipticLongitude(m)
        let jNoon = j2000 + ds + 0.0053 * sin(m) - 0.0069 * sin(2 * l)
        return Date(timeIntervalSince1970: (jNoon + 0.5 - j1970) * dayMs / 1000)
    }

    private static func days(_ date: Date) -> Double {
        date.timeIntervalSince1970 * 1000 / dayMs - 0.5 + j1970 - j2000
    }

    private static func solarMeanAnomaly(_ d: Double) -> Double { rad * (357.5291 + 0.98560028 * d) }

    private static func eclipticLongitude(_ m: Double) -> Double {
        let center = rad * (1.9148 * sin(m) + 0.02 * sin(2 * m) + 0.0003 * sin(3 * m))
        let perihelion = rad * 102.9372
        return m + center + perihelion + .pi
    }

    private static func declination(_ l: Double) -> Double { asin(sin(obliquity) * sin(l)) }
    private static func rightAscension(_ l: Double) -> Double { atan2(sin(l) * cos(obliquity), cos(l)) }
    private static func siderealTime(_ d: Double, _ lw: Double) -> Double { rad * (280.16 + 360.9856235 * d) - lw }
}
