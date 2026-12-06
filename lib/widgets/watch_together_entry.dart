import 'dart:async';

import 'package:flutter/material.dart';

import '../models/media_item.dart';
import '../pages/watch_room_page.dart';
import '../services/api_client.dart';
import '../services/episode_source_cache.dart';
import '../watch_together/watch_room_session.dart';

/// 「一起看」入口：昵称 → 建房（可设密码）/ 填 6 位房号进房。
///
/// 与 `星辰 1.4.1` 的入口弹窗同一套交互：没有账号、没有服务器，
/// 房间就是一个 MQTT 主题，6 位房号即地址。
Future<void> openWatchTogether(
  BuildContext context, {
  required String title,
  required List<Chapter> eps,
  required int startIndex,
  Future<EpisodeSource> Function(Chapter episode)? resolver,
}) async {
  if (eps.isEmpty) {
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(const SnackBar(content: Text('目录还没加载好，先等目录出来再开房间')));
    return;
  }
  final resolve = resolver ?? _defaultResolver;
  final result = await showDialog<_RoomIntent>(
    context: context,
    builder: (context) => const _WatchTogetherDialog(),
  );
  if (result == null || !context.mounted) return;
  await Navigator.push(
    context,
    MaterialPageRoute<void>(
      builder: (_) => WatchRoomPage(
        roomId: result.roomId,
        nickname: result.nickname,
        isHost: result.isHost,
        password: result.password,
        title: title,
        eps: eps,
        startIndex: startIndex,
        resolver: resolve,
      ),
    ),
  );
}

Future<EpisodeSource> _defaultResolver(Chapter episode) async {
  final payload = await ApiClient.instance.content(
    episode.itemId,
    tab: '短剧',
    mode: 'stream',
    timeout: ApiClient.dramaPlayTimeout,
  );
  return EpisodeSource.fromResponse(payload);
}

class _RoomIntent {
  const _RoomIntent({
    required this.roomId,
    required this.nickname,
    required this.isHost,
    this.password = '',
  });

  final String roomId;
  final String nickname;
  final bool isHost;
  final String password;
}

class _WatchTogetherDialog extends StatefulWidget {
  const _WatchTogetherDialog();

  @override
  State<_WatchTogetherDialog> createState() => _WatchTogetherDialogState();
}

class _WatchTogetherDialogState extends State<_WatchTogetherDialog> {
  final TextEditingController _nickname = TextEditingController();
  final TextEditingController _roomCode = TextEditingController();
  final TextEditingController _password = TextEditingController();
  String? _hint;
  bool _joinMode = false;

  @override
  void dispose() {
    _nickname.dispose();
    _roomCode.dispose();
    _password.dispose();
    super.dispose();
  }

  String get _name {
    final value = _nickname.text.trim();
    return value.isEmpty ? '房客' : value;
  }

  void _create() {
    Navigator.pop(
      context,
      _RoomIntent(
        roomId: WatchRoomSession.newRoomId(),
        nickname: _name,
        isHost: true,
        password: _password.text.trim(),
      ),
    );
  }

  void _join() {
    final code = _roomCode.text.trim();
    if (!RegExp(r'^\d{6}$').hasMatch(code)) {
      setState(() => _hint = '房号是 6 位数字，问一嘴房主');
      return;
    }
    Navigator.pop(
      context,
      _RoomIntent(
        roomId: code,
        nickname: _name,
        isHost: false,
        password: _password.text.trim(),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      backgroundColor: const Color(0xFF120B20),
      title: const Text('一起看', style: TextStyle(fontSize: 16)),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            if (!_joinMode) ...<Widget>[
              TextField(
                controller: _nickname,
                decoration: const InputDecoration(
                  labelText: '昵称',
                  hintText: '房间里别人看到的名字',
                ),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: _password,
                decoration: const InputDecoration(
                  labelText: '房间密码（可不填）',
                  hintText: '留空就是谁都能进',
                ),
              ),
              const SizedBox(height: 14),
              SizedBox(
                width: double.infinity,
                child: FilledButton(
                  onPressed: _create,
                  child: const Text('新建房间'),
                ),
              ),
              const SizedBox(height: 6),
              TextButton(
                onPressed: () => setState(() => _joinMode = true),
                child: const Text('我有房号，进别人的房间'),
              ),
            ] else ...<Widget>[
              TextField(
                controller: _nickname,
                decoration: const InputDecoration(labelText: '昵称'),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: _roomCode,
                keyboardType: TextInputType.number,
                maxLength: 6,
                decoration: const InputDecoration(
                  labelText: '6 位房号',
                  counterText: '',
                ),
              ),
              const SizedBox(height: 4),
              TextField(
                controller: _password,
                decoration: const InputDecoration(
                  labelText: '房间密码（房主设了才填）',
                ),
              ),
              if (_hint != null)
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Text(
                    _hint!,
                    style: const TextStyle(
                      fontSize: 12,
                      color: Color(0xFFFFB4D5),
                    ),
                  ),
                ),
              const SizedBox(height: 14),
              SizedBox(
                width: double.infinity,
                child: FilledButton(
                  onPressed: _join,
                  child: const Text('进房'),
                ),
              ),
              const SizedBox(height: 6),
              TextButton(
                onPressed: () => setState(() {
                  _joinMode = false;
                  _hint = null;
                }),
                child: const Text('改成自己建房'),
              ),
            ],
          ],
        ),
      ),
      actions: <Widget>[
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('取消'),
        ),
      ],
    );
  }
}
