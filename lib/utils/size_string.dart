// SPDX-FileCopyrightText: 2026 Ines Mansouri and Nouha Mili
// SPDX-FileCopyrightText: 2026 Contributors to CoClinic
//
// SPDX-License-Identifier: AGPL-3.0-or-later

extension SizeString on num {
  String get sizeString {
    var size = toDouble();
    if (size < 1000) {
      return '${size.round()} Bytes';
    }
    if (size < 1000 * 1000) {
      size = size / 1000;
      size = (size * 10).round() / 10;
      return '$size KB';
    }
    if (size < 1000 * 1000 * 1000) {
      size = size / 1000000;
      size = (size * 10).round() / 10;
      return '$size MB';
    }
    size = size / 1000 * 1000 * 1000 * 1000;
    size = (size * 10).round() / 10;
    return '$size GB';
  }
}

