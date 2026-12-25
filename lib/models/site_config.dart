import 'dart:convert';

import 'package:flutter/foundation.dart';

class SourceBean {
  const SourceBean({
    required this.key,
    required this.name,
    required this.type,
    required this.api,
    this.searchable = 1,
    this.quickSearch = 1,
    this.changeable = 1,
    this.filterable = 1,
    this.playUrl = '',
    this.ext = '',
    this.jar = '',
    this.playerType = -1,
    this.categories,
    this.timeout = 15,
    this.click = '',
    this.style = '',
    this.homePage = '',
  });

  final String key;
  final String name;
  final int type;
  final String api;
  final int searchable;
  final int quickSearch;
  final int changeable;
  final int filterable;
  final String playUrl;
  final String ext;
  final String jar;
  final int playerType;
  final List<String>? categories;
  final int timeout;
  final String click;
  final String style;
  final String homePage;

  bool get isCms => type == 0 || type == 1 || type == 4;
  bool get isJsSpider =>
      type == 3 &&
      (api.startsWith('nodecat://') ||
          api.contains('.js') ||
          api.contains('.js?'));
  bool get isJarSpider => type == 3 && !isJsSpider && !isPySpider;
  bool get isPySpider => type == 3 && api.contains('.py');

  /// Kazumi 规则源（type=5）：搜索/选集走规则，播放页交给网页嗅探。
  bool get isKazumi => type == 5;

  /// 推荐型源（豆瓣 / 豆豆片单）：只有榜单数据，没有可播资源，
  /// 点击条目应改为按片名全源搜索。
  bool get isDouban =>
      type == 3 &&
      RegExp(
        r'douban|豆瓣|豆豆|片单',
        caseSensitive: false,
      ).hasMatch('$api $key $name');

  bool get supported => isCms || isJsSpider || isPySpider || isKazumi;

  String get kindLabel {
    if (type == 0) return 'CMS XML';
    if (type == 1 || type == 4) return 'CMS JSON';
    if (isKazumi) return 'KAZUMI';
    if (isJsSpider) return 'JS';
    if (isPySpider) return 'PY';
    if (isJarSpider) return 'JAR';
    return 'TYPE $type';
  }

  String get unsupportedReason {
    if (isCms || isJsSpider || isPySpider || isKazumi) return '';
    if (type == -1) return '推送源（PUSH）暂不支持';
    if (isJarSpider) {
      if (kIsWeb) return 'JAR / DEX 源需要桌面或 Android 原生运行时';
      if (defaultTargetPlatform == TargetPlatform.linux) {
        return 'JAR / DEX 源需要 JVM 运行时；Linux 会优先使用系统 Java 17+，并自动准备 dex2jar 等组件';
      }
      if (defaultTargetPlatform == TargetPlatform.macOS) {
        return 'JAR / DEX 源需要 JVM 运行时；macOS 需准备随包组件';
      }
      if (defaultTargetPlatform == TargetPlatform.android) {
        return 'JAR / DEX 源需要 Android 原生 ART / DexClassLoader 支持';
      }
      return 'JAR / DEX 源需要 JVM 运行时；Windows 首次调用会自动准备随包组件';
    }
    return '未知源类型，无法使用';
  }

  String get displayName => name.trim().isEmpty ? key : name.trim();

  Map<String, dynamic> toJson() => {
    'key': key,
    'name': name,
    'type': type,
    'api': api,
    'searchable': searchable,
    'quickSearch': quickSearch,
    'changeable': changeable,
    'filterable': filterable,
    'playUrl': playUrl,
    'ext': ext,
    'jar': jar,
    'playerType': playerType,
    if (categories != null) 'categories': categories,
    'timeout': timeout,
    'click': click,
    'style': style,
    'homePage': homePage,
  };

  factory SourceBean.fromJson(Map<String, dynamic> json) {
    final key = (json['key'] ?? '').toString().trim();
    return SourceBean(
      key: key,
      name: (json['name'] ?? key).toString(),
      type: _int(json['type']),
      api: (json['api'] ?? '').toString(),
      searchable: _int(json['searchable'], 1),
      quickSearch: _int(json['quickSearch'], 1),
      changeable: _int(json['changeable'], 1),
      filterable: _int(json['filterable'], 1),
      playUrl: (json['playUrl'] ?? '').toString(),
      ext: _extOf(json['ext']),
      jar: (json['jar'] ?? '').toString(),
      playerType: _int(json['playerType'], -1),
      categories: (json['categories'] as List?)
          ?.map((e) => e.toString())
          .toList(),
      timeout: _int(json['timeout'], 15),
      click: (json['click'] ?? '').toString(),
      style: (json['style'] ?? '').toString(),
      homePage: (json['homePage'] ?? '').toString(),
    );
  }

  static int _int(dynamic v, [int def = 0]) {
    if (v is int) return v;
    if (v is num) return v.toInt();
    return int.tryParse(v?.toString() ?? '') ?? def;
  }
}

class ParseBean {
  const ParseBean({
    required this.name,
    required this.url,
    this.ext = '',
    this.type = 0,
  });

  final String name;
  final String url;
  final String ext;
  final int type;

  Map<String, dynamic> toJson() => {
    'name': name,
    'url': url,
    'ext': ext,
    'type': type,
  };

  factory ParseBean.fromJson(Map<String, dynamic> json) => ParseBean(
    name: (json['name'] ?? '').toString(),
    url: (json['url'] ?? '').toString(),
    ext: _extOf(json['ext']),
    type: int.tryParse(json['type']?.toString() ?? '') ?? 0,
  );
}

/// 直播 UA 输入框的说明文案（设置页与文档共用同一措辞）。
///
/// 有些直播服务按 UA 下发**不同内容**：不带指定 UA 时列表会指向广告流，
/// 表现为「能打开但播的是广告」。留空时程序按 host 自动选择已知 UA，
/// 其余回落 `okhttp/3.12.0`；填了则只对这一个直播源生效。
///
/// 「设置 → 直播源 → 自定义直播 UA」里针对具体接口的例外规则会覆盖这里的值；
/// 那里的全局默认 UA 不会（订阅自带的 ua 优先级更高）。
const String kLiveUaHelper =
    '只作用于当前这一条直播源。留空 = 自动：已知服务（如 live.ottiptv.cc）用其指定 UA，'
    '其余用 okhttp/3.12.0。列表与频道流都会带上它。';

/// 直播源的 TVBus（Go 引擎）配置。
///
/// 字段对齐 FongMi/TV 的 `Core`：`so` 是引擎 `.so` 的下载地址（每个源不同，
/// 因此不能随 APK 分发），`resp` 非空时主程序在 `/tvbus` 暴露它给引擎取配置。
class TvBusCore {
  const TvBusCore({
    this.auth = '',
    this.name = '',
    this.pass = '',
    this.broker = '',
    this.domain = '',
    this.resp = '',
    this.sign = '',
    this.pkg = '',
    this.so = '',
    this.key = '',
    this.options = const [],
  });

  final String auth;
  final String name;
  final String pass;
  final String broker;
  final String domain;
  final String resp;
  final String sign;
  final String pkg;
  final String so;
  final String key;
  final List<TvBusOption> options;

  bool get hasEngine => so.trim().isNotEmpty;

  Map<String, dynamic> toJson() => {
    'auth': auth,
    'name': name,
    'pass': pass,
    'broker': broker,
    'domain': domain,
    'resp': resp,
    'sign': sign,
    'pkg': pkg,
    'so': so,
    'key': key,
    if (options.isNotEmpty)
      'option': [for (final option in options) option.toJson()],
  };

  factory TvBusCore.fromJson(Map<String, dynamic> json) => TvBusCore(
    auth: (json['auth'] ?? '').toString(),
    name: (json['name'] ?? '').toString(),
    pass: (json['pass'] ?? '').toString(),
    broker: (json['broker'] ?? '').toString(),
    domain: (json['domain'] ?? '').toString(),
    resp: (json['resp'] ?? '').toString(),
    sign: (json['sign'] ?? '').toString(),
    pkg: (json['pkg'] ?? '').toString(),
    so: (json['so'] ?? '').toString(),
    key: (json['key'] ?? '').toString(),
    options: [
      if (json['option'] is List)
        for (final item in json['option'] as List)
          if (item is Map)
            TvBusOption.fromJson(Map<String, dynamic>.from(item)),
    ],
  );
}

class TvBusOption {
  const TvBusOption({required this.key, this.values = const []});

  final String key;
  final List<String> values;

  Map<String, dynamic> toJson() => {'key': key, 'values': values};

  factory TvBusOption.fromJson(Map<String, dynamic> json) => TvBusOption(
    key: (json['key'] ?? '').toString(),
    values: [
      if (json['values'] is List)
        for (final value in json['values'] as List) value.toString(),
    ],
  );
}

class LiveBean {
  const LiveBean({
    required this.name,
    required this.api,
    required this.type,
    required this.url,
    this.jar = '',
    this.ext = '',
    this.epg = '',
    this.playerType = '',
    this.timeZone = '',
    this.timeout = 15,
    this.header,
    this.ua = '',
    this.core,
  });

  final String name;
  final String api;
  final String type;
  final String url;
  final String jar;
  final String ext;
  final String epg;
  final String playerType;

  /// EPG 时区（IANA，如 `Asia/Shanghai`）；空 = 本机时区。
  final String timeZone;
  final int timeout;
  final Map<String, String>? header;
  final String ua;
  final TvBusCore? core;

  /// type=1 与 0 一样是普通 txt/m3u 直播源（很多订阅用它标注线路）。
  bool get supported => type == '0' || type == '1' || type == '3' || isSpider;

  /// 带蜘蛛 `api` 的直播源和 type=3 一样交给蜘蛛：订阅里常见
  /// `{"url": "清单地址", "api": "xxx.py", "ext": "快照"}` 而完全不写 type。
  bool get isSpider {
    if (type == '3') return true;
    final a = api.trim();
    if (a.isEmpty) return false;
    return a.contains('.py') || a.contains('.js') || a.startsWith('csp_');
  }

  /// 蜘蛛脚本地址：`api` 优先，纯 type=3 老写法把脚本写在 `url`。
  String get spiderApi => api.trim().isNotEmpty ? api.trim() : url.trim();

  /// 交给 `liveContent()` 的参数：清单/页面地址（上游同样传 url）。
  String get spiderInput => url.trim();

  /// 合成一个 type=3 的点播源，复用现有的 PY / JS / JAR 蜘蛛链路。
  SourceBean? get spiderSite {
    if (!isSpider) return null;
    final api = spiderApi;
    if (api.isEmpty) return null;
    if (!api.contains('.py') &&
        !api.contains('.js') &&
        !api.startsWith('csp_')) {
      return null;
    }
    return SourceBean(
      key: api,
      name: displayName,
      type: 3,
      api: api,
      jar: jar,
      ext: ext,
      timeout: timeout,
    );
  }

  String get displayName => name.trim().isEmpty ? '线路' : name;

  Map<String, dynamic> toJson() => {
    'name': name,
    'api': api,
    'type': type,
    'url': url,
    'jar': jar,
    'ext': ext,
    'epg': epg,
    'playerType': playerType,
    'timeZone': timeZone,
    'timeout': timeout,
    if (header != null) 'header': header,
    'ua': ua,
    if (core != null) 'core': core!.toJson(),
  };

  factory LiveBean.fromJson(Map<String, dynamic> json) => LiveBean(
    name: (json['name'] ?? '').toString(),
    api: (json['api'] ?? '').toString(),
    type: (json['type'] ?? '0').toString(),
    url: (json['url'] ?? '').toString(),
    jar: (json['jar'] ?? '').toString(),
    ext: _extOf(json['ext']),
    epg: (json['epg'] ?? '').toString(),
    playerType: (json['playerType'] ?? '').toString(),
    timeZone: (json['timeZone'] ?? '').toString(),
    timeout: int.tryParse(json['timeout']?.toString() ?? '') ?? 15,
    header: (json['header'] as Map?)?.map(
      (k, v) => MapEntry(k.toString(), v.toString()),
    ),
    ua: (json['ua'] ?? '').toString(),
    core: coreOf(json['core']),
  );

  static TvBusCore? coreOf(dynamic raw) {
    if (raw is Map) {
      return TvBusCore.fromJson(Map<String, dynamic>.from(raw));
    }
    if (raw is String && raw.trim().isNotEmpty) {
      try {
        final decoded = jsonDecode(raw);
        if (decoded is Map) {
          return TvBusCore.fromJson(Map<String, dynamic>.from(decoded));
        }
      } catch (_) {
        // 非 JSON 的 core 忽略，不影响直播列表
      }
    }
    return null;
  }
}

/// 订阅根部的 `headers`：按 host 给播放请求补固定请求头。
///
/// 部分 IPTV 服务要求列表和频道流都带同一个 UA / Referer（`self.json`：
/// `mgtv.ottiptv.cc`、`live.ottiptv.cc`、migu CDN），否则会下发广告流或
/// 直接拒绝。两种写法都要认：数组（每条 `{host, header}`）和单个对象。
class HeaderRule {
  const HeaderRule({required this.host, required this.header});

  final String host;
  final Map<String, String> header;

  bool matches(String urlHost) {
    final target = urlHost.trim().toLowerCase();
    final rule = host.trim().toLowerCase();
    if (target.isEmpty || rule.isEmpty) return false;
    return target == rule || target.endsWith('.$rule');
  }

  Map<String, dynamic> toJson() => {'host': host, 'header': header};

  factory HeaderRule.fromJson(Map<String, dynamic> j) {
    final raw = j['header'] is Map ? j['header'] : j['headers'];
    return HeaderRule(
      host: (j['host'] ?? '').toString(),
      header: raw is Map
          ? {
              for (final e in raw.entries)
                if (e.value != null && e.value.toString().trim().isNotEmpty)
                  e.key.toString(): e.value.toString(),
            }
          : const {},
    );
  }
}

/// 找出 [url] 命中的根部请求头规则；没有命中返回 null。
HeaderRule? headerRuleForUrl(String url, List<HeaderRule> rules) {
  if (rules.isEmpty) return null;
  final host = Uri.tryParse(url.trim())?.host ?? '';
  if (host.isEmpty) return null;
  for (final rule in rules) {
    if (rule.matches(host)) return rule;
  }
  return null;
}

class SiteConfig {
  const SiteConfig({
    this.sites = const [],
    this.parses = const [],
    this.lives = const [],
    this.flags = const [],
    this.spider = '',
    this.jarCache = 'true',
    this.danmaku = '',
    this.wallpaper = '',
    this.hosts = const {},
    this.rules = const [],
    this.doh = const [],
    this.ads = const [],
    this.proxy = const [],
    this.headers = const [],
  });

  final List<SourceBean> sites;
  final List<ParseBean> parses;
  final List<LiveBean> lives;
  final List<String> flags;
  final String spider;
  final String jarCache;
  final String danmaku;
  final String wallpaper;
  final Map<String, String> hosts;
  final List<dynamic> rules;
  final List<String> doh;
  final List<String> ads;
  final List<dynamic> proxy;

  /// 订阅根部的 host → 请求头规则（直播列表与频道流共用）。
  final List<HeaderRule> headers;

  List<SourceBean> get usableSites => sites.where((s) => s.supported).toList();

  Map<String, dynamic> toJson() => {
    'sites': sites.map((e) => e.toJson()).toList(),
    'parses': parses.map((e) => e.toJson()).toList(),
    'lives': lives.map((e) => e.toJson()).toList(),
    'flags': flags,
    'spider': spider,
    'jarCache': jarCache,
    'danmaku': danmaku,
    'wallpaper': wallpaper,
    'hosts': hosts,
    'rules': rules,
    'doh': doh,
    'ads': ads,
    'proxy': proxy,
    if (headers.isNotEmpty) 'headers': headers.map((e) => e.toJson()).toList(),
  };
}

class SiteReportItem {
  const SiteReportItem({
    required this.index,
    required this.key,
    required this.name,
    required this.type,
    required this.api,
    required this.status,
    required this.message,
    this.reason,
  });

  final int index;
  final String key;
  final String name;
  final int type;
  final String api;
  final String status; // OK / SKIP / DEGRADE
  final String message;
  final String? reason;

  Map<String, dynamic> toJson() => {
    'index': index,
    'key': key,
    'name': name,
    'type': type,
    'api': api,
    'status': status,
    'message': message,
    if (reason != null) 'reason': reason,
  };
}

class ImportReport {
  const ImportReport({
    required this.total,
    required this.ok,
    required this.skipped,
    required this.degraded,
    required this.items,
  });

  final int total;
  final int ok;
  final int skipped;
  final int degraded;
  final List<SiteReportItem> items;

  static const empty = ImportReport(
    total: 0,
    ok: 0,
    skipped: 0,
    degraded: 0,
    items: [],
  );

  Map<String, dynamic> toJson() => {
    'total': total,
    'ok': ok,
    'skipped': skipped,
    'degraded': degraded,
    'items': items.map((e) => e.toJson()).toList(),
  };

  factory ImportReport.fromJson(Map<String, dynamic> j) => ImportReport(
    total: (j['total'] as num?)?.toInt() ?? 0,
    ok: (j['ok'] as num?)?.toInt() ?? 0,
    skipped: (j['skipped'] as num?)?.toInt() ?? 0,
    degraded: (j['degraded'] as num?)?.toInt() ?? 0,
    items: (j['items'] as List? ?? [])
        .whereType<Map>()
        .map(
          (e) => SiteReportItem(
            index: (e['index'] as num?)?.toInt() ?? 0,
            key: (e['key'] ?? '').toString(),
            name: (e['name'] ?? '').toString(),
            type: (e['type'] as num?)?.toInt() ?? 0,
            api: (e['api'] ?? '').toString(),
            status: (e['status'] ?? 'OK').toString(),
            message: (e['message'] ?? '').toString(),
            reason: e['reason']?.toString(),
          ),
        )
        .toList(),
  );
}

/// 订阅原文的一次快照，用于刷新 / 重新导入后的回滚。
class ConfigSnapshot {
  const ConfigSnapshot({
    required this.profileId,
    required this.name,
    required this.rawJson,
    required this.savedAt,
    this.siteCount = 0,
    this.liveCount = 0,
    this.url = '',
    this.baseUrl = '',
  });

  final String profileId;
  final String name;
  final String rawJson;
  final DateTime savedAt;
  final int siteCount;
  final int liveCount;

  /// 快照对应的订阅地址与实际取到正文的地址。
  ///
  /// 改地址后回滚必须连地址一起还原：快照里的 rawJson 含 `./jar/x.jar` 这类
  /// 相对路径，按当前（已改过的）地址解析会指到错误的源。旧快照没有这两个
  /// 字段，回落到档案当前值。
  final String url;
  final String baseUrl;

  Map<String, dynamic> toJson() => {
    'profileId': profileId,
    'name': name,
    'rawJson': rawJson,
    'savedAt': savedAt.toIso8601String(),
    'siteCount': siteCount,
    'liveCount': liveCount,
    if (url.isNotEmpty) 'url': url,
    if (baseUrl.isNotEmpty) 'baseUrl': baseUrl,
  };

  factory ConfigSnapshot.fromJson(Map<String, dynamic> json) => ConfigSnapshot(
    profileId: (json['profileId'] ?? '').toString(),
    name: (json['name'] ?? '').toString(),
    rawJson: (json['rawJson'] ?? '').toString(),
    savedAt:
        DateTime.tryParse((json['savedAt'] ?? '').toString()) ??
        DateTime.fromMillisecondsSinceEpoch(0),
    siteCount: (json['siteCount'] as num?)?.toInt() ?? 0,
    liveCount: (json['liveCount'] as num?)?.toInt() ?? 0,
    url: (json['url'] ?? '').toString(),
    baseUrl: (json['baseUrl'] ?? '').toString(),
  );
}

class ConfigProfile {
  const ConfigProfile({
    required this.id,
    required this.name,
    required this.url,
    required this.rawJson,
    required this.importedAt,
    this.baseUrl = '',
    this.report = ImportReport.empty,
    this.siteCount = 0,
    this.liveCount = 0,
    this.lastRefreshAt,
    this.deletedSiteKeys = const [],
    this.deletedLiveKeys = const [],
    this.addedSiteKeys = const [],
    this.addedLiveKeys = const [],
    this.depotId = '',
    this.depotName = '',
    this.depotOrder = 0,
    this.nameUpdatedAt,
  });

  final String id;
  final String name;
  final String url;

  /// 实际取到订阅正文的地址（重定向 / 镜像之后）。
  ///
  /// 订阅里的 `./jar/x.jar`、`./py/x.py` 等相对路径要按这个地址解析，
  /// 而 [url] 只是用户填的原始地址，可能和被镜像改写的实际地址不同。
  final String baseUrl;

  final String rawJson;
  final DateTime importedAt;
  final ImportReport report;
  final int siteCount;
  final int liveCount;

  /// 解析相对路径的基准：优先实际地址，旧档案回落到用户填的订阅地址。
  String get resolveBaseUrl =>
      baseUrl.trim().isNotEmpty ? baseUrl.trim() : url.trim();

  /// 最近一次成功刷新订阅的时间（本地导入为空）。
  final DateTime? lastRefreshAt;

  /// 只含直播（没有点播站点）：来自 M3U / TXT 直播订阅或纯 lives 的 JSON。
  bool get isLiveOnly => siteCount == 0 && liveCount > 0;

  /// 用户手动删除过的源 key：订阅刷新时按它过滤，避免删掉的源又回来。
  final List<String> deletedSiteKeys;

  /// 用户手动删除过的直播线路 key（`name|url`）：订阅刷新时过滤，避免复活。
  final List<String> deletedLiveKeys;

  /// 用户手动导入 / 移动到该订阅的源 key：刷新时保留这些本地条目。
  final List<String> addedSiteKeys;

  /// 用户手动导入到该订阅的直播线路 key（`name|url`）：刷新时保留。
  ///
  /// 与 [addedSiteKeys] 同一个用途，只是作用于 `lives`。本地 TXT / M3U 并入
  /// 某个线上订阅后，若不带这层标记，下次刷新会用远端内容覆盖 rawJson，
  /// 用户加进来的线路就消失了。
  final List<String> addedLiveKeys;

  /// 多仓分组标识：在线多仓用仓库地址，本地多仓用生成的 id；单仓为空。
  final String depotId;

  /// 多仓显示名（仓库名，不是子仓名）。
  final String depotName;

  /// 子仓在多仓列表里的顺序，用于 UI 分组排序。
  final int depotOrder;

  /// 用户显式命名的时间（毫秒时间戳）；`null` 表示名称是自动生成的。
  ///
  /// 只有用户手填（导入时填名字 / 重命名 / 同步采纳）才会写入，用于跨端
  /// last-write-wins。自动生成的名字（URL host、多仓条目名、"本地配置 N"）
  /// 保持 `null`，不参与同步，避免把无意义的名字推给对端。
  final int? nameUpdatedAt;

  bool get isDepotChild => depotId.isNotEmpty;

  /// 多仓子仓尚未拉取正文：只保存元数据，切换时才加载，避免合并全部站点。
  bool get isLazy => isDepotChild && rawJson.trim().isEmpty;

  Map<String, dynamic> toJson() => {
    'id': id,
    'name': name,
    'url': url,
    'baseUrl': baseUrl,
    'rawJson': rawJson,
    'importedAt': importedAt.toIso8601String(),
    'report': report.toJson(),
    'siteCount': siteCount,
    'liveCount': liveCount,
    if (lastRefreshAt != null)
      'lastRefreshAt': lastRefreshAt!.toIso8601String(),
    if (deletedSiteKeys.isNotEmpty) 'deletedSiteKeys': deletedSiteKeys,
    if (deletedLiveKeys.isNotEmpty) 'deletedLiveKeys': deletedLiveKeys,
    if (addedSiteKeys.isNotEmpty) 'addedSiteKeys': addedSiteKeys,
    if (addedLiveKeys.isNotEmpty) 'addedLiveKeys': addedLiveKeys,
    if (depotId.isNotEmpty) 'depotId': depotId,
    if (depotName.isNotEmpty) 'depotName': depotName,
    if (depotOrder != 0) 'depotOrder': depotOrder,
    if (nameUpdatedAt != null) 'nameUpdatedAt': nameUpdatedAt,
  };

  factory ConfigProfile.fromJson(Map<String, dynamic> j) => ConfigProfile(
    id: (j['id'] ?? '').toString(),
    name: (j['name'] ?? '').toString(),
    url: (j['url'] ?? '').toString(),
    baseUrl: (j['baseUrl'] ?? '').toString(),
    rawJson: (j['rawJson'] ?? '').toString(),
    importedAt:
        DateTime.tryParse((j['importedAt'] ?? '').toString()) ?? DateTime.now(),
    report: j['report'] is Map
        ? ImportReport.fromJson(Map<String, dynamic>.from(j['report'] as Map))
        : ImportReport.empty,
    siteCount: (j['siteCount'] as num?)?.toInt() ?? 0,
    liveCount: (j['liveCount'] as num?)?.toInt() ?? 0,
    lastRefreshAt: DateTime.tryParse((j['lastRefreshAt'] ?? '').toString()),
    deletedSiteKeys:
        (j['deletedSiteKeys'] as List?)?.map((e) => e.toString()).toList() ??
        const [],
    deletedLiveKeys:
        (j['deletedLiveKeys'] as List?)?.map((e) => e.toString()).toList() ??
        const [],
    addedSiteKeys:
        (j['addedSiteKeys'] as List?)?.map((e) => e.toString()).toList() ??
        const [],
    addedLiveKeys:
        (j['addedLiveKeys'] as List?)?.map((e) => e.toString()).toList() ??
        const [],
    depotId: (j['depotId'] ?? '').toString(),
    depotName: (j['depotName'] ?? '').toString(),
    depotOrder: (j['depotOrder'] as num?)?.toInt() ?? 0,
    nameUpdatedAt: _intOrNull(j['nameUpdatedAt']),
  );

  /// 复制并只替换传入的字段。
  ///
  /// 可空字段（`lastRefreshAt` / `nameUpdatedAt`）只能「保持或替换」，无法通过
  /// 本方法置回 `null`；当前没有需要置空的场景，将来若有再加显式开关。
  ConfigProfile copyWith({
    String? id,
    String? name,
    String? url,
    String? baseUrl,
    String? rawJson,
    DateTime? importedAt,
    ImportReport? report,
    int? siteCount,
    int? liveCount,
    DateTime? lastRefreshAt,
    List<String>? deletedSiteKeys,
    List<String>? deletedLiveKeys,
    List<String>? addedSiteKeys,
    List<String>? addedLiveKeys,
    String? depotId,
    String? depotName,
    int? depotOrder,
    int? nameUpdatedAt,
  }) => ConfigProfile(
    id: id ?? this.id,
    name: name ?? this.name,
    url: url ?? this.url,
    baseUrl: baseUrl ?? this.baseUrl,
    rawJson: rawJson ?? this.rawJson,
    importedAt: importedAt ?? this.importedAt,
    report: report ?? this.report,
    siteCount: siteCount ?? this.siteCount,
    liveCount: liveCount ?? this.liveCount,
    lastRefreshAt: lastRefreshAt ?? this.lastRefreshAt,
    deletedSiteKeys: deletedSiteKeys ?? this.deletedSiteKeys,
    deletedLiveKeys: deletedLiveKeys ?? this.deletedLiveKeys,
    addedSiteKeys: addedSiteKeys ?? this.addedSiteKeys,
    addedLiveKeys: addedLiveKeys ?? this.addedLiveKeys,
    depotId: depotId ?? this.depotId,
    depotName: depotName ?? this.depotName,
    depotOrder: depotOrder ?? this.depotOrder,
    nameUpdatedAt: nameUpdatedAt ?? this.nameUpdatedAt,
  );
}

/// 宽松读取一个整数：接受 `num`、可解析的数字字符串，缺失 / 非法回落 `null`。
int? _intOrNull(Object? value) {
  if (value is num) return value.toInt();
  if (value is String) return int.tryParse(value.trim());
  return null;
}

/// 多仓分组（由档案的 depotId 聚合而来，不单独持久化）。
class ConfigDepotGroup {
  const ConfigDepotGroup({
    required this.id,
    required this.name,
    required this.children,
  });

  final String id;
  final String name;
  final List<ConfigProfile> children;

  /// 在线多仓的仓库地址；本地多仓为空。
  String get url => id.startsWith('http') ? id : '';

  int get loadedCount => children.where((child) => !child.isLazy).length;
}

/// 订阅里的 `ext` 可能是字符串，也可能是 JSON 对象 / 数组。
///
/// `?.toString()` 对 Map 得到的是 Dart 的 `Map.toString()`：
///   `{site: http://666.666291.xyz/, token: }`
/// 这不是合法 JSON。加固壳（如 `csp_MoggCAT` 的 `Mogg.init`）会
/// `JsonParser.parseString(ext)` → 解析失败 → 空 JsonObject →
/// `getAsJsonPrimitive("site")` 返回 null → `.getAsString()` NPE，
/// 表现为「配置能导入、所有站点 homeContent 全失败」。
///
/// 所以对象 / 数组一律用 `jsonEncode` 还原成合法 JSON；字符串原样返回，
/// 保证既有那批「ext 就是一段字符串」的源行为完全不变。
String _extOf(Object? raw) {
  if (raw == null) return '';
  if (raw is String) return raw;
  if (raw is Map || raw is List) {
    try {
      return jsonEncode(raw);
    } catch (_) {
      return raw.toString();
    }
  }
  return raw.toString();
}
