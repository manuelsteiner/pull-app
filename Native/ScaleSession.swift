import CoreBluetooth
import Observation
#if os(watchOS)
import OSLog
#endif

/// Brew mode's direct link to the scale (the machine and its ShotStopper
/// are off while brewing, so the scale is free). One driver and one
/// connection at a time; it takes the single radio slot
/// (`PullBluetoothVisit`) like the ShotStopper and the Micra visits do.
@MainActor
@Observable
final class ScaleSession: NSObject {
    enum State: Equatable {
        case idle, scanning, connecting, connected
        case failed(String)
    }

    private(set) var state = State.idle
    /// "Themis Mini".
    private(set) var model: String?
    private(set) var battery: Int?
    /// The last net weight, g, and when it came.
    private(set) var grams: Double?
    private(set) var readAt: Date?
    private(set) var timer = ScaleTimerWatch()
    /// When this connection came up: the scale's timer is only followed
    /// after a moment, so one already running isn't taken for a start.
    private(set) var connectedSince: Date?

    /// Each reading, as it arrives.
    var onReading: ((ScaleReading, Date) -> Void)?
    /// The scale's own timer started or stopped (its button, or our command).
    var onTimer: ((ScaleTimerWatch.Change, Date) -> Void)?

    var connected: Bool { state == .connected }
    /// A weight newer than two seconds.
    func fresh(at date: Date = .now) -> Bool {
        connected && (readAt.map { date.timeIntervalSince($0) < 2 } ?? false)
    }

    private var central: CBCentralManager?
    private var peripheral: CBPeripheral?
    private var driver: (any ScaleDriver)?
    private var writeCharacteristic: CBCharacteristic?
    private var candidates: [UUID: (peripheral: CBPeripheral, driver: any ScaleDriver, rssi: Int)] = [:]
    private var scanWindow: Task<Void, Never>?
    private var windowOver = false
    private var deadline: Task<Void, Never>?
    private static let rememberedKey = "brewScaleIdentifier"

    #if os(watchOS)
    private let log = Logger(subsystem: "app.pull.native", category: "WatchScale")
    #endif

    /// Looks for a scale and connects. The remembered one (the last used)
    /// wins when it is nearby; else the strongest of those found.
    func connect() {
        switch state {
        case .scanning, .connecting, .connected: return
        default: break
        }
        guard PullBluetoothVisit.acquire(self) else {
            state = .failed("Another Bluetooth session is active in Pull.")
            return
        }
        state = .scanning
        windowOver = false
        candidates.removeAll()
        central = CBCentralManager(delegate: self, queue: .main)
        setDeadline(.seconds(12), message: "No scale found")
    }

    func disconnect(_ message: String? = nil) {
        scanWindow?.cancel()
        scanWindow = nil
        deadline?.cancel()
        deadline = nil
        candidates.removeAll()
        if let peripheral {
            peripheral.delegate = nil
            central?.cancelPeripheralConnection(peripheral)
        }
        central?.stopScan()
        central?.delegate = nil
        central = nil
        peripheral = nil
        writeCharacteristic = nil
        driver = nil
        grams = nil
        readAt = nil
        timer = ScaleTimerWatch()
        connectedSince = nil
        PullBluetoothVisit.release(self)
        state = message.map(State.failed) ?? .idle
    }

    @discardableResult
    func send(_ command: ScaleCommand) -> Bool {
        guard state == .connected, let peripheral, let writeCharacteristic,
              let packet = driver?.packet(command) else { return false }
        let type: CBCharacteristicWriteType = writeCharacteristic.properties.contains(.writeWithoutResponse)
            ? .withoutResponse : .withResponse
        peripheral.writeValue(packet, for: writeCharacteristic, type: type)
        return true
    }

    var intervalDs: Int { driver?.intervalDs ?? 1 }

    private func setDeadline(_ delay: Duration, message: String) {
        deadline?.cancel()
        deadline = Task { [weak self] in
            do { try await Task.sleep(for: delay) } catch { return }
            self?.disconnect(message)
        }
    }

    private func pick() {
        guard let central, peripheral == nil, !candidates.isEmpty else { return }
        let remembered = UserDefaults.standard.string(forKey: Self.rememberedKey).flatMap(UUID.init(uuidString:))
        let choice = remembered.flatMap { candidates[$0] } ?? candidates.values.max { $0.rssi < $1.rssi }
        guard let choice else { return }
        central.stopScan()
        candidates.removeAll()
        peripheral = choice.peripheral
        driver = choice.driver
        model = choice.driver.model(name: choice.peripheral.name)
        state = .connecting
        central.connect(choice.peripheral)
        setDeadline(.seconds(10), message: "Could not connect to the scale")
    }

    private static func uuids(_ short: UInt16) -> [CBUUID] {
        let hex = String(format: "%04X", short)
        return [CBUUID(string: hex), CBUUID(string: "0000\(hex)-0000-1000-8000-00805F9B34FB")]
    }

    private static func matches(_ uuid: CBUUID, _ short: UInt16) -> Bool {
        uuids(short).contains(uuid)
    }
}

extension ScaleSession: @preconcurrency CBCentralManagerDelegate {
    func centralManagerDidUpdateState(_ central: CBCentralManager) {
        guard self.central === central else { return }
        switch central.state {
        case .poweredOn:
            guard peripheral == nil, !central.isScanning else { return }
            central.scanForPeripherals(withServices: nil)
            scanWindow = Task { [weak self] in
                // Give the remembered scale a moment to answer before the first found wins.
                do { try await Task.sleep(for: .seconds(1.5)) } catch { return }
                self?.windowOver = true
                self?.pick()
            }
        case .poweredOff: disconnect("Bluetooth is off")
        case .unauthorized: disconnect("Allow Bluetooth for Pull in Settings")
        case .unsupported: disconnect("Bluetooth LE is unavailable")
        case .resetting, .unknown: break
        @unknown default: disconnect("Bluetooth is unavailable")
        }
    }

    func centralManager(_ central: CBCentralManager, didDiscover peripheral: CBPeripheral,
                        advertisementData: [String: Any], rssi RSSI: NSNumber) {
        guard self.central === central, self.peripheral == nil else { return }
        let name = advertisementData[CBAdvertisementDataLocalNameKey] as? String ?? peripheral.name
        guard let driver = ScaleDrivers.driver(for: name) else { return }
        candidates[peripheral.identifier] = (peripheral, driver, RSSI.intValue)
        // After the first window, any scale found is taken at once.
        if windowOver { pick() }
    }

    func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
        guard self.central === central, self.peripheral === peripheral, let driver else { return }
        peripheral.delegate = self
        peripheral.discoverServices(Self.uuids(driver.service))
    }

    func centralManager(_ central: CBCentralManager, didFailToConnect peripheral: CBPeripheral, error: Error?) {
        guard self.central === central, self.peripheral === peripheral else { return }
        disconnect("Could not connect to the scale")
    }

    func centralManager(_ central: CBCentralManager, didDisconnectPeripheral peripheral: CBPeripheral, error: Error?) {
        guard self.central === central, self.peripheral === peripheral else { return }
        #if os(watchOS)
        log.notice("Scale disconnected: \(error?.localizedDescription ?? "no error", privacy: .public)")
        #endif
        disconnect("Scale disconnected")
    }
}

extension ScaleSession: @preconcurrency CBPeripheralDelegate {
    func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: Error?) {
        guard self.peripheral === peripheral, let driver else { return }
        guard error == nil, let service = peripheral.services?.first(where: { Self.matches($0.uuid, driver.service) }) else {
            disconnect("The scale's service was not found")
            return
        }
        // Ask for every characteristic: the foreign ones tell a ShotStopper apart.
        peripheral.discoverCharacteristics(nil, for: service)
    }

    func peripheral(_ peripheral: CBPeripheral, didDiscoverCharacteristicsFor service: CBService, error: Error?) {
        guard self.peripheral === peripheral, let driver else { return }
        let characteristics = service.characteristics ?? []
        guard error == nil else {
            disconnect("Could not read the scale")
            return
        }
        if characteristics.contains(where: { c in driver.foreign.contains { Self.matches(c.uuid, $0) } }) {
            // A ShotStopper (or another device) on the same service: not ours.
            disconnect("That was not a scale")
            return
        }
        guard let notify = characteristics.first(where: { Self.matches($0.uuid, driver.notify) }),
              let write = characteristics.first(where: { Self.matches($0.uuid, driver.write) }),
              notify.properties.contains(.notify),
              !write.properties.isDisjoint(with: [.write, .writeWithoutResponse]) else {
            disconnect("This scale is not supported")
            return
        }
        writeCharacteristic = write
        peripheral.setNotifyValue(true, for: notify)
    }

    func peripheral(_ peripheral: CBPeripheral, didUpdateNotificationStateFor characteristic: CBCharacteristic, error: Error?) {
        guard self.peripheral === peripheral else { return }
        guard error == nil, characteristic.isNotifying else {
            disconnect("Could not subscribe to the scale")
            return
        }
        deadline?.cancel()
        deadline = nil
        state = .connected
        connectedSince = .now
        UserDefaults.standard.set(peripheral.identifier.uuidString, forKey: Self.rememberedKey)
        #if os(watchOS)
        log.notice("Scale connected: \(self.model ?? "scale", privacy: .public)")
        #endif
    }

    func peripheral(_ peripheral: CBPeripheral, didUpdateValueFor characteristic: CBCharacteristic, error: Error?) {
        guard self.peripheral === peripheral, error == nil, let driver, let data = characteristic.value,
              Self.matches(characteristic.uuid, driver.notify), let reading = driver.parse(data) else { return }
        let now = Date.now
        grams = reading.grams
        readAt = now
        if let level = reading.battery { battery = level }
        onReading?(reading, now)
        if let change = timer.feed(reading.timerMs, at: now) { onTimer?(change, now) }
    }
}
