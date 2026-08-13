// SPDX-FileCopyrightText: 2026 Ines Mansouri and Nouha Mili
// SPDX-FileCopyrightText: 2026 Contributors to CoClinic
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';

import 'package:coclinic/config/app_config.dart';
import 'package:coclinic/l10n/l10n.dart';
import 'package:coclinic/utils/matrix_sdk_extensions/approved_contacts.dart';
import 'package:coclinic/widgets/avatar.dart';
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:matrix/matrix.dart';

/// Shows every app user as a tappable avatar card (Messenger-style).
/// Tapping a contact opens a 1-on-1 private chat with them immediately —
/// every user is connected to every other user.
class ApprovedContactsSection extends StatefulWidget {
  final Client client;
  final void Function(Profile profile) onOpenChat;

  const ApprovedContactsSection({
    super.key,
    required this.client,
    required this.onOpenChat,
  });

  @override
  State<ApprovedContactsSection> createState() =>
      _ApprovedContactsSectionState();
}

class _ApprovedContactsSectionState extends State<ApprovedContactsSection> {
  List<Profile> _contacts = [];
  bool _loading = true;
  DateTime? _lastLoad;

  @override
  void initState() {
    super.initState();
    _load();
    final defaultRoom = widget.client.getRoomByAlias(
      AppConfig.defaultRoomAlias,
    );
    if (defaultRoom != null && defaultRoom.membership == Membership.join) {
      // Ensure the local member list is complete so new users show up.
      unawaited(
        defaultRoom.requestParticipants().then((_) => _load()),
      );
    }
  }

  @override
  void didUpdateWidget(covariant ApprovedContactsSection oldWidget) {
    super.didUpdateWidget(oldWidget);
    // The chat list rebuilds on every sync; reload the (throttled) contact
    // list so newly registered users appear without a full restart.
    _load();
  }

  /// Reloads the contact list. Throttled to avoid hammering the user
  /// directory endpoint on frequent sync rebuilds.
  Future<void> _load() async {
    final now = DateTime.now();
    if (_lastLoad != null &&
        now.difference(_lastLoad!) < const Duration(seconds: 30)) {
      return;
    }
    _lastLoad = now;
    final contacts = await getAllAppContacts(widget.client);
    if (!mounted) return;
    setState(() {
      _contacts = contacts;
      _loading = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final contacts = _contacts;
    if (_loading || contacts.isEmpty) return const SizedBox.shrink();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 8, 0),
          child: Row(
            children: [
              Icon(
                Icons.people_alt_outlined,
                size: 18,
                color: theme.colorScheme.onSurfaceVariant,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  L10n.of(context).contacts,
                  style: theme.textTheme.titleSmall?.copyWith(
                    color: theme.colorScheme.onSurface,
                  ),
                ),
              ),
              IconButton(
                icon: const Icon(Icons.medical_services_outlined),
                tooltip: L10n.of(context).createPatientGroupChat,
                visualDensity: VisualDensity.compact,
                onPressed: () => context.go('/rooms/patientconsultation'),
              ),
            ],
          ),
        ),
        SizedBox(
          height: 106,
          child: ListView.builder(
            padding: const EdgeInsets.symmetric(horizontal: 8),
            scrollDirection: Axis.horizontal,
            itemCount: contacts.length,
            itemBuilder: (context, i) {
              final contact = contacts[i];
              final displayname =
                  contact.displayName ??
                  contact.userId.localpart ??
                  contact.userId;
              return InkWell(
                onTap: () => widget.onOpenChat(contact),
                borderRadius: BorderRadius.circular(12),
                child: SizedBox(
                  width: 84,
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const SizedBox(height: 8),
                      Avatar(
                        mxContent: contact.avatarUrl,
                        name: displayname,
                        presenceUserId: contact.userId,
                      ),
                      Padding(
                        padding: const EdgeInsets.all(8.0),
                        child: Text(
                          displayname,
                          maxLines: 2,
                          textAlign: TextAlign.center,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontSize: 12),
                        ),
                      ),
                    ],
                  ),
                ),
              );
            },
          ),
        ),
      ],
    );
  }
}
