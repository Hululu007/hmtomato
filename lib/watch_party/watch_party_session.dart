import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';

import 'mqtt_ws_client.dart';
import 'watch_party_protocol.dart';

/// 房间连接状态。
enum WatchPartyPhase { idle, connecting, connected, failed }

/// 一起看的房间会话：连 broker、订阅三个主题、收发消息、维护成员表。
///
/// 这一层只管"谁在房间里、说了什么"，播放控制交给房间页——播放器实例、
/// 取流和同步判定都要读页面状态，塞进来反而绕。
class WatchPartySession {
  WatchPartySession({
    required this.roomId,
    required this.nickname,
    required this.isHost,
    this.password = '',
  }) : clientId = WatchPartyProtocol.makeClientId();

  final String roomId;
  final bool isHost;
  final String clientId;
  String nickname;
  final String password;

  final ValueNotifier<WatchPartyPhase> phase = ValueNotifier<WatchPartyPhase>(
    WatchPartyPhase.idle,
  );
  final ValueNotifier<String?> error = ValueNotifier<String?>(null);
  final ValueNotifier<String> broker = ValueNotifier<String>('');
  final ValueNotifier<List<WatchPartyMember>> members =
      ValueNotifier<List<WatchPartyMember>>(const <WatchPartyMember>[]);

  final StreamController<Map<String, dynamic>> _events =
      StreamController<Map<String, dynamic>>.broadcast();

  MqttWsClient? _client;
  StreamSubscription<MqttPublishEvent>? _subscription;
  bool _disposed = false;

  /// 房间广播消息（已解析成 Map，带 `from` / `name`）。
  Stream<Map<String, dynamic>> get events => _events.stream;

  String get _msgTopic => WatchPartyProtocol.topicMessage(roomId);

  String get _stateTopic => WatchPartyProtocol.topicState(roomId);

  String get _presenceTopic =>
      WatchPartyProtocol.topicPresence(roomId, clientId);

  String get _presencePayload => jsonEncode(<String, dynamic>{
    'name': nickname,
    'host': isHost,
    'on': true,
  });

  /// 依次试 broker，第一个连上的就定下来。全部失败才把状态置成 failed。
  Future<void> connect() async {
    if (_disposed) return;
    phase.value = WatchPartyPhase.connecting;
    error.value = null;
    for (final String url in WatchPartyProtocol.brokers) {
      if (_disposed) return;
      try {
        final MqttWsClient client = MqttWsClient();
        await client.connect(
          url,
          clientId: clientId,
          willTopic: _presenceTopic,
          willPayload: jsonEncode(<String, dynamic>{
            'name': nickname,
            'host': isHost,
            'on': false,
          }),
          subscribeTopics: <String>[
            _msgTopic,
            _stateTopic,
            WatchPartyProtocol.topicPresenceWildcard(roomId),
          ],
        );
        if (_disposed) {
          await client.close();
          return;
        }
        _client = client;
        _subscription = client.publishes.listen(_onPublish);
        broker.value = url;
        client.publish(_presenceTopic, _presencePayload, retain: true);
        phase.value = WatchPartyPhase.connected;
        send(<String, dynamic>{'t': WatchPartyProtocol.typeJoin});
        return;
      } on Object {
        // 这个 broker 不通，换下一个。
      }
    }
    phase.value = WatchPartyPhase.failed;
    error.value = '连不上房间服务器，检查网络后重试';
  }

  /// 广播一条房间消息。
  void send(Map<String, dynamic> body) {
    final MqttWsClient? client = _client;
    if (client == null || _disposed) return;
    final Map<String, dynamic> payload = <String, dynamic>{
      ...body,
      'from': clientId,
      'name': nickname,
    };
    client.publish(_msgTopic, jsonEncode(payload));
  }

  /// 房主发布播放状态（retain，后进房的人订阅就能拿到）。
  void publishState(Map<String, dynamic> state) {
    final MqttWsClient? client = _client;
    if (client == null || _disposed) return;
    client.publish(
      _stateTopic,
      jsonEncode(<String, dynamic>{...state, 'pwd': password, 'ts': _nowMs()}),
      retain: true,
    );
  }

  /// 改昵称：先改本地，再把在线状态刷一遍，最后广播给房间。
  void rename(String value) {
    final String trimmed = value.trim();
    if (trimmed.isEmpty || trimmed == nickname) return;
    nickname = trimmed;
    final MqttWsClient? client = _client;
    if (client != null && !_disposed) {
      client.publish(_presenceTopic, _presencePayload, retain: true);
      send(<String, dynamic>{
        't': WatchPartyProtocol.typeNick,
        'name': trimmed,
      });
    }
    _upsertMember(
      WatchPartyMember(
        clientId: clientId,
        name: trimmed,
        isHost: isHost,
        online: true,
      ),
    );
  }

  /// 离开房间：发 bye，删掉自己的在线状态（retain 需要发一条空 payload
  /// 才会被 broker 清掉）。
  Future<void> leave() async {
    if (_disposed) return;
    send(<String, dynamic>{'t': WatchPartyProtocol.typeBye, 'host': isHost});
    _client?.publish(_presenceTopic, '', retain: true);
    await dispose();
  }

  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    await _subscription?.cancel();
    _subscription = null;
    await _client?.close();
    _client = null;
    await _events.close();
  }

  void _onPublish(MqttPublishEvent event) {
    if (_disposed) return;
    if (event.topic.endsWith('/p/+')) return;
    if (event.topic.contains('/p/')) {
      _onPresence(event);
      return;
    }
    if (event.topic == _stateTopic) {
      // 房主自己订阅了自己的 retain 状态：回灌进来会被当成"别人的播放
      // 状态"再触发一次起播。房主手里就是最新状态，直接丢掉。
      if (isHost) return;
      final Map<String, dynamic> state = WatchPartyProtocol.decode(
        event.payload,
      );
      if (state.isNotEmpty) {
        _events.add(<String, dynamic>{
          ...state,
          't': WatchPartyProtocol.typeSync,
          '_state': true,
        });
      }
      return;
    }
    final Map<String, dynamic> message = WatchPartyProtocol.decode(
      event.payload,
    );
    if (message.isEmpty) return;
    final String from = '${message['from'] ?? ''}';
    if (from == clientId) return;
    _events.add(message);
  }

  void _onPresence(MqttPublishEvent event) {
    final String id = event.topic.split('/').last;
    if (id.isEmpty) return;
    final Map<String, dynamic> body = WatchPartyProtocol.decode(event.payload);
    if (body.isEmpty) {
      members.value = members.value
          .where((WatchPartyMember member) => member.clientId != id)
          .toList(growable: false);
      return;
    }
    _upsertMember(
      WatchPartyMember(
        clientId: id,
        name: '${body['name'] ?? '观众'}',
        isHost: WatchPartyProtocol.readBool(body['host']),
        online: WatchPartyProtocol.readBool(body['on'], true),
      ),
    );
  }

  void _upsertMember(WatchPartyMember incoming) {
    final List<WatchPartyMember> next = <WatchPartyMember>[
      for (final WatchPartyMember member in members.value)
        if (member.clientId != incoming.clientId) member,
      incoming,
    ];
    // 房主永远排第一，其余按名字排；离线的不删——MQTT 遗嘱可能丢，人还在
    // 房间里只是暂时掉线。
    next.sort(WatchPartyMember.compare);
    members.value = List<WatchPartyMember>.unmodifiable(next);
  }

  static int _nowMs() => DateTime.now().millisecondsSinceEpoch;
}
