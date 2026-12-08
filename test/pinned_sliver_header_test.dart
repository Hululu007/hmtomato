import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fqapp/widgets/home/pinned_sliver_header.dart';

void main() {
  testWidgets('固定区滚动时钉住、网格从下方滚过', (tester) async {
    final controller = ScrollController();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: CustomScrollView(
            controller: controller,
            slivers: [
              const PinnedSliverHeader(
                extent: 48,
                child: Text('品牌行', key: ValueKey('pinned-brand')),
              ),
              const PinnedSliverHeader(
                extent: 36,
                child: Text('分类行', key: ValueKey('pinned-category')),
              ),
              SliverList.builder(
                itemCount: 60,
                itemBuilder: (_, i) =>
                    SizedBox(height: 60, child: Text('卡 $i')),
              ),
            ],
          ),
        ),
      ),
    );
    final brandTop = tester.getTopLeft(
      find.byKey(const ValueKey('pinned-brand')),
    );
    final categoryTop = tester.getTopLeft(
      find.byKey(const ValueKey('pinned-category')),
    );
    controller.jumpTo(1200);
    await tester.pump();
    expect(
      tester.getTopLeft(find.byKey(const ValueKey('pinned-brand'))),
      brandTop,
    );
    expect(
      tester.getTopLeft(find.byKey(const ValueKey('pinned-category'))),
      categoryTop,
    );
    expect(find.text('卡 25'), findsOneWidget);
  });

  testWidgets('extent 为 0 时不占位', (tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: CustomScrollView(
            slivers: [
              PinnedSliverHeader(extent: 0, child: Text('不该出现')),
              SliverToBoxAdapter(child: Text('内容')),
            ],
          ),
        ),
      ),
    );
    expect(find.text('不该出现'), findsNothing);
    expect(find.text('内容'), findsOneWidget);
  });
}
