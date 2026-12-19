import Foundation
import JavaScriptCore
import CoreBluetooth

final class Core {
    let js = JSContext()!
    init() {
        for resource in ["core","live"] {
            let url = Bundle.main.url(forResource:resource,withExtension:"js")!
            js.evaluateScript(try! String(contentsOf:url,encoding:.utf8))
        }
    }
    func recording(_ name: String) -> [Int16]? {
        if name == "off" {return [0]}
        guard let url=Bundle.main.url(forResource:name,withExtension:"pcm",subdirectory:"Sounds"),
              let data=try? Data(contentsOf:url), !data.isEmpty, data.count % 2 == 0 else {return nil}
        var samples=[Int16](repeating:0,count:data.count/2)
        _ = samples.withUnsafeMutableBytes {data.copyBytes(to:$0)}
        return samples
    }
    func call(_ name: String, _ args: [Any]) -> JSValue? {
        js.exception = nil
        let value = js.objectForKeyedSubscript(name)?.call(withArguments: args)
        return js.exception == nil ? value : nil
    }
}

final class Strap: NSObject, CBCentralManagerDelegate, CBPeripheralDelegate {
    private var central: CBCentralManager!
    private var device: CBPeripheral?
    var motion: MotionChannel?
    var modelDetected: (Bool, UUID) -> Void = { _, _ in }
    private var selected: UUID?
    private var h10 = false

    func close() {
        scanning = false
        selected = nil
        motion?.reset(device)
        central?.stopScan()
        if let device { central.cancelPeripheralConnection(device) }
        device = nil
    }

    private var scanning = false
    private let service = CBUUID(string: "180D")
    private let measurement = CBUUID(string: "2A37")
    var status: (String) -> Void = { _ in }
    var receive: (Data) -> Void = { _ in }
    var signalLost: () -> Void = {}
    var isConnectingOrConnected: Bool {device?.state == .connecting || device?.state == .connected}
    func connect() {
        scanning = true
        if central == nil { central = CBCentralManager(delegate: self, queue: .main) }
        else { centralManagerDidUpdateState(central) }
    }
    func centralManagerDidUpdateState(_ central: CBCentralManager) {
        guard central.state == .poweredOn else {
            if motion != nil { device = nil; motion?.reset() }
            signalLost()
            status("Bluetooth unavailable")
            return
        }
        if scanning && device == nil {
            status("Looking for a worn Polar H9 or H10…")
            central.scanForPeripherals(withServices: [service])
        }
    }
    func centralManager(_ central: CBCentralManager, didDiscover peripheral: CBPeripheral,
                        advertisementData: [String: Any], rssi RSSI: NSNumber) {
        let name = advertisementData[CBAdvertisementDataLocalNameKey] as? String ?? peripheral.name ?? ""
        guard scanning, device == nil, selected == nil || selected == peripheral.identifier, (name.hasPrefix("Polar H10") || name.hasPrefix("Polar H9")) else { return }
        if motion != nil {
            selected = peripheral.identifier
            h10 = name.hasPrefix("Polar H10")
            modelDetected(h10, peripheral.identifier)
            motion?.status(h10 ? "Checking motion support" : "H9 · RR only")
        }
        central.stopScan()
        device = peripheral
        peripheral.delegate = self
        status(motion != nil ? "Connecting to strap…" : "Connecting to \(name)…")
        central.connect(peripheral)
    }
    func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
        guard peripheral === device else { return }
        peripheral.discoverServices(motion != nil && h10 ? [service, MotionChannel.service] : [service])
    }
    func centralManager(_ central: CBCentralManager, didFailToConnect peripheral: CBPeripheral, error: Error?) {
        guard peripheral === device else { return }
        device = nil
        if motion != nil && scanning { centralManagerDidUpdateState(central); return }
        status("Connection failed. Tap Connect to retry.")
    }
    func centralManager(_ central: CBCentralManager, didDisconnectPeripheral peripheral: CBPeripheral, error: Error?) {
        guard peripheral === device else { return }
        motion?.reset()
        device = nil
        signalLost()
        status("Strap disconnected")
        if scanning && central.state == .poweredOn {
            if motion != nil {
                device = peripheral
                status("Reconnecting to strap…")
                central.connect(peripheral)
            } else {
                central.scanForPeripherals(withServices: [service])
            }
        }
    }
    func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: Error?) {
        guard peripheral === device else { return }
        if motion != nil && h10 {
            if let pmd = peripheral.services?.first(where: { $0.uuid == MotionChannel.service }) {
                peripheral.discoverCharacteristics([MotionChannel.control, MotionChannel.data], for: pmd)
            } else { motion?.status("Motion unavailable · RR only") }
        }
        guard let hr = peripheral.services?.first(where: { $0.uuid == service }) else {status("Heart rate service unavailable"); return}
        peripheral.discoverCharacteristics([measurement], for: hr)
    }
    func peripheral(_ peripheral: CBPeripheral, didDiscoverCharacteristicsFor service: CBService, error: Error?) {
        guard peripheral === device else { return }
        if service.uuid == MotionChannel.service { motion?.discover(peripheral, service: service); return }
        guard let c = service.characteristics?.first(where: { $0.uuid == measurement }) else {status("Missing heart rate measurement"); return}
        peripheral.setNotifyValue(true, for: c)
    }
    func peripheral(_ peripheral: CBPeripheral, didUpdateNotificationStateFor characteristic: CBCharacteristic, error: Error?) {
        guard peripheral === device else { return }
        if characteristic.uuid != measurement { motion?.subscribed(peripheral, characteristic); return }
        if !characteristic.isNotifying {signalLost()}
        status(characteristic.isNotifying ? "Strap connected · waiting for beats" : "Could not subscribe to the strap")
    }
    func peripheral(_ peripheral: CBPeripheral, didWriteValueFor characteristic: CBCharacteristic, error: Error?) {
        if peripheral === device && error != nil { motion?.status("Motion request failed") }
    }
    func peripheral(_ peripheral: CBPeripheral, didUpdateValueFor characteristic: CBCharacteristic, error: Error?) {
        guard peripheral === device else { return }
        if characteristic.uuid != measurement {
            if error == nil { motion?.update(characteristic) }
            else { motion?.status("Motion interrupted") }
            return
        }
        if error == nil, characteristic.uuid == measurement, let data = characteristic.value { receive(data) }
    }
}

// The same absolute sample boundaries drive the renderer and the practice clock.
// Matching at sample precision avoids a spurious extra breath for fractional rates.
struct PracticeTiming {
    static let hz = 12000.0
    let cycle: Double
    let frames: Int
    let finalStart: Double
    let lastPhase: Double
    var seconds: Double { Double(frames) / Self.hz }

    init(pattern: [Double], minutes: Int) {
        let period = pattern.reduce(0,+)
        let target = minutes * 60 * Int(Self.hz)
        let periodFrames = period * Self.hz
        let whole = Int(Double(target) / periodFrames)
        let cycles = Int((Double(whole) * periodFrames).rounded()) >= target ? whole : whole + 1
        cycle = period
        frames = Int((Double(cycles) * periodFrames).rounded())
        finalStart = (Double(cycles - 1) * periodFrames).rounded() / Self.hz
        lastPhase = pattern.last(where: { $0 > 0 }) ?? period
    }

    func progress(at elapsed: Double) -> Double {
        if elapsed >= finalStart {
            return min(1, (elapsed - finalStart) / (seconds - finalStart))
        }
        return elapsed.truncatingRemainder(dividingBy:cycle) / cycle
    }
}

func wave(_ cue: [Int16], bed: [Int16], volume: Double, seconds: Double, offset: Int, cycleSeconds: Double? = nil, practice: PracticeTiming? = nil) -> Data {
    let count = practice?.frames ?? Int((seconds * 12000).rounded())
    var data = Data("RIFF".utf8)
    func number(_ n: Int, _ size: Int) {
        for i in 0..<size { data.append(UInt8(truncatingIfNeeded: n >> (8*i))) }
    }
    number(2*count+36,4)
    data.append(Data("WAVEfmt ".utf8))
    number(16,4); number(1,2); number(1,2); number(12000,4); number(24000,4); number(2,2); number(16,2)
    data.append(Data("data".utf8)); number(count*2,4)
    var samples = [Int16](repeating:0,count:count)
    // Preserve cue attacks even for a short final hold. The bed can fade earlier
    // without muting the cue. Other stages retain their original envelope.
    let attack = 300
    let release = practice.map { Int(min(1.0, $0.lastPhase * 0.30) * PracticeTiming.hz) } ?? 2160
    let bedRelease = practice == nil ? 0 : Int(3 * PracticeTiming.hz)
    func smooth(_ x: Double) -> Double {
        let t=min(1,max(0,x))
        return t*t*(3-2*t)
    }
    // Round absolute cycle boundaries once, avoiding cumulative sample drift.
    let period = (practice?.cycle ?? cycleSeconds ?? Double(cue.count)/12000) * 12000
    var start = 0, cycleIndex = 1, end = Int(period.rounded())
    for i in 0..<count {
        if i == end {
            start = end
            cycleIndex += 1
            end = Int((Double(cycleIndex) * period).rounded())
        }
        var guidance = Int(cue[min(i - start, cue.count - 1)])
        if i < attack || i >= count - release {
            let gain=smooth(Double(i)/Double(attack))*smooth(Double(count-1-i)/Double(release))
            guidance = Int(Double(guidance)*gain)
        }
        let bedGain = i < count - bedRelease ? 1 : smooth(Double(count-1-i)/Double(bedRelease-1))
        samples[i] = Int16(clamping:guidance + Int(volume * bedGain * Double(bed[(i+offset) % bed.count]))).littleEndian
    }
    samples.withUnsafeBytes { data.append(contentsOf:$0) }
    return data
}

