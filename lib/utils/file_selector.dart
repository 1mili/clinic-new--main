// SPDX-FileCopyrightText: 2026 Ines Mansouri and Nouha Mili
// SPDX-FileCopyrightText: 2026 Contributors to CoClinic
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:coclinic/widgets/app_lock.dart';
import 'package:coclinic/widgets/future_loading_dialog.dart';
import 'package:file_picker/file_picker.dart';
import 'package:file_selector/file_selector.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

/// Converts a picked [PlatformFile] into a cross-platform [XFile].
///
/// [FilePicker.pickFile] requests `withData: false`, so on web the `bytes`
/// field is null and [PlatformFile.xFile] throws "Unexpected null value".
/// Reading via [PlatformFile.readAsBytes] falls back to fetching the picker's
/// `blob:` URL in that case.
Future<XFile> platformFileToXFile(PlatformFile file) async {
  if (!kIsWeb) return file.xFile;
  return XFile.fromData(
    await file.readAsBytes(),
    name: file.name,
    length: file.size,
  );
}

Future<List<XFile>> selectFiles(
  BuildContext context, {
  String? title,
  FileType type = FileType.any,
  bool allowMultiple = false,
}) async {
  final result = await AppLock.of(context).pauseWhile(
    showFutureLoadingDialog(
      context: context,
      future: () async {
        if (allowMultiple) {
          final result = await FilePicker.pickFiles(
            type: type,
            dialogTitle: title,
          );
          return result?.xFiles;
        }
        final result = await FilePicker.pickFile(
          type: type,
          dialogTitle: title,
        );
        if (result == null) return null;
        return [await platformFileToXFile(result)];
      },
    ),
  );
  return result.result ?? [];
}

