#!/usr/bin/env python3
"""Makes the generated Flutter android/ folder release-ready for Bhav. Safe to run again and again.

  1. AndroidManifest: INTERNET permission (a release build has none by default, so cloud sync would
     silently fail), network-state permission, camera/gallery queries, app name "Bhav".
  2. Gradle: sign the release build with the key from android/key.properties.
  3. Icons: copies the Bhav launcher icon.
"""
import re, shutil, sys
from pathlib import Path

proj = Path(sys.argv[1])
res_src = Path(__file__).parent / "res"
app = proj / "android" / "app"
ok = True

# ---------------------------------------------------------------- manifest
mf = app / "src" / "main" / "AndroidManifest.xml"
t = mf.read_text()
add = ""
for perm in ("android.permission.INTERNET", "android.permission.ACCESS_NETWORK_STATE"):
    if perm not in t:
        add += f'    <uses-permission android:name="{perm}"/>\n'
intents = ('        <intent><action android:name="android.media.action.IMAGE_CAPTURE"/></intent>\n'
           '        <intent><action android:name="android.intent.action.GET_CONTENT"/><data android:mimeType="image/*"/></intent>\n')
if "android.media.action.IMAGE_CAPTURE" not in t:
    if "<queries>" in t:
        t = t.replace("<queries>\n", "<queries>\n" + intents, 1)
    else:
        add += "    <queries>\n" + intents + "    </queries>\n"
if add:
    t, n = re.subn(r"(\s*)<application", lambda m: "\n" + add.rstrip("\n") + m.group(0), t, count=1)
    if n == 0:
        print("WARNING: could not find <application> in AndroidManifest.xml"); ok = False
t = re.sub(r'(<application[^>]*?android:label=")[^"]*(")', r"\1Bhav\2", t, count=1)
mf.write_text(t)
print("manifest ok")

# ------------------------------------------------------------------ gradle
kts, groovy = app / "build.gradle.kts", app / "build.gradle"
if kts.exists():
    g = kts.read_text()
    if "keystoreProperties" not in g:
        props = ('val keystoreProperties = Properties()\n'
                 'val keystorePropertiesFile = rootProject.file("key.properties")\n'
                 'if (keystorePropertiesFile.exists()) {\n'
                 '    keystoreProperties.load(FileInputStream(keystorePropertiesFile))\n'
                 '}\n\n')
        sc = ('    signingConfigs {\n'
              '        create("release") {\n'
              '            keyAlias = keystoreProperties["keyAlias"] as String?\n'
              '            keyPassword = keystoreProperties["keyPassword"] as String?\n'
              '            storeFile = keystoreProperties["storeFile"]?.let { file(it as String) }\n'
              '            storePassword = keystoreProperties["storePassword"] as String?\n'
              '        }\n'
              '    }\n\n')
        g, n1 = re.subn(r"^android\s*\{", lambda m: props + "android {\n" + sc.rstrip("\n"), g, count=1, flags=re.M)
        g, n2 = re.subn(r'signingConfig\s*=\s*signingConfigs\.getByName\("debug"\)',
                        'signingConfig = if (keystorePropertiesFile.exists()) signingConfigs.getByName("release") else signingConfigs.getByName("debug")', g)
        if n1 == 0 or n2 == 0:
            print("WARNING: build.gradle.kts has an unexpected layout; release signing was NOT set up (APK will be debug-signed)."); ok = False
        else:
            kts.write_text("import java.util.Properties\nimport java.io.FileInputStream\n\n" + g)
    print("gradle (kts) ok")
elif groovy.exists():
    g = groovy.read_text()
    if "keystoreProperties" not in g:
        props = ("def keystoreProperties = new Properties()\n"
                 "def keystorePropertiesFile = rootProject.file('key.properties')\n"
                 "if (keystorePropertiesFile.exists()) {\n"
                 "    keystoreProperties.load(new FileInputStream(keystorePropertiesFile))\n"
                 "}\n\n")
        sc = ("    signingConfigs {\n"
              "        release {\n"
              "            keyAlias keystoreProperties['keyAlias']\n"
              "            keyPassword keystoreProperties['keyPassword']\n"
              "            storeFile keystoreProperties['storeFile'] ? file(keystoreProperties['storeFile']) : null\n"
              "            storePassword keystoreProperties['storePassword']\n"
              "        }\n"
              "    }\n\n")
        g, n1 = re.subn(r"^android\s*\{", lambda m: props + "android {\n" + sc.rstrip("\n"), g, count=1, flags=re.M)
        g, n2 = re.subn(r"signingConfig\s+signingConfigs\.debug",
                        "signingConfig keystorePropertiesFile.exists() ? signingConfigs.release : signingConfigs.debug", g)
        if n1 == 0 or n2 == 0:
            print("WARNING: build.gradle has an unexpected layout; release signing was NOT set up (APK will be debug-signed)."); ok = False
        else:
            groovy.write_text(g)
    print("gradle (groovy) ok")
else:
    print("WARNING: no android/app/build.gradle(.kts) found"); ok = False

# ------------------------------------------------------------------- icons
res_dst = app / "src" / "main" / "res"
for f in res_src.rglob("*"):
    if f.is_file():
        d = res_dst / f.relative_to(res_src)
        d.parent.mkdir(parents=True, exist_ok=True)
        shutil.copy2(f, d)
# the Flutter template may ship its own colors/icon xml; ours overrides the same names
print("icons ok")
sys.exit(0 if ok else 3)
