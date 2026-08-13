<!--
SPDX-FileCopyrightText: 2026 Ines Mansouri and Nouha Mili
SPDX-FileCopyrightText: 2026 Contributors to CoClinic

SPDX-License-Identifier: AGPL-3.0-or-later
-->

![CoClinic logo](assets/logo/img/logo.png)

**CoClinic** is an open source, nonprofit clinic communication platform built on
[[Matrix](https://matrix.org)] and written in [Flutter](https://flutter.dev).
It is a fork of [FluffyChat](https://github.com/krille-chan/FluffyChat) that
adds a private patient-consultation workflow on top of the full Matrix
messaging experience.

# Features

- 🩺 **Patient consultations** - create an end-to-end encrypted group chat per
  patient and invite the approved staff team
- ✅ **Approval flow** - new users register and wait for admin approval before
  they can access the clinic
- 🖥️ **LAN admin server** - a standalone server (`scripts/lan_server.dart`)
  plus an in-app admin page for managing the clinic on your local network
- 📩 Send all kinds of messages, images and files
- 🎙️ Voice messages
- 📍 Location sharing
- 🔔 Push notifications
- 💬 Unlimited private and public group chats
- 🛠️ Feature rich group moderation including all Matrix features
- 🌙 Dark mode and 🎨 Material You design
- 🔐 End to end encryption and encrypted chat backup
- 😀 Emoji verification & cross signing
- 🔄 Compatible with Element, Nheko, NeoChat and all other Matrix apps

... and much more.

# Architecture

- `lib/pages/patient_consultation/` - the patient consultation module
- `lib/pages/admin/` - clinic administration
- `lib/pages/register/`, `lib/pages/access_pending/`,
  `lib/pages/access_revoked/` - the registration & approval flow
- `lib/utils/local_lan_server.dart` - client API for the LAN server
- `lib/utils/matrix_sdk_extensions/` - approved contacts and patient group
  chat helpers
- `lib/config/app_config.dart` - clinic identity, homeserver and LAN defaults
- `scripts/lan_server.dart` - the standalone LAN server (source in
  `scripts/`, compiled with `dart compile exe`)

# How to build

1. To build CoClinic you need [Flutter](https://flutter.dev) and
   [Rust](https://www.rust-lang.org/tools/install)

2. Clone the repo:

```
git clone <your-clinic-repo-url>/coclinic.git
cd coclinic
```

3. Choose your target platform below and enable support for it.
3.1 If you want, enable Googles Firebase Cloud Messaging:

`./scripts/add-firebase-messaging.sh`

4. Debug with: `flutter run`

### Android

* Build with: `flutter build apk`

### iOS / iPadOS

* Have a Mac with Xcode installed, and set up for Xcode-managed app signing
* Run `./scripts/build-ios.sh`

### Web

* Build with:
```bash
./scripts/prepare-web.sh # To install Vodozemac
flutter build web --release
```

* Optionally configure by serving a `config.json` at the same path as
  CoClinic. An example can be found at `config.sample.json`. All values there
  are optional. **Please only change the values you really need**. If you e.g.
  only want to change the default homeserver, then only modify the
  `defaultHomeserver` key.

### Desktop (Linux, Windows, macOS)

* Enable Desktop support in Flutter: https://flutter.dev/desktop

#### Install custom dependencies (Linux)

```bash
sudo apt install libjsoncpp1 libsecret-1-dev libsecret-1-0 librhash0 libwebkit2gtk-4.0-dev lld
```

* Build with one of these:
```bash
flutter build linux --release
flutter build windows --release
flutter build macos --release
```

## How to run integration tests

You need to have docker installed locally! Run the preparation script before every test run:

```sh
./scripts/prepare_integration_test.sh
```

Then run all tests with:

```sh
flutter test integration_test/mobile_test.dart
```

# License

This project is licensed under the
[AGPL-3.0-or-later](LICENSE) license.
