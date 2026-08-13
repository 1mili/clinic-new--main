// SPDX-FileCopyrightText: 2026 Ines Mansouri and Nouha Mili
// SPDX-FileCopyrightText: 2026 Contributors to CoClinic
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:just_audio/just_audio.dart';

class UserMediaManager {
  factory UserMediaManager() {
    return _instance;
  }

  UserMediaManager._internal();

  static final UserMediaManager _instance = UserMediaManager._internal();

  AudioPlayer? _assetsAudioPlayer;

  Future<void> startRingingTone() async {
    const path = 'assets/sounds/phone.ogg';
    final player = _assetsAudioPlayer = AudioPlayer();
    player.setAsset(path);
    player.play();

    return;
  }

  Future<void> stopRingingTone() async {
    await _assetsAudioPlayer?.stop();
    _assetsAudioPlayer = null;
    return;
  }
}

