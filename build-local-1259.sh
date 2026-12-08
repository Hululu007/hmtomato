#!/usr/bin/env bash
# 2026.12.59 出包：
#   影视区详情页「选集剧照」——照 tvbox-silicon（Swift 源码实读）的
#   TMDBEpisodeTile 整进来：选集从集名小格换成 16:9 剧照瓦片，图源三档兜底
#   （集自带 pic → TMDB 该集剧照 → 本片剧照池/封面按集号轮流），设置→外观
#   可关；短剧/小说/漫画/听书不受影响。
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
TC="/var/deepbot/sessions/8766992921/ws/.toolchain"

export JAVA_HOME=/opt/deepbot-toolchain/jdk-17.0.21+9
export ANDROID_HOME=/var/deepbot/sessions/8766992921/ws/.toolchain/sdk
export ANDROID_SDK_ROOT="$ANDROID_HOME"
export ANDROID_NDK_HOME="$ANDROID_HOME/ndk/28.2.13676358"
export ANDROID_NDK_ROOT="$ANDROID_NDK_HOME"
export GRADLE_USER_HOME="/var/deepbot/sessions/8766992921/ws/.gradle-home"
export PUB_CACHE="${PUB_CACHE:-/var/deepbot/sessions/8766992921/ws/.pubcache_local}"
export PATH="$TC/flutter350/bin:$HOME/.cargo/bin:$JAVA_HOME/bin:$ANDROID_HOME/platform-tools:$PATH"
export CHAQUOPY_BUILD_PYTHON="$HOME/.local/share/uv/python/cpython-3.11.16-linux-x86_64-gnu/bin/python3.11"

cd "$ROOT"
echo "=== flutter pub get ==="
flutter pub get
echo "=== flutter build apk --release ==="
flutter build apk --release --target-platform android-arm64
echo "=== DONE ==="
ls -la build/app/outputs/flutter-apk/
