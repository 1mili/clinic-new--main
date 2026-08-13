// SPDX-FileCopyrightText: 2026 Ines Mansouri and Nouha Mili
// SPDX-FileCopyrightText: 2026 Contributors to CoClinic
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:coclinic/l10n/l10n.dart';
import 'package:coclinic/pages/patient_consultation/patient_consultation.dart';
import 'package:coclinic/widgets/avatar.dart';
import 'package:coclinic/widgets/layouts/max_width_body.dart';
import 'package:flutter/material.dart';
import 'package:matrix/matrix.dart';

class PatientConsultationView extends StatelessWidget {
  final PatientConsultationController controller;

  const PatientConsultationView(this.controller, {super.key});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final l10n = L10n.of(context);

    return Scaffold(
      appBar: AppBar(
        scrolledUnderElevation: 0,
        leading: const Center(child: BackButton()),
        title: Text(l10n.createPatientGroupChat),
        backgroundColor: theme.scaffoldBackgroundColor,
      ),
      body: MaxWidthBody(
        withScrolling: true,
        innerPadding: const EdgeInsets.symmetric(vertical: 8),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16.0),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _buildSectionTitle(l10n.enterPatientId, theme),
              const SizedBox(height: 8),
              TextField(
                controller: controller.patientIdController,
                focusNode: controller.patientIdFocus,
                decoration: InputDecoration(
                  hintText: l10n.patientIdExample,
                  filled: true,
                  fillColor: theme.colorScheme.secondaryContainer,
                  border: OutlineInputBorder(
                    borderSide: BorderSide.none,
                    borderRadius: BorderRadius.circular(99),
                  ),
                  hintStyle: TextStyle(
                    color: theme.colorScheme.onPrimaryContainer,
                    fontWeight: FontWeight.normal,
                  ),
                  prefixIcon: const Icon(Icons.badge_outlined),
                  suffixIcon:
                      controller.patientIdController.text.isEmpty
                          ? null
                          : IconButton(
                              icon: const Icon(Icons.clear_outlined),
                              onPressed: controller.patientIdController.clear,
                            ),
                ),
              ),
              ValueListenableBuilder(
                valueListenable: controller.patientIdController,
                builder: (context, value, _) {
                  final roomName = controller.buildPatientRoomName(
                    value.text,
                  );
                  if (roomName.isEmpty) return const SizedBox.shrink();
                  return Padding(
                    padding: const EdgeInsets.only(top: 8),
                    child: Text(
                      l10n.roomNamePreview(roomName),
                      style: TextStyle(
                        color: theme.colorScheme.secondary,
                        fontSize: 12,
                      ),
                    ),
                  );
                },
              ),
              if (controller.patientError != null) ...[
                const SizedBox(height: 8),
                Text(
                  controller.patientError!,
                  style: TextStyle(
                    color: theme.colorScheme.error,
                    fontSize: 12,
                  ),
                ),
              ],
              const SizedBox(height: 24),
              _buildSectionTitle(l10n.selectApprovedUsers, theme),
              const SizedBox(height: 8),
              TextField(
                controller: controller.teamSearchController,
                onChanged: controller.searchStaffMembers,
                decoration: InputDecoration(
                  hintText: l10n.searchForUsers,
                  filled: true,
                  fillColor: theme.colorScheme.secondaryContainer,
                  border: OutlineInputBorder(
                    borderSide: BorderSide.none,
                    borderRadius: BorderRadius.circular(99),
                  ),
                  hintStyle: TextStyle(
                    color: theme.colorScheme.onPrimaryContainer,
                    fontWeight: FontWeight.normal,
                  ),
                  prefixIcon: controller.staffSearching
                      ? const Padding(
                          padding: EdgeInsets.all(10.0),
                          child: SizedBox.square(
                            dimension: 24,
                            child: CircularProgressIndicator.adaptive(
                              strokeWidth: 1,
                            ),
                          ),
                        )
                      : const Icon(Icons.search_outlined),
                ),
              ),
              if (controller.selectedStaffIds.isNotEmpty) ...[
                const SizedBox(height: 12),
                Wrap(
                  spacing: 8,
                  runSpacing: 4,
                  children: controller.selectedStaffIds.map((userId) {
                    final localpart = userId.localpart ?? userId;
                    return Chip(
                      avatar: Avatar(
                        name: localpart,
                        size: 18,
                      ),
                      label: Text(
                        localpart,
                        style: const TextStyle(fontSize: 12),
                      ),
                      deleteIcon: const Icon(Icons.close, size: 16),
                      onDeleted: () => controller.removeStaffMember(userId),
                    );
                  }).toList(),
                ),
              ],
              if (controller.foundStaffMembers.isNotEmpty) ...[
                const SizedBox(height: 8),
                ...controller.foundStaffMembers.map(
                  (profile) =>
                      _buildStaffSearchResult(profile, controller, theme, l10n),
                ),
              ],
              const SizedBox(height: 24),
              SizedBox(
                width: double.infinity,
                height: 48,
                child: FilledButton(
                  onPressed: controller.loading
                      ? null
                      : controller.startConsultation,
                  child: controller.loading
                      ? const SizedBox.square(
                          dimension: 24,
                          child: CircularProgressIndicator.adaptive(
                            strokeWidth: 2,
                          ),
                        )
                      : Text(l10n.createPatientGroupChat),
                ),
              ),
              const SizedBox(height: 16),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildSectionTitle(String text, ThemeData theme) {
    return Text(
      text,
      style: TextStyle(
        fontSize: 14,
        fontWeight: FontWeight.w600,
        color: theme.colorScheme.onSurface,
      ),
    );
  }

  Widget _buildStaffSearchResult(
    Profile profile,
    PatientConsultationController controller,
    ThemeData theme,
    L10n l10n,
  ) {
    final displayname = profile.displayName ??
        profile.userId.localpart ??
        profile.userId;
    final isSelected = controller.selectedStaffIds.contains(profile.userId);

    return ListTile(
      dense: true,
      leading: Avatar(
        name: displayname,
        mxContent: profile.avatarUrl,
        presenceUserId: profile.userId,
        size: 32,
      ),
      title: Text(
        displayname,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: const TextStyle(fontSize: 14),
      ),
      subtitle: Text(
        profile.userId.localpart ?? profile.userId,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(
          color: theme.colorScheme.secondary,
          fontSize: 12,
        ),
      ),
      trailing: IconButton(
        icon: Icon(
          isSelected ? Icons.check_circle : Icons.add_circle_outline,
          color: isSelected ? theme.colorScheme.primary : null,
        ),
        onPressed: () => controller.toggleStaffMember(profile.userId),
      ),
      onTap: () => controller.toggleStaffMember(profile.userId),
    );
  }
}
