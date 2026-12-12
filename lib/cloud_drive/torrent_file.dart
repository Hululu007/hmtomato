/// .torrent 种子文件解析（2026-12-12 用户令：迅雷种子文件
/// 读取自动离线）。自写 bencode 解析，不引新依赖：定位顶层
/// info 字典的原始字节段算 SHA-1 即 v1 infohash，拼磁力链
/// 交现有离线链提交（115 离线收磁力，不直接收种子文件）。
///
/// 解析不了诚实抛 [TorrentParseException]（中文原因可直接
/// 上屏），不猜不编：文件不是种子、缺 info、纯 v2 种子
/// （无 pieces，infohash 是 SHA-256 口径，115 磁力链认的
/// 是 v1）都明确报错。
library;

import 'dart:convert';

import 'package:crypto/crypto.dart' as crypto;

/// 种子解析失败（message 可直接上屏）。
class TorrentParseException implements Exception {
  const TorrentParseException(this.message);

  final String message;

  @override
  String toString() => message;
}

/// 解析结果：infohash（小写十六进制）、种子名（info.name，
/// 拿不到为空串）、可直接提交的磁力链。
class TorrentFileInfo {
  const TorrentFileInfo({
    required this.infoHash,
    required this.name,
    required this.magnetUrl,
  });

  final String infoHash;
  final String name;
  final String magnetUrl;
}

/// 解析 .torrent 字节。info 段必须按原始字节算哈希——
/// 重新编码可能因键序/未知字段与原文件不一致，故解析器
/// 记录每个值的原始字节区间，info 的区间原样喂 SHA-1。
TorrentFileInfo parseTorrentFile(List<int> bytes) {
  if (bytes.isEmpty) {
    throw const TorrentParseException('种子文件是空的');
  }
  final parser = _BencodeParser(bytes);
  final root = parser.parseValue();
  if (root.value is! Map<String, _BValue>) {
    throw const TorrentParseException('不是种子文件（顶层不是字典）');
  }
  final info = (root.value as Map<String, _BValue>)['info'];
  if (info == null || info.value is! Map<String, _BValue>) {
    throw const TorrentParseException('种子文件缺 info 段，解析不了');
  }
  final infoMap = info.value as Map<String, _BValue>;
  if (!infoMap.containsKey('pieces')) {
    // 纯 v2 种子没有 pieces；混合种（v1+v2）有 pieces，
    // 按 v1 口径走没问题。
    throw const TorrentParseException('这是纯 v2 种子，暂不支持自动离线');
  }
  final infoHash = crypto.sha1
      .convert(bytes.sublist(info.start, info.end))
      .toString();
  final name = _infoName(infoMap);
  final dn = name.isEmpty ? '' : '&dn=${Uri.encodeComponent(name)}';
  return TorrentFileInfo(
    infoHash: infoHash,
    name: name,
    magnetUrl: 'magnet:?xt=urn:btih:${infoHash.toUpperCase()}$dn',
  );
}

String _infoName(Map<String, _BValue> infoMap) {
  for (final key in const ['name.utf-8', 'name']) {
    final value = infoMap[key]?.value;
    if (value is List<int> && value.isNotEmpty) {
      // 名字多为 UTF-8；解不出的字节用替换符，不因名字坏
      // 就整颗种子报错（infohash 不受影响）。
      return utf8.decode(value, allowMalformed: true).trim();
    }
  }
  return '';
}

/// 一个 bencode 值及其在原文件中的字节区间 [start, end)。
class _BValue {
  const _BValue(this.value, this.start, this.end);

  /// int / 字节串 / 值列表 / 字典（键按 latin1 解，
  /// 种子键都是 ASCII）。
  final Object value;
  final int start;
  final int end;
}

class _BencodeParser {
  _BencodeParser(this.bytes);

  final List<int> bytes;
  int _pos = 0;

  _BValue parseValue() {
    if (_pos >= bytes.length) {
      throw const TorrentParseException('种子文件不完整（提前结束）');
    }
    final start = _pos;
    final marker = bytes[_pos];
    if (marker == 0x69) {
      // 'i' 整数 i<数字>e
      final end = bytes.indexOf(0x65, _pos);
      if (end < 0) {
        throw const TorrentParseException('种子文件损坏（整数没结尾）');
      }
      final text = ascii.decode(bytes.sublist(_pos + 1, end));
      final value = int.tryParse(text);
      if (value == null) {
        throw const TorrentParseException('种子文件损坏（整数格式不对）');
      }
      _pos = end + 1;
      return _BValue(value, start, _pos);
    }
    if (marker == 0x6c) {
      // 'l' 列表 l<值...>e
      _pos++;
      final items = <_BValue>[];
      while (true) {
        if (_pos >= bytes.length) {
          throw const TorrentParseException('种子文件不完整（列表没结尾）');
        }
        if (bytes[_pos] == 0x65) {
          _pos++;
          break;
        }
        items.add(parseValue());
      }
      return _BValue(items, start, _pos);
    }
    if (marker == 0x64) {
      // 'd' 字典 d<键 值...>e，键必须是字节串
      _pos++;
      final map = <String, _BValue>{};
      while (true) {
        if (_pos >= bytes.length) {
          throw const TorrentParseException('种子文件不完整（字典没结尾）');
        }
        if (bytes[_pos] == 0x65) {
          _pos++;
          break;
        }
        final key = parseValue();
        if (key.value is! List<int>) {
          throw const TorrentParseException('种子文件损坏（字典键不是字符串）');
        }
        map[latin1.decode(key.value as List<int>)] = parseValue();
      }
      return _BValue(map, start, _pos);
    }
    if (marker >= 0x30 && marker <= 0x39) {
      // 字节串 <长度>:<字节>
      final colon = bytes.indexOf(0x3a, _pos);
      if (colon < 0) {
        throw const TorrentParseException('种子文件损坏（字符串没冒号）');
      }
      final length = int.tryParse(ascii.decode(bytes.sublist(_pos, colon)));
      if (length == null || length < 0) {
        throw const TorrentParseException('种子文件损坏（字符串长度不对）');
      }
      final dataStart = colon + 1;
      final dataEnd = dataStart + length;
      if (dataEnd > bytes.length) {
        throw const TorrentParseException('种子文件不完整（字符串被截断）');
      }
      _pos = dataEnd;
      return _BValue(bytes.sublist(dataStart, dataEnd), start, _pos);
    }
    throw const TorrentParseException('不是种子文件（格式认不出）');
  }
}
