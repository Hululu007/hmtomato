import 'package:flutter_test/flutter_test.dart';
import 'package:fqapp/actress/actress_search_match.dart';

/// 2026-12-05 用户令「全局搜索要支持模糊搜索、并且要快」的回归：
/// 归一、断词、SQL 生成三段的纯逻辑口径。
void main() {
  group('归一', () {
    test('番号：大小写与分隔符都抹平', () {
      expect(normalizeSearchText('SSIS-001'), 'ssis001');
      expect(normalizeSearchText('ssis 001'), 'ssis001');
      expect(normalizeSearchText('SSIS_001'), 'ssis001');
      expect(normalizeSearchText(' ssis.001 '), 'ssis001');
    });

    test('人名：中文与间隔号', () {
      expect(normalizeSearchText('三上 悠亚'), '三上悠亚');
      expect(normalizeSearchText('三上·悠亚'), '三上悠亚');
    });
  });

  group('断词', () {
    test('按空白切段并去重', () {
      expect(searchTokens('三上 悠亚'), ['三上', '悠亚']);
      expect(searchTokens('ssis ssis 001'), ['ssis', '001']);
    });

    test('最多四段', () {
      expect(searchTokens('a b c d e').length, 4);
    });

    test('空串与纯分隔符不产词', () {
      expect(searchTokens('   '), isEmpty);
      expect(searchTokens(' - _ '), isEmpty);
    });
  });

  group('SQL 生成', () {
    test('每个词一组，组间 AND，列数×2 个占位符', () {
      final clause = buildSearchMatch(
        columns: ['title', 'code'],
        query: 'ssis 001',
      );
      expect(clause.args.length, 2 * 2 * 2); // 2 词 × 2 列 × 生形+归一
      expect(' AND '.length > 0, isTrue);
      expect(clause.sql.split(' AND ').length, 2);
      expect(clause.sql.contains("ESCAPE '\\'"), isTrue);
      expect(clause.args.first, '%ssis%');
    });

    test('空查询出空子句', () {
      final clause = buildSearchMatch(columns: ['title'], query: '  ');
      expect(clause.sql, isEmpty);
      expect(clause.args, isEmpty);
    });

    test('通配符转义', () {
      final clause = buildSearchMatch(columns: ['title'], query: '100%');
      expect(clause.args.first, '%100\\%%');
    });
  });

  group('内存侧匹配', () {
    test('分隔符不同的番号能命中', () {
      expect(matchesSearchTokens('SSIS-001 三上悠亚', 'ssis001'), isTrue);
      expect(matchesSearchTokens('SSIS-001 三上悠亚', 'ssis 001'), isTrue);
    });

    test('多词必须全中', () {
      expect(matchesSearchTokens('SSIS-001 三上悠亚', 'ssis 悠亚'), isTrue);
      expect(matchesSearchTokens('SSIS-001 三上悠亚', 'ssis 桥本'), isFalse);
    });

    test('空查询放行', () {
      expect(matchesSearchTokens('anything', '  '), isTrue);
    });
  });
}
