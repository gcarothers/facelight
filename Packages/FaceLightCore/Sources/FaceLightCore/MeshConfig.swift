// Copyright 2026 Gavin Carothers
// SPDX-License-Identifier: Apache-2.0

import Foundation
import NordicMesh

/// The mesh keys and lights FaceLight uses, in the shape of amaran-cli's `ble/mesh.json`. They are
/// kept in memory and in FaceLight's keychain item only, and never logged or written anywhere else.
public struct MeshFile: Codable, Sendable, Equatable {
    public struct Light: Codable, Sendable, Equatable {
        public let name: String
        public let address: UInt16
        public let deviceKey: String?

        public init(name: String, address: UInt16, deviceKey: String?) {
            self.name = name
            self.address = address
            self.deviceKey = deviceKey
        }
    }

    public let netKey: String
    public let appKey: String
    public let lights: [Light]

    public init(netKey: String, appKey: String, lights: [Light]) {
        self.netKey = netKey
        self.appKey = appKey
        self.lights = lights
    }

    public func light(named name: String) -> Light? {
        lights.first { $0.name == name }
    }
}

public enum MeshConfigError: Error, Equatable {
    case unreadable(String)
    case lightMissing(String)
    case badKey(String)
    case noKeys
    case keychainUnreadable
    case keychain(Int32)

    /// The text the menu shows. Never includes key material.
    public var reason: String {
        switch self {
        case .unreadable: "Can't read amaran-cli's mesh.json"
        case .lightMissing(let name): "mesh.json has no light named \(name)"
        case .badKey(let field): "mesh.json has a malformed \(field)"
        case .noKeys: "No mesh keys: install amaran-cli's mesh.json once to import them"
        case .keychainUnreadable: "Can't read FaceLight's mesh keys from the Keychain"
        case .keychain(let status): "Keychain error \(status) with FaceLight's mesh keys"
        }
    }
}

public enum MeshConfig {
    public static func load(from url: URL) throws(MeshConfigError) -> MeshFile {
        let file: MeshFile
        do {
            file = try JSONDecoder().decode(MeshFile.self, from: Data(contentsOf: url))
        } catch {
            throw .unreadable(url.path)
        }
        guard isKey(file.netKey) else { throw .badKey("netKey") }
        guard isKey(file.appKey) else { throw .badKey("appKey") }
        for light in file.lights {
            if let deviceKey = light.deviceKey, !isKey(deviceKey) { throw .badKey("deviceKey of \(light.name)") }
        }
        try requireCallLights(in: file)
        return file
    }

    static func requireCallLights(in file: MeshFile) throws(MeshConfigError) {
        for name in [Settings.keyLightName, Settings.fillLightName] where file.light(named: name) == nil {
            throw .lightMissing(name)
        }
    }

    /// A Mesh Configuration Database document for NordicMesh's `import(from:)`: FaceLight as the
    /// local provisioner at `appAddress`, plus a node per light. This is the shape the 2026-12-24
    /// spike proved against the real lights.
    public static func configurationDatabase(for file: MeshFile, appAddress: UInt16, meshUUID: UUID,
                                             provisionerUUID: UUID) throws -> Data {
        let now = ISO8601DateFormatter().string(from: Date())
        let lights = file.lights.map {
            node(uuid: UUID(), name: $0.name, address: $0.address, deviceKey: $0.deviceKey ?? randomKey())
        }
        let root: [String: Any] = [
            "$schema": "http://json-schema.org/draft-04/schema#",
            "id": "http://www.bluetooth.com/specifications/assigned-numbers/mesh-profile/cdb-schema.json#",
            "version": "1.0.1",
            "meshUUID": compact(meshUUID),
            "meshName": "FaceLight",
            "timestamp": now,
            "partial": false,
            "netKeys": [[
                "name": "Primary", "index": 0, "key": file.netKey.uppercased(),
                "phase": 0, "minSecurity": "secure", "timestamp": now,
            ]],
            "appKeys": [["name": "Amaran", "index": 0, "boundNetKey": 0, "key": file.appKey.uppercased()]],
            "provisioners": [[
                "provisionerName": "FaceLight",
                "UUID": compact(provisionerUUID),
                "allocatedUnicastRange": [["lowAddress": hex4(appAddress), "highAddress": hex4(appAddress)]],
                "allocatedGroupRange": [[String: Any]](),
                "allocatedSceneRange": [[String: Any]](),
            ]],
            "nodes": [node(uuid: provisionerUUID, name: "FaceLight", address: appAddress, deviceKey: randomKey())] + lights,
            "groups": [[String: Any]](),
            "scenes": [[String: Any]](),
            "networkExclusions": [[String: Any]](),
        ]
        return try JSONSerialization.data(withJSONObject: root)
    }

    private static func node(uuid: UUID, name: String, address: UInt16, deviceKey: String) -> [String: Any] {
        [
            "UUID": compact(uuid),
            "name": name,
            "unicastAddress": hex4(address),
            "deviceKey": deviceKey.uppercased(),
            "security": "secure",
            "configComplete": true,
            "netKeys": [["index": 0, "updated": false]],
            "appKeys": [["index": 0, "updated": false]],
            "features": ["relay": 2, "proxy": 2, "friend": 2, "lowPower": 2],
            "defaultTTL": 5,
            "excluded": false,
            "elements": [["index": 0, "location": "0000", "models": [[String: Any]]()]],
        ]
    }

    private static func isKey(_ value: String) -> Bool {
        value.count == 32 && value.allSatisfy(\.isHexDigit)
    }

    private static func randomKey() -> String {
        (0..<16).map { _ in String(format: "%02X", UInt8.random(in: .min ... .max)) }.joined()
    }

    private static func compact(_ uuid: UUID) -> String {
        uuid.uuidString.replacingOccurrences(of: "-", with: "")
    }

    private static func hex4(_ address: UInt16) -> String { String(format: "%04X", address) }
}

/// Keeps NordicMesh's network document in memory, so the keys never reach disk.
public final class MemoryStorage: Storage, @unchecked Sendable {
    private var data: Data?

    public init() {}

    public func load() -> Data? { data }

    public func save(_ data: Data) -> Bool {
        self.data = data
        return true
    }
}
