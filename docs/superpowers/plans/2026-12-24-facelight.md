# FaceLight Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** A macOS menu bar app that turns Gavin's two Amaran Ace 25c lights on (time-of-day levels) and off, with manual brightness and color temperature sliders and Shortcuts actions.

**Architecture:** A local Swift package `FaceLightCore` holds everything without UI: the Amaran payload format, the sun curve, the mesh configuration from amaran-cli's `mesh.json`, the NordicMesh connection, and confirmed light changes. It is tested with `swift test` and has a hardware check executable. An XcodeGen-generated app target holds the SwiftUI `MenuBarExtra`, location, open-at-login and App Intents.

**Tech Stack:** Swift 6, SwiftUI, Swift Testing, CoreBluetooth, CoreLocation, AppIntents, ServiceManagement, NordicMesh 4.8.0 (SPM), XcodeGen.

**Spec:** `docs/superpowers/specs/2026-12-24-facelight-design.md`

## Global Constraints

- Build with the latest installed Xcode and SDK (Xcode 27.3, macOS 27.3 SDK). Deployment target macOS 27.0. Swift 6 language mode for FaceLight code.
- NordicMesh from `https://github.com/NordicSemiconductor/IOS-nRF-Mesh-Library.git`, `from: "4.8.0"`. No other third-party dependencies (CryptoSwift comes in through NordicMesh).
- Lights: **Left = 0x0008 (key)**, **Right = 0x0003 (fill)**, both Ace 25c. CCT range 2300-10000K. "Off" is intensity 0; never send power commands.
- FaceLight's unicast address is **0x7FFC**. Never send from 0x7FFE, 0x7FFD or 0x0001.
- Proxy filter: accept list `{0x7FFC, 0x0001}`.
- Mesh keys come only from `~/Library/Application Support/amaran-cli/ble/mesh.json`, read at runtime. Never log, print, write to disk, or commit keys. Test fixtures use made-up keys.
- A light counts as set only after a read-back matches; at most one resend.
- Bundle ID `name.carothers.FaceLight`; development team `5MX28GBBG3`; not sandboxed; `LSUIElement` true.
- Commit subjects: `subsystem: imperative summary` (for example `core: add Amaran payload encoding`). End every commit message with `Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>`.
- Hardware rule: anything that changes the real lights must leave both lights at 0%, confirmed by a read-back.
- No mocked Bluetooth or mesh in tests. The one test double allowed is `SimulatedLink` in Task 5, which stands in for the lights so the controller's own confirm/retry/ordering logic can be tested. Everything below `LightLink` is tested on hardware by `facelight-check`.

## Review Focus

1. **Lights unpowered or out of range.** Both lights show "no light found nearby" within about 15 s; nothing hangs, and the next press tries again. Test: Task 5 `unreachableLightFailsAndOtherStillSet`; the timeouts that bound it are fixed in Task 4 step 4 (10 s Bluetooth, 5 s scan).
2. **Overlapping commands** (a Shortcut fires during a slider drag, or On is double-pressed). Commands run one at a time, in order, never interleaved. Test: Task 5 `concurrentAppliesDoNotInterleave`.
3. **Unsolicited or stale replies** (the spike saw Left reply while Right was being read). Only a reply from the light being read, arriving after the request, counts. Test: Task 4 `replyFromOtherLightIsIgnored`.
4. **`mesh.json` missing, malformed, or without a light named Left or Right.** The menu says what is wrong and disables the controls; no crash. Tests: Task 3 `missingFileIsUnreadable`, `missingLeftLight`, `malformedKey`.
5. **Location never available** (permission denied, no fix yet). On uses night levels and says so. Test: Task 2 `noLocationUsesNightLevels`.

---

### Task 1: Package and the Amaran payload format

**Files:**
- Create: `.gitignore` (`.build/`, `build/`, `*.xcodeproj/`, `DerivedData/`, `.swiftpm/`)
- Create: `Packages/FaceLightCore/Package.swift`
- Create: `Packages/FaceLightCore/Sources/FaceLightCore/AmaranPayload.swift`
- Test: `Packages/FaceLightCore/Tests/FaceLightCoreTests/AmaranPayloadTests.swift`

**Interfaces:**
- Produces:
  - `public struct FixtureState: Equatable, Sendable` with `asleep: Bool`, `mode: Mode`, `intensity: Int` (0-1000), `kelvin: Int?` (set only in `.cct` mode); `public enum Mode: Equatable, Sendable { case cct, hsi, effect, other(Int) }`.
  - `public enum AmaranPayload` with `static let opCode: UInt32 = 0x26`, `static let replyOpCodes: Set<UInt32> = [0x26, 0x27]`, `static func readState() -> Data`, `static func cct(kelvin: Int, intensity: Int) -> Data`, `static func decodeState(_ data: Data) -> FixtureState?`.

- [ ] **Step 1: Write `Package.swift`**

`swift-tools-version: 6.2`, platforms `.macOS("27.0")`, dependency `.package(url: "https://github.com/NordicSemiconductor/IOS-nRF-Mesh-Library.git", from: "4.8.0")`, library product `FaceLightCore`, target `FaceLightCore` depending on `.product(name: "NordicMesh", package: "IOS-nRF-Mesh-Library")`, test target `FaceLightCoreTests` with `resources: [.copy("Fixtures")]` (fixtures arrive in Task 3; create an empty `Fixtures/.gitkeep` now).

- [ ] **Step 2: Write the failing tests** (Swift Testing, `@Test`, `#expect`; helper `hex(_ s: String) -> Data`)

```swift
@Test func readStateVector() { #expect(AmaranPayload.readState() == hex("0e00000000000000000e")) }
@Test func cctVectors() {
    #expect(AmaranPayload.cct(kelvin: 3900, intensity: 100) == hex("54000000004061181982"))
    #expect(AmaranPayload.cct(kelvin: 3900, intensity: 0) == hex("3b000000004061180082"))
}
@Test func cctClampsAndRounds() {
    #expect(AmaranPayload.cct(kelvin: 3904, intensity: 100) == AmaranPayload.cct(kelvin: 3900, intensity: 100))
    #expect(AmaranPayload.cct(kelvin: 1000, intensity: 0) == AmaranPayload.cct(kelvin: 2300, intensity: 0))
    #expect(AmaranPayload.cct(kelvin: 20000, intensity: 5000) == AmaranPayload.cct(kelvin: 10000, intensity: 1000))
}
@Test func decodesReplies() {
    #expect(AmaranPayload.decodeState(hex("da010000004081160002")) == FixtureState(asleep: false, mode: .cct, intensity: 0, kelvin: 3600))
    #expect(AmaranPayload.decodeState(hex("d5010000004061181902")) == FixtureState(asleep: false, mode: .cct, intensity: 100, kelvin: 3900))
    #expect(AmaranPayload.decodeState(hex("bc010000004061180002")) == FixtureState(asleep: false, mode: .cct, intensity: 0, kelvin: 3900))
}
@Test func roundTrip() {
    // A light replying with the CCT we sent: same field, mode byte 2 instead of type 0x82.
    let sent = AmaranPayload.cct(kelvin: 2700, intensity: 240)
    var reply = [UInt8](sent); reply[1] |= 1; reply[9] = 0x02
    reply[0] = UInt8(reply[1...].reduce(0) { $0 + Int($1) } & 0xFF)
    #expect(AmaranPayload.decodeState(Data(reply))?.intensity == 240)
    #expect(AmaranPayload.decodeState(Data(reply))?.kelvin == 2700)
}
@Test func rejectsBadChecksumAndLength() {
    #expect(AmaranPayload.decodeState(hex("db010000004081160002")) == nil)
    #expect(AmaranPayload.decodeState(hex("da0100000040811600")) == nil)
}
@Test func rejectsExtendedCctEncoding() {
    // bit 42 set in CCT mode: byte 5 bit 2
    var b = [UInt8](hex("d5010000004061181902")); b[5] |= 0x04
    b[0] = UInt8(b[1...].reduce(0) { $0 + Int($1) } & 0xFF)
    #expect(AmaranPayload.decodeState(Data(b)) == nil)
}
```

- [ ] **Step 3: Run and see them fail**

Run: `swift test --package-path Packages/FaceLightCore`
Expected: compile failure, `AmaranPayload` not found.

- [ ] **Step 4: Implement `AmaranPayload.swift`**

The format is in the spec's "Amaran payload format" section. `cct` clamps kelvin to 2300-10000 and rounds to the nearest 10K, clamps intensity to 0-1000, and always sends G/M tint 10. Asleep means byte 1 bit 0 is clear.

- [ ] **Step 5: Run the tests**

Run: `swift test --package-path Packages/FaceLightCore`
Expected: all pass.

- [ ] **Step 6: Commit** — `core: add the Amaran payload format`

---

### Task 2: Settings, sun position and call levels

**Files:**
- Create: `Packages/FaceLightCore/Sources/FaceLightCore/Settings.swift`
- Create: `Packages/FaceLightCore/Sources/FaceLightCore/SunPosition.swift`
- Create: `Packages/FaceLightCore/Sources/FaceLightCore/CallLevels.swift`
- Test: `Packages/FaceLightCore/Tests/FaceLightCoreTests/CallLevelsTests.swift`

**Interfaces:**
- Produces:
  - `public struct LightLevels: Equatable, Sendable { keyPercent: Int; fillPercent: Int; kelvin: Int }`
  - `public struct Coordinate: Equatable, Sendable, Codable { latitude: Double; longitude: Double }`
  - `public enum Settings` with exactly: `keyLightName = "Left"`, `fillLightName = "Right"`, `nightLevels = LightLevels(keyPercent: 24, fillPercent: 10, kelvin: 2700)`, `dayLevels = LightLevels(keyPercent: 35, fillPercent: 15, kelvin: 5500)`, `kelvinRange = 2300...10000`, `appAddress: UInt16 = 0x7FFC`, `meshUUID = UUID(uuidString: "3F6A2C1E-8B4D-4E9A-B7C2-5D1E0F9A6B42")!`, `provisionerUUID = UUID(uuidString: "C81D4E2F-6A3B-4F7C-9E10-2B5A7D8C3E91")!`, `meshFileURL` = `~/Library/Application Support/amaran-cli/ble/mesh.json` (from `FileManager`'s home directory). Comment on `meshUUID`: it must never change, because NordicMesh keys the persisted sequence number on it.
  - `public enum SunPosition { static func altitudeDegrees(at: Date, latitude: Double, longitude: Double) -> Double; static func solarNoon(near: Date, latitude: Double, longitude: Double) -> Date }`, a port of suncalc 1.9's `getPosition` and `getTimes(...).solarNoon` (the version amaran-cli uses; read `node_modules/suncalc/suncalc.js` there).
  - `public enum CallLevels { static func curvePosition(at: Date, location: Coordinate) -> Double; static func levels(position: Double) -> LightLevels; static func levels(at: Date, location: Coordinate?) -> (levels: LightLevels, usedNightFallback: Bool) }`

- [ ] **Step 1: Write the failing tests**

Reference values from suncalc for San Francisco (37.7749, -122.4194), which is test data only:

```swift
let sf = Coordinate(latitude: 37.7749, longitude: -122.4194)
func date(_ s: String) -> Date { ISO8601DateFormatter().date(from: s)! }

@Test(arguments: [("2026-06-21T19:00:00Z", 69.008), ("2026-12-21T17:00:00Z", 14.534),
                  ("2026-12-21T21:30:00Z", 25.830), ("2026-03-20T15:00:00Z", 8.257),
                  ("2026-12-22T06:00:00Z", -59.119)])
func altitudeMatchesSuncalc(_ time: String, _ degrees: Double) {
    #expect(abs(SunPosition.altitudeDegrees(at: date(time), latitude: sf.latitude, longitude: sf.longitude) - degrees) < 0.05)
}
@Test func solarNoonMatchesSuncalc() {
    let noon = SunPosition.solarNoon(near: date("2026-12-21T17:00:00Z"), latitude: sf.latitude, longitude: sf.longitude)
    #expect(abs(noon.timeIntervalSince(date("2026-12-21T20:09:05Z"))) < 30)
}
@Test func curvePositionIsAltitudeOverNoonAltitude() {
    #expect(abs(CallLevels.curvePosition(at: date("2026-12-21T17:00:00Z"), location: sf) - 14.534 / 28.786) < 0.005)
}
@Test func sunBelowHorizonIsZero() { #expect(CallLevels.curvePosition(at: date("2026-12-22T06:00:00Z"), location: sf) == 0) }
@Test func polarNightIsZero() {
    #expect(CallLevels.curvePosition(at: date("2026-12-21T10:43:00Z"), location: Coordinate(latitude: 69.65, longitude: 18.96)) == 0)
}
@Test func levelsAtPositions() {
    #expect(CallLevels.levels(position: 0) == Settings.nightLevels)
    #expect(CallLevels.levels(position: 1) == Settings.dayLevels)
    #expect(CallLevels.levels(position: 0.5049) == LightLevels(keyPercent: 30, fillPercent: 13, kelvin: 4110))
    #expect(CallLevels.levels(position: 0.9120) == LightLevels(keyPercent: 34, fillPercent: 15, kelvin: 5250))
    #expect(CallLevels.levels(position: 1.7) == Settings.dayLevels)
}
@Test func noLocationUsesNightLevels() {
    let result = CallLevels.levels(at: date("2026-06-21T19:00:00Z"), location: nil)
    #expect(result.levels == Settings.nightLevels)
    #expect(result.usedNightFallback)
}
@Test func withLocationNoFallback() {
    #expect(CallLevels.levels(at: date("2026-06-21T19:00:00Z"), location: sf).usedNightFallback == false)
}
```

- [ ] **Step 2: Run and see them fail** — `swift test --package-path Packages/FaceLightCore`, compile failure.

- [ ] **Step 3: Implement**

`curvePosition` is 0 when the current altitude or the solar-noon altitude is at or below 0°; otherwise altitude ÷ noon altitude, clamped to 0-1. `levels(position:)` interpolates night to day linearly, rounds percents, and rounds kelvin to the nearest 10.

- [ ] **Step 4: Run the tests** — all pass.

- [ ] **Step 5: Commit** — `core: add sun position and call levels`

---

### Task 3: Mesh configuration from amaran-cli's mesh.json

**Files:**
- Create: `Packages/FaceLightCore/Sources/FaceLightCore/MeshConfig.swift`
- Create: `Packages/FaceLightCore/Tests/FaceLightCoreTests/Fixtures/mesh.json` (made-up keys)
- Test: `Packages/FaceLightCore/Tests/FaceLightCoreTests/MeshConfigTests.swift`

**Interfaces:**
- Consumes: `Settings` (Task 2).
- Produces:
  - `public struct MeshFile: Decodable, Sendable { netKey: String; appKey: String; lights: [Light] }`, `public struct Light: Decodable, Sendable, Equatable { name: String; address: UInt16; deviceKey: String? }`, plus `func light(named: String) -> Light?`.
  - `public enum MeshConfigError: Error, Equatable { case unreadable(String), lightMissing(String), badKey(String) }` with `var reason: String` (the text the menu shows: "Can't read amaran-cli's mesh.json", "mesh.json has no light named Left", "mesh.json has a malformed netKey").
  - `public enum MeshConfig { static func load(from url: URL) throws(MeshConfigError) -> MeshFile; static func configurationDatabase(for: MeshFile, appAddress: UInt16, meshUUID: UUID, provisionerUUID: UUID) throws -> Data }`
  - `public final class MemoryStorage: NordicMesh.Storage` (keeps the network in memory; nothing on disk).

- [ ] **Step 1: Write the fixture**

The same shape as the real file: `netKey`, `appKey`, `source: 32766`, and lights Right (address 3) and Left (address 8), each with `key`, `mac`, `model: "25c"` and `deviceKey`. All key values are obviously fake hex, such as `"00112233445566778899AABBCCDDEEFF"`.

- [ ] **Step 2: Write the failing tests**

```swift
@Test func importsIntoNordicMesh() throws {
    let file = try MeshConfig.load(from: fixtureURL)
    let data = try MeshConfig.configurationDatabase(for: file, appAddress: 0x7FFC, meshUUID: Settings.meshUUID, provisionerUUID: Settings.provisionerUUID)
    let network = try MeshNetworkManager(using: MemoryStorage()).import(from: data)
    #expect(network.uuid == Settings.meshUUID)
    #expect(network.localProvisioner?.primaryUnicastAddress == 0x7FFC)
    #expect(network.nodes.count == 3)
    #expect(network.node(withAddress: 0x0003)?.name == "Right")
    #expect(network.node(withAddress: 0x0008)?.name == "Left")
    #expect(network.applicationKeys.count == 1)
}
@Test func missingFileIsUnreadable() { #expect(throws: MeshConfigError.unreadable(path)) { try MeshConfig.load(from: URL(fileURLWithPath: path)) } }  // path in a temp dir that does not exist
@Test func missingLeftLight() { /* fixture with Left removed, written to a temp file */ #expect(throws: MeshConfigError.lightMissing("Left")) { ... } }
@Test func malformedKey() { /* netKey "xyz" */ #expect(throws: MeshConfigError.badKey("netKey")) { ... } }
@Test func errorsHaveReasons() { #expect(MeshConfigError.lightMissing("Left").reason == "mesh.json has no light named Left") }
```

- [ ] **Step 3: Run and see them fail.**

- [ ] **Step 4: Implement `MeshConfig.swift`**

`load` checks that netKey, appKey and every present deviceKey are 32 hex characters, and that lights named `Settings.keyLightName` and `Settings.fillLightName` exist. `configurationDatabase` builds the Mesh Configuration Database JSON exactly as the proven spike did (`/private/tmp/claude-501/s/774635140994/scratchpad/nordic-spike/Sources/NordicSpike/main.swift`, `configurationDatabase(from:)`, may be gone after a reboot):

- **Schema and versions:** `$schema`, `id`, `version: "1.0.1"`, `partial: false`.
- **UUIDs:** `meshUUID` as 32 uppercase hex characters without dashes.
- **Keys:** one netKey and one appKey, both index 0, keys uppercased.
- **Provisioner:** unicast range `appAddress...appAddress`, with empty group and scene ranges.
- **Nodes:** one for the provisioner, with a random device key, and one per light. Each node has `security: "secure"`, netKey and appKey index 0, the features object, `defaultTTL: 5`, and one element with no models.
- **Empty lists:** `groups`, `scenes`, `networkExclusions`.

Never put key material in an error message.

- [ ] **Step 5: Run the tests** — all pass.

- [ ] **Step 6: Commit** — `core: build the NordicMesh network from mesh.json`

---

### Task 4: Mesh session over NordicMesh

**Files:**
- Create: `Packages/FaceLightCore/Sources/FaceLightCore/LightLink.swift`
- Create: `Packages/FaceLightCore/Sources/FaceLightCore/ReplyWaiters.swift`
- Create: `Packages/FaceLightCore/Sources/FaceLightCore/MeshSession.swift`
- Test: `Packages/FaceLightCore/Tests/FaceLightCoreTests/ReplyWaitersTests.swift`

**Interfaces:**
- Consumes: `AmaranPayload`, `FixtureState` (Task 1); `MeshFile`, `MeshConfig`, `MemoryStorage` (Task 3); `Settings` (Task 2).
- Produces:
  - `@MainActor public protocol LightLink: AnyObject { func readState(of address: UInt16) async throws -> FixtureState; func send(_ payload: Data, to address: UInt16) async throws }`
  - `public enum LinkError: Error, Equatable { case bluetoothOff, bluetoothDenied, noProxyFound, connectFailed, noReply }` with `var reason: String`: "Bluetooth is off", "Bluetooth permission denied", "no light found nearby", "could not connect", "did not respond".
  - `@MainActor final class ReplyWaiters { func wait(for address: UInt16, timeout: Duration) async -> FixtureState?; func deliver(source: UInt16, opCode: UInt32, parameters: Data) }`. `deliver` resumes the oldest waiter for that source, only for an opcode in `AmaranPayload.replyOpCodes` whose parameters decode. Anything else is dropped. A waiter resolves to `nil` at its timeout.
  - `@MainActor public final class MeshSession: LightLink` with `public init(meshFile: MeshFile) throws`, `public func disconnect()`.

- [ ] **Step 1: Write the failing tests for `ReplyWaiters`**

```swift
@MainActor @Test func replyFromWaitedLightResolves() async { /* wait(for: 3, 1s) in a Task; deliver(source: 3, opCode: 0x26, parameters: hex("d5010000004061181902")); expect intensity 100 */ }
@MainActor @Test func replyFromOtherLightIsIgnored() async { /* wait(for: 3, 0.3s); deliver from 8 with a valid state; expect nil */ }
@MainActor @Test func undecodableOrWrongOpcodeIsIgnored() async { /* bad checksum, and opcode 0x55; expect nil */ }
@MainActor @Test func replyBeforeWaitIsNotUsed() async { /* deliver from 3, then wait(for: 3, 0.3s); expect nil */ }
@MainActor @Test func opcode27Counts() async { /* 0x27 with valid state resolves */ }
```

- [ ] **Step 2: Run and see them fail.**

- [ ] **Step 3: Implement `LightLink.swift` and `ReplyWaiters.swift`; run the tests and see them pass.**

- [ ] **Step 4: Implement `MeshSession.swift`**

It builds a `MeshNetworkManager(using: MemoryStorage())` and imports `MeshConfig.configurationDatabase(for:appAddress: Settings.appAddress, meshUUID: Settings.meshUUID, provisionerUUID: Settings.provisionerUUID)`. It sets `proxyFilter.initialState = .acceptList(addresses: [Settings.appAddress, 0x0001])` and acts as the manager's `MeshNetworkDelegate`, forwarding every received message to `ReplyWaiters.deliver`. A `send` or `readState` connects first if needed. Concurrent callers share one in-flight connect `Task`.

- **Waiting for Bluetooth:** wait up to 10 s for `.poweredOn`. `.unauthorized` throws `.bluetoothDenied`, `.poweredOff` throws `.bluetoothOff`.
- **Scanning:** scan for service `1828` for up to 5 s, ending early 1 s after the first match. Keep adverts where service data type 0x00 matches `matches(networkId:)` or type 0x01 matches `matches(hash:random:)`, and pick the strongest RSSI. None found throws `.noProxyFound`.
- **Opening the bearer:** `GattBearer(target:)`, with delegate, dataDelegate = manager, transmitter = bearer. Open with a 15 s timeout, then wait up to 8 s for `proxyFilterUpdateAcknowledged`. Failing either throws `.connectFailed`.
- **Sending:** `send` wraps the payload in a `MeshMessage` with opcode 0x26 and sends it to `MeshAddress(address)` using `applicationKeys[0]`. Port `AmaranMessage` from the spike.
- **Reading state:** `readState` sends `AmaranPayload.readState()` and awaits `waiters.wait(for:timeout: .seconds(4))`. `nil` throws `.noReply`.
- **Idle disconnect:** 30 s after the last `send` or `readState`, the session closes the bearer. A bearer that closes on its own resets the session, so the next call reconnects.
- **Logging:** the NordicMesh logger stays unset in release builds. In debug builds it goes through `os.Logger` with any 32-hex run replaced by `<128-bit value>`.

- [ ] **Step 5: Build the package**

Run: `swift build --package-path Packages/FaceLightCore`
Expected: builds with no warnings from FaceLight's own files. Hardware verification happens in Task 6.

- [ ] **Step 6: Commit** — `core: connect to the lights through NordicMesh`

---

### Task 5: Confirmed light changes

**Files:**
- Create: `Packages/FaceLightCore/Sources/FaceLightCore/LightController.swift`
- Create: `Packages/FaceLightCore/Sources/FaceLightCore/Commands.swift`
- Create: `Packages/FaceLightCore/Sources/FaceLightCore/SendThrottle.swift`
- Test: `Packages/FaceLightCore/Tests/FaceLightCoreTests/LightControllerTests.swift`
- Test: `Packages/FaceLightCore/Tests/FaceLightCoreTests/CommandsTests.swift`

**Interfaces:**
- Consumes: `LightLink`, `LinkError` (Task 4); `AmaranPayload`, `FixtureState` (Task 1); `LightLevels`, `Settings` (Task 2); `MeshFile.Light` (Task 3).
- Produces:
  - `public struct LightTarget: Equatable, Sendable { name: String; address: UInt16; kelvin: Int; intensity: Int }` (intensity 0-1000).
  - `public enum LightResult: Equatable, Sendable { case confirmed(name: String, state: FixtureState); case failed(name: String, reason: String) }`.
  - `@MainActor public final class LightController { init(link: LightLink, settleDelay: Duration = .milliseconds(700)); func apply(_ targets: [LightTarget]) async -> [LightResult]; func read(_ lights: [MeshFile.Light]) async -> [LightResult]; func sendUnconfirmed(_ targets: [LightTarget]) async }`. All three run one at a time in call order, through an internal queue: a later call waits for the earlier one to finish.
  - `public enum Commands { static func onTargets(_ levels: LightLevels, key: MeshFile.Light, fill: MeshFile.Light) -> [LightTarget]; static func offTargets(key: MeshFile.Light, fill: MeshFile.Light, lastKelvin: [UInt16: Int]) -> [LightTarget]; static func manualKelvin(_ value: Double) -> Int; static func intensity(percent: Double) -> Int }`. Targets are always ordered key (Left) then fill (Right).
  - `public struct SendThrottle { init(interval: Duration = .milliseconds(250)); mutating func shouldSend(at: ContinuousClock.Instant) -> Bool }`.

- [ ] **Step 1: Write the failing tests**

`SimulatedLink` in the test file is a `LightLink` that keeps a `FixtureState` per address. `send` decodes CCT payloads into that state, `readState` returns it, and it records every call in `log: [String]`. Two options control it: `ignoreSends: [UInt16: Int]`, which drops the first N sends to an address, and `unreachable: Set<UInt16>`, where every call throws `LinkError.noProxyFound`.

```swift
@MainActor @Test func confirmsBoth()                       // both .confirmed; log is send L, read L, send R, read R
@MainActor @Test func resendsOnceOnMismatch()              // ignoreSends[8] = 1 → Left confirmed; Left sent twice
@MainActor @Test func failsAfterSecondMismatch()           // ignoreSends[8] = 2 → .failed("Left", "did not confirm the change")
@MainActor @Test func unreachableLightFailsAndOtherStillSet() // unreachable [8] → Left .failed(reason "no light found nearby"), Right .confirmed
@MainActor @Test func concurrentAppliesDoNotInterleave()   // two applies started together: log has all of the first's entries before the second's
@MainActor @Test func sendUnconfirmedDoesNotRead()         // log has sends only
```

`CommandsTests`:

```swift
@Test func onTargetsUseLevels() { /* LightLevels(30, 13, 4110) → [Left 4110K 300, Right 4110K 130] */ }
@Test func offTargetsKeepLastKelvinOrDefault() { /* lastKelvin [8: 3900] → Left 3900K 0, Right 2700K 0 */ }
@Test func manualKelvinClampsAndSteps() { #expect(Commands.manualKelvin(3904.9) == 3900); #expect(Commands.manualKelvin(100) == 2300); #expect(Commands.manualKelvin(12000) == 10000) }
@Test func percentToIntensity() { #expect(Commands.intensity(percent: 32.4) == 320); #expect(Commands.intensity(percent: 150) == 1000) }
@Test func throttleAllowsFourPerSecond() { /* instants 0, 0.1, 0.26, 0.3, 0.52 s → true, false, true, false, true */ }
```

- [ ] **Step 2: Run and see them fail.**

- [ ] **Step 3: Implement**

`apply`, for each target in order:

1. Send `AmaranPayload.cct`.
2. Wait `settleDelay`.
3. `readState`. It is confirmed when `intensity` and `kelvin` equal the target's. Compare kelvin after the same rounding and clamping that `cct` applies.
4. On a mismatch, send again and read again once.

A thrown `LinkError` becomes `.failed` with its `reason`, and the next target still runs. `Commands.intensity` rounds to whole percent first (32.4% → 32% → 320).

- [ ] **Step 4: Run the tests** — all pass.

- [ ] **Step 5: Commit** — `core: confirm every light change with a read-back`

---

### Task 6: Hardware check

**Files:**
- Modify: `Packages/FaceLightCore/Package.swift` (add executable product `facelight-check`)
- Create: `Packages/FaceLightCore/Sources/facelight-check/main.swift`
- Create: `Packages/FaceLightCore/Sources/facelight-check/Info.plist` (`CFBundleIdentifier` `name.carothers.facelight-check`, `NSBluetoothAlwaysUsageDescription`)

**Interfaces:**
- Consumes: `MeshConfig.load`, `Settings.meshFileURL`, `MeshSession`, `LightController`, `LightTarget`, `LightResult`, `Commands.offTargets`.

- [ ] **Step 1: Write the executable**

Embed the Info.plist the way the spike did, with linker `-sectcreate __TEXT __info_plist` through `unsafeFlags`. Without it, CoreBluetooth aborts the process. The check does this:

1. Load `mesh.json` and read both lights.
2. Apply 3900K at 10% (intensity 100) to both.
3. Apply off.
4. Print one `PASS`/`FAIL` line per step and light, then exit 0 only if all pass.

The off step runs even when an earlier step failed or threw, so the lights always end dark. `--help` explains what it changes on the real lights and that it ends with both at 0%.

- [ ] **Step 2: Run it against the lights**

Run: `swift run --package-path Packages/FaceLightCore facelight-check`
Expected: all lines `PASS`, the last ones showing both lights at intensity 0, exit 0. If it fails, fix the cause in Task 4's code before going on.

- [ ] **Step 3: Commit** — `check: add the hardware check for both lights`

---

### Task 7: The menu bar app

**Files:**
- Create: `project.yml`
- Create: `App/Info.plist`
- Create: `App/FaceLightApp.swift`
- Create: `App/LightsModel.swift`
- Create: `App/MenuView.swift`
- Create: `App/LocationProvider.swift`
- Create: `App/LoginItem.swift`

**Interfaces:**
- Consumes: everything in `FaceLightCore`.
- Produces: `@MainActor @Observable final class LightsModel` with `static let shared`. It has `rows: [LightRow]` (Left then Right; `LightRow` holds `name`, `percent: Double`, `failure: String?`), `kelvin: Double`, `busy: Bool`, `notice: String?` (configuration error or "No location; using night levels"), `hasWarning: Bool`, and `controlsEnabled: Bool`. Methods: `func refresh() async`, `func lightsOn() async -> [LightResult]`, `func lightsOff() async -> [LightResult]`, `func brightnessChanged(_ name: String, percent: Double, editing: Bool) async`, `func kelvinChanged(_ kelvin: Double, editing: Bool) async`. Task 8's intents call `lightsOn` and `lightsOff`.

- [ ] **Step 1: Write `project.yml`**

- **Project:** XcodeGen project `FaceLight`, deployment target `macOS: "27.0"`, local package `FaceLightCore` at `Packages/FaceLightCore`.
- **Target:** one target `FaceLight`, type `application`, platform `macOS`, sources `App`, depending on package product `FaceLightCore`.
- **Build settings:** `PRODUCT_BUNDLE_IDENTIFIER: name.carothers.FaceLight`, `DEVELOPMENT_TEAM: 5MX28GBBG3`, `CODE_SIGN_STYLE: Automatic`, `SWIFT_VERSION: 6.0`, `ENABLE_HARDENED_RUNTIME: NO`, `INFOPLIST_FILE: App/Info.plist`.
- **Info.plist:** `LSUIElement` true, `NSBluetoothAlwaysUsageDescription` ("FaceLight controls your Amaran lights over Bluetooth."), `NSLocationUsageDescription` ("FaceLight sets your lights' brightness and color temperature to the time of day where you are.").

- [ ] **Step 2: Implement the app files**

- `FaceLightApp.swift`: `MenuBarExtra` with `.menuBarExtraStyle(.window)`. The icon is `lightbulb`, or `lightbulb.fill` while any light is above 0%, and gets the `exclamationmark.triangle.fill` badge while `hasWarning` is true. The menu content is `MenuView`.
- `MenuView.swift`: the layout from the spec's "What Gavin sees":
  - A slider per light from 0 to 100, with its percent label and the failure text under it. A failed light's slider is disabled.
  - A "Color temp" slider over `Settings.kelvinRange` in steps of 10, labeled in K.
  - Buttons "Lights On" and "Lights Off".
  - An "Open at Login" toggle, then "Quit".

  Every control is disabled while `busy` is true or `controlsEnabled` is false; while `busy`, the percent and K labels read `working…`. A slider's `onEditingChanged` reports `editing: false` on release. Opening the menu calls `refresh()`.
- `LightsModel.swift`: on init, loads `mesh.json`. A `MeshConfigError` sets `notice` to its `reason` and `controlsEnabled = false`. Otherwise the model creates a `MeshSession` and a `LightController`.
  - `lightsOn`: uses `CallLevels.levels(at: .now, location: LocationProvider.shared.lastKnown)`, sets `notice` when `usedNightFallback` is true, calls `LocationProvider.shared.refresh()`, then applies `Commands.onTargets`.
  - `lightsOff`: applies `Commands.offTargets`, with `lastKelvin` taken from the last results.
  - While dragging, slider changes go through a `SendThrottle` and `sendUnconfirmed`. On release they go through `apply` for the affected light, or both lights for color temp.
  - Every result updates `rows`, `kelvin` (Left's value) and `hasWarning`.
- `LocationProvider.swift`: `@MainActor final class` with `static let shared`, wrapping `CLLocationManager` with `desiredAccuracy = kCLLocationAccuracyReduced`. `lastKnown: Coordinate?` is stored in `UserDefaults` under `lastLocation`. `refresh()` asks for authorization if it hasn't been decided, then calls `requestLocation()`, and the delegate stores the fix. Errors leave `lastKnown` as it was.
- `LoginItem.swift`: `isEnabled` reads `SMAppService.mainApp.status == .enabled`, and `setEnabled(_:)` registers or unregisters.

- [ ] **Step 3: Build**

Run: `xcodegen generate && xcodebuild -project FaceLight.xcodeproj -scheme FaceLight -configuration Debug -derivedDataPath build build 2>&1 | tail -5`
Expected: `** BUILD SUCCEEDED **`.

- [ ] **Step 4: Check on the real lights**

Run `open build/Build/Products/Debug/FaceLight.app` and check by hand:

1. The icon appears with no Dock icon.
2. The menu shows both lights' real levels.
3. Lights On sets levels matching `CallLevels` for now. The first time, approve the Bluetooth and location prompts.
4. Dragging a slider changes the light live, and releasing it confirms.
5. Lights Off sets both to 0%.
6. Open at Login toggles and shows up under Login Items in System Settings.

End with Lights Off and confirm both read 0%.

- [ ] **Step 5: Commit** — `app: add the FaceLight menu bar app`

---

### Task 8: Shortcuts actions, install script and README

**Files:**
- Create: `App/LightsIntents.swift`
- Create: `scripts/install.sh`
- Create: `README.md`

**Interfaces:**
- Consumes: `LightsModel.shared.lightsOn()`, `lightsOff()` (Task 7); `LightResult` (Task 5).

- [ ] **Step 1: Implement `LightsIntents.swift`**

- **Intents:** `LightsOnIntent` and `LightsOffIntent`, `AppIntent`s titled "Lights On" and "Lights Off", with `openAppWhenRun = false`. `perform()` awaits the model method. When every result is `.confirmed`, it returns `.result(dialog:)` with a short summary such as "Left 30%, Right 13%, 4110K". Otherwise it throws `LightsIntentError.failed(String)`, a `CustomLocalizedStringResourceConvertible` error whose message lists each failure, such as "Left: no light found nearby".
- **Shortcuts:** an `AppShortcutsProvider` exposes both, with phrases "Turn on \(.applicationName)" and "Turn off \(.applicationName)".

- [ ] **Step 2: Write `scripts/install.sh`**

`set -euo pipefail`; `--help` says what it does and when to use it. The script:

1. Runs `xcodegen generate`.
2. Builds Release into `build/` with output in `build/install.log`, printing only the last 20 lines on failure.
3. Quits a running FaceLight (`osascript -e 'quit app "FaceLight"'`, ignoring "not running").
4. Copies it with `ditto build/Build/Products/Release/FaceLight.app /Applications/FaceLight.app` and opens it.
5. Prints the installed path.

It does not run the hardware check; the README says to run that first.

- [ ] **Step 3: Write `README.md`**

The README covers:

- What FaceLight does.
- Requirements: Xcode 27.3, XcodeGen, and amaran-cli's `mesh.json`.
- Running the unit tests and the hardware check, and that the check changes the real lights and ends with both at 0%.
- Installing with `scripts/install.sh`.
- Pointing the "Start Video Call" and "End Video Call" shortcuts at FaceLight's "Lights On" and "Lights Off".
- The mesh address rule: FaceLight uses 0x7FFC, and `Settings.meshUUID` must never change.

- [ ] **Step 4: Verify**

Run: `swift test --package-path Packages/FaceLightCore`, then `scripts/install.sh`. Then, in the Shortcuts app, run "Lights On", then "Lights Off".
Expected: tests pass. The install prints `/Applications/FaceLight.app`. Both shortcuts finish with a summary dialog, and the lights end at 0%, confirmed in the menu.

- [ ] **Step 5: Commit** — `app: add Shortcuts actions, install script and README`
