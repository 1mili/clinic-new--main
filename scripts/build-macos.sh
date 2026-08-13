#!/usr/bin/env bash

# SPDX-FileCopyrightText: 2026 Ines Mansouri and Nouha Mili
# SPDX-FileCopyrightText: 2026 Contributors to CoClinic
#
# SPDX-License-Identifier: AGPL-3.0-or-later

git apply ./scripts/enable-android-google-services.patch
CoClinic_ORIG_GROUP="com.coclinic"
CoClinic_ORIG_TEAM="4NXF6Z997G"
#CoClinic_NEW_GROUP="com.example.CoClinic"
#CoClinic_NEW_TEAM="ABCDE12345"

# In some cases (ie: running beta XCode releases) some pods haven't updated their minimum version
# but XCode will reject the package for using too old of a minimum version. 
# This will fix that, but. Well. Use at your own risk.
# export I_PROMISE_IM_REALLY_SMART=1

# If you want to automatically install the app
# export CoClinic_INSTALL_IPA=1

### Rotate IDs ###
[ -n "${CoClinic_NEW_GROUP}" ] && {
	# App group IDs
	sed -i "" "s/group.${CoClinic_ORIG_GROUP}.app/group.${CoClinic_NEW_GROUP}.app/g" "macos/Runner/Runner.entitlements"
	sed -i "" "s/group.${CoClinic_ORIG_GROUP}.app/group.${CoClinic_NEW_GROUP}.app/g" "macos/Runner.xcodeproj/project.pbxproj"
	# Bundle identifiers
	sed -i "" "s/${CoClinic_ORIG_GROUP}.app/${CoClinic_NEW_GROUP}.app/g" "macos/Runner.xcodeproj/project.pbxproj"
}

[ -n "${CoClinic_NEW_TEAM}" ] && {
	# Code signing team
	sed -i "" "s/${CoClinic_ORIG_TEAM}/${CoClinic_NEW_TEAM}/g" "macos/Runner.xcodeproj/project.pbxproj"
}

### Make release build ###
flutter build macos --release

echo "Build build/macos/Build/Products/Release/CoClinic.app"

