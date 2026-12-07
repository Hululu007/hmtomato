import 'package:flutter_test/flutter_test.dart';
import 'package:fqapp/services/app_skeleton.dart';
import 'package:fqapp/services/rule_skeleton_spec.dart';
import 'package:fqapp/skeletons/skeleton_registry.dart';

void main() {
  group('规则自带 UI（col_type）→ 骨架参数', () {
    test('movie_3：影视卡三列', () {
      final spec = ruleSkeletonSpec('movie_3');
      expect(spec.family, RuleCardFamily.poster);
      expect(spec.columns, 3);
      expect(spec.listMode, isFalse);
    });

    test('video_2：两列，卡为竖版', () {
      final spec = ruleSkeletonSpec('video_2');
      expect(spec.family, RuleCardFamily.poster);
      expect(spec.columns, 2);
      expect(spec.cardAspect, closeTo(3 / 4, 0.001));
    });

    test('text_1：列表模式', () {
      final spec = ruleSkeletonSpec('text_1');
      expect(spec.family, RuleCardFamily.text);
      expect(spec.listMode, isTrue);
      expect(spec.columns, 1);
    });

    test('pic_4：图集，方图', () {
      final spec = ruleSkeletonSpec('pic_4');
      expect(spec.family, RuleCardFamily.image);
      expect(spec.columns, 4);
      expect(spec.cardAspect, closeTo(1, 0.001));
    });

    test('novel_2：书卡', () {
      expect(ruleSkeletonSpec('novel_2').family, RuleCardFamily.book);
    });

    test('空 / 认不出的形态：影视卡三列兜底', () {
      for (final raw in ['', '  ', 'weird_x']) {
        final spec = ruleSkeletonSpec(raw);
        expect(spec.family, RuleCardFamily.unknown);
        expect(spec.columns, 3);
      }
    });

    test('列数钳在 1..5：movie_9 不会排出九列', () {
      expect(ruleSkeletonSpec('movie_9').columns, 5);
    });

    test('尾部不是数字时不吞族名', () {
      final spec = ruleSkeletonSpec('movie_home');
      expect(spec.family, RuleCardFamily.poster);
      expect(spec.columns, 3);
    });
  });

  group('骨架注册表', () {
    test('自带结构不进注册表（走页面原有代码）', () {
      expect(homeSkeletonFor(AppSkeleton.classic), isNull);
      expect(homeSkeletonRegistry.containsKey(AppSkeleton.classic), isFalse);
    });

    test('其余骨架都已注册，且 id 与键一致', () {
      for (final skeleton in AppSkeleton.values) {
        if (skeleton == AppSkeleton.classic) continue;
        final impl = homeSkeletonFor(skeleton);
        expect(impl, isNotNull, reason: '$skeleton 没有注册实现');
        expect(impl!.id, skeleton);
      }
    });

    test('骨架名往返：存储名能读回来', () {
      for (final skeleton in AppSkeleton.values) {
        expect(appSkeletonFromName(appSkeletonName(skeleton)), skeleton);
      }
      expect(appSkeletonFromName('不存在'), AppSkeleton.classic);
      expect(appSkeletonFromName(null), AppSkeleton.classic);
    });
  });
}
