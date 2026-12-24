// Copyright 2026 Gavin Carothers
// SPDX-License-Identifier: Apache-2.0

import FaceLightCore
import SwiftUI

struct MenuView: View {
    @Bindable var model: LightsModel
    @State private var openAtLogin = LoginItem.isEnabled

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let notice = model.notice {
                Text(notice).font(.callout).foregroundStyle(.orange)
            }
            lightControls
                .disabled(model.busy || !model.controlsEnabled)
            Divider()
            Toggle("Open at Login", isOn: $openAtLogin)
                .onChange(of: openAtLogin) { _, on in
                    LoginItem.setEnabled(on)
                    openAtLogin = LoginItem.isEnabled
                }
            Button("Quit") { NSApplication.shared.terminate(nil) }
        }
        .buttonStyle(.borderless)
        .padding(14)
        .frame(width: 320)
        .task { await model.refresh() }
    }

    /// The sliders and Lights On/Off, disabled while a command runs or when the lights can't be
    /// reached at all. Open at Login and Quit stay usable.
    private var lightControls: some View {
        VStack(alignment: .leading, spacing: 10) {
            ForEach($model.rows) { $row in
                VStack(alignment: .leading, spacing: 2) {
                    sliderRow(label: row.name, value: $row.percent, range: 0...100,
                              readout: "\(Int(row.percent))%", busy: model.busy,
                              disabled: row.failure != nil) { value, editing in
                        await model.brightnessChanged(row.name, percent: value, editing: editing)
                    }
                    if let failure = row.failure {
                        Text("\(row.name)  not reached: \(failure)").font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
            sliderRow(label: "Color temp", value: $model.kelvin,
                      range: Double(Settings.kelvinRange.lowerBound)...Double(Settings.kelvinRange.upperBound),
                      readout: "\(Int(model.kelvin))K", busy: model.busy,
                      disabled: model.rows.allSatisfy { $0.failure != nil }) { value, editing in
                await model.kelvinChanged(value, editing: editing)
            }
            Divider()
            Button("Lights On") { Task { _ = await model.lightsOnHere() } }
            Button("Lights Off") { Task { _ = await model.lightsOff() } }
        }
    }

    /// A labeled slider that reports each move while dragging (`editing: true`) and the release.
    /// No `step:`: on macOS a stepped slider draws a tick mark for every step. Values are rounded in
    /// `Commands` instead.
    private func sliderRow(label: String, value: Binding<Double>, range: ClosedRange<Double>,
                           readout: String, busy: Bool, disabled: Bool,
                           changed: @escaping @MainActor (Double, Bool) async -> Void) -> some View {
        HStack {
            Text(label).frame(width: 78, alignment: .leading)
            Slider(value: Binding(
                get: { value.wrappedValue },
                set: { newValue in
                    value.wrappedValue = newValue
                    Task { await changed(newValue, true) }
                }
            ), in: range) { editing in
                if !editing { Task { await changed(value.wrappedValue, false) } }
            }
            .disabled(disabled)
            Group {
                if busy {
                    ProgressView().controlSize(.small)
                } else {
                    Text(readout).monospacedDigit()
                }
            }
            .frame(width: 64, alignment: .trailing)
        }
    }
}
