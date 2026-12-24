#!/bin/bash
# Builds dist/Hop.apk using only the Android SDK tools, with no Gradle and no libraries.
set -euo pipefail
cd "$(dirname "$0")"
export JAVA_HOME="${JAVA_HOME:-/opt/homebrew/opt/openjdk@17/libexec/openjdk.jdk/Contents/Home}"
sdk="${ANDROID_HOME:-/opt/homebrew/share/android-commandlinetools}"
tools="$sdk/build-tools/36.0.0"
android="$sdk/platforms/android-36/android.jar"
export PATH="$JAVA_HOME/bin:$PATH"

rm -rf build
mkdir -p build/classes ../dist
"$tools/aapt2" compile --dir res -o build/res.zip
"$tools/aapt2" link build/res.zip -I "$android" --manifest AndroidManifest.xml --java build/gen \
    --min-sdk-version 34 --target-sdk-version 36 --version-code 1 --version-name 1.0 -o build/app.apk
javac -Xlint:all,-options,-serial,-classfile,-try -source 17 -target 17 -cp "$android" -d build/classes \
    $(find src build/gen -name '*.java')
"$tools/d8" --release --min-api 34 --lib "$android" --output build $(find build/classes -name '*.class')
(cd build && zip -q app.apk classes.dex)
"$tools/zipalign" -f 4 build/app.apk build/aligned.apk

# Updates must be signed with the same key, so keep this file. It is not checked in.
key=signing.keystore
[ -f $key ] || keytool -genkeypair -keystore $key -storepass hop-local -alias hop -keyalg EC -groupname secp256r1 \
    -validity 10000 -dname "CN=Hop" 2>/dev/null
"$tools/apksigner" sign --ks $key --ks-pass pass:hop-local --out ../dist/Hop.apk build/aligned.apk
rm -f ../dist/Hop.apk.idsig
echo "Built dist/Hop.apk ($(du -k ../dist/Hop.apk | cut -f1) KB)"
