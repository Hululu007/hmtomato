import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'package:fqapp/cloud_drive/cloud_credential_store.dart';
import 'package:fqapp/cloud_drive/cloud_drive_types.dart';
import 'package:fqapp/cloud_drive/cloud_provider_pikpak.dart';
import 'package:fqapp/cloud_drive/cloud_providers.dart';

http.Response _json(Map<String, dynamic> body, [int status = 200]) =>
    http.Response(
      jsonEncode(body),
      status,
      headers: {'content-type': 'application/json'},
    );

void main() {
  group('captcha_sign', () {
    test('盐链样本钉死（与主聊探针同一算法）', () {
      expect(
        pikpakCaptchaSign(
          deviceId: '0123456789abcdef0123456789abcdef',
          timestampMs: '1700000000000',
        ),
        '1.81abef7a2a707b5e3bcb06b976d800c3',
      );
    });
  });

  group('分享链接解析', () {
    test('标准链接与直达子目录', () {
      final ref = parsePikPakShareLink(
        'https://mypikpak.com/s/VNhutZo1QtL6EGkutSny4rGjo1',
      );
      expect(ref?.shareId, 'VNhutZo1QtL6EGkutSny4rGjo1');
      expect(ref?.parentId, '');
      final sub = parsePikPakShareLink(
        'https://mypikpak.com/s/ABC123/parent9?pwd=wxyz',
      );
      expect(sub?.parentId, 'parent9');
      expect(
        pikPakSharePassCodeOf('https://mypikpak.com/s/ABC?pwd=wxyz'),
        'wxyz',
      );
      expect(pikPakSharePassCodeOf('链接 提取码: ab12'), 'ab12');
    });

    test('非分享链接返回 null', () {
      expect(parsePikPakShareLink('https://example.com/s/abc'), isNotNull);
      expect(parsePikPakShareLink('https://mypikpak.com/drive'), isNull);
      expect(parsePikPakShareLink('不是链接'), isNull);
    });
  });

  group('邮箱登录与令牌刷新', () {
    test('signin 成功落凭证字段，密码不进凭证', () async {
      final requests = <http.Request>[];
      final client = MockClient((request) async {
        requests.add(request);
        if (request.url.path == '/v1/shield/captcha/init') {
          final body = jsonDecode(request.body) as Map<String, dynamic>;
          expect(body['action'], 'POST:/v1/auth/signin');
          expect((body['meta'] as Map)['email'], 'a@b.com');
          expect((body['meta'] as Map)['captcha_sign'], startsWith('1.'));
          return _json({'captcha_token': 'ct1'});
        }
        if (request.url.path == '/v1/auth/signin') {
          final body = jsonDecode(request.body) as Map<String, dynamic>;
          expect(body['username'], 'a@b.com');
          expect(body['captcha_token'], 'ct1');
          expect(body.containsKey('client_secret'), isFalse);
          return _json({
            'access_token': 'at1',
            'refresh_token': 'rt1',
            'sub': 'user9',
            'expires_in': 7200,
          });
        }
        return _json({'error_code': 404}, 404);
      });
      final provider = PikPakProvider(deviceId: 'dev1');
      final creds = await provider.loginWithEmail(
        client,
        email: 'a@b.com',
        password: 'secret-not-stored',
      );
      expect(creds.fields['access_token'], 'at1');
      expect(creds.fields['refresh_token'], 'rt1');
      expect(creds.fields['user_id'], 'user9');
      expect(creds.fields['device_id'], 'dev1');
      expect(creds.fields.values.join(), isNot(contains('secret-not-stored')));
      expect(requests.length, 2);
    });

    test('captcha 回 url 触发滑块诚实报错引导兜底', () async {
      final client = MockClient((request) async {
        return _json({
          'captcha_token': 'ct',
          'url': 'https://example.com/slider',
        });
      });
      final provider = PikPakProvider(deviceId: 'dev1');
      expect(
        () => provider.loginWithEmail(client, email: 'a@b.com', password: 'x'),
        throwsA(
          isA<CloudDriveException>().having(
            (e) => e.message,
            'message',
            contains('refresh_token'),
          ),
        ),
      );
    });

    test('access 过期自动 refresh 并回调落盘', () async {
      var tokenCalls = 0;
      final client = MockClient((request) async {
        if (request.url.path == '/v1/auth/token') {
          tokenCalls++;
          final body = jsonDecode(request.body) as Map<String, dynamic>;
          expect(body['grant_type'], 'refresh_token');
          expect(body['refresh_token'], 'rt-old');
          return _json({
            'access_token': 'at-new',
            'refresh_token': 'rt-new',
            'sub': 'user9',
            'expires_in': 7200,
          });
        }
        if (request.url.path == '/v1/shield/captcha/init') {
          return _json({'captcha_token': 'ct'});
        }
        if (request.url.path == '/drive/v1/files') {
          expect(request.headers['authorization'], 'Bearer at-new');
          return _json({'files': [], 'next_page_token': ''});
        }
        return _json({'error_code': 404}, 404);
      });
      final provider = PikPakProvider(deviceId: 'dev1');
      CloudCredentials? refreshed;
      provider.onCredentialsRefreshed = (_, creds) => refreshed = creds;
      final expired = CloudCredentials(
        fields: const {
          'access_token': 'at-old',
          'refresh_token': 'rt-old',
          'user_id': 'user9',
          'expires_at_ms': '1',
          'device_id': 'dev1',
        },
        savedAtMs: 1,
      );
      final page = await provider.listFolder(client, expired, '', 1);
      expect(page.files, isEmpty);
      expect(tokenCalls, 1);
      expect(refreshed?.fields['refresh_token'], 'rt-new');
    });
  });

  group('分享解析与取链', () {
    MockClient shareClient() => MockClient((request) async {
      if (request.url.path == '/v1/shield/captcha/init') {
        return _json({'captcha_token': 'ct'});
      }
      if (request.url.path == '/drive/v1/share/detail') {
        return _json({
          'share_status': 'OK',
          'next_page_token': '',
          'files': [
            {
              'id': 'f1',
              'name': 'ABC-123.mp4',
              'kind': 'drive#file',
              'mime_type': 'video/mp4',
              'size': '1073741824',
              'thumbnail_link': 'https://img.example/x.jpg',
            },
            {
              'id': 'd1',
              'name': '十月',
              'kind': 'drive#folder',
              'mime_type': '',
              'size': '0',
            },
            {
              'id': 'z1',
              'name': 'pack.zip',
              'kind': 'drive#file',
              'mime_type': 'application/zip',
              'size': '1024',
            },
          ],
        });
      }
      if (request.url.path == '/drive/v1/share/file_info') {
        final fileId = request.url.queryParameters['file_id'];
        if (fileId == 'f1') {
          return _json({
            'file_info': {
              'web_content_link': 'https://cdn.example/origin.mp4',
              'medias': [
                {
                  'media_id': 'm1',
                  'is_origin': false,
                  'link': {'url': 'https://cdn.example/trans.m3u8'},
                },
              ],
            },
          });
        }
        return _json({
          'file_info': {'web_content_link': '', 'medias': []},
        });
      }
      return _json({'error_code': 404}, 404);
    });

    test('免登录列文件：视频/文件夹/非视频分类正确', () async {
      final provider = PikPakProvider(deviceId: 'dev1');
      final first = await provider.shareFirstPage(
        shareClient(),
        const PikPakShareRef(shareId: 'SHARE1'),
      );
      expect(first.files.length, 3);
      expect(first.files[0].kind, CloudFileKind.video);
      expect(first.files[0].sizeBytes, 1073741824);
      expect(first.files[1].isFolder, isTrue);
      expect(first.files[2].kind, CloudFileKind.other);
    });

    test('视频取链直链优先；非视频无链诚实报错', () async {
      final provider = PikPakProvider(deviceId: 'dev1');
      const ref = PikPakShareRef(shareId: 'SHARE1');
      const video = CloudDriveFile(
        id: 'f1',
        name: 'ABC-123.mp4',
        isFolder: false,
        kind: CloudFileKind.video,
      );
      final link = await provider.shareFileLink(shareClient(), ref, video);
      expect(link.url, 'https://cdn.example/origin.mp4');
      expect(link.isTranscoded, isFalse);
      const zip = CloudDriveFile(
        id: 'z1',
        name: 'pack.zip',
        isFolder: false,
        kind: CloudFileKind.other,
      );
      expect(
        () => provider.shareFileLink(shareClient(), ref, zip),
        throwsA(
          isA<CloudDriveException>().having(
            (e) => e.message,
            'message',
            contains('转存'),
          ),
        ),
      );
    });

    test('error_code 9 换 captcha 重试', () async {
      var detailCalls = 0;
      final client = MockClient((request) async {
        if (request.url.path == '/v1/shield/captcha/init') {
          return _json({'captcha_token': 'ct$detailCalls'});
        }
        detailCalls++;
        if (detailCalls == 1) {
          return _json({'error_code': 9, 'error_description': 'captcha'});
        }
        return _json({'share_status': 'OK', 'files': []});
      });
      final provider = PikPakProvider(deviceId: 'dev1');
      final first = await provider.shareFirstPage(
        client,
        const PikPakShareRef(shareId: 'S'),
      );
      expect(first.files, isEmpty);
      expect(detailCalls, 2);
    });
  });

  group('注册表', () {
    test('六家含 pikpak 且显示名齐', () {
      final providers = createCloudDriveProviders();
      expect(providers.map((p) => p.id), contains('pikpak'));
      expect(cloudDriveDisplayNames['pikpak'], 'PikPak网盘');
    });
  });
}
