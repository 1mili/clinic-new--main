// SPDX-FileCopyrightText: 2026 Ines Mansouri and Nouha Mili
// SPDX-FileCopyrightText: 2026 Contributors to CoClinic
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';

import 'package:coclinic/l10n/l10n.dart';
import 'package:coclinic/pages/patient_consultation/patient_consultation_view.dart';
import 'package:coclinic/utils/matrix_sdk_extensions/approved_contacts.dart';
import 'package:coclinic/utils/matrix_sdk_extensions/patient_group_chat.dart';
import 'package:coclinic/widgets/matrix.dart';
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:matrix/matrix.dart';

class PatientConsultation extends StatefulWidget {
  const PatientConsultation({super.key});

  @override
  PatientConsultationController createState() =>
      PatientConsultationController();
}

class PatientConsultationController extends State<PatientConsultation> {
  final TextEditingController patientIdController = TextEditingController();
  final TextEditingController teamSearchController = TextEditingController();
  final FocusNode patientIdFocus = FocusNode();

  Timer? _searchCoolDown;
  static const Duration _coolDown = Duration(milliseconds: 500);

  List<Profile> approvedContacts = [];
  List<Profile> foundStaffMembers = [];
  final List<String> selectedStaffIds = [];
  bool staffSearching = false;

  bool loading = false;
  String? patientError;

  /// Builds the room title from the entered Patient ID, e.g. "1024"
  /// becomes "Patient #1024".
  String buildPatientRoomName(String input) => patientRoomNameFor(input);

  @override
  void initState() {
    super.initState();
    patientIdController.addListener(_onPatientIdChanged);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final client = Matrix.of(context).client;
      setState(() {
        approvedContacts = getApprovedContacts(client);
        foundStaffMembers = List.of(approvedContacts);
      });
    });
  }

  void _onPatientIdChanged() {
    if (mounted) setState(() {});
  }

  void searchStaffMembers(String text) {
    _searchCoolDown?.cancel();
    final query = text.trim().toLowerCase();
    if (query.isEmpty) {
      setState(() {
        foundStaffMembers = List.of(approvedContacts);
        staffSearching = false;
      });
      return;
    }

    setState(() => staffSearching = true);
    _searchCoolDown = Timer(_coolDown, () async {
      final client = Matrix.of(context).client;
      final localResults = approvedContacts
          .where((p) {
            final haystack = '${p.userId} ${p.displayName ?? ''}'
                .toLowerCase();
            return haystack.contains(query);
          })
          .toList();

      var serverResults = <Profile>[];
      try {
        final result = await client.searchUserDirectory(text, limit: 10);
        serverResults = result.results
            .where((p) => !selectedStaffIds.contains(p.userId))
            .toList();
      } catch (e) {
        Logs().w('[PatientConsultation] Server search failed, using local', e);
      }

      final seen = <String>{};
      final merged = <Profile>[];
      for (final profile in [...localResults, ...serverResults]) {
        if (seen.add(profile.userId)) merged.add(profile);
      }
      if (!mounted) return;
      setState(() {
        foundStaffMembers = merged;
        staffSearching = false;
      });
    });
  }

  void toggleStaffMember(String userId) {
    setState(() {
      if (selectedStaffIds.contains(userId)) {
        selectedStaffIds.remove(userId);
      } else {
        selectedStaffIds.add(userId);
      }
    });
  }

  void removeStaffMember(String userId) {
    setState(() => selectedStaffIds.remove(userId));
  }

  Future<void> startConsultation() async {
    final patientId = patientIdController.text.trim();
    if (patientId.isEmpty) {
      setState(() => patientError = L10n.of(context).invalidPatientId);
      return;
    }

    final roomName = buildPatientRoomName(patientId);
    setState(() {
      loading = true;
      patientError = null;
    });

    try {
      final client = Matrix.of(context).client;
      final inviteIds = selectedStaffIds
          .where((id) => id != client.userID)
          .toList();
      // If the Patient ID is a full Matrix ID of an approved user, include it.
      if (patientId.isValidMatrixId &&
          patientId.sigil == '@' &&
          !inviteIds.contains(patientId)) {
        inviteIds.add(patientId);
      }

      final result = await createPatientGroupChat(
        client,
        roomName: roomName,
        inviteIds: inviteIds,
      );
      if (!mounted) return;

      final roomId = result.roomId;
      if (roomId == null) {
        setState(() {
          patientError = result.warning ?? 'Failed to create group chat';
          loading = false;
        });
        return;
      }

      final room = client.getRoomById(roomId);
      if (room != null) {
        try {
          await room.enableEncryption();
        } catch (e, s) {
          debugPrint('PatientConsultation enableEncryption failed:\n$e\n$s');
        }
      }

      if (!mounted) return;
      final messenger = ScaffoldMessenger.of(context);
      messenger.showSnackBar(
        SnackBar(
          showCloseIcon: true,
          duration: const Duration(seconds: 6),
          content: Text(L10n.of(context).patientGroupCreated),
        ),
      );
      final warning = result.warning;
      if (warning != null) {
        messenger.showSnackBar(
          SnackBar(
            showCloseIcon: true,
            duration: const Duration(seconds: 8),
            content: Text(warning),
          ),
        );
      }
      if (mounted) context.go('/rooms/$roomId');
    } catch (e, s) {
      debugPrint('PatientConsultation createRoom failed:\n$e\n$s');
      if (!mounted) return;
      setState(() {
        patientError = e.toString();
        loading = false;
      });
    }
  }

  @override
  void dispose() {
    patientIdController.dispose();
    teamSearchController.dispose();
    patientIdFocus.dispose();
    _searchCoolDown?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => PatientConsultationView(this);
}
