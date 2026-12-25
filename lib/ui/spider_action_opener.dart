import 'dart:async';
import 'dart:io';

import 'package:material_ui/material_ui.dart';

import '../app.dart';
import '../core/logging/app_log.dart';
import '../models/site_config.dart';
import '../models/spider_action.dart';
import '../models/vod.dart';
import '../services/jar_spider_service.dart';
import '../services/movie_parser.dart';
import '../state/app_state.dart';
import 'widgets/drive_config_sheet.dart';
import 'widgets/spider_action_web_page.dart';
import 'widgets/spider_dialog_view.dart';

/// 条目是「源自己的配置中心」时按原生方式处理，不进详情页：
///
///   · 条目带 `action`（TVBox 原生链路）：调 `spider.action(action)`，蜘蛛返回
///     `web` 就用内置浏览器打开、`msg` 就提示一句；
///   · 猫源（nodecat）配置中心：bundle 只给一张指向自己 `/website` 的二维码，
///     桌面端扫码没意义，直接用内置浏览器打开那个页面。
///
/// 返回 true 表示这次点击已被处理，调用方不要再进详情；返回 false 表示源没有
/// 实现 / 调用失败，调用方按原逻辑回落。
Future<bool> tryHandleSpiderAction(BuildContext context, VodItem item) async {
  final app = AppScope.of(context);
  final site = _siteOf(app, item);
  if (site == null) return false;

  if (site.api.startsWith('nodecat://')) {
    final config = catConfigWebsiteOf(item);
    if (config != null) {
      // 页面里的接口用的是根绝对路径（`/website/...`），经中继前缀打开会全部 404，
      // 所以优先直连 bundle 自己；拿不到端口才退回中继地址。
      final direct = await app.sourceService.js.catDirectUrl(site, config.path);
      if (!context.mounted) return true;
      await openSpiderActionWeb(
        context,
        SpiderWeb(url: direct ?? config.url, mode: 'view'),
      );
      // 页面里登录的网盘写进了猫源自己的 `default.db.json`：导回 App（→ SpiderEnv
      // → jar 源），并重启猫源进程让它按新配置重新加载 —— bundle 可能把配置缓存在
      // 内存里，不重启的话「猫源配的 → 猫源自己播放」仍然读到旧配置。
      final catId = Uri.tryParse(site.api)?.host.trim() ?? '';
      if (catId.isNotEmpty) {
        await app.importCatCookies(catId);
        await app.sourceService.js.restartCat(catId);
      }
      return true;
    }
  }

  // Windows can present JAR configuration dialogs through its JVM bridge.
  // macOS / Linux use the shared Flutter dialogs instead of the native bridge.
  if (Platform.isMacOS ||
      Platform.isLinux ||
      (Platform.isWindows &&
          !(site.isJarSpider && isDriveConfigSource(site)))) {
    return false;
  }

  final action = item.action.trim();
  if (action.isEmpty) {
    // 有的配置条目不带 action：
    //   · 把网页地址直接写在 vod_id 里（猫源 /website 这类）→ 直接用内置浏览器打开；
    //   · 把 **action 名**写在 vod_id 里（wex / 二小 的配置中心就是这样：
    //     「网页版配置中心」id=web、「网盘线路排序」id=panorder、「夸克扫码登录」id=quark）
    //     → 按 action 调一次蜘蛛，让它自己弹原生框 / 回网页。
    // 两种都只对「名字像配置项」的条目生效，避免把普通视频误判（有些源的 vod_id
    // 本身就是完整网址）。
    final id = item.id.trim();
    final uri = Uri.tryParse(id);
    final looksLikeConfig = RegExp('配置|网页|登录|网盘|云盘|扫码|管理|排序|线路')
        .hasMatch(item.name);
    final isWeb =
        uri != null && (uri.scheme == 'http' || uri.scheme == 'https');
    if (looksLikeConfig) {
      AppLog.i(
        'spider-action',
        '条目无 action key=${site.key} name=${item.name} id=$id '
            'tag=${item.tag} remarks=${item.remarks} type=${item.type} '
            'pic=${item.pic.isEmpty ? '' : '有'}',
      );
    }
    if (looksLikeConfig && isWeb) {
      if (!context.mounted) return true;
      await openSpiderActionWeb(
        context,
        SpiderWeb(url: id),
        title: item.name.trim(),
      );
      return true;
    }
    // wex（二小）的「网页版配置中心」把地址放在**备注**里（实测 remarks=
    // http://192.168.x.x:19988/config），action('web') 什么都不回。
    final remarks = item.remarks.trim();
    final remarksUri = Uri.tryParse(remarks);
    final remarksIsWeb =
        remarksUri != null &&
        (remarksUri.scheme == 'http' || remarksUri.scheme == 'https');
    if (looksLikeConfig && remarksIsWeb) {
      if (!context.mounted) return true;
      AppLog.i('spider-action', '条目备注是网页地址，直接打开 url=$remarks');
      await openSpiderActionWeb(
        context,
        SpiderWeb(url: remarks),
        title: item.name.trim(),
      );
      return true;
    }
    // vod_id 是 action 名：短、不含路径分隔符、不是纯数字（普通视频 id 形如
    // `/voddetail/123.html` 或纯数字）。调不动就返回 false，调用方照常进详情。
    final looksLikeActionName =
        id.isNotEmpty &&
        id.length <= 24 &&
        !id.contains('/') &&
        !RegExp(r'^\d+$').hasMatch(id);
    if (looksLikeConfig && looksLikeActionName && site.isJarSpider) {
      AppLog.i(
        'spider-action',
        '把 vod_id 当 action 调一次 key=${site.key} action=$id',
      );
      if (Platform.isAndroid) {
        return _handleAndroidNativeAction(context, app, site, id, item);
      }
      return _handleJarDialogAction(context, app, site, id, item);
    }
    return false;
  }
  if (site.isJarSpider) {
    if (Platform.isAndroid) {
      return _handleAndroidNativeAction(context, app, site, action, item);
    }
    return _handleJarDialogAction(context, app, site, action, item);
  }
  final messenger = ScaffoldMessenger.maybeOf(context);
  final result = await app.sourceService.action(site, action);
  final msg = result.msg.trim();
  if (msg.isNotEmpty) {
    messenger?.showSnackBar(SnackBar(content: Text(msg)));
  }
  final web = result.web;
  if (web == null) return msg.isNotEmpty;
  if (!context.mounted) return true;
  final title = item.name.trim();
  await openSpiderActionWeb(
    context,
    web,
    title: title.isEmpty ? '配置中心' : title,
  );
  return true;
}

/// jar 源配置中心（安卓 / TV）：按 TVBox / FongMi 的做法只调一次 `action`，
/// 对话框由蜘蛛自己弹 —— 宿主不渲染、不接管。
///
/// 返回 false 表示蜘蛛没实现 `action` / 调用抛错 / 什么都没弹出来，调用方回落自建
/// 面板；返回 true 表示原生对话框（或 web / msg）已经处理完这次点击。
Future<bool> _handleAndroidNativeAction(
  BuildContext context,
  AppState app,
  SourceBean site,
  String action,
  VodItem item,
) async {
  final messenger = ScaffoldMessenger.maybeOf(context);
  final title = item.name.trim();
  final JarActionOutcome outcome;
  try {
    outcome = await app.sourceService.jar.actionOutcome(site, action);
  } catch (error) {
    // 蜘蛛加载 / 调用失败：一律回落自绘面板，别让点击变成静默失败。
    AppLog.w('spider-action', '安卓原生 action 失败 key=${site.key}：$error');
    return false;
  }
  final parsed = MovieParser.parseSpiderAction(outcome.text);
  final msg = parsed.msg.trim();
  if (msg.isNotEmpty) {
    messenger?.showSnackBar(SnackBar(content: Text(msg)));
  }
  final web = parsed.web;
  if (web != null) {
    if (!context.mounted) return true;
    await openSpiderActionWeb(
      context,
      web,
      title: title.isEmpty ? '配置中心' : title,
    );
    return true;
  }
  // 原生对话框已经弹出来就算处理完了；什么都没弹（蜘蛛没实现 action，或拿不到
  // Activity 弹不出来）才回落自绘面板，避免原生框和自绘面板叠在一起。
  AppLog.i(
    'spider-action',
    '安卓原生 action key=${site.key} action=$action '
        'hasAction=${outcome.hasAction} dialogShown=${outcome.dialogShown} '
        'activity=${outcome.activityAvailable}',
  );
  return outcome.hasAction && outcome.dialogShown;
}

/// jar 源配置中心：先看 action 是否返回 web（原生链路），没有就渲染它弹出的原生对话框。
///
/// 返回 false 表示既没有 web 也没有对话框（源没实现），调用方回落自建面板。
Future<bool> _handleJarDialogAction(
  BuildContext context,
  AppState app,
  SourceBean site,
  String action,
  VodItem item,
) async {
  final messenger = ScaffoldMessenger.maybeOf(context);
  final title = item.name.trim();
  try {
    final session = await app.sourceService.jar.actionDialogSession(
      site,
      action,
    );
    try {
      final parsed = MovieParser.parseSpiderAction(session.resultText);
      final msg = parsed.msg.trim();
      if (msg.isNotEmpty && context.mounted) {
        messenger?.showSnackBar(SnackBar(content: Text(msg)));
      }
      final web = parsed.web;
      if (web != null) {
        if (!context.mounted) return true;
        await openSpiderActionWeb(
          context,
          web,
          title: title.isEmpty ? '配置中心' : title,
        );
        return true;
      }
      final presentations = <Future<bool>>[];
      await for (final dialog in session.dialogs) {
        if (!context.mounted) return true;
        // A spider can open a child dialog while its settings dialog stays open.
        presentations.add(
          showSpiderDialog(
            context,
            dialog.event,
            dialog.host,
            dialog.dismissed,
            nodeTexts: session.nodeTexts,
          ).catchError((Object error) {
            AppLog.w('spider-action', '显示配置对话框失败：$error');
            unawaited(dialog.host.dismiss(dialog.event.id));
            return false;
          }),
        );
      }
      final shown = await Future.wait(presentations);
      if (shown.contains(true) || msg.isNotEmpty) return true;
      AppLog.w(
        'spider-action',
        'jar 对话框未弹出 key=${site.key} action=$action '
            'stderr=${session.errorTail}',
      );
    } finally {
      await session.close();
    }
  } catch (error) {
    AppLog.w('spider-action', 'jar 对话框会话失败 key=${site.key}：$error');
  }
  return false;
}

/// 猫源配置中心入口对应的网页地址；不是配置中心入口时返回 null。
///
/// nodecat bundle 的配置中心是它自己 HTTP 服务上的 `/website` 页面，首页 / 分类
/// 里只给一张二维码（海报地址形如 `/website/api/config/qr?url=<配置页地址>`）。
/// [url] 是按海报同源推回的完整地址（自指地址已被改写成稳定的本机中继地址），
/// [path] 是 `/website`（给直连 bundle 用）。只认本机 / 局域网地址，避免被海报
/// 地址带着打开任意外站。
({String url, String path})? catConfigWebsiteOf(VodItem item) {
  const qrSuffix = '/api/config/qr';
  final pic = Uri.tryParse(item.cleanPic.trim());
  if (pic == null || !pic.path.endsWith(qrSuffix)) return null;
  final index = pic.path.indexOf('/website/');
  if (index < 0) return null;
  final end = pic.path.length - qrSuffix.length;
  final website = Uri(
    scheme: pic.scheme,
    host: pic.host,
    port: pic.hasPort ? pic.port : null,
    path: pic.path.substring(0, end),
  );
  if (!_isLocalHttp(website)) return null;
  return (url: website.toString(), path: pic.path.substring(index, end));
}

bool _isLocalHttp(Uri uri) {
  if (uri.scheme != 'http' && uri.scheme != 'https') return false;
  final host = uri.host.toLowerCase();
  if (host == '127.0.0.1' || host == 'localhost' || host == '::1') {
    return true;
  }
  if (host.startsWith('192.168.') || host.startsWith('10.')) return true;
  final parts = host.split('.');
  if (parts.length == 4 && parts[0] == '172') {
    final second = int.tryParse(parts[1]) ?? 0;
    if (second >= 16 && second <= 31) return true;
  }
  return false;
}

/// 条目所属站点：当前站点优先，其次按 `sourceKey` 找回。
SourceBean? _siteOf(AppState app, VodItem item) {
  final key = item.sourceKey.trim();
  final active = app.activeSite;
  if (key.isEmpty) return active;
  if (active != null && active.key == key) return active;
  for (final site in app.config?.sites ?? const <SourceBean>[]) {
    if (site.key == key) return site;
  }
  return null;
}
