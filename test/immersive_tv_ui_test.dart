import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart' show defaultTargetPlatform;
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kniephos/app.dart';
import 'package:kniephos/core/app_variant.dart';
import 'package:kniephos/core/net/app_http.dart';
import 'package:kniephos/models/site_config.dart';
import 'package:kniephos/models/vod.dart';
import 'package:kniephos/models/user_data.dart';
import 'package:kniephos/models/viewer_identity.dart';
import 'package:kniephos/ui/detail_tv.dart';
import 'package:kniephos/ui/detail_full.dart';
import 'package:kniephos/ui/pages/detail_page.dart';
import 'package:kniephos/models/tv_assist_contract.dart';
import 'package:kniephos/services/tv_assist_host/tv_assist_navigation_intent.dart';
import 'package:kniephos/ui/pages/player_page.dart';
import 'package:kniephos/services/viewer/member_runtime.dart';
import 'package:video_player_platform_interface/video_player_platform_interface.dart';
import 'package:kniephos/services/cms_source.dart';
import 'package:kniephos/services/jar_spider_service.dart';
import 'package:kniephos/services/js_spider_service.dart';
import 'package:kniephos/services/live_service.dart';
import 'package:kniephos/services/local_store.dart';
import 'package:kniephos/services/py_spider_service.dart';
import 'package:kniephos/services/search_service.dart';
import 'package:kniephos/services/source_service.dart';
import 'package:kniephos/state/app_state.dart';
import 'package:kniephos/ui/immersive/immersive_category_page.dart';
import 'package:kniephos/ui/immersive/immersive_metrics.dart';
import 'package:kniephos/ui/immersive/immersive_shell.dart';
import 'package:kniephos/ui/immersive/immersive_search_page.dart';
import 'package:kniephos/ui/immersive/settings/group_content.dart';
import 'package:kniephos/ui/immersive/immersive_settings_widgets.dart';
import 'package:kniephos/ui/immersive/immersive_widgets.dart';
import 'package:kniephos/ui/tv_detail_page.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _site = SourceBean(
  key: 'tv-ui-test',
  name: '测试片库',
  type: 0,
  api: 'https://example.invalid/api.php/provide/vod',
);

const _detail = VodDetail(
  id: 'vod-1',
  name: '焦点驱动的电影详情',
  year: '2026',
  area: '中国大陆',
  type: '剧情',
  des: '用于验证大屏详情布局、历史续播、收藏和遥控器焦点。',
  flags: ['主线', '备用'],
  episodes: {
    '主线': [Episode(name: '第 1 集', url: 'https://example.invalid/1')],
    '备用': [
      Episode(name: '第 1 集', url: 'https://example.invalid/2-1'),
      Episode(name: '第 2 集', url: 'https://example.invalid/2-2'),
    ],
  },
  sourceKey: 'tv-ui-test',
);

class _UiSourceService extends SourceService {
  _UiSourceService(AppHttp http)
    : super(
        CmsSource(http),
        JsSpiderService(),
        PySpiderService(),
        JarSpiderService(http: http),
      );

  String? mediaPath;

  @override
  Future<PlayResult> resolvePlay({
    required SourceBean site,
    required SiteConfig config,
    required String flag,
    required String rawUrl,
    bool jarReady = false,
  }) async => PlayResult(url: mediaPath ?? rawUrl);

  @override
  Future<CmsResult> home(SourceBean site) async => CmsResult(
    items: [
      for (var i = 1; i <= 8; i++)
        VodItem(id: 'vod-$i', name: '样片$i', sourceKey: site.key),
    ],
  );

  @override
  Future<CmsResult> category(
    SourceBean site,
    String tid,
    String pg,
    Map<String, String> filters,
  ) async => CmsResult(
    items: [
      for (var i = 0; i < 10; i++)
        VodItem(id: 'movie-$i', name: '海报$i', sourceKey: site.key),
    ],
    page: 1,
    pagecount: 2,
  );

  @override
  Future<VodDetail?> detail(
    SourceBean site,
    String id, {
    String name = '',
  }) async => _detail;
}

class _CinemaVideo extends VideoPlayerPlatform {
  final List<StreamController<VideoEvent>> events = [];

  @override
  Future<void> init() async {}

  @override
  Future<int?> createWithOptions(VideoCreationOptions options) async {
    final id = events.length;
    // 在测试时钟所在的 Zone 完成取消，避免默认空 Future 跳到真实时钟。
    events.add(StreamController<VideoEvent>(onCancel: () async {}));
    return id;
  }

  @override
  Stream<VideoEvent> videoEventsFor(int playerId) => events[playerId].stream;

  @override
  Future<void> dispose(int playerId) async {
    if (!events[playerId].isClosed) unawaited(events[playerId].close());
  }

  @override
  Future<void> setLooping(int playerId, bool looping) async {}

  @override
  Future<void> setVolume(int playerId, double volume) async {}

  @override
  Future<void> setPlaybackSpeed(int playerId, double speed) async {}

  @override
  Future<void> play(int playerId) async {}

  @override
  Future<void> pause(int playerId) async {}

  @override
  Future<void> seekTo(int playerId, Duration position) async {}

  @override
  Future<Duration> getPosition(int playerId) async =>
      const Duration(seconds: 30);

  @override
  Widget buildViewWithOptions(VideoViewOptions options) => const SizedBox();

  void initialized() => events.last.add(
    VideoEvent(
      eventType: VideoEventType.initialized,
      duration: const Duration(minutes: 2),
      size: const Size(640, 360),
    ),
  );

  void playing(bool value) => events.last.add(
    VideoEvent(
      eventType: VideoEventType.isPlayingStateUpdate,
      isPlaying: value,
    ),
  );
}

Future<AppState> _app() async {
  final http = AppHttp();
  final tokens = <String, String>{};
  final source = _UiSourceService(http);
  return AppState(
    store: await LocalStore.create(),
    http: http,
    sourceService: source,
    searchService: SearchService(source),
    liveService: LiveService(http, source),
    driveTokens: tokens,
  );
}

Widget _wrap(AppState app, Widget home) => AppScope(
  state: app,
  child: MaterialApp(theme: ThemeData.dark(useMaterial3: true), home: home),
);

Future<void> _surface(WidgetTester tester, Size size) async {
  // 只调 setSurfaceSize 不会改 MediaQuery（它来自 View 的物理尺寸），
  // 响应式断点取的是 MediaQuery，所以两边都要设。
  tester.view.devicePixelRatio = 1.0;
  tester.view.physicalSize = size;
  await tester.binding.setSurfaceSize(size);
  addTearDown(() async {
    await tester.binding.setSurfaceSize(null);
    tester.view.resetPhysicalSize();
    tester.view.resetDevicePixelRatio();
  });
}

FocusNode _focusUnder(WidgetTester tester, Finder item) {
  final focus = find.descendant(of: item, matching: find.byType(Focus)).first;
  return tester.widget<Focus>(focus).focusNode!;
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  testWidgets('继续观看横卡获得焦点后显示播放图标并接受确定键', (tester) async {
    var taps = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Center(
            child: ImmersiveWideCard(
              title: '继续观看',
              subtitle: '第 2 集',
              badge: '断点续播',
              progress: 0.42,
              width: 296,
              onTap: () => taps++,
            ),
          ),
        ),
      ),
    );

    final card = find.byType(ImmersiveWideCard);
    expect(find.byIcon(Icons.play_arrow_rounded), findsNothing);
    final focus = _focusUnder(tester, card);
    focus.requestFocus();
    await tester.pump();
    expect(focus.hasFocus, isTrue);
    expect(find.byIcon(Icons.play_arrow_rounded), findsOneWidget);
    final scale = tester.widget<AnimatedScale>(
      find.descendant(of: card, matching: find.byType(AnimatedScale)).first,
    );
    expect(scale.scale, greaterThan(1));

    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump();
    expect(taps, 1);
  });

  testWidgets('Hero 主按钮聚焦时左右键切推荐、确定键执行且不自动轮播', (tester) async {
    final app = await _app();
    var taps = 0;
    await _surface(tester, const Size(1600, 1000));
    await tester.pumpWidget(
      _wrap(
        app,
        Scaffold(
          body: ImmersiveHero(
            height: 620,
            autoRotate: false,
            items: [
              for (var i = 0; i < 3; i++)
                ImmersiveHeroItem(
                  title: '',
                  subtitle: '推荐 ${i + 1}',
                  actionLabel: '动作 $i',
                  onTap: () => taps++,
                ),
            ],
          ),
        ),
      ),
    );
    await tester.pump();

    final action = find.ancestor(
      of: find.text('动作 0'),
      matching: find.byType(ImmersiveFocusable),
    );
    final focus = _focusUnder(tester, action);
    focus.requestFocus();
    await tester.pump();
    expect(focus.hasFocus, isTrue);
    expect(FocusManager.instance.primaryFocus, same(focus));
    expect(
      tester.widget<ImmersiveFocusable>(action.first).onHorizontalStep,
      isNotNull,
    );

    final pageView = find.byType(PageView);
    final controller = tester.widget<PageView>(pageView).controller!;
    expect(controller.page, 0);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    expect(controller.page, closeTo(1, 0.01));
    final nextFocus = _focusUnder(
      tester,
      find.ancestor(
        of: find.text('动作 1'),
        matching: find.byType(ImmersiveFocusable),
      ),
    );
    expect(nextFocus.hasFocus, isTrue);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    expect(controller.page, closeTo(0, 0.01));
    expect(focus.hasFocus, isTrue);

    await tester.pump(const Duration(seconds: 9));
    expect(controller.page, 0);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump();
    expect(taps, 1);
  });

  testWidgets('推荐位右键先选次操作，再切片；返回前一张时主操作可用', (tester) async {
    final app = await _app();
    await _surface(tester, const Size(960, 540));
    var calls = 0;
    await tester.pumpWidget(
      _wrap(
        app,
        Scaffold(
          body: ImmersiveHero(
            height: 335,
            autoRotate: false,
            items: [
              for (var i = 0; i < 2; i++)
                ImmersiveHeroItem(
                  title: '',
                  year: '2026',
                  subtitle: '纪录片',
                  actionLabel: '详情 $i',
                  onTap: () {},
                  secondaryLabel: '全源搜索',
                  onSecondaryTap: () => calls++,
                ),
            ],
          ),
        ),
      ),
    );
    await tester.pump();
    final action = find.ancestor(
      of: find.text('详情 0'),
      matching: find.byType(ImmersiveFocusable),
    );
    _focusUnder(tester, action).requestFocus();
    await tester.pump();
    Future<void> press(LogicalKeyboardKey key) async {
      await tester.sendKeyEvent(key);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
    }

    await press(LogicalKeyboardKey.arrowRight);
    expect(primaryFocus?.debugLabel, 'immersive-hero-secondary-0');
    await press(LogicalKeyboardKey.enter);
    expect(calls, 1);
    await press(LogicalKeyboardKey.arrowLeft);
    expect(primaryFocus?.debugLabel, 'immersive-hero-action-0');
    await press(LogicalKeyboardKey.arrowRight);
    await press(LogicalKeyboardKey.arrowRight);
    expect(primaryFocus?.debugLabel, 'immersive-hero-action-1');
    await press(LogicalKeyboardKey.arrowLeft);
    expect(primaryFocus?.debugLabel, 'immersive-hero-action-0');
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('搜索输入返回后焦点在搜索按钮，空查询确认可回到输入框', (tester) async {
    await _surface(tester, const Size(960, 540));
    await tester.pumpWidget(
      _wrap(await _app(), const Scaffold(body: ImmersiveSearchPage())),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byType(TextField));
    await tester.pumpAndSettle();
    expect(primaryFocus?.debugLabel, 'immersive-search-input');
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(primaryFocus?.debugLabel, 'immersive-search-submit');
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(primaryFocus?.debugLabel, 'immersive-search-input');
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('没有订阅时 TV 设置可用确定键打开导入面板', (tester) async {
    final app = await _app();
    await _surface(tester, const Size(1280, 720));
    final node = FocusNode();
    addTearDown(node.dispose);
    final item = subscriptionGroup(app).items
        .firstWhere((i) => i.title == '导入订阅');
    await tester.pumpWidget(
      _wrap(
        app,
        Scaffold(
          body: TvItemRow(item: item, focusNode: node),
        ),
      ),
    );
    node.requestFocus();
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(find.text('订阅地址'), findsOneWidget);
    expect(find.text('开始导入'), findsOneWidget);
  });

  testWidgets('TV 窄矮横屏 851×393：Hero 收敛后主操作在首屏内且确定键可触发', (tester) async {
    final app = await _app();
    var taps = 0;
    await _surface(tester, const Size(851, 393));
    await tester.pumpWidget(
      _wrap(
        app,
        MediaQuery(
          data: const MediaQueryData(size: Size(851, 393)),
          child: Builder(
            builder: (context) {
              final m = ImmersiveMetrics.of(context);
              return Scaffold(
                body: SingleChildScrollView(
                  child: ImmersiveHero(
                    height: m.heroHeight,
                    autoRotate: false,
                    items: [
                      ImmersiveHeroItem(
                        title: '窄屏主推影片',
                        subtitle: '剧情 · 2026',
                        description:
                            '用于验证 TV 窄而矮的横屏窗口下，Hero 按实际可用高度收敛后，主操作按钮不会落到首屏之外。',
                        actionLabel: '立即播放',
                        onTap: () => taps++,
                      ),
                    ],
                  ),
                ),
              );
            },
          ),
        ),
      ),
    );
    await tester.pump();
    expect(tester.takeException(), isNull);

    final action = find.ancestor(
      of: find.text('立即播放'),
      matching: find.byType(ImmersiveFocusable),
    );
    expect(action, findsOneWidget);
    final rect = tester.getRect(action);
    expect(rect.top, greaterThanOrEqualTo(0));
    expect(rect.left, greaterThanOrEqualTo(0));
    expect(rect.right, lessThanOrEqualTo(851));
    expect(
      rect.bottom,
      lessThanOrEqualTo(393),
      reason: '851×393 下主操作按钮必须完整落在首屏',
    );

    final focus = _focusUnder(tester, action);
    focus.requestFocus();
    await tester.pump();
    expect(focus.hasFocus, isTrue);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump();
    expect(taps, 1);
    await tester.pumpWidget(const SizedBox.shrink());
    // 让 TitleTint 触发的封面取色请求超时计时器在测试结束前跑完。
    await tester.pump(const Duration(seconds: 10));
  });

  testWidgets('TV 导入面板接管焦点，方向键与确定键可操作，取消和返回后焦点回到入口', (tester) async {
    final app = await _app();
    await _surface(tester, const Size(1280, 720));
    final node = FocusNode();
    addTearDown(node.dispose);
    final item = subscriptionGroup(app).items
        .firstWhere((i) => i.title == '导入订阅');
    await tester.pumpWidget(
      _wrap(
        app,
        Scaffold(
          body: TvItemRow(item: item, focusNode: node),
        ),
      ),
    );
    node.requestFocus();
    await tester.pump();
    expect(node.hasPrimaryFocus, isTrue);

    // 确定键打开面板：焦点进入弹层路由，不再停留在触发入口。
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(find.text('订阅地址'), findsOneWidget);
    expect(find.text('开始导入'), findsOneWidget);
    expect(node.hasPrimaryFocus, isFalse);
    expect(primaryFocus, isNotNull);
    expect(primaryFocus, isNot(node));

    // 纯方向键进入弹层控件：向上落到本地包按钮，再向右落到「开始导入」。
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
    await tester.pump();
    expect(primaryFocus, isNot(node));
    expect(primaryFocus?.context, isNotNull);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pump();
    final startButton = tester.widget<FilledButton>(
      find.ancestor(of: find.text('开始导入'), matching: find.byType(FilledButton)),
    );
    expect(startButton.onPressed, isNotNull);

    // 确定键激活「开始导入」：空地址给出真实校验提示，面板不关闭。
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(find.textContaining('请输入订阅地址'), findsOneWidget);
    expect(find.text('导入源'), findsOneWidget);

    // 方向键右移到「取消」，确定键关闭面板并回到原入口。
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(find.text('导入源'), findsNothing);
    expect(node.hasPrimaryFocus, isTrue);

    // 再次用确定键打开后按系统返回键：面板关闭且焦点仍回到入口。
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(find.text('导入源'), findsOneWidget);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('导入源'), findsNothing);
    expect(node.hasPrimaryFocus, isTrue);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  for (final ok in [LogicalKeyboardKey.enter, LogicalKeyboardKey.select]) {
    testWidgets(
      'Windows 沉浸侧栏隔离和失焦恢复 · ${ok.keyLabel}',
      (tester) async {
        await _surface(tester, const Size(1920, 1080));
        await tester.pumpWidget(_wrap(await _app(), const ImmersiveShell()));
        await tester.pump();
        Future<void> press(LogicalKeyboardKey key) async {
          if (key == LogicalKeyboardKey.select) {
            // Windows 测试映射缺少 VK_SELECT，用 DPAD_CENTER 模拟遥控器发出的
            // 确认键。应用仍按 Windows 平台和同一分辨率布局。
            await tester.sendKeyEvent(
              key,
              platform: 'android',
              physicalKey: PhysicalKeyboardKey.gameButtonA,
            );
          } else {
            await tester.sendKeyEvent(key, platform: 'windows');
          }
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 300));
        }

        await press(LogicalKeyboardKey.arrowUp);
        expect(primaryFocus?.debugLabel, 'immersive-tab-0');
        for (int i = 1; i < 6; i++) {
          await press(LogicalKeyboardKey.arrowDown);
          expect(primaryFocus?.debugLabel, 'immersive-tab-$i');
        }
        await press(LogicalKeyboardKey.arrowDown);
        expect(primaryFocus?.debugLabel, 'immersive-rail-exit');
        await press(LogicalKeyboardKey.arrowUp);
        await press(ok);
        expect(find.text('订阅配置'), findsOneWidget);
        await press(LogicalKeyboardKey.arrowRight);
        await press(LogicalKeyboardKey.arrowUp);
        expect(primaryFocus, isNot(isA<FocusScopeNode>()));
        expect(
          primaryFocus?.ancestors.any(
            (n) => n.debugLabel == 'immersive-chrome',
          ),
          false,
        );
        primaryFocus?.unfocus();
        await tester.pump();
        await press(LogicalKeyboardKey.arrowLeft);
        expect(primaryFocus?.debugLabel, 'immersive-tab-5');
        await tester.pumpWidget(const SizedBox.shrink());
      },
      variant: TargetPlatformVariant.only(TargetPlatform.windows),
      skip: kMisaTv,
    );
  }

  testWidgets(
    'TV #115 四列选剧网格换行后按右键仍移到同排第三项',
    (tester) async {
      await _surface(tester, const Size(960, 540));
      tester.view.devicePixelRatio = 4;
      tester.view.physicalSize = const Size(3840, 2160);
      await tester.pumpWidget(
        _wrap(
          await _app(),
          const ImmersiveCategoryPage(
            site: _site,
            sortClass: SortClass(id: '1', name: '电视剧'),
          ),
        ),
      );
      await tester.pumpAndSettle();
      Finder card(int i) => find.byWidgetPredicate(
        (w) => w is ImmersiveCard && w.title == '海报$i',
      );
      FocusNode focus(int i) => _focusUnder(tester, card(i));
      Future<void> press(LogicalKeyboardKey key, int expected) async {
        await tester.sendKeyEvent(key);
        await tester.pumpAndSettle();
        expect(
          primaryFocus?.context
              ?.findAncestorWidgetOfExactType<ImmersiveCard>()
              ?.title,
          '海报$expected',
          reason: '按 ${key.keyLabel} 后的当前海报',
        );
      }

      final top = tester.getTopLeft(card(0)).dy;
      expect(tester.getTopLeft(card(3)).dy, top);
      expect(tester.getTopLeft(card(4)).dy, greaterThan(top));
      focus(6).requestFocus();
      await tester.pumpAndSettle();
      // 旧版在「左、上、右」后会回到海报6，跳回屏幕下方的第二行。
      await press(LogicalKeyboardKey.arrowLeft, 5);
      expect(tester.getCenter(card(5)).dy, inInclusiveRange(0, 540));
      await press(LogicalKeyboardKey.arrowUp, 1);
      await press(LogicalKeyboardKey.arrowRight, 2);
      expect(
        find.descendant(
          of: card(2),
          matching: find.byIcon(Icons.play_arrow_rounded),
        ),
        findsOneWidget,
      );
      expect(tester.getCenter(card(2)).dy, inInclusiveRange(0, 540));

      // 长按到行尾不能跳行，松键时也不应再移动。
      await tester.sendKeyDownEvent(LogicalKeyboardKey.arrowRight);
      await tester.pumpAndSettle();
      expect(primaryFocus, same(focus(3)));
      await tester.sendKeyRepeatEvent(LogicalKeyboardKey.arrowRight);
      await tester.pumpAndSettle();
      expect(primaryFocus, same(focus(3)));
      await tester.sendKeyUpEvent(LogicalKeyboardKey.arrowRight);
      await tester.pumpAndSettle();
      expect(primaryFocus, same(focus(3)));

      await press(LogicalKeyboardKey.arrowDown, 7);
      await press(LogicalKeyboardKey.arrowLeft, 6);
      await press(LogicalKeyboardKey.arrowLeft, 5);
      await press(LogicalKeyboardKey.arrowDown, 9);
      // 末行只有两项，手机协助和实体键行为一致。
      for (final (direction, expected) in [
        (TvAssistDirection.right, 9),
        (TvAssistDirection.left, 8),
        (TvAssistDirection.left, 8),
        (TvAssistDirection.right, 9),
      ]) {
        expect(
          TvAssistNavigationIntent.direction(direction).dispatch(),
          isTrue,
        );
        await tester.pumpAndSettle();
        expect(primaryFocus, same(focus(expected)));
      }
      await press(LogicalKeyboardKey.arrowUp, 5);
      await tester.pumpWidget(const SizedBox.shrink());
    },
    variant: TargetPlatformVariant.only(TargetPlatform.android),
    skip: !kMisaTv,
  );

  testWidgets('TV #115 宽屏网格可继续向右，只有首列按左返回侧栏', (tester) async {
    await _surface(tester, const Size(1920, 1080));
    final app = await _app();
    app.history = [
      for (var i = 0; i < 10; i++)
        HistoryItem(key: 'h$i', name: '历史$i', updatedAt: 10 - i),
    ];
    await tester.pumpWidget(_wrap(app, const ImmersiveShell()));
    await tester.pumpAndSettle();
    Future<void> press(LogicalKeyboardKey key) async {
      await tester.sendKeyEvent(key);
      await tester.pumpAndSettle();
    }

    for (var i = 0; i < 3; i++) {
      await press(LogicalKeyboardKey.arrowDown);
    }
    await press(LogicalKeyboardKey.enter);
    FocusNode focus(int i) => _focusUnder(
      tester,
      find.byWidgetPredicate((w) => w is ImmersiveCard && w.title == '历史$i'),
    );
    focus(3).requestFocus();
    await tester.pumpAndSettle();
    await press(LogicalKeyboardKey.arrowRight);
    expect(primaryFocus, same(focus(4)));
    for (var i = 3; i >= 0; i--) {
      await press(LogicalKeyboardKey.arrowLeft);
      expect(primaryFocus, same(focus(i)));
    }
    await press(LogicalKeyboardKey.arrowLeft);
    expect(primaryFocus?.debugLabel, 'immersive-tab-3');
    await tester.pumpWidget(const SizedBox.shrink());
  }, skip: !kMisaTv);

  testWidgets('TV 侧栏上下不越界，向右进入内容，上下不跳回侧栏', (tester) async {
    await _surface(tester, const Size(1920, 1080));
    await tester.pumpWidget(_wrap(await _app(), const ImmersiveShell()));
    await tester.pump();
    Future<void> press(LogicalKeyboardKey key) async {
      await tester.sendKeyEvent(key);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
    }

    await press(LogicalKeyboardKey.arrowUp);
    expect(primaryFocus?.debugLabel, 'immersive-tab-0');
    for (var i = 0; i < 6; i++) {
      await press(LogicalKeyboardKey.arrowDown);
    }
    expect(primaryFocus?.debugLabel, 'immersive-tab-5');
    await press(LogicalKeyboardKey.enter);
    await press(LogicalKeyboardKey.arrowRight);
    expect(
      primaryFocus?.ancestors.any((n) => n.debugLabel == 'immersive-chrome'),
      isFalse,
    );
    await press(LogicalKeyboardKey.arrowUp);
    expect(
      primaryFocus?.ancestors.any((n) => n.debugLabel == 'immersive-chrome'),
      isFalse,
    );
    await tester.pumpWidget(const SizedBox.shrink());
  }, skip: !kMisaTv);

  testWidgets('TV 从搜索返回首页后需再按两次才退出', (tester) async {
    final app = await _app();
    await _surface(tester, const Size(1920, 1080));
    var exits = 0;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'SystemNavigator.pop') exits++;
        return null;
      },
    );
    await tester.pumpWidget(_wrap(app, const ImmersiveShell()));
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump();
    await tester.binding.handlePopRoute();
    await tester.pump();
    expect(find.text('再按一次返回键退出应用'), findsNothing);
    await tester.binding.handlePopRoute();
    await tester.pump();
    expect(find.text('再按一次返回键退出应用'), findsOneWidget);
    await tester.pump(const Duration(seconds: 3));
    await tester.binding.handlePopRoute();
    await tester.pump();
    expect(exits, 0);
    await tester.binding.handlePopRoute();
    await tester.pump();
    expect(exits, 1);
    await tester.pumpWidget(const SizedBox.shrink());
  }, skip: !kMisaTv);

  testWidgets('沉浸导航支持方向键和确定键，左侧栏按焦点展开、空闲收起', (tester) async {
    final app = await _app();
    await _surface(tester, const Size(1920, 1080));
    await tester.pumpWidget(_wrap(app, const ImmersiveShell()));
    await tester.pump();

    expect(FocusManager.instance.primaryFocus?.debugLabel, 'immersive-tab-0');
    // 左侧栏是竖排：上下键在导航项之间移动。
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pump();
    expect(FocusManager.instance.primaryFocus?.debugLabel, 'immersive-tab-1');
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump();
    expect(find.text('输入片名，搜索所有可用源'), findsOneWidget);

    // 焦点离开导航栏后收起成图标栏；导航始终在屏，不会像旧顶栏那样滑出去。
    FocusManager.instance.primaryFocus?.unfocus();
    await tester.pump(const Duration(seconds: 5));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    final rail = find.byKey(const Key('immersive-rail'));
    expect(rail, findsOneWidget);
    expect(tester.getSize(rail).width, closeTo(76, 0.5));
    if (kMisaTv) {
      expect(find.byTooltip('退出沉浸观影'), findsNothing);
    } else {
      expect(find.byTooltip('退出沉浸观影'), findsOneWidget);
    }

    // 焦点回到导航栏（鼠标点按同样带焦点）后重新展开。
    await tester.tap(find.byIcon(Icons.home_rounded).first);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(tester.getSize(rail).width, closeTo(232, 0.5));

    // 960×540 可能是高密度电视，TV 版保留侧栏，普通安卓手机回落到顶栏。
    await _surface(tester, const Size(960, 540));
    await tester.pump();
    expect(tester.takeException(), isNull);
    expect(rail, kMisaTv ? findsOneWidget : findsNothing);
    await _surface(tester, const Size(390, 844));
    await tester.pump();
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    '续看首屏 · 侧栏直达、队列、详情返回与同站点切档',
    (tester) async {
      await _surface(tester, const Size(960, 540));
      final app = await _app();
      app.viewerRuntime = await ViewerMemberRuntime.bootstrap(app.store);
      const child = ViewerId('cinema-child');
      await app.createViewerMember(
        id: child.value,
        displayName: '小童',
        kind: ViewerKind.child,
        maxRating: 10,
        allowSearch: false,
        allowDownloads: false,
      );
      app.debugSetConfig(const SiteConfig(sites: [_site]));
      app.activeSiteKey = _site.key;
      app.history = [
        for (int i = 1; i <= 11; i++)
          HistoryItem(
            key: 'tv-ui-test|vod-$i',
            sourceKey: _site.key,
            vodId: 'vod-$i',
            name: '第$i部没有海报的特别特别长的中文片名用于测试小屏截断',
            updatedAt: 50 - i,
            flag: '备用',
            episodeName: '第 2 集',
            episodeIndex: 1,
            positionMs: 32000,
            durationMs: 120000,
          ),
      ];
      installTvDetailOpener();
      await tester.pumpWidget(
        AppScope(
          state: app,
          child: MaterialApp(
            theme: ThemeData.light(),
            home: const ImmersiveShell(),
          ),
        ),
      );
      await tester.pumpAndSettle();
      Future<void> press(LogicalKeyboardKey key) async {
        await tester.sendKeyEvent(key);
        await tester.pumpAndSettle();
      }

      expect(find.text('继续观看'), findsOneWidget);
      expect(tester.getTopLeft(find.text('片库推荐')).dy, lessThan(540));
      expect(primaryFocus?.debugLabel, 'immersive-tab-0');
      await press(LogicalKeyboardKey.arrowRight);
      expect(primaryFocus?.debugLabel, 'immersive-home-play');
      await press(LogicalKeyboardKey.arrowRight);
      expect(primaryFocus?.debugLabel, 'immersive-home-details');
      await press(LogicalKeyboardKey.enter);
      expect(find.byType(TvDetailPage), findsOneWidget);
      expect(
        Theme.of(tester.element(find.text('选集'))).brightness,
        Brightness.dark,
      );
      expect(primaryFocus?.debugLabel, 'tv-detail-play');
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(primaryFocus?.debugLabel, 'immersive-home-details');
      await press(LogicalKeyboardKey.arrowRight);
      expect(primaryFocus?.debugLabel, contains('vod-2'));
      await press(LogicalKeyboardKey.arrowDown);
      expect(primaryFocus?.debugLabel, contains('vod-3'));
      for (int i = 4; i <= 11; i++) {
        await press(LogicalKeyboardKey.arrowDown);
        expect(primaryFocus?.debugLabel, contains('vod-$i'));
      }
      await press(LogicalKeyboardKey.arrowLeft);
      await press(LogicalKeyboardKey.arrowRight);
      expect(primaryFocus?.debugLabel, contains('vod-11'));
      await press(LogicalKeyboardKey.arrowLeft);
      await press(LogicalKeyboardKey.arrowLeft);
      await press(LogicalKeyboardKey.arrowLeft);
      expect(primaryFocus?.debugLabel, 'immersive-tab-0');
      expect(await app.switchViewerMember(child), isTrue);
      expect(app.familyRestrictedActive, isTrue);
      await tester.pump();
      expect(find.textContaining('没有海报'), findsNothing);
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text('继续观看'), findsNothing);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(seconds: 20));
    },
    variant: TargetPlatformVariant.only(
      kMisaTv ? TargetPlatform.android : TargetPlatform.windows,
    ),
  );

  testWidgets(
    kMisaTv ? 'TV 续看 → 详情 → 播放器 → 返回，保留进度与原焦点' : '手机遥控从沉浸首页进入详情、选集续播，返回恢复焦点',
    (tester) async {
      await _surface(tester, const Size(1280, 720));
      final dir = Directory.systemTemp.createTempSync('cinema-tv-');
      addTearDown(() => dir.deleteSync(recursive: true));
      final file = File('${dir.path}/demo.mp4')..writeAsBytesSync([0, 1, 2]);
      const window = MethodChannel('window_manager');
      final messenger = tester.binding.defaultBinaryMessenger;
      // Flutter 测试没有 Android 宿主，模拟主线程确认旧视图已释放。
      final android = defaultTargetPlatform == TargetPlatform.android;
      var surfaceDetached = false;
      if (android) {
        const device = MethodChannel('com.kniephos.kniephos/sleep_inhibitor');
        messenger.setMockMethodCallHandler(device, (call) async {
          if (call.method == 'awaitVideoSurfaceDisposal') {
            surfaceDetached = true;
          }
          return null;
        });
        addTearDown(() => messenger.setMockMethodCallHandler(device, null));
      }
      messenger.setMockMethodCallHandler(
        window,
        (call) async => switch (call.method) {
          'isMaximized' || 'isFullScreen' || 'isPreventClose' => false,
          _ => null,
        },
      );
      addTearDown(() => messenger.setMockMethodCallHandler(window, null));
      final previous = VideoPlayerPlatform.instance;
      final platform = _CinemaVideo();
      VideoPlayerPlatform.instance = platform;
      addTearDown(() => VideoPlayerPlatform.instance = previous);
      final app = await _app();
      // 禁用原生 FFmpeg 注册，确保安卓与桌面都使用本测试的 video_player 内核。
      app.playerSettings = app.playerSettings.copyWith(
        useFfmpeg: false,
        immersiveMode: true,
      );
      app.viewerRuntime = await ViewerMemberRuntime.bootstrap(app.store);
      app.debugSetConfig(const SiteConfig(sites: [_site]));
      app.activeSiteKey = _site.key;
      (app.sourceService as _UiSourceService).mediaPath = file.path;
      app.history = const [
        HistoryItem(
          key: 'tv-ui-test|vod-1',
          vodId: 'vod-1',
          sourceKey: 'tv-ui-test',
          name: '续看样片',
          flag: '备用',
          episodeName: '第 2 集',
          episodeIndex: 1,
          positionMs: 32000,
          durationMs: 120000,
          updatedAt: 1,
        ),
      ];
      if (kMisaTv) {
        installTvDetailOpener();
      } else {
        installFullDetailOpener();
      }
      await tester.pumpWidget(_wrap(app, const ImmersiveShell()));
      await tester.pumpAndSettle();
      Future<void> tick() async {
        for (int i = 0; i < 10; i++) {
          await tester.pump(const Duration(milliseconds: 80));
        }
      }

      if (kMisaTv) {
        for (final key in [
          LogicalKeyboardKey.arrowRight,
          LogicalKeyboardKey.arrowRight,
          LogicalKeyboardKey.enter,
          LogicalKeyboardKey.enter,
        ]) {
          await tester.sendKeyEvent(key);
          await tick();
        }
      } else {
        for (final direction in <TvAssistDirection?>[
          TvAssistDirection.right,
          TvAssistDirection.right,
          null,
          TvAssistDirection.down,
          TvAssistDirection.down,
          null,
        ]) {
          final intent = direction == null
              ? TvAssistNavigationIntent.confirm
              : TvAssistNavigationIntent.direction(direction);
          expect(
            intent.dispatch(),
            isTrue,
            reason: '焦点 ${primaryFocus?.debugLabel} 未处理 $direction',
          );
          await tick();
        }
      }
      final session = tester
          .widget<PlayerPage>(find.byType(PlayerPage))
          .session;
      expect(session.startPositionMs, 32000);
      expect(session.episodeIndex, 1);
      expect(session.flag, '备用');
      platform.initialized();
      await tick();
      platform.playing(true);
      await tick();
      await tester.binding.handlePopRoute();
      await tick();
      expect(find.byType(kMisaTv ? TvDetailPage : DetailPage), findsOneWidget);
      expect(
        primaryFocus?.debugLabel,
        kMisaTv ? 'tv-detail-play' : 'immersive-detail-episode-1',
      );
      await tester.binding.handlePopRoute();
      await tick();
      expect(primaryFocus?.debugLabel, 'immersive-home-details');
      await tick();
      if (android) expect(surfaceDetached, isTrue);
      expect(platform.events.single.isClosed, isTrue);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(seconds: 20));
    },
    variant: const TargetPlatformVariant(<TargetPlatform>{
      TargetPlatform.windows,
      TargetPlatform.android,
    }),
  );

  testWidgets('TV 详情恢复历史线路与集数，主按钮自动聚焦且收藏可用', (tester) async {
    final support = Directory.systemTemp.createTempSync('kniephos-tv-ui-');
    const pathProvider = MethodChannel('plugins.flutter.io/path_provider');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(pathProvider, (_) async => support.path);
    addTearDown(() async {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(pathProvider, null);
      await support.delete(recursive: true);
    });

    final app = await _app();
    await tester.runAsync(() async {
      await app.importFromJson(
        jsonEncode({
          'sites': [_site.toJson()],
        }),
      );
      await app.recordHistory(
        detail: _detail,
        site: _site,
        flag: '备用',
        episodeName: '第 2 集',
        episodeIndex: 1,
        url: 'https://example.invalid/2-2',
        rawUrl: 'https://example.invalid/2-2',
        positionMs: 32000,
        durationMs: 120000,
      );
    });
    await _surface(tester, const Size(1920, 1080));
    await tester.pumpWidget(
      _wrap(
        app,
        const TvDetailPage(
          item: VodItem(
            id: 'vod-1',
            name: '焦点驱动的电影详情',
            sourceKey: 'tv-ui-test',
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(find.text('焦点驱动的电影详情'), findsWidgets);
    expect(find.text('播放线路'), findsOneWidget);
    expect(find.text('选集'), findsOneWidget);
    expect(find.text('第 2 集'), findsOneWidget);
    expect(find.text('继续播放'), findsOneWidget);
    expect(find.textContaining('00:32  / 02:00'), findsOneWidget);
    expect(
      tester
          .widget<LinearProgressIndicator>(
            find.byKey(const Key('tv-detail-progress')),
          )
          .value,
      closeTo(32 / 120, 0.001),
    );
    expect(FocusManager.instance.primaryFocus?.debugLabel, 'tv-detail-play');

    await tester.tap(find.text('收藏'));
    await tester.pumpAndSettle();
    expect(find.text('已收藏'), findsOneWidget);
    expect(app.isFavorite('tv-ui-test', 'vod-1'), isTrue);

    // 切到另一条线路时实际从 0 起播，界面也不应给出旧进度。
    await tester.tap(find.text('主线'));
    await tester.pumpAndSettle();
    expect(find.text('立即播放'), findsOneWidget);
    expect(find.byKey(const Key('tv-detail-progress')), findsNothing);

    // 电视横屏和手机窄屏都不能出现布局溢出。
    await _surface(tester, const Size(960, 540));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    await _surface(tester, const Size(390, 844));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);

    // 详情页背景现在走横图补图服务：测试环境拿不到网络，会留下超时定时器，
    // 把时间推过去让它们跑完，否则 teardown 会报「Timer is still pending」。
    for (var i = 0; i < 12; i++) {
      await tester.pump(const Duration(seconds: 1));
    }
  });
}
