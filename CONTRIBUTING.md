# Contributing to HopTalk

Thanks for taking time to improve HopTalk. This project includes Flutter app code, a BLE/LoRa protocol that is also implemented by a separate ESP32 firmware project, and a tool that flashes a bundled copy of that firmware to a board over USB. Keep changes focused, explain compatibility effects, and never commit private keys or account credentials.

## Contents

- [Before you start](#before-you-start)
- [App architecture](#app-architecture)
- [Working with the mesh controller](#working-with-the-mesh-controller)
- [Cross-project protocol compatibility](#cross-project-protocol-compatibility)
- [Firmware flasher and the bundled image](#firmware-flasher-and-the-bundled-image)
- [Security-sensitive areas](#security-sensitive-areas)
- [Storage and data models](#storage-and-data-models)
- [Make and check a change](#make-and-check-a-change)
- [Testing on hardware](#testing-on-hardware)
- [Pull request checklist](#pull-request-checklist)
- [Documentation](#documentation)
- [License](#license)

## Before you start

- Read the relevant feature code and check existing issues or pull requests for related work. The README explains how routing, encryption, storage, the BLE/LoRa path, and the flasher work.
- For a bug fix or documentation update, you can prepare a focused pull request.
- For a new feature, data format change, BLE command change, LoRa packet change, or support for a new board, open an issue or discuss the plan first. Protocol work can require matching changes in the app and the separate [HopTalk ESP32 firmware](https://github.com/nuhanchowdhurylinkdin-a11y/HopTalk-esp32).
- Use an Android phone for end-to-end mesh checks. `nearby_connections` and the USB flasher are Android-only in the current app setup.

## App architecture

- The app is organized by feature under `lib/features/`; keep UI, GetX controller/state, model, and service responsibilities in their existing areas.
- `lib/main.dart` initializes SharedPreferences and Hive, registers adapters, starts `ChatStorageService`, and selects the initial route.
- GetX bindings and routes live in `lib/core/utils/bindings/` and `lib/routes/`.
- `MeshNetworkController` owns shared mesh state and lives for the whole app session (it is registered as permanent). Keep long-running mesh work there, not in screen widgets or per-screen controllers.
- `ChatStorageService` owns paged local conversation storage. `CryptoService` handles peer encryption, `Esp32BleService` handles BLE transport, `LoRaCodec` owns binary packet encoding and decoding, and `EspFlasher` owns USB flashing.
- Keep persistence changes consistent with Hive models and generated adapters (see [Storage and data models](#storage-and-data-models)).

## Working with the mesh controller

`MeshNetworkController` is split into Dart `part` files. They are all part of one library and share its private members.

| File | Responsibility |
| --- | --- |
| `mesh_network_controller.dart` | Fields, reactive state, `initMeshNetwork`, `updateLocalProfile`, lifecycle, `_resetState`, `_log`. |
| `permissions_extension.dart` | Android permission checks and requests, GPS check, profile thumbnail helper. |
| `connections_extension.dart` | Advertising, discovery, connect/retry logic, endpoint names, blocking, ID helpers (`_shortId`, `_sameUser`, `_isBlockedUser`). |
| `messaging_extension.dart` | Incoming payload handling, delivery, decryption, receipts, profiles, sending, forwarding, duplicate cache. |
| `routing_extension.dart` | Routing table, route updates, gateway selection. |
| `contacts_extension.dart` | QR payload creation and parsing, saving and loading QR contacts. |
| `esp32_extension.dart` | ESP32 connection state, user ID list sync, LoRa send and receive, ID prefix expansion. |
| `scanner_controller.dart` | Nearby-device screen state and scanning controls. This is a separate controller, not a `MeshNetworkController` part. |

Rules to follow when editing these files:

- Keep each `part` and `part of` declaration paired. `part` files cannot contain their own imports; add imports to `mesh_network_controller.dart`.
- Method names must be unique across all extensions and the class, otherwise the library will not compile. Check before adding a helper.
- Inside an extension, static members of the class need the class name (for example `MeshNetworkController.keyChangedError`).
- Add new shared fields to the class, not to an extension, because extensions cannot declare fields.
- Never block the UI isolate. Long work belongs in `async` methods, and fire-and-forget calls should use `unawaited` and handle their own errors.
- Treat every packet received from a peer as untrusted: check types, lengths, and formats before using a value, and never let one bad packet stop the processing of others.
- Log through `_log` (debug builds only). Do not log keys, message text, or full user IDs unless it is needed to fix a specific problem and is removed afterwards.

## Cross-project protocol compatibility

The current app and ESP32 firmware share these contracts. The firmware side lives in `BleGateway.cpp`, `UserRegistry.cpp`, `LoRaRelay.cpp`, and `ProjectConfig.h` of the firmware repository.

- BLE service `BE28A6AE-FE7A-4394-8858-F48BD1D62026`, RX `4AF882CE-9582-4515-BEAB-1941400E169B` (phone writes), and TX `718CEFEA-4CE7-4A32-BC46-8C24BC97BD7E` (board notifies).
- A full user-ID snapshot begins with byte `0xF0`, sends each ID as its own write containing a 16-character ASCII hex prefix, then commits with `0xF1`. Incremental updates use `0xA1` to add or `0xA2` to remove followed by the prefix. Prefixes are lowercase hex and are taken from every user in the routing table, including the phone's own ID.
- Every BLE write must fit in `MTU - 3` bytes. The app requests an MTU of 247 after connecting.
- The board decides what a BLE write means from its first byte. Values in use:

  | First byte | Meaning |
  | --- | --- |
  | `0x01` | LoRa message frame (25 to 200 bytes) |
  | `0x02` | LoRa seen receipt frame (25 to 200 bytes) |
  | `0xF0` | Start of a user ID snapshot |
  | `0xF1` | Commit of a user ID snapshot |
  | `0xA1` | Add one user ID (followed by 16 ASCII hex characters) |
  | `0xA2` | Remove one user ID (followed by 16 ASCII hex characters) |
  | ASCII hex digit | One user ID, only while a snapshot is in progress |

- While a snapshot is in progress the board reads every write that is not a LoRa frame or `0xF1` as an ID. Do not interleave add or remove commands with a snapshot.
- The LoRa frame has a 25-byte header and a maximum total size of 200 bytes:

  | Bytes | Content |
  | --- | --- |
  | 0 | Type: `0x01` message, `0x02` seen receipt |
  | 1 to 8 | Message ID |
  | 9 to 16 | Sender ID prefix |
  | 17 to 24 | Receiver ID prefix |
  | 25 to end | Encrypted body: nonce (12) + ciphertext + tag (16) |

- Boards drop received LoRa frames whose first byte is not `0x01` or `0x02`, and they do not repeat them.
- The phone encrypts message content. Firmware uses visible packet metadata and receiver ID for filtering and forwarding; it does not decrypt message content. It does not interpret the message ID or the sender prefix.
- The QR contact payload has a `v` field (currently `1`). Change `v` when the payload format changes incompatibly, and keep rejecting unknown versions.
- The JSON packets sent over Nearby Connections (`HANDSHAKE`, `ROUTING_UPDATE`, `PROFILE`, chat message, `SEEN`) are an app-to-app contract. Old and new app versions may meet in the same mesh, so unknown fields must be ignored and unknown types must not crash the receiver.

If you change any of these values or layouts, update both implementations and their documentation, add or adjust codec tests, and describe how old and new app/firmware versions behave together. Do not assume every user will update both devices at the same time. A new LoRa frame type needs a new firmware release before it can travel, because boards currently drop and do not repeat frames with an unknown first byte, so old boards would break the path for it. A new JSON packet type on the phone mesh should be ignored safely by older apps.

Over LoRa, airtime is limited and frames can be lost. Before adding anything that sends more LoRa traffic (for example acknowledgements or retries), explain the extra airtime and what happens when the extra frame is lost. Remember that boards accept at most 100 new packets per 2 minutes.

## Firmware flasher and the bundled image

The app contains a USB flasher (`lib/features/mesh_network/service/esp_flasher.dart` and `flash_firmware_screen.dart`) and a compiled firmware image at `assets/firmware/firmware_merged.bin`.

### Working on the flasher

- The flasher speaks the ESP32 ROM loader protocol over SLIP. Changes to opcodes, flash parameters (`kFlashSize`, block size, offset), baud rates, or the reset sequence can make a board fail to flash, or flash incorrectly. Test every such change on real hardware, with and without **Erase all flash**, and with a manual BOOT sequence.
- The current limits are deliberate and documented in the README: classic ESP32, 4 MiB flash, offset `0x0`, a short list of USB-serial IDs. Do not widen the USB ID filter on its own. A wider filter without a chip check lets people flash a classic ESP32 image onto a chip it does not fit. If you add support for another board, add chip detection and flash size detection first, ship a matching image, and update the README table in the same pull request.
- Keep the MD5 verification and the clear error messages. Never report success without verification.
- Do not remove the confirmation when the user leaves the screen during flashing.
- Flasher logs are shown to the user and may be copied into issues. Do not put secrets in them.

### Updating the bundled image

1. Make the firmware change and build it in the firmware repository (`pio run`).
2. Merge the build output into one image and copy it over `assets/firmware/firmware_merged.bin`. The README shows the merge command. Check the offsets against `pio run -t upload -v`.
3. Flash the new image with the app to a real board, confirm that it reports **Verified**, and check that the board connects to the app over BLE and passes a LoRa message.
4. Record where the image came from in `assets/firmware/BUILD_INFO.txt`: the firmware repository commit hash, the build date, the PlatformIO and esptool versions, and the exact merge command. If any detail is not known for an existing image, mark it as unknown rather than guessing; record all of them when building the next image.
5. Mention the new commit hash and any protocol change in the pull request.

Rebuild the bundled image whenever BLE commands, packet layout, pins, or radio settings change in the firmware. If the image is committed with its flash padding, it is about 4 MiB. The flasher trims trailing `0xFF` bytes, so a merge without padding works equally well and keeps the repository smaller.

## Security-sensitive areas

Changes to these areas need extra care and a clear explanation in the pull request:

- `CryptoService` (key agreement, key derivation, AES-GCM usage, nonce handling).
- QR creation, parsing, key pinning, and the `KEY_CHANGED` flow in `contacts_extension.dart` and `ChatStorageService`.
- Profile acceptance rules in `_handleProfile` (including the rule that a different key for a known user is ignored).
- Parsing and validation of incoming packets, routing updates, and BLE data.
- The flasher and the bundled firmware image (they write code onto a device).
- Anything that persists keys, user IDs, or message content.

Do not weaken validation to make a test pass, and do not store private keys outside secure storage. Report suspected vulnerabilities privately to the maintainer instead of opening a public issue with details.

## Storage and data models

- Chat messages are stored in encrypted Hive boxes. `ChatMessage` (Hive type 1) and other annotated models use generated adapters. If you change an annotated model, regenerate its adapter and include the generated file:

  ```sh
  dart run build_runner build --delete-conflicting-outputs
  ```

- Never reuse or renumber an existing `@HiveField` index. New fields need a new index and a `defaultValue`, so existing user data still loads.
- The conversation list is a map-based Hive record per peer. When adding keys to it, keep reading code tolerant of records that do not have the new key.
- `ChatStorageService` currently deletes and recreates a Hive box that cannot be opened. Do not add code paths that delete user data without a clear reason, and describe any change to this behavior.
- Keys that must not leave the device (X25519 private key, Hive cipher key) belong in `flutter_secure_storage` only.
- State that is only kept in memory today (routing table, mesh-learned profiles, block list, duplicate cache) is listed in the README. If you start persisting any of it, update the README and think about stale or malicious data.

## Make and check a change

1. Fork the repository and create a branch with a clear name, such as `fix/qr-validation`, `feature/chat-search`, or `docs/android-setup`.
2. Make the smallest complete change that solves the problem. Keep unrelated formatting and generated files out of the pull request.
3. Run the checks that fit the change:

   ```sh
   flutter pub get
   flutter analyze
   flutter test test/esp_flasher_protocol_test.dart test/lora_codec_test.dart
   ```

   These are the current runnable test files. `test/widget_test.dart` is empty and is not included; add a real widget test before listing it in the test command.

4. For app changes involving Nearby Connections, BLE, permissions, USB, or LoRa, check on Android hardware when possible. For firmware changes, run its PlatformIO build and include hardware details if tested.

Tests that need no hardware are welcome, especially for:

- `LoRaCodec`: encode then decode returns the same fields, oversized and malformed frames are rejected, both frame types work.
- QR payload parsing: valid payloads, wrong version, bad key length, bad ID.
- Routing update processing: new routes, shorter routes, hop limit, removal of stale routes.
- Encryption: round trip, wrong key fails, tampered ciphertext fails.
- Flasher helpers: SLIP encoding and decoding round trip, command and response parsing, checksum, `trimFirmware` (trailing `0xFF` removal and 4 KiB alignment, an all-`0xFF` image is rejected).

## Testing on hardware

For changes that touch the ESP32 path, check what applies and report the results:

- Connect and disconnect the ESP32 repeatedly. It should reconnect reliably, and the service must be found after the firmware's UUIDs change.
- After connecting, the firmware should report the user ID list (snapshot), and later routing changes should arrive as add and remove updates.
- Send a message from a phone to a contact that is outside Nearby range, through the gateway, and read it on the other side.
- Send a message that is exactly at, and one that is over, the 147-byte text limit.
- Check the behavior when the receiving phone does not know the sender, and when the gateway phone is not the sender.
- Check that opening the chat produces a seen receipt that reaches the sender over LoRa.
- Send several messages quickly and check that none are lost between the phone, the board queue, and the radio. Watch the board's serial log for `Queue or duplicate cache full` and `Duplicate cache full` lines.
- Disconnect and reconnect the phone and check that the board receives a fresh user ID snapshot.
- Check that a board repeats a packet for an unknown receiver once, and does not repeat it again within 2 minutes.
- For flasher changes: flash with and without erase-all, with automatic reset and with the manual BOOT sequence, unplug the board during a write and check the error message, and confirm that the flashed board starts and connects over BLE. Erase-all has returned ROM error `0x06` at `FLASH_BEGIN` on a tested CH340 board; report whether it succeeds on the board you use. Name the board and USB chip you used.
- Note the board model, radio module, frequency, spreading factor, bandwidth, and distance used.

In debug builds, the chat screen has a "Force LoRa" toggle that sends over LoRa even when a mesh route exists. This is useful when testing with two phones that are close together.

## Pull request checklist

Include:

- What changed and why.
- The commands or checks you ran and their results.
- Screenshots for visible UI changes, if helpful.
- Android device/OS and hardware details for device-specific checks.
- Any effect on BLE/LoRa compatibility, QR payload version, storage format, existing user data, or the bundled firmware image.
- Any change to what is encrypted, what is visible over the air, or what is stored on the device.
- Clear note when hardware testing was not possible.

Do not include passwords, private keys, personally identifying test data, or unrelated binary files. A change to `assets/firmware/firmware_merged.bin` is expected only in a pull request that says why. Submit work through a branch and pull request rather than pushing directly to the main branch.

## Documentation

The README describes the behavior of routing, storage, encryption, the BLE/LoRa protocol, and the flasher. If your change alters any of that, update the README in the same pull request, including its tables and diagrams. Protocol changes also need matching documentation in the firmware repository.

## License

By submitting a contribution, you confirm that you have the right to share it under this repository's GNU General Public License version 3. The app repository's license is `GPL-3.0-only`; third-party dependencies and assets retain their own licenses. When adding a dependency, check that its license is compatible with GPL-3.0-only and note it in the pull request. New source files should start with the line `// SPDX-License-Identifier: GPL-3.0-only`. Do not edit the `LICENSE` file.
