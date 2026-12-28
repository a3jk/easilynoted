#ifndef RUNNER_BLE_SENDER_H_
#define RUNNER_BLE_SENDER_H_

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

// Advertises a Bluetooth LE service that the phone subscribes to. This is only
// the transport: message contents and retries are handled in ble_sender.dart.
class BleSender : public std::enable_shared_from_this<BleSender> {
 public:
  // Posted to the window to move events from Bluetooth threads to its thread.
  static constexpr UINT kEventMessage = WM_APP + 1;

  BleSender(HWND window, flutter::BinaryMessenger* messenger);

  // Connects the Dart side. Separate from the constructor because it needs
  // weak_from_this().
  void Listen();

  // Handles kEventMessage. Takes ownership of the event in |lparam|.
  void DeliverEvent(LPARAM lparam);

  void Stop();

 private:
  winrt::fire_and_forget Start();
  winrt::fire_and_forget Send(std::vector<uint8_t> frame);

  HWND window_;
  flutter::MethodChannel<flutter::EncodableValue> channel_;
  bool starting_ = false;
  winrt::Windows::Devices::Bluetooth::GenericAttributeProfile::
      GattServiceProvider provider_{nullptr};
  winrt::Windows::Devices::Bluetooth::GenericAttributeProfile::
      GattLocalCharacteristic message_{nullptr};
};

#endif  // RUNNER_BLE_SENDER_H_
