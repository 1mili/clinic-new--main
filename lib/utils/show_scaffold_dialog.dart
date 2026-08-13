// SPDX-FileCopyrightText: 2026 Ines Mansouri and Nouha Mili
// SPDX-FileCopyrightText: 2026 Contributors to CoClinic
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:coclinic/config/app_config.dart';
import 'package:coclinic/config/themes.dart';
import 'package:flutter/material.dart';

Future<T?> showScaffoldDialog<T>({
  required BuildContext context,
  Color? barrierColor,
  Color? containerColor,
  double maxWidth = 480,
  double maxHeight = 720,
  required Widget Function(BuildContext context) builder,
}) => showDialog<T>(
  context: context,
  useSafeArea: false,
  builder: FluffyThemes.isColumnMode(context)
      ? (context) => Center(
          child: Container(
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(AppConfig.borderRadius),
              color:
                  containerColor ?? Theme.of(context).scaffoldBackgroundColor,
            ),
            clipBehavior: Clip.hardEdge,
            margin: const EdgeInsets.all(16),
            constraints: BoxConstraints(
              maxWidth: maxWidth,
              maxHeight: maxHeight,
            ),
            child: builder(context),
          ),
        )
      : builder,
);

