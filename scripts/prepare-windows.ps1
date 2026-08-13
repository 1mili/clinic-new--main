# SPDX-FileCopyrightText: 2026 Ines Mansouri and Nouha Mili
# SPDX-FileCopyrightText: 2026 Contributors to CoClinic
#
# SPDX-License-Identifier: AGPL-3.0-or-later

choco install flutter cmake --installargs 'ADD_CMAKE_TO_PATH=System' -y
Import-Module "$env:ChocolateyInstall\helpers\chocolateyProfile.psm1"
refreshenv

flutter config --no-analytics
