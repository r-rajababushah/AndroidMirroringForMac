#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
COMPANION_DIR="$ROOT_DIR/AndroidCompanion"
APP_DIR="$COMPANION_DIR/app"
BUILD_DIR="$COMPANION_DIR/build"

SDK_ROOT="${ANDROID_SDK_ROOT:-$HOME/Library/Android/sdk}"
PLATFORM_JAR="$SDK_ROOT/platforms/android-35/android.jar"
BUILD_TOOLS="$SDK_ROOT/build-tools/36.0.0"
AAPT2="$BUILD_TOOLS/aapt2"
D8="$BUILD_TOOLS/d8"
ZIPALIGN="$BUILD_TOOLS/zipalign"
APKSIGNER="$BUILD_TOOLS/apksigner"

JAVA_HOME_DIR="${JAVA_HOME:-/Applications/Android Studio.app/Contents/jbr/Contents/Home}"
KOTLINC="/Applications/Android Studio.app/Contents/plugins/Kotlin/kotlinc/bin/kotlinc"
KOTLIN_STDLIB="/Applications/Android Studio.app/Contents/plugins/Kotlin/kotlinc/lib/kotlin-stdlib.jar"
KEYTOOL="$JAVA_HOME_DIR/bin/keytool"

export JAVA_HOME="$JAVA_HOME_DIR"
export PATH="$JAVA_HOME_DIR/bin:$PATH"

for req in "$PLATFORM_JAR" "$AAPT2" "$D8" "$ZIPALIGN" "$APKSIGNER" "$KOTLINC" "$KOTLIN_STDLIB"; do
    if [[ ! -e "$req" ]]; then
        echo "Missing required Android build tool: $req" >&2
        exit 1
    fi
done

rm -rf "$BUILD_DIR"
mkdir -p "$BUILD_DIR/res_compiled" "$BUILD_DIR/gen" "$BUILD_DIR/classes" "$BUILD_DIR/dex" "$BUILD_DIR/out"

echo "[1/6] Compiling Android resources with aapt2..."
"$AAPT2" compile --dir "$APP_DIR/src/main/res" -o "$BUILD_DIR/res_compiled/resources.zip"

echo "[2/6] Linking resources and generating R.java..."
"$AAPT2" link \
    -I "$PLATFORM_JAR" \
    --manifest "$APP_DIR/src/main/AndroidManifest.xml" \
    --java "$BUILD_DIR/gen" \
    -o "$BUILD_DIR/unaligned_res.apk" \
    "$BUILD_DIR/res_compiled/resources.zip"

echo "[3/6] Compiling generated R.java and Kotlin sources..."
"$JAVA_HOME_DIR/bin/javac" \
    -source 17 -target 17 \
    -classpath "$PLATFORM_JAR" \
    -d "$BUILD_DIR/classes" \
    "$BUILD_DIR/gen/com/androidmirroring/companion/R.java"

"$KOTLINC" \
    -classpath "$PLATFORM_JAR:$BUILD_DIR/classes:$KOTLIN_STDLIB" \
    -jvm-target 17 \
    -d "$BUILD_DIR/classes" \
    "$APP_DIR/src/main/java/com/androidmirroring/companion/"*.kt

echo "[4/6] Dexing bytecode + kotlin-stdlib via d8..."
CLASS_FILES=()
while IFS= read -r -d '' f; do
    CLASS_FILES+=("$f")
done < <(find "$BUILD_DIR/classes" -name "*.class" -print0)

"$D8" \
    --min-api 26 \
    --lib "$PLATFORM_JAR" \
    --output "$BUILD_DIR/dex" \
    "${CLASS_FILES[@]}" \
    "$KOTLIN_STDLIB"

echo "[5/6] Packaging & zipaligning APK..."
cp "$BUILD_DIR/unaligned_res.apk" "$BUILD_DIR/app-unsigned.apk"
(cd "$BUILD_DIR/dex" && "$JAVA_HOME_DIR/bin/jar" uf "$BUILD_DIR/app-unsigned.apk" classes*.dex)
"$ZIPALIGN" -f -p 4 "$BUILD_DIR/app-unsigned.apk" "$BUILD_DIR/app-aligned.apk"

echo "[6/6] Signing AndroidCompanion.apk with deterministic local debug keystore..."
KEYSTORE="$BUILD_DIR/companion-debug.keystore"
"$KEYTOOL" -genkeypair -v \
    -keystore "$KEYSTORE" \
    -storepass android -keypass android \
    -alias companion \
    -keyalg RSA -keysize 2048 -validity 10000 \
    -dname "CN=Android Mirroring Companion, O=LocalDev" >/dev/null 2>&1

"$APKSIGNER" sign \
    --ks "$KEYSTORE" \
    --ks-key-alias companion \
    --ks-pass pass:android \
    --key-pass pass:android \
    --out "$BUILD_DIR/out/AndroidCompanion.apk" \
    "$BUILD_DIR/app-aligned.apk"

"$APKSIGNER" verify --verbose "$BUILD_DIR/out/AndroidCompanion.apk"
ls -lh "$BUILD_DIR/out/AndroidCompanion.apk"
