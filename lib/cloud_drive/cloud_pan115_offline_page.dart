/// 115 离线任务页（网盘页 115 卡片的「离线任务」入口，仅登录后可用）。
///
/// 进页自动拉一次任务列表 + 配额，支持手动刷新（右上角按钮 +
/// 下拉刷新）。数据层三个函数（任务/配额/搜索）都可注入假件，
/// 生产缺省走引擎单例：任务与配额走引擎的 115 离线客户端，
/// 点已完成任务先按任务名搜文件、搜到就拼条目走现有的
/// openDramaSiteItem 浏览/播放链。
///
/// 状态推导只认 Pan115OfflineTask 的真实字段（done / percent）：
/// done →「已完成」；percent 在 (0,1) →「下载中 x%」；其余
/// （percent 为 0 且未完成）→「等待中」。接口没有失败态字段，
/// 这里不假造失败状态。
library;

import 'dart:async';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../services/drama_site_content.dart';
import '../services/drama_site_play.dart';
import '../services/public_folder.dart';
import 'auto_offline.dart';
import 'clipboard_magnet.dart';
import 'cloud_115_offline.dart';
import 'cloud_drive_engine.dart';
import 'cloud_drive_factory.dart';
import 'cloud_drive_types.dart';
import 'cloud_providers.dart';
import 'magnet_offline.dart';
import 'torrent_file.dart';
import 'torrent_scan.dart';

typedef Pan115TasksLoader = Future<List<Pan115OfflineTask>> Function();
typedef Pan115QuotaLoader = Future<({int total, int used})?> Function();
typedef Pan115FileSearcher =
    Future<List<CloudDriveFile>> Function(String keyword);
typedef Pan115FileOpener =
    Future<void> Function(BuildContext context, CloudDriveFile file);
typedef Pan115MagnetSubmitter = Future<Pan115SubmitResult> Function(String url);
typedef Pan115ClipboardReader = Future<String?> Function();

/// 选种子文件：回所选文件（文件名 + 字节），取消回空表。
typedef Pan115TorrentPicker =
    Future<List<({String name, List<int> bytes})>> Function();

/// 扫种子目录（MYTV/种子）：生产走真实文件系统，测试注入。
typedef Pan115TorrentScanner = Future<TorrentDirScan> Function();

/// 任务状态文案（只由 done/percent 推导，见文件头）。
String pan115OfflineTaskStatusLabel(Pan115OfflineTask task) {
  if (task.done) return '已完成';
  if (task.percent > 0) {
    final pct = (task.percent * 100).floor().clamp(0, 99);
    return '下载中 $pct%';
  }
  return '等待中';
}

class CloudPan115OfflinePage extends StatefulWidget {
  const CloudPan115OfflinePage({
    super.key,
    this.loadTasks,
    this.loadQuota,
    this.searchFiles,
    this.openFile,
    this.submitMagnet,
    this.readClipboard,
    this.pickTorrents,
    this.scanTorrents,
  });

  /// 注入接缝（组件测试用）；为空走引擎单例的生产实现。
  final Pan115TasksLoader? loadTasks;
  final Pan115QuotaLoader? loadQuota;
  final Pan115FileSearcher? searchFiles;
  final Pan115FileOpener? openFile;
  final Pan115MagnetSubmitter? submitMagnet;
  final Pan115ClipboardReader? readClipboard;
  final Pan115TorrentPicker? pickTorrents;
  final Pan115TorrentScanner? scanTorrents;

  static Future<List<Pan115OfflineTask>> _defaultLoadTasks() async {
    final engine = await CloudDriveFactory.engine();
    return engine.pan115OfflineClient()?.listTasks() ?? const [];
  }

  static Future<({int total, int used})?> _defaultLoadQuota() async {
    final engine = await CloudDriveFactory.engine();
    return engine.pan115OfflineClient()?.quota();
  }

  static Future<List<CloudDriveFile>> _defaultSearch(String keyword) async {
    final engine = await CloudDriveFactory.engine();
    return engine.searchPan115Files(keyword);
  }

  static Future<Pan115SubmitResult> _defaultSubmit(String url) async {
    final engine = await CloudDriveFactory.engine();
    final client = engine.pan115OfflineClient();
    if (client == null) {
      throw CloudDriveException('未登录 115 网盘');
    }
    return client.submitOffline(url);
  }

  static Future<String?> _defaultClipboard() async {
    final data = await Clipboard.getData(Clipboard.kTextPlain);
    return data?.text;
  }

  /// 系统文件选择器多选 .torrent（迅雷保存的种子同格式），
  /// 种子文件小、整份读字节解析；取消回空表。
  static Future<List<({String name, List<int> bytes})>>
  _defaultPickTorrents() async {
    final files = await openFiles(
      acceptedTypeGroups: const [
        XTypeGroup(
          label: '种子文件',
          extensions: ['torrent'],
          mimeTypes: ['application/x-bittorrent'],
        ),
      ],
    );
    return [
      for (final file in files)
        (name: file.name, bytes: await file.readAsBytes()),
    ];
  }

  static Future<void> _defaultOpen(BuildContext context, CloudDriveFile file) {
    return openDramaSiteItem(
      context,
      'cloud:pan115',
      DramaSiteItem(
        id: CloudDriveEngine.dramaId('pan115', file.id),
        title: file.name,
        cover: file.thumbnailUrl,
      ),
    );
  }

  @override
  State<CloudPan115OfflinePage> createState() => _CloudPan115OfflinePageState();
}

class _CloudPan115OfflinePageState extends State<CloudPan115OfflinePage> {
  List<Pan115OfflineTask>? _tasks;
  ({int total, int used})? _quota;
  String? _error;
  bool _refreshing = false;
  bool _opening = false;
  final _magnetController = TextEditingController();
  bool _submittingBatch = false;
  bool _importingTorrents = false;
  List<MagnetBatchItemResult> _batchResults = const [];
  List<MagnetBatchItemResult> _torrentResults = const [];
  String? _scanNote;
  bool _scanNeedsPermission = false;

  Pan115TasksLoader get _loadTasks =>
      widget.loadTasks ?? CloudPan115OfflinePage._defaultLoadTasks;
  Pan115QuotaLoader get _loadQuota =>
      widget.loadQuota ?? CloudPan115OfflinePage._defaultLoadQuota;
  Pan115FileSearcher get _search =>
      widget.searchFiles ?? CloudPan115OfflinePage._defaultSearch;
  Pan115FileOpener get _open =>
      widget.openFile ?? CloudPan115OfflinePage._defaultOpen;
  Pan115MagnetSubmitter get _submit =>
      widget.submitMagnet ?? CloudPan115OfflinePage._defaultSubmit;
  Pan115ClipboardReader get _clipboard =>
      widget.readClipboard ?? CloudPan115OfflinePage._defaultClipboard;
  Pan115TorrentPicker get _pickTorrents =>
      widget.pickTorrents ?? CloudPan115OfflinePage._defaultPickTorrents;
  Pan115TorrentScanner get _scanTorrents =>
      widget.scanTorrents ?? scanMytvTorrentDirectory;

  @override
  void initState() {
    super.initState();
    unawaited(_refresh());
    unawaited(_fillFromClipboard());
    unawaited(_scanTorrentDirectory());
  }

  @override
  void dispose() {
    _magnetController.dispose();
    super.dispose();
  }

  /// 进页自动检测剪贴板：有磁力、输入框为空、且这批没填过
  /// 没交过（已处理签名）才自动填入；无磁力/读不到剪贴板
  /// （鸿蒙容器权限等）静默跳过，不弹窗不报错。填入即记
  /// 签名——清掉或退出重进，剪贴板还是同一批不会再填回来。
  Future<void> _fillFromClipboard() async {
    try {
      final text = await _clipboard();
      final handled = await ClipboardMagnetHandled.read();
      if (!mounted) return;
      final fill = clipboardMagnetFill(
        clipboardText: text,
        currentInput: _magnetController.text,
        handledSignature: handled,
      );
      if (fill == null) return;
      _magnetController.text = fill.links.join('\n');
      unawaited(ClipboardMagnetHandled.record(fill.signature));
      setState(() {});
    } catch (_) {}
  }

  Future<void> _submitBatch() async {
    if (_submittingBatch || _importingTorrents) return;
    final links = extractMagnetLinks(_magnetController.text);
    if (links.isEmpty) {
      _snack('没识别到磁力链接，粘贴磁力后重试');
      return;
    }
    setState(() {
      _submittingBatch = true;
      _batchResults = const [];
    });
    final results = await submitMagnetBatch(
      links,
      submit: _submit,
      onProgress: (done, total, item) {
        if (mounted) {
          setState(() => _batchResults = [..._batchResults, item]);
        }
      },
    );
    if (!mounted) return;
    final ok = results.where((r) => r.ok).length;
    setState(() {
      _submittingBatch = false;
      // 点一键离线后自动清输入框：成功的清掉，失败的留框里
      // 方便重试；全部失败则原样保留并在结果行如实报错。
      _magnetController.text = results
          .where((r) => !r.ok)
          .map((r) => r.url)
          .join('\n');
    });
    if (ok > 0) {
      // 交过的这批记已处理签名 + 已提交指纹：剪贴板同一批
      // 不再自动填，种子导入同 infohash 跳过不重复交。
      unawaited(ClipboardMagnetHandled.recordLinks(links));
      for (final r in results.where((r) => r.ok)) {
        unawaited(_markSubmitted(r.url));
      }
      unawaited(_refresh());
    }
    _snack('批量离线完成：成功 $ok / 共 ${results.length}');
  }

  Future<void> _markSubmitted(String url) async {
    try {
      await SubmittedOfflineLinks.add(offlineLinkFingerprint(url));
    } catch (_) {}
  }

  Future<bool> _wasSubmitted(String url) async {
    try {
      return await SubmittedOfflineLinks.contains(
        offlineLinkFingerprint(url),
      );
    } catch (_) {
      return false;
    }
  }

  /// 手动导入种子文件（兜底入口）：多选 .torrent 逐个处理。
  Future<void> _importTorrents() async {
    if (_submittingBatch || _importingTorrents) return;
    List<({String name, List<int> bytes})> picked;
    try {
      picked = await _pickTorrents();
    } catch (_) {
      _snack('打开文件选择器失败，请重试');
      return;
    }
    if (picked.isEmpty || !mounted) return;
    final submitted = await _processTorrents([
      for (final f in picked)
        TorrentScanFile(name: f.name, bytes: f.bytes, signature: ''),
    ]);
    _snack('种子导入完成：提交 $submitted / 共 ${picked.length}');
  }

  /// 进页自动扫描种子目录（主路径）：扫
  /// /storage/emulated/0/MYTV/种子/ 下新种子自动提交离线，
  /// 已处理过的跳过；目录不存在/没权限如实提示不打扰。
  Future<void> _scanTorrentDirectory() async {
    if (_importingTorrents) return;
    TorrentDirScan scan;
    try {
      scan = await _scanTorrents();
    } catch (_) {
      return;
    }
    if (!mounted) return;
    if (!scan.directoryExists) {
      setState(() {
        _scanNeedsPermission = !scan.hasAccess;
        _scanNote = scan.hasAccess
            ? '把种子文件放到 ${scan.directoryPath}/，进本页自动离线'
            : '读不到种子目录 ${scan.directoryPath}/：'
                  '需要全部文件访问权限，开启后把种子放进去，进本页自动离线';
      });
      return;
    }
    if (!scan.hasAccess && scan.files.isEmpty && scan.skippedProcessed == 0) {
      setState(() {
        _scanNeedsPermission = true;
        _scanNote =
            '读不到种子目录 ${scan.directoryPath}/：'
            '需要全部文件访问权限，开启后把种子放进去，进本页自动离线';
      });
      return;
    }
    setState(() {
      _scanNeedsPermission = false;
      _scanNote = scan.files.isEmpty
          ? (scan.skippedProcessed > 0
                ? '种子目录已扫：${scan.skippedProcessed} 个种子都处理过了，'
                      '新种子放进 ${scan.directoryPath}/ 后进本页自动离线'
                : '种子目录是空的：把种子文件放到 ${scan.directoryPath}/，'
                      '进本页自动离线')
          : '种子目录发现 ${scan.files.length} 个新种子，自动离线中…';
    });
    if (scan.files.isEmpty) return;
    final submitted = await _processTorrents(scan.files);
    if (!mounted) return;
    setState(() {
      _scanNote =
          '种子目录扫描完成：提交 $submitted / 新种子 ${scan.files.length}'
          '${scan.skippedProcessed > 0 ? '，已处理跳过 ${scan.skippedProcessed}' : ''}';
    });
  }

  /// 逐个处理种子：解析 infohash 拼磁力走同一条提交链；
  /// 本批重复/已离线过跳过，解析不了/提交失败逐条如实
  /// 显示，不静默吞。回实际提交成功数。带文件签名的
  /// （目录扫描）处理完记已处理表——提交失败不记，下次
  /// 进页自动重试；解析失败记（文件不变不重复报错）。
  Future<int> _processTorrents(List<TorrentScanFile> files) async {
    setState(() {
      _importingTorrents = true;
      _torrentResults = const [];
    });
    final results = <MagnetBatchItemResult>[];
    final seenHashes = <String>{};
    var submitted = 0;
    for (final file in files) {
      MagnetBatchItemResult item;
      var markProcessed = file.signature.isNotEmpty;
      try {
        final info = parseTorrentFile(file.bytes);
        final label = info.name.isEmpty ? file.name : info.name;
        if (!seenHashes.add(info.infoHash)) {
          item = MagnetBatchItemResult(label, true, '本批重复种子，跳过');
        } else if (await _wasSubmitted(info.magnetUrl)) {
          item = MagnetBatchItemResult(label, true, '已离线过，跳过');
        } else {
          final r = await _submit(info.magnetUrl);
          if (r.ok) {
            submitted++;
            unawaited(_markSubmitted(info.magnetUrl));
            item = MagnetBatchItemResult(
              label,
              true,
              MagnetOfflineSubmitter.successMessage,
            );
          } else {
            markProcessed = false;
            item = MagnetBatchItemResult(
              label,
              false,
              MagnetOfflineSubmitter.genericFailureMessage,
            );
          }
        }
      } on TorrentParseException catch (e) {
        item = MagnetBatchItemResult(file.name, false, e.message);
      } catch (e) {
        markProcessed = false;
        item = MagnetBatchItemResult(
          file.name,
          false,
          MagnetOfflineSubmitter.failureMessageOf(e),
        );
      }
      if (markProcessed) {
        unawaited(ProcessedTorrentFiles.add(file.signature));
      }
      results.add(item);
      if (mounted) setState(() => _torrentResults = [...results]);
    }
    if (mounted) setState(() => _importingTorrents = false);
    if (submitted > 0) unawaited(_refresh());
    return submitted;
  }

  Future<void> _refresh() async {
    if (_refreshing) return;
    _refreshing = true;
    if (mounted && _tasks == null) setState(() {});
    List<Pan115OfflineTask>? tasks;
    String? error;
    try {
      tasks = await _loadTasks();
    } catch (e) {
      error = e is CloudDriveException ? e.message : '离线任务加载失败，请检查网络后重试';
    }
    // 配额拉不到不挡任务列表：回 null 整行不显（页面口径）。
    ({int total, int used})? quota;
    try {
      quota = await _loadQuota();
    } catch (_) {
      quota = null;
    }
    _refreshing = false;
    if (!mounted) return;
    setState(() {
      if (tasks != null) _tasks = tasks;
      _error = error;
      _quota = quota;
    });
  }

  void _snack(String text) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..clearSnackBars()
      ..showSnackBar(SnackBar(content: Text(text)));
  }

  /// 点任务：未完成只提示当前状态、不做别的；已完成先按任务
  /// 名搜文件，搜到（第一个非文件夹结果）走现有浏览/播放链，
  /// 搜不到提示去网盘目录的离线下载文件夹里找。
  Future<void> _onTaskTap(Pan115OfflineTask task) async {
    if (!task.done) {
      _snack('这个任务还没下载完（${pan115OfflineTaskStatusLabel(task)}）');
      return;
    }
    if (_opening) return;
    _opening = true;
    try {
      final files = await _search(task.name);
      if (!mounted) return;
      CloudDriveFile? target;
      for (final file in files) {
        if (!file.isFolder) {
          target = file;
          break;
        }
      }
      if (target == null) {
        _snack('没在网盘里搜到这个文件，去网盘目录的离线下载文件夹里找找');
        return;
      }
      await _open(context, target);
    } catch (e) {
      _snack(e is CloudDriveException ? e.message : '搜索网盘文件失败，请稍后重试');
    } finally {
      _opening = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('115 离线任务'),
        actions: [
          IconButton(
            icon: const Icon(Icons.refresh),
            tooltip: '刷新',
            onPressed: () => unawaited(_refresh()),
          ),
        ],
      ),
      body: _buildBody(),
    );
  }

  Widget _buildBody() {
    final tasks = _tasks;
    if (tasks == null && _error == null) {
      return const Center(child: CircularProgressIndicator());
    }
    if (tasks == null && _error != null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text('离线任务加载失败：$_error'),
              const SizedBox(height: 12),
              FilledButton(
                onPressed: () => unawaited(_refresh()),
                child: const Text('重试'),
              ),
            ],
          ),
        ),
      );
    }
    final rows = tasks ?? const <Pan115OfflineTask>[];
    return RefreshIndicator(
      onRefresh: _refresh,
      child: ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.all(16),
        children: [
          Card(
            key: const ValueKey('pan115-magnet-batch'),
            margin: const EdgeInsets.only(bottom: 12),
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  TextField(
                    key: const ValueKey('pan115-magnet-input'),
                    controller: _magnetController,
                    minLines: 2,
                    maxLines: 5,
                    decoration: const InputDecoration(
                      labelText: '磁力链接（可批量粘贴多条）',
                      hintText: 'magnet:?xt=urn:btih:...',
                      border: OutlineInputBorder(),
                    ),
                  ),
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      Expanded(
                        child: FilledButton(
                          key: const ValueKey('pan115-magnet-submit'),
                          onPressed: _submittingBatch || _importingTorrents
                              ? null
                              : () => unawaited(_submitBatch()),
                          child: Text(
                            _submittingBatch
                                ? '提交中 ${_batchResults.length} 条…'
                                : '一键全部离线',
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      OutlinedButton(
                        key: const ValueKey('pan115-torrent-import'),
                        onPressed: _submittingBatch || _importingTorrents
                            ? null
                            : () => unawaited(_importTorrents()),
                        child: Text(
                          _importingTorrents ? '导入中…' : '导入种子文件',
                        ),
                      ),
                    ],
                  ),
                  for (var i = 0; i < _batchResults.length; i++)
                    Padding(
                      key: ValueKey('pan115-magnet-result-$i'),
                      padding: const EdgeInsets.only(top: 6),
                      child: Text(
                        '${_batchResults[i].ok ? '✓' : '✗'} '
                        '${_batchResults[i].message}：'
                        '${_batchResults[i].url}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: _batchResults[i].ok
                              ? null
                              : Theme.of(context).colorScheme.error,
                        ),
                      ),
                    ),
                  if (_scanNote != null)
                    Padding(
                      key: const ValueKey('pan115-torrent-scan-note'),
                      padding: const EdgeInsets.only(top: 8),
                      child: Text(
                        _scanNote!,
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                    ),
                  if (_scanNeedsPermission)
                    Padding(
                      padding: const EdgeInsets.only(top: 4),
                      child: Align(
                        alignment: Alignment.centerLeft,
                        child: TextButton(
                          key: const ValueKey('pan115-torrent-permission'),
                          onPressed: () async {
                            final opened =
                                await PublicFolder.requestAllFilesAccess();
                            if (!opened) {
                              _snack(
                                '设置页打不开，请手动到系统设置 → 应用 → '
                                '鸿蒙视界 → 权限，开启「所有文件访问权限」',
                              );
                            }
                          },
                          child: const Text('获取全部文件权限'),
                        ),
                      ),
                    ),
                  for (var i = 0; i < _torrentResults.length; i++)
                    Padding(
                      key: ValueKey('pan115-torrent-result-$i'),
                      padding: const EdgeInsets.only(top: 6),
                      child: Text(
                        '${_torrentResults[i].ok ? '✓' : '✗'} '
                        '${_torrentResults[i].message}：'
                        '${_torrentResults[i].url}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: _torrentResults[i].ok
                              ? null
                              : Theme.of(context).colorScheme.error,
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
          if (_error != null) ...[
            Text(
              '刷新失败：$_error（下面是上次拉到的列表）',
              style: TextStyle(color: Theme.of(context).colorScheme.error),
            ),
            const SizedBox(height: 8),
          ],
          if (_quota != null)
            Padding(
              key: const ValueKey('pan115-offline-quota'),
              padding: const EdgeInsets.only(bottom: 12),
              child: Text(
                '离线配额：已用 ${_quota!.used} / 共 ${_quota!.total}',
                style: const TextStyle(fontWeight: FontWeight.bold),
              ),
            ),
          if (rows.isEmpty)
            const Padding(
              padding: EdgeInsets.only(top: 32),
              child: Center(child: Text('暂无离线任务')),
            ),
          for (var i = 0; i < rows.length; i++)
            Card(
              key: ValueKey('pan115-offline-task-$i'),
              margin: const EdgeInsets.only(bottom: 8),
              child: ListTile(
                title: Text(
                  rows[i].name,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
                subtitle: Text(pan115OfflineTaskStatusLabel(rows[i])),
                trailing: rows[i].done
                    ? const Icon(Icons.play_circle_outline)
                    : null,
                onTap: () => unawaited(_onTaskTap(rows[i])),
              ),
            ),
        ],
      ),
    );
  }
}
