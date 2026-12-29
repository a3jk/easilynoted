import CoreBluetooth
import Flutter
import UIKit

/// Connects to the PC over Bluetooth LE and exchanges packets with it.
/// Everything else is handled in ble_link.dart.
///
/// iOS wakes the app when the PC sends something, even if it had to shut the
/// app down in the meantime. This only stops when the user swipes the app away.
final class BleClient: NSObject {
  static let shared = BleClient()

  // ble_host.cpp uses the same ids.
  private static let service = CBUUID(string: "7d1f0011-5c5e-4b0e-9a37-2f6b8c1e4a90")
  private static let toPhone = CBUUID(string: "7d1f0012-5c5e-4b0e-9a37-2f6b8c1e4a90")
  private static let fromPhone = CBUUID(string: "7d1f0013-5c5e-4b0e-9a37-2f6b8c1e4a90")

  /// The longest value a Bluetooth characteristic can have.
  private static let maxValueLength = 512

  private static let enabledKey = "bluetoothEnabled"
  private static let peripheralKey = "bluetoothPeripheral"

  private var channel: FlutterMethodChannel?
  private var central: CBCentralManager?
  private var peripheral: CBPeripheral?
  private var outgoing: CBCharacteristic?
  private var pendingSend: FlutterResult?

  /// Whether Dart is running and wants connections.
  private var isStarted = false

  /// Whether Dart has been told about the current connection.
  private var isReady = false

  private var backgroundTask = UIBackgroundTaskIdentifier.invalid
  private var endOfActivity: DispatchWorkItem?

  /// Must be called on every launch. When iOS launches the app because of
  /// Bluetooth, the manager has to exist again right away.
  func restoreIfEnabled() {
    if UserDefaults.standard.bool(forKey: Self.enabledKey) { createCentral() }
  }

  func attach(messenger: FlutterBinaryMessenger) {
    let channel = FlutterMethodChannel(name: "easilynoted/ble", binaryMessenger: messenger)
    channel.setMethodCallHandler { [weak self] call, result in
      guard let self else { return }
      switch call.method {
      case "start":
        UserDefaults.standard.set(true, forKey: Self.enabledKey)
        self.isStarted = true
        self.createCentral()
        self.connect()
        result(nil)
      case "stop":
        self.stop()
        result(nil)
      case "disconnect":
        if let peripheral = self.peripheral {
          self.central?.cancelPeripheralConnection(peripheral)
        }
        result(nil)
      case "send":
        let arguments = call.arguments as? [String: Any]
        self.send(arguments?["data"] as? FlutterStandardTypedData, result: result)
      default:
        result(FlutterMethodNotImplemented)
      }
    }
    self.channel = channel
  }

  private func createCentral() {
    guard central == nil else { return }
    central = CBCentralManager(
      delegate: self, queue: .main,
      options: [CBCentralManagerOptionRestoreIdentifierKey: "easilynoted"])
  }

  private func stop() {
    UserDefaults.standard.set(false, forKey: Self.enabledKey)
    UserDefaults.standard.removeObject(forKey: Self.peripheralKey)
    isStarted = false
    connectionEnded()
    if let central, central.state == .poweredOn {
      central.stopScan()
      if let peripheral { central.cancelPeripheralConnection(peripheral) }
    }
    peripheral = nil
  }

  /// Waits for the known PC and also looks for its service. The search is
  /// needed because the PC's Bluetooth address can change between connections.
  /// Neither times out, and iOS keeps both going while the app is suspended.
  private func connect() {
    guard isStarted, let central, central.state == .poweredOn else { return }
    if peripheral == nil,
      let saved = UserDefaults.standard.string(forKey: Self.peripheralKey),
      let id = UUID(uuidString: saved)
    {
      peripheral = central.retrievePeripherals(withIdentifiers: [id]).first
    }
    if let peripheral {
      peripheral.delegate = self
      if peripheral.state == .connected {
        if !isReady { peripheral.discoverServices([Self.service]) }
        return
      }
      central.connect(peripheral)
    }
    central.scanForPeripherals(withServices: [Self.service])
  }

  private func send(_ data: FlutterStandardTypedData?, result: @escaping FlutterResult) {
    guard isReady, pendingSend == nil, let data, let peripheral, let outgoing else {
      result(FlutterError(code: "not_sent", message: "Not connected", details: nil))
      return
    }
    stayAwake()
    pendingSend = result
    // Waiting for each response keeps the packets in order.
    peripheral.writeValue(data.data, for: outgoing, type: .withResponse)
  }

  private func finishSend(_ error: Error?) {
    let result = pendingSend
    pendingSend = nil
    result?(
      error.map {
        FlutterError(code: "not_sent", message: $0.localizedDescription, details: nil)
      })
  }

  private func connectionEnded() {
    outgoing = nil
    finishSend(CBError(.peripheralDisconnected))
    if isReady {
      isReady = false
      channel?.invokeMethod("clients", arguments: [String: Int]())
    }
  }

  /// The PC is connected but EasilyNoted isn't running there. Wait until it is
  /// advertised again, instead of reconnecting in a loop.
  private func forgetPeripheral() {
    connectionEnded()
    guard let old = peripheral else { return }
    peripheral = nil
    UserDefaults.standard.removeObject(forKey: Self.peripheralKey)
    central?.cancelPeripheralConnection(old)
    connect()
  }

  private func report(problem: String?) {
    channel?.invokeMethod("problem", arguments: problem)
  }

  /// Asks iOS for time to finish an exchange while in the background. Without
  /// this the app could be suspended halfway through.
  private func stayAwake() {
    if backgroundTask == .invalid {
      backgroundTask = UIApplication.shared.beginBackgroundTask(withName: "Sync") { [weak self] in
        self?.allowSleep()
      }
    }
    endOfActivity?.cancel()
    let end = DispatchWorkItem { [weak self] in self?.allowSleep() }
    endOfActivity = end
    DispatchQueue.main.asyncAfter(deadline: .now() + 5, execute: end)
  }

  private func allowSleep() {
    endOfActivity?.cancel()
    endOfActivity = nil
    guard backgroundTask != .invalid else { return }
    UIApplication.shared.endBackgroundTask(backgroundTask)
    backgroundTask = .invalid
  }
}

extension BleClient: CBCentralManagerDelegate {
  func centralManager(_ central: CBCentralManager, willRestoreState dict: [String: Any]) {
    let restored = dict[CBCentralManagerRestoredStatePeripheralsKey] as? [CBPeripheral]
    peripheral = restored?.first
    peripheral?.delegate = self
    stayAwake()
  }

  func centralManagerDidUpdateState(_ central: CBCentralManager) {
    switch central.state {
    case .poweredOn:
      report(problem: nil)
      connect()
    case .poweredOff:
      connectionEnded()
      report(problem: "Bluetooth is off.")
    case .unauthorized:
      report(problem: "Allow Bluetooth for EasilyNoted in the Settings app.")
    case .unsupported:
      report(problem: "This device doesn't support Bluetooth.")
    default:
      connectionEnded()
    }
  }

  func centralManager(
    _ central: CBCentralManager, didDiscover found: CBPeripheral,
    advertisementData: [String: Any], rssi RSSI: NSNumber
  ) {
    if let old = peripheral, old.identifier != found.identifier {
      central.cancelPeripheralConnection(old)
    }
    // Must be kept, or iOS drops the connection attempt.
    peripheral = found
    found.delegate = self
    central.connect(found)
  }

  func centralManager(_ central: CBCentralManager, didConnect connected: CBPeripheral) {
    guard isStarted else { return }
    stayAwake()
    central.stopScan()
    peripheral = connected
    connected.delegate = self
    UserDefaults.standard.set(connected.identifier.uuidString, forKey: Self.peripheralKey)
    connected.discoverServices([Self.service])
  }

  func centralManager(
    _ central: CBCentralManager, didFailToConnect failed: CBPeripheral, error: Error?
  ) {
    if failed.identifier == peripheral?.identifier { connect() }
  }

  func centralManager(
    _ central: CBCentralManager, didDisconnectPeripheral lost: CBPeripheral, error: Error?
  ) {
    guard lost.identifier == peripheral?.identifier else { return }
    connectionEnded()
    connect()
  }
}

extension BleClient: CBPeripheralDelegate {
  func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: Error?) {
    guard let service = peripheral.services?.first(where: { $0.uuid == Self.service }) else {
      forgetPeripheral()
      return
    }
    peripheral.discoverCharacteristics([Self.toPhone, Self.fromPhone], for: service)
  }

  func peripheral(
    _ peripheral: CBPeripheral, didDiscoverCharacteristicsFor service: CBService, error: Error?
  ) {
    guard
      let incoming = service.characteristics?.first(where: { $0.uuid == Self.toPhone }),
      let outgoing = service.characteristics?.first(where: { $0.uuid == Self.fromPhone })
    else {
      forgetPeripheral()
      return
    }
    self.outgoing = outgoing
    // Still subscribed from before iOS shut the app down. Unsubscribe first, so
    // that the PC notices that this is a new connection.
    peripheral.setNotifyValue(!incoming.isNotifying, for: incoming)
  }

  func peripheral(
    _ peripheral: CBPeripheral, didUpdateNotificationStateFor characteristic: CBCharacteristic,
    error: Error?
  ) {
    guard characteristic.uuid == Self.toPhone else { return }
    if error != nil {
      central?.cancelPeripheralConnection(peripheral)
    } else if !characteristic.isNotifying {
      peripheral.setNotifyValue(true, for: characteristic)
    } else if !isReady {
      isReady = true
      let maxPacket = min(
        peripheral.maximumWriteValueLength(for: .withoutResponse), Self.maxValueLength)
      channel?.invokeMethod(
        "clients", arguments: [peripheral.identifier.uuidString: maxPacket])
    }
  }

  func peripheral(
    _ peripheral: CBPeripheral, didUpdateValueFor characteristic: CBCharacteristic, error: Error?
  ) {
    guard isReady, characteristic.uuid == Self.toPhone, let data = characteristic.value else {
      return
    }
    stayAwake()
    channel?.invokeMethod(
      "packet",
      arguments: [
        "id": peripheral.identifier.uuidString,
        "data": FlutterStandardTypedData(bytes: data),
      ])
  }

  func peripheral(
    _ peripheral: CBPeripheral, didWriteValueFor characteristic: CBCharacteristic, error: Error?
  ) {
    finishSend(error)
  }

  func peripheral(_ peripheral: CBPeripheral, didModifyServices invalidated: [CBService]) {
    guard invalidated.contains(where: { $0.uuid == Self.service }) else { return }
    connectionEnded()
    peripheral.discoverServices([Self.service])
  }
}
