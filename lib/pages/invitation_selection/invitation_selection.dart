// SPDX-FileCopyrightText: 2026 Ines Mansouri and Nouha Mili
// SPDX-FileCopyrightText: 2026 Contributors to CoClinic
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';

import 'package:coclinic/l10n/l10n.dart';
import 'package:coclinic/pages/invitation_selection/invitation_selection_view.dart';
import 'package:coclinic/utils/access_control.dart';
import 'package:coclinic/widgets/future_loading_dialog.dart';
import 'package:coclinic/widgets/matrix.dart';
import 'package:flutter/material.dart';
import 'package:matrix/matrix.dart';

import '../../utils/localized_exception_extension.dart';

class InvitationSelection extends StatefulWidget {
  final String roomId;
  const InvitationSelection({super.key, required this.roomId});

  @override
  InvitationSelectionController createState() =>
      InvitationSelectionController();
}

class InvitationSelectionController extends State<InvitationSelection> {
  TextEditingController controller = TextEditingController();
  late String currentSearchTerm;
  bool loading = false;
  List<Profile> foundProfiles = [];
  Timer? coolDown;

  String? get roomId => widget.roomId;

  Future<List<User>> getContacts(BuildContext context) async {
    final client = Matrix.of(context).client;
    final room = client.getRoomById(roomId!)!;

    final participants = (room.summary.mJoinedMemberCount ?? 0) > 100
        ? room.getParticipants()
        : await room.requestParticipants();
    participants.removeWhere(
      (u) => ![Membership.join, Membership.invite].contains(u.membership),
    );
    final contacts = client.rooms
        .where((r) => r.isDirectChat)
        .map((r) => r.unsafeGetUserFromMemoryOrFallback(r.directChatMatrixID!))
        .toList();
    contacts.sort(
      (a, b) => a.calcDisplayname().toLowerCase().compareTo(
        b.calcDisplayname().toLowerCase(),
      ),
    );
    return contacts;
  }

  Future<void> inviteAction(
    BuildContext context,
    String id,
    String displayname,
  ) async {
    final l10n = L10n.of(context);
    final scaffoldMessenger = ScaffoldMessenger.of(context);
    final room = Matrix.of(context).client.getRoomById(roomId!)!;

    final success = await showFutureLoadingDialog(
      context: context,
      future: () => room.invite(id),
    );
    if (success.error == null) {
      if (!context.mounted) return;
      scaffoldMessenger.showSnackBar(
        SnackBar(content: Text(l10n.contactHasBeenInvitedToTheGroup)),
      );
    }
  }

  void searchUserWithCoolDown(String text) {
    coolDown?.cancel();
    coolDown = Timer(
      const Duration(milliseconds: 500),
      () => searchUser(context, text),
    );
  }

  Future<void> searchUser(BuildContext context, String text) async {
    coolDown?.cancel();
    if (text.isEmpty) {
      setState(() => foundProfiles = []);
    }
    currentSearchTerm = text;
    if (currentSearchTerm.isEmpty) return;
    if (loading) return;
    setState(() => loading = true);

    final matrix = Matrix.of(context);
    final currentUserId = matrix.client.userID;

    // Search the local approved-user directory.
    final localResults = AccessControl.searchLocalDirectory(
      text,
      currentUserId: currentUserId,
    );

    // Also try the server directory.
    var serverResults = <Profile>[];
    try {
      final response = await matrix.client.searchUserDirectory(
        text,
        limit: 10,
      );
      serverResults = response.results;
    } catch (e) {
      if (!context.mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(e.toLocalizedString(context))),
      );
    } finally {
      setState(() => loading = false);
    }

    // Merge, deduplicate by userId.
    final seen = <String>{};
    final merged = <Profile>[];
    for (final profile in [...localResults, ...serverResults]) {
      if (seen.add(profile.userId)) {
        merged.add(profile);
      }
    }

    // If the search term is a valid Matrix ID not in results, add it.
    if (text.isValidMatrixId &&
        merged.indexWhere((profile) => text == profile.userId) == -1) {
      merged.add(Profile.fromJson({'user_id': text}));
    }

    setState(() => foundProfiles = merged);
  }

  @override
  Widget build(BuildContext context) => InvitationSelectionView(this);
}

