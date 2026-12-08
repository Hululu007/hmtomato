import 'dart:typed_data';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:fqapp/services/episode_frame_capture.dart';

/// 选集预览截帧服务：并发闸、进程内去重、落盘缓存、失败冷却、平台不支持。
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const channel = MethodChannel('fqapp/episode_still');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  var captureCalls = 0;
  var supported = true;
  Uint8List? reply;
  Object? throwOnCapture;

  setUp(() {
    EpisodeFrameCapture.instance.resetForTest();
    captureCalls = 0;
    supported = true;
    reply = Uint8List.fromList([0xFF, 0xD8, 0xFF, 0xE0, 1, 2, 3]);
    throwOnCapture = null;
    messenger.setMockMethodCallHandler(channel, (call) async {
      switch (call.method) {
        case 'supported':
          return supported;
        case 'capture':
          captureCalls++;
          final error = throwOnCapture;
          if (error != null) throw error;
          return reply;
        default:
          return null;
      }
    });
  });

  tearDown(() {
    messenger.setMockMethodCallHandler(channel, null);
  });

  test('平台不支持时 isSupported 为假', () async {
    supported = false;
    expect(await EpisodeFrameCapture.instance.isSupported(), isFalse);
  });

  test('截帧成功回本地文件路径，并且同一集只截一次', () async {
    final first = await EpisodeFrameCapture.instance.capture(
      key: 'site|series|e1',
      url: 'https://cdn/1.m3u8',
    );
    expect(first, isNotNull);
    expect(first!.endsWith('.jpg'), isTrue);
    expect(captureCalls, 1);

    final second = await EpisodeFrameCapture.instance.capture(
      key: 'site|series|e1',
      url: 'https://cdn/1.m3u8',
    );
    expect(second, first);
    expect(captureCalls, 1, reason: '已完成缓存命中，不再开流');
  });

  test('并发请求同一集只开一次流', () async {
    final results = await Future.wait([
      for (var i = 0; i < 4; i++)
        EpisodeFrameCapture.instance.capture(
          key: 'site|series|e2',
          url: 'https://cdn/2.m3u8',
        ),
    ]);
    expect(results.where((path) => path != null).length, 4);
    expect(results.toSet().length, 1);
    expect(captureCalls, 1);
  });

  test('原生回空 / 抛错都退成 null，并且冷却期内不再重试', () async {
    reply = null;
    expect(
      await EpisodeFrameCapture.instance.capture(
        key: 'site|series|e3',
        url: 'https://cdn/3.m3u8',
      ),
      isNull,
    );
    expect(captureCalls, 1);

    // 冷却期内再问：直接 null，不碰通道。
    expect(
      await EpisodeFrameCapture.instance.capture(
        key: 'site|series|e3',
        url: 'https://cdn/3.m3u8',
      ),
      isNull,
    );
    expect(captureCalls, 1);

    throwOnCapture = PlatformException(code: 'boom');
    expect(
      await EpisodeFrameCapture.instance.capture(
        key: 'site|series|e4',
        url: 'https://cdn/4.m3u8',
      ),
      isNull,
    );
  });

  test('空地址不排任务', () async {
    expect(
      await EpisodeFrameCapture.instance.capture(key: 'x', url: ''),
      isNull,
    );
    expect(captureCalls, 0);
  });

  test('并发闸：同时在跑的截帧不超过上限', () async {
    var running = 0;
    var peak = 0;
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'supported') return true;
      running++;
      peak = running > peak ? running : peak;
      await Future<void>.delayed(const Duration(milliseconds: 20));
      running--;
      return reply;
    });
    await Future.wait([
      for (var i = 0; i < 6; i++)
        EpisodeFrameCapture.instance.capture(
          key: 'site|series|p$i',
          url: 'https://cdn/p$i.m3u8',
        ),
    ]);
    expect(peak, lessThanOrEqualTo(EpisodeFrameCapture.maxConcurrent));
  });
}
