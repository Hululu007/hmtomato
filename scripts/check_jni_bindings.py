#!/usr/bin/env python3
"""JNI 绑定体检验证（2026-12-29）。

背景：App 包名迁到 com.hongmeng.fanqie 后，native/quickjs/quickjs_jni.c
与 native/android/tempo_jni_bridge.c 的导出符号还停在旧包名
com.fanrenxiuxianguanyingchuan，JNI 按「包名_类名_方法名」查不到就
UnsatisfiedLinkError —— 海阔规则 JS 一行都跑不了（界面「规则执行失败，
请稍后重试」），听书倍速链也建不起来。而 .so 能正常加载，status 照旧
报可用，故障被彻底掩盖。2026-12-07 包名再迁到 com.hongmeng.shijie，
同一类风险仍适用（本脚本从 build.gradle.kts 读当前 namespace，不写死）。

本脚本静态断言三件事，任一不满足退出非 0：

1. 导出 Java_* 符号的 C 文件必须有 JNI_OnLoad（RegisterNatives 让绑定
   与符号名解耦，包名再改也不会静默失效）；
2. 文件里引用的每个 <包.类> 要么在本仓库 Kotlin 侧真实存在，要么明写
   在同一文件的候选类名表里（同源多 App 的合法候选）；
3. 至少有一个绑定指向本仓库真实存在的 Kotlin 类（要么当前 namespace 下
   的桥类，要么像 com.example.shortplay.CryptoNative 这种自带包名的库）。

用法：python3 scripts/check_jni_bindings.py [工程根目录]
"""

from __future__ import annotations

import re
import sys
from pathlib import Path

FQCN_LITERAL = re.compile(r'"((?:com|cn|org)/[A-Za-z0-9_/]+)"')


def read_namespace(root: Path) -> str:
    gradle = root / "android" / "app" / "build.gradle.kts"
    text = gradle.read_text(encoding="utf-8", errors="replace")
    match = re.search(r'namespace\s*=\s*"([^"]+)"', text)
    if not match:
        raise SystemExit(f"FAIL 读不到 namespace：{gradle}")
    return match.group(1)


def kotlin_classes(root: Path) -> set[str]:
    """Kotlin 侧全部 (包名.类名)，含 class / object / interface。"""
    found: set[str] = set()
    decl = re.compile(
        r"^\s*(?:@\w+(?:\([^)]*\))?\s*)*"
        r"(?:public\s+|internal\s+|private\s+|open\s+|abstract\s+|final\s+|data\s+|sealed\s+)*"
        r"(?:class|object|interface)\s+([A-Za-z_]\w*)",
        re.MULTILINE,
    )
    for path in (root / "android" / "app" / "src" / "main" / "kotlin").rglob("*.kt"):
        text = path.read_text(encoding="utf-8", errors="replace")
        pkg = re.search(r"^package\s+([\w.]+)", text, re.MULTILINE)
        if not pkg:
            continue
        for name in decl.findall(text):
            found.add(f"{pkg.group(1)}.{name}")
    return found


def symbols(source: str) -> set[str]:
    """Java_ 导出符号 → 点分全名。

    包名里可能带下划线，无法无条件还原；按「最后两段是 类名_方法名」
    切分，类名首字母大写的惯例足以覆盖本工程的写法。
    """
    refs: set[str] = set()
    for sym in re.findall(r"\bJava_([A-Za-z0-9_]+)", source):
        parts = sym.split("_")
        if len(parts) < 3:
            continue
        pkg = ".".join(parts[:-2])
        cls = parts[-2]
        if cls[:1].isupper():
            refs.add(f"{pkg}.{cls}")
    return refs


def find_classes(source: str) -> set[str]:
    refs: set[str] = set()
    for literal in FQCN_LITERAL.findall(source):
        parts = literal.strip("/").split("/")
        if len(parts) >= 2 and parts[-1][:1].isupper():
            refs.add(".".join(parts))
    return refs


def main() -> int:
    root = Path(sys.argv[1] if len(sys.argv) > 1 else ".").resolve()
    namespace = read_namespace(root)
    classes = kotlin_classes(root)
    if not classes:
        raise SystemExit("FAIL 一个 Kotlin 类都没扫到，路径不对？")

    failures: list[str] = []
    checked: list[str] = []

    for path in sorted((root / "native").rglob("*.c")):
        text = path.read_text(encoding="utf-8", errors="replace")
        exported = symbols(text)
        if not exported and not find_classes(text):
            continue
        checked.append(path.relative_to(root).as_posix())

        if exported and "JNI_OnLoad" not in text:
            failures.append(
                f"{path.relative_to(root)}: 有 Java_* 导出符号却没有 JNI_OnLoad"
            )

        known = exported | find_classes(text)
        for fqcn in sorted(known):
            if fqcn in classes:
                continue
            # 候选类名表里明写的两种都放行：本 namespace 的类必须真实存在
            # （tempo 桥把 SpeechTempo 写成 SpeechTempoProcessor 的前身就是
            # 这么漏过去的）；别的 namespace 是同源 App 的宿主类，本地仓库
            # 本来就没有它们的 Kotlin 源码，只要求写法合法即可。
            if fqcn.startswith(namespace + "."):
                failures.append(
                    f"{path.relative_to(root)}: 候选类名 {fqcn} 在本仓库 Kotlin 侧不存在"
                    f"（当前 namespace {namespace} 下的类名必须与 Kotlin 声明一致）"
                )
                continue
            slash = fqcn.replace(".", "/")
            if f'"{slash}"' in text:
                continue
            failures.append(f"{path.relative_to(root)}: {fqcn} 在 Kotlin 侧不存在，也不在候选表里")

        if not any(fqcn in classes for fqcn in known):
            failures.append(
                f"{path.relative_to(root)}: 没有任何绑定指向本仓库真实存在的 Kotlin 类"
                f"（当前 namespace {namespace}）"
            )

    if failures:
        print("JNI_BINDINGS_FAIL")
        for item in failures:
            print(" -", item)
        return 1
    print(f"JNI_BINDINGS_OK namespace={namespace} files={','.join(checked)}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
