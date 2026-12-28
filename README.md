# EasilyNoted

Simple notes for Windows and iOS. Notes are stored on the device.
Peer-to-peer sync between devices is planned but not built yet. The Bluetooth
button opens a prototype that tests whether the PC can wake the phone app. Its
test messages are not encrypted.

    flutter test
    flutter run -d windows

GitHub Actions builds an unsigned iOS app on every push to `main` and `develop`
and on every pull request. Download `EasilyNoted-ios` from the run, unzip it and
install the IPA with a tool that signs it, such as Sideloadly.

Code that depends on the platform sits behind `NoteStore`. `main.dart` and
`file_note_store.dart` are the only files that use the file system, so those
are what a future web version needs to replace.
