// Copyright 2026 Gavin Carothers
// SPDX-License-Identifier: Apache-2.0

import CoreLocation
import FaceLightCore
import Foundation

/// The Mac's city-level location, for the time-of-day curve.
///
/// A press never waits for a fix: Lights On uses the last stored location and starts a refresh
/// whose result is stored for next time.
@MainActor final class LocationProvider: NSObject {
    static let shared = LocationProvider()
    private static let defaultsKey = "lastLocation"

    private let manager = CLLocationManager()
    private(set) var lastKnown: Coordinate?

    private override init() {
        super.init()
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyReduced
        if let data = UserDefaults.standard.data(forKey: Self.defaultsKey) {
            lastKnown = try? JSONDecoder().decode(Coordinate.self, from: data)
        }
    }

    /// Asks for permission the first time; afterwards requests one fix.
    func refresh() {
        switch manager.authorizationStatus {
        case .notDetermined: manager.requestWhenInUseAuthorization()
        case .denied, .restricted: break
        default: manager.requestLocation()
        }
    }

    private func store(_ location: CLLocation) {
        let coordinate = Coordinate(latitude: location.coordinate.latitude, longitude: location.coordinate.longitude)
        lastKnown = coordinate
        UserDefaults.standard.set(try? JSONEncoder().encode(coordinate), forKey: Self.defaultsKey)
    }
}

extension LocationProvider: @preconcurrency CLLocationManagerDelegate {
    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        if [.authorizedAlways, .authorized].contains(manager.authorizationStatus) { manager.requestLocation() }
    }

    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        if let location = locations.last { store(location) }
    }

    /// A failed fix leaves the stored location as it was.
    func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {}
}
