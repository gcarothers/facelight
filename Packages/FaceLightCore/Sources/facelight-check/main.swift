// Copyright 2026 Gavin Carothers
// SPDX-License-Identifier: Apache-2.0

// facelight-check: the hardware check for FaceLight's light control. Run it before installing.
//
// It changes Gavin's real lights: reads both, sets both to 3900K at 10%, then sets both to 0% and
// confirms that by reading back. The last step runs even if earlier ones fail, so the lights end dark.

import FaceLightCore
import Foundation

let help = """
usage: facelight-check

Checks FaceLight's light control against the real Amaran lights (Left and Right), with the
mesh keys in FaceLight's keychain item, through the same code the app uses:

  1. reads both lights
  2. sets both to 3900K at 10% and confirms by reading back
  3. sets both to 0% and confirms by reading back (always runs, so the lights end dark)
  4. disconnects, then reads both again, which forces a fresh connection

Prints one PASS or FAIL line per light and step. Exits 0 only if every line passes.
Safe to run alongside amaran-cli: FaceLight sends from its own mesh address (0x7FFC).

The keychain item belongs to FaceLight.app, so macOS asks before this tool may read it. If there
is no item yet, open FaceLight once: it imports the keys from amaran-cli's mesh.json.
"""

if CommandLine.arguments.contains(where: { $0 == "--help" || $0 == "-h" }) {
    print(help)
    exit(0)
}

@MainActor func report(_ step: String, _ results: [LightResult], expect: (FixtureState) -> Bool = { _ in true }) -> Bool {
    var allPassed = true
    for result in results {
        switch result {
        case .confirmed(let name, let state):
            let ok = expect(state)
            allPassed = allPassed && ok
            print("\(ok ? "PASS" : "FAIL") \(step) \(name): \(state.kelvin.map { "\($0)K" } ?? "\(state.mode)") \(state.intensity / 10)%")
        case .failed(let name, let reason):
            allPassed = false
            print("FAIL \(step) \(name): \(reason)")
        }
    }
    return allPassed
}

@MainActor func run() async -> Int32 {
    let meshFile: MeshFile
    let session: MeshSession
    do {
        guard let saved = try MeshKeychain.app.load() else {
            print("FAIL setup: no mesh keys in the Keychain; open FaceLight once to import them")
            return 2
        }
        meshFile = saved
        session = try MeshSession(meshFile: meshFile)
    } catch let error as MeshConfigError {
        print("FAIL setup: \(error.reason)")
        return 2
    } catch {
        print("FAIL setup: could not build the mesh network")
        return 2
    }
    guard let key = meshFile.light(named: Settings.keyLightName),
          let fill = meshFile.light(named: Settings.fillLightName) else { return 2 }
    let controller = LightController(link: session)
    defer { session.disconnect() }

    let read = report("read", await controller.read([key, fill]))
    let lit = report("set 3900K 10%", await controller.apply([key, fill].map {
        LightTarget(name: $0.name, address: $0.address, kelvin: 3900, intensity: 100)
    }))
    let dark = report("set dark", await controller.apply(
        Commands.offTargets(key: key, fill: fill, lastKelvin: [key.address: 3900, fill.address: 3900])
    )) { $0.intensity == 0 }
    // FaceLight disconnects after 30 s idle; the next use must reconnect and still get replies.
    session.disconnect()
    let reconnect = report("read after reconnect", await controller.read([key, fill]))
    return read && lit && dark && reconnect ? 0 : 1
}

Task { @MainActor in
    exit(await run())
}
RunLoop.main.run()
