/// 数据库写入让路闸（2026-12-12 用户令，12.90）：导入库
/// 导入进行中，刮削侧的 sqflite 批量写（strm 虚拟库同步）
/// 让路排队，不与导入/演员库读抢 sqflite 通道互相堵死。
/// 导入任务服务在 start/终局翻这个开关；写侧只读不写。
library;

class DbWriteGate {
  DbWriteGate._();

  /// 导入进行中（ImportJobService 维护）。
  static bool importRunning = false;
}
