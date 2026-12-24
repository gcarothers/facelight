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

/// The menu bar icon: a lightbulb, filled and with rays while a light is on, with a small warning
/// triangle over its corner while a light has failed. Both bulbs are drawn on a canvas the size of
/// the one with rays, so the menu bar item keeps its width; the plain bulb sits centered at the
/// bottom, where the bulb with rays has its base. There is no SF Symbol for the badged bulb.
enum MenuBarIcon {
    static func image(lit: Bool, warning: Bool) -> NSImage {
        let configuration = NSImage.SymbolConfiguration(pointSize: 14, weight: .regular)
        func symbol(_ name: String) -> NSImage {
            NSImage(systemSymbolName: name, accessibilityDescription: "FaceLight")!.withSymbolConfiguration(configuration)!
        }
        let canvas = symbol("lightbulb.max.fill").size
        let bulb = symbol(lit ? "lightbulb.max.fill" : "lightbulb")
        let badge = NSImage(systemSymbolName: "exclamationmark.triangle.fill", accessibilityDescription: "Light failed")!
            .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 8, weight: .bold))!
        let size = NSSize(width: canvas.width + (warning ? 4 : 0), height: canvas.height)
        let image = NSImage(size: size, flipped: false) { _ in
            bulb.draw(in: NSRect(x: (canvas.width - bulb.size.width) / 2, y: 0,
                                 width: bulb.size.width, height: bulb.size.height))
            if warning {
                badge.draw(in: NSRect(x: size.width - badge.size.width, y: 0, width: badge.size.width, height: badge.size.height))
            }
            return true
        }
        image.isTemplate = true
        image.accessibilityDescription = warning ? "FaceLight: a light failed" : "FaceLight"
        return image
    }
}
