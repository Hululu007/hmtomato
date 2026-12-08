#!/usr/bin/env bash
# 2026.12.65 出包（用户令「还是按照 12.59 版本的剧集预览兜底吧」）：
#   选集预览图源回滚到 12.59 那三档——① 集自带图 ② TMDB 刮削剧照
#   ③ 本片剧照池 + 封面按集号轮流。12.63/12.64 的 HLS 采样 + 原生截帧
#   （EpisodeStillPlugin / episode_frame_capture / episode_frame_hls）
#   整条链路摘掉：那类站截不出图，整排只剩集号格，比封面铺垫更空。
#   12.63/12.64 的爬虫修复、分享短码修复全部保留。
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
