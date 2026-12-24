# FaceLight design

Date: 2026-12-24

## Intent

Gavin has two Aputure Amaran Ace 25c lights on his desk for video calls. Today they are driven by
amaran-cli, a Node CLI plus a background Bluetooth daemon under launchd. That setup has broken in
ways unrelated to lighting: the node path moved on a Homebrew upgrade, a disk cleaner deleted the
daemon's build folder, and launchd then crash-looped it 24,000 times without anyone noticing.

FaceLight is a small native macOS menu bar app that does one thing: turn those two lights on for a
call and off afterwards. Success is that Gavin never has to fix his lights before a call again.

## Goals

- Menu bar app with **Lights On** and **Lights Off**.
- **On** sets both lights to levels that follow the time of day, computed once when pressed and held
  for the whole call (no updates during the call).
- **Off** sets both lights to 0%.
- Manual controls: a brightness slider per light and one shared color temperature slider.
- Shows each light's state as read back from the light.
- Shortcuts actions **Lights On** and **Lights Off**, replacing Gavin's existing "Start Video Call"
  and "End Video Call" shortcuts, which today run shell scripts.
- Optional open at login.
- No Node, no launchd daemon, no build folder on the runtime path.

## Non-goals

- Hue lights in this version. They come next (see "Later"); the code is arranged so adding them does
  not mean reworking light control. Replacing the shortcuts loses nothing today: amaran-cli's config
  has no Hue bridge paired and no `videoCall.hueLights`, so its `video-call` only drives the two
  Amarans.
- Full color (HSI), although the Ace 25c supports it. It is planned for the next version (see
  "Later"); this version sets color temperature only.
- Weather, cloud cover, max-lux calibration, the multiple curve types, effects, fan control,
  groups, scenes, the web dashboard, the circadian service. amaran-cli has all of these; FaceLight
  needs none.
- Provisioning lights or managing the mesh. The lights are already on a mesh; FaceLight joins it with
  existing keys.
- Supporting light models other than the Ace 25c, or more than these two lights.
- Distribution. This is a personal app for one Mac.

## Anti-goals

- Anything that can silently stop working between calls the way the daemon did: background
  processes, files a cleaner may delete, paths that change on upgrades.
- Showing a light as set when it was not. The state shown is what the light reported back.
- Disturbing the amaran-cli daemon while both exist (see "Mesh identity").

## Constraints and facts

- Both lights are Ace 25c. Names and mesh unicast addresses: **Left = 0x0008**, **Right = 0x0003**.
  The Ace 25c **ignores power commands**, so "off" means intensity 0, and "on" is any CCT command
  with intensity above 0. Supported CCT range is 2300-10000K.
- Mesh keys (network key, application key, per-light device keys) live in amaran-cli's private file
  `~/Library/Application Support/amaran-cli/ble/mesh.json`
  (`{netKey, appKey, source, lights: [{name, address, model, deviceKey, mac, key}]}`, keys as 32-char
  hex). It contains secrets: never log, print, copy into the repo, or write keys anywhere else.
- Amaran lighting messages use the one-byte access opcode **0x26**, application-key encrypted, sent
  to the light's unicast address. Payload is 10 bytes (format below). Replies arrive with opcode
  0x26 or 0x27.
- **The lights send every reply to address 0x0001** (the Amaran Desktop provisioner), not to the
  requester. The proxy filter must be an accept list containing FaceLight's own address **and 0x0001**,
  or replies never arrive.
- Proven on Gavin's hardware on 2026-12-24 by a throwaway spike (see "Spike result").

### Amaran payload format

Ported from amaran-cli `src/ble/packets.ts` and `src/ble/telink.ts`. A 72-bit little-endian field:
bytes 0-7 are its low 64 bits, byte 8 is bits 64-71; byte 9 is the type; then byte 0 is overwritten
with a checksum, the sum of bytes 1-9 mod 256.

- Read state: type `0x0E`, no fields.
- CCT: type `0x82`. Intensity 0-1000 (tenths of a percent) at bit 62 (10 bits); CCT in 10K units at
  bit 52 (10 bits); G/M tint at bit 45 (7 bits), where 10 means neutral (always send 10).
- State reply (10 bytes after the opcode): checksum as above; mode = byte 9 & 0x7F (2 = CCT,
  1 = HSI, 7 = effect); intensity = bits 62-71; in CCT mode, CCT = bits 52-61 × 10 and bit 42 must be
  0. Byte 1 bit 0 clear means the light reports itself asleep.

Known-good vectors from the spike (hex, payload only):

| message | bytes |
|---|---|
| read state | `0e00000000000000000e` |
| CCT 3900K, intensity 100 | `54000000004061181982` |
| CCT 3900K, intensity 0 | `3b000000004061180082` |
| reply: CCT 3600K, intensity 0 | `da010000004081160002` |
| reply: CCT 3900K, intensity 100 | `d5010000004061181902` |
| reply: CCT 3900K, intensity 0 | `bc010000004061180002` |

### Location approaches

CoreLocation (Gavin suggested it; the details above are the design's proposal) versus a fixed coordinate in `Settings.swift`. The fixed coordinate
avoids a permission prompt but is wrong whenever the Mac is somewhere else.

## Approaches considered

1. **Nordic's nRF Mesh library (NordicMesh) for the mesh layer. Chosen.** BSD-3, Swift Package
   Manager, declares macOS 10.15+. It imports a Mesh Configuration Database JSON, sends custom
   one-byte-opcode messages, delivers unknown replies to a delegate, and has a GATT proxy bearer. The
   spike proved all of this against the real lights. FaceLight's own mesh code is then only the
   Amaran payload format (about 60 lines). Cost: two dependencies (NordicMesh and CryptoSwift).
2. **Port amaran-cli's own mesh code to Swift.** About 1,000 lines of Bluetooth Mesh networking and
   crypto, plus CCM built on CommonCrypto. No dependencies, but much more code to write and get right.
   It stays the fallback if NordicMesh ever stops working.
3. **A Swift menu bar app calling the existing Node daemon.** Rejected: it keeps exactly the parts
   that keep breaking.

Gavin chose approach 1 once the spike passed.

## Design

### What Gavin sees

A menu bar icon (a light symbol). Its menu:

```
Left        [━━━━━━●━━━━━━━]  32%
Right       [━━━●━━━━━━━━━━]  14%
Color temp  [━━━━━━━●━━━━━━]  3900K
──────────────
Lights On
Lights Off
──────────────
Open at Login  ✓
Quit
```

- The sliders show the last state read back from the lights. They are refreshed when the menu
  opens, and after every change. A light that failed shows its slider disabled and a short reason
  under it (`Left  not reached: no light found nearby`).
- While On or Off runs, the controls show `working…` and are disabled.
- If either light fails, the icon shows a warning badge until the next success, and the status line
  names the failure (for example, "no light found nearby" or "did not confirm the change").

### Lights On: the levels

Computed once when On is pressed, from the current time and the Mac's location (see "Location"):

- **Curve position `p`**: 0 when the sun is at or below the horizon; otherwise the sun's altitude
  divided by today's solar-noon altitude, clamped to 0-1. Sun position uses the standard NOAA /
  suncalc formulas (a few dozen lines, no dependency).
- **Key light (Left)**: `round(24 + (35 - 24) × p)` percent.
- **Fill light (Right)**: `round(10 + (15 - 10) × p)` percent.
- **CCT**: `round(2700 + (5500 - 2700) × p)` Kelvin, rounded to the nearest 10K.

So at night: Left 24%, Right 10%, 2700K. At solar noon: Left 35%, Right 15%, 5500K. These match
amaran-cli's video-call night and day levels and its 2700K warm floor; the CCT curve is a deliberate
simplification of amaran-cli's CIE daylight curve.

The key/fill assignment and the night/day levels are constants in one settings file in the source
(`Settings.swift`), not a preferences window. Changing them is a code change.

### Location

- CoreLocation, city-level: reduced accuracy (`desiredAccuracy` of a kilometre or coarser). The sun
  calculation needs nothing finer.
- macOS asks for permission the first time Lights On is pressed. `NSLocationUsageDescription` in
  Info.plist explains it sets light color and brightness to the time of day.
- A press never waits for a fix. It uses the last known location, stored in `UserDefaults`, and
  starts a background request whose result is stored for next time. This keeps menu presses and
  Shortcuts quick.
- With no stored location (permission denied, or no fix yet), On uses the night levels (Left 24%,
  Right 10%, 2700K), and the menu shows "No location; using night levels". The lights always come on.

### Manual controls

- **Brightness**: one slider per light, 0-100%.
- **Color temp**: one slider for both lights, 2700-6500K, in 10K steps. The Ace 25c accepts
  2300-10000K, but at the top end the light did not look like the number, so Gavin chose 2700-6500K.
  Both lights always get the same color temperature, as with Lights On.
- While a slider is dragged, changes are sent at most about 4 times a second, without waiting for
  read-back, so the mesh is not flooded. On release, the final value is sent and confirmed as in
  "Applying a change".
- If the two lights report different color temperatures (set by another tool), the slider shows
  Left's value; the next color temperature change sets both.
- Lights On and Lights Off move the sliders to the new read-back state.
- No Shortcuts action for manual levels in this version.

### Lights Off

Both lights: CCT command with intensity 0, keeping the CCT the light currently reports (or 2700K if
it has not been read). Then read back.

### Applying a change

For each light in order (Left, then Right): send the CCT command, wait about 0.7 s, read state, and
compare. The light counts as set when the read-back intensity and CCT match what was sent. If it does
not match, send once more and read again; if it still does not match, report that light as failed and
continue with the other light. The app never reports success without a matching read-back.

### Connection

- FaceLight connects **only when a command runs or the menu opens**, and disconnects after a short
  idle period (about 30 s), so nothing runs between calls.
- Connect: scan for the Mesh Proxy service (0x1828) for up to 5 s, keep advertisements whose network
  ID (service data type 0x00) or node identity (type 0x01) matches the network, connect to the
  strongest, open the GATT bearer, and wait for the proxy filter acknowledgement.
- Proxy filter: accept list `{FaceLight's address, 0x0001}`.
- A connection failure is reported on both lights' status lines. No automatic retry loop: the next
  press tries again.

### Mesh identity

- FaceLight sends from unicast address **0x7FFC**. It must not reuse 0x7FFE (the amaran-cli daemon,
  whose sequence numbers it would collide with), 0x7FFD (used by the spike), 0x0001 (Amaran Desktop),
  or the lights' addresses.
- At launch, FaceLight reads `mesh.json` and builds an in-memory Mesh Configuration Database for
  NordicMesh: one network key and one application key (index 0), a provisioner and node for
  FaceLight at 0x7FFC, and a node for each light. The database stays in memory; FaceLight never
  writes keys to disk.
- The database's `meshUUID` is a fixed constant in the source. NordicMesh keeps the sequence number
  and IV index per network in `UserDefaults` under that UUID; a fixed UUID means the sequence number
  keeps increasing across launches, which the lights' replay protection needs.
- If `mesh.json` is missing or unreadable, the menu says so and the buttons are disabled.

**Own keys (added 2026-12-24, approved by Gavin).** FaceLight keeps its own copy of the keys, so
it no longer depends on amaran-cli:

- The network key, app key and each light's name, address and device key live in one
  generic-password item in the login keychain (service `name.carothers.FaceLight.mesh`).
- On launch FaceLight uses that item. Only if there is none does it read amaran-cli's `mesh.json`,
  validate it as before, and save it to the item; it never reads the file again.
- With neither, the menu says "No mesh keys: install amaran-cli's mesh.json once to import them".
- `facelight-check` reads the same item, through the same code. Being a separate, unsigned binary,
  it gets a Keychain prompt; it never imports, so the item stays owned by the app.
- Tests use the real keychain under a test-only service name.

Where the keys come from in the first place: Amaran Desktop created the network and stores the keys
in its `amaran.db`; amaran-cli's `ble import` copied them to `mesh.json`. Neither amaran-cli nor
FaceLight can pair a light, so a factory-reset light needs an Aputure app to pair it again. Pairing
from FaceLight through NordicMesh is a possible later project (see "Later").

### Shortcuts

App Intents **Lights On** and **Lights Off**. Each runs the same code as the menu item and returns
when both lights are confirmed or have failed; a failure throws an error whose message names the
light, so a Shortcut shows it. Gavin then points his two existing shortcuts at these actions.

### Structure

Two parts, so Hue can be added later without touching the mesh code:

- **Light control** (no UI): mesh setup from `mesh.json`, connection, Amaran payloads, "set these
  levels on these lights and confirm", the curve.
- **App**: the SwiftUI `MenuBarExtra`, App Intents, open-at-login (`SMAppService`).

### Platform and build

- Swift 6 and SwiftUI, built with the latest installed Xcode and macOS SDK (Xcode 27.3, macOS 27.3
  SDK as of 2026-12-24), at Gavin's request. The deployment target is macOS 27, since the app runs
  only on Gavin's Mac, so current APIs are used directly with no fallbacks for older systems.
- Xcode project generated by XcodeGen (installed) from a checked-in `project.yml`, so the project
  file is reproducible.
- Not sandboxed (it reads amaran-cli's file under Application Support); signed with Gavin's
  development identity so the Bluetooth and location permissions stay attached to the app across
  rebuilds. `NSBluetoothAlwaysUsageDescription` and `NSLocationUsageDescription` in Info.plist. `LSUIElement` so it has no Dock icon.
- Installed by building and copying to `/Applications`.

## Testing

- Unit tests with no hardware: payload encoding and reply decoding against the vectors above,
  checksum rejection, the curve (night, noon, mid-morning, polar edge cases), level rounding, the
  night-levels fallback with no location, and
  building the configuration database from a fixture `mesh.json` with made-up keys.
- No mocked mesh or Bluetooth tests. Light control is tested against the real lights by a documented
  manual hardware check (connect, read both, On, Off, confirm), run before each install. The check
  leaves both lights at 0%, read back to confirm.

## Spike result (2026-12-24)

A throwaway command-line program (outside this repo) imported the network into NordicMesh at 0x7FFD,
connected through a proxy in under a second with the amaran-cli daemon still running, read the Right
light, set it to 3900K at 10%, read that back exactly, set it to 0%, and read 0% back. All replies
were addressed to 0x0001 and were delivered once 0x0001 was in the proxy filter.

## Later

- **Full color**: the Ace 25c supports HSI color (amaran-cli's `hsiPacket` in `src/ble/telink.ts`
  has the payload). Planned for the next version.
- **Hue**: turn office Hue lights on and off with the call, through the Hue bridge REST API (HomeKit
  is only available to Mac Catalyst apps). amaran-cli's `src/hue/bridge.ts` has working pairing code
  to port.
- **Pairing**: provision a factory-reset light from FaceLight with NordicMesh, so recovering from a reset needs no Aputure app. Unknown whether the Ace 25c needs Aputure-specific setup after provisioning; start with a test on one light.

## Left to the builder

- Menu icon artwork and exact wording of status and error text.
- The NOAA/suncalc port details, within the behavior above.
- Idle-disconnect timing and scan timeout, within the ranges above.
- Internal file and type layout inside the two parts.
