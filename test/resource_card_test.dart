import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kniephos/models/vod.dart';
import 'package:kniephos/ui/detail_opener.dart';
import 'package:kniephos/ui/immersive/immersive_widgets.dart';
import 'package:kniephos/ui/widgets/poster_card.dart';

void main() {
  test('普通源缺少 vod_id 时不再被误判为推荐源', () {
    const item = VodItem(id: '示例影片', name: '示例影片', sourceKey: 'normal');
    expect(shouldSearchInsteadOfDetail(item, isDoubanSource: false), isFalse);
  });

  test('明确的豆瓣推荐源仍按片名全源搜索', () {
    const item = VodItem(id: '123', name: '示例影片', sourceKey: 'douban');
    expect(shouldSearchInsteadOfDetail(item, isDoubanSource: true), isTrue);
  });

  testWidgets('常规卡片悬停显示播放图标且点击始终有效', (tester) async {
    var taps = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Center(
            child: SizedBox(
              width: 160,
              height: 260,
              child: PosterCard(
                item: const VodItem(id: '', name: ''),
                onTap: () => taps++,
              ),
            ),
          ),
        ),
      ),
    );

    expect(find.byIcon(Icons.play_arrow_rounded), findsNothing);
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: Offset.zero);
    await mouse.moveTo(tester.getCenter(find.byType(PosterCard)));
    await tester.pump();
    expect(find.byIcon(Icons.play_arrow_rounded), findsOneWidget);

    await tester.tap(find.byType(PosterCard));
    await tester.pump();
    expect(taps, 1);
    await mouse.removePointer();
  });

  testWidgets('沉浸卡片聚焦显示播放图标，目录显示文件夹图标', (tester) async {
    var taps = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Center(
            child: ImmersiveCard(
              title: '突如其来 一瞬间 突缘其来',
              badge: '分类',
              showText: false,
              width: 160,
              onTap: () => taps++,
            ),
          ),
        ),
      ),
    );

    final title = tester.widget<Text>(find.text('突如其来 一瞬间 突缘其来'));
    expect(title.maxLines, 1);
    expect(title.overflow, TextOverflow.ellipsis);
    final cardHeight = tester.getSize(find.byType(ImmersiveCard)).height;
    expect(find.byIcon(Icons.folder_rounded), findsNothing);
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: Offset.zero);
    await mouse.moveTo(tester.getCenter(find.byType(ImmersiveCard)));
    await tester.pump();
    expect(find.byIcon(Icons.folder_rounded), findsOneWidget);
    expect(find.byIcon(Icons.play_arrow_rounded), findsNothing);
    expect(find.byType(OverflowBox), findsOneWidget);
    expect(tester.getSize(find.byType(ImmersiveCard)).height, cardHeight);

    await tester.tap(find.byType(ImmersiveCard));
    await tester.pump();
    expect(taps, 1);
    await mouse.removePointer();
  });
}
