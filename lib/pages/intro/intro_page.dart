// SPDX-FileCopyrightText: 2026 Ines Mansouri and Nouha Mili
// SPDX-FileCopyrightText: 2026 Contributors to CoClinic
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:coclinic/config/app_config.dart';
import 'package:coclinic/config/setting_keys.dart';
import 'package:coclinic/l10n/l10n.dart';
import 'package:coclinic/pages/intro/flows/restore_backup_flow.dart';
import 'package:coclinic/utils/platform_infos.dart';
import 'package:coclinic/widgets/layouts/login_scaffold.dart';
import 'package:coclinic/widgets/matrix.dart';
import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher_string.dart';

class IntroPage extends StatefulWidget {
  final bool isLoading;
  final String? loggingInToHomeserver;
  final String? welcomeText;
  final VoidCallback login;
  final VoidCallback createAccount;

  const IntroPage({
    required this.isLoading,
    this.loggingInToHomeserver,
    super.key,
    this.welcomeText,
    required this.login,
    required this.createAccount,
  });

  @override
  State<IntroPage> createState() => _IntroPageState();
}

class _IntroPageState extends State<IntroPage> {

  void _showServerDialog(BuildContext context) {
    final defaultUrl = AppConfig.localHomeserverUrl;
    final controller = TextEditingController(
      text: defaultUrl.startsWith('https://') || defaultUrl.startsWith('http://')
          ? defaultUrl
          : 'https://$defaultUrl',
    );
    final lanHostController = TextEditingController(
      text: AppConfig.getLanServerHost(),
    );

    showDialog(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Server Settings'),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Set the Matrix homeserver address for your local network. '
                "Use your PC's LAN IP (e.g. https://${AppConfig.defaultLanServerHost}:${AppConfig.lanServerPort}) "
                'for mobile devices.',
                style: const TextStyle(fontSize: 13),
              ),
              const SizedBox(height: 16),
              TextField(
                controller: controller,
                decoration: InputDecoration(
                  labelText: 'Server Address',
                  hintText:
                      'https://${AppConfig.defaultLanServerHost}:${AppConfig.lanServerPort}',
                  border: const OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 16),
              const Text(
                'LAN Server IP — used to reach the admin panel when '
                'registering and for pending-user sync. Change this when '
                'the PC running the server gets a new IP.',
                style: TextStyle(fontSize: 13),
              ),
              const SizedBox(height: 8),
              TextField(
                controller: lanHostController,
                keyboardType: TextInputType.url,
                decoration: InputDecoration(
                  labelText: 'LAN Server IP',
                  hintText: AppConfig.defaultLanServerHost,
                  border: const OutlineInputBorder(),
                ),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () {
              controller.dispose();
              lanHostController.dispose();
              Navigator.of(context).pop();
            },
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () async {
              var url = controller.text.trim();
              if (url.isEmpty) {
                url = AppConfig.defaultServerUrl;
              } else if (!url.startsWith('https://') &&
                  !url.startsWith('http://')) {
                // Auto-prefix https:// when no scheme is provided.
                url = 'https://$url';
              }
              await AppConfig.setLocalHomeserverUrl(url);
              await AppConfig.setLanServerHost(lanHostController.text);
              controller.dispose();
              lanHostController.dispose();
              if (context.mounted) Navigator.of(context).pop();
              if (mounted) setState(() {});
            },
            child: const Text('Save'),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final addMultiAccount = Matrix.of(
      context,
    ).widget.clients.any((client) => client.isLogged());
    final loggingInToHomeserver = widget.loggingInToHomeserver;

    return LoginScaffold(
      appBar: AppBar(
        centerTitle: true,
        title: addMultiAccount
            ? Text(L10n.of(context).addAccount)
            : Text(AppSettings.applicationName.value),
        actions: [
          PopupMenuButton(
            useRootNavigator: true,
            itemBuilder: (_) => [
              PopupMenuItem(
                onTap: widget.isLoading ? null : () => restoreBackupFlow(context),
                child: Row(
                  mainAxisSize: .min,
                  children: [
                    const Icon(Icons.import_export_outlined),
                    const SizedBox(width: 12),
                    Text(L10n.of(context).hydrate),
                  ],
                ),
              ),
              PopupMenuItem(
                onTap: () => _showServerDialog(context),
                child: Row(
                  mainAxisSize: .min,
                  children: [
                    const Icon(Icons.dns_outlined),
                    const SizedBox(width: 12),
                    Text(L10n.of(context).serverSettings),
                  ],
                ),
              ),
              PopupMenuItem(
                onTap: () => launchUrlString(AppSettings.privacyPolicy.value),
                child: Row(
                  mainAxisSize: .min,
                  children: [
                    const Icon(Icons.privacy_tip_outlined),
                    const SizedBox(width: 12),
                    Text(L10n.of(context).privacy),
                  ],
                ),
              ),
              PopupMenuItem(
                onTap: () => PlatformInfos.showDialog(context),
                child: Row(
                  mainAxisSize: .min,
                  children: [
                    const Icon(Icons.info_outlined),
                    const SizedBox(width: 12),
                    Text(L10n.of(context).about),
                  ],
                ),
              ),
            ],
          ),
        ],
      ),
      body: widget.isLoading
          ? Center(
              child: Column(
                mainAxisAlignment: .center,
                children: [
                  CircularProgressIndicator.adaptive(),
                  if (loggingInToHomeserver != null)
                    Text(L10n.of(context).logInTo(loggingInToHomeserver)),
                ],
              ),
            )
          : LayoutBuilder(
              builder: (context, constraints) {
                return SingleChildScrollView(
                  child: ConstrainedBox(
                    constraints: BoxConstraints(
                      minHeight: constraints.maxHeight,
                    ),
                    child: IntrinsicHeight(
                      child: Column(
                        children: [
                          const SizedBox(height: 24),
                          Image.asset(
                            'assets/logo/img/logo_standalone.png',
                            height: 120,
                            fit: BoxFit.contain,
                          ),
                          const SizedBox(height: 24),
                          Text(
                            L10n.of(context).appSubtitle,
                            textAlign: TextAlign.center,
                            style: TextStyle(fontSize: 20),
                          ),
                          const SizedBox(height: 8),
                          Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 24),
                            child: Text(
                              L10n.of(context).appDescription,
                              textAlign: TextAlign.center,
                            ),
                          ),
                          const Spacer(),
                          Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 32),
                            child: Column(
                              mainAxisSize: .min,
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                ElevatedButton(
                                  style: ElevatedButton.styleFrom(
                                    backgroundColor:
                                        theme.colorScheme.secondary,
                                    foregroundColor:
                                        theme.colorScheme.onSecondary,
                                  ),
                                  onPressed: widget.createAccount,
                                  child: Text(
                                    L10n.of(context).createNewAccount,
                                  ),
                                ),
                                const SizedBox(height: 16),
                                ElevatedButton(
                                  onPressed: widget.login,
                                  child: const Text('Log in'),
                                ),
                                const SizedBox(height: 12),
                                TextButton(
                                  onPressed: () => _showServerDialog(context),
                                  child: Row(
                                    mainAxisAlignment: MainAxisAlignment.center,
                                    children: [
                                      Icon(
                                        Icons.dns_outlined,
                                        size: 16,
                                        color: theme.colorScheme.outline,
                                      ),
                                      const SizedBox(width: 6),
                                      Text(
                                        L10n.of(context).serverSettings,
                                        style: TextStyle(
                                          color: theme.colorScheme.outline,
                                          fontSize: 13,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(height: 36),
                        ],
                      ),
                    ),
                  ),
                );
              },
            ),
    );
  }
}
