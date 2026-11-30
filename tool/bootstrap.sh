#!/usr/bin/env bash
# Generates platform folders (not committed) and pins the Android application id.
set -euo pipefail
if [ ! -d android ] || [ ! -d windows ]; then
  flutter create --org com.mlk --project-name mlk_sync_store --platforms=android,windows . >/dev/null
fi
G=android/app/build.gradle.kts
[ -f "$G" ] || G=android/app/build.gradle
sed -i 's/applicationId = "com.mlk.mlk_sync_store"/applicationId = "com.mlk.syncstore"/; s/applicationId "com.mlk.mlk_sync_store"/applicationId "com.mlk.syncstore"/' "$G"
if ! grep -q 'applicationIdSuffix' "$G"; then
  if [[ "$G" == *.kts ]]; then
    sed -i '0,/buildTypes {/s//buildTypes {\n        debug { applicationIdSuffix = ".debug" }/' "$G"
  else
    sed -i '0,/buildTypes {/s//buildTypes {\n        debug { applicationIdSuffix ".debug" }/' "$G"
  fi
fi
grep -q 'com.mlk.syncstore' "$G" || { echo "applicationId not set in $G"; exit 1; }
