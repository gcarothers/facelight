// Copyright 2026 Gavin Carothers
// SPDX-License-Identifier: Apache-2.0

import AppIntents
import FaceLightCore

/// Shortcuts actions. They run the same code as the menu, in the app's process, and finish only
/// once both lights have confirmed the change or failed.
struct LightsOnIntent: AppIntent {
    static let title: LocalizedStringResource = "Lights On"
    static let description = IntentDescription("Turns your lights on for a call, at levels for the time of day.")
    static let openAppWhenRun = false

    @MainActor func perform() async throws -> some IntentResult & ProvidesDialog {
        try LightsSummary.result(for: await LightsModel.shared.lightsOnHere())
    }
}

struct LightsOffIntent: AppIntent {
    static let title: LocalizedStringResource = "Lights Off"
    static let description = IntentDescription("Dims your lights to 0%.")
    static let openAppWhenRun = false

    @MainActor func perform() async throws -> some IntentResult & ProvidesDialog {
        try LightsSummary.result(for: await LightsModel.shared.lightsOff())
    }
}

struct FaceLightShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent: LightsOnIntent(), phrases: ["Turn on \(.applicationName)"],
                    shortTitle: "Lights On", systemImageName: "lightbulb.max.fill")
        AppShortcut(intent: LightsOffIntent(), phrases: ["Turn off \(.applicationName)"],
                    shortTitle: "Lights Off", systemImageName: "lightbulb")
    }
}

/// A failure the Shortcut shows, naming each light that failed and why.
struct LightsIntentError: Error, CustomLocalizedStringResourceConvertible {
    let message: String
    var localizedStringResource: LocalizedStringResource { "\(message)" }
}

enum LightsSummary {
    /// "Left 30%, Right 13%, 4110K" when every light confirmed; otherwise throws, naming the failures.
    static func result(for results: [LightResult]) throws -> some IntentResult & ProvidesDialog {
        var levels: [String] = []
        var kelvin: Int?
        var failures: [String] = []
        for result in results {
            switch result {
            case .confirmed(let name, let state):
                levels.append("\(name) \(state.intensity / 10)%")
                kelvin = kelvin ?? state.kelvin
            case .failed(let name, let reason):
                failures.append("\(name): \(reason)")
            }
        }
        guard failures.isEmpty else { throw LightsIntentError(message: failures.joined(separator: "; ")) }
        let summary = (levels + [kelvin.map { "\($0)K" }].compactMap { $0 }).joined(separator: ", ")
        return .result(dialog: "\(summary)")
    }
}
