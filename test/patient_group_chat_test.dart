// SPDX-FileCopyrightText: 2026 Ines Mansouri and Nouha Mili
// SPDX-FileCopyrightText: 2026 Contributors to CoClinic
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:coclinic/utils/matrix_sdk_extensions/patient_group_chat.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('patientRoomNameFor', () {
    test('formats a plain number as a patient id', () {
      expect(patientRoomNameFor('1024'), 'Patient #1024');
    });

    test('trims surrounding whitespace', () {
      expect(patientRoomNameFor('  1024  '), 'Patient #1024');
    });

    test('empty and blank input produce an empty title', () {
      expect(patientRoomNameFor(''), '');
      expect(patientRoomNameFor('   '), '');
    });

    test('keeps an input that already starts with "patient"', () {
      expect(patientRoomNameFor('patient alice'), 'patient alice');
      expect(patientRoomNameFor('Patient Bob'), 'Patient Bob');
      expect(patientRoomNameFor('PATIENT carol'), 'PATIENT carol');
    });

    test('extracts the localpart of a Matrix ID', () {
      expect(patientRoomNameFor('@alice:clinic.com'), 'Patient #alice');
    });

    test('keeps a room-alias style input as-is', () {
      expect(patientRoomNameFor('#ward'), 'Patient #ward');
    });
  });

  group('PatientGroupChatResult', () {
    test('succeeded is true only when a room id exists', () {
      expect(const PatientGroupChatResult(roomId: '!room').succeeded, isTrue);
      expect(const PatientGroupChatResult().succeeded, isFalse);
      expect(
        const PatientGroupChatResult(warning: 'boom').succeeded,
        isFalse,
      );
    });
  });
}
