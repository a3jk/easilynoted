#include "ble_sender.h"

#include <flutter/standard_method_codec.h>
#include <winrt/Windows.Devices.Bluetooth.h>
#include <winrt/Windows.Foundation.Collections.h>
#include <winrt/Windows.Storage.Streams.h>

#include <utility>

namespace {

using flutter::EncodableValue;
using namespace winrt::Windows::Devices::Bluetooth;
using namespace winrt::Windows::Devices::Bluetooth::GenericAttributeProfile;
using namespace winrt::Windows::Storage::Streams;

// BleReceiver.swift uses the same ids.
constexpr winrt::guid kService{"7d1f0001-5c5e-4b0e-9a37-2f6b8c1e4a90"};
constexpr winrt::guid kMessage{"7d1f0002-5c5e-4b0e-9a37-2f6b8c1e4a90"};
constexpr winrt::guid kAck{"7d1f0003-5c5e-4b0e-9a37-2f6b8c1e4a90"};

struct Event {
  std::string method;
  EncodableValue argument;
};

void Post(HWND window, std::string method, EncodableValue argument) {
  auto event = new Event{std::move(method), std::move(argument)};
  if (!::PostMessage(window, BleSender::kEventMessage, 0,
                     reinterpret_cast<LPARAM>(event))) {
    delete event;
  }
}

std::string StatusName(GattServiceProviderAdvertisementStatus status) {
  switch (status) {
    case GattServiceProviderAdvertisementStatus::Created:
      return "Created";
    case GattServiceProviderAdvertisementStatus::Stopped:
      return "Stopped";
    case GattServiceProviderAdvertisementStatus::Started:
    case GattServiceProviderAdvertisementStatus::
        StartedWithoutAllAdvertisementData:
      return "Started";
    case GattServiceProviderAdvertisementStatus::Aborted:
      return "Aborted";
  }
  return "Unknown";
}

winrt::fire_and_forget ReceiveAck(HWND window,
                                  GattWriteRequestedEventArgs args) {
  auto deferral = args.GetDeferral();
  try {
    auto request = co_await args.GetRequestAsync();
    if (request) {
      auto reader = DataReader::FromBuffer(request.Value());
      std::vector<uint8_t> bytes(reader.UnconsumedBufferLength());
      reader.ReadBytes(bytes);
      if (request.Option() == GattWriteOption::WriteWithResponse) {
        request.Respond();
      }
      Post(window, "ack", EncodableValue(std::move(bytes)));
    }
  } catch (const winrt::hresult_error& error) {
    Post(window, "error", EncodableValue(winrt::to_string(error.message())));
  }
  deferral.Complete();
}

}  // namespace

BleSender::BleSender(HWND window, flutter::BinaryMessenger* messenger)
    : window_(window),
      channel_(messenger, "easilynoted/ble",
               &flutter::StandardMethodCodec::GetInstance()) {}

void BleSender::Listen() {
  channel_.SetMethodCallHandler([weak = weak_from_this()](const auto& call,
                                                          auto result) {
    auto self = weak.lock();
    if (!self) return;
    if (call.method_name() == "start") {
      self->Start();
      result->Success();
    } else if (call.method_name() == "send") {
      const auto* frame = std::get_if<std::vector<uint8_t>>(call.arguments());
      if (!frame) {
        result->Error("bad_arguments", "Expected bytes");
        return;
      }
      self->Send(*frame);
      result->Success();
    } else {
      result->NotImplemented();
    }
  });
}

void BleSender::DeliverEvent(LPARAM lparam) {
  std::unique_ptr<Event> event(reinterpret_cast<Event*>(lparam));
  channel_.InvokeMethod(event->method,
                        std::make_unique<EncodableValue>(event->argument));
}

void BleSender::Stop() {
  channel_.SetMethodCallHandler(nullptr);
  if (!provider_) return;
  try {
    provider_.StopAdvertising();
  } catch (const winrt::hresult_error&) {
    // Bluetooth is already off, so there is nothing to stop.
  }
  provider_ = nullptr;
  message_ = nullptr;
}

winrt::fire_and_forget BleSender::Start() {
  if (starting_) co_return;
  auto self = shared_from_this();
  const HWND window = window_;
  starting_ = true;
  try {
    if (provider_) {
      auto old = std::exchange(provider_, nullptr);
      message_ = nullptr;
      if (old.AdvertisementStatus() !=
          GattServiceProviderAdvertisementStatus::Stopped) {
        old.StopAdvertising();
      }
    }

    auto created = co_await GattServiceProvider::CreateAsync(kService);
    if (created.Error() != BluetoothError::Success) {
      Post(window, "error",
           EncodableValue("Bluetooth isn't available. Is it turned on?"));
      starting_ = false;
      co_return;
    }
    auto provider = created.ServiceProvider();

    GattLocalCharacteristicParameters message_parameters;
    message_parameters.CharacteristicProperties(
        GattCharacteristicProperties::Notify);
    auto message = co_await provider.Service().CreateCharacteristicAsync(
        kMessage, message_parameters);
    winrt::check_bool(message.Error() == BluetoothError::Success);

    GattLocalCharacteristicParameters ack_parameters;
    ack_parameters.CharacteristicProperties(
        GattCharacteristicProperties::Write);
    auto ack = co_await provider.Service().CreateCharacteristicAsync(
        kAck, ack_parameters);
    winrt::check_bool(ack.Error() == BluetoothError::Success);

    message.Characteristic().SubscribedClientsChanged(
        [window](const GattLocalCharacteristic& sender, const auto&) {
          Post(window, "subscribers",
               EncodableValue(
                   static_cast<int32_t>(sender.SubscribedClients().Size())));
        });
    ack.Characteristic().WriteRequested(
        [window](const auto&, const GattWriteRequestedEventArgs& args) {
          ReceiveAck(window, args);
        });
    provider.AdvertisementStatusChanged(
        [window](const GattServiceProvider&,
                 const GattServiceProviderAdvertisementStatusChangedEventArgs&
                     args) {
          Post(window, "status", EncodableValue(StatusName(args.Status())));
        });

    message_ = message.Characteristic();
    provider_ = provider;

    GattServiceProviderAdvertisingParameters advertising;
    advertising.IsConnectable(true);
    advertising.IsDiscoverable(true);
    provider.StartAdvertising(advertising);
  } catch (const winrt::hresult_error& error) {
    Post(window, "error", EncodableValue(winrt::to_string(error.message())));
  }
  starting_ = false;
}

winrt::fire_and_forget BleSender::Send(std::vector<uint8_t> frame) {
  if (!message_) co_return;
  auto message = message_;
  const HWND window = window_;
  try {
    DataWriter writer;
    writer.WriteBytes(frame);
    co_await message.NotifyValueAsync(writer.DetachBuffer());
  } catch (const winrt::hresult_error& error) {
    Post(window, "error", EncodableValue(winrt::to_string(error.message())));
  }
}
