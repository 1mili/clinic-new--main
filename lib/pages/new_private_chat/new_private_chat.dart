// SPDX-FileCopyrightText: 2026 Ines Mansouri and Nouha Mili
// SPDX-FileCopyrightText: 2026 Contributors to CoClinic
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';

import 'package:coclinic/l10n/l10n.dart';
import 'package:coclinic/pages/new_private_chat/new_private_chat_view.dart';
import 'package:coclinic/pages/new_private_chat/qr_scanner_modal.dart';
import 'package:coclinic/utils/access_control.dart';
import 'package:coclinic/utils/adaptive_bottom_sheet.dart';
import 'package:coclinic/utils/fluffy_share.dart';
import 'package:coclinic/utils/matrix_sdk_extensions/patient_group_chat.dart';
import 'package:coclinic/utils/platform_infos.dart';
import 'package:coclinic/utils/url_launcher.dart';
import 'package:coclinic/widgets/matrix.dart';
import 'package:device_info_plus/device_info_plus.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:go_router/go_router.dart';
import 'package:matrix/matrix.dart';

import '../../widgets/adaptive_dialogs/user_dialog.dart';

class NewPrivateChat extends StatefulWidget {
  final String? deeplink;
  const NewPrivateChat({super.key, required this.deeplink});

  @override
  NewPrivateChatController createState() => NewPrivateChatController();
}

class NewPrivateChatController extends State<NewPrivateChat> {
  final TextEditingController controller = TextEditingController();
  final TextEditingController patientController = TextEditingController();
  final FocusNode textFieldFocus = FocusNode();
  final FocusNode patientTextFieldFocus = FocusNode();

  Future<List<Profile>>? searchResponse;

  Timer? _searchCoolDown;

  static const Duration _coolDown = Duration(milliseconds: 500);

  @override
  void initState() {
    super.initState();

    patientController.addListener(_onPatientInputChanged);

    final deeplink = widget.deeplink;
    if (deeplink != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        UrlLauncher(context, deeplink).openMatrixToUrl();
      });
    }
  }

  void _onPatientInputChanged() {
    if (mounted) setState(() {});
  }

  Future<void> searchUsers([String? input]) async {
    final searchTerm = input ?? controller.text;
    if (searchTerm.isEmpty) {
      _searchCoolDown?.cancel();
      setState(() {
        searchResponse = _searchCoolDown = null;
      });
      return;
    }

    _searchCoolDown?.cancel();
    _searchCoolDown = Timer(_coolDown, () {
      setState(() {
        searchResponse = _searchUser(searchTerm);
      });
    });
  }

  Future<List<Profile>> _searchUser(String searchTerm) async {
    final client = Matrix.of(context).client;
    final currentUserId = client.userID;

    // Search the local approved-user directory first.
    final localResults = AccessControl.searchLocalDirectory(
      searchTerm,
      currentUserId: currentUserId,
    );

    // Also try the server directory (may fail in offline mode).
    var serverResults = <Profile>[];
    try {
      final result = await client.searchUserDirectory(searchTerm);
      serverResults = result.results;
    } catch (e) {
      Logs().w('[NewPrivateChat] Server search failed, using local only', e);
    }

    // Merge results, deduplicating by userId.
    final seen = <String>{};
    final merged = <Profile>[];
    for (final profile in [...localResults, ...serverResults]) {
      if (seen.add(profile.userId)) {
        merged.add(profile);
      }
    }

    // If the search term is a valid Matrix ID and not in results, add it.
    if (searchTerm.isValidMatrixId &&
        searchTerm.sigil == '@' &&
        !merged.any((profile) => profile.userId == searchTerm)) {
      merged.add(Profile(userId: searchTerm));
    }

    return merged;
  }

  /// Opens (or creates) a chat for the patient identified by [input]
  /// (ID or name). Reuses an existing patient room if one with the same
  /// name is already joined, otherwise creates a new patient room.
  Future<void> openPatientChat([String? input]) async {
    final patientId = (input ?? patientController.text).trim();
    if (patientId.isEmpty) return;

    final l10n = L10n.of(context);
    final messenger = ScaffoldMessenger.of(context);
    final client = Matrix.of(context).client;
    final roomName = patientRoomNameFor(patientId);

    try {
      final result = await openOrCreatePatientRoom(
        client,
        roomName: roomName,
      );
      if (!mounted) return;

      final roomId = result.roomId;
      if (roomId == null) {
        messenger.showSnackBar(
          SnackBar(
            showCloseIcon: true,
            content: Text(result.warning ?? l10n.failedToOpenChat),
          ),
        );
        return;
      }

      context.go('/rooms/$roomId');
    } catch (e, s) {
      Logs().w('[NewPrivateChat] openPatientChat failed', e, s);
      if (!mounted) return;
      messenger.showSnackBar(
        SnackBar(
          showCloseIcon: true,
          content: Text('$patientId: $e'),
        ),
      );
    }
  }

  void inviteAction() => FluffyShare.shareInviteLink(context);

  Future<void> openScannerAction() async {
    final l10n = L10n.of(context);
    final scaffoldMessenger = ScaffoldMessenger.of(context);
    if (PlatformInfos.isAndroid) {
      final info = await DeviceInfoPlugin().androidInfo;
      if (!mounted) return;
      if (info.version.sdkInt < 21) {
        scaffoldMessenger.showSnackBar(
          SnackBar(content: Text(l10n.unsupportedAndroidVersionLong)),
        );
        return;
      }
    }
    if (!mounted) return;
    await showAdaptiveBottomSheet(
      context: context,
      builder: (_) => QrScannerModal(
        onScan: (link) => UrlLauncher(context, link).openMatrixToUrl(),
      ),
    );
  }

  Future<void> copyUserId() async {
    final scaffoldMessenger = ScaffoldMessenger.of(context);
    final l10n = L10n.of(context);
    await Clipboard.setData(
      ClipboardData(text: Matrix.of(context).client.userID!),
    );
    if (!mounted) return;
    scaffoldMessenger.showSnackBar(
      SnackBar(content: Text(l10n.copiedToClipboard)),
    );
  }

  void openUserModal(Profile profile) =>
      UserDialog.show(context: context, profile: profile);

  @override
  void dispose() {
    controller.dispose();
    patientController.dispose();
    textFieldFocus.dispose();
    patientTextFieldFocus.dispose();
    _searchCoolDown?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => NewPrivateChatView(this);
}

