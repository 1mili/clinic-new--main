// SPDX-FileCopyrightText: 2026 Ines Mansouri and Nouha Mili
// SPDX-FileCopyrightText: 2026 Contributors to CoClinic
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:coclinic/config/app_config.dart';
import 'package:coclinic/utils/platform_infos.dart';
import 'package:flutter/foundation.dart';
import 'package:universal_html/html.dart' as html;

(Uri redirectUrl, String urlScheme) calcRedirectUrl({
  bool withAuthHtmlPath = false,
}) {
  var redirectUrl = kIsWeb
      ? Uri.parse(html.window.location.href.split('#').first.split('?').first)
      : (PlatformInfos.isMobile || PlatformInfos.isMacOS)
      ? Uri.parse('${AppConfig.appSsoUrlScheme.toLowerCase()}:/login')
      : Uri.parse('http://localhost:3001/login');

  if (kIsWeb && withAuthHtmlPath) {
    redirectUrl = redirectUrl.resolveUri(Uri(pathSegments: ['auth.html']));
  }

  final urlScheme =
      (PlatformInfos.isMobile || PlatformInfos.isWeb || PlatformInfos.isMacOS)
      ? redirectUrl.scheme
      : 'http://localhost:3001';

  return (redirectUrl, urlScheme);
}

