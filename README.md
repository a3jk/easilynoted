# EasilyNoted

Simple notes for Windows and iOS. Notes are stored on the device.
Peer-to-peer sync between devices is planned but not built yet. The Bluetooth
button opens a prototype that tests whether the PC can wake the phone app. Its
test messages are not encrypted.

    flutter test
    cd packages/notes_core && dart test
    flutter run -d windows

GitHub Actions builds an unsigned iOS app on every push to `main`, `develop`
and feature branches. Download `EasilyNoted-ios` from the run, unzip it and
install the IPA with a tool that signs it, such as Sideloadly.

Notes, storage and sync live in `packages/notes_core`, which doesn't depend on
Flutter. See [docs/sync.md](docs/sync.md) for how sync works. A future web version
needs its own `NoteStore` and `main.dart`, as those use the file system.
