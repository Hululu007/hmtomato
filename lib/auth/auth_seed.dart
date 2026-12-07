import 'auth_seed_a.dart';
import 'auth_seed_b.dart';

/// 鉴权种子分片（C 段）。
const String _kAuthSeedC = 'Ws3Ny6HdPq5';

/// 三段分片错位拼合（不是按 A→B→C 顺序拼）。
///
/// 顺序写死在这里，改这个函数等于换掉整把密钥——鉴权核心必须同步重新生成，
/// 否则所有客户端解不开、启动即退出。别随手改。
String authSeed() {
  return '${kAuthSeedB.substring(4)}${kAuthSeedA.substring(0, 4)}'
      '${_kAuthSeedC.substring(8)}${kAuthSeedB.substring(0, 4)}'
      '${_kAuthSeedC.substring(0, 8)}${kAuthSeedA.substring(4)}';
}
