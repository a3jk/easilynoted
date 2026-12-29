# EasilyNoted

Simple notes for Windows and iOS. Notes are stored on the device.
The PC and phone sync directly with each other over Bluetooth, encrypted and
without a cloud service. The phone receives notes while the app is closed, unless
it was swiped away in the app switcher.

To pair, open Devices on the PC, choose Pair a phone, and enter the code on the
phone.

    flutter test
    cd packages/notes_core && dart test
    flutter run -d windows

GitHub Actions builds an unsigned iOS app on every push to `main`, `develop`
and feature branches. Download `EasilyNoted-ios` from the run, unzip it and
install the IPA with a tool that signs it, such as Sideloadly.

Notes, storage and sync live in `packages/notes_core`, which doesn't depend on
Flutter. See [docs/sync.md](docs/sync.md) for how sync works. A future web version
needs its own `NoteStore` and `main.dart`, as those use the file system.
