// Copyright 2026 Gavin Carothers
// SPDX-License-Identifier: Apache-2.0

import Foundation
import Security

/// FaceLight's own copy of the mesh keys: one generic-password item in the login keychain, holding
/// the `MeshFile` as JSON. The item belongs to the app that created it; other programs reading it
/// get a Keychain prompt.
public struct MeshKeychain: Sendable {
    public static let app = MeshKeychain(service: "name.carothers.FaceLight.mesh")

    public let service: String
    private let account = "mesh"

    public init(service: String) {
        self.service = service
    }

    /// The saved keys, or nil if there is no item yet.
    public func load() throws(MeshConfigError) -> MeshFile? {
        var query = itemQuery
        query[kSecReturnData] = true
        query[kSecMatchLimit] = kSecMatchLimitOne
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess else { throw .keychain(status) }
        guard let data = result as? Data, let file = try? JSONDecoder().decode(MeshFile.self, from: data) else {
            throw .keychainUnreadable
        }
        return file
    }

    /// Saves the keys, replacing any saved before.
    public func save(_ file: MeshFile) throws(MeshConfigError) {
        guard let data = try? JSONEncoder().encode(file) else { throw .keychainUnreadable }
        var status = SecItemUpdate(itemQuery as CFDictionary, [kSecValueData: data] as CFDictionary)
        if status == errSecItemNotFound {
            var item = itemQuery
            item[kSecValueData] = data
            item[kSecAttrLabel] = "FaceLight mesh keys"
            status = SecItemAdd(item as CFDictionary, nil)
        }
        guard status == errSecSuccess else { throw .keychain(status) }
    }

    private var itemQuery: [CFString: Any] {
        [kSecClass: kSecClassGenericPassword, kSecAttrService: service, kSecAttrAccount: account]
    }
}

public enum MeshSetup {
    /// The keys FaceLight runs with: its keychain item, or, the first time, amaran-cli's mesh.json,
    /// validated and saved to the item. Once saved, the file is never read again.
    public static func keys(keychain: MeshKeychain, importingFrom url: URL) throws(MeshConfigError) -> MeshFile {
        if let saved = try keychain.load() {
            try MeshConfig.requireCallLights(in: saved)
            return saved
        }
        guard FileManager.default.fileExists(atPath: url.path) else { throw .noKeys }
        let file = try MeshConfig.load(from: url)
        try keychain.save(file)
        return file
    }
}
