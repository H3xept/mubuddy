import CoreBluetooth
import Foundation

/// The CoreBluetooth transport: attaches to the connection that iOS holds for the board's
/// HID service, and uses the command service on it. Every CoreBluetooth object stays on a
/// private serial queue; only `Data`, `UUID` and value types leave it.
public final class BoardLink: NSObject, BoardTransport, CBCentralManagerDelegate, CBPeripheralDelegate,
    @unchecked Sendable
{
    /// The query that found the board.
    public enum Query: Sendable {
        /// `retrieveConnectedPeripherals` with the command service UUID.
        case commandService
        /// `retrieveConnectedPeripherals` with Device Information (0x180A), by name.
        case deviceInformation
        /// `retrievePeripherals(withIdentifiers:)` with the stored identifier: a pending connect.
        case storedIdentifier
    }

    static let boardName = "HIDPhone Board"
    static let searchRetry = DispatchTimeInterval.seconds(2)

    public let events: AsyncStream<LinkEvent>
    private let sink: AsyncStream<LinkEvent>.Continuation
    private let onAttach: @Sendable (UUID, Query) -> Void
    private let queue = DispatchQueue(label: "BoardLink")

    private let serviceUUID = CBUUID(string: "B91C0001-1CA7-49CB-B10F-76D99E92D7D7")
    private let cmdUUID = CBUUID(string: "B91C0002-1CA7-49CB-B10F-76D99E92D7D7")
    private let replyUUID = CBUUID(string: "B91C0003-1CA7-49CB-B10F-76D99E92D7D7")
    private let statusUUID = CBUUID(string: "B91C0004-1CA7-49CB-B10F-76D99E92D7D7")
    private let deviceInfoUUID = CBUUID(string: "180A")

    // Only on `queue`.
    private var manager: CBCentralManager?
    private var storedIdentifier: UUID?
    private var peripheral: CBPeripheral?
    private var cmd: CBCharacteristic?
    private var notifying: Set<CBUUID> = []
    private var rediscovered = false
    private var pendingWrites = 0
    private var ready = false
    private var searchScheduled = false

    /// - Parameters:
    ///   - storedIdentifier: the board's identifier from an earlier attach, if the host kept one.
    ///   - onAttach: called with the identifier to store and the query that found it.
    public init(storedIdentifier: UUID?, onAttach: @escaping @Sendable (UUID, Query) -> Void = { _, _ in }) {
        (events, sink) = AsyncStream.makeStream()
        self.storedIdentifier = storedIdentifier
        self.onAttach = onAttach
        super.init()
        queue.async { [self] in
            manager = CBCentralManager(delegate: self, queue: queue)
        }
    }

    deinit {
        sink.finish()
    }

    /// Writes with response: a long write would use a prepared write, which the board refuses.
    /// A write while the link is down is dropped; the state event already failed it.
    public func write(_ chunk: Data) {
        queue.async { [self] in
            guard ready, let peripheral, let cmd else { return }
            pendingWrites += 1
            peripheral.writeValue(chunk, for: cmd, type: .withResponse)
        }
    }

    // MARK: - Attach

    private func attach() {
        guard let manager, manager.state == .poweredOn else { return }
        let named = { (p: CBPeripheral) in p.name == Self.boardName }
        let found: (CBPeripheral, Query)? =
            manager.retrieveConnectedPeripherals(withServices: [serviceUUID]).first.map { ($0, .commandService) }
            ?? manager.retrieveConnectedPeripherals(withServices: [deviceInfoUUID]).first(where: named)
                .map { ($0, .deviceInformation) }
            ?? storedIdentifier.flatMap { manager.retrievePeripherals(withIdentifiers: [$0]).first }
                .map { ($0, .storedIdentifier) }
        guard let (board, query) = found else {
            emit(.searching)
            // Without a stored identifier nothing completes later: ask again.
            if !searchScheduled {
                searchScheduled = true
                queue.asyncAfter(deadline: .now() + Self.searchRetry) { [weak self] in
                    self?.searchScheduled = false
                    self?.attach()
                }
            }
            return
        }
        // Held strongly: a released peripheral cancels its pending connect.
        peripheral = board
        board.delegate = self
        storedIdentifier = board.identifier
        onAttach(board.identifier, query)
        emit(.connecting)
        manager.connect(board)
    }

    /// Every state but ready: forget the connection's objects and fail the pending writes.
    private func emit(_ state: LinkState) {
        if !state.isReady {
            cmd = nil
            notifying = []
            pendingWrites = 0
            ready = false
        }
        sink.yield(.state(state))
    }

    private func discover(_ peripheral: CBPeripheral) {
        emit(.connecting)
        peripheral.discoverServices([serviceUUID])
    }

    /// A missing service or characteristic: discover once more, then give up.
    private func missing(_ peripheral: CBPeripheral) {
        if rediscovered {
            emit(.unavailable(.gattOutOfDate))
        } else {
            rediscovered = true
            discover(peripheral)
        }
    }

    // MARK: - CBCentralManagerDelegate

    public func centralManagerDidUpdateState(_ central: CBCentralManager) {
        switch central.state {
        case .poweredOn:
            attach()
            return
        case .poweredOff: emit(.poweredOff)
        case .unauthorized: emit(.unauthorized)
        case .unsupported: emit(.unsupported)
        case .resetting: emit(.resetting)
        default: emit(.connecting)
        }
        // The peripheral object is invalid now; the next attach retrieves it again.
        peripheral = nil
    }

    public func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
        rediscovered = false
        discover(peripheral)
    }

    public func centralManager(_ central: CBCentralManager, didFailToConnect peripheral: CBPeripheral, error: (any Error)?) {
        emit(.connecting)
        queue.asyncAfter(deadline: .now() + Self.searchRetry) { [weak self] in self?.attach() }
    }

    public func centralManager(
        _ central: CBCentralManager, didDisconnectPeripheral peripheral: CBPeripheral, error: (any Error)?
    ) {
        emit(.connecting)
        attach()
    }

    // MARK: - CBPeripheralDelegate

    public func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: (any Error)?) {
        guard let service = peripheral.services?.first(where: { $0.uuid == serviceUUID }) else {
            return missing(peripheral)
        }
        peripheral.discoverCharacteristics([cmdUUID, replyUUID, statusUUID], for: service)
    }

    public func peripheral(
        _ peripheral: CBPeripheral, didDiscoverCharacteristicsFor service: CBService, error: (any Error)?
    ) {
        let characteristics = service.characteristics ?? []
        let find = { (uuid: CBUUID) in characteristics.first { $0.uuid == uuid } }
        guard let cmd = find(cmdUUID), let reply = find(replyUUID), let status = find(statusUUID) else {
            return missing(peripheral)
        }
        self.cmd = cmd
        peripheral.setNotifyValue(true, for: reply)
        peripheral.setNotifyValue(true, for: status)
    }

    public func peripheral(_ peripheral: CBPeripheral, didModifyServices invalidatedServices: [CBService]) {
        guard invalidatedServices.contains(where: { $0.uuid == serviceUUID }) else { return }
        rediscovered = true
        discover(peripheral)
    }

    public func peripheral(
        _ peripheral: CBPeripheral, didUpdateNotificationStateFor characteristic: CBCharacteristic, error: (any Error)?
    ) {
        if let error {
            return emit(.unavailable(.subscribeRefused(attCode: (error as? CBATTError)?.code.rawValue)))
        }
        guard characteristic.isNotifying, cmd != nil else { return }
        notifying.insert(characteristic.uuid)
        guard !ready, notifying.isSuperset(of: [replyUUID, statusUUID]) else { return }
        ready = true
        // For this connection: the value for .withResponse is 512 and means prepared writes.
        sink.yield(.state(.ready(writeLength: peripheral.maximumWriteValueLength(for: .withoutResponse))))
    }

    public func peripheral(_ peripheral: CBPeripheral, didWriteValueFor characteristic: CBCharacteristic, error: (any Error)?) {
        // A result from a connection that went down: its state event failed it already.
        guard pendingWrites > 0 else { return }
        pendingWrites -= 1
        if let error {
            // A CoreBluetooth error on a link that is going down: the state event follows.
            if !(error is CBATTError), peripheral.state != .connected { return }
            sink.yield(.writeFailed(attCode: (error as? CBATTError)?.code.rawValue))
        } else {
            sink.yield(.writeAcknowledged)
        }
    }

    public func peripheral(_ peripheral: CBPeripheral, didUpdateValueFor characteristic: CBCharacteristic, error: (any Error)?) {
        guard error == nil, let value = characteristic.value else { return }
        if characteristic.uuid == replyUUID {
            sink.yield(.reply(value))
        } else if characteristic.uuid == statusUUID {
            sink.yield(.status(value))
        }
    }
}
