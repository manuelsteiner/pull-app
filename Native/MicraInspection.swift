#if os(iOS) || os(watchOS)
import CoreBluetooth
import Observation

@MainActor @Observable
final class MicraInspection: NSObject {
    private(set) var message: String?
    private(set) var busy = false
    private(set) var result: (readings: MicraReadings, at: Date)?

    private enum Phase: Equatable {
        case starting, scanning, connecting, discovering, authWrite, authRead
        case queryWrite(MicraReadings.Query), queryRead(MicraReadings.Query)
    }

    private static let stateID = CBUUID(string: "0a0b7847-e12b-09a8-b04b-8e0922a9abab")
    private static let seedID = CBUUID(string: "0c0b7847-e12b-09a8-b04b-8e0922a9abab")
    private static let authID = CBUUID(string: "0d0b7847-e12b-09a8-b04b-8e0922a9abab")

    private var phase = Phase.starting
    private var central: CBCentralManager?
    private var peripheral: CBPeripheral?
    private var candidates: [UUID: (peripheral: CBPeripheral, name: String?)] = [:]
    /// Connecting straight to the Micra last read, without a scan (the hub
    /// keeps its address the same way).
    private var direct = false
    private static let rememberedKey = "MicraInspection.peripheral"

    private static var remembered: UUID? {
        get { UserDefaults.standard.string(forKey: rememberedKey).flatMap(UUID.init(uuidString:)) }
        set { UserDefaults.standard.set(newValue?.uuidString, forKey: rememberedKey) }
    }
    private var servicesPending = 0
    private var pairingMode = false
    private var auth: CBCharacteristic?
    private var state: CBCharacteristic?
    private var expectedName = ""
    private var token: Data?
    private var attempt = 0
    private var readings = MicraReadings()
    private var queries = MicraReadings.Query.allCases
    private var deadline: Task<Void, Never>?
    private var next: Task<Void, Never>?

    func start(expectedName: String, token: Data, tankAlongside observer: ShotStopperObserver? = nil) {
        guard !busy else { return }
        result = nil
        let acquired = if let observer {
            PullBluetoothVisit.acquireTank(self, alongside: observer)
        } else {
            PullBluetoothVisit.acquire(self)
        }
        guard acquired else {
            message = "Another Bluetooth session is active in Pull."
            return
        }
        queries = observer == nil ? MicraReadings.Query.allCases : [.machineMode, .boilers, .tankStatus]
        busy = true
        message = "Checking Bluetooth…"
        self.expectedName = expectedName
        self.token = token
        phase = .starting
        attempt = 0
        readings = MicraReadings()
        pairingMode = false
        central = CBCentralManager(delegate: self, queue: .main)
        deadline = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(12)) } catch { return }
            self?.finish("The Micra did not finish responding. Try again when it is idle and free.")
        }
    }

    func cancel() {
        // Cancelled, not failed: keep the remembered Micra.
        direct = false
        if busy { finish("Inspection cancelled.") }
    }

    private func finish(_ summary: String, keepReadings: Bool = false) {
        if keepReadings, let peripheral { Self.remembered = peripheral.identifier }
        // Anything that went wrong with the remembered Micra (another machine
        // now, a token it refuses): forget it, the next visit scans.
        else if direct { Self.remembered = nil }
        direct = false
        deadline?.cancel()
        deadline = nil
        next?.cancel()
        next = nil
        central?.stopScan()
        if let peripheral {
            peripheral.delegate = nil
            central?.cancelPeripheralConnection(peripheral)
        }
        central?.delegate = nil
        central = nil
        peripheral = nil
        candidates.removeAll()
        token = nil
        auth = nil
        state = nil
        PullBluetoothVisit.release(self)
        if keepReadings { result = (readings, .now) }
        busy = false
        message = summary
    }

    private func after(_ delay: Duration, _ action: @escaping @MainActor (MicraInspection) -> Void) {
        next?.cancel()
        next = Task { [weak self] in
            do { try await Task.sleep(for: delay) } catch { return }
            if let self, busy { action(self) }
        }
    }

    private func scan() {
        guard let central else { return }
        phase = .scanning
        message = "Looking for the configured Micra…"
        central.scanForPeripherals(withServices: nil, options: [CBCentralManagerScanOptionAllowDuplicatesKey: true])
        after(.seconds(2)) { $0.selectCandidate() }
    }

    private func scanInstead() {
        guard direct, phase == .connecting, let central else { return }
        direct = false
        if let peripheral { central.cancelPeripheralConnection(peripheral) }
        peripheral = nil
        Self.remembered = nil
        scan()
    }

    private func selectCandidate() {
        guard phase == .scanning, let central else { return }
        central.stopScan()
        // One Micra nearby, as the hub assumes; with more, the one with this serial.
        let exact = candidates.values.filter { MicraReadings.isExact($0.name, expected: expectedName) }
        guard let peripheral = candidates.count == 1 ? candidates.values.first?.peripheral
                : exact.count == 1 ? exact.first?.peripheral : nil else {
            finish(candidates.isEmpty ? "No Micra found nearby."
                   : "More than one Micra nearby. Check the machine's serial in Pull Web.")
            return
        }
        self.peripheral = peripheral
        candidates.removeAll()
        phase = .connecting
        message = "Connecting to Micra…"
        central.connect(peripheral)
    }

    private func authenticate(_ peripheral: CBPeripheral) {
        guard !pairingMode else {
            finish("Micra is in setup mode. Leave setup before inspecting it.")
            return
        }
        guard let auth, let state, auth.service === state.service,
              auth.properties.contains([.read, .write]), state.properties.contains([.read, .write]),
              let token, token.count <= peripheral.maximumWriteValueLength(for: .withResponse) else {
            finish("The connected device does not offer the expected Micra read service.")
            return
        }
        phase = .authWrite
        peripheral.writeValue(token, for: auth, type: .withResponse)
        self.token = nil
    }

    private func query(_ query: MicraReadings.Query) {
        guard let peripheral, let state else { return }
        phase = .queryWrite(query)
        peripheral.writeValue(query.request, for: state, type: .withResponse)
    }
}

extension MicraInspection: @preconcurrency CBCentralManagerDelegate {
    func centralManagerDidUpdateState(_ central: CBCentralManager) {
        guard self.central === central else { return }
        switch central.state {
        case .poweredOn:
            guard phase == .starting else { return }
            if let id = Self.remembered, let known = central.retrievePeripherals(withIdentifiers: [id]).first {
                direct = true
                peripheral = known
                phase = .connecting
                message = "Connecting to Micra…"
                central.connect(known)
                // Out of range or renamed: scan as usual.
                after(.seconds(3)) { $0.scanInstead() }
            } else {
                scan()
            }
        case .poweredOff: finish("Bluetooth is off.")
        case .unauthorized: finish("Allow Bluetooth access for Pull in Settings.")
        case .unsupported: finish("Bluetooth LE is unavailable on this device.")
        case .unknown: break
        default: finish("Bluetooth is unavailable.")
        }
    }

    func centralManager(_ central: CBCentralManager, didDiscover peripheral: CBPeripheral,
                        advertisementData: [String: Any], rssi RSSI: NSNumber) {
        let name = advertisementData[CBAdvertisementDataLocalNameKey] as? String
        guard self.central === central, phase == .scanning,
              MicraReadings.matches(name, expected: expectedName) else { return }
        candidates[peripheral.identifier] = (peripheral, name)
        // The Micra with this serial, or any Micra when the serial is unusable
        // (as the hub): connect now instead of waiting out the scan.
        if expectedName == MicraReadings.namePrefix || MicraReadings.isExact(name, expected: expectedName) {
            selectCandidate()
        }
    }

    func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
        guard self.central === central, self.peripheral === peripheral, phase == .connecting else { return }
        next?.cancel()
        phase = .discovering
        peripheral.delegate = self
        peripheral.discoverServices(nil)
    }

    func centralManager(_ central: CBCentralManager, didFailToConnect peripheral: CBPeripheral, error: Error?) {
        guard self.central === central, self.peripheral === peripheral else { return }
        if direct { scanInstead(); return }
        finish("Could not connect. The Micra may be connected to another Bluetooth client.")
    }

    func centralManager(_ central: CBCentralManager, didDisconnectPeripheral peripheral: CBPeripheral, error: Error?) {
        guard self.central === central, self.peripheral === peripheral else { return }
        finish("The Micra disconnected before the inspection finished.")
    }
}

extension MicraInspection: @preconcurrency CBPeripheralDelegate {
    func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: Error?) {
        guard self.peripheral === peripheral, phase == .discovering else { return }
        guard error == nil, let services = peripheral.services, !services.isEmpty else {
            finish("Could not discover Micra services.")
            return
        }
        servicesPending = services.count
        for service in services {
            peripheral.discoverCharacteristics([Self.stateID, Self.authID, Self.seedID], for: service)
        }
    }

    func peripheral(_ peripheral: CBPeripheral, didDiscoverCharacteristicsFor service: CBService, error: Error?) {
        guard self.peripheral === peripheral, phase == .discovering else { return }
        if error == nil {
            let characteristics = service.characteristics ?? []
            pairingMode = pairingMode || characteristics.contains { $0.uuid == Self.seedID }
            if let a = characteristics.first(where: { $0.uuid == Self.authID }),
               let s = characteristics.first(where: { $0.uuid == Self.stateID }) {
                guard auth == nil else { finish("The Micra read service is ambiguous."); return }
                auth = a
                state = s
            }
        }
        servicesPending -= 1
        if servicesPending == 0 { authenticate(peripheral) }
    }

    func peripheral(_ peripheral: CBPeripheral, didWriteValueFor characteristic: CBCharacteristic, error: Error?) {
        guard self.peripheral === peripheral else { return }
        let delay: Duration
        switch phase {
        case .authWrite where characteristic === auth:
            guard error == nil else { finish("Micra authentication could not be sent."); return }
            phase = .authRead
            delay = .zero
        case .queryWrite(let query) where characteristic === state:
            guard error == nil else { finish("The Micra did not accept a status query."); return }
            phase = .queryRead(query)
            delay = .milliseconds(150)
        default: return
        }
        after(delay) { $0.peripheral?.readValue(for: characteristic) }
    }

    func peripheral(_ peripheral: CBPeripheral, didUpdateValueFor characteristic: CBCharacteristic, error: Error?) {
        guard self.peripheral === peripheral else { return }
        switch phase {
        case .authRead where characteristic === auth:
            if error == nil, MicraReadings.acceptedAuth(characteristic.value) {
                message = "Reading Micra status…"
                if let first = queries.first { query(first) }
            } else {
                attempt += 1
                if attempt < 10 {
                    after(.milliseconds(50)) { $0.peripheral?.readValue(for: characteristic) }
                } else {
                    finish(error == nil ? "The Micra did not accept its configured token."
                           : "Could not read the Micra authentication result.")
                }
            }
        case .queryRead(let query) where characteristic === state:
            if error == nil, let data = characteristic.value { readings.take(query, data: data) }
            let remaining = queries.drop(while: { $0 != query }).dropFirst()
            if let nextQuery = remaining.first {
                self.query(nextQuery)
            } else if readings.hasValues {
                finish(readings.isPartial ? "Partial local reading." : "Local reading complete.", keepReadings: true)
            } else {
                finish("The Micra returned no usable readings.")
            }
        default: break
        }
    }
}
#endif
