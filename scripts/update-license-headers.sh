#!/usr/bin/env bash

# SPDX-FileCopyrightText: 2026 Ines Mansouri and Nouha Mili
# SPDX-FileCopyrightText: 2026 Contributors to coclinic
#
# SPDX-License-Identifier: AGPL-3.0-or-later

find . -type f \
    -not -path "*/.*" \
    -not -path "*/*.json" \
    -not -path "*/pubspec.lock" \
    -not -path "*/build/*" \
    -not -path "*/assets/*" \
    -not -path "*/lib/l10n/*" \
    -not -path "*/android/*" \
    -not -path "*/ios/*" \
    -not -path "*/linux/*" \
    -not -path "*/macos/*" \
    -not -path "*/LICENSE" \
    -not -path "*/LICENSES/*" \
    -not -path "*/integration_test/synapse/*" \
    -not -path "*/integration_test/data/*" \
    -not -path "*/snap/*" \
    -not -path "*/web/*" \
    -not -path "*/windows/*" \
    -exec reuse annotate \
    --copyright="Ines Mansouri and Nouha Mili" \
    --copyright="Contributors to coclinic" \
    --license="AGPL-3.0-or-later" \
    --year="2026" \
    --merge-copyrights \
    {} +
