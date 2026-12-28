#ifndef RUNNER_BLE_HOST_H_
#define RUNNER_BLE_HOST_H_

#include <flutter/binary_messenger.h>
#include <flutter/encodable_value.h>
#include <flutter/method_channel.h>
#include <windows.h>

#include <winrt/Windows.Devices.Bluetooth.GenericAttributeProfile.h>
#include <winrt/Windows.Foundation.h>

#include <cstdint>
#include <memory>
#include <string>
#include <vector>

// Advertises a Bluetooth LE service that phones connect to, and exchanges
// packets with them. Everything else is handled in ble_link.dart.
class BleHost : public std::enable_shared_from_this<BleHost> {
 public:
  // Posted to the window to move events from Bluetooth threads to its thread.
  static constexpr UINT kEventMessage = WM_APP + 1;

  BleHost(HWND window, flutter::BinaryMessenger* messenger);

  // Connects the Dart side. Separate from the constructor because it needs
  // weak_from_this().
  void Listen();

  // Handles kEventMessage. Takes ownership of the event in |lparam|.
  void DeliverEvent(LPARAM lparam);

  void Stop();

 private:
  using Result = std::shared_ptr<flutter::MethodResult<flutter::EncodableValue>>;

  winrt::fire_and_forget Start();
  winrt::fire_and_forget Send(std::string id, std::vector<uint8_t> packet,
                              Result result);

  HWND window_;
  flutter::MethodChannel<flutter::EncodableValue> channel_;
  // Counts starts and stops, so that a start notices it has been overtaken.
  int generation_ = 0;
  winrt::Windows::Devices::Bluetooth::GenericAttributeProfile::
      GattServiceProvider provider_{nullptr};
  winrt::Windows::Devices::Bluetooth::GenericAttributeProfile::
      GattLocalCharacteristic to_phone_{nullptr};
};

#endif  // RUNNER_BLE_HOST_H_
