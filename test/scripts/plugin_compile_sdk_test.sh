#!/usr/bin/env bash
# Tests for android/gradle/plugin-compile-sdk.gradle. Builds synthetic Gradle
# projects that mimic :app (flutter extension) plus plugin modules, applies the
# real script and asserts the plugins' compileSdk is aligned with the app's
# while unrelated modules are left alone.
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
SCRIPT_UNDER_TEST="$REPO_ROOT/android/gradle/plugin-compile-sdk.gradle"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

fail() { echo "FAIL: $1" >&2; exit 1; }

GRADLE=""
if command -v gradle >/dev/null 2>&1; then
  GRADLE=gradle
elif [ -x "$REPO_ROOT/android/gradlew" ]; then
  GRADLE="$REPO_ROOT/android/gradlew"
else
  GRADLE="$(ls -d "$HOME"/.gradle/wrapper/dists/*/*/gradle-*/bin/gradle 2>/dev/null | sort -V | tail -1 || true)"
fi
[ -n "$GRADLE" ] || fail "no gradle binary available"
echo "Using gradle: $GRADLE"

write_fixture() {
  cat > "$TMP/settings.gradle" <<'EOF'
rootProject.name = 'fixture'
include ':app', ':old_plugin', ':legacy_plugin', ':no_android'
EOF
  mkdir -p "$TMP/app" "$TMP/old_plugin" "$TMP/legacy_plugin" "$TMP/no_android"

  cat > "$TMP/build.gradle" <<EOF
class LegacyAndroidExt {
    int compileSdkVersion
    LegacyAndroidExt(int v) { compileSdkVersion = v }
}
project(':app') {
    extensions.add('flutter', [compileSdkVersion: ${FLUTTER_SDK:-36}])
}
project(':old_plugin') {
    extensions.add('android', [compileSdkVersion: 31])
}
project(':legacy_plugin') {
    extensions.add('android', new LegacyAndroidExt(31))
}
apply from: '$SCRIPT_UNDER_TEST'

tasks.register('printSdks') {
    doLast {
        println "OLD_PLUGIN=" + project(':old_plugin').extensions.android.compileSdk
        println "LEGACY_PLUGIN=" + project(':legacy_plugin').extensions.android.compileSdkVersion
    }
}
EOF
}

run_fixture() {
  "$GRADLE" -q -p "$TMP" printSdks 2>&1
}

# Case 1: plugins compiled against an old SDK are aligned with the app's
# flutter.compileSdkVersion, whether the android extension exposes the modern
# compileSdk property or only the legacy compileSdkVersion one.
write_fixture
out="$(run_fixture)" || { echo "$out"; fail "gradle fixture failed"; }
echo "$out" | grep -q '^OLD_PLUGIN=36$' || { echo "$out"; fail "old_plugin compileSdk not raised to app level"; }
echo "$out" | grep -q '^LEGACY_PLUGIN=36$' || { echo "$out"; fail "legacy_plugin compileSdkVersion not raised to app level"; }

# Case 2: without the flutter extension on :app, plugins keep their own
# compileSdk (script is a no-op instead of crashing).
sed -i '/extensions.add..flutter/d' "$TMP/build.gradle"
out="$(run_fixture)" || { echo "$out"; fail "gradle fixture failed without flutter ext"; }
echo "$out" | grep -q '^OLD_PLUGIN=null$' || { echo "$out"; fail "old_plugin compileSdk touched without flutter ext"; }
echo "$out" | grep -q '^LEGACY_PLUGIN=31$' || { echo "$out"; fail "legacy_plugin compileSdkVersion changed without flutter ext"; }

echo "All plugin-compile-sdk tests passed"
