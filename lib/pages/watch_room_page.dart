import 'dart:async';

import 'package:flutter/material.dart';
import 'package:video_player/video_player.dart';

import '../models/media_item.dart';
import '../services/episode_source_cache.dart';
import '../watch_together/watch_room_session.dart';

/// 「一起看」房间页。
///
/// 协议层在 [WatchRoomSession]（MQTT over WebSocket，主题即房间），
/// 这一页只负责三件事：起播、把房主的位置广播出去、按房主的指令
/// 校正客人的播放器。客人侧进度条只读——和原版一样，拖动权只在
/// 房主手上。
class WatchRoomPage extends StatefulWidget {
  const WatchRoomPage({
    super.key,
    required this.roomId,
    required this.nickname,
    required this.isHost,
    required this.title,
    required this.eps,
    required this.startIndex,
    required this.resolver,
    this.password = '',
  });

  final String roomId;
  final String nickname;
  final bool isHost;
  final String title;
  final List<Chapter> eps;
  final int startIndex;
  final String password;

  /// 房主侧取流（客人不取流，直接播房主给的地址）。
  final Future<EpisodeSource> Function(Chapter episode) resolver;

  @override
  State<WatchRoomPage> createState() => _WatchRoomPageState();
}

class _WatchRoomPageState extends State<WatchRoomPage> {
  late final WatchRoomSession _session;
  VideoPlayerController? _controller;
  Timer? _syncTimer;
  Timer? _danmakuTimer;
  final TextEditingController _chatInput = TextEditingController();
  final ScrollController _chatScroll = ScrollController();
  final List<RoomChat> _chats = <RoomChat>[];
  final List<_Danmaku> _danmaku = <_Danmaku>[];
  List<WatchRoomMember> _members = const <WatchRoomMember>[];
  bool _connecting = true;
  bool _connected = false;
  bool _loadingVideo = false;
  String? _error;
  int _currentIndex = 0;
  String _currentTitle = '';
  String _playingUrl = '';
  /// 房主已经离开房间：客人这边不再跟播，自己接着播（房主走了
  /// 不代表这场就散了——这是用户明确定下的口径）。
  bool _hostLeft = false;

  /// 能不能自己控播放：房主本来就能控；客人要等房主走了才接管。
  bool get _canControl => widget.isHost || _hostLeft;
  bool _showChat = true;

  @override
  void initState() {
    super.initState();
    _currentIndex = widget.startIndex;
    _currentTitle = widget.title;
    _session = WatchRoomSession(
      roomId: widget.roomId,
      nickname: widget.nickname,
      isHost: widget.isHost,
      password: widget.password,
    );
    _session.onConnectionChanged = (connected) {
      if (!mounted) return;
      setState(() => _connected = connected);
    };
    _session.onMembersChanged = (members) {
      if (!mounted) return;
      setState(() => _members = members);
    };
    _session.onChat = _onChat;
    _session.onState = _onGuestState;
    _session.onPlay = _onGuestPlay;
    _session.onSeek = _onGuestSeek;
    _session.onPause = _onGuestPause;
    _session.onResume = _onGuestResume;
    _session.onSync = _onGuestSync;
    _session.onHostLeft = (member) {
      if (!mounted || widget.isHost || _hostLeft) return;
      setState(() {
        _hostLeft = true;
        _chats.add(
          RoomChat(
            name: '系统',
            text: '房主 ${member.name} 离开了，你这边继续播，可以自己暂停和拖进度',
            system: true,
          ),
        );
      });
      _scrollChatToEnd();
    };
    unawaited(_boot());
  }

  Future<void> _boot() async {
    final ok = await _session.connect();
    if (!mounted) return;
    setState(() {
      _connecting = false;
      _connected = ok;
      if (!ok) _error = '连不上房间服务器，检查一下网络再重试';
    });
    if (!ok) return;
    if (widget.isHost) {
      await _loadEpisode(_currentIndex, announce: true);
      _startHostSync();
    } else {
      _session.requestState();
    }
  }

  void _startHostSync() {
    _syncTimer?.cancel();
    _syncTimer = Timer.periodic(const Duration(seconds: 3), (_) {
      final controller = _controller;
      if (controller == null || !controller.value.isInitialized) return;
      _session.sendSync(
        positionMs: controller.value.position.inMilliseconds,
        playing: controller.value.isPlaying,
      );
    });
  }

  Future<void> _loadEpisode(int index, {bool announce = false}) async {
    if (index < 0 || index >= widget.eps.length) return;
    final episode = widget.eps[index];
    setState(() {
      _loadingVideo = true;
      _error = null;
      _currentIndex = index;
      _currentTitle = episode.title;
    });
    try {
      final source = await widget.resolver(episode);
      if (!mounted) return;
      _playingUrl = source.url;
      await _startPlayer(source, index, episode.title, 0);
      if (announce) {
        _session.sendPlay(
          url: source.url,
          title: episode.title,
          positionMs: 0,
          headers: source.headers,
          episodeIndex: index,
        );
      }
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _loadingVideo = false;
        _error = '这一集取不到播放地址：$error';
      });
    }
  }

  Future<void> _startPlayer(
    EpisodeSource source,
    int index,
    String title,
    int positionMs,
  ) async {
    final old = _controller;
    _controller = null;
    await old?.dispose();
    final controller = VideoPlayerController.networkUrl(
      Uri.parse(source.url),
      httpHeaders: source.headers,
    );
    try {
      await controller.initialize();
    } catch (_) {
      await controller.dispose();
      if (!mounted) return;
      setState(() {
        _loadingVideo = false;
        _error = '视频加载失败，可能是这条线路暂时不可用';
      });
      return;
    }
    if (!mounted) {
      await controller.dispose();
      return;
    }
    _controller = controller;
    if (positionMs > 0) {
      await controller.seekTo(Duration(milliseconds: positionMs));
    }
    await controller.play();
    setState(() {
      _loadingVideo = false;
      _currentIndex = index;
      _currentTitle = title;
    });
  }

  // ---------------- 客人侧：跟着房主走 ----------------

  void _onChat(RoomChat chat) {
    if (!mounted) return;
    setState(() {
      _chats.add(chat);
      if (_chats.length > 200) _chats.removeAt(0);
      if (!chat.system) _pushDanmaku('${chat.name}: ${chat.text}');
    });
    _scrollChatToEnd();
  }

  void _onGuestState(RoomPlayState state) {
    if (!mounted || widget.isHost) return;
    if (state.password.isNotEmpty && state.password != widget.password) {
      setState(() => _error = '房间密码不对，进不去这个房间');
      return;
    }
    if (state.url.isEmpty || state.url == _playingUrl) return;
    _playingUrl = state.url;
    unawaited(
      _startGuestSource(
        state.url,
        state.headers,
        state.episodeIndex ?? _currentIndex,
        state.title,
        state.positionMs,
        state.playing,
      ),
    );
  }

  Future<void> _startGuestSource(
    String url,
    Map<String, String> headers,
    int index,
    String title,
    int positionMs,
    bool playing,
  ) async {
    if (mounted) setState(() => _loadingVideo = true);
    await _startPlayer(
      EpisodeSource(url, '', const [], null, const [], headers),
      index,
      title.isEmpty ? _currentTitle : title,
      positionMs,
    );
    final controller = _controller;
    if (controller != null && !playing) {
      await controller.pause();
    }
  }

  void _onGuestPlay(RoomPlayCommand command) {
    if (!mounted || widget.isHost) return;
    if (command.url.isEmpty) return;
    _playingUrl = command.url;
    unawaited(
      _startGuestSource(
        command.url,
        command.headers,
        command.episodeIndex ?? _currentIndex,
        command.title,
        command.positionMs,
        true,
      ),
    );
  }

  void _onGuestSeek(int positionMs) {
    if (widget.isHost) return;
    final controller = _controller;
    if (controller == null || !controller.value.isInitialized) return;
    unawaited(controller.seekTo(Duration(milliseconds: positionMs)));
  }

  void _onGuestPause(int positionMs) {
    if (widget.isHost) return;
    final controller = _controller;
    if (controller == null) return;
    unawaited(controller.pause());
    if (positionMs > 0) {
      unawaited(controller.seekTo(Duration(milliseconds: positionMs)));
    }
  }

  void _onGuestResume(int positionMs) {
    if (widget.isHost) return;
    final controller = _controller;
    if (controller == null) return;
    if (positionMs > 0) {
      unawaited(controller.seekTo(Duration(milliseconds: positionMs)));
    }
    unawaited(controller.play());
  }

  /// 位置差超过 1500ms 才校正；状态不一致才跟着切（协议原口径）。
  void _onGuestSync(RoomSync sync) {
    if (!mounted || widget.isHost) return;
    if (sync.url.isNotEmpty && sync.url != _playingUrl) {
      _playingUrl = sync.url;
      unawaited(
        _startGuestSource(
          sync.url,
          const <String, String>{},
          sync.episodeIndex ?? _currentIndex,
          _currentTitle,
          sync.positionMs,
          sync.playing,
        ),
      );
      return;
    }
    final controller = _controller;
    if (controller == null || !controller.value.isInitialized) return;
    final current = controller.value.position.inMilliseconds;
    if ((current - sync.positionMs).abs() > 1500) {
      unawaited(controller.seekTo(Duration(milliseconds: sync.positionMs)));
    }
    if (sync.playing && !controller.value.isPlaying) {
      unawaited(controller.play());
    } else if (!sync.playing && controller.value.isPlaying) {
      unawaited(controller.pause());
    }
  }

  // ---------------- 房主侧：控制即广播 ----------------

  void _hostTogglePlay() {
    final controller = _controller;
    if (controller == null || !controller.value.isInitialized) return;
    final position = controller.value.position.inMilliseconds;
    if (controller.value.isPlaying) {
      unawaited(controller.pause());
      if (widget.isHost) _session.sendPause(position);
    } else {
      unawaited(controller.play());
      if (widget.isHost) _session.sendResume(position);
    }
    setState(() {});
  }

  void _hostSeekTo(Duration position) {
    final controller = _controller;
    if (controller == null || !controller.value.isInitialized) return;
    unawaited(controller.seekTo(position));
    if (widget.isHost) _session.sendSeek(position.inMilliseconds);
    setState(() {});
  }

  void _hostSwitchEpisode(int index) {
    if (!_canControl) return;
    // 房主在的时候切集要广播给全房；房主走了客人自己切，不广播。
    unawaited(_loadEpisode(index, announce: widget.isHost));
  }

  // ---------------- 弹幕 ----------------

  void _pushDanmaku(String text) {
    _danmaku.add(_Danmaku(text: text, row: _danmaku.length % 4));
    if (_danmaku.length > 16) _danmaku.removeAt(0);
    _danmakuTimer ??= Timer.periodic(const Duration(seconds: 1), (_) {
      if (!mounted) return;
      setState(() {
        _danmaku.removeWhere(
          (d) => DateTime.now().difference(d.at).inSeconds > 8,
        );
        if (_danmaku.isEmpty) {
          _danmakuTimer?.cancel();
          _danmakuTimer = null;
        }
      });
    });
  }

  void _scrollChatToEnd() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!_chatScroll.hasClients) return;
      _chatScroll.jumpTo(_chatScroll.position.maxScrollExtent);
    });
  }

  @override
  void dispose() {
    _syncTimer?.cancel();
    _danmakuTimer?.cancel();
    unawaited(_session.leave());
    _controller?.dispose();
    _chatInput.dispose();
    _chatScroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFF07040E),
      appBar: AppBar(
        backgroundColor: const Color(0xFF0E0819),
        titleSpacing: 0,
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Text(
              '一起看 · 房间 ${widget.roomId}',
              style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700),
            ),
            Text(
              _currentTitle.isEmpty ? widget.title : _currentTitle,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 11, color: Color(0xFFB4A5CE)),
            ),
          ],
        ),
        actions: <Widget>[
          Padding(
            padding: const EdgeInsets.only(right: 4),
            child: Chip(
              visualDensity: VisualDensity.compact,
              backgroundColor: const Color(0xFF1A0F2B),
              side: const BorderSide(color: Color(0x55B14BFF)),
              label: Text(
                widget.isHost ? '房主' : (_hostLeft ? '自己播' : '跟播'),
                style: const TextStyle(fontSize: 11, color: Color(0xFFD9CDEF)),
              ),
            ),
          ),
          IconButton(
            tooltip: '聊天',
            onPressed: () => setState(() => _showChat = !_showChat),
            icon: const Icon(Icons.forum_outlined),
          ),
        ],
      ),
      body: Column(
        children: <Widget>[
          if (_connecting)
            const LinearProgressIndicator(minHeight: 2)
          else if (!_connected)
            Container(
              width: double.infinity,
              color: const Color(0xFF3A1030),
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
              child: const Text(
                '房间连接断开，正在重连…',
                style: TextStyle(fontSize: 12, color: Color(0xFFFFB4D5)),
              ),
            ),
          _playerArea(),
          if (_members.isNotEmpty) _memberStrip(),
          if (_showChat) Expanded(child: _chatArea()),
        ],
      ),
    );
  }

  /// 画面铺满（默认，少黑边、画面大）/ 完整画面（不裁切）两档。
  bool _fillScreen = true;

  Widget _playerArea() {
    final controller = _controller;
    final ready = controller != null && controller.value.isInitialized;
    final media = MediaQuery.of(context);
    final landscape = media.size.width > media.size.height;
    // 画面区自适应屏幕：竖屏吃 46% 屏高（原来死守 16:9 只占 26%，
    // 下面空一大块），横屏吃满整屏；视频按自身宽高比铺进这块区域。
    final areaHeight = landscape
        ? media.size.height
        : media.size.height * 0.46;
    final size = controller?.value.size;
    final hasSize = ready && size != null && size.width > 0 && size.height > 0;
    final ratio = hasSize ? size.width / size.height : 16 / 9;
    return Container(
      color: Colors.black,
      width: double.infinity,
      height: areaHeight,
      child: Stack(
        alignment: Alignment.center,
        children: <Widget>[
          if (ready)
            Positioned.fill(
              // 默认 cover：铺满整块画面区，横屏片在竖屏手机上左右略裁，
              // 但换来画面大一倍；想看不裁的原画面点右上角切换。
              child: _fillScreen && hasSize
                  ? FittedBox(
                      fit: BoxFit.cover,
                      clipBehavior: Clip.hardEdge,
                      child: SizedBox(
                        width: size.width,
                        height: size.height,
                        child: VideoPlayer(controller),
                      ),
                    )
                  : Center(
                      child: AspectRatio(
                        aspectRatio: ratio,
                        child: VideoPlayer(controller),
                      ),
                    ),
            )
          else if (_loadingVideo || _connecting)
            const Center(
              child: SizedBox(
                width: 26,
                height: 26,
                child: CircularProgressIndicator(strokeWidth: 2.4),
              ),
            )
          else
            const Center(
              child: Text(
                '等待房主开播…',
                style: TextStyle(color: Colors.white54, fontSize: 12),
              ),
            ),
          if (_error != null)
            Container(
              padding: const EdgeInsets.all(16),
              color: Colors.black54,
              child: Text(
                _error!,
                textAlign: TextAlign.center,
                style: const TextStyle(color: Colors.white70, fontSize: 12),
              ),
            ),
          if (ready)
            Positioned(
              top: 6,
              right: 6,
              child: GestureDetector(
                key: const ValueKey('watch-room-fit-toggle'),
                onTap: () => setState(() => _fillScreen = !_fillScreen),
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 4,
                  ),
                  decoration: BoxDecoration(
                    color: Colors.black54,
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Text(
                    _fillScreen ? '完整画面' : '铺满',
                    style: const TextStyle(fontSize: 11, color: Colors.white),
                  ),
                ),
              ),
            ),
          IgnorePointer(
            child: SizedBox.expand(
              child: Stack(
                children: <Widget>[
                  for (final item in _danmaku)
                    Positioned(
                      top: 12.0 + item.row * 26,
                      right: 8,
                      child: Text(
                        item.text,
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 13,
                          shadows: <Shadow>[
                            Shadow(color: Colors.black, blurRadius: 3),
                          ],
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
          if (ready) _controls(controller),
        ],
      ),
    );
  }

  Widget _controls(VideoPlayerController controller) {
    final value = controller.value;
    final position = value.position;
    final duration = value.duration;
    final maxMs = duration.inMilliseconds <= 0
        ? 1.0
        : duration.inMilliseconds.toDouble();
    return Positioned(
      left: 0,
      right: 0,
      bottom: 0,
      child: Container(
        padding: const EdgeInsets.fromLTRB(8, 4, 8, 4),
        decoration: const BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.bottomCenter,
            end: Alignment.topCenter,
            colors: <Color>[Color(0xCC000000), Colors.transparent],
          ),
        ),
        child: Row(
          children: <Widget>[
            IconButton(
              iconSize: 20,
              onPressed: _canControl ? _hostTogglePlay : null,
              icon: Icon(
                value.isPlaying ? Icons.pause : Icons.play_arrow,
                color: _canControl ? Colors.white : Colors.white38,
              ),
            ),
            Expanded(
              child: SliderTheme(
                data: SliderTheme.of(context).copyWith(
                  trackHeight: 2,
                  thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 5),
                  overlayShape: const RoundSliderOverlayShape(overlayRadius: 10),
                ),
                child: Slider(
                  value: position.inMilliseconds
                      .clamp(0, maxMs.toInt())
                      .toDouble(),
                  max: maxMs,
                  activeColor: const Color(0xFFB14BFF),
                  inactiveColor: Colors.white24,
                  // 客人只读：onChanged 为 null 时 Slider 不吃手势。
                  onChanged: _canControl
                      ? (v) => _hostSeekTo(Duration(milliseconds: v.round()))
                      : null,
                ),
              ),
            ),
            Text(
              '${_fmt(position)} / ${_fmt(duration)}',
              style: const TextStyle(fontSize: 11, color: Colors.white70),
            ),
            IconButton(
              iconSize: 20,
              tooltip: '选集',
              onPressed: _canControl ? _showEpisodeSheet : null,
              icon: Icon(
                Icons.list,
                color: _canControl ? Colors.white : Colors.white38,
              ),
            ),
          ],
        ),
      ),
    );
  }

  static String _fmt(Duration d) {
    final minutes = d.inMinutes.remainder(60).toString().padLeft(2, '0');
    final seconds = d.inSeconds.remainder(60).toString().padLeft(2, '0');
    return '$minutes:$seconds';
  }

  Widget _memberStrip() {
    return SizedBox(
      height: 40,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        itemCount: _members.length,
        separatorBuilder: (_, _) => const SizedBox(width: 6),
        itemBuilder: (context, index) {
          final member = _members[index];
          return Container(
            padding: const EdgeInsets.symmetric(horizontal: 10),
            decoration: BoxDecoration(
              color: const Color(0xFF1A0F2B),
              borderRadius: BorderRadius.circular(999),
              border: Border.all(color: const Color(0x55B14BFF)),
            ),
            alignment: Alignment.center,
            child: Text(
              member.isHost ? '👑 ${member.name}' : member.name,
              style: const TextStyle(fontSize: 12, color: Color(0xFFD9CDEF)),
            ),
          );
        },
      ),
    );
  }

  Widget _chatArea() {
    return Container(
      color: const Color(0xFF0B0617),
      child: Column(
        children: <Widget>[
          Expanded(
            child: ListView.builder(
              controller: _chatScroll,
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              itemCount: _chats.length,
              itemBuilder: (context, index) {
                final chat = _chats[index];
                if (chat.system) {
                  return Padding(
                    padding: const EdgeInsets.symmetric(vertical: 3),
                    child: Text(
                      chat.text,
                      style: const TextStyle(
                        fontSize: 11,
                        color: Color(0xFF8E7CB0),
                      ),
                    ),
                  );
                }
                return Padding(
                  padding: const EdgeInsets.symmetric(vertical: 3),
                  child: RichText(
                    text: TextSpan(
                      children: <InlineSpan>[
                        TextSpan(
                          text: '${chat.name}：',
                          style: const TextStyle(
                            fontSize: 13,
                            color: Color(0xFF33E1FF),
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        TextSpan(
                          text: chat.text,
                          style: const TextStyle(
                            fontSize: 13,
                            color: Color(0xFFEDE6F7),
                          ),
                        ),
                      ],
                    ),
                  ),
                );
              },
            ),
          ),
          SafeArea(
            top: false,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(10, 4, 10, 8),
              child: Row(
                children: <Widget>[
                  Expanded(
                    child: TextField(
                      controller: _chatInput,
                      style: const TextStyle(fontSize: 13),
                      textInputAction: TextInputAction.send,
                      decoration: InputDecoration(
                        hintText: widget.isHost
                            ? '说点什么…'
                            : '聊天（拖动进度只有房主能做）',
                        hintStyle: const TextStyle(
                          color: Color(0xFF7E6E9C),
                          fontSize: 12,
                        ),
                        isDense: true,
                        filled: true,
                        fillColor: const Color(0xFF1A0F2B),
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(999),
                          borderSide: BorderSide.none,
                        ),
                        contentPadding: const EdgeInsets.symmetric(
                          horizontal: 14,
                          vertical: 10,
                        ),
                      ),
                      onSubmitted: _sendChat,
                    ),
                  ),
                  IconButton(
                    onPressed: () => _sendChat(_chatInput.text),
                    icon: const Icon(Icons.send, color: Color(0xFFB14BFF)),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  void _sendChat(String text) {
    final trimmed = text.trim();
    if (trimmed.isEmpty) return;
    _session.sendChat(trimmed);
    _chatInput.clear();
    setState(() {
      _chats.add(RoomChat(name: '我', text: trimmed));
      _pushDanmaku('我: $trimmed');
    });
    _scrollChatToEnd();
  }

  void _showEpisodeSheet() {
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: const Color(0xFF120B20),
      builder: (context) => ListView.builder(
        itemCount: widget.eps.length,
        itemBuilder: (context, index) {
          final selected = index == _currentIndex;
          return ListTile(
            dense: true,
            title: Text(
              widget.eps[index].title,
              style: TextStyle(
                fontSize: 13,
                color: selected ? const Color(0xFF33E1FF) : Colors.white70,
              ),
            ),
            trailing: selected ? const Icon(Icons.play_arrow, size: 18) : null,
            onTap: () {
              Navigator.pop(context);
              _hostSwitchEpisode(index);
            },
          );
        },
      ),
    );
  }
}

class _Danmaku {
  _Danmaku({required this.text, required this.row}) : at = DateTime.now();

  final String text;
  final int row;
  final DateTime at;
}
