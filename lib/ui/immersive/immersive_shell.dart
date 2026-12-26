import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';

import '../../app.dart';
import '../../core/app_variant.dart';
import '../../core/platform/window_service.dart';
import '../../models/vod.dart';
import 'immersive_features_page.dart';
import 'immersive_home_page.dart';
import 'immersive_library_page.dart';
import 'immersive_live_page.dart';
import 'immersive_metrics.dart';
import 'immersive_rail.dart';
import 'immersive_remote_scope.dart';
import 'immersive_search_page.dart';
import 'immersive_settings_page.dart';
import 'immersive_widgets.dart';
import 'immersive_tokens.dart';
import 'tv_vertical_focus.dart';

/// 沉浸观影模式的外壳：顶部细导航 + 全屏页面。
class ImmersiveShell extends StatefulWidget {
  const ImmersiveShell({super.key});

  @override
  State<ImmersiveShell> createState() => _ImmersiveShellState();
}

class _ImmersiveShellState extends State<ImmersiveShell> {
  int _index = 0;
  int _handledSearchSeq = 0;
  Timer? _clock;
  String _time = '';
  Timer? _backConfirmation;

  /// 导航显隐：顶部栏模式下是「滑出 / 滑入」，左侧栏模式下是「收起 / 展开」。
  /// 鼠标 / 焦点进入导航时出现，静止 4 秒后收起。
  Timer? _chromeTimer;
  bool _chromeVisible = true;
  bool _pointerOverChrome = false;
  static const _chromeIdle = Duration(seconds: 4);

  /// 鼠标离开导航后的收起延迟。
  ///
  /// 悬停是「看一眼就走」：离开后还按 4 秒空闲计时收起，侧边栏会一直压在内容区
  /// 上。留一点余量是为了手指划过图标栏边缘时不来回闪。
  static const _chromeLeave = Duration(milliseconds: 260);
  final FocusScopeNode _contentFocus = FocusScopeNode(
    debugLabel: 'immersive-content',
  );
  final FocusNode _chromeFocus = FocusNode(debugLabel: 'immersive-chrome');
  final FocusNode _homeEntry = FocusNode(debugLabel: 'immersive-home-play');
  final FocusNode _railExit = FocusNode(debugLabel: 'immersive-rail-exit');
  bool get _windows =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.windows;
  bool get _directionalRail => kMisaTv || _windows || _isAndroid;

  /// 已经访问过的 Tab：没打开过的页面不构建，
  /// 避免启动时同时拉首页、直播频道 + EPG、设置页整棵树。
  final Set<int> _builtTabs = {0};
  List<VodItem> _recommendations = const [];
  late final List<FocusNode> _tabNodes = List<FocusNode>.generate(
    _items.length,
    (i) => FocusNode(debugLabel: 'immersive-tab-$i'),
  );

  static const _items = <({IconData icon, String label})>[
    (icon: Icons.home_rounded, label: '首页'),
    (icon: Icons.search_rounded, label: '搜索'),
    (icon: Icons.live_tv_rounded, label: '直播'),
    // 历史与收藏合并成「追片」：两者是同一件事的两面（看过的 / 想看的）。
    (icon: Icons.video_library_rounded, label: '追片'),
    // 功能：一次设置、长期生效的开关（如内容过滤）。
    (icon: Icons.widgets_rounded, label: '功能'),
    (icon: Icons.settings_rounded, label: '设置'),
  ];

  /// 桌面 / 电视是全屏窗口；安卓手机额外强制横屏，退出时恢复。
  static bool get _isAndroid =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  bool _landscapeApplied = false;

  void _applyImmersiveOrientation() {
    if (!_isAndroid) return;
    _landscapeApplied = true;
    unawaited(
      SystemChrome.setPreferredOrientations(const <DeviceOrientation>[
        DeviceOrientation.landscapeLeft,
        DeviceOrientation.landscapeRight,
      ]),
    );
    unawaited(
      SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky),
    );
  }

  void _restoreOrientation() {
    if (!_landscapeApplied) return;
    _landscapeApplied = false;
    // TV 版**不解除**横屏锁定：那个包整个 UI 只有横屏形态，解除后设备默认
    // 竖屏会漏进来（调试机 / 手机跑 TV 包都能复现），表现为退出播放器后整页
    // 竖过来。它也没有「退出沉浸」的入口，不需要还原给系统。
    if (!kMisaTv) {
      unawaited(
        SystemChrome.setPreferredOrientations(const <DeviceOrientation>[]),
      );
    }
    unawaited(SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge));
  }

  @override
  void initState() {
    super.initState();
    immersiveBackRequests.addListener(_onBackRequest);
    // 沉浸观影 = 独占全屏；退出该模式时还原原来的窗口大小与位置。
    unawaited(enterImmersiveFullscreen());
    // 安卓手机：沉浸观影必须横屏，否则大屏布局在竖屏里会被挤变形。
    _applyImmersiveOrientation();
    // 沉浸模式的初始焦点放在当前 Tab 上：可见、可立刻用方向键进入内容。
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _tabNodes[0].requestFocus();
    });
    _showChrome();
    HardwareKeyboard.instance.addHandler(_onAnyKey);
    if (_windows) {
      FocusManager.instance.addEarlyKeyEventHandler(_recoverNavigation);
    }
    _tick();
    _clock = Timer.periodic(const Duration(seconds: 1), (_) => _tick());
  }

  @override
  void dispose() {
    immersiveBackRequests.removeListener(_onBackRequest);
    HardwareKeyboard.instance.removeHandler(_onAnyKey);
    if (_windows) {
      FocusManager.instance.removeEarlyKeyEventHandler(_recoverNavigation);
    }
    _chromeTimer?.cancel();
    _backConfirmation?.cancel();
    _contentFocus.dispose();
    _chromeFocus.dispose();
    _railExit.dispose();
    _homeEntry.dispose();
    for (final node in _tabNodes) {
      node.dispose();
    }
    _clock?.cancel();
    _restoreOrientation();
    unawaited(exitImmersiveFullscreen());
    super.dispose();
  }

  /// 退出沉浸观影：先还原窗口，再切换布局，避免 Windows 残留全屏。
  Future<void> _exitImmersive() async {
    await exitImmersiveFullscreen();
    if (!mounted) return;
    final app = AppScope.of(context);
    await app.setPlayerSettings(
      app.playerSettings.copyWith(immersiveMode: false),
    );
  }

  /// 返回键在根页面：有二级页面时已经由全局 Navigator pop，
  /// 这里负责从其它 Tab 退回首页；TV 根页面不伪装成可退出的桌面模式。
  void _onBackRequest() {
    if (!mounted) return;
    if (_index != 0) {
      _backConfirmation?.cancel();
      setState(() => _index = 0);
      _tabNodes[0].requestFocus();
      _showChrome();
      return;
    }
    if (_backConfirmation?.isActive ?? false) {
      _backConfirmation?.cancel();
      unawaited(kMisaTv ? SystemNavigator.pop() : _exitImmersive());
      return;
    }
    _backConfirmation = Timer(const Duration(seconds: 2), () {
      _backConfirmation = null;
    });
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        const SnackBar(
          content: Text(kMisaTv ? '再按一次返回键退出应用' : '再按一次返回键退出沉浸观影'),
          duration: Duration(seconds: 2),
        ),
      );
  }

  void _tick() {
    final now = DateTime.now();
    final text =
        '${now.hour.toString().padLeft(2, '0')}:'
        '${now.minute.toString().padLeft(2, '0')}';
    if (text != _time && mounted) setState(() => _time = text);
  }

  /// 导航出现（顶栏滑入 / 左栏展开）并重新开始倒计时。
  void _showChrome() {
    if (!mounted) return;
    if (!_chromeVisible) setState(() => _chromeVisible = true);
    _chromeTimer?.cancel();
    _chromeTimer = null;
    // TV 没有鼠标，导航必须常驻；自动隐藏只属于桌面沉浸模式。
    if (kMisaTv) return;
    _chromeTimer = Timer(_chromeIdle, () => _hideChrome());
  }

  KeyEventResult _recoverNavigation(KeyEvent event) {
    final focused = primaryFocus;
    if (mounted &&
        event is KeyDownEvent &&
        (focused == null || focused is FocusScopeNode) &&
        (ModalRoute.of(context)?.isCurrent ?? false) &&
        const [
          LogicalKeyboardKey.arrowUp,
          LogicalKeyboardKey.arrowDown,
          LogicalKeyboardKey.arrowLeft,
          LogicalKeyboardKey.arrowRight,
        ].contains(event.logicalKey)) {
      _tabNodes[_index].requestFocus();
      _showChrome();
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  bool _onAnyKey(KeyEvent event) {
    // 播放器 / 详情页压在上面时不打扰底层页面。
    if (event is KeyDownEvent &&
        mounted &&
        (ModalRoute.of(context)?.isCurrent ?? true)) {
      // 左侧栏由焦点 / 悬停驱动展开，按键不该把内容区左侧的导航拉出来；
      // 顶部栏仍靠任意按键唤出。
      if (!ImmersiveMetrics.of(context).useRail) {
        _showChrome();
      } else if (!_chromeVisible && _chromeFocus.hasFocus) {
        // 侧边栏被「鼠标移开」收起来了：焦点还在导航里时按任意键要重新展开，
        // 否则键盘用户会停在一条只剩图标的窄栏上。
        _showChrome();
      }
    }
    return false;
  }

  /// 鼠标离开导航：短延迟后**强制**收起。
  ///
  /// 强制是因为焦点常常还停在某个 Tab 上（启动时的初始焦点、或刚点过导航项），
  /// 而 [_hideChrome] 默认会因为焦点在导航里而重新唤出 —— 那正是「鼠标移开后
  /// 侧边栏还一直挂着」的原因。收起后图标栏仍然可见，按任意键会重新展开。
  void _hideChromeSoon() {
    if (kMisaTv) return;
    _chromeTimer?.cancel();
    _chromeTimer = Timer(_chromeLeave, () => _hideChrome(force: true));
  }

  void _hideChrome({bool force = false}) {
    _chromeTimer?.cancel();
    _chromeTimer = null;
    if (!mounted || !_chromeVisible) return;
    // 鼠标停在导航上、或焦点还在导航里时不要收起来，避免刚要点就消失。
    // 左键主动收起（force）时不受此限制。
    if (!force && (_pointerOverChrome || _chromeFocus.hasFocus)) {
      _showChrome();
      return;
    }
    setState(() => _chromeVisible = false);
  }

  void _returnToRail() {
    _backConfirmation?.cancel();
    _tabNodes[_index].requestFocus();
    _showChrome();
  }

  // 侧栏与内容叠放，几何遍历会把上下键送到另一侧的卡片。
  KeyEventResult _railKey(FocusNode node, KeyEvent event) {
    if (event is KeyUpEvent) return KeyEventResult.ignored;
    final key = event.logicalKey;
    if (key == LogicalKeyboardKey.arrowRight &&
        _index == 0 &&
        _tabNodes.first.hasPrimaryFocus &&
        _homeEntry.context != null &&
        _homeEntry.canRequestFocus) {
      _homeEntry.requestFocus();
      unawaited(
        Scrollable.ensureVisible(
          _homeEntry.context!,
          alignmentPolicy: ScrollPositionAlignmentPolicy.keepVisibleAtStart,
          duration: const Duration(milliseconds: 160),
        ),
      );
      return KeyEventResult.handled;
    }
    if (key != LogicalKeyboardKey.arrowUp &&
        key != LogicalKeyboardKey.arrowDown) {
      return KeyEventResult.ignored;
    }
    final nodes = kMisaTv ? _tabNodes : [..._tabNodes, _railExit];
    final current = nodes.indexWhere((n) => n.hasPrimaryFocus);
    if (current < 0) return KeyEventResult.ignored;
    final next = current + (key == LogicalKeyboardKey.arrowDown ? 1 : -1);
    if (next >= 0 && next < nodes.length) nodes[next].requestFocus();
    _showChrome();
    return KeyEventResult.handled;
  }

  // 先在内容区向左移动。只有到达左边界才回到当前栏目。
  KeyEventResult _contentKey(FocusNode node, KeyEvent event) {
    if (kMisaTv &&
        event is! KeyUpEvent &&
        (event.logicalKey == LogicalKeyboardKey.arrowUp ||
            event.logicalKey == LogicalKeyboardKey.arrowDown)) {
      moveTvRow(node, down: event.logicalKey == LogicalKeyboardKey.arrowDown);
      return KeyEventResult.handled;
    }
    if (event is KeyUpEvent ||
        event.logicalKey != LogicalKeyboardKey.arrowLeft) {
      return KeyEventResult.ignored;
    }
    if (kMisaTv &&
        moveTvPosterColumn(node, event.logicalKey, onLeftEdge: _returnToRail)) {
      return KeyEventResult.handled;
    }
    final focus = FocusManager.instance.primaryFocus;
    if (focus == null ||
        focus.context?.findAncestorWidgetOfExactType<EditableText>() != null) {
      return KeyEventResult.ignored;
    }
    if (!focus.focusInDirection(TraversalDirection.left)) {
      _returnToRail();
    }
    return KeyEventResult.handled;
  }

  void _select(int index) {
    if (index == _index) return;
    setState(() {
      _backConfirmation?.cancel();
      _builtTabs.add(index);
      _index = index;
    });
    _tabNodes[index].requestFocus();
    _showChrome();
    // 收藏更新检查已下移到 ImmersiveLibraryPage.initState。
  }

  Widget _pageAt(BuildContext context, int index) {
    if (!_builtTabs.contains(index)) return const SizedBox.shrink();
    return switch (index) {
      0 => ImmersiveHomePage(
        onRecommendations: kMisaTv ? (items) => _recommendations = items : null,
        railExpanded: _directionalRail && _chromeVisible,
        playFocus: _homeEntry,
        railFocus: _directionalRail && ImmersiveMetrics.of(context).useRail
            ? _tabNodes.first
            : null,
      ),
      1 =>
        kMisaTv
            ? ImmersiveSearchPage(
                key: ValueKey(AppScope.of(context).activeMemberKey),
                recommendations: () => _recommendations,
              )
            : const ImmersiveSearchPage(),
      2 => const ImmersiveLivePage(),
      3 => const ImmersiveLibraryPage(),
      4 => const ImmersiveFeaturesPage(),
      _ => const ImmersiveSettingsPage(),
    };
  }

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    if (app.pendingSearchSeq != _handledSearchSeq) {
      _handledSearchSeq = app.pendingSearchSeq;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        // 沉浸详情页压在上面时，搜索结果虽然已经在后台返回，
        // 但用户仍停在详情页；先回到根路由再切到搜索 Tab。
        appNavigatorKey.currentState?.popUntil((route) => route.isFirst);
        _select(1);
      });
    }

    final metrics = ImmersiveMetrics.of(context);

    final pages = Padding(
      // 左侧导航栏模式下，内容区整体右移一个收起态导航宽度；
      // 顶部栏模式下为 0，页面保持原样。
      padding: EdgeInsets.only(left: metrics.contentLeft),
      child: IndexedStack(
        index: _index,
        children: [
          for (var i = 0; i < _items.length; i++)
            // 非当前 Tab 的页面仍然在 IndexedStack 里保活，
            // 必须排除焦点，否则方向键会走进看不见的页面。
            ExcludeFocus(excluding: _index != i, child: _pageAt(context, i)),
        ],
      ),
    );

    final chrome = metrics.useRail
        ? Positioned(
            left: 0,
            top: 0,
            bottom: 0,
            child: Focus(
              // 焦点进入导航栏就展开，离开后收起成图标栏。
              focusNode: _chromeFocus,
              onKeyEvent: _directionalRail ? _railKey : null,
              skipTraversal: true,
              onFocusChange: (focused) {
                if (focused) {
                  _showChrome();
                } else {
                  _hideChrome(force: kMisaTv);
                }
              },
              child: MouseRegion(
                onEnter: (_) {
                  _pointerOverChrome = true;
                  _showChrome();
                },
                onExit: (_) {
                  _pointerOverChrome = false;
                  _hideChromeSoon();
                },
                child: ImmersiveRail(
                  exitFocusNode: _railExit,
                  items: _items,
                  index: _index,
                  time: _time,
                  metrics: metrics,
                  tvMode: kMisaTv,
                  tabNodes: _tabNodes,
                  expanded: _chromeVisible,
                  onSelect: _select,
                  onExpandedChanged: (value) {
                    if (value) {
                      _showChrome();
                    } else {
                      _hideChrome(force: true);
                    }
                  },
                  onExit: () => unawaited(_exitImmersive()),
                ),
              ),
            ),
          )
        : Positioned(
            left: 0,
            right: 0,
            top: 0,
            child: IgnorePointer(
              ignoring: !_chromeVisible,
              child: AnimatedSlide(
                offset: _chromeVisible ? Offset.zero : const Offset(0, -1),
                duration: const Duration(milliseconds: 220),
                curve: Curves.easeOutCubic,
                child: AnimatedOpacity(
                  opacity: _chromeVisible ? 1 : 0,
                  duration: const Duration(milliseconds: 180),
                  child: Focus(
                    // 顶栏或任意 Tab 获得焦点时重新显示，避免焦点落在
                    // 已经滑出屏幕的按钮上。
                    focusNode: _chromeFocus,
                    skipTraversal: true,
                    onFocusChange: (focused) {
                      if (focused) _showChrome();
                    },
                    child: MouseRegion(
                      onEnter: (_) {
                        _pointerOverChrome = true;
                        _showChrome();
                      },
                      onExit: (_) {
                        _pointerOverChrome = false;
                        _showChrome();
                      },
                      child: _TopBar(
                        items: _items,
                        index: _index,
                        time: _time,
                        metrics: metrics,
                        tvMode: kMisaTv,
                        tabNodes: _tabNodes,
                        onSelect: _select,
                        onExit: () => unawaited(_exitImmersive()),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          );

    final shell = MediaQuery(
      // 大屏字号：只放大沉浸模式的文字，播放器与标准界面不受影响。
      data: MediaQuery.of(context).copyWith(
        textScaler: TextScaler.linear(app.playerSettings.immersiveFontScale),
      ),
      child: Theme(
        data: immersiveTheme(context),
        child: PopScope(
          // 沉浸模式是根页面：系统返回（Android TV / 遥控器）先回首页 Tab，
          // 首页二次返回时由 _onBackRequest 区分 TV 和普通版。
          canPop: false,
          onPopInvokedWithResult: (didPop, _) {
            if (didPop) return;
            _onBackRequest();
          },
          child: Scaffold(
            backgroundColor: ImmersiveTokens.canvas,
            body: Listener(
              // 鼠标一动就唤出顶部栏；左侧栏由悬停 / 焦点驱动展开，
              // 不能随鼠标移动把内容区左侧的导航拉出来。
              onPointerDown: (_) {
                if (!metrics.useRail) _showChrome();
              },
              onPointerMove: (_) {
                if (!metrics.useRail) _showChrome();
              },
              onPointerHover: (_) {
                if (!metrics.useRail) _showChrome();
              },
              child: Stack(
                children: [
                  Positioned.fill(
                    child: _directionalRail && metrics.useRail
                        ? FocusScope(
                            node: _contentFocus,
                            skipTraversal: true,
                            onKeyEvent: _contentKey,
                            // 只平移绘制层，不让展开栏遮住片名与首张海报，
                            // 也不在动画每一帧重排所有保活网格。
                            child: AnimatedSlide(
                              offset: Offset(
                                _chromeVisible
                                    ? (metrics.railExpandedWidth -
                                              metrics.railCollapsedWidth) /
                                          metrics.size.width
                                    : 0,
                                0,
                              ),
                              duration: const Duration(milliseconds: 220),
                              curve: Curves.easeOutCubic,
                              child: pages,
                            ),
                          )
                        : pages,
                  ),
                  chrome,
                ],
              ),
            ),
          ),
        ),
      ),
    );
    return ImmersiveRemoteScope(
      onBack: () {
        if (_chromeFocus.hasFocus) return false;
        _returnToRail();
        return true;
      },
      child: shell,
    );
  }
}

class _TopBar extends StatelessWidget {
  const _TopBar({
    required this.items,
    required this.index,
    required this.time,
    required this.metrics,
    required this.tabNodes,
    required this.onSelect,
    required this.onExit,
    this.tvMode = false,
  });

  final List<({IconData icon, String label})> items;
  final int index;
  final String time;
  final ImmersiveMetrics metrics;
  final List<FocusNode> tabNodes;
  final ValueChanged<int> onSelect;
  final VoidCallback onExit;
  final bool tvMode;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    // 手机（竖屏或横屏）都用紧凑顶栏：6 个 Tab + 退出键在小屏上放不下品牌行。
    final compact = metrics.chromeCompact;
    return IgnorePointer(
      ignoring: false,
      child: Container(
        height: metrics.topBarHeight,
        padding: EdgeInsets.only(
          left: metrics.chromeGutter,
          right: metrics.chromeGutter,
          top: metrics.topPadding,
        ),
        decoration: BoxDecoration(
          color: tvMode ? const Color(0xE6080C09) : Colors.transparent,
          border: Border(
            bottom: BorderSide(
              color: tvMode
                  ? Colors.white.withValues(alpha: 0.07)
                  : Colors.transparent,
            ),
          ),
          gradient: tvMode
              ? null
              : const LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [Color(0xF2050705), Color(0x00050705)],
                ),
        ),
        child: Row(
          children: [
            if (!compact) ...[
              Container(
                width: 38,
                height: 38,
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    colors: [
                      theme.colorScheme.primary,
                      theme.colorScheme.primary.withValues(alpha: 0.58),
                    ],
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                  ),
                  borderRadius: BorderRadius.circular(11),
                  boxShadow: [
                    BoxShadow(
                      color: theme.colorScheme.primary.withValues(alpha: 0.24),
                      blurRadius: 16,
                    ),
                  ],
                ),
                child: Icon(
                  Icons.play_arrow_rounded,
                  color: theme.colorScheme.onPrimary,
                  size: 25,
                ),
              ),
              const SizedBox(width: 11),
              Text(
                'MisaTV',
                style: theme.textTheme.titleLarge?.copyWith(
                  fontWeight: FontWeight.w900,
                  letterSpacing: -0.6,
                ),
              ),
              const SizedBox(width: 10),
              DecoratedBox(
                decoration: BoxDecoration(
                  color: theme.colorScheme.primary.withValues(alpha: 0.16),
                  borderRadius: BorderRadius.circular(6),
                  border: Border.all(
                    color: theme.colorScheme.primary.withValues(alpha: 0.24),
                  ),
                ),
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 3,
                  ),
                  child: Text(
                    tvMode ? 'TV' : '沉浸观影',
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: theme.colorScheme.primary,
                      fontWeight: FontWeight.w800,
                      letterSpacing: 1,
                    ),
                  ),
                ),
              ),
              SizedBox(width: tvMode ? 34 : 46),
            ],
            for (var i = 0; i < items.length; i++)
              Expanded(
                child: _NavTab(
                  item: items[i],
                  selected: i == index,
                  compact: compact,
                  tvMode: tvMode,
                  focusNode: tabNodes[i],
                  onTap: () => onSelect(i),
                ),
              ),
            if (!compact) const Spacer(),
            if (!compact)
              Text(
                time,
                style: theme.textTheme.titleMedium?.copyWith(
                  color: Colors.white.withValues(alpha: 0.56),
                  fontWeight: FontWeight.w600,
                  letterSpacing: 1.4,
                ),
              ),
            SizedBox(width: compact ? 4 : 18),
            if (!tvMode)
              IconButton(
                tooltip: '退出沉浸观影',
                onPressed: onExit,
                style: IconButton.styleFrom(
                  backgroundColor: Colors.white.withValues(alpha: 0.08),
                  minimumSize: const Size(40, 40),
                ),
                icon: Icon(
                  Icons.fullscreen_exit_rounded,
                  color: Colors.white.withValues(alpha: 0.86),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _NavTab extends StatelessWidget {
  const _NavTab({
    required this.item,
    required this.selected,
    required this.onTap,
    this.compact = false,
    this.tvMode = false,
    this.focusNode,
  });

  final ({IconData icon, String label}) item;
  final bool selected;
  final VoidCallback onTap;
  final bool compact;
  final bool tvMode;
  final FocusNode? focusNode;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return ImmersiveFocusable(
      focusNode: focusNode,
      onTap: onTap,
      builder: (context, active) {
        final color = selected
            ? theme.colorScheme.primary
            : Colors.white.withValues(alpha: active ? 0.96 : 0.58);
        return AnimatedScale(
          scale: active ? 1.055 : 1,
          duration: const Duration(milliseconds: 160),
          curve: Curves.easeOutCubic,
          child: Container(
            margin: EdgeInsets.symmetric(horizontal: compact ? 1 : 4),
            padding: compact
                ? EdgeInsets.symmetric(horizontal: 2, vertical: tvMode ? 4 : 7)
                : EdgeInsets.symmetric(
                    horizontal: tvMode ? 18 : 14,
                    vertical: tvMode ? 11 : 8,
                  ),
            decoration: BoxDecoration(
              color: selected
                  ? theme.colorScheme.primary.withValues(alpha: 0.16)
                  : (active ? Colors.white.withValues(alpha: 0.10) : null),
              borderRadius: BorderRadius.circular(tvMode ? 10 : 8),
              border: Border.all(
                color: active
                    ? theme.colorScheme.primary.withValues(alpha: 0.72)
                    : Colors.transparent,
                width: active ? 1.5 : 1,
              ),
            ),
            child: compact
                ? Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(item.icon, size: tvMode ? 23 : 19, color: color),
                      const SizedBox(height: 3),
                      Text(
                        item.label,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.labelSmall?.copyWith(
                          fontSize: tvMode ? 11.5 : 10,
                          color: color,
                          fontWeight: selected
                              ? FontWeight.w800
                              : FontWeight.w600,
                        ),
                      ),
                    ],
                  )
                : Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(item.icon, size: tvMode ? 22 : 17, color: color),
                      SizedBox(width: tvMode ? 9 : 7),
                      Text(
                        item.label,
                        style:
                            (tvMode
                                    ? theme.textTheme.titleSmall?.copyWith(
                                        fontSize: 14.5,
                                      )
                                    : theme.textTheme.titleSmall)
                                ?.copyWith(
                                  color: color,
                                  fontWeight: selected
                                      ? FontWeight.w800
                                      : FontWeight.w600,
                                ),
                      ),
                    ],
                  ),
          ),
        );
      },
    );
  }
}
