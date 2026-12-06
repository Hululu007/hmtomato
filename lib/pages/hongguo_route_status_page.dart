import 'package:flutter/material.dart';

import '../services/hongguo_route_sync.dart';

/// 红果「线路与协议」状态页（照唐三果设置页形态）：线路来源/上次
/// 同步/当前线路、协议来源/当前参数，带手动同步入口。
///
/// 纪律提示写在页脚：正常播放不联网，播放失败才补拉（10 分钟最多
/// 一次）；拉不到就用内置基线，不影响播放。
class HongguoRouteStatusPage extends StatefulWidget {
  const HongguoRouteStatusPage({super.key});

  @override
  State<HongguoRouteStatusPage> createState() => _HongguoRouteStatusPageState();
}

class _HongguoRouteStatusPageState extends State<HongguoRouteStatusPage> {
  HongguoSyncStatus? _status;
  bool _syncing = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final status = await HongguoRouteSync.shared.status();
    if (mounted) setState(() => _status = status);
  }

  Future<void> _manualSync() async {
    if (_syncing) return;
    setState(() => _syncing = true);
    try {
      await HongguoRouteSync.shared.refresh(force: true);
      await _load();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('线路与协议已同步')),
        );
      }
    } finally {
      if (mounted) setState(() => _syncing = false);
    }
  }

  String _timeText(DateTime? time) {
    if (time == null) return '尚未同步';
    String two(int v) => v.toString().padLeft(2, '0');
    return '${time.month}-${two(time.day)} ${two(time.hour)}:${two(time.minute)}';
  }

  Widget _row(String label, String value) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 92,
            child: Text(
              label,
              style: TextStyle(
                color: Theme.of(context).colorScheme.onSurfaceVariant,
              ),
            ),
          ),
          Expanded(child: Text(value)),
        ],
      ),
    );
  }

  Widget _section(String title, List<Widget> rows) {
    return Card(
      margin: const EdgeInsets.fromLTRB(16, 12, 16, 0),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              title,
              style: Theme.of(context)
                  .textTheme
                  .titleMedium
                  ?.copyWith(fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: 6),
            ...rows,
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final status = _status;
    return Scaffold(
      appBar: AppBar(title: const Text('红果线路与协议')),
      body: status == null
          ? const Center(child: CircularProgressIndicator())
          : ListView(
              padding: const EdgeInsets.only(bottom: 24),
              children: [
                _section('线路', [
                  _row('来源', status.routesSource),
                  _row('上次同步', _timeText(status.routesSyncedAt)),
                  _row('当前线路', '${status.hosts.length} 条'),
                  for (final host in status.hosts) _row('', host),
                ]),
                _section('协议参数', [
                  _row('来源', status.wireSource),
                  _row('上次校验', _timeText(status.wireSyncedAt)),
                  if (status.wireResult.isNotEmpty)
                    _row('校验结果', status.wireResult),
                  _row('field21', '${status.wire.field21}'),
                  _row('flags', status.wire.flagsHex),
                  _row(
                    '版本画像',
                    '${status.wire.versionName} / ${status.wire.versionCode}',
                  ),
                  _row(
                    '机型',
                    '${status.wire.deviceBrand} ${status.wire.deviceType}',
                  ),
                  _row('渠道', status.wire.channel),
                ]),
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
                  child: FilledButton.icon(
                    onPressed: _syncing ? null : _manualSync,
                    icon: _syncing
                        ? const SizedBox(
                            width: 16,
                            height: 16,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Icon(Icons.sync),
                    label: Text(_syncing ? '同步中…' : '手动同步线路与协议'),
                  ),
                ),
                const Padding(
                  padding: EdgeInsets.fromLTRB(16, 16, 16, 0),
                  child: Text(
                    '线路与协议参数会自动同步：正常播放不联网，播放失败才补拉，'
                    '10 分钟内最多一次。拉不到或校验不过时自动用内置基线，'
                    '不影响播放。',
                  ),
                ),
              ],
            ),
    );
  }
}
