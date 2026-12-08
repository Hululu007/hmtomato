#!/usr/bin/env bash
# 2026.12.66 出包（用户令「插件市场一键安装后台自动装完弹窗 + 书架视频打开即定位播放」）：
#   ① 插件市场「一键安装」改后台静默：页头 ⚡ 图标按钮点一下就装，
#      不弹确认框、不弹进度窗，按钮原地显示 已装/总数；装完才弹结果窗
#      （成功数 / 新增站点 / 没装上的清单，可一键重试）。人离开这一页
#      也照样装完，结果留到下次进市场再弹。
#   ② 书架里收藏的影视打开即定位：开页前用本地播放历史（集 + 秒）算好
#      起播点，直接当 startPosition 交给播放器（prepare 前应用），
#      不再先从头放一下再 seek 回去。
#   12.65 的选集预览兜底（12.59 那三档）、爬虫四条、分享短码修复一并保留。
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
