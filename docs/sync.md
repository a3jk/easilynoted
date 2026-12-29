# How sync works

Every device keeps all notes. Devices sync directly with each other, and no
device is in charge. The code is in `packages/notes_core` and doesn't depend on
Flutter, so it can also run on a device without a screen.

## Versions and conflicts

Each note counts the edits made by each device. That shows whether one version
builds on another or whether both were edited separately:

- **One builds on the other:** it replaces the older version.
- **Both edited:** the latest edit stays, and the other text becomes a separate
  note marked as a conflict copy.
- **Edited on one device, deleted on another:** the edit wins.

Merging depends only on the two versions, never on the time or device. All
devices therefore end up with the same notes, in whatever order they sync.
Deleted notes stay as empty markers so that they don't come back.

## The exchange

Local edits are sent 5 seconds after typing stops, or when a note is closed.

| Message | Meaning |
|---|---|
| Root | Digest of all my notes |
| Summary | Ours differ; here is the digest of each of my notes |
| Want | Send me these notes |
| Note | One note |
| In sync | I have saved the same notes |

On connecting, one side sends its root. If the other's differs, it answers with
a summary, and the two exchange only notes that differ. After sending an edit, a
device sends its root again, so anything missed is caught.

## Pairing and encryption

Sync only runs over a `SecureConnection`, whatever carries it. The VPN or
Bluetooth is never trusted to provide security.

1. One device shows a 16-character code for 5 minutes, and the other one enters
   it. The code works once.
2. The devices agree on a random key that only the two of them store.
3. From then on they recognise each other by that key, without a code.

Every connection starts with a Noise `NNpsk2` handshake (X25519,
ChaCha20-Poly1305, SHA-256), first with the code and later with the stored key.
Each connection gets fresh encryption keys, so recorded traffic stays unreadable
even if a stored key leaks. Altered, repeated or missing messages end the
connection. The implementation is tested against published test vectors.

Notes and keys are not encrypted on the devices themselves. They are protected
by the user account on the PC and by the app sandbox and passcode on the phone.

## Adding an always-on device

A Raspberry Pi would be one more device, not a special server:

- `SyncHub` handles any number of connected devices and passes on what it
  receives. The Pi can deliver a PC's note after the PC has been shut down.
- `MessageConnection` is all sync knows about the connection. A Wi-Fi or VPN
  connection to a fixed address is another implementation of it.
- `NoteRepository`, `FileNoteStore` and `DeviceRegistry` work as they are.

Still to be written: a command-line program for the Pi, a network connection,
and Bluetooth for Linux.
