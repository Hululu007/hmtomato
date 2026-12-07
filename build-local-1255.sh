#!/usr/bin/env bash
# 2026.12.55 出包：快进步长 5s + 拖动预览帧；书架小说/漫画/听书点开走进阅读器/看图/听书；
# 影视区站点剥离（165 内置影视站移到插件市场「影视站点合集」）
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
TC="/var/deepbot/sessions/8766992921/ws/.toolchain"

export JAVA_HOME=/opt/deepbot-toolchain/jdk-17.0.21+9
export ANDROID_HOME="$TC/sdk"
export ANDROID_SDK_ROOT="$ANDROID_HOME"
export ANDROID_NDK_HOME="$ANDROID_HOME/ndk/28.2.13676358"
export ANDROID_NDK_ROOT="$ANDROID_NDK_HOME"
export GRADLE_USER_HOME="/var/deepbot/sessions/8766992921/ws/.gradle-home"
export PUB_CACHE="${PUB_CACHE:-/var/deepbot/sessions/8766992921/ws/.pubcache_local}"
export PATH="$TC/flutter350/bin:$TC/gradle-9.3.1/bin:$HOME/.cargo/bin:$JAVA_HOME/bin:$PATH"
export CHAQUOPY_BUILD_PYTHON="$(ls -d "$HOME/.local/share/uv/python"/cpython-3.11*/bin/python3.11 | head -1)"

cd "$ROOT"
echo "=== flutter pub get ==="
flutter pub get
echo "=== flutter build apk --release ==="
flutter build apk --release --target-platform android-arm64
echo "=== DONE ==="
ls -la build/app/outputs/flutter-apk/
