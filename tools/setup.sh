#!/bin/bash
# setup.sh [FOLDER]: puts the project and these tools where the scripts look for them, and gets what they need.
# Swift itself has to be in FOLDER/swift/tc (any version from 5.9 on for Linux; so far a 5.10 build from github.com/swiftwasm/swift/releases).
set -euo pipefail
TO=${1:-/home/claude}; FROM=$(cd "$(dirname "$0")" && pwd)
mkdir -p "$TO/swift/deps"
for part in uitest scripts swift; do cp -R "$FROM/$part" "$TO/"; done
grep -rlF /home/claude "$TO/uitest" "$TO/scripts" "$TO/swift/core" "$TO/swift/apptest" 2>/dev/null | while read -r file; do sed -i "s#/home/claude#$TO#g" "$file"; done
chmod +x "$TO"/scripts/*.sh
[ -d "$TO/garlictransfer-ios" ] || git clone -q https://github.com/Moolynx/GarlicTransfer "$TO/garlictransfer-ios"
git -C "$TO/garlictransfer-ios" remote get-url tests >/dev/null 2>&1 || git -C "$TO/garlictransfer-ios" remote add tests https://github.com/Moolynx/GarlicTransfer-Tests
[ -d "$TO/swift/deps/swift-crypto" ] || git clone -q --depth 1 --branch 3.7.1 https://github.com/apple/swift-crypto "$TO/swift/deps/swift-crypto"
[ -d "$TO/swift/deps/swift-asn1" ] || git clone -q --depth 1 --branch 1.3.0 https://github.com/apple/swift-asn1 "$TO/swift/deps/swift-asn1"
echo "Ready in $TO"
