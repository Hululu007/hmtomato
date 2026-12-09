#!/usr/bin/env bash
# 空壳版构建：剥离内置资产条目 + SHELL_ONLY 门控（不鉴权/只番茄三站/无内置区）。
# 用法：bash tools/shell_build.sh [flutter build 额外参数...]
set -euo pipefail
cd "$(dirname "$0")/.."
cp pubspec.yaml pubspec.yaml.bak
trap 'mv pubspec.yaml.bak pubspec.yaml' EXIT
python3 - <<'PY'
import re
s = open('pubspec.yaml').read()
for pat in [r'.*assets/jars/.*\n', r'.*assets/jav_code_meta.*\n',
            r'.*assets/actress_library\.html.*\n', r'.*assets/site_library/.*\n',
            r'.*assets/builtin_sites/.*\n', r'.*assets/unified_video_categories\.json.*\n']:
    s = re.sub(pat, '', s)
open('pubspec.yaml', 'w').write(s)
PY
flutter build apk --release --target-platform android-arm64 \
  --dart-define=SHELL_ONLY=true "$@"
