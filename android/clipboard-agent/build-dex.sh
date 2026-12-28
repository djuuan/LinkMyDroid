#!/usr/bin/env bash
set -euo pipefail

DIR="$(cd "$(dirname "$0")" && pwd)"
APP_ROOT="$(cd "$DIR/../.." && pwd)"
if [ -n "${TOOLS:-}" ]; then
  :
elif [ -d "$APP_ROOT/tools" ]; then
  TOOLS="$APP_ROOT/tools"
else
  TOOLS="$APP_ROOT/../tools"
fi
JAVA_HOME="${JAVA_HOME:-$TOOLS/jdk-17/Contents/Home}"
export JAVA_HOME
export PATH="$JAVA_HOME/bin:$PATH"
ANDROID_HOME="${ANDROID_HOME:-$TOOLS/android-sdk}"
ANDROID_JAR="$ANDROID_HOME/platforms/android-35/android.jar"
D8="$ANDROID_HOME/build-tools/36.0.0/d8"

OUT_ASSETS="$DIR/../app/src/main/assets"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

mkdir -p "$TMP/stubs/android/os" "$TMP/stubs/android/content" "$TMP/classes" "$OUT_ASSETS"

# Minimal compile-only stubs for hidden Android framework binders (resolved at runtime on device)
cat > "$TMP/stubs/android/os/ServiceManager.java" <<'EOF'
package android.os;
public final class ServiceManager {
    public static IBinder getService(String name) { return null; }
}
EOF

cat > "$TMP/stubs/android/content/IClipboard.java" <<'EOF'
package android.content;
import android.os.IBinder;
public interface IClipboard {
    abstract class Stub {
        public static IClipboard asInterface(IBinder obj) { return null; }
    }
}
EOF

"$JAVA_HOME/bin/javac" -source 11 -target 11 \
  -cp "$ANDROID_JAR" \
  -d "$TMP/classes" \
  "$TMP/stubs/android/os/ServiceManager.java" \
  "$TMP/stubs/android/content/IClipboard.java" \
  "$DIR/src/io/github/djuuan/linkmydroid/agent/ClipboardAgent.java"

# Package ONLY our agent class into DEX (exclude compile-time stubs)
"$D8" --min-api 30 --output "$TMP" "$TMP/classes/io/github/djuuan/linkmydroid/agent/ClipboardAgent.class"
cp "$TMP/classes.dex" "$OUT_ASSETS/clipboard-agent.dex"
echo "Built $OUT_ASSETS/clipboard-agent.dex ($(wc -c < "$OUT_ASSETS/clipboard-agent.dex" | tr -d ' ') bytes)"
