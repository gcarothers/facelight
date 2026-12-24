// Copyright 2026 Gavin Carothers
// SPDX-License-Identifier: Apache-2.0

@preconcurrency import CoreBluetooth
import Foundation
@preconcurrency import NordicMesh
import os

/// Talks to the lights through NordicMesh over a GATT mesh proxy.
///
/// It connects on first use and disconnects after `idleTimeout` without use, so nothing runs
/// between calls. CoreBluetooth and NordicMesh both call back on the main queue, which is why the
/// session lives on the main actor.
@MainActor public final class MeshSession: NSObject, LightLink {
    static let idleTimeout: Duration = .seconds(30)
    static let bluetoothTimeout: Duration = .seconds(10)
    static let scanTimeout: Duration = .seconds(5)
    /// Once a proxy is seen, keep scanning this long for a stronger one, then stop early.
    static let scanSettle: Duration = .seconds(1)
    static let openTimeout: Duration = .seconds(15)
    static let filterTimeout: Duration = .seconds(8)
    static let replyTimeout: Duration = .seconds(4)
    /// Amaran firmware addresses every reply to the original provisioner.
    static let amaranReplyAddress: UInt16 = 0x0001
    static let filterAddresses: Set<Address> = [Settings.appAddress, amaranReplyAddress]

    private let manager: MeshNetworkManager
    private let applicationKey: ApplicationKey
    private let waiters = ReplyWaiters()
    private var central: CBCentralManager?
    private var bearer: GattBearer?
    private var bearerOpen = false
    private var filterAcknowledged = false
    private var candidates: [UUID: (peripheral: CBPeripheral, rssi: Int)] = [:]
    private var firstCandidateAt: ContinuousClock.Instant?
    private var connecting: Task<Void, Error>?
    private var idleDisconnect: Task<Void, Never>?

    public init(meshFile: MeshFile) throws {
        manager = MeshNetworkManager(using: MemoryStorage())
        let network = try manager.import(from: MeshConfig.configurationDatabase(
            for: meshFile, appAddress: Settings.appAddress,
            meshUUID: Settings.meshUUID, provisionerUUID: Settings.provisionerUUID))
        guard let key = network.applicationKeys.first else { throw LinkError.connectFailed }
        applicationKey = key
        super.init()
        manager.delegate = self
        manager.proxyFilter.delegate = self
        manager.proxyFilter.initialState = .acceptList(addresses: Self.filterAddresses)
        #if DEBUG
        manager.logger = self
        #endif
    }

    public func send(_ payload: Data, to address: UInt16) async throws {
        try await ensureConnected()
        scheduleIdleDisconnect()
        do {
            try await manager.send(AmaranMessage(payload: payload), to: MeshAddress(address), using: applicationKey)
        } catch {
            disconnect()
            throw LinkError.connectFailed
        }
    }

    public func readState(of address: UInt16) async throws -> FixtureState {
        try await ensureConnected()
        let ticket = waiters.expect(address)
        do {
            try await send(AmaranPayload.readState(), to: address)
        } catch {
            waiters.cancel(ticket)
            throw error
        }
        guard let state = await waiters.result(of: ticket, timeout: Self.replyTimeout) else { throw LinkError.noReply }
        scheduleIdleDisconnect()
        return state
    }

    public func disconnect() {
        idleDisconnect?.cancel()
        idleDisconnect = nil
        let wasConnected = bearer != nil
        bearer?.close()
        bearer = nil
        bearerOpen = false
        filterAcknowledged = false
        manager.transmitter = nil
        if wasConnected { proxyClosed() }
    }

    /// NordicMesh sends the proxy filter only when a beacon arrives while it believes no proxy is
    /// connected, and it does not notice a bearer closing on its own. Without this, every connection
    /// after the first never gets a filter, so no replies arrive (and `connect` times out).
    private func proxyClosed() {
        manager.proxyFilter.proxyDidDisconnect()
    }

    // MARK: - Connecting

    private func ensureConnected() async throws {
        if bearerOpen, filterAcknowledged, bearer != nil { return }
        if let connecting { return try await connecting.value }
        let attempt = Task { try await connect() }
        connecting = attempt
        defer { connecting = nil }
        try await attempt.value
    }

    private func connect() async throws {
        disconnect()
        let central = central ?? CBCentralManager(delegate: self, queue: .main)
        self.central = central
        _ = await waitUntil(Self.bluetoothTimeout) { ![.unknown, .resetting].contains(central.state) }
        switch central.state {
        case .poweredOn: break
        case .unauthorized: throw LinkError.bluetoothDenied
        case .poweredOff: throw LinkError.bluetoothOff
        default: throw LinkError.connectFailed
        }

        candidates = [:]
        firstCandidateAt = nil
        central.scanForPeripherals(withServices: [MeshProxyService.uuid], options: nil)
        _ = await waitUntil(Self.scanTimeout) { [self] in
            firstCandidateAt.map { ContinuousClock.now - $0 >= Self.scanSettle } ?? false
        }
        central.stopScan()
        guard let best = candidates.values.max(by: { $0.rssi < $1.rssi }) else { throw LinkError.noProxyFound }

        let bearer = GattBearer(target: best.peripheral)
        bearer.delegate = self
        bearer.dataDelegate = manager
        self.bearer = bearer
        manager.transmitter = bearer
        filterAcknowledged = false
        bearer.open()
        guard await waitUntil(Self.openTimeout, { [self] in bearerOpen }),
              await waitUntil(Self.filterTimeout, { [self] in filterAcknowledged }) else {
            disconnect()
            throw LinkError.connectFailed
        }
        scheduleIdleDisconnect()
    }

    private func scheduleIdleDisconnect() {
        idleDisconnect?.cancel()
        idleDisconnect = Task { [weak self] in
            try? await Task.sleep(for: Self.idleTimeout)
            guard !Task.isCancelled else { return }
            self?.disconnect()
        }
    }

    /// Polls `condition` every 50 ms until it holds or `timeout` passes; returns its last value.
    private func waitUntil(_ timeout: Duration, _ condition: () -> Bool) async -> Bool {
        let deadline = ContinuousClock.now + timeout
        while ContinuousClock.now < deadline {
            if condition() { return true }
            try? await Task.sleep(for: .milliseconds(50))
        }
        return condition()
    }

    /// Whether a Mesh Proxy advert carries this network's identity or one of its nodes' identity,
    /// public or private. NordicMesh does the parsing and the cryptographic matching.
    fileprivate func isOurNetwork(_ advertisementData: [String: Any]) -> Bool {
        guard let network = manager.meshNetwork else { return false }
        if let identity = advertisementData.networkIdentity, network.matches(networkIdentity: identity) { return true }
        if let identity = advertisementData.nodeIdentity, network.matches(nodeIdentity: identity) { return true }
        return false
    }
}

// MARK: - Delegates (all called on the main queue)

extension MeshSession: @preconcurrency CBCentralManagerDelegate {
    public func centralManagerDidUpdateState(_ central: CBCentralManager) {}

    public func centralManager(_ central: CBCentralManager, didDiscover peripheral: CBPeripheral,
                               advertisementData: [String: Any], rssi RSSI: NSNumber) {
        guard isOurNetwork(advertisementData) else { return }
        candidates[peripheral.identifier] = (peripheral, RSSI.intValue)
        if firstCandidateAt == nil { firstCandidateAt = .now }
    }
}

extension MeshSession: @preconcurrency BearerDelegate {
    public func bearerDidOpen(_ bearer: Bearer) {
        if bearer === self.bearer { bearerOpen = true }
    }

    public func bearer(_ bearer: Bearer, didClose error: Error?) {
        guard bearer === self.bearer else { return }
        bearerOpen = false
        filterAcknowledged = false
        proxyClosed()
    }
}

extension MeshSession: @preconcurrency MeshNetworkDelegate {
    public func meshNetworkManager(_ manager: MeshNetworkManager, didReceiveMessage message: MeshMessage,
                                   sentFrom source: Address, to destination: MeshAddress) {
        waiters.deliver(source: source, opCode: message.opCode, parameters: message.parameters ?? Data())
    }
}

extension MeshSession: @preconcurrency ProxyFilterDelegate {
    public func proxyFilterUpdated(type: ProxyFilerType, addresses: Set<Address>) {}

    /// Only the proxy's acknowledgement of FaceLight's own accept list counts. `proxyDidDisconnect()`
    /// also reports an acknowledgement, of an empty list, which must not count.
    public func proxyFilterUpdateAcknowledged(type: ProxyFilerType, listSize: UInt16) {
        if type == .acceptList, Int(listSize) == Self.filterAddresses.count, bearerOpen { filterAcknowledged = true }
    }

    public func proxyFilterLimitReached(type: ProxyFilerType, maxSize: UInt16) {}
}

#if DEBUG
private let meshLog = Logger(subsystem: "name.carothers.FaceLight", category: "mesh")

extension MeshSession: LoggerDelegate {
    /// Debug builds only. Anything shaped like a 128-bit key is masked before it is logged.
    public nonisolated func log(message: String, ofCategory category: LogCategory, withLevel level: LogLevel) {
        let masked = message.replacingOccurrences(of: "[0-9A-Fa-f]{32}", with: "<128-bit value>",
                                                  options: .regularExpression)
        meshLog.debug("[\(String(describing: category), privacy: .public)] \(masked, privacy: .public)")
    }
}
#endif

/// Amaran lighting messages: application-key encrypted, one-byte opcode 0x26.
struct AmaranMessage: UnacknowledgedMeshMessage {
    let opCode: UInt32 = AmaranPayload.opCode
    let parameters: Data?

    init(payload: Data) { parameters = payload }
    init?(parameters: Data) { self.parameters = parameters }
}
