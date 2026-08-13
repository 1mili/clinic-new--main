// SPDX-FileCopyrightText: 2026 Ines Mansouri and Nouha Mili
// SPDX-FileCopyrightText: 2026 Contributors to CoClinic
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:coclinic/pages/sign_in/view_model/model/public_homeserver_data.dart';
import 'package:flutter/material.dart';

class SignInState {
  PublicHomeserverData? selectedHomeserver;
  AsyncSnapshot<List<PublicHomeserverData>> publicHomeservers =
      const AsyncSnapshot.nothing();
  List<PublicHomeserverData> filteredPublicHomeservers = [];
  AsyncSnapshot<bool> loginLoading = const AsyncSnapshot.nothing();
}

