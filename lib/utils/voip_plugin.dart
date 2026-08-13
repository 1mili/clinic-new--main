// SPDX-FileCopyrightText: 2026 Ines Mansouri and Nouha Mili
// SPDX-FileCopyrightText: 2026 Contributors to CoClinic
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:core';

import 'package:coclinic/pages/dialer/dialer.dart';
import 'package:coclinic/utils/platform_infos.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_foreground_task/flutter_foreground_task.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart' as webrtc_impl;
import 'package:matrix/matrix.dart';
import 'package:webrtc_interface/webrtc_interface.dart' hide Navigator;

import '../../utils/voip/user_media_manager.dart';
import '../widgets/fluffy_chat_app.dart';
import '../widgets/matrix.dart';

class SafeMediaDevices implements MediaDevices {
  final MediaDevices _delegate;
  SafeMediaDevices(this._delegate);

  @override
  Future<MediaStream> getUserMedia(Map<String, dynamic> mediaConstraints) async {
    final safe = <String, dynamic>{
      'audio': true,
      'video': mediaConstraints['video'] != false ? true : false,
    };
    return _delegate.getUserMedia(safe);
  }

  @override
  Future<MediaStream> getDisplayMedia(Map<String, dynamic> mediaConstraints) async {
    final safe = Map<String, dynamic>.from(mediaConstraints);
    return _delegate.getDisplayMedia(safe);
  }

  @override
  Future<List<dynamic>> getSources() => _delegate.getSources();

  @override
  Future<List<MediaDeviceInfo>> enumerateDevices() => _delegate.enumerateDevices();

  @override
  MediaTrackSupportedConstraints getSupportedConstraints() =>
      _delegate.getSupportedConstraints();

  @override
  Function(dynamic event)? get ondevicechange => _delegate.ondevicechange;

  @override
  set ondevicechange(Function(dynamic event)? listener) {
    _delegate.ondevicechange = listener;
  }

  @override
  Future<MediaDeviceInfo> selectAudioOutput([AudioOutputOptions? options]) =>
      _delegate.selectAudioOutput(options);
}

class VoipPlugin with WidgetsBindingObserver implements WebRTCDelegate {
  final MatrixState matrix;
  Client get client => matrix.client;
  VoipPlugin(this.matrix) {
    voip = VoIP(client, this);
    if (!kIsWeb) {
      final wb = WidgetsBinding.instance;
      wb.addObserver(this);
      didChangeAppLifecycleState(wb.lifecycleState);
    }
  }
  bool background = false;
  bool speakerOn = false;
  late VoIP voip;
  OverlayEntry? overlayEntry;
  BuildContext? context;

  @override
  void didChangeAppLifecycleState(AppLifecycleState? state) {
    background =
        (state == AppLifecycleState.detached ||
        state == AppLifecycleState.paused);
  }

  BuildContext? get overlayContext {
    final ctx = context;
    if (ctx != null && ctx.mounted) return ctx;
    final rootContext =
        CoClinicApp.router.routerDelegate.navigatorKey.currentContext;
    if (rootContext != null && rootContext.mounted) return rootContext;
    return null;
  }

  void addCallingOverlay(String callId, CallSession call) {
    final context = overlayContext;
    if (context == null) {
      Logs().e('[VOIP] addCallingOverlay: No valid overlay context available');
      return;
    }

    if (overlayEntry != null) {
      Logs().e('[VOIP] addCallingOverlay: The call session already exists?');
      overlayEntry!.remove();
    }

    overlayEntry = OverlayEntry(
      builder: (_) => Calling(
        context: context,
        client: client,
        callId: callId,
        call: call,
        onClear: () {
          overlayEntry?.remove();
          overlayEntry = null;
        },
      ),
    );
    try {
      Overlay.of(context, rootOverlay: true).insert(overlayEntry!);
    } catch (e, s) {
      Logs().e('[VOIP] Failed to insert calling overlay', e, s);
      overlayEntry = null;
    }
  }

  @override
  MediaDevices get mediaDevices =>
      SafeMediaDevices(webrtc_impl.navigator.mediaDevices);

  @override
  bool get isWeb => kIsWeb;

  @override
  Future<RTCPeerConnection> createPeerConnection(
    Map<String, dynamic> configuration, [
    Map<String, dynamic> constraints = const {},
  ]) {
    final iceServers = configuration['iceServers'];
    if (iceServers == null || (iceServers is List && iceServers.isEmpty)) {
      configuration['iceServers'] = [
        {'urls': 'stun:stun.l.google.com:19302'},
      ];
    }
    return webrtc_impl.createPeerConnection(configuration, constraints);
  }

  Future<bool> get hasCallingAccount async => false;

  @override
  Future<void> playRingtone() async {
    if (!background && !await hasCallingAccount) {
      try {
        await UserMediaManager().startRingingTone();
      } catch (_) {}
    }
  }

  @override
  Future<void> stopRingtone() async {
    if (!background && !await hasCallingAccount) {
      try {
        await UserMediaManager().stopRingingTone();
      } catch (_) {}
    }
  }

  @override
  Future<void> handleNewCall(CallSession call) async {
    if (PlatformInfos.isAndroid) {
      try {
        final wasForeground = await FlutterForegroundTask.isAppOnForeground;

        await matrix.store.setString(
          'wasForeground',
          wasForeground == true ? 'true' : 'false',
        );
        FlutterForegroundTask.setOnLockScreenVisibility(true);
        FlutterForegroundTask.wakeUpScreen();
        FlutterForegroundTask.launchApp();
      } catch (e) {
        Logs().e('VOIP foreground failed $e');
      }
      // use fallback flutter call pages for outgoing and video calls.
      addCallingOverlay(call.callId, call);
    } else {
      addCallingOverlay(call.callId, call);
    }
  }

  @override
  Future<void> handleCallEnded(CallSession session) async {
    if (overlayEntry != null) {
      overlayEntry!.remove();
      overlayEntry = null;
      if (PlatformInfos.isAndroid) {
        FlutterForegroundTask.setOnLockScreenVisibility(false);
        FlutterForegroundTask.stopService();
        final wasForeground = matrix.store.getString('wasForeground');
        if (wasForeground == 'false') FlutterForegroundTask.minimizeApp();
      }
    }
  }

  @override
  Future<void> handleGroupCallEnded(GroupCallSession groupCall) async {
    // TODO: implement handleGroupCallEnded
  }

  @override
  Future<void> handleNewGroupCall(GroupCallSession groupCall) async {
    // TODO: implement handleNewGroupCall
    return;
  }

  @override
  // TODO: implement canHandleNewCall
  bool get canHandleNewCall =>
      voip.currentCID == null && voip.currentGroupCID == null;

  @override
  Future<void> handleMissedCall(CallSession session) async {
    // TODO: implement handleMissedCall
    return;
  }

  @override
  // TODO: implement keyProvider
  EncryptionKeyProvider? get keyProvider {
    // TODO: Implement me
    return null;
  }

  @override
  Future<void> registerListeners(CallSession session) async {
    // TODO: Implement me
    return;
  }
}

