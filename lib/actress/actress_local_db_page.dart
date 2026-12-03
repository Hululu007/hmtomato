import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:path/path.dart' as path;
import 'package:path_provider/path_provider.dart';

import '../services/sql_text_stream.dart' show importFailureZh;
import 'actress_adapter_neon.dart';
import 'actress_adapter_repository.dart';
import 'actress_adapter_store.dart';
import 'actress_db_manage_page.dart';
import 'actress_db_source.dart';
import 'actress_mytv_bind.dart';
import 'actress_storage_access.dart';
import 'mounted_library.dart';
import 'mounted_library_page.dart';

/// 本地数据库页（2026-12-03 用户令）：排行版旁边那颗入口打开的
/// 就是本页——把「本机上的库」一次讲清楚：
///
/// 1. 女优主库：当前生效的那份（导入激活的或外置挂的），显文件名、
///    大小、路径来源，点「数据库管理」进统一管理页（导入/激活/
///    删除都在那边，本页不写库一个字节）。
/// 2. 挂载库：另挂的 .db 全部列在这儿（名字、大小、挂载时间、
///    盘上路径），点开走 [MountedLibraryPage] 按分类浏览能播；
///    可取消挂载，也可就地「添加挂载库（选 .db 文件）」。
///
/// 口径与数据库管理页的挂载区一字不差：挂载 = 只登记路径直读，
/// 不搬数据；与女优库严格分开，不进女优名单与搜索。
class ActressLocalDbPage extends StatefulWidget {
  const ActressLocalDbPage({
    super.key,
    required this.repository,
    required this.store,
    this.mountStore,
    this.mountFilePicker,
    this.effectivePath,
    this.mainLibrarySize,
    this.openManagePage,
  });

  /// 挂载库点开要用（与数据库管理页同一套接缝）。
  final AppRepository repository;
  final LocalStore store;

  /// 挂载登记存储（测试注入假件；默认真存储）。
  final MountedLibraryStore? mountStore;

  /// 选 .db 文件（测试注入；默认真 SAF 选文件 + 流式拷贝）。
  final Future<String?> Function()? mountFilePicker;

  /// 女优主库生效路径（测试注入；默认走 [ActressDbSource]）。
  final Future<String> Function()? effectivePath;

  /// 主库大小（测试注入；默认读盘）。
  final Future<int?> Function(String path)? mainLibrarySize;

  /// 进数据库管理页（测试注入；默认真页）。
  final Widget Function()? openManagePage;

  @override
  State<ActressLocalDbPage> createState() => _ActressLocalDbPageState();
}

class _ActressLocalDbPageState extends State<ActressLocalDbPage> {
  MountedLibraryStore get _mountStore =>
      widget.mountStore ?? MountedLibraryStore.instance;

  var _entries = const <MountedLibraryEntry>[];
  var _loading = true;
  var _busy = false;
  String _mainPath = '';
  int? _mainSize;

  @override
  void initState() {
    super.initState();
    unawaited(_refresh());
  }

  Future<void> _refresh() async {
    var entries = const <MountedLibraryEntry>[];
    try {
      entries = await _mountStore.load();
    } catch (_) {
      // 登记读不到按没有挂载处理，不挡本页。
    }
    var mainPath = '';
    int? mainSize;
    try {
      mainPath = await (widget.effectivePath?.call() ??
          ActressDbSource.instance.effectiveDbPath());
    } catch (_) {
      mainPath = '';
    }
    if (mainPath.isNotEmpty) {
      try {
        mainSize = await (widget.mainLibrarySize?.call(mainPath) ??
            _defaultSize(mainPath));
      } catch (_) {
        mainSize = null;
      }
    }
    if (!mounted) return;
    setState(() {
      _entries = entries;
      _mainPath = mainPath;
      _mainSize = mainSize;
      _loading = false;
    });
  }

  static Future<int?> _defaultSize(String dbPath) async {
    try {
      final file = File(dbPath);
      if (!await file.exists()) return null;
      return await file.length();
    } catch (_) {
      return null;
    }
  }

  String _sizeText(int? bytes) {
    if (bytes == null || bytes <= 0) return '';
    final mb = bytes / (1024 * 1024);
    return '${mb.toStringAsFixed(mb >= 100 ? 0 : 1)} MB';
  }

  String _mountedAtText(int ms) {
    if (ms <= 0) return '';
    final at = DateTime.fromMillisecondsSinceEpoch(ms);
    String two(int v) => v.toString().padLeft(2, '0');
    return '${at.year}-${two(at.month)}-${two(at.day)} '
        '${two(at.hour)}:${two(at.minute)}';
  }

  Future<String?> _pickDbFile() async {
    final picker = widget.mountFilePicker;
    if (picker != null) return picker();
    // 与数据库管理页同一条 SAF 路：原生选文件拿授权、分块拷进
    // 私有目录再登记（选择器给的容器路径不一定耐久）。
    final access = ActressStorageAccess.instance;
    final pickedMap = await access.pickFile();
    final uri = pickedMap?['uri']?.toString() ?? '';
    if (uri.isEmpty) return null;
    final name = pickedMap?['name']?.toString() ?? '';
    if (!name.toLowerCase().endsWith('.db')) {
      await ActressMytvBind.instance.releaseTemporaryGrants();
      _toast('挂载只认 .db 数据库文件，请重新选');
      return null;
    }
    try {
      final support = await getApplicationSupportDirectory();
      final dir = Directory(path.join(support.path, 'mounted_dbs'));
      await dir.create(recursive: true);
      final dest = File(path.join(dir.path, name));
      await access.copyDocument(uri, dest.path);
      return dest.path;
    } catch (e) {
      _toast('没能读取所选文件：${importFailureZh(e)}');
      return null;
    } finally {
      await ActressMytvBind.instance.releaseTemporaryGrants();
    }
  }

  Future<void> _addMount() async {
    if (_busy) return;
    String? picked;
    try {
      picked = await _pickDbFile();
    } catch (e) {
      _toast('打不开选文件：${importFailureZh(e)}');
      return;
    }
    if (picked == null || picked.isEmpty) return;
    if (!picked.toLowerCase().endsWith('.db')) {
      _toast('挂载只认 .db 数据库文件，请重新选');
      return;
    }
    setState(() => _busy = true);
    try {
      await _mountStore.mount(picked);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
    await _refresh();
    _toast('已挂载，点开就能按分类看');
  }

  Future<void> _unmount(MountedLibraryEntry entry) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await _mountStore.unmount(entry.path);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
    await _refresh();
  }

  void _openMounted(MountedLibraryEntry entry) {
    unawaited(
      Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => MountedLibraryPage(
            entry: entry,
            repository: widget.repository,
            store: widget.store,
          ),
        ),
      ),
    );
  }

  Future<void> _openManage() async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      final page = widget.openManagePage?.call() ??
          ActressDbManagePage(
            repository: widget.repository,
            store: widget.store,
            mountStore: _mountStore,
          );
      await Navigator.of(context).push(
        MaterialPageRoute<void>(builder: (_) => page),
      );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
    await _refresh();
  }

  void _toast(String text) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Neon.bg,
      appBar: AppBar(
        backgroundColor: Neon.bg,
        foregroundColor: Neon.text,
        elevation: 0,
        title: const Text('本地数据库', style: TextStyle(fontSize: 17)),
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(14, 8, 14, 24),
        children: [
          _mainLibraryCard(),
          const SizedBox(height: 14),
          _mountCard(),
        ],
      ),
    );
  }

  /// 女优主库卡：当前生效的那一份，只读呈现 + 进管理页。
  Widget _mainLibraryCard() {
    final name = _mainPath.isEmpty ? '' : path.basename(_mainPath);
    final size = _sizeText(_mainSize);
    return Container(
      key: const ValueKey('local-db-main-card'),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: Neon.surface,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            '女优主库',
            style: TextStyle(
              color: Neon.text,
              fontSize: 14,
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: 6),
          if (_loading)
            const Text(
              '正在读库…',
              style: TextStyle(color: Neon.textDim, fontSize: 12),
            )
          else if (_mainPath.isEmpty)
            const Text(
              '还没激活女优库：进数据库管理导入 .sql / .sql.gz / .db，'
              '导入成功即激活。',
              style: TextStyle(color: Neon.textDim, fontSize: 12),
            )
          else ...[
            Text(
              size.isEmpty ? name : '$name（$size）',
              key: const ValueKey('local-db-main-name'),
              style: const TextStyle(color: Neon.cyan, fontSize: 13),
            ),
            const SizedBox(height: 4),
            Text(
              _mainPath,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(color: Neon.textFaint, fontSize: 11),
            ),
          ],
          const SizedBox(height: 10),
          OutlinedButton(
            key: const ValueKey('local-db-manage'),
            onPressed: _busy ? null : () => unawaited(_openManage()),
            child: const Text('数据库管理（导入 / 激活 / 删除）'),
          ),
        ],
      ),
    );
  }

  /// 挂载库卡：另挂的 .db 全列在这儿（2026-12-03 用户令：
  /// 「把挂载的 db 在新增的本地数据库界面显示」）。
  Widget _mountCard() {
    return Container(
      key: const ValueKey('local-db-mount-card'),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: Neon.surface,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Text(
                '挂载库',
                style: TextStyle(
                  color: Neon.text,
                  fontSize: 14,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(width: 6),
              Text(
                _entries.isEmpty ? '' : '${_entries.length} 个',
                style: const TextStyle(color: Neon.textDim, fontSize: 12),
              ),
            ],
          ),
          const SizedBox(height: 4),
          const Text(
            '另外挂的 .db 只登记路径直读，不搬数据；点开按分类看标题、'
            '封面，能播。和女优库分开，不进女优名单与搜索。',
            style: TextStyle(color: Neon.textDim, fontSize: 12),
          ),
          if (_entries.isEmpty)
            const Padding(
              padding: EdgeInsets.only(top: 10),
              child: Text(
                '还没有挂载库。下面「添加挂载库」选一份 .db 就行；'
                'MYTV/db 里的 .db 走一键导入会自动挂上。',
                key: ValueKey('local-db-mount-empty'),
                style: TextStyle(color: Neon.textFaint, fontSize: 12),
              ),
            )
          else
            for (final entry in _entries) ...[
              const SizedBox(height: 10),
              _mountRow(entry),
            ],
          const SizedBox(height: 12),
          OutlinedButton(
            key: const ValueKey('local-db-mount-add'),
            onPressed: _busy ? null : () => unawaited(_addMount()),
            child: const Text('添加挂载库（选 .db 文件）'),
          ),
        ],
      ),
    );
  }

  Widget _mountRow(MountedLibraryEntry entry) {
    final size = _sizeText(entry.sizeBytes);
    final mountedAt = _mountedAtText(entry.mountedAtMs);
    return Container(
      key: ValueKey('local-db-mount-${entry.path}'),
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: Neon.surfaceHigh,
        borderRadius: BorderRadius.circular(10),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: InkWell(
                  onTap: () => _openMounted(entry),
                  child: Text(
                    entry.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(color: Neon.cyan, fontSize: 13),
                  ),
                ),
              ),
              TextButton(
                key: ValueKey('local-db-unmount-${entry.path}'),
                onPressed: _busy ? null : () => unawaited(_unmount(entry)),
                child: const Text('取消挂载', style: TextStyle(fontSize: 12)),
              ),
            ],
          ),
          Text(
            [
              if (size.isNotEmpty) size,
              if (mountedAt.isNotEmpty) '挂载于 $mountedAt',
            ].join('  ·  '),
            style: const TextStyle(color: Neon.textDim, fontSize: 11),
          ),
          const SizedBox(height: 2),
          Text(
            entry.path,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(color: Neon.textFaint, fontSize: 11),
          ),
        ],
      ),
    );
  }
}
