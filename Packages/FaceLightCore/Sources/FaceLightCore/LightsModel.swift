// Copyright 2026 Gavin Carothers
// SPDX-License-Identifier: Apache-2.0

import Foundation
import Observation

/// What the menu shows and does: the lights' state as last read back, and the commands. The menu
/// and the Shortcuts actions share one instance.
@MainActor @Observable public final class LightsModel {
    public struct LightRow: Identifiable {
        public let name: String
        public var percent: Double
        public var failure: String?
        public var id: String { name }
    }

    public var rows = [LightRow(name: Settings.keyLightName, percent: 0), LightRow(name: Settings.fillLightName, percent: 0)]
    public var kelvin = Double(Settings.nightLevels.kelvin)
    public private(set) var busy = false
    public private(set) var notice: String?
    public private(set) var hasWarning = false
    public private(set) var controlsEnabled = false
    public var anyLit: Bool { rows.contains { $0.failure == nil && $0.percent > 0 } }

    private var key: MeshFile.Light?
    private var fill: MeshFile.Light?
    private var controller: LightController?
    /// Counts slider changes per light, so a read-back that finishes after a newer change does not
    /// move the slider back to the older value.
    private var edits: [String: Int] = [:]
    private var lastKelvin: [UInt16: Int] = [:]

    public init(controller: LightController, key: MeshFile.Light, fill: MeshFile.Light) {
        self.controller = controller
        self.key = key
        self.fill = fill
        controlsEnabled = true
    }

    /// The lights can't be reached at all, for example because mesh.json is unreadable: the menu
    /// shows `problem` and every command fails with it.
    public init(setupProblem problem: String) {
        notice = problem
    }

    /// Reads both lights so the menu shows their real state. Called when the menu opens.
    public func refresh() async {
        guard let controller, let key, let fill, !busy else { return }
        busy = true
        defer { busy = false }
        update(await controller.read([key, fill]))
    }

    /// Levels for the time of day at `location`; the night levels, with a notice, without one.
    public func lightsOn(location: Coordinate?, at date: Date = .now) async -> [LightResult] {
        let (levels, usedNightFallback) = CallLevels.levels(at: date, location: location)
        let results = await run { key, fill in Commands.onTargets(levels, key: key, fill: fill) }
        if controlsEnabled { notice = usedNightFallback ? "No location; using night levels" : nil }
        return results
    }

    public func lightsOff() async -> [LightResult] {
        await run { [lastKelvin] key, fill in Commands.offTargets(key: key, fill: fill, lastKelvin: lastKelvin) }
    }

    /// A brightness slider moved. While dragging, only the newest value is sent, unconfirmed; the
    /// release is confirmed by a read-back.
    public func brightnessChanged(_ name: String, percent: Double, editing: Bool) async {
        guard let light = [key, fill].compactMap({ $0 }).first(where: { $0.name == name }) else { return }
        await manual([LightTarget(name: light.name, address: light.address,
                                  kelvin: Commands.manualKelvin(kelvin), intensity: Commands.intensity(percent: percent))],
                     editing: editing)
    }

    /// The color temperature slider moved. Both lights always get the same color temperature.
    public func kelvinChanged(_ kelvin: Double, editing: Bool) async {
        let targets = zip([key, fill], rows).compactMap { light, row in
            light.map { LightTarget(name: $0.name, address: $0.address, kelvin: Commands.manualKelvin(kelvin),
                                    intensity: Commands.intensity(percent: row.percent)) }
        }
        await manual(targets, editing: editing)
    }

    private func manual(_ targets: [LightTarget], editing: Bool) async {
        guard let controller, !targets.isEmpty else { return }
        for target in targets { edits[target.name, default: 0] += 1 }
        if editing {
            controller.drag(targets)
        } else {
            let editsAtRelease = edits
            let results = await controller.apply(targets)
            update(results.filter { edits[$0.name] == editsAtRelease[$0.name] })
        }
    }

    private func run(_ makeTargets: (MeshFile.Light, MeshFile.Light) -> [LightTarget]) async -> [LightResult] {
        guard let controller, let key, let fill else {
            let reason = notice ?? "not set up"
            return [Settings.keyLightName, Settings.fillLightName].map { .failed(name: $0, reason: reason) }
        }
        busy = true
        defer { busy = false }
        let results = await controller.apply(makeTargets(key, fill))
        update(results)
        return results
    }

    private func update(_ results: [LightResult]) {
        for result in results {
            switch result {
            case .confirmed(let name, let state):
                guard let index = rows.firstIndex(where: { $0.name == name }) else { continue }
                rows[index].percent = Double(state.intensity) / 10
                rows[index].failure = nil
                if let stateKelvin = state.kelvin, let address = [key, fill].compactMap({ $0 }).first(where: { $0.name == name })?.address {
                    lastKelvin[address] = stateKelvin
                    // The slider shows the key light's color temperature when the two differ.
                    if name == Settings.keyLightName || lastKelvin[key?.address ?? 0] == nil { kelvin = Double(stateKelvin) }
                }
            case .failed(let name, let reason):
                guard let index = rows.firstIndex(where: { $0.name == name }) else { continue }
                rows[index].failure = reason
            }
        }
        hasWarning = rows.contains { $0.failure != nil }
    }
}
