import CoreBluetooth
import Flutter
import UIKit
import UserNotifications

/// Phone side of the Bluetooth test. Runs without Flutter, because iOS can wake
/// the app in the background before any Flutter code is running.
final class BleReceiver: NSObject {
  static let shared = BleReceiver()

  // ble_sender.cpp uses the same ids.
  private static let service = CBUUID(string: "7d1f0001-5c5e-4b0e-9a37-2f6b8c1e4a90")
  private static let message = CBUUID(string: "7d1f0002-5c5e-4b0e-9a37-2f6b8c1e4a90")
  private static let ack = CBUUID(string: "7d1f0003-5c5e-4b0e-9a37-2f6b8c1e4a90")

  private static let enabledKey = "bleTestEnabled"
  private static let peripheralKey = "bleTestPeripheral"

  private var central: CBCentralManager?
  private var peripheral: CBPeripheral?
  private var channel: FlutterMethodChannel?
  private var receivedIds = Set<UInt64>()

  private let logFile = FileManager.default
    .urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
    .appendingPathComponent("ble_test_log.jsonl")

  /// Must be called on every launch: after iOS relaunches the app for
  /// Bluetooth, the manager has to exist again to receive the event.
  func startIfEnabled() {
    if UserDefaults.standard.bool(forKey: Self.enabledKey) { start() }
  }

  func attach(messenger: FlutterBinaryMessenger) {
    let channel = FlutterMethodChannel(name: "easilynoted/ble", binaryMessenger: messenger)
    channel.setMethodCallHandler { [weak self] call, result in
      guard let self else { return }
      switch call.method {
      case "start":
        UserDefaults.standard.set(true, forKey: Self.enabledKey)
        UNUserNotificationCenter.current()
          .requestAuthorization(options: [.alert, .sound]) { _, _ in }
        self.start()
        result(nil)
      case "log":
        result((try? String(contentsOf: self.logFile, encoding: .utf8)) ?? "")
      case "clear":
        try? FileManager.default.removeItem(at: self.logFile)
        result(nil)
      default:
        result(FlutterMethodNotImplemented)
      }
    }
    self.channel = channel
  }

  private func start() {
    guard central == nil else { return }
    central = CBCentralManager(
      delegate: self, queue: .main,
      options: [CBCentralManagerOptionRestoreIdentifierKey: "easilynoted-ble-test"])
  }

  private func log(_ text: String, sentAt: UInt64? = nil) {
    let state: String
    switch UIApplication.shared.applicationState {
    case .active: state = "active"
    case .inactive: state = "inactive"
    default: state = "in background"
    }
    var entry: [String: Any] = [
      "at": Int64(Date().timeIntervalSince1970 * 1000), "text": text, "state": state,
    ]
    if let sentAt { entry["sentAt"] = sentAt }

    do {
      var line = try JSONSerialization.data(withJSONObject: entry)
      line.append(0x0A)
      try FileManager.default.createDirectory(
        at: logFile.deletingLastPathComponent(), withIntermediateDirectories: true)
      if let handle = try? FileHandle(forWritingTo: logFile) {
        defer { try? handle.close() }
        try handle.seekToEnd()
        try handle.write(contentsOf: line)
      } else {
        // Readable while locked, once the phone has been unlocked after a restart.
        try line.write(to: logFile, options: .completeFileProtectionUntilFirstUserAuthentication)
      }
    } catch {
      NSLog("Could not write the Bluetooth test log: \(error)")
    }
    channel?.invokeMethod("changed", arguments: nil)
  }

  /// Waits for the known PC and also looks for its service. The search is
  /// needed because the PC's Bluetooth address can change between connections.
  /// Neither times out, and iOS keeps both going while the app is suspended.
  private func reconnect() {
    guard let central, central.state == .poweredOn else { return }
    if peripheral == nil,
      let saved = UserDefaults.standard.string(forKey: Self.peripheralKey),
      let id = UUID(uuidString: saved)
    {
      peripheral = central.retrievePeripherals(withIdentifiers: [id]).first
    }
    if let peripheral {
      peripheral.delegate = self
      if peripheral.state == .connected {
        peripheral.discoverServices([Self.service])
        return
      }
      central.connect(peripheral)
    }
    central.scanForPeripherals(withServices: [Self.service])
  }

  /// The PC is connected but the app there isn't running. Wait for the service
  /// to be advertised again instead of reconnecting in a loop.
  private func forgetPeripheral() {
    guard let old = peripheral else { return }
    peripheral = nil
    UserDefaults.standard.removeObject(forKey: Self.peripheralKey)
    central?.cancelPeripheralConnection(old)
    reconnect()
  }

  private func receive(_ data: Data, from peripheral: CBPeripheral) {
    // Format: see ble_message.dart.
    let bytes = [UInt8](data)
    guard bytes.count >= 9, bytes[0] == 1,
      let text = String(bytes: bytes[9...], encoding: .utf8)
    else {
      log("Received an unreadable message")
      return
    }
    let id = bytes[1...8].reduce(UInt64(0)) { $0 << 8 | UInt64($1) }

    if receivedIds.insert(id).inserted {
      log(text, sentAt: id)
      if UIApplication.shared.applicationState != .active {
        let content = UNMutableNotificationContent()
        content.title = "Message from PC"
        content.body = text
        UNUserNotificationCenter.current().add(
          UNNotificationRequest(identifier: String(id), content: content, trigger: nil))
      }
    }

    // Confirm repeats as well: the PC resends when a confirmation got lost.
    if let ack = peripheral.services?.first(where: { $0.uuid == Self.service })?
      .characteristics?.first(where: { $0.uuid == Self.ack })
    {
      peripheral.writeValue(Data(bytes[1...8]), for: ack, type: .withResponse)
    }
  }
}

extension BleReceiver: CBCentralManagerDelegate {
  func centralManager(_ central: CBCentralManager, willRestoreState dict: [String: Any]) {
    let restored = dict[CBCentralManagerRestoredStatePeripheralsKey] as? [CBPeripheral]
    peripheral = restored?.first
    peripheral?.delegate = self
    log("App restarted with its Bluetooth connection restored")
  }

  func centralManagerDidUpdateState(_ central: CBCentralManager) {
    switch central.state {
    case .poweredOn: reconnect()
    case .poweredOff: log("Bluetooth is off")
    case .unauthorized: log("Bluetooth permission is missing. Allow it in Settings.")
    case .unsupported: log("This device doesn't support Bluetooth LE")
    default: break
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
    central.stopScan()
    peripheral = connected
    connected.delegate = self
    UserDefaults.standard.set(connected.identifier.uuidString, forKey: Self.peripheralKey)
    connected.discoverServices([Self.service])
  }

  func centralManager(
    _ central: CBCentralManager, didFailToConnect failed: CBPeripheral, error: Error?
  ) {
    if failed.identifier == peripheral?.identifier { reconnect() }
  }

  func centralManager(
    _ central: CBCentralManager, didDisconnectPeripheral lost: CBPeripheral, error: Error?
  ) {
    guard lost.identifier == peripheral?.identifier else { return }
    log("Disconnected from the PC")
    reconnect()
  }
}

extension BleReceiver: CBPeripheralDelegate {
  func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: Error?) {
    guard let service = peripheral.services?.first(where: { $0.uuid == Self.service }) else {
      forgetPeripheral()
      return
    }
    peripheral.discoverCharacteristics([Self.message, Self.ack], for: service)
  }

  func peripheral(
    _ peripheral: CBPeripheral, didDiscoverCharacteristicsFor service: CBService, error: Error?
  ) {
    // Subscribe last, since the PC starts sending as soon as we do.
    if let message = service.characteristics?.first(where: { $0.uuid == Self.message }) {
      peripheral.setNotifyValue(true, for: message)
    }
  }

  func peripheral(
    _ peripheral: CBPeripheral, didUpdateNotificationStateFor characteristic: CBCharacteristic,
    error: Error?
  ) {
    if let error {
      log("Could not subscribe: \(error.localizedDescription)")
    } else if characteristic.isNotifying {
      log("Connected to the PC")
    }
  }

  func peripheral(
    _ peripheral: CBPeripheral, didUpdateValueFor characteristic: CBCharacteristic, error: Error?
  ) {
    if characteristic.uuid == Self.message, let data = characteristic.value {
      receive(data, from: peripheral)
    }
  }

  func peripheral(_ peripheral: CBPeripheral, didModifyServices invalidated: [CBService]) {
    peripheral.discoverServices([Self.service])
  }
}
