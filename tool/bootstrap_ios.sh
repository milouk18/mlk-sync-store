#!/usr/bin/env bash
# Generates the iOS / iPadOS folder (not committed) with the permissions the
# app asks for: camera (barcodes, pairing QR), photos (product pictures),
# local network (Wi-Fi link to the shop computer, no internet).
set -euo pipefail
[ -d ios ] || flutter create --org com.mlk --project-name mlk_sync_store --platforms=ios . >/dev/null
P=ios/Runner/Info.plist
add() {
  /usr/libexec/PlistBuddy -c "Print :$1" "$P" >/dev/null 2>&1 || /usr/libexec/PlistBuddy -c "Add :$1 string $2" "$P"
}
add NSCameraUsageDescription "Scan product barcodes and the pairing code of the shop computer."
add NSPhotoLibraryUsageDescription "Choose product pictures."
add NSLocalNetworkUsageDescription "Sync with the shop computer on the local Wi-Fi network (no internet needed)."
# iOS 13 minimum (camera scanner, local database).
sed -i '' "s/# platform :ios, '[0-9.]*'/platform :ios, '15.5'/" ios/Podfile 2>/dev/null || true
grep -q NSCameraUsageDescription "$P"
