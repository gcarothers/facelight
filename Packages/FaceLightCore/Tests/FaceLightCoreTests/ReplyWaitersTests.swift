// Copyright 2026 Gavin Carothers
// SPDX-License-Identifier: Apache-2.0

import Foundation
import Testing
@testable import FaceLightCore

private let lit = hex("d5010000004061181902")  // CCT 3900K, intensity 100

@MainActor @Test func replyFromWaitedLightResolves() async {
    let waiters = ReplyWaiters()
    let pending = Task { await waiters.wait(for: 3, timeout: .seconds(2)) }
    await Task.yield()
    waiters.deliver(source: 3, opCode: 0x26, parameters: lit)
    #expect(await pending.value?.intensity == 100)
}

@MainActor @Test func replyFromOtherLightIsIgnored() async {
    let waiters = ReplyWaiters()
    let pending = Task { await waiters.wait(for: 3, timeout: .milliseconds(300)) }
    await Task.yield()
    waiters.deliver(source: 8, opCode: 0x26, parameters: lit)
    #expect(await pending.value == nil)
}

@MainActor @Test func undecodableOrWrongOpcodeIsIgnored() async {
    let waiters = ReplyWaiters()
    let pending = Task { await waiters.wait(for: 3, timeout: .milliseconds(300)) }
    await Task.yield()
    waiters.deliver(source: 3, opCode: 0x26, parameters: hex("d6010000004061181902"))  // bad checksum
    waiters.deliver(source: 3, opCode: 0x55, parameters: lit)
    #expect(await pending.value == nil)
}

@MainActor @Test func replyBeforeWaitIsNotUsed() async {
    let waiters = ReplyWaiters()
    waiters.deliver(source: 3, opCode: 0x26, parameters: lit)
    #expect(await waiters.wait(for: 3, timeout: .milliseconds(300)) == nil)
}

@MainActor @Test func opcode27Counts() async {
    let waiters = ReplyWaiters()
    let pending = Task { await waiters.wait(for: 3, timeout: .seconds(2)) }
    await Task.yield()
    waiters.deliver(source: 3, opCode: 0x27, parameters: lit)
    #expect(await pending.value?.kelvin == 3900)
}

@MainActor @Test func oneReplyResolvesOnlyTheOldestWaiter() async {
    let waiters = ReplyWaiters()
    let first = Task { await waiters.wait(for: 3, timeout: .seconds(2)) }
    await Task.yield()
    let second = Task { await waiters.wait(for: 3, timeout: .milliseconds(300)) }
    await Task.yield()
    waiters.deliver(source: 3, opCode: 0x26, parameters: lit)
    #expect(await first.value != nil)
    #expect(await second.value == nil)
}

@Test func linkErrorsHaveReasons() {
    #expect(LinkError.bluetoothOff.reason == "Bluetooth is off")
    #expect(LinkError.bluetoothDenied.reason == "Bluetooth permission denied")
    #expect(LinkError.noProxyFound.reason == "no light found nearby")
    #expect(LinkError.connectFailed.reason == "could not connect")
    #expect(LinkError.noReply.reason == "did not respond")
}

@MainActor @Test func replyBetweenExpectAndResultCounts() async {
    // A read registers before it sends, so a reply that lands before the read starts waiting still counts.
    let waiters = ReplyWaiters()
    let ticket = waiters.expect(3)
    waiters.deliver(source: 3, opCode: 0x26, parameters: lit)
    #expect(await waiters.result(of: ticket, timeout: .milliseconds(300))?.intensity == 100)
}

/// A read whose request never went out cancels its ticket, so the light's next reply goes to the
/// next read instead of to a ticket nobody is waiting on.
@MainActor @Test func cancelledTicketDoesNotTakeTheNextReply() async {
    let waiters = ReplyWaiters()
    waiters.cancel(waiters.expect(3))
    let ticket = waiters.expect(3)
    waiters.deliver(source: 3, opCode: 0x26, parameters: lit)
    #expect(await waiters.result(of: ticket, timeout: .milliseconds(50)) == AmaranPayload.decodeState(lit))
}
