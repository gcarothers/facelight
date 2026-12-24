# FaceLight

A macOS menu bar app that turns Gavin's two Amaran Ace 25c desk lights on for a video call and off
afterwards. **Lights On** sets levels for the time of day (warm and dim at night, brighter and cooler
by day), using the Mac's city-level location. **Lights Off** dims both to 0%: the Ace 25c ignores
power commands. Sliders give manual brightness per light and one shared color temperature. Every
change is confirmed by reading the light back.

FaceLight talks to the lights directly over Bluetooth mesh through Nordic's nRF Mesh library.
Nothing runs in the background between uses. See `docs/superpowers/specs/2026-12-24-facelight-design.md`.

## Requirements

- Xcode 27.3 (macOS 27.3 SDK) and [XcodeGen](https://github.com/yonaskolb/XcodeGen).
- The mesh keys, once: on first launch FaceLight imports amaran-cli's mesh configuration from
  `~/Library/Application Support/amaran-cli/ble/mesh.json` (lights named `Left` and `Right`) into a
  login keychain item, "FaceLight mesh keys". After that it only uses the keychain item, and
  amaran-cli can be removed. The keys came from Amaran Desktop's database, through amaran-cli's
  `ble import`; a factory-reset light has to be paired again by an Aputure app.

## Testing

```sh
swift test --package-path Packages/FaceLightCore
```

The hardware check runs the real light-control code against the real lights. It **changes the
lights**: reads both, sets both to 3900K at 10%, then sets both to 0% and confirms that, so they end
dark even if an earlier step fails.

```sh
swift run --package-path Packages/FaceLightCore facelight-check
```

Every line must say `PASS`. Run both before installing.

## Installing

```sh
scripts/install.sh
```

Then in the Shortcuts app, change the "Start Video Call" and "End Video Call" shortcuts to use
FaceLight's **Lights On** and **Lights Off** actions instead of running amaran-cli.

## Mesh identity

FaceLight sends from mesh address `0x7FFC`, so it never collides with amaran-cli's daemon (`0x7FFE`)
or Amaran Desktop (`0x0001`). `Settings.meshUUID` must never change: NordicMesh stores FaceLight's
message sequence number under it, and the lights drop messages whose sequence number goes backwards.

## License

Apache License 2.0; see `LICENSE`. Parts ported from amaran-cli keep its MIT notice, in `NOTICE`.
