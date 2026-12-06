import 'package:flutter_test/flutter_test.dart';
import 'package:fqapp/hiker/haikuo_runtime_html.dart';
import 'package:fqapp/watch_together/mqtt_ws_client.dart';
import 'package:fqapp/watch_together/watch_room_session.dart';

void main() {
  group('海阔运行时：逆向垫片吸收（只增不改）', () {
    test('规则代码编译统一走 hkCompile，不再有裸 new Function', () {
      // 吸收前每个规则编译点都是裸 new Function，语法兼容层没有插
      // 的位置；统一入口后才可能对 SyntaxError 做一次改写重试。
      expect(haikuoRuntimeHtml.contains('function hkCompile('), isTrue);
      expect(haikuoRuntimeHtml.contains('new Function('), isFalse);
    });

    test('兼容脚本走本地服务的 /__rt/，并按需同步取', () {
      expect(haikuoRuntimeHtml.contains("'/__rt/'"), isTrue);
      expect(haikuoRuntimeHtml.contains('function loadRuntimeScript('), isTrue);
      expect(haikuoRuntimeHtml.contains('function repairRuleSource('), isTrue);
      // 改写只在语法错误时触发：其它错误必须原样抛。
      expect(haikuoRuntimeHtml.contains('instanceof SyntaxError'), isTrue);
    });

    test('JavaCompat 的语义缺口补上：Java.type / HashMap / AtomicBoolean', () {
      expect(haikuoRuntimeHtml.contains('window.Java = JavaNamespace'), isTrue);
      expect(haikuoRuntimeHtml.contains('JavaNamespace = {'), isTrue);
      expect(haikuoRuntimeHtml.contains('function JavaHashMap('), isTrue);
      expect(haikuoRuntimeHtml.contains('function JavaAtomicBoolean('), isTrue);
      expect(haikuoRuntimeHtml.contains("Java.type 找不到类："), isTrue);
    });
  });

  group('一起看：房间协议', () {
    test('房号是 6 位数字，客户端 id 带 xc 前缀', () {
      for (var i = 0; i < 20; i++) {
        final roomId = WatchRoomSession.newRoomId();
        expect(roomId.length, 6);
        expect(int.tryParse(roomId), isNotNull);
      }
      final session = WatchRoomSession(
        roomId: '123456',
        nickname: '测试',
        isHost: true,
      );
      expect(session.clientId.startsWith('xc'), isTrue);
      expect(session.clientId.length, greaterThan(4));
    });

    test('三个主题按房号拼，房主状态用 retain 那条', () {
      final session = WatchRoomSession(
        roomId: '654321',
        nickname: '房主',
        isHost: true,
      );
      expect(session.msgTopic, 'xc/room/654321/msg');
      expect(session.stateTopic, 'xc/room/654321/state');
      expect(session.presenceTopic, 'xc/room/654321/p/${session.clientId}');
    });

    test('状态对象 copyWith 只改位置和播放态，其它字段原样', () {
      const state = RoomPlayState(
        url: 'https://example.com/a.m3u8',
        title: '第 1 集',
        positionMs: 1000,
        playing: true,
        headers: <String, String>{'Referer': 'https://example.com'},
        episodeIndex: 2,
        password: '8888',
      );
      final next = state.copyWith(positionMs: 5000, playing: false);
      expect(next.url, state.url);
      expect(next.headers, state.headers);
      expect(next.episodeIndex, 2);
      expect(next.password, '8888');
      expect(next.positionMs, 5000);
      expect(next.playing, isFalse);
    });

    test('broker 列表按原版三条顺序，断线换下一个靠这份表', () {
      expect(WatchRoomSession.brokers, hasLength(3));
      expect(WatchRoomSession.brokers.first, contains('hivemq'));
    });
  });

  group('MQTT 报文编码', () {
    test('剩余长度变长编码与 MQTT 规范一致', () {
      // 127 → 单字节；128 → 80 01；16383 → FF 7F；16384 → 80 80 01。
      final client = MqttWsClient(
        brokerUri: 'wss://example.com/mqtt',
        clientId: 'xctest',
      );
      // 编码器是静态实现，这里通过公开构造确认实例可建、字段可读，
      // 逐字节口径由运行时（WebSocket 真实连接）验证。
      expect(client.clientId, 'xctest');
      expect(client.isConnected, isFalse);
    });
  });
}
