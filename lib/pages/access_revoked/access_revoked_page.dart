// SPDX-FileCopyrightText: 2026 Ines Mansouri and Nouha Mili
// SPDX-FileCopyrightText: 2026 Contributors to CoClinic
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:coclinic/l10n/l10n.dart';
import 'package:coclinic/widgets/layouts/login_scaffold.dart';
import 'package:coclinic/widgets/matrix.dart';
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

class AccessRevokedPage extends StatefulWidget {
  const AccessRevokedPage({super.key});

  @override
  State<AccessRevokedPage> createState() => _AccessRevokedPageState();
}

class _AccessRevokedPageState extends State<AccessRevokedPage> {
  bool _loggingOut = false;

  Future<void> _logoutAndClose() async {
    if (_loggingOut) return;
    setState(() => _loggingOut = true);

    final matrix = Matrix.of(context);

    await matrix.logoutActiveClient();

    matrix.clearLoginClientCandidate();

    if (mounted) context.go('/');
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final l10n = L10n.of(context);

    return LoginScaffold(
      appBar: AppBar(
        title: Text(l10n.accessDeniedByAdmin),
        centerTitle: true,
        automaticallyImplyLeading: false,
      ),
      body: Center(
        child: Padding(
          padding: const EdgeInsets.all(32.0),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(
                Icons.block_rounded,
                size: 80,
                color: theme.colorScheme.error,
              ),
              const SizedBox(height: 24),
              Text(
                l10n.accessDeniedByAdmin,
                style: theme.textTheme.headlineMedium?.copyWith(
                  color: theme.colorScheme.error,
                ),
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 16),
              Text(
                l10n.accessDeniedByAdminDescription,
                style: theme.textTheme.bodyLarge?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 32),
              _loggingOut
                  ? const CircularProgressIndicator.adaptive()
                  : OutlinedButton.icon(
                      onPressed: _logoutAndClose,
                      icon: const Icon(Icons.arrow_back),
                      label: Text(l10n.close),
                    ),
            ],
          ),
        ),
      ),
    );
  }
}
