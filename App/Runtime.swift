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
        guard central.state == .poweredOn else { signalLost(); status("Bluetooth unavailable"); return }
        if scanning && device == nil {
            status("Looking for a worn Polar H9 or H10…")
            central.scanForPeripherals(withServices: [service])
        }
    }
    func centralManager(_ central: CBCentralManager, didDiscover peripheral: CBPeripheral,
                        advertisementData: [String: Any], rssi RSSI: NSNumber) {
        let name = advertisementData[CBAdvertisementDataLocalNameKey] as? String ?? peripheral.name ?? ""
        guard device == nil, (name.hasPrefix("Polar H10") || name.hasPrefix("Polar H9")) else { return }
        central.stopScan()
        device = peripheral
        peripheral.delegate = self
        status("Connecting to \(name)…")
        central.connect(peripheral)
    }
    func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
        peripheral.discoverServices([service])
    }
    func centralManager(_ central: CBCentralManager, didFailToConnect peripheral: CBPeripheral, error: Error?) {
        device = nil
        status("Connection failed. Tap Connect to retry.")
    }
    func centralManager(_ central: CBCentralManager, didDisconnectPeripheral peripheral: CBPeripheral, error: Error?) {
        device = nil
        signalLost()
        status("Strap disconnected")
        if scanning { central.scanForPeripherals(withServices: [service]) }
    }
    func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: Error?) {
        guard let hr = peripheral.services?.first(where: { $0.uuid == service }) else {status("Heart rate service unavailable"); return}
        peripheral.discoverCharacteristics([measurement], for: hr)
    }
    func peripheral(_ peripheral: CBPeripheral, didDiscoverCharacteristicsFor service: CBService, error: Error?) {
        guard let c = service.characteristics?.first(where: { $0.uuid == measurement }) else {status("Missing heart rate measurement"); return}
        peripheral.setNotifyValue(true, for: c)
    }
    func peripheral(_ peripheral: CBPeripheral, didUpdateNotificationStateFor characteristic: CBCharacteristic, error: Error?) {
        if !characteristic.isNotifying {signalLost()}
        status(characteristic.isNotifying ? "Strap connected · waiting for beats" : "Could not subscribe to the strap")
    }
    func peripheral(_ peripheral: CBPeripheral, didUpdateValueFor characteristic: CBCharacteristic, error: Error?) {
        if error == nil, characteristic.uuid == measurement, let data = characteristic.value { receive(data) }
    }
}

func wave(_ cue: [Int16], bed: [Int16], volume: Double, seconds: Double, offset: Int) -> Data {
    let count = Int((seconds * 12000).rounded())
    var data = Data("RIFF".utf8)
    func number(_ n: Int, _ size: Int) {
        for i in 0..<size { data.append(UInt8(truncatingIfNeeded: n >> (8*i))) }
    }
    number(2*count+36,4)
    data.append(Data("WAVEfmt ".utf8))
    number(16,4); number(1,2); number(1,2); number(12000,4); number(24000,4); number(2,2); number(16,2)
    data.append(Data("data".utf8)); number(count*2,4)
    var samples = [Int16](repeating:0,count:count)
    // 25 ms in and 180 ms out at the stage edges only, matching playbackGain.
    let attack = 300, release = 2160
    func smooth(_ x: Double) -> Double {
        let t=min(1,max(0,x))
        return t*t*(3-2*t)
    }
    for i in 0..<count {
        var guidance = Int(cue[i % cue.count])
        if i < attack || i >= count - release {
            let gain=smooth(Double(i)/Double(attack))*smooth(Double(count-1-i)/Double(release))
            guidance = Int(Double(guidance)*gain)
        }
        samples[i] = Int16(clamping:guidance + Int(volume * Double(bed[(i+offset) % bed.count]))).littleEndian
    }
    samples.withUnsafeBytes { data.append(contentsOf:$0) }
    return data
}

