#!/usr/bin/env bash
# 2026.12.67 出包（用户令「添加接口能吃猫源 js，本地构建云端也构建」）：
#   ① 「添加接口」弹窗不再只按 TVBox JSON 解析：地址按形态自动分流——
#      config.json 走远程配置整批展开；.js / .js.md5 / .md5 / .zip / 目录 /
#      裸域名走猫源 js 接口（按 meta.key 逐站登记）；认不出扩展名的先试
#      配置、失败再按 js 试。
#   ② 同一个弹窗「选择本地文件」放开 json/txt/js/md5，本地 js 源码同样
#      按站展开登记。
#   ③ 站源管理页「添加」的远程配置一路同样走自动分流，下拉项与说明同步。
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
