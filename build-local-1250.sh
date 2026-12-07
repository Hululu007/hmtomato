#!/usr/bin/env bash
# 2026.12.50 出包：导入进度窗换硬盘图标 + 最小化到全局迷你条可再唤起；规则自带 UI 多页顶部 tab + 条目级 col_type 混排（banner/网格/横条/文字分段）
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
