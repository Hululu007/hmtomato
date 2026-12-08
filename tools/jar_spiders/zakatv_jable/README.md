# 内置 Jable（zakatv.jar / ZakaJableAmns）

内置站 `jar:zakatv:ZakaJable`（🔞Jable┃JAD免代理）的实现源码与重打包脚本。
原类无源码在仓，本目录是 2026-12-08 从 jar 反编译后按 py/海阔第二轮口径
修复的版本：完整标题、女优名字去重、封面多兜底取图 + `@Referer`、
分类平铺一级（动态拉 `/categories/`，无「分类」文件夹入口）、
中文字幕直达 `/categories/chinese-subtitle/`、folder 语义字段
（`kind/vod_tag/folder_id/drill_id`，配合壳 folder 下钻）、真实分类标签、
诊断空态、详情全量标签云（`vod_tag` 全量 + 简介带标签）。
镜像域名解析（ZakaNav）、本地代理（ZakaProxy/JBProxy）、门禁（ZakaGate）
保持原样。`ZakaJable` 是别名子类，让 roster 的 className 也能解析。

## 文件

- `src/`：交付源码（`ZakaJableAmns.java` + `ZakaJable.java` 别名）
- `stubs/`：编译期 stub（Spider 基类与 Zaka* 助手），不进 dex
- `selftest/`：合成 HTML 自测（含最小 org.json）
- `build.sh`：编译 → d8 `classes132.dex` → baksmali 摘旧类 → 重打包
  `assets/jars/zakatv.jar` → 同步 MD5 指纹。合 jar 后必跑
  `flutter test test/jar_builtin_test.dart`。

## 自测

```bash
export JAVA_HOME=$HOME/workspace/tools/jdk-21.0.13+9 PATH=$JAVA_HOME/bin:$PATH
ANDROID_JAR=$HOME/workspace/tools/android-sdk/platforms/android-35/android.jar
javac --release 8 -encoding UTF-8 -cp "$ANDROID_JAR" -d /tmp/jable_selftest \
  stubs/com/github/catvod/crawler/Spider.java stubs/com/github/catvod/spider/*.java \
  selftest/org/json/JSONObject.java selftest/org/json/JSONArray.java \
  src/com/github/catvod/spider/ZakaJableAmns.java \
  src/com/github/catvod/spider/ZakaJable.java selftest/SelfTest.java
java -cp /tmp/jable_selftest:$ANDROID_JAR SelfTest
```
