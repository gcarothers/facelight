// Copyright 2026 Gavin Carothers
// SPDX-License-Identifier: Apache-2.0

import AppKit
import FaceLightCore
import SwiftUI

@main
struct FaceLightApp: App {
    @State private var model = LightsModel.shared

    var body: some Scene {
        MenuBarExtra {
            MenuView(model: model)
        } label: {
            Image(nsImage: MenuBarIcon.image(lit: model.anyLit, warning: model.hasWarning))
        }
        .menuBarExtraStyle(.window)
    }
}

/// The menu bar icon: a lightbulb, filled and with rays while a light is on, with a small warning triangle over
/// its corner while a light has failed. There is no SF Symbol for the badged bulb, so it is drawn.
enum MenuBarIcon {
    static func image(lit: Bool, warning: Bool) -> NSImage {
        let configuration = NSImage.SymbolConfiguration(pointSize: 14, weight: .regular)
        let bulb = NSImage(systemSymbolName: lit ? "lightbulb.max.fill" : "lightbulb", accessibilityDescription: "FaceLight")!
            .withSymbolConfiguration(configuration)!
        guard warning else {
            bulb.isTemplate = true
            return bulb
        }
        let badge = NSImage(systemSymbolName: "exclamationmark.triangle.fill", accessibilityDescription: "Light failed")!
            .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 8, weight: .bold))!
        let size = NSSize(width: bulb.size.width + 4, height: bulb.size.height)
        let image = NSImage(size: size, flipped: false) { _ in
            bulb.draw(in: NSRect(origin: .zero, size: bulb.size))
            badge.draw(in: NSRect(x: size.width - badge.size.width, y: 0, width: badge.size.width, height: badge.size.height))
            return true
        }
        image.isTemplate = true
        image.accessibilityDescription = "FaceLight: a light failed"
        return image
    }
}
