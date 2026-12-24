// Copyright 2026 Gavin Carothers
// SPDX-License-Identifier: Apache-2.0

import FaceLightCore
import Foundation

extension LightsModel {
    /// The one model the menu and the Shortcuts actions share, set up from amaran-cli's mesh.json.
    static let shared: LightsModel = {
        do {
            let file = try MeshConfig.load(from: Settings.meshFileURL)
            guard let key = file.light(named: Settings.keyLightName),
                  let fill = file.light(named: Settings.fillLightName) else {
                throw MeshConfigError.lightMissing(Settings.keyLightName)
            }
            return LightsModel(controller: LightController(link: try MeshSession(meshFile: file)), key: key, fill: fill)
        } catch let error as MeshConfigError {
            return LightsModel(setupProblem: error.reason)
        } catch {
            return LightsModel(setupProblem: "Can't set up the mesh network from mesh.json")
        }
    }()

    /// Lights On with the last known location, then a location refresh for next time.
    func lightsOnHere() async -> [LightResult] {
        let results = await lightsOn(location: LocationProvider.shared.lastKnown)
        LocationProvider.shared.refresh()
        return results
    }
}
