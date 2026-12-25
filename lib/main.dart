import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import 'app.dart';
import 'ui/detail_full.dart';
import 'ui/flow_receiver.dart';
import 'core/logging/app_log.dart';
import 'core/net/app_http.dart';
import 'core/net/proxy_runtime.dart';
import 'core/platform/player_engine.dart';
import 'core/platform/player_window.dart';
import 'core/platform/portable_app_data.dart';
import 'core/platform/window_service.dart';
import 'player_window.dart';
import 'models/site_config.dart';
import 'models/viewer_identity.dart';
import 'models/vod.dart';
import 'services/boss_key/boss_key_service.dart';
import 'services/cms_source.dart';
import 'services/download/download_adapters.dart';
import 'services/fonts/hero_fonts.dart';
import 'services/follow_reminders/follow_notification_click_router.dart';
import 'services/follow_reminders/follow_reminder_scheduler.dart';
import 'services/jar_spider_service.dart';
import 'services/js_spider_service.dart';
import 'services/js_spider/node_cat_vod.dart';
import 'services/live/tvbus.dart';
import 'services/live_service.dart';
import 'services/local_store.dart';
import 'services/media/media_server_sync_service.dart';
import 'services/player/external_playlist.dart';
import 'services/player/player_window_session.dart';
import 'services/playback/offline_playback_hooks.dart';
import 'services/py_spider_service.dart';
import 'services/relay/local_relay.dart';
import 'services/relay/proxy_rules.dart';
import 'services/search_service.dart';
import 'services/source_service.dart';
import 'services/support_dir_migration.dart';
import 'services/tv_assist_host/tv_assist_session_host.dart';
import 'services/torrent/torrent_play.dart';
import 'state/app_state.dart';
import 'services/subtitle/subtitle_package_store.dart';
import 'ui/widgets/drive_web_login_dialog.dart';

void main(List<String> args) {
  runZonedGuarded(() => _bootstrap(args), (error, stack) {
    AppLog.e('zone', '未捕获异常', error, stack);
  });
}

/// TV 精简版的启动入口，由 `main_tv.dart` 调用。
///
/// [rootBuilder] 决定根界面：TV 版传 `TvShell`，且 `main_tv.dart`
/// **不 import app_shell.dart**，于是常规 UI 页面不会进编译产物。
void runKniephosTv(
  List<String> args,
  Widget Function() rootBuilder, {
  void Function()? installDetailOpener,
}) {
  runZonedGuarded(
    () => _bootstrap(
      args,
      rootBuilder: rootBuilder,
      installDetailOpener: installDetailOpener,
    ),
    (error, stack) {
      AppLog.e('zone', '未捕获异常', error, stack);
    },
  );
}

Future<void> _bootstrap(
  List<String> args, {
  Widget Function()? rootBuilder,
  void Function()? installDetailOpener,
}) async {
  WidgetsFlutterBinding.ensureInitialized();
  // 必须在任何 HttpClient 创建之前安装：之后 Dart / package:http 的网络请求
  // 都会按当前代理配置自动走本机 HTTP 代理桥（未启用时返回 DIRECT）。
  ProxyRuntime.installHttpOverrides();

  // desktop_multi_window 的子窗口会带着 `multi_window <id> <argument>` 参数
  // 重跑同一入口；参数里是带 `misa-player:` 前缀的载荷路径，两条入口都要先解前缀，
  // 否则子窗口会读一个不存在的文件、直接落到「播放会话已失效」。
  if (!kIsWeb) {
    // Linux 独立播放器是单独进程，通过 --misa-player-window <payload> 启动，
    // 彻底避开同进程多 Flutter 引擎的 GL/Impeller 冲突。
    final flagIndex = args.indexOf('--misa-player-window');
    if (flagIndex >= 0 && args.length > flagIndex + 1) {
      await runStandalonePlayerWindow(args[flagIndex + 1]);
      return;
    }
    final rawArgument = args.length >= 3 && args.first == 'multi_window'
        ? args[2]
        : await standalonePlayerWindowArgument();
    final playerPayload = standalonePlayerPayloadPath(rawArgument);
    if (playerPayload != null) {
      await runStandalonePlayerWindow(playerPayload);
      return;
    }
  }
  // 图片缓存默认 100MB / 1000 张，对桌面浏览来说过大；海报按卡片尺寸解码，
  // 48MB 足够覆盖几屏，避免长时间浏览后常驻内存不断攀升。
  final imageCache = PaintingBinding.instance.imageCache;
  imageCache.maximumSizeBytes = 48 << 20;
  imageCache.maximumSize = 220;

  // 关窗清理在下面补齐（服务初始化后接入）。
  Future<void> Function()? appShutdown;
  registerAppShutdown(() async {
    AppLog.i('app', '开始退出清理');
    try {
      await appShutdown?.call();
    } finally {
      // 无论清理是否超时都要落盘，否则日志里看不到最后一步。
      await AppLog.flush().timeout(
        const Duration(seconds: 2),
        onTimeout: () {},
      );
      AppLog.i('app', '退出清理完成');
      await AppLog.flush().timeout(
        const Duration(seconds: 1),
        onTimeout: () {},
      );
    }
  });

  // 数据与运行时默认放在软件安装目录（<exe>/userdata），实现便携/绿色版；
  // 安装目录不可写（Program Files 等）时回落到系统默认目录。
  // 改名 MisaTV 会改变 Windows 的默认应用数据目录（版本信息里的产品名），
  // 所以要在读取偏好与应用数据之前先把旧目录整体搬过来，否则订阅/登录态/运行时全丢。
  String? supportPath;
  if (!kIsWeb) {
    supportPath = await enablePortableAppData();
    supportPath ??= (await getApplicationSupportDirectory()).path;
    await migrateLegacySupportDir(supportPath);
    // 字幕包缓存落盘目录：解过的 RAR/ZIP 记下来，重启后同一个字幕包
    // 不用重新下载（一次 100KB~1MB，来回重下很浪费）。
    configurePackageStore(supportPath);
  }
  await AppLog.init(supportDir: supportPath);
  FlutterError.onError = (details) {
    FlutterError.presentError(details);
    AppLog.e('flutter', '未捕获的 Flutter 异常', details.exception, details.stack);
  };
  WidgetsBinding.instance.platformDispatcher.onError = (error, stack) {
    AppLog.e('platform', '平台层异常', error, stack);
    return true;
  };
  AppLog.i('app', '日志目录: ${AppLog.directory}');
  // 构建标记：排查「改了没生效」时，用它确认 APK 到底是不是含最新改动的这一版。
  AppLog.i('app', '构建标记: aowu-bridge-2026-12-10g');
  AppLog.i('app', '构建特性: 网盘免登录直链 + 安卓SurfaceView + Windows全屏瞬切');

  // 沉浸 Hero 的可选字体包：后台恢复已安装字体，不阻塞首屏。
  unawaited(HeroFontService.instance.init());

  final store = await LocalStore.create();
  setupPlayerEngine(store.loadPlayerSettings().windowsRender);
  // 窗口尺寸记忆存在便携目录的偏好里，必须等 LocalStore 就绪后再建窗口。
  await setupDesktopWindow(size: store.loadWindowSize());
  final http = AppHttp();
  final cms = CmsSource(http);
  final driveTokens = <String, String>{};
  final driveSeed = <String, String>{};
  final sourceService = SourceService(
    cms,
    JsSpiderService(driveTokens: () => driveTokens, localSeed: () => driveSeed),
    PySpiderService(driveTokens: () => driveTokens),
    createJarSpiderService(
      driveTokens: () => driveTokens,
      driveSeed: () => driveSeed,
      http: http,
    ),
  );
  final state = AppState(
    store: store,
    http: http,
    sourceService: sourceService,
    searchService: SearchService(sourceService),
    liveService: LiveService(http, sourceService),
    driveTokens: driveTokens,
  );
  // 播放失败时由 AppState 按需刷新网盘会话（夸克 `/member` 补发新 `__puus`）。
  sourceService.jar.refreshDriveSession = state.refreshDriveSession;
  // 网盘「免登录直链」开关（功能页）：开启后未绑账号时走游客取链。
  sourceService.jar.guestDriveEnabled = () =>
      state.playerSettings.driveGuestLinks;
  await state.init();
  // 媒体服务器同步默认关闭；无痕期间一律拒绝上报（C 的同步服务读取此探针）。
  MediaServerSyncService.incognitoProbe = () => state.playerSettings.incognito;
  // 上次退出/崩溃前子窗口的个人写入可能仍留在队列：启动时先合并落盘。
  unawaited(state.syncChildViewerEvents());
  // MISA-05-01 A4：把 B 的离线下载播放/来源刷新接到 A 的统一播放入口。
  installOfflineDownloadHooks();
  bindOfflineDownloadApp(state);
  state.videoDownloads.sourceRefresh = OfflineDownloadHooks.sourceRefresh;
  // MISA-06-02 B2：启动时只加载完播延迟清理登记（不删除），再按当前成员
  // 显式复核一次；无法确认占用/归属的文件保持原样。
  unawaited(() async {
    try {
      await state.videoDownloads.ensureWatchedCleanupsLoaded();
      await state.videoDownloads.resumePendingWatchedCleanupsOnRestart(
        memberId: state.activeViewerId.value,
        isChild: state.activeViewerMember?.kind == ViewerKind.child,
        actingMemberId: state.activeViewerId.value,
      );
    } catch (error) {
      AppLog.w('download', '完播延迟清理恢复失败（不影响启动）：$error');
    }
  }());
  // 沉浸界面点海报时跳哪个详情页：全功能版用完整的 DetailPage，
  // TV 版让入口传入 installTvDetailOpener（见 ui/detail_tv.dart）。
  //
  // 注意这里**不能**无条件调用 installFullDetailOpener：那会让 detail_full.dart
  // 进 TV 构建的依赖闭包，把 4152 行的常规详情页又拖回来。
  (installDetailOpener ?? installFullDetailOpener)();
  // 设备流转接收端：别的设备推过来时用它打开播放器。
  // 没有 context，靠全局 navigatorKey；未初始化时回调里会拒收并给出提示。
  //
  // 流转是一次性的（像投屏）：不在这里常驻开启 UDP 发现，也不持久化开关。
  // 发现只在用户点「流转」时临时启动、用完收起。
  FlowReceiver.install(state, navigatorKey: appNavigatorKey);
  // 追剧提醒的系统通知点击：载荷复核作用域/家庭权限后走追剧中心精确打开。
  FollowNotificationClickRouter.install(state);
  // 应用运行中即使用户没打开追剧页，也按订阅检查更新并投递提醒。
  FollowReminderScheduler.install(state);
  // 常驻「被动就绪」：只在本机监听 HTTP 端点并应答别人的流转探测，
  // **不广播**。这样即使本机从没点过流转，别的设备也能在列表里找到它；
  // 反过来，本机点流转前不会有任何外发流量。
  //
  // 开关持久化在 `kniephos.flowReceiveEnabled`（默认关闭，用户在功能页
  // 显式开启后长期生效）；关闭状态下不占用 9979/9981。
  //
  // 失败（端口被占用等）只记日志：流转不可用不该影响正常启动。
  if (state.flowReceiveWanted) {
    unawaited(
      state.startLanSyncServer().catchError((Object e) {
        AppLog.w('lan', '局域网接收端点启动失败（不影响启动）：$e');
        return 0;
      }),
    );
  }
  // 老板键 / 托盘：桌面端初始化；热键被占用等情况只记日志，不影响启动。
  //
  // 注意：托盘图标**不能**在这里同步创建。Windows 上原生托盘需要窗口与消息
  // 循环已经存在，而 runApp 在下面几十行之后才调用；更早创建会让
  // `native_tray_icon_set_visible` 在引擎就绪前触碰 win32 shell，表现为
  // 「日志停在『托盘菜单已创建』然后进程直接消失」（1.0.0 的崩溃现场）。
  // 因此推迟到首帧之后，见下方 addPostFrameCallback。
  final bossKey = kIsWeb ? null : BossKeyService.instance;
  driveSeed.addAll(state.driveLocalSeed);
  state.addListener(
    () => driveSeed
      ..clear()
      ..addAll(state.driveLocalSeed),
  );

  if (!kIsWeb) {
    final support =
        supportPath ?? (await getApplicationSupportDirectory()).path;
    final torrentPlay = TorrentPlay(
      supportDir: support,
      downloadDir: state.playerSettings.magnetDownloadDir,
      customPlayers: () => state.customExternalPlayers,
      xunleiCloud: state.xunleiCloudService,
      logger: (message) => AppLog.i('bt', message),
    );
    state.torrentPlay = torrentPlay;
    // 下载管理器与磁力播放共用同一个 aria2 进程。
    state.downloadManager.attach(() => torrentPlay.engine);
    // 第三方播放器的选集列表：M3U 里的每一项都回指本机中继，切集时按需解析。
    final externalPlaylist = ExternalPlaylistService(
      sourceService: sourceService,
      parseService: state.parseService,
      config: () => state.config,
      jarReady: () => state.jarReady,
      preparePlay: state.preparePlay,
      unwrapPlayPage: state.unwrapPlayPage,
      warmUp: sourceService.jar.warmUpLocalPlayUrl,
      holdExternal: sourceService.jar.holdPlaybackForExternal,
      supportDir: support,
      relayBaseUrl: () => LocalRelay.instance.baseUrl,
    );
    state.externalPlaylist = externalPlaylist;
    await LocalRelay.instance.start(
      fileRoot: support,
      driveTokens: () => state.driveTokens,
      rules: () => state.config?.rules ?? const [],
      purifyEnabled: () => state.playerSettings.m3u8Purify,
      davAuth: (id) => state.davService.authHeader(id),
      btSource: () => state.torrentPlay,
      jvmProxyPort: () => sourceService.jar.activeHostProxyPort,
      // 猫源 Node 进程端口：按 id 取（进程没起来时顺手拉起，不联网）。
      catVodPort: (id) => NodeCatVodService.shared.ensurePort(id),
      // 边播边缓存：目录固定放在应用数据下，开关与容量上限跟着设置实时走。
      cacheDir: () => p.join(support, 'cache', 'stream'),
      cacheEnabled: () => state.playerSettings.streamCache,
      cacheLimitMb: () => state.playerSettings.streamCacheMb,
      guestDriveEnabled: () => state.playerSettings.driveGuestLinks,
      externalEpisodeResolver: externalPlaylist.resolveEpisode,
    );
    // 下载页 / 设置页 / 中继共用同一个边播边缓存实例：保留集合、占用与
    // 配额淘汰必须看到同一份缓存表。
    OfflineDownloadHooks.cacheAccessor = () => LocalRelay.instance.streamCache;
    // 完整视频缓存条目记到当前档案名下，切换成员后不串档展示/保留。
    LocalRelay.instance.cacheOwnerProvider = () => state.activeViewerId.value;
    // 蜘蛛调试口默认关闭：只有 `--dart-define=MISA_SPIDER_DEBUG=true` 的构建
    // 才会注册（这个路由能执行任意蜘蛛脚本，不能默认敞开）。
    const spiderDebugEnabled = bool.fromEnvironment('MISA_SPIDER_DEBUG');
    if (spiderDebugEnabled) {
      state.spiderDebug.enabled = true;
      LocalRelay.instance.debugService = state.spiderDebug;
      LocalRelay.instance.spiderDebugRunner = state.spiderDebugRunner;
      AppLog.i(
        'debug',
        '蜘蛛调试已开启：http://127.0.0.1:${LocalRelay.instance.port}/debug/spider',
      );
    }
    // 订阅里的代理规则（`rules[].hosts`）命中的请求走中继的通用代理口。
    ProxyRules.relayBase = () => LocalRelay.instance.baseUrl;
    // 猫源 bundle 返回的自指地址（封面 / 播放代理）改写成中继的稳定路由。
    NodeCatVodService.shared.relayBaseUrl = () => LocalRelay.instance.baseUrl;
    appShutdown = () async {
      // 每一步都独立限时：任何一步卡住（JVM 不退、管道挂住、中继 close 等待
      // 活跃连接）都不能拖住整个退出。以前 `sourceService.shutdown()` 里的
      // 流取消没有超时，表现为「日志停在『开始退出清理』然后窗口假死」。
      Future<void> step(String name, Future<void> Function() action) async {
        try {
          await action().timeout(const Duration(seconds: 3));
        } catch (e) {
          AppLog.w('app', '退出清理步骤失败（$name，忽略）：$e');
        }
      }

      // 先撤托盘图标：进程退出后 Windows 不会自动清掉通知区域里的残留图标，
      // 而且外层关窗收尾只有 3 秒总预算，必须排在最前面。
      if (bossKey != null) await step('tray', bossKey.shutdown);
      // 再关独立播放器窗口：它有自己的 JVM/中继，必须在进程退出前收尾。
      await step('close-player-windows', closeAllStandalonePlayerWindows);
      await step('tvbus', TvBusService.instance.shutdown);
      await step('spiders', sourceService.shutdown);
      try {
        state.watchParty.leave();
        state.watchParty.dispose();
      } catch (_) {}
      try {
        await state.lanServer.stop();
      } catch (_) {}
      try {
        state.downloadManager.dispose();
      } catch (_) {}
      try {
        torrentPlay.dispose();
      } catch (_) {}
      try {
        state.xunleiCloudService.dispose();
      } catch (_) {}
      try {
        await TvAssistSessionHost.instance.shutdown();
      } catch (_) {}
      await step('relay', LocalRelay.instance.stop);
    };
  } else {
    appShutdown = () async {
      await sourceService.shutdown();
      await TvAssistSessionHost.instance.shutdown();
    };
  }

  // 子窗口关闭后把历史/设置同步回主窗口（两个引擎不共享内存对象）。
  await registerMainPlayerWindowBridge(
    onSync: state.handleChildWindowSync,
    onSearch: (keyword) async => state.requestSearch(keyword),
    onClosed: () async {
      unawaited(LocalRelay.instance.trimStreamCache(rescan: true));
      await state.handleChildWindowSync();
    },
    onViewerSync: state.handleChildWindowSync,
  );

  if (rootBuilder == null &&
      !kIsWeb &&
      defaultTargetPlatform == TargetPlatform.windows) {
    installSpiderDriveLogin();
  }
  runApp(KniephosApp(state: state, rootBuilder: rootBuilder));
  // 首帧之后才初始化托盘 / 老板键：此时窗口与消息循环都已就绪，
  // 原生托盘 API 才能安全调用（原因见上面 `bossKey` 处的注释）。
  if (bossKey != null) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      unawaited(bossKey.init(state));
    });
  }
  // 开发用冒烟钩子：`--dart-define=MISA_TEST_POPOUT=<视频地址>` 启动后自动弹一个
  // 独立播放器窗口，用来验证多窗口链路（正式构建不带这个 define，等于空操作）。
  const testPopoutUrl = String.fromEnvironment('MISA_TEST_POPOUT');
  if (testPopoutUrl.isNotEmpty) {
    unawaited(
      Future<void>.delayed(const Duration(seconds: 2), () async {
        final episodes = <Episode>[Episode(name: '第1集', url: testPopoutUrl)];
        await openStandalonePlayerWindow(
          payload: PlayerWindowPayload.vod(
            VodWindowSession(
              detail: VodDetail(
                id: 'test',
                name: '独立窗口测试',
                flags: ['测试线路'],
                episodes: {'测试线路': episodes},
                sourceKey: 'test',
              ),
              site: const SourceBean(
                key: 'test',
                name: '测试源',
                type: 0,
                api: '',
              ),
              flag: '测试线路',
              episodeIndex: 0,
              episodes: episodes,
              initialPlay: PlayResult(url: testPopoutUrl),
            ),
          ),
        );
      }),
    );
  }
  // 启动后在后台静默回源一次订阅；不阻塞首屏，失败继续用本地配置。
  state.startBackgroundTasks();
}
