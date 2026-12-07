/// 鉴权种子分片（A 段）。
///
/// 三段种子分开存在三个文件里（A/B/C），运行时按错位顺序拼合，
/// 用于派生解密「鉴权核心」的密钥（见 lib/auth/auth_gate.dart）。
/// 拆开的目的：包里不存在一个可直接抄走的完整种子常量。
const String kAuthSeedA = 'q7K2mV9z';
