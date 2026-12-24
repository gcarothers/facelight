// Copyright 2026 Gavin Carothers
// SPDX-License-Identifier: Apache-2.0

import Foundation
import NordicMesh
import Testing
@testable import FaceLightCore

// The fixture holds made-up keys in the same shape as amaran-cli's real mesh.json.
private let fixtureURL = Bundle.module.url(forResource: "Fixtures/mesh", withExtension: "json")!

/// Writes a variant of the fixture to a temporary file, after `edit` changes its JSON object.
private func fixtureVariant(_ edit: (inout [String: Any]) -> Void) throws -> URL {
    var object = try JSONSerialization.jsonObject(with: Data(contentsOf: fixtureURL)) as! [String: Any]
    edit(&object)
    let url = FileManager.default.temporaryDirectory.appending(path: "facelight-\(UUID().uuidString).json")
    try JSONSerialization.data(withJSONObject: object).write(to: url)
    return url
}

// NordicMesh keeps per-network state in UserDefaults under the network UUID, and the app is not
// sandboxed, so tests use their own UUID and never touch the state behind Settings.meshUUID.
private let testMeshUUID = UUID(uuidString: "00000000-FACE-4000-8000-00000000BEEF")!

@Test func importsIntoNordicMesh() throws {
    let file = try MeshConfig.load(from: fixtureURL)
    let data = try MeshConfig.configurationDatabase(for: file, appAddress: 0x7FFC, meshUUID: testMeshUUID,
                                                    provisionerUUID: Settings.provisionerUUID)
    let network = try MeshNetworkManager(using: MemoryStorage()).import(from: data)
    #expect(network.uuid == testMeshUUID)
    #expect(network.localProvisioner?.primaryUnicastAddress == 0x7FFC)
    #expect(network.nodes.count == 3)
    #expect(network.node(withAddress: 0x0003)?.name == "Right")
    #expect(network.node(withAddress: 0x0008)?.name == "Left")
    #expect(network.applicationKeys.count == 1)
}

@Test func loadsLightsByName() throws {
    let file = try MeshConfig.load(from: fixtureURL)
    #expect(file.light(named: "Left") == MeshFile.Light(name: "Left", address: 8, deviceKey: "FEDCBA9876543210FEDCBA9876543210"))
    #expect(file.light(named: "Middle") == nil)
}

@Test func missingFileIsUnreadable() {
    let path = FileManager.default.temporaryDirectory.appending(path: "facelight-missing-\(UUID().uuidString)/mesh.json").path
    #expect(throws: MeshConfigError.unreadable(path)) { try MeshConfig.load(from: URL(fileURLWithPath: path)) }
}

@Test func malformedJsonIsUnreadable() throws {
    let url = FileManager.default.temporaryDirectory.appending(path: "facelight-\(UUID().uuidString).json")
    try Data("{ not json".utf8).write(to: url)
    #expect(throws: MeshConfigError.unreadable(url.path)) { try MeshConfig.load(from: url) }
}

@Test func missingLeftLight() throws {
    let url = try fixtureVariant { object in
        object["lights"] = (object["lights"] as! [[String: Any]]).filter { $0["name"] as? String != "Left" }
    }
    #expect(throws: MeshConfigError.lightMissing("Left")) { try MeshConfig.load(from: url) }
}

@Test func malformedKey() throws {
    let url = try fixtureVariant { $0["netKey"] = "xyz" }
    #expect(throws: MeshConfigError.badKey("netKey")) { try MeshConfig.load(from: url) }
}

@Test func malformedDeviceKeyNamesTheLight() throws {
    let url = try fixtureVariant { object in
        var lights = object["lights"] as! [[String: Any]]
        lights[0]["deviceKey"] = "0123"
        object["lights"] = lights
    }
    #expect(throws: MeshConfigError.badKey("deviceKey of Right")) { try MeshConfig.load(from: url) }
}

@Test func errorsHaveReasons() {
    #expect(MeshConfigError.unreadable("/x/mesh.json").reason == "Can't read amaran-cli's mesh.json")
    #expect(MeshConfigError.lightMissing("Left").reason == "mesh.json has no light named Left")
    #expect(MeshConfigError.badKey("netKey").reason == "mesh.json has a malformed netKey")
}
