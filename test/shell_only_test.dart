import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:fqapp/services/shell_only.dart';

void main() {
  test('空壳站表只留番茄短剧/红果/镜像', () {
    final d = jsonDecode(kShellModulesJson) as Map<String, dynamic>;
    final ids = [for (final s in d['sites'] as List) (s as Map)['id']];
    expect(ids, ['original', 'hongguo', 'hgtvmirror']);
  });
  test('默认构建非空壳', () {
    expect(kShellOnly, isFalse);
  });
}
