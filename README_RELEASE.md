# Bhav 2.0 release build (Arch Linux)

## 1. One-time setup
```bash
sudo pacman -S --needed jdk17-openjdk android-tools git unzip python
sudo archlinux-java set java-17-openjdk
yay -S flutter android-sdk android-sdk-cmdline-tools-latest android-sdk-build-tools android-platform
# (the AUR flutter/android-sdk packages need your user in their groups: sudo gpasswd -a $USER flutter ; sudo gpasswd -a $USER android-sdk, then log out/in)
export ANDROID_HOME=/opt/android-sdk          # put this line in ~/.bashrc too
flutter config --android-sdk $ANDROID_HOME
yes | flutter doctor --android-licenses
flutter doctor                                # Flutter + Android toolchain should be green
```

## 2. Build
```bash
unzip bhav_release.zip && cd bhav_release
bash tool/build_release.sh
```
It creates/updates `~/FlutterProjects/bhav`, fixes the Android settings, makes a signing key,
runs the code check and tests, and writes the APKs to `~/bhav-release/`.

## 3. Install
- USB: enable Developer options > USB debugging, then `adb install -r ~/bhav-release/bhav-universal.apk`
- Share: send `bhav-universal.apk` to the phone, open it, allow "install unknown apps".

## 4. IMPORTANT: keeping the data already on your phone
The old phone build was signed with the phone's own debug key. An APK signed by a different key cannot
update it (`INSTALL_FAILED_UPDATE_INCOMPATIBLE`), and uninstalling deletes the local stock data.
To update in place, copy the old key from Termux and build with it, **before the first build**:
```bash
# on the phone (Termux): cp ~/.android/debug.keystore /sdcard/Download/
# copy that file to the laptop, then:
BHAV_KEYSTORE=~/debug.keystore bash tool/build_release.sh
```
If the old data is not needed, ignore this: a new key is made in `~/.bhav/`. Either way, **back up `~/.bhav/`**:
without that key no later version can be installed over this one.
Also keep `pubspec.lock` (made on first build) so later builds use the same package versions.

## 5. Cloud sync (optional)
Follow `SETUP_POWERSYNC.md`, fill in `lib/config.dart` (in this folder), run the build again.

## What changed from bhav_ps.zip
- Release builds had no INTERNET permission, so cloud sync would never connect. Fixed.
- Release signing, app name "Bhav", app icon, camera/gallery visibility on Android 11+.
- Cloud: starting offline no longer ends in a stuck error; one token refresh at a time; missing photos are not re-requested endlessly.
- Damaged saved login or old backup can no longer stop the app opening; a message shows if startup fails.
- Screens always show fresh data (reloads no longer overlap); Sell screen no longer crashes if an item is deleted on another phone.
- Unit tests added; analyzer must pass before building.
