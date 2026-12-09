// 在线挂载字幕 → MPV／MDK 内核面的接线胶水（批8 G1/G2）。
//
// 背景：`mountedSubtitle`（在线下载／本地导入／缓存直挂）此前
// 只有 EXO 面（video_player_chrome 文本层）消费；MPV 页与
// MDK 页各走自有外挂路，从未监听它。本文件把「挂载 → 内核
// 可用形态」的转换抽成纯函数（可单测），两页只剩监听＋调用：
//
// - MPV：缓存文件／本地文件包成 `ExternalSubtitle(file://…)`，
//   走现有 `_selectExternalSubtitle`（MPV/libass 原生吃 ASS，
//   效果优于 EXO 文本渲染）；无文件凭据回 null，调用方回落
//   默认外挂轨。
// - MDK：`MountedSubtitle.cues` 直转 `SubCue` 列填 `_overlayCues`，
//   `delayMs` 折进起止时间；ASS 样式丢弃只取文本，与现有 MDK
//   叠加路口径一致（选单已有「切 EXO/MPV 看样式」提示）。
// - 演员库：`KernelPlayerPage` 按内核分流直建两页，无独立接线，
//   G1/G2 落在两页内即覆盖演员库面（G3，见单测源码契约）。

import 'dart:io';

import 'package:path_provider/path_provider.dart';

import 'player_tracks.dart';
import 'subtitle_online.dart';
import 'subtitle_sub_convert.dart';

/// 挂载对应的字幕文件落盘路径（纯函数）：在线缓存
/// `<supportDir>/online_subtitles/<cacheFile>` 优先，本地导入
/// 走 `localPath`；两者皆空回 null。
String? mountedSubtitleFilePath(
  MountedSubtitle mounted,
  String supportDirPath,
) {
  if (mounted.cacheFile.isNotEmpty) {
    return '$supportDirPath/online_subtitles/${mounted.cacheFile}';
  }
  if (mounted.localPath.isNotEmpty) return mounted.localPath;
  return null;
}

/// 字幕文件名 → 外挂格式（小写扩展名，白名单内原样，其余空串）。
String subtitleFormatForFileName(String fileName) {
  final lower = fileName.toLowerCase();
  const known = {'srt', 'vtt', 'ass', 'ssa', 'ttml', 'xml'};
  final dot = lower.lastIndexOf('.');
  if (dot < 0 || dot == lower.length - 1) return '';
  final ext = lower.substring(dot + 1);
  return known.contains(ext) ? ext : '';
}

/// 挂载＋已解析的文件路径 → MPV 可直接挂的外挂字幕（纯函数，
/// 同步判文件存在）：挂载为空／关掉／无 cue／路径空／文件不
/// 在回 null，调用方回落默认外挂轨，不挡播放。
ExternalSubtitle? externalSubtitleForMountedFile(
  MountedSubtitle? mounted,
  String? filePath,
) {
  if (mounted == null ||
      !mounted.enabled ||
      mounted.cues.isEmpty ||
      filePath == null ||
      filePath.isEmpty) {
    return null;
  }
  final file = File(filePath);
  if (!file.existsSync()) return null;
  return ExternalSubtitle(
    url: Uri.file(filePath).toString(),
    name: mounted.name,
    format: subtitleFormatForFileName(filePath),
  );
}

/// MPV 页用：挂载 → `ExternalSubtitle(file://…)`；取应用支
/// 持目录失败／文件不存在回 null（调用方回落默认外挂轨）。
Future<ExternalSubtitle?> mpvExternalSubtitleForMounted(
  MountedSubtitle? mounted,
) async {
  try {
    if (mounted == null) return null;
    final dir = await getApplicationSupportDirectory();
    return externalSubtitleForMountedFile(
      mounted,
      mountedSubtitleFilePath(mounted, dir.path),
    );
  } catch (_) {
    return null;
  }
}

/// 挂载 → MDK 叠加时间条（纯函数）：`delayMs` 折进起止时间
/// （正=字幕延后，与 `MountedSubtitle.textAt` 同号）；起被
/// 压到 0、整条被压到过去的丢弃；挂载为空／关掉／无 cue 回空。
List<SubCue> mountedSubtitleOverlayCues(MountedSubtitle? mounted) {
  if (mounted == null || !mounted.enabled || mounted.cues.isEmpty) {
    return const [];
  }
  final delay = Duration(milliseconds: mounted.delayMs);
  final out = <SubCue>[];
  for (final cue in mounted.cues) {
    final start = cue.start + delay;
    final end = cue.end + delay;
    if (cue.text.isEmpty || end <= Duration.zero) continue;
    out.add(
      SubCue(
        start: start < Duration.zero ? Duration.zero : start,
        end: end,
        text: cue.text,
      ),
    );
  }
  return out;
}
