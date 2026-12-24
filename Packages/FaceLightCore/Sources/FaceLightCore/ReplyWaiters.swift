// Copyright 2026 Gavin Carothers
// SPDX-License-Identifier: Apache-2.0

import Foundation

/// Matches incoming Amaran state replies to reads waiting on them.
///
/// The lights send replies to address 0x0001, and a light may reply while another is being read, so
/// a reply counts only if it comes from the expected light, after the read registered, with an
/// Amaran reply opcode and parameters that decode. Anything else is dropped.
///
/// A read calls `expect` before it sends its request and `result` after, so a reply that arrives
/// between the two is kept rather than lost.
@MainActor final class ReplyWaiters {
    struct Ticket: Hashable {
        fileprivate let id = UUID()
    }

    private struct Entry {
        let ticket: Ticket
        let address: UInt16
        var state: FixtureState?
        var continuation: CheckedContinuation<FixtureState?, Never>?
    }

    private var entries: [Entry] = []

    /// Starts accepting a reply from `address`.
    func expect(_ address: UInt16) -> Ticket {
        let ticket = Ticket()
        entries.append(Entry(ticket: ticket, address: address))
        return ticket
    }

    /// The reply for `ticket`, or nil if none came within `timeout`. Ends the ticket either way.
    func result(of ticket: Ticket, timeout: Duration) async -> FixtureState? {
        guard let index = entries.firstIndex(where: { $0.ticket == ticket }) else { return nil }
        if let state = entries[index].state {
            entries.remove(at: index)
            return state
        }
        return await withCheckedContinuation { continuation in
            entries[index].continuation = continuation
            Task { [weak self] in
                try? await Task.sleep(for: timeout)
                self?.finish(ticket, with: nil)
            }
        }
    }

    /// Ends a ticket whose request was never sent.
    func cancel(_ ticket: Ticket) {
        entries.removeAll { $0.ticket == ticket }
    }

    func wait(for address: UInt16, timeout: Duration) async -> FixtureState? {
        await result(of: expect(address), timeout: timeout)
    }

    /// Hands a reply to the oldest open ticket for its source.
    func deliver(source: UInt16, opCode: UInt32, parameters: Data) {
        guard AmaranPayload.replyOpCodes.contains(opCode),
              let state = AmaranPayload.decodeState(parameters),
              let index = entries.firstIndex(where: { $0.address == source && $0.state == nil }) else { return }
        if entries[index].continuation != nil {
            finish(entries[index].ticket, with: state)
        } else {
            entries[index].state = state
        }
    }

    private func finish(_ ticket: Ticket, with state: FixtureState?) {
        guard let index = entries.firstIndex(where: { $0.ticket == ticket }),
              let continuation = entries[index].continuation else { return }
        entries.remove(at: index)
        continuation.resume(returning: state)
    }
}
