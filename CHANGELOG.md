<!--
SPDX-FileCopyrightText: 2026 Ines Mansouri and Nouha Mili
SPDX-FileCopyrightText: 2026 Contributors to CoClinic

SPDX-License-Identifier: AGPL-3.0-or-later
-->

# Changelog

CoClinic is a fork of [FluffyChat](https://github.com/krille-chan/FluffyChat),
a Matrix client written in Flutter. It keeps all the upstream FluffyChat
features and adds a private clinic workflow on top of it.

## Unreleased

### Added
- Patient consultation module (`/rooms/patientconsultation`) to create
  per-patient, end-to-end encrypted group chats and invite approved staff
  members (`lib/pages/patient_consultation/`).
- LAN admin server with a standalone HTTPS/HTTP server
  (`scripts/lan_server.dart`) and a client API
  (`lib/utils/local_lan_server.dart`) used for clinic management.
- Admin page (`/rooms/settings/admin`) for managing clinic users and rooms.
- Registration and approval flow: new users register and wait for admin
  approval (`/access-pending`, `/access-revoked`), with the option to send
  approval emails (`lib/pages/register/`, `lib/pages/admin/`).
- Approved contacts and patient group chat helpers in the Matrix SDK
  extensions (`lib/utils/matrix_sdk_extensions/`).
- Configurable LAN server host setting persisted in `SharedPreferences`
  (falls back to the default clinic server IP).
- Web/native helpers: `config.sample.json` defaults, ISRG root certificates
  (`lib/config/isrg_x1.dart`, `lib/config/isrg_x2.dart`) and a local
  homeserver resolver for `coclinic.com` (`lib/config/app_config.dart`).

### Changed
- Default homeserver and deep-link branding from FluffyChat to CoClinic
  (`com.coclinic://chat/`, `matrix:` scheme, push app id `com.coclinic`).
- Admin credentials and default rooms are now clinic-specific
  (`@admin:coclinic.com`, `#general:coclinic.com`).
- README and CHANGELOG rewritten to describe CoClinic instead of upstream
  FluffyChat history.
- Project cleanup: removed committed build artifacts, logs and
  machine-specific configuration files (now covered by `.gitignore`).

### Fixed
- Homeserver resolution on LAN setups where the Matrix SDK dropped the
  configured port for `/.well-known` discovery.
- Web builds failing to accept self-signed LAN certificates by routing
  browsers over plain HTTP while native clients use HTTPS.

## 1.0.0 - 2026-08-07

Initial CoClinic release.

- First public release of the CoClinic fork based on FluffyChat.
- Introduces the clinic workflow: patient consultations, approved staff,
  admin approval of new users and a LAN management server.
- All upstream FluffyChat messaging features are retained: Matrix chat,
  end-to-end encryption, encrypted backups, VoIP calls, spaces, voice
  messages, push notifications, custom emotes and multi-account support.
