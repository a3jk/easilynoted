#include "ble_host.h"

#include <flutter/standard_method_codec.h>
#include <winrt/Windows.Devices.Bluetooth.h>
#include <winrt/Windows.Foundation.Collections.h>
#include <winrt/Windows.Storage.Streams.h>

#include <utility>

namespace {

using flutter::EncodableMap;
using flutter::EncodableValue;
using namespace winrt::Windows::Devices::Bluetooth;
using namespace winrt::Windows::Devices::Bluetooth::GenericAttributeProfile;
using namespace winrt::Windows::Storage::Streams;

// BleClient.swift uses the same ids.
constexpr winrt::guid kService{"7d1f0011-5c5e-4b0e-9a37-2f6b8c1e4a90"};
constexpr winrt::guid kToPhone{"7d1f0012-5c5e-4b0e-9a37-2f6b8c1e4a90"};
constexpr winrt::guid kFromPhone{"7d1f0013-5c5e-4b0e-9a37-2f6b8c1e4a90"};

struct Event {
  std::string method;
  EncodableValue argument;
};

void Post(HWND window, std::string method, EncodableValue argument) {
  auto event = new Event{std::move(method), std::move(argument)};
  if (!::PostMessage(window, BleHost::kEventMessage, 0,
                     reinterpret_cast<LPARAM>(event))) {
    delete event;
  }
}

std::string ClientId(const GattSession& session) {
  return winrt::to_string(session.DeviceId().Id());
}

void PostClients(HWND window, const GattLocalCharacteristic& to_phone) {
  try {
    EncodableMap clients;
    for (const auto& client : to_phone.SubscribedClients()) {
      clients[EncodableValue(ClientId(client.Session()))] =
          EncodableValue(static_cast<int32_t>(client.MaxNotificationSize()));
    }
    Post(window, "clients", EncodableValue(std::move(clients)));
  } catch (const winrt::hresult_error&) {
    // A client that disappears meanwhile causes another event.
  }
}

winrt::fire_and_forget ReceivePacket(HWND window,
                                     GattWriteRequestedEventArgs args) {
  auto deferral = args.GetDeferral();
  try {
    const std::string id = ClientId(args.Session());
    auto request = co_await args.GetRequestAsync();
    if (request) {
      auto reader = DataReader::FromBuffer(request.Value());
      std::vector<uint8_t> bytes(reader.UnconsumedBufferLength());
      reader.ReadBytes(bytes);
      EncodableMap packet;
      packet[EncodableValue("id")] = EncodableValue(id);
      packet[EncodableValue("data")] = EncodableValue(std::move(bytes));
      // Post before responding: the response makes the phone send the next
      // packet, which must not overtake this one.
      Post(window, "packet", EncodableValue(std::move(packet)));
      if (request.Option() == GattWriteOption::WriteWithResponse) {
        request.Respond();
      }
    }
  } catch (const winrt::hresult_error&) {
    // Without a response, the phone notices that this packet was lost.
  }
  deferral.Complete();
}

}  // namespace

BleHost::BleHost(HWND window, flutter::BinaryMessenger* messenger)
    : window_(window),
      channel_(messenger, "easilynoted/ble",
               &flutter::StandardMethodCodec::GetInstance()) {}

void BleHost::Listen() {
  channel_.SetMethodCallHandler([weak = weak_from_this()](const auto& call,
                                                          auto result) {
    auto self = weak.lock();
    if (!self) return;
    if (call.method_name() == "start") {
      self->Start();
      result->Success();
    } else if (call.method_name() == "stop") {
      self->Stop();
      result->Success();
    } else if (call.method_name() == "disconnect") {
      // Windows can't disconnect a phone. The phone does it instead.
      result->Success();
    } else if (call.method_name() == "send") {
      const auto* arguments = std::get_if<EncodableMap>(call.arguments());
      if (!arguments) {
        result->Error("bad_arguments", "Expected a map");
        return;
      }
      self->Send(
          std::get<std::string>(arguments->at(EncodableValue("id"))),
          std::get<std::vector<uint8_t>>(arguments->at(EncodableValue("data"))),
          std::move(result));
    } else {
      result->NotImplemented();
    }
  });
}

void BleHost::DeliverEvent(LPARAM lparam) {
  std::unique_ptr<Event> event(reinterpret_cast<Event*>(lparam));
  channel_.InvokeMethod(event->method,
                        std::make_unique<EncodableValue>(event->argument));
}

void BleHost::Stop() {
  generation_++;
  to_phone_ = nullptr;
  auto provider = std::exchange(provider_, nullptr);
  if (!provider) return;
  try {
    provider.StopAdvertising();
  } catch (const winrt::hresult_error&) {
    // Bluetooth is already off, so there is nothing to stop.
  }
}

winrt::fire_and_forget BleHost::Start() {
  auto self = shared_from_this();
  const HWND window = window_;
  Stop();
  const int generation = generation_;
  Post(window, "clients", EncodableValue(EncodableMap()));
  try {
    auto created = co_await GattServiceProvider::CreateAsync(kService);
    if (generation != generation_) co_return;
    if (created.Error() != BluetoothError::Success) {
      Post(window, "problem",
           EncodableValue("Bluetooth isn't available. Is it turned on?"));
      co_return;
    }
    auto provider = created.ServiceProvider();

    GattLocalCharacteristicParameters to_phone_parameters;
    to_phone_parameters.CharacteristicProperties(
        GattCharacteristicProperties::Notify);
    auto to_phone = co_await provider.Service().CreateCharacteristicAsync(
        kToPhone, to_phone_parameters);

    GattLocalCharacteristicParameters from_phone_parameters;
    from_phone_parameters.CharacteristicProperties(
        GattCharacteristicProperties::Write);
    auto from_phone = co_await provider.Service().CreateCharacteristicAsync(
        kFromPhone, from_phone_parameters);

    if (generation != generation_) co_return;
    if (to_phone.Error() != BluetoothError::Success ||
        from_phone.Error() != BluetoothError::Success) {
      Post(window, "problem", EncodableValue("Bluetooth could not be set up."));
      co_return;
    }

    to_phone.Characteristic().SubscribedClientsChanged(
        [window](const GattLocalCharacteristic& sender, const auto&) {
          PostClients(window, sender);
        });
    from_phone.Characteristic().WriteRequested(
        [window](const auto&, const GattWriteRequestedEventArgs& args) {
          ReceivePacket(window, args);
        });
    provider.AdvertisementStatusChanged(
        [window](const GattServiceProvider&,
                 const GattServiceProviderAdvertisementStatusChangedEventArgs&
                     args) {
          const auto status = args.Status();
          Post(window, "advertising",
               EncodableValue(
                   status == GattServiceProviderAdvertisementStatus::Started ||
                   status == GattServiceProviderAdvertisementStatus::
                                 StartedWithoutAllAdvertisementData));
        });

    to_phone_ = to_phone.Characteristic();
    provider_ = provider;

    GattServiceProviderAdvertisingParameters advertising;
    advertising.IsConnectable(true);
    advertising.IsDiscoverable(true);
    provider.StartAdvertising(advertising);
  } catch (const winrt::hresult_error& error) {
    Post(window, "problem", EncodableValue(winrt::to_string(error.message())));
  }
}

winrt::fire_and_forget BleHost::Send(std::string id,
                                     std::vector<uint8_t> packet,
                                     Result result) {
  // Keeps the channel alive until the result has been delivered.
  auto self = shared_from_this();
  auto to_phone = to_phone_;
  std::string problem = "Not connected";
  try {
    if (to_phone) {
      for (const auto& client : to_phone.SubscribedClients()) {
        if (ClientId(client.Session()) != id) continue;
        DataWriter writer;
        writer.WriteBytes(packet);
        auto sent =
            co_await to_phone.NotifyValueAsync(writer.DetachBuffer(), client);
        problem = sent.Status() == GattCommunicationStatus::Success
                      ? ""
                      : "Could not reach the phone";
        break;
      }
    }
  } catch (const winrt::hresult_error& error) {
    problem = winrt::to_string(error.message());
  }
  if (problem.empty()) {
    result->Success();
  } else {
    result->Error("not_sent", problem);
  }
}
