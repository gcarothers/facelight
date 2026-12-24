// Copyright 2026 Gavin Carothers
// SPDX-License-Identifier: Apache-2.0

import ServiceManagement

/// Open at Login, through the system's login item for this app.
enum LoginItem {
    static var isEnabled: Bool { SMAppService.mainApp.status == .enabled }

    static func setEnabled(_ enabled: Bool) {
        do {
            if enabled { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
        } catch {
            // The toggle re-reads isEnabled afterwards, so a refusal shows as the toggle springing back.
        }
    }
}
