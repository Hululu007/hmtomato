import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

/// 局域网同步：推过来的一份待确认内容（文件字节 / 口令文本二选一）。
///
/// 接收端只负责「收到」，入库与否由呈现层的 XP 确认窗把关
/// （无免确认直入）——本类不碰仓库。
class HaikuoLanPush {
  const HaikuoLanPush.file({
    required this.fileName,
    required this.bytes,
    required this.remoteAddress,
  }) : text = null;

  const HaikuoLanPush.text({required this.text, required this.remoteAddress})
    : fileName = '',
      bytes = null;

  final String fileName;
  final List<int>? bytes;
  final String? text;

  /// 推送方 IP（确认窗里给用户看是谁推的）。
  final String remoteAddress;

  bool get isText => text != null;

  int get sizeBytes => bytes?.length ?? utf8.encode(text ?? '').length;

  /// 确认窗里的一行描述：文件名/口令 + 大小 + 来源。
  String get describe {
    final size = sizeBytes < 1024
        ? '$sizeBytes B'
        : sizeBytes < 1024 * 1024
        ? '${(sizeBytes / 1024).toStringAsFixed(1)} KB'
        : '${(sizeBytes / 1024 / 1024).toStringAsFixed(1)} MB';
    return isText
        ? '口令文本（$size），来自 $remoteAddress'
        : '文件「$fileName」（$size），来自 $remoteAddress';
  }
}

/// 局域网临时接收端（海阔规则同步，最小可用版）。
///
/// 只在被显式 start 后监听，stop 即关；地址带一次一密的路径
/// 令牌（`/k/<token>/…`），没令牌的请求一律 404——局域网里
/// 别人扫到端口也推不进来。推送不直接入库：经 [onPush] 交给
/// 呈现层弹窗确认。页面（GET 令牌根路径）是一张自带上传表单
/// 的小页：同网设备（安卓原版海阔导出的文件、或任何浏览器）
/// 打开它就能选文件 / 贴口令推过来，不依赖对方装什么。
class HaikuoLanSyncServer {
  HaikuoLanSyncServer({this.tokenOverride});

  /// 测试注入的固定令牌；正常运行为 null（每次启动随机生成）。
  final String? tokenOverride;

  HttpServer? _server;
  String _token = '';

  /// 收到推送时回调（呈现层接住后弹窗确认）。
  void Function(HaikuoLanPush push)? onPush;

  bool get running => _server != null;

  int? get port => _server?.port;

  String get token => _token;

  /// 令牌根路径（页面与推送接口都在它下面）。
  String get basePath => '/k/$_token';

  /// 单份推送的大小上限：规则文件/整库备份都远小于这个数，
  /// 封顶是防局域网里有人拿端口灌垃圾。
  static const maxPushBytes = 64 * 1024 * 1024;

  Future<void> start({InternetAddress? bindAddress}) async {
    if (_server != null) return;
    _token = tokenOverride ?? _randomToken();
    final server = await HttpServer.bind(
      bindAddress ?? InternetAddress.anyIPv4,
      0,
    );
    _server = server;
    server.listen(
      (request) => unawaited(_handle(request)),
      onError: (_) {
        // 单个连接出错不许把接收端带崩：关开关前继续听。
      },
    );
  }

  Future<void> stop() async {
    final server = _server;
    _server = null;
    try {
      await server?.close(force: true);
    } catch (_) {
      // 已关/关不上都当停了
    }
  }

  String _randomToken() {
    final random = Random.secure();
    return List.generate(
      16,
      (_) => random.nextInt(256).toRadixString(16).padLeft(2, '0'),
    ).join();
  }

  Future<void> _handle(HttpRequest request) async {
    final response = request.response;
    try {
      final path = request.uri.path;
      if (path != basePath && !path.startsWith('$basePath/')) {
        response.statusCode = HttpStatus.notFound;
        await response.close();
        return;
      }
      final sub = path.substring(basePath.length);
      if (request.method == 'GET' && (sub.isEmpty || sub == '/')) {
        response.headers.contentType = ContentType.html;
        response.write(_pageHtml);
        await response.close();
        return;
      }
      if (request.method == 'POST' && sub == '/push') {
        final bytes = await _readBody(request);
        if (bytes == null) return; // 已回 413
        final rawName = request.headers.value('x-file-name') ?? '';
        var fileName = 'lan_push.bin';
        try {
          final decoded = Uri.decodeComponent(rawName).trim();
          if (decoded.isNotEmpty) fileName = decoded;
        } catch (_) {
          // 文件名解不开就用兜底名，内容为准
        }
        onPush?.call(
          HaikuoLanPush.file(
            fileName: fileName,
            bytes: bytes,
            remoteAddress: _remoteOf(request),
          ),
        );
        await _ok(response, '已送达，请在手机上确认导入');
        return;
      }
      if (request.method == 'POST' && sub == '/push-text') {
        final bytes = await _readBody(request);
        if (bytes == null) return;
        final text = utf8.decode(bytes, allowMalformed: true).trim();
        if (text.isEmpty) {
          response.statusCode = HttpStatus.badRequest;
          response.write('内容为空');
          await response.close();
          return;
        }
        onPush?.call(
          HaikuoLanPush.text(text: text, remoteAddress: _remoteOf(request)),
        );
        await _ok(response, '已送达，请在手机上确认导入');
        return;
      }
      response.statusCode = HttpStatus.notFound;
      await response.close();
    } catch (_) {
      try {
        response.statusCode = HttpStatus.internalServerError;
        await response.close();
      } catch (_) {
        // 连接已断，收尾失败无妨
      }
    }
  }

  /// 读请求体并封顶：超限回 413 并中止，不把内容交给上层。
  Future<List<int>?> _readBody(HttpRequest request) async {
    final declared = request.contentLength;
    if (declared > maxPushBytes) {
      request.response.statusCode = HttpStatus.requestEntityTooLarge;
      request.response.write('内容太大');
      await request.response.close();
      return null;
    }
    final builder = <int>[];
    await for (final chunk in request) {
      builder.addAll(chunk);
      if (builder.length > maxPushBytes) {
        request.response.statusCode = HttpStatus.requestEntityTooLarge;
        request.response.write('内容太大');
        await request.response.close();
        return null;
      }
    }
    return builder;
  }

  Future<void> _ok(HttpResponse response, String text) async {
    response.statusCode = HttpStatus.ok;
    response.headers.contentType = ContentType.text;
    response.write(text);
    await response.close();
  }

  String _remoteOf(HttpRequest request) {
    try {
      return request.connectionInfo?.remoteAddress.address ?? '未知设备';
    } catch (_) {
      return '未知设备';
    }
  }

  /// 推送页：选文件或贴口令，二选一推过来。纯静态页＋一点
  /// JS（fetch 直传字节，不走 multipart，省去服务端解包）。
  String get _pageHtml =>
      '''
<!DOCTYPE html>
<html lang="zh-CN">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>海阔规则局域网同步</title>
<style>
body{font-family:sans-serif;margin:24px;line-height:1.6;color:#222}
h1{font-size:20px}
.box{border:1px solid #ccc;border-radius:8px;padding:16px;margin:16px 0}
button{background:#0a246a;color:#fff;border:0;border-radius:4px;padding:10px 18px;font-size:15px}
textarea{width:100%;box-sizing:border-box}
#msg{color:#0a6d03;margin-top:10px}
</style>
</head>
<body>
<h1>海阔规则局域网同步</h1>
<p>把海阔规则文件（.json / .db / .zip）或口令推到手机上。发送后请在手机上弹窗确认，确认前不会入库。</p>
<div class="box">
<h3>方式一：发文件</h3>
<input type="file" id="f">
<button onclick="sendFile()">发送文件</button>
</div>
<div class="box">
<h3>方式二：贴口令</h3>
<textarea id="t" rows="5" placeholder="把海阔口令粘贴到这里"></textarea><br>
<button onclick="sendText()">发送口令</button>
</div>
<div id="msg"></div>
<script>
async function sendFile(){
  var f=document.getElementById('f').files[0];
  if(!f){alert('先选一个文件');return;}
  var r=await fetch('$basePath/push',{method:'POST',headers:{'X-File-Name':encodeURIComponent(f.name)},body:f});
  document.getElementById('msg').textContent=await r.text();
}
async function sendText(){
  var t=document.getElementById('t').value;
  if(!t.trim()){alert('先粘贴口令');return;}
  var r=await fetch('$basePath/push-text',{method:'POST',body:t});
  document.getElementById('msg').textContent=await r.text();
}
</script>
</body>
</html>
''';
}

/// 本机局域网 IPv4（给接收地址展示/二维码用）：取第一块非
/// 回环网卡的地址；取不到返回 null（没连 WiFi 等情况）。
Future<String?> haikuoLanLocalIp() async {
  try {
    final interfaces = await NetworkInterface.list(
      type: InternetAddressType.IPv4,
      includeLoopback: false,
    );
    for (final iface in interfaces) {
      for (final address in iface.addresses) {
        if (!address.isLoopback) return address.address;
      }
    }
  } catch (_) {
    // 网卡枚举失败当没网处理
  }
  return null;
}
