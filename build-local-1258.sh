#!/usr/bin/env bash
# 2026.12.58 出包：
#   0) 站点库弹窗标题改「选择站点」+ 共 N 站；一键检测缩成 30×30 小图标、
#      跑起来显示「检测中 X/Y」；whos 整站爬取的多通道取页修复（502/挑战页
#      自动换路、失败文案中文短句）；非内置站长按菜单加「爬取数据」直接
#      预置目标站并开爬取窗口
#   以下为 2026.12.57 既有：
#   1) 站源管理：删掉「导入数据库」统一导入入口（页尾逐文件导入、源检测照旧）
#   2) 站点库弹窗左上角「一键检测」：后台静默批量扫、不弹确认框，跑完弹报告，
#      失效站打「失效」角标并沉底、有效站自动置顶（结果落盘，重启还在）
#   3) 书架/收藏点开提速：目录落盘缓存 + 冷启动读回（上游刷新退后台）
#   4) 播放/阅读记忆补齐：图片浏览、听书、短剧内嵌、漫画、小说全部续播续读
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
