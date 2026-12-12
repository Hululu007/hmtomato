/// PikPak 分享链接解析页：粘贴 mypikpak.com/s/分享id 免登录列
/// 文件，视频点开直接播（直链优先、转码流备选）；已登录
/// PikPak 时可转存到自己网盘。非视频文件分享里不给直链，
/// 界面诚实提示登录转存，不静默失败。
library;

import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;

import '../models/media_item.dart';
import '../pages/kernel_player_page.dart';
import '../widgets/xp/xp_dialog.dart';
import 'cloud_credential_store.dart';
import 'cloud_drive_factory.dart';
import 'cloud_drive_types.dart';
import 'cloud_provider_pikpak.dart';
import 'cloud_providers.dart';

/// 粘贴分享链接入口：输入框 + 打开。链接带提取码（?pwd= 或
/// 「提取码: xxxx」）自动抽取。
Future<void> openPikPakShare(
  BuildContext context, {
  PikPakProvider? provider,
}) async {
  final controller = TextEditingController();
  final pasted = await showDialog<String>(
    context: context,
    builder: (context) => XpAlertDialog(
      title: const Text('打开 PikPak 分享链接'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            '粘贴 mypikpak.com/s/… 分享链接，免登录就能列视频直接播；'
            '带提取码的链接把提取码一起粘进来。',
          ),
          const SizedBox(height: 12),
          TextField(
            controller: controller,
            maxLines: 3,
            decoration: const InputDecoration(
              border: OutlineInputBorder(),
              hintText: '粘贴分享链接',
            ),
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('取消'),
        ),
        FilledButton(
          onPressed: () => Navigator.of(context).pop(controller.text.trim()),
          child: const Text('打开'),
        ),
      ],
    ),
  );
  if (pasted == null || pasted.isEmpty || !context.mounted) return;
  final ref = parsePikPakShareLink(pasted);
  if (ref == null) {
    ScaffoldMessenger.of(context)
        .showSnackBar(const SnackBar(content: Text('这不是 PikPak 分享链接')));
    return;
  }
  await Navigator.of(context).push<void>(
    MaterialPageRoute<void>(
      builder: (_) => PikPakSharePage(
        shareRef: ref,
        passCode: pikPakSharePassCodeOf(pasted),
        provider: provider,
      ),
    ),
  );
}

class PikPakSharePage extends StatefulWidget {
  const PikPakSharePage({
    super.key,
    required this.shareRef,
    this.passCode = '',
    this.provider,
  });

  final PikPakShareRef shareRef;
  final String passCode;
  final PikPakProvider? provider;

  @override
  State<PikPakSharePage> createState() => _PikPakSharePageState();
}

class _PikPakSharePageState extends State<PikPakSharePage> {
  final _client = http.Client();
  late final PikPakProvider _provider = widget.provider ?? PikPakProvider();
  CloudCredentials? _credentials;
  String _passCodeToken = '';
  bool _loading = true;
  String _error = '';

  /// 目录栈：(parentId, 标题, 祖先 id 链)。
  final List<({String parentId, String title, List<String> ancestors})> _stack =
      [];
  List<CloudDriveFile> _files = const [];
  String _nextPageToken = '';
  bool _loadingMore = false;
  String _busyFileId = '';

  @override
  void initState() {
    super.initState();
    _stack.add((
      parentId: widget.shareRef.parentId,
      title: 'PikPak 分享',
      ancestors: const [],
    ));
    _init();
  }

  @override
  void dispose() {
    _client.close();
    super.dispose();
  }

  Future<void> _init() async {
    try {
      final store = await CloudDriveFactory.credentialStore();
      _credentials = store.load(_provider.id);
      final first = await _provider.shareFirstPage(
        _client,
        widget.shareRef,
        passCode: widget.passCode,
        credentials: _credentials,
      );
      if (!mounted) return;
      setState(() {
        _passCodeToken = first.passCodeToken;
        _applyPage(first.files);
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = e is CloudDriveException ? e.message : '分享打开失败，请检查网络后重试';
      });
    }
  }

  void _applyPage(List<CloudDriveFile> files) {
    _nextPageToken = '';
    _files = [
      for (final file in files)
        if (file.id == '__next_page_token__')
          () {
            _nextPageToken = file.extra['next_page_token'] ?? '';
            return null;
          }()
        else
          file,
    ].whereType<CloudDriveFile>().toList();
  }

  Future<void> _openFolder(CloudDriveFile folder) async {
    setState(() => _loading = true);
    try {
      final page = await _provider.shareDetailPage(
        _client,
        widget.shareRef,
        parentId: folder.id,
        passCodeToken: _passCodeToken,
        credentials: _credentials,
      );
      if (!mounted) return;
      setState(() {
        _stack.add((
          parentId: folder.id,
          title: folder.name,
          ancestors: [
            ..._stack.last.ancestors,
            _stack.last.parentId,
          ].where((id) => id.isNotEmpty).toList(),
        ));
        _applyPage(page.files);
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _loading = false);
      _snack(e is CloudDriveException ? e.message : '打开文件夹失败');
    }
  }

  Future<void> _loadMore() async {
    if (_loadingMore || _nextPageToken.isEmpty) return;
    setState(() => _loadingMore = true);
    try {
      final page = await _provider.shareDetailPage(
        _client,
        widget.shareRef,
        parentId: _stack.last.parentId,
        passCodeToken: _passCodeToken,
        pageToken: _nextPageToken,
        credentials: _credentials,
      );
      if (!mounted) return;
      final existing = _files;
      setState(() {
        _applyPage(page.files);
        _files = [...existing, ..._files];
        _loadingMore = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _loadingMore = false);
      _snack(e is CloudDriveException ? e.message : '加载更多失败');
    }
  }

  void _snack(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _play(CloudDriveFile file) async {
    if (_busyFileId.isNotEmpty) return;
    setState(() => _busyFileId = file.id);
    try {
      final link = await _provider.shareFileLink(
        _client,
        widget.shareRef,
        file,
        passCodeToken: _passCodeToken,
        credentials: _credentials,
      );
      if (!mounted) return;
      setState(() => _busyFileId = '');
      await Navigator.of(context).push<void>(
        MaterialPageRoute<void>(
          builder: (_) => KernelPlayerPage(
            bookId: 'pikpak-share:${widget.shareRef.shareId}:${file.id}',
            kind: 'video',
            title: file.name,
            cover: file.thumbnailUrl,
            eps: [Chapter(itemId: file.id, title: file.name, volumeName: '')],
            startIndex: 0,
            contentLoader: (_) async => {
              'video_url': link.url,
              'key_hex': '',
              if (link.headers.isNotEmpty) 'headers': link.headers,
            },
          ),
        ),
      );
    } catch (e) {
      if (!mounted) return;
      setState(() => _busyFileId = '');
      _snack(e is CloudDriveException ? e.message : '取播放地址失败');
    }
  }

  Future<void> _restore(CloudDriveFile file) async {
    final credentials = _credentials;
    if (credentials == null) {
      _snack('先登录 PikPak 才能转存到自己网盘');
      return;
    }
    if (_busyFileId.isNotEmpty) return;
    setState(() => _busyFileId = file.id);
    try {
      await _provider.restoreShareFile(
        _client,
        credentials,
        widget.shareRef,
        file,
        passCodeToken: _passCodeToken,
        ancestorIds: _stack.last.ancestors,
      );
      if (!mounted) return;
      setState(() => _busyFileId = '');
      _snack('已转存到你的 PikPak 网盘');
    } catch (e) {
      if (!mounted) return;
      setState(() => _busyFileId = '');
      _snack(e is CloudDriveException ? e.message : '转存失败');
    }
  }

  String _sizeText(int bytes) {
    if (bytes <= 0) return '';
    if (bytes >= 1 << 30) {
      return '${(bytes / (1 << 30)).toStringAsFixed(2)} GB';
    }
    if (bytes >= 1 << 20) return '${(bytes / (1 << 20)).toStringAsFixed(1)} MB';
    return '${(bytes / 1024).toStringAsFixed(0)} KB';
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: _stack.length <= 1,
      onPopInvokedWithResult: (didPop, _) async {
        if (didPop || _stack.length <= 1) return;
        setState(() => _loading = true);
        _stack.removeLast();
        try {
          final page = await _provider.shareDetailPage(
            _client,
            widget.shareRef,
            parentId: _stack.last.parentId,
            passCodeToken: _passCodeToken,
            credentials: _credentials,
          );
          if (!mounted) return;
          setState(() {
            _applyPage(page.files);
            _loading = false;
          });
        } catch (e) {
          if (!mounted) return;
          setState(() => _loading = false);
          _snack(e is CloudDriveException ? e.message : '返回上一级失败');
        }
      },
      child: Scaffold(
        appBar: AppBar(title: Text(_stack.last.title)),
        body: _loading
            ? const Center(child: CircularProgressIndicator())
            : _error.isNotEmpty
            ? Center(
                child: Padding(
                  padding: const EdgeInsets.all(24),
                  child: Text(_error, textAlign: TextAlign.center),
                ),
              )
            : ListView.builder(
                itemCount: _files.length + (_nextPageToken.isNotEmpty ? 1 : 0),
                itemBuilder: (context, index) {
                  if (index >= _files.length) {
                    return ListTile(
                      title: Center(
                        child: _loadingMore
                            ? const CircularProgressIndicator()
                            : const Text('加载更多'),
                      ),
                      onTap: _loadMore,
                    );
                  }
                  final file = _files[index];
                  final isVideo = file.kind == CloudFileKind.video;
                  return ListTile(
                    leading: Icon(
                      file.isFolder
                          ? Icons.folder
                          : isVideo
                          ? Icons.movie
                          : Icons.insert_drive_file,
                    ),
                    title: Text(file.name),
                    subtitle: Text(
                      [
                        if (file.isFolder) '文件夹',
                        if (!file.isFolder && !isVideo) '非视频（转存后取）',
                        _sizeText(file.sizeBytes),
                      ].where((s) => s.isNotEmpty).join(' · '),
                    ),
                    trailing: _busyFileId == file.id
                        ? const SizedBox(
                            width: 20,
                            height: 20,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : file.isFolder
                        ? const Icon(Icons.chevron_right)
                        : Wrap(
                            spacing: 4,
                            children: [
                              if (isVideo)
                                IconButton(
                                  icon: const Icon(Icons.play_arrow),
                                  tooltip: '播放',
                                  onPressed: () => _play(file),
                                ),
                              IconButton(
                                icon: const Icon(Icons.save_alt),
                                tooltip: '转存到自己网盘',
                                onPressed: () => _restore(file),
                              ),
                            ],
                          ),
                    onTap: file.isFolder
                        ? () => _openFolder(file)
                        : isVideo
                        ? () => _play(file)
                        : () => _restore(file),
                  );
                },
              ),
      ),
    );
  }
}
