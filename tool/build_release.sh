#!/usr/bin/env bash
# Bhav release build for Arch Linux. Run from the unzipped folder:   bash tool/build_release.sh
# Optional:  PROJECT=~/FlutterProjects/bhav   OUT=~/bhav-release
#            BHAV_KEYSTORE=/path/to/debug.keystore  (keep the signature of the old phone build, see README)
set -euo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
PROJECT="${PROJECT:-$HOME/FlutterProjects/bhav}"
OUT="${OUT:-$HOME/bhav-release}"
KEYDIR="$HOME/.bhav"
say() { printf '\n\033[1;35m== %s\033[0m\n' "$*"; }
die() { printf '\033[1;31mERROR: %s\033[0m\n' "$*" >&2; exit 1; }

say "Checking tools"
for c in flutter java keytool python3; do command -v "$c" >/dev/null || die "'$c' not found. See README_RELEASE.md, step 1."; done
JV="$(java -version 2>&1 | head -1)"; echo "$JV"
[[ -n "${ANDROID_HOME:-${ANDROID_SDK_ROOT:-}}" ]] || echo "Note: ANDROID_HOME is not set. If the build says it cannot find the Android SDK, see README_RELEASE.md."

say "Project folder: $PROJECT"
if [[ ! -d "$PROJECT/android" ]]; then
  mkdir -p "$(dirname "$PROJECT")"
  (cd "$(dirname "$PROJECT")" && flutter create --project-name bhav --org com.example --platforms=android "$(basename "$PROJECT")")
fi
cp "$HERE/pubspec.yaml" "$PROJECT/pubspec.yaml"
mkdir -p "$PROJECT/lib" "$PROJECT/test"
rm -f "$PROJECT/lib/"*.dart "$PROJECT/test/"*.dart
cp "$HERE/lib/"*.dart "$PROJECT/lib/"
cp "$HERE/test/"*.dart "$PROJECT/test/"
cp "$HERE/SETUP_POWERSYNC.md" "$PROJECT/" 2>/dev/null || true

say "Android release settings"
python3 "$HERE/tool/patch_android.py" "$PROJECT"

say "Signing key"
mkdir -p "$KEYDIR"; chmod 700 "$KEYDIR"
if [[ ! -f "$KEYDIR/key.properties" ]]; then
  if [[ -n "${BHAV_KEYSTORE:-}" ]]; then
    [[ -f "$BHAV_KEYSTORE" ]] || die "BHAV_KEYSTORE file not found: $BHAV_KEYSTORE"
    cp "$BHAV_KEYSTORE" "$KEYDIR/bhav.jks"
    SP="${BHAV_STORE_PASS:-android}"; KA="${BHAV_KEY_ALIAS:-androiddebugkey}"; KP="${BHAV_KEY_PASS:-android}"
  else
    SP="$(head -c 48 /dev/urandom | base64 | tr -dc 'A-Za-z0-9' | head -c 20)"; KA="bhav"; KP="$SP"
    keytool -genkeypair -v -keystore "$KEYDIR/bhav.jks" -storetype PKCS12 -alias "$KA" -keyalg RSA -keysize 2048 -validity 36500 \
      -storepass "$SP" -keypass "$KP" -dname "CN=Bhav, O=Bhav, C=IN" >/dev/null
  fi
  printf 'storePassword=%s\nkeyPassword=%s\nkeyAlias=%s\nstoreFile=%s\n' "$SP" "$KP" "$KA" "$KEYDIR/bhav.jks" > "$KEYDIR/key.properties"
  chmod 600 "$KEYDIR/key.properties"
  echo "Created $KEYDIR (BACK THIS FOLDER UP: without it you cannot update the app later)."
fi
cp "$KEYDIR/key.properties" "$PROJECT/android/key.properties"

cd "$PROJECT"
say "Packages"
flutter pub get
say "Generating database code"
dart run build_runner build --delete-conflicting-outputs
say "Checking the code"
flutter analyze --no-fatal-infos --no-fatal-warnings
flutter test || echo "WARNING: a test failed (see above). The build continues."

say "Building release APKs"
flutter build apk --release
mkdir -p "$OUT"
cp build/app/outputs/flutter-apk/app-release.apk "$OUT/bhav-universal.apk"
flutter build apk --release --split-per-abi
for f in build/app/outputs/flutter-apk/app-*-release.apk; do
  abi="$(basename "$f" | sed -E 's/app-(.*)-release.apk/\1/')"
  cp "$f" "$OUT/bhav-$abi.apk"
done

say "Checking the result"
SDK="${ANDROID_HOME:-${ANDROID_SDK_ROOT:-/opt/android-sdk}}"
BT="$(ls -d "$SDK"/build-tools/* 2>/dev/null | sort -V | tail -1 || true)"
if [[ -n "$BT" && -x "$BT/apksigner" ]]; then "$BT/apksigner" verify --print-certs "$OUT/bhav-universal.apk" | head -3; fi
if [[ -n "$BT" && -x "$BT/aapt" ]]; then
  "$BT/aapt" dump permissions "$OUT/bhav-universal.apk" | grep -q INTERNET && echo "INTERNET permission: present" || echo "WARNING: INTERNET permission missing"
fi
(cd "$OUT" && sha256sum *.apk && ls -lh *.apk)

cat <<MSG

DONE. Your APKs are in: $OUT
  bhav-universal.apk   works on nearly every Android phone (use this one to share)
  bhav-arm64-v8a.apk   smaller, for almost all phones made after 2017

Install by USB:  adb install -r "$OUT/bhav-universal.apk"
Or send the APK to the phone and open it (allow "install unknown apps" for the app you opened it from).
MSG
