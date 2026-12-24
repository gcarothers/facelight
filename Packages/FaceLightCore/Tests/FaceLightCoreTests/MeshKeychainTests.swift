// Copyright 2026 Gavin Carothers
// SPDX-License-Identifier: Apache-2.0

import Foundation
import Security
import Testing
@testable import FaceLightCore

// The fixture holds made-up keys in the same shape as amaran-cli's real mesh.json.
private let fixtureURL = Bundle.module.url(forResource: "Fixtures/mesh", withExtension: "json")!

private let missingURL = FileManager.default.temporaryDirectory
    .appending(path: "facelight-missing-\(UUID().uuidString)/mesh.json")

/// Runs `body` with a keychain item under a service name of its own, deleting the item afterwards,
/// so tests never touch the app's real item.
private func withTestKeychain(_ body: (MeshKeychain) throws -> Void) throws {
    let keychain = MeshKeychain(service: "name.carothers.FaceLight.tests.\(UUID().uuidString)")
    defer {
        SecItemDelete([kSecClass: kSecClassGenericPassword, kSecAttrService: keychain.service] as CFDictionary)
    }
    try body(keychain)
}

@Test func emptyKeychainLoadsNothing() throws {
    try withTestKeychain { keychain in
        let loaded = try keychain.load()
        #expect(loaded == nil)
    }
}

@Test func savedKeysLoadBack() throws {
    try withTestKeychain { keychain in
        let file = try MeshConfig.load(from: fixtureURL)
        try keychain.save(file)
        #expect(try keychain.load() == file)
    }
}

@Test func savingAgainReplacesTheKeys() throws {
    try withTestKeychain { keychain in
        let file = try MeshConfig.load(from: fixtureURL)
        try keychain.save(file)
        let changed = MeshFile(netKey: file.netKey, appKey: file.appKey,
                               lights: file.lights.map { MeshFile.Light(name: $0.name, address: $0.address + 1, deviceKey: nil) })
        try keychain.save(changed)
        #expect(try keychain.load() == changed)
    }
}

@Test func setupImportsFromTheFileOnce() throws {
    try withTestKeychain { keychain in
        let imported = try MeshSetup.keys(keychain: keychain, importingFrom: fixtureURL)
        #expect(imported == (try MeshConfig.load(from: fixtureURL)))
        #expect(try keychain.load() == imported)
        // With the keys saved, the file is no longer needed.
        #expect(try MeshSetup.keys(keychain: keychain, importingFrom: missingURL) == imported)
    }
}

@Test func setupPrefersTheKeychainOverTheFile() throws {
    try withTestKeychain { keychain in
        let file = try MeshConfig.load(from: fixtureURL)
        let saved = MeshFile(netKey: file.appKey, appKey: file.netKey, lights: file.lights)
        try keychain.save(saved)
        #expect(try MeshSetup.keys(keychain: keychain, importingFrom: fixtureURL) == saved)
    }
}

@Test func setupWithNoKeysAnywhere() throws {
    try withTestKeychain { keychain in
        #expect(throws: MeshConfigError.noKeys) { try MeshSetup.keys(keychain: keychain, importingFrom: missingURL) }
        let loaded = try keychain.load()
        #expect(loaded == nil)
    }
}

@Test func setupDoesNotSaveAnInvalidFile() throws {
    try withTestKeychain { keychain in
        let url = FileManager.default.temporaryDirectory.appending(path: "facelight-\(UUID().uuidString).json")
        try Data("{ not json".utf8).write(to: url)
        #expect(throws: MeshConfigError.unreadable(url.path)) { try MeshSetup.keys(keychain: keychain, importingFrom: url) }
        let loaded = try keychain.load()
        #expect(loaded == nil)
    }
}

@Test func setupChecksTheSavedLightsAreThere() throws {
    try withTestKeychain { keychain in
        let file = try MeshConfig.load(from: fixtureURL)
        try keychain.save(MeshFile(netKey: file.netKey, appKey: file.appKey, lights: file.lights.filter { $0.name != "Left" }))
        #expect(throws: MeshConfigError.lightMissing("Left")) { try MeshSetup.keys(keychain: keychain, importingFrom: fixtureURL) }
    }
}

@Test func unreadableKeychainItem() throws {
    try withTestKeychain { keychain in
        let item: [CFString: Any] = [kSecClass: kSecClassGenericPassword, kSecAttrService: keychain.service,
                                     kSecAttrAccount: "mesh", kSecValueData: Data("{ not json".utf8)]
        #expect(SecItemAdd(item as CFDictionary, nil) == errSecSuccess)
        #expect(throws: MeshConfigError.keychainUnreadable) { try keychain.load() }
    }
}

@Test func keychainErrorsHaveReasons() {
    #expect(MeshConfigError.noKeys.reason == "No mesh keys: install amaran-cli's mesh.json once to import them")
    #expect(MeshConfigError.keychainUnreadable.reason == "Can't read FaceLight's mesh keys from the Keychain")
    #expect(MeshConfigError.keychain(-25308).reason == "Keychain error -25308 with FaceLight's mesh keys")
}
