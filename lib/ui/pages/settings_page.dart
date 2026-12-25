import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../app.dart';
import '../../core/theme/app_theme.dart';
import '../../core/app_version.dart';
import '../../core/logging/app_log.dart';
import '../../core/net/proxy_config.dart';
import '../../core/net/proxy_runtime.dart';
import '../../core/platform/player_window.dart';
import '../../core/platform/window_service.dart';
import '../../models/dav.dart';
import '../../models/player_fit.dart';
import '../../models/windows_render.dart';
import '../../models/site_config.dart';
import '../../models/source_health.dart';
import '../../models/user_data.dart';
import '../../services/artwork/artwork_service.dart';
import '../../services/artwork/tmdb_auth.dart';
import 'family_profiles_page.dart';
import 'viewing_stats_host_page.dart';
import '../../services/bundled_runtime.dart';
import '../../services/update/update_service.dart';
import '../../services/danmaku/danmaku_endpoints.dart';
import '../../services/danmaku/danmaku_models.dart';
import '../../services/danmaku/danmaku_settings.dart';
import '../../services/drive_login_service.dart';
import '../../services/file_dialog_service.dart';
import '../../services/fonts/hero_fonts.dart';
import '../../services/jvm/arm_bridge_runtime.dart';
import '../../services/kazumi/kazumi_rule.dart';
import '../../services/local_import_service.dart';
import '../../services/local_live_service.dart';
import '../../services/live/live_ua_policy.dart';
import '../../services/jvm/jvm_runtime.dart';
import '../../services/mpv_extension.dart';
import '../../services/player/external_players.dart';
import '../../services/player/audio_loudness_processor.dart';
import '../../services/py_runtime_service.dart';
import '../../services/relay/local_relay.dart';
import '../../services/playback/cache_download_identity.dart';
import '../../state/app_state.dart';
import '../../models/nav_bar_position.dart';
import '../widgets/drive_cookie_dialog.dart';
import '../widgets/drive_web_login_dialog.dart';
import '../widgets/empty_state.dart';
import '../widgets/glass.dart';
import '../widgets/import_sheet.dart';
import '../widgets/name_input_dialog.dart';
import '../widgets/play_diagnosis_panel.dart';
import '../widgets/backup_restore_flow.dart';
import '../widgets/repo_picker.dart';
import '../widgets/site_favorites.dart';
import '../widgets/special_thanks.dart';
import '../widgets/uc_tv_login_dialog.dart';
import '../widgets/update_dialog.dart';
import '../widgets/xunlei_login_dialog.dart';
import 'dav_browse_page.dart';
import 'downloads_page.dart';
import 'media_library_page.dart';
import 'sync_page.dart';
import 'video_downloads_page.dart';

part 'settings/common_tiles.dart';
part 'settings/dialogs.dart';
part 'settings/font_packs_dialog.dart';
part 'settings/runtime_tiles.dart';
part 'settings/source_widgets.dart';

/// 安卓端设置页使用原生 Material 列表样式（去掉玻璃拟态与 hover/自绘顶栏那套桌面语言）。
bool get _androidSettingsUi =>
    !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

class SettingsPage extends StatefulWidget {
  const SettingsPage({super.key});

  @override
  State<SettingsPage> createState() => SettingsPageState();
}

class SettingsPageState extends State<SettingsPage> {
  final ScrollController _scroll = ScrollController();
  final GlobalKey<_SectionState> _playSectionKey = GlobalKey<_SectionState>();

  /// 当前父分类（分页）。原有分类都挂在下面四个父分类里。
  int _pageIndex = 0;

  /// 源审计结果是否只看异常项。
  bool _auditOnlyFailed = false;

  static const int _contentPage = 0;
  static const int _playPage = 1;
  static const int _accountPage = 2;
  static const int _safetyPage = 3;

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  void _selectPage(int index) {
    if (index == _pageIndex) return;
    if (_scroll.hasClients) _scroll.jumpTo(0);
    setState(() => _pageIndex = index);
  }

  Future<void> _showProfileHistory(BuildContext context, AppState app) async {
    final snapshots = app.profileHistory;
    final messenger = ScaffoldMessenger.of(context);
    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('订阅历史（${snapshots.length}）'),
        content: SizedBox(
          width: 560,
          child: snapshots.isEmpty
              ? const Text('还没有历史快照。刷新或重新导入订阅时会自动保存上一版本。')
              : SizedBox(
                  height: 360,
                  child: ListView.separated(
                    itemCount: snapshots.length,
                    separatorBuilder: (_, _) => const Divider(height: 1),
                    itemBuilder: (context, index) {
                      final snapshot = snapshots[index];
                      return ListTile(
                        contentPadding: EdgeInsets.zero,
                        leading: const Icon(Icons.history_rounded),
                        title: Text(snapshot.name),
                        subtitle: Text(
                          '${_formatSnapshotTime(snapshot.savedAt)} · '
                          '${snapshot.siteCount} 源 / ${snapshot.liveCount} 直播',
                        ),
                        trailing: TextButton(
                          onPressed: () async {
                            Navigator.of(ctx).pop();
                            try {
                              await app.restoreProfileSnapshot(snapshot);
                              messenger.showSnackBar(
                                const SnackBar(content: Text('已回滚到该订阅版本')),
                              );
                            } catch (e) {
                              messenger.showSnackBar(
                                SnackBar(content: Text('回滚失败：$e')),
                              );
                            }
                          },
                          child: const Text('回滚'),
                        ),
                      );
                    },
                  ),
                ),
        ),
        actions: [
          if (snapshots.isNotEmpty)
            TextButton(
              onPressed: () async {
                await app.clearProfileHistory();
                if (ctx.mounted) Navigator.of(ctx).pop();
              },
              child: const Text('清空历史'),
            ),
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('关闭'),
          ),
        ],
      ),
    );
  }

  String _formatSnapshotTime(DateTime time) {
    String two(int value) => value.toString().padLeft(2, '0');
    return '${time.year}-${two(time.month)}-${two(time.day)} '
        '${two(time.hour)}:${two(time.minute)}';
  }

  Future<void> _exportSkipSegments(AppState app) async {
    final messenger = ScaffoldMessenger.of(context);
    final path = await FileDialogService.saveText(
      suggestedName: 'misatv-skip-segments.json',
      text: app.skipSegmentsJson(),
    );
    messenger.showSnackBar(
      SnackBar(content: Text(path == null ? '已取消导出' : '已导出：$path')),
    );
  }

  Future<void> _importSkipSegments(AppState app) async {
    final messenger = ScaffoldMessenger.of(context);
    final path = await FileDialogService.pickFile(
      types: [FileDialogService.jsonType],
    );
    if (path == null) return;
    try {
      final text = await FileDialogService.readText(path);
      final count = await app.importSkipSegmentsJson(text);
      messenger.showSnackBar(SnackBar(content: Text('已导入 $count 条片头片尾记录')));
    } catch (e) {
      messenger.showSnackBar(SnackBar(content: Text('导入失败：$e')));
    }
  }

  Future<void> _exportAuditReport(AppState app) async {
    final text = app.auditReportText();
    final messenger = ScaffoldMessenger.of(context);
    if (kIsWeb) {
      await Clipboard.setData(ClipboardData(text: text));
      messenger.showSnackBar(const SnackBar(content: Text('审计报告已复制到剪贴板')));
      return;
    }
    final path = await FileDialogService.saveText(
      suggestedName: 'misatv-source-audit.txt',
      text: text,
    );
    if (!mounted) return;
    messenger.showSnackBar(
      SnackBar(content: Text(path == null ? '已取消导出' : '审计报告已保存：$path')),
    );
  }

  /// 网盘登录/凭据集中弹窗：设置页只保留入口，避免主页区块被 Cookie 配置挤满。
  Future<void> _openDriveAccounts(BuildContext context) async {
    final app = AppScope.of(context);
    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        // 手机上缩小默认留白，给单行横排留出足够宽度，避免按钮被挤压。
        insetPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 24),
        contentPadding: const EdgeInsets.fromLTRB(12, 12, 12, 8),
        title: const Text('网盘账户'),
        content: SizedBox(
          width: 520,
          child: SingleChildScrollView(
            child: ListenableBuilder(
              listenable: app,
              builder: (ctx, _) => Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  for (final provider in driveProviderNames.keys)
                    _DriveAccountRow(provider: provider, app: app),
                  const SizedBox(height: 6),
                  Text(
                    '凭据经本机系统加密后保存（Windows DPAPI），仅用于蜘蛛源取流；换机备份时请勿泄露。',
                    style: Theme.of(ctx).textTheme.labelSmall?.copyWith(
                      color: Theme.of(ctx).colorScheme.onSurface
                          .withValues(alpha: 0.72),
                      height: 1.5,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('关闭'),
          ),
        ],
      ),
    );
  }

  /// WebDAV 服务器管理弹窗（同样从设置页独立出来）。
  Future<void> _openDavServers(BuildContext context) async {
    final app = AppScope.of(context);
    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('WebDAV'),
        content: SizedBox(
          width: 560,
          child: SingleChildScrollView(
            child: ListenableBuilder(
              listenable: app,
              builder: (ctx, _) => _DavServerList(app: app),
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('关闭'),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final theme = Theme.of(context);
    final isWindows =
        !kIsWeb && defaultTargetPlatform == TargetPlatform.windows;
    final isAndroid =
        !kIsWeb && defaultTargetPlatform == TargetPlatform.android;
    return LayoutBuilder(
      builder: (context, constraints) {
        final narrow =
            constraints.maxWidth < 860 ||
            MediaQuery.textScalerOf(context).scale(14) > 20;
        final gutter = AppTheme.pageGutter(constraints.maxWidth);
        final pager = _SettingsPager(
          index: _pageIndex,
          onChanged: _selectPage,
          rail: !narrow,
        );
        final heading = Row(
          children: [
            Expanded(child: Text('设置', style: theme.textTheme.headlineSmall)),
            if (_pageIndex == _contentPage)
              FilledButton.tonalIcon(
                onPressed: () => showImportConfigSheet(context),
                icon: const Icon(Icons.add_rounded, size: 19),
                label: const Text('导入源'),
              ),
          ],
        );
        return Center(
          child: _SettingsLayout(
            narrow: narrow,
            gutter: gutter,
            heading: heading,
            pager: pager,
            child: ListView(
              controller: _scroll,
              padding: const EdgeInsets.only(bottom: 72),
              children: [
                if (_pageIndex == _contentPage) ...[
                  _Section(
                    title: '订阅配置',
                    icon: Icons.playlist_add_check_rounded,
                    collapsible: true,
                    initiallyExpanded: false,
                    trailing: Text(
                      '${app.vodProfiles.length} 个',
                      style: theme.textTheme.labelSmall,
                    ),
                    summary: _ProfileSummary(app: app),
                    child: app.vodProfiles.isEmpty
                        ? EmptyState(
                            icon: Icons.inbox_outlined,
                            title: '还没有配置',
                            message: '导入 TVBox JSON 订阅开始使用',
                            compact: true,
                            action: FilledButton.tonalIcon(
                              onPressed: () => showImportConfigSheet(context),
                              icon: const Icon(Icons.add_rounded),
                              label: const Text('导入订阅'),
                            ),
                          )
                        : Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Wrap(
                                spacing: 4,
                                runSpacing: 4,
                                children: [
                                  TextButton.icon(
                                    onPressed: () => showSiteFavorites(context),
                                    icon: const Icon(Icons.favorite_rounded),
                                    label: const Text('站点收藏夹'),
                                  ),
                                  if (!kIsWeb) ...[
                                    TextButton.icon(
                                      onPressed: () =>
                                          _importLocalJsonFile(context),
                                      icon: const Icon(
                                        Icons.file_open_outlined,
                                        size: 17,
                                      ),
                                      label: Text(
                                        _androidSettingsUi
                                            ? '本地配置目录'
                                            : '本地 JSON',
                                      ),
                                    ),
                                    TextButton.icon(
                                      onPressed: () =>
                                          _importLocalPyFiles(context),
                                      icon: const Icon(
                                        Icons.code_rounded,
                                        size: 17,
                                      ),
                                      label: const Text('本地 PY（可多选）'),
                                    ),
                                    TextButton.icon(
                                      onPressed: () =>
                                          _importLocalPackage(context),
                                      icon: const Icon(
                                        Icons.folder_open_rounded,
                                        size: 17,
                                      ),
                                      label: const Text('本地包'),
                                    ),
                                    TextButton.icon(
                                      onPressed: () => _importLocalPackage(
                                        context,
                                        zip: true,
                                      ),
                                      icon: const Icon(
                                        Icons.archive_outlined,
                                        size: 17,
                                      ),
                                      label: const Text('本地包 ZIP'),
                                    ),
                                    TextButton.icon(
                                      onPressed: () =>
                                          _showProfileHistory(context, app),
                                      icon: const Icon(
                                        Icons.history_rounded,
                                        size: 17,
                                      ),
                                      label: Text(
                                        '订阅历史（${app.profileHistory.length}）',
                                      ),
                                    ),
                                    TextButton.icon(
                                      onPressed: app.vodProfiles.length < 2
                                          ? null
                                          : () => _exportMerged(context),
                                      icon: const Icon(
                                        Icons.merge_rounded,
                                        size: 17,
                                      ),
                                      label: const Text('合并导出'),
                                    ),
                                  ],
                                ],
                              ),
                              const SizedBox(height: 8),
                              for (final profile
                                  in app.standaloneVodProfiles) ...[
                                _ProfileTile(profile: profile, app: app),
                                const SizedBox(height: 8),
                              ],
                              for (final group in app.depotGroups) ...[
                                _DepotGroupTile(group: group, app: app),
                                const SizedBox(height: 8),
                              ],
                            ],
                          ),
                  ),
                  const SizedBox(height: 10),
                  _Section(
                    title: '站点',
                    icon: Icons.dns_rounded,
                    collapsible: true,
                    initiallyExpanded: false,
                    trailing: Text(
                      '${app.usableSites.length} / ${app.config?.sites.length ?? 0} 可用',
                      style: theme.textTheme.labelSmall,
                    ),
                    summary: _SiteSummary(app: app),
                    child: (app.config?.sites.isEmpty ?? true)
                        ? const EmptyState(
                            icon: Icons.source_outlined,
                            title: '没有站点',
                            message: '导入配置后在这里切换站点',
                            compact: true,
                          )
                        : _SiteList(sites: app.config!.sites, app: app),
                  ),
                  const SizedBox(height: 10),
                  _Section(
                    title: 'Kazumi 规则',
                    icon: Icons.auto_awesome_rounded,
                    collapsible: true,
                    initiallyExpanded: false,
                    trailing: Text(
                      '${app.kazumiRules.length} 条',
                      style: theme.textTheme.labelSmall,
                    ),
                    child: app.kazumiRules.isEmpty
                        ? EmptyState(
                            icon: Icons.auto_awesome_outlined,
                            title: '还没有 Kazumi 规则',
                            message: '从官方仓库导入动漫源规则；首页显示每日新番，点开可按片名搜索',
                            compact: true,
                            action: FilledButton.tonalIcon(
                              onPressed: () =>
                                  _importKazumiFromRepo(context, app),
                              icon: const Icon(Icons.cloud_download_outlined),
                              label: const Text('导入官方规则'),
                            ),
                          )
                        : Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Wrap(
                                spacing: 4,
                                runSpacing: 4,
                                children: [
                                  TextButton.icon(
                                    onPressed: () =>
                                        _importKazumiFromRepo(context, app),
                                    icon: const Icon(
                                      Icons.cloud_download_outlined,
                                      size: 17,
                                    ),
                                    label: const Text('导入官方规则'),
                                  ),
                                  if (!kIsWeb)
                                    TextButton.icon(
                                      onPressed: () =>
                                          _importKazumiFile(context, app),
                                      icon: const Icon(
                                        Icons.file_open_outlined,
                                        size: 17,
                                      ),
                                      label: const Text('本地 JSON'),
                                    ),
                                ],
                              ),
                              const SizedBox(height: 6),
                              for (final rule in app.kazumiRules)
                                _KazumiRuleRow(
                                  rule: rule,
                                  onDelete: () =>
                                      _deleteKazumiRule(context, app, rule),
                                ),
                            ],
                          ),
                  ),
                  const SizedBox(height: 10),
                  _Section(
                    title: '直播源',
                    icon: Icons.live_tv_rounded,
                    collapsible: true,
                    initiallyExpanded: false,
                    trailing: Text(
                      '${app.lives.length} 条',
                      style: theme.textTheme.labelSmall,
                    ),
                    summary: _LiveSummary(app: app),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        if (app.liveProfiles.isNotEmpty) ...[
                          Text(
                            '直播订阅',
                            style: theme.textTheme.labelMedium?.copyWith(
                              color: theme.colorScheme.onSurface.withValues(
                                alpha: 0.6,
                              ),
                            ),
                          ),
                          const SizedBox(height: 6),
                          for (final profile in app.liveProfiles) ...[
                            _ProfileTile(
                              profile: profile,
                              app: app,
                              asLive: true,
                            ),
                            const SizedBox(height: 8),
                          ],
                          const SizedBox(height: 2),
                        ],
                        if (!kIsWeb) ...[
                          TextButton.icon(
                            onPressed: () => showImportConfigSheet(context),
                            icon: const Icon(Icons.link_rounded, size: 17),
                            label: const Text('导入直播订阅（M3U / TXT 地址）'),
                          ),
                          TextButton.icon(
                            onPressed: () => _importLocalLive(context),
                            icon: const Icon(
                              Icons.playlist_add_rounded,
                              size: 17,
                            ),
                            label: const Text('导入本地直播源（TXT / M3U）'),
                          ),
                          const SizedBox(height: 6),
                        ],
                        if (app.lives.isEmpty)
                          EmptyState(
                            icon: Icons.live_tv_outlined,
                            title: '当前没有直播源',
                            message: '导入 M3U / TXT 直播订阅，或使用含 lives 的 JSON 订阅',
                            compact: true,
                            action: kIsWeb
                                ? null
                                : TextButton.icon(
                                    onPressed: () => _importLocalLive(context),
                                    icon: const Icon(
                                      Icons.playlist_add_rounded,
                                    ),
                                    label: const Text('导入本地直播源'),
                                  ),
                          )
                        else
                          _LiveSourceList(lives: app.lives, app: app),
                        const SizedBox(height: 14),
                        Divider(
                          height: 1,
                          thickness: 1,
                          color: theme.colorScheme.outlineVariant.withValues(
                            alpha: 0.35,
                          ),
                        ),
                        _ActionRow(
                          icon: Icons.badge_outlined,
                          title: '自定义直播 UA',
                          subtitle: _liveUaSubtitle(app),
                          onTap: () => _editLiveUaPolicy(context, app),
                        ),
                      ],
                    ),
                  ),
                ],
                if (_pageIndex == _accountPage && !kIsWeb) ...[
                  // 这两项只弹窗、没有可展开的子内容，但也必须像其他设置分类
                  // 一样落在卡片里；直接放 ListTile 会变成一条裸露在页面
                  // 背景上的深色长条，和上下卡片之间像被切开。
                  _SettingsCard(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        _ActionRow(
                          icon: Icons.cloud_outlined,
                          title: '网盘账户',
                          subtitle: _driveAccountsSubtitle(app),
                          onTap: () => _openDriveAccounts(context),
                        ),
                        Divider(
                          height: 1,
                          thickness: 1,
                          color: theme.colorScheme.outlineVariant.withValues(
                            alpha: 0.35,
                          ),
                        ),
                        _ActionRow(
                          icon: Icons.folder_shared_outlined,
                          title: 'WebDAV',
                          subtitle: '${app.davService.servers.length} 个服务器',
                          onTap: () => _openDavServers(context),
                        ),
                      ],
                    ),
                  ),
                ],
                if (_pageIndex == _contentPage &&
                    app.activeReport.items.any((e) => e.status != 'OK')) ...[
                  const SizedBox(height: 10),
                  _Section(
                    title: '导入诊断',
                    icon: Icons.healing_rounded,
                    collapsible: true,
                    initiallyExpanded: false,
                    trailing: Text(
                      '${app.activeReport.items.where((e) => e.status != 'OK').length} 条',
                      style: theme.textTheme.labelSmall,
                    ),
                    summary: Text(
                      '有源被降级或跳过（JAR / PUSH 等），点击展开查看原因',
                      style: theme.textTheme.labelSmall?.copyWith(
                        color: theme.colorScheme.onSurface.withValues(
                          alpha: 0.45,
                        ),
                      ),
                    ),
                    child: Column(
                      children: [
                        for (final item in app.activeReport.items.where(
                          (e) => e.status != 'OK',
                        ))
                          Padding(
                            padding: const EdgeInsets.only(bottom: 8),
                            child: Row(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Icon(
                                  item.status == 'SKIP'
                                      ? Icons.remove_circle_outline
                                      : Icons.warning_amber_rounded,
                                  size: 18,
                                  color: item.status == 'SKIP'
                                      ? theme.disabledColor
                                      : theme.colorScheme.error,
                                ),
                                const SizedBox(width: 8),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        '${item.name} · ${item.reason ?? item.status}',
                                        style: theme.textTheme.bodySmall
                                            ?.copyWith(
                                              fontWeight: FontWeight.w700,
                                            ),
                                      ),
                                      Text(
                                        item.message,
                                        style: theme.textTheme.labelSmall
                                            ?.copyWith(
                                              color: theme.colorScheme.onSurface
                                                  .withValues(alpha: 0.70),
                                            ),
                                      ),
                                    ],
                                  ),
                                ),
                              ],
                            ),
                          ),
                      ],
                    ),
                  ),
                ],
                if (_pageIndex == _contentPage) ...[
                  const SizedBox(height: 10),
                  _Section(
                    title: '源审计',
                    icon: Icons.manage_search_rounded,
                    collapsible: true,
                    initiallyExpanded: false,
                    trailing: Text(
                      app.auditingSources
                          ? '${app.auditDone}/${app.auditTotal}'
                          : app.auditResults.isEmpty
                          ? '${app.usableSites.length} 个可用源'
                          : '${app.auditResults.where((e) => !e.ok).length} 个异常',
                      style: theme.textTheme.labelSmall,
                    ),
                    summary: Text(
                      '批量访问每个源的主页，检查条目 / 分类 / 耗时；结果可复制或导出',
                      style: theme.textTheme.labelSmall?.copyWith(
                        color: theme.colorScheme.onSurface.withValues(
                          alpha: 0.45,
                        ),
                      ),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Wrap(
                          spacing: 10,
                          runSpacing: 8,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            FilledButton.tonalIcon(
                              onPressed: app.auditingSources
                                  ? null
                                  : () => app.auditSources(),
                              icon: app.auditingSources
                                  ? const SizedBox(
                                      width: 14,
                                      height: 14,
                                      child: CircularProgressIndicator(
                                        strokeWidth: 2,
                                      ),
                                    )
                                  : const Icon(Icons.play_arrow_rounded),
                              label: Text(
                                app.auditingSources ? '审计中…' : '开始审计',
                              ),
                            ),
                            OutlinedButton.icon(
                              onPressed: app.auditResults.isEmpty
                                  ? null
                                  : () async {
                                      await Clipboard.setData(
                                        ClipboardData(
                                          text: app.auditReportText(),
                                        ),
                                      );
                                      if (!context.mounted) return;
                                      ScaffoldMessenger.of(context)
                                          .showSnackBar(
                                            const SnackBar(
                                              content: Text('审计报告已复制到剪贴板'),
                                            ),
                                          );
                                    },
                              icon: const Icon(Icons.copy_rounded, size: 18),
                              label: const Text('复制报告'),
                            ),
                            OutlinedButton.icon(
                              onPressed: app.auditResults.isEmpty
                                  ? null
                                  : () => _exportAuditReport(app),
                              icon: const Icon(
                                Icons.file_download_outlined,
                                size: 18,
                              ),
                              label: const Text('导出'),
                            ),
                            if (app.auditResults.isNotEmpty)
                              FilterChip(
                                label: const Text('只看异常'),
                                selected: _auditOnlyFailed,
                                onSelected: (value) =>
                                    setState(() => _auditOnlyFailed = value),
                              ),
                          ],
                        ),
                        if (app.auditingSources) ...[
                          const SizedBox(height: 12),
                          LinearProgressIndicator(
                            value: app.auditTotal == 0
                                ? null
                                : app.auditDone / app.auditTotal,
                          ),
                        ],
                        if (app.auditResults.isNotEmpty) ...[
                          const SizedBox(height: 14),
                          for (final health
                              in app.auditResults
                                  .where((e) => !_auditOnlyFailed || !e.ok)
                                  .take(80))
                            Padding(
                              padding: const EdgeInsets.only(bottom: 8),
                              child: Row(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Icon(
                                    health.ok
                                        ? Icons.check_circle_outline_rounded
                                        : Icons.error_outline_rounded,
                                    size: 18,
                                    color: health.ok
                                        ? theme.colorScheme.primary
                                        : theme.colorScheme.error,
                                  ),
                                  const SizedBox(width: 8),
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        Text(
                                          '${health.name} · ${health.statusLabel}'
                                          '${health.elapsedMs > 0 ? ' · ${health.elapsedMs}ms' : ''}',
                                          style: theme.textTheme.bodySmall
                                              ?.copyWith(
                                                fontWeight: FontWeight.w700,
                                              ),
                                        ),
                                        Text(
                                          health.message,
                                          style: theme.textTheme.labelSmall
                                              ?.copyWith(
                                                color: theme
                                                    .colorScheme
                                                    .onSurface
                                                    .withValues(alpha: 0.68),
                                              ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          if (app.auditResults
                                  .where((e) => !_auditOnlyFailed || !e.ok)
                                  .length >
                              80)
                            Text(
                              '仅显示前 80 条，完整结果请导出报告',
                              style: theme.textTheme.labelSmall?.copyWith(
                                color: theme.colorScheme.onSurface.withValues(
                                  alpha: 0.55,
                                ),
                              ),
                            ),
                        ],
                      ],
                    ),
                  ),
                ],
                if (_pageIndex == _contentPage) ...[
                  const SizedBox(height: 10),
                  _Section(
                    title: '源健康',
                    icon: Icons.health_and_safety_outlined,
                    collapsible: true,
                    initiallyExpanded: false,
                    trailing: Text(
                      '${app.coolingSources.length} 个冷却中',
                      style: theme.textTheme.labelSmall,
                    ),
                    summary: Text(
                      '连续失败的源按 15 分钟 / 2 小时 / 24 小时依次冷却；可手动恢复',
                      style: theme.textTheme.labelSmall?.copyWith(
                        color: theme.colorScheme.onSurface.withValues(
                          alpha: 0.45,
                        ),
                      ),
                    ),
                    child: app.coolingSources.isEmpty
                        ? Text(
                            '当前没有冷却中的源',
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: theme.colorScheme.onSurface.withValues(
                                alpha: 0.6,
                              ),
                            ),
                          )
                        : Column(
                            children: [
                              for (final row in app.coolingSources)
                                ListTile(
                                  dense: true,
                                  contentPadding: EdgeInsets.zero,
                                  leading: Icon(
                                    Icons.timer_off_outlined,
                                    size: 20,
                                    color: theme.colorScheme.error,
                                  ),
                                  title: Text(row.site.displayName),
                                  subtitle: Text(
                                    '冷却至 ${TimeOfDay.fromDateTime(row.record.cooldownUntil).format(context)}'
                                    '${row.record.lastError.isEmpty ? '' : ' · ${row.record.lastError}'}',
                                    maxLines: 2,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                  trailing: TextButton(
                                    onPressed: () =>
                                        app.resetSourceHealthOf(row.site),
                                    child: const Text('恢复'),
                                  ),
                                ),
                              Align(
                                alignment: Alignment.centerRight,
                                child: TextButton.icon(
                                  onPressed: () => app.resetSourceHealth(),
                                  icon: const Icon(
                                    Icons.restart_alt_rounded,
                                    size: 18,
                                  ),
                                  label: const Text('全部恢复'),
                                ),
                              ),
                            ],
                          ),
                  ),
                ],
                if (_pageIndex == _playPage) ...[
                  _Section(
                    title: '外观',
                    icon: Icons.palette_outlined,
                    collapsible: true,
                    initiallyExpanded: false,
                    trailing: Text(
                      _themeModeLabel(app.themeMode),
                      style: theme.textTheme.labelSmall,
                    ),
                    summary: _AppearanceSummary(app: app),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        _ThemeModeTabs(
                          value: app.themeMode,
                          onChanged: (mode) => app.setThemeMode(mode),
                        ),
                        const SizedBox(height: 18),
                        Text('主题色', style: theme.textTheme.labelMedium),
                        const SizedBox(height: 10),
                        Wrap(
                          spacing: 12,
                          children: [
                            for (
                              var i = 0;
                              i < AppState.accentPalette.length;
                              i++
                            )
                              _AccentDot(
                                color: AppState.accentPalette[i],
                                selected: app.accentIndex == i,
                                onTap: () => app.setAccentIndex(i),
                              ),
                          ],
                        ),
                        const SizedBox(height: 18),
                        if (NavBarPosition.configurable) ...[
                          Text('导航栏位置', style: theme.textTheme.labelMedium),
                          const SizedBox(height: 8),
                          Wrap(
                            spacing: 8,
                            runSpacing: 8,
                            children: [
                              for (final position in NavBarPosition.values)
                                ChoiceChip(
                                  key: ValueKey(
                                    'nav-position-${position.name}',
                                  ),
                                  avatar: Icon(switch (position) {
                                    NavBarPosition.bottom =>
                                      Icons.border_bottom_rounded,
                                    NavBarPosition.left =>
                                      Icons.border_left_rounded,
                                    NavBarPosition.right =>
                                      Icons.border_right_rounded,
                                  }, size: 18),
                                  showCheckmark: false,
                                  label: Text(position.label),
                                  selected: app.navBarPosition == position,
                                  onSelected: (_) =>
                                      app.setNavBarPosition(position),
                                ),
                            ],
                          ),
                          const SizedBox(height: 12),
                        ],
                        Text('导航栏显示', style: theme.textTheme.labelMedium),
                        const SizedBox(height: 4),
                        Text(
                          isAndroid ||
                                  defaultTargetPlatform == TargetPlatform.iOS
                              ? '自动隐藏后，轻点或上滑底部短条即可展开导航。'
                              : '常驻时为导航栏预留空间。自动隐藏时，鼠标靠近窗口${app.navBarPosition.effective.label}边缘即可唤出。',
                          style: theme.textTheme.labelSmall?.copyWith(
                            color: theme.colorScheme.onSurface.withValues(
                              alpha: 0.55,
                            ),
                          ),
                        ),
                        const SizedBox(height: 8),
                        Wrap(
                          spacing: 8,
                          runSpacing: 8,
                          children: [
                            for (final item in const [
                              (false, '常驻'),
                              (true, '自动隐藏'),
                            ])
                              ChoiceChip(
                                label: Text(item.$2),
                                selected: app.navBarAutoHide == item.$1,
                                onSelected: (_) =>
                                    app.setNavBarAutoHide(item.$1),
                              ),
                          ],
                        ),
                        const SizedBox(height: 12),
                        Text('导航栏大小', style: theme.textTheme.labelMedium),
                        const SizedBox(height: 8),
                        Wrap(
                          spacing: 8,
                          runSpacing: 8,
                          children: [
                            for (final item in const [
                              (0, '紧凑'),
                              (1, '标准'),
                              (2, '较大'),
                              (3, '超大'),
                            ])
                              ChoiceChip(
                                label: Text(item.$2),
                                selected: app.navBarSize == item.$1,
                                onSelected: (_) => app.setNavBarSize(item.$1),
                              ),
                          ],
                        ),
                        const Divider(height: 24),
                        const SizedBox(height: 4),
                        SwitchListTile(
                          contentPadding: EdgeInsets.zero,
                          title: const Text('沉浸观影模式'),
                          subtitle: const Text(
                            '大屏 TV 布局：首页海报轮播、横图卡片、沉浸式详情页（选集自动匹配 B 站/TMDB 剧照）；播放器保持不变',
                          ),
                          value: app.playerSettings.immersiveMode,
                          onChanged: (value) async {
                            // 先显式还原窗口，再切回普通布局；只依赖外壳
                            // dispose 时退出全屏，Windows 上会偶发残留全屏。
                            if (!value) await exitImmersiveFullscreen();
                            await app.setPlayerSettings(
                              app.playerSettings.copyWith(immersiveMode: value),
                            );
                            if (context.mounted) {
                              _settingsSnack(
                                context,
                                value ? '已开启沉浸观影模式' : '已退出沉浸观影模式',
                              );
                            }
                          },
                        ),
                        if (app.playerSettings.immersiveMode) ...[
                          const SizedBox(height: 2),
                          Text('沉浸模式字号', style: theme.textTheme.labelMedium),
                          const SizedBox(height: 4),
                          Text(
                            '只影响沉浸观影的首页、搜索、直播、历史、收藏与详情页，播放器保持不变',
                            style: theme.textTheme.labelSmall?.copyWith(
                              color: theme.colorScheme.onSurface.withValues(
                                alpha: 0.55,
                              ),
                            ),
                          ),
                          const SizedBox(height: 8),
                          Wrap(
                            spacing: 8,
                            runSpacing: 8,
                            children: [
                              for (final item in const [
                                (1.0, '标准'),
                                (1.1, '大'),
                                (1.2, '特大'),
                              ])
                                ChoiceChip(
                                  label: Text(item.$2),
                                  selected:
                                      (app.playerSettings.immersiveFontScale -
                                              item.$1)
                                          .abs() <
                                      0.01,
                                  onSelected: (_) async {
                                    await app.setPlayerSettings(
                                      app.playerSettings.copyWith(
                                        immersiveFontScale: item.$1,
                                      ),
                                    );
                                    if (context.mounted) {
                                      _settingsSnack(
                                        context,
                                        '沉浸模式字号：${item.$2}',
                                      );
                                    }
                                  },
                                ),
                            ],
                          ),
                        ],
                        SwitchListTile(
                          contentPadding: EdgeInsets.zero,
                          title: const Text('首页台词轮换'),
                          subtitle: const Text(
                            '首页顶部每 30 秒轮换一句影视台词，点击可按片名搜索；关闭后连 LOGO 与档案名一起收起，导入按钮下移到「N 个可用站点」那一行',
                          ),
                          value: app.showMovieQuotes,
                          onChanged: (value) => app.setShowMovieQuotes(value),
                        ),
                        // 只有 Windows / Linux 桌面能另开窗口；其余平台不给一个按了没反应的开关。
                        if (supportsStandalonePlayerWindow)
                          SwitchListTile(
                            contentPadding: EdgeInsets.zero,
                            title: const Text('内置播放器独立窗口'),
                            subtitle: Text(
                              '在软件主界面之外打开独立播放器窗口，主界面保持可见；'
                              '关闭则像现在一样在软件主界面内播放'
                              '${app.playerSettings.immersiveMode && app.playerSettings.popOutPlayer ? '（沉浸观影模式下暂停生效，退出后自动恢复）' : ''}',
                            ),
                            value: app.playerSettings.popOutPlayer,
                            onChanged: (value) async {
                              await app.setPlayerSettings(
                                app.playerSettings.copyWith(
                                  popOutPlayer: value,
                                ),
                              );
                              if (!context.mounted) return;
                              final paused =
                                  value && app.playerSettings.immersiveMode;
                              _settingsSnack(
                                context,
                                !value
                                    ? '内置播放器已改为嵌入主界面'
                                    : paused
                                    ? '已开启：沉浸观影模式下暂停生效，退出后自动恢复'
                                    : '内置播放器将以独立窗口打开',
                              );
                            },
                          ),
                        _ActionRow(
                          icon: Icons.image_outlined,
                          title: 'TMDB 封面',
                          subtitle: _tmdbCredentialLabel(
                            app.playerSettings.tmdbApiKey,
                            app.playerSettings.tmdbReadToken,
                          ),
                          onTap: () => _openArtworkSettings(context, app),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 10),
                  _Section(
                    title: '界面与首页',
                    icon: Icons.dashboard_customize_outlined,
                    collapsible: true,
                    initiallyExpanded: false,
                    trailing: Text(
                      app.playerSettings.immersiveMode ? '沉浸观影' : '标准布局',
                      style: theme.textTheme.labelSmall,
                    ),
                    summary: Text(
                      '沉浸观影：${app.playerSettings.immersiveMode ? '开' : '关'}'
                      ' · 台词轮换：${app.showMovieQuotes ? '开' : '关'}'
                      ' · 每行 ${app.homeColumns == 0 ? '自动' : '${app.homeColumns} 个'}',
                      style: theme.textTheme.labelSmall?.copyWith(
                        color: theme.colorScheme.onSurface.withValues(
                          alpha: 0.45,
                        ),
                      ),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const SizedBox(height: 4),
                        Text('分类浏览方式', style: theme.textTheme.labelMedium),
                        const SizedBox(height: 4),
                        Text(
                          '换页：底部上一页 / 下一页；瀑布：滑到底自动加载下一页',
                          style: theme.textTheme.labelSmall?.copyWith(
                            color: theme.colorScheme.onSurface.withValues(
                              alpha: 0.55,
                            ),
                          ),
                        ),
                        const SizedBox(height: 8),
                        Wrap(
                          spacing: 8,
                          runSpacing: 8,
                          children: [
                            for (final item in const [(0, '换页'), (1, '瀑布')])
                              ChoiceChip(
                                label: Text(item.$2),
                                selected: app.homeBrowseMode == item.$1,
                                onSelected: (_) =>
                                    app.setHomeBrowseMode(item.$1),
                              ),
                          ],
                        ),
                        const SizedBox(height: 18),
                        Text('首页每行封面', style: theme.textTheme.labelMedium),
                        const SizedBox(height: 4),
                        Text(
                          '默认窗口大小下一行显示几个封面；自动 = 随窗口宽度排列',
                          style: theme.textTheme.labelSmall?.copyWith(
                            color: theme.colorScheme.onSurface.withValues(
                              alpha: 0.55,
                            ),
                          ),
                        ),
                        const SizedBox(height: 8),
                        Wrap(
                          spacing: 8,
                          runSpacing: 8,
                          children: [
                            for (final item in const [
                              (0, '自动'),
                              (4, '4 个'),
                              (5, '5 个'),
                              (6, '6 个'),
                              (7, '7 个'),
                              (8, '8 个'),
                            ])
                              ChoiceChip(
                                label: Text(item.$2),
                                selected: app.homeColumns == item.$1,
                                onSelected: (_) => app.setHomeColumns(item.$1),
                              ),
                          ],
                        ),
                        const SizedBox(height: 18),
                        Text('直播页布局', style: theme.textTheme.labelMedium),
                        const SizedBox(height: 4),
                        Text(
                          '网格：一行显示多个频道；平铺：一行一个频道，长标题最多显示两行',
                          style: theme.textTheme.labelSmall?.copyWith(
                            color: theme.colorScheme.onSurface.withValues(
                              alpha: 0.55,
                            ),
                          ),
                        ),
                        const SizedBox(height: 8),
                        Wrap(
                          spacing: 8,
                          runSpacing: 8,
                          children: [
                            for (final item in const [(0, '网格'), (1, '平铺')])
                              ChoiceChip(
                                label: Text(item.$2),
                                selected: app.liveLayoutMode == item.$1,
                                onSelected: (_) =>
                                    app.setLiveLayoutMode(item.$1),
                              ),
                          ],
                        ),
                        if (supportsAppWindowSize) ...[
                          const SizedBox(height: 18),
                          Text('窗口尺寸', style: theme.textTheme.labelMedium),
                          const SizedBox(height: 4),
                          Text(
                            app.rememberedWindowSize == null
                                ? '未记忆：启动时按显示器比例自动计算'
                                : '已记忆 ${app.rememberedWindowSize!.width.round()} × '
                                      '${app.rememberedWindowSize!.height.round()}，'
                                      '下次启动使用',
                            style: theme.textTheme.labelSmall?.copyWith(
                              color: theme.colorScheme.onSurface.withValues(
                                alpha: 0.55,
                              ),
                            ),
                          ),
                          const SizedBox(height: 8),
                          Wrap(
                            spacing: 8,
                            runSpacing: 8,
                            crossAxisAlignment: WrapCrossAlignment.center,
                            children: [
                              FilledButton.tonalIcon(
                                onPressed: () async {
                                  final size = await currentAppWindowSize();
                                  if (size == null) return;
                                  await app.setRememberedWindowSize(size);
                                  if (!context.mounted) return;
                                  ScaffoldMessenger.of(context).showSnackBar(
                                    SnackBar(
                                      content: Text(
                                        '已记住窗口尺寸 '
                                        '${size.width.round()} × '
                                        '${size.height.round()}',
                                      ),
                                    ),
                                  );
                                },
                                icon: const Icon(Icons.aspect_ratio_rounded),
                                label: const Text('记住当前窗口尺寸'),
                              ),
                              if (app.rememberedWindowSize != null)
                                TextButton(
                                  onPressed: () =>
                                      app.setRememberedWindowSize(null),
                                  child: const Text('恢复默认'),
                                ),
                            ],
                          ),
                        ],
                      ],
                    ),
                  ),
                  const SizedBox(height: 10),
                  _Section(
                    key: _playSectionKey,
                    title: '播放行为',
                    icon: Icons.play_circle_outline_rounded,
                    collapsible: true,
                    initiallyExpanded: false,
                    trailing: Text(
                      '连播 ${app.playerSettings.autoPlayNext ? '开' : '关'}'
                      ' · 换线 ${app.playerSettings.autoSwitchLine ? '开' : '关'}',
                      style: theme.textTheme.labelSmall,
                    ),
                    summary: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        _PlaySummary(app: app),
                        _HoldRateSelector(app: app),
                      ],
                    ),
                    child: Column(
                      children: [
                        _HoldRateSelector(app: app),
                        SwitchListTile.adaptive(
                          value: app.playerSettings.autoPlayNext,
                          onChanged: (v) => app.setPlayerSettings(
                            app.playerSettings.copyWith(autoPlayNext: v),
                          ),
                          title: const Text('自动连播下一集'),
                          subtitle: const Text('当前集播放结束后自动切换'),
                          contentPadding: EdgeInsets.zero,
                        ),
                        SwitchListTile.adaptive(
                          value: app.playerSettings.autoLandscape,
                          onChanged: (v) => app.setPlayerSettings(
                            app.playerSettings.copyWith(autoLandscape: v),
                          ),
                          title: const Text('播放时自动横屏'),
                          subtitle: const Text('移动端进入播放器自动横屏并隐藏系统栏'),
                          contentPadding: EdgeInsets.zero,
                        ),
                        SwitchListTile.adaptive(
                          value: app.playerSettings.autoSwitchLine,
                          onChanged: (v) => app.setPlayerSettings(
                            app.playerSettings.copyWith(autoSwitchLine: v),
                          ),
                          title: const Text('自动换线路'),
                          subtitle: const Text(
                            '当前线路播放失败时自动尝试下一条线路；'
                            '本源线路都失败后再搜索其他源的相同片名',
                          ),
                          contentPadding: EdgeInsets.zero,
                        ),
                        SwitchListTile.adaptive(
                          value: app.playerSettings.rememberProgress,
                          onChanged: (v) => app.setPlayerSettings(
                            app.playerSettings.copyWith(rememberProgress: v),
                          ),
                          title: const Text('记住播放进度'),
                          subtitle: const Text('退出播放器时保存进度，下次继续'),
                          contentPadding: EdgeInsets.zero,
                        ),
                        if (AudioLoudnessProcessor.supported)
                          SwitchListTile.adaptive(
                            value: app.playerSettings.audioNormalize,
                            onChanged: (v) => app.setPlayerSettings(
                              app.playerSettings.copyWith(audioNormalize: v),
                            ),
                            title: const Text('音量标准化与峰值保护'),
                            subtitle: Text(
                              '仅内置播放器：统一到 '
                              '${AudioLoudnessProcessor.targetLabel}，默认关闭；'
                              '关闭后恢复原始输出，不改变用户音量/静音',
                            ),
                            contentPadding: EdgeInsets.zero,
                          ),
                        SwitchListTile.adaptive(
                          value: app.playerSettings.miniWindowDragAnywhere,
                          onChanged: (v) => app.setPlayerSettings(
                            app.playerSettings.copyWith(
                              miniWindowDragAnywhere: v,
                            ),
                          ),
                          title: const Text('允许拖动小窗'),
                          subtitle: const Text('小窗模式下按住画面即可拖动窗口；关闭时只有顶栏能拖'),
                          contentPadding: EdgeInsets.zero,
                        ),
                        ListTile(
                          contentPadding: EdgeInsets.zero,
                          title: const Text('历史保留条数'),
                          subtitle: const Text('超出后按更新时间淘汰最旧记录（30–500）'),
                          trailing: DropdownButton<int>(
                            value: app.playerSettings.historyLimit,
                            underline: const SizedBox.shrink(),
                            items: [
                              for (final value in ({
                                30,
                                50,
                                100,
                                200,
                                300,
                                500,
                                app.playerSettings.historyLimit,
                              }.toList()..sort()))
                                DropdownMenuItem(
                                  value: value,
                                  child: Text('$value 条'),
                                ),
                            ],
                            onChanged: (value) {
                              if (value == null) return;
                              app.setPlayerSettings(
                                app.playerSettings.copyWith(
                                  historyLimit: value,
                                ),
                              );
                            },
                          ),
                        ),
                        SwitchListTile.adaptive(
                          value: app.playerSettings.doubleTapPlayback,
                          onChanged: (v) => app.setPlayerSettings(
                            app.playerSettings.copyWith(doubleTapPlayback: v),
                          ),
                          title: const Text('双击画面暂停或继续'),
                          subtitle: const Text('适用于内置点播播放器，关闭时双击切换全屏'),
                          contentPadding: EdgeInsets.zero,
                        ),
                        SwitchListTile.adaptive(
                          value: app.playerSettings.chromeOnMouseMove,
                          onChanged: (v) => app.setPlayerSettings(
                            app.playerSettings.copyWith(chromeOnMouseMove: v),
                          ),
                          title: const Text('鼠标移动唤出控制栏'),
                          subtitle: const Text(
                            '移动鼠标就显示顶栏 / 底栏，静止几秒后自动收起；'
                            '关闭后需要单击画面才唤出',
                          ),
                          contentPadding: EdgeInsets.zero,
                        ),
                        SwitchListTile.adaptive(
                          value: app.playerSettings.m3u8Purify,
                          onChanged: (v) => app.setPlayerSettings(
                            app.playerSettings.copyWith(m3u8Purify: v),
                          ),
                          title: const Text('m3u8 去广告'),
                          subtitle: const Text('点播清单播放前清洗广告分段（启发式，默认关）'),
                          contentPadding: EdgeInsets.zero,
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 16),
                  if (!kIsWeb &&
                      (defaultTargetPlatform == TargetPlatform.windows ||
                          defaultTargetPlatform == TargetPlatform.linux)) ...[
                    _Section(
                      title: '视频渲染',
                      icon: Icons.display_settings_rounded,
                      summary: Text(
                        '${defaultTargetPlatform == TargetPlatform.linux ? app.playerSettings.windowsRender.linuxDecoder.label : app.playerSettings.windowsRender.decoder.label}'
                        ' · ${app.playerSettings.windowsRender.limit.label}',
                        style: theme.textTheme.labelSmall,
                      ),
                      child: _WindowsRenderSettings(
                        value: app.playerSettings.windowsRender,
                        update: (v) => app.setPlayerSettings(
                          app.playerSettings.copyWith(windowsRender: v),
                        ),
                      ),
                    ),
                    const SizedBox(height: 16),
                  ],
                  // 解码内核只在 Android 有实际作用：桌面端固定走 FFmpeg/libmdk，
                  // 没有 ExoPlayer 可回落，player_page._ensureFvp() 在非 Android
                  // 直接 return，这个开关点了也不生效。
                  if (!kIsWeb &&
                      defaultTargetPlatform == TargetPlatform.android) ...[
                    _Section(
                      title: '解码内核',
                      icon: Icons.memory_rounded,
                      collapsible: true,
                      initiallyExpanded: false,
                      trailing: Text(
                        app.playerSettings.useFfmpeg
                            ? 'FFmpeg/libmdk'
                            : '系统 ExoPlayer',
                        style: theme.textTheme.labelSmall,
                      ),
                      summary: Text(
                        app.playerSettings.useFfmpeg
                            ? '已启用 FFmpeg/libmdk 解码，兼容更多编码'
                            : '使用系统 ExoPlayer；如部分源放不动可开启',
                        style: theme.textTheme.labelSmall?.copyWith(
                          color: theme.colorScheme.onSurface.withValues(
                            alpha: 0.45,
                          ),
                        ),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          SwitchListTile.adaptive(
                            value: app.playerSettings.useFfmpeg,
                            onChanged: (v) => app.setPlayerSettings(
                              app.playerSettings.copyWith(useFfmpeg: v),
                            ),
                            title: const Text('FFmpeg 解码内核'),
                            subtitle: const Text(
                              '安卓端用 FFmpeg/libmdk 解码，兼容更多编码与封装；'
                              '关闭回落系统 ExoPlayer。开启后重开播放器即生效，'
                              '彻底关闭建议重启 App',
                            ),
                            secondary: const SizedBox(width: 20),
                            contentPadding: EdgeInsets.zero,
                          ),
                          const SizedBox(height: 10),
                          Text(
                            '提示：若某源用系统播放器放不动，可开启本项；'
                            '若开启后画面异常或闪退，关掉即回落系统播放器。',
                            style: theme.textTheme.labelSmall?.copyWith(
                              color: theme.colorScheme.onSurface.withValues(
                                alpha: 0.5,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 16),
                  ],
                  _Section(
                    title: '缓冲与缓存',
                    icon: Icons.speed_rounded,
                    collapsible: true,
                    initiallyExpanded: false,
                    trailing: Text(
                      app.playerSettings.streamCache ? '边播边缓存' : '不缓存',
                      style: theme.textTheme.labelSmall,
                    ),
                    summary: Text(
                      '预缓冲 ${app.playerSettings.bufferMinSec.toStringAsFixed(1)}s'
                      ' · 最大 ${app.playerSettings.bufferMaxSec.toStringAsFixed(0)}s'
                      ' · 缓存 ${app.playerSettings.streamCache ? '${app.playerSettings.streamCacheMb}MB' : '关'}',
                      style: theme.textTheme.labelSmall?.copyWith(
                        color: theme.colorScheme.onSurface.withValues(
                          alpha: 0.45,
                        ),
                      ),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        _ActionRow(
                          icon: Icons.memory_rounded,
                          title: '播放缓冲',
                          subtitle:
                              '起播预缓冲 '
                              '${app.playerSettings.bufferMinSec.toStringAsFixed(1)}s · '
                              '最大缓冲 '
                              '${app.playerSettings.bufferMaxSec.toStringAsFixed(0)}s',
                          onTap: () => _editBufferSettings(context, app),
                        ),
                        SwitchListTile.adaptive(
                          value: app.playerSettings.streamCache,
                          onChanged: (v) => app.setPlayerSettings(
                            app.playerSettings.copyWith(streamCache: v),
                          ),
                          title: const Text('边播边缓存'),
                          subtitle: const Text(
                            '按播放进度分块缓存，回看时优先读盘。大视频也无需一次存下整片。',
                          ),
                          contentPadding: EdgeInsets.zero,
                        ),
                        _ActionRow(
                          icon: Icons.sd_storage_outlined,
                          title: '缓存容量上限',
                          subtitle:
                              '${app.playerSettings.streamCacheMb} MB'
                              '（与下一集预加载共用，满后自动清理最久未用的缓存）',
                          onTap: () => _pickStreamCacheSize(context, app),
                        ),
                        _ActionRow(
                          icon: Icons.cleaning_services_outlined,
                          title: '清空播放缓存',
                          subtitle: '只清理边播缓存目录，不影响收藏 / 历史 / 订阅',
                          onTap: () => _clearStreamCache(context),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 10),
                  _Section(
                    title: '画面与播放器',
                    icon: Icons.aspect_ratio_rounded,
                    collapsible: true,
                    initiallyExpanded: false,
                    trailing: Text(
                      playerFitLabel(app.playerSettings.fit),
                      style: theme.textTheme.labelSmall,
                    ),
                    summary: Text(
                      '${playerFitLabel(app.playerSettings.fit)}'
                      ' · ${_defaultPlayerLabel(app)}',
                      style: theme.textTheme.labelSmall?.copyWith(
                        color: theme.colorScheme.onSurface.withValues(
                          alpha: 0.45,
                        ),
                      ),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        _ActionRow(
                          icon: Icons.aspect_ratio_rounded,
                          title: '画面比例',
                          subtitle: playerFitLabel(app.playerSettings.fit),
                          onTap: () => _pickPlayerFit(context, app),
                        ),
                        if (!kIsWeb &&
                            (defaultTargetPlatform == TargetPlatform.windows ||
                                defaultTargetPlatform ==
                                    TargetPlatform.linux)) ...[
                          _ActionRow(
                            icon: Icons.play_circle_outline_rounded,
                            title: '默认播放器',
                            subtitle: _defaultPlayerLabel(app),
                            onTap: () => _pickDefaultPlayer(context, app),
                          ),
                          _ActionRow(
                            icon: Icons.open_in_new_rounded,
                            title: '自定义第三方播放器',
                            subtitle: app.playerSettings.externalPlayers.isEmpty
                                ? '未添加；可直接选择播放器 exe，无需安装识别'
                                : '已添加 ${app.playerSettings.externalPlayers.length} 个播放器',
                            onTap: () => _editExternalPlayers(context),
                          ),
                        ],
                      ],
                    ),
                  ),
                  const SizedBox(height: 10),
                  _Section(
                    title: '下载与网盘',
                    icon: Icons.cloud_download_outlined,
                    collapsible: true,
                    initiallyExpanded: false,
                    trailing: Text(
                      app.xunleiAccount.loggedIn ? '迅雷已登录' : '只用 aria2',
                      style: theme.textTheme.labelSmall,
                    ),
                    summary: Text(
                      '迅雷云盘：${app.xunleiAccount.loggedIn ? app.xunleiAccount.displayName : '未登录'}'
                      ' · 下载 ${app.videoDownloads.records.length} 个'
                      ' · 磁力目录：${app.playerSettings.magnetDownloadDir.isEmpty ? '默认' : '自定义'}',
                      style: theme.textTheme.labelSmall?.copyWith(
                        color: theme.colorScheme.onSurface.withValues(
                          alpha: 0.45,
                        ),
                      ),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        _ActionRow(
                          icon: Icons.download_done_rounded,
                          title: '下载管理',
                          subtitle:
                              '播放器下载的视频与边播缓存；'
                              '支持暂停 / 继续 / 删除，也可只清记录、保留文件',
                          onTap: () => Navigator.of(context).push(
                            MaterialPageRoute<void>(
                              builder: (_) => VideoDownloadsPage(
                                cache: LocalRelay.instance.streamCache,
                                identityForEntry: (entry) =>
                                    cacheEntryDownloadIdentity(
                                      memberId: app.activeViewerId.value,
                                      subscriptionId: app.activeProfileId ?? '',
                                      cacheKey: entry.key,
                                    ),
                                titleForEntry: cacheEntryDownloadTitle,
                              ),
                            ),
                          ),
                        ),
                        _ActionRow(
                          icon: Icons.cloud_download_outlined,
                          title: '迅雷云盘',
                          subtitle: app.xunleiAccount.loggedIn
                              ? '${app.xunleiAccount.displayName} · '
                                    '磁力优先走云端离线下载'
                              : '未登录；支持账号密码（含短信验证）或刷新令牌',
                          onTap: () => _editXunlei(context, app),
                        ),
                        SwitchListTile.adaptive(
                          value: app.xunleiAccount.enabled,
                          onChanged: app.xunleiAccount.loggedIn
                              ? (v) => app.setXunleiEnabled(v)
                              : null,
                          title: const Text('磁力优先使用迅雷云盘'),
                          subtitle: const Text(
                            '先提交到迅雷云盘离线下载，云端完成后播放；'
                            '未登录、关闭或失败时自动回退 aria2',
                          ),
                          contentPadding: EdgeInsets.zero,
                        ),
                        _ActionRow(
                          icon: Icons.folder_open_rounded,
                          title: '磁力下载位置',
                          subtitle: app.playerSettings.magnetDownloadDir.isEmpty
                              ? '默认：应用数据目录/bt（点击自定义）'
                              : app.playerSettings.magnetDownloadDir,
                          onTap: () => _pickMagnetDownloadDir(context, app),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 10),
                  _Section(
                    title: '协同与媒体',
                    icon: Icons.hub_outlined,
                    collapsible: true,
                    initiallyExpanded: false,
                    summary: Text(
                      '多端同步：${app.syncSettings.lastSyncAt > 0 ? '已同步过' : '未同步'}'
                      ' · 媒体服务器：${app.mediaServers.servers.length} 个'
                      ' · 本地目录：${app.localMedia.dirs.length} 个',
                      style: theme.textTheme.labelSmall?.copyWith(
                        color: theme.colorScheme.onSurface.withValues(
                          alpha: 0.45,
                        ),
                      ),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        _ActionRow(
                          icon: Icons.sync_rounded,
                          title: '多端同步',
                          subtitle: app.lanServer.running
                              ? '局域网服务已开启（端口 ${app.lanServer.port}）'
                              : 'WebDAV / 局域网同步历史、收藏与片头片尾',
                          onTap: () => Navigator.of(context).push(
                            MaterialPageRoute<void>(
                              builder: (_) => const SyncPage(),
                            ),
                          ),
                        ),
                        _ActionRow(
                          icon: Icons.download_outlined,
                          title: '下载管理',
                          subtitle: app.downloadManager.available
                              ? 'aria2 · ${app.downloadManager.tasks.length} 个任务'
                              : '浏览器版不支持 aria2 下载',
                          onTap: app.downloadManager.available
                              ? () => Navigator.of(context).push(
                                  MaterialPageRoute<void>(
                                    builder: (_) => const DownloadsPage(),
                                  ),
                                )
                              : null,
                        ),
                        _ActionRow(
                          icon: Icons.video_library_outlined,
                          title: '媒体库',
                          subtitle:
                              'Emby / Jellyfin · 本地视频'
                              '${app.mediaServers.servers.isEmpty ? '（未配置服务器）' : ''}',
                          onTap: () => Navigator.of(context).push(
                            MaterialPageRoute<void>(
                              builder: (_) => const MediaLibraryPage(),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 10),
                  _Section(
                    title: '网络',
                    icon: Icons.vpn_lock_outlined,
                    collapsible: true,
                    initiallyExpanded: false,
                    trailing: Text(
                      app.proxy.valid
                          ? '手动代理'
                          : (app.proxy.followSystem ? '跟随系统' : '直连'),
                      style: theme.textTheme.labelSmall,
                    ),
                    summary: Text(
                      ProxyRuntime.instance.summary,
                      style: theme.textTheme.labelSmall?.copyWith(
                        color: theme.colorScheme.onSurface.withValues(
                          alpha: 0.45,
                        ),
                      ),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        _ActionRow(
                          icon: Icons.vpn_lock_outlined,
                          title: '网络代理',
                          // 显示实际生效的上游：跟随系统代理时能看到解析到的地址。
                          subtitle: ProxyRuntime.instance.summary,
                          onTap: () => _editProxy(context),
                        ),
                      ],
                    ),
                  ),

                  const SizedBox(height: 10),
                  _Section(
                    title: '字幕与弹幕',
                    icon: Icons.subtitles_outlined,
                    collapsible: true,
                    initiallyExpanded: false,
                    trailing: Text(
                      app.danmakuSettings.enabled ? '弹幕默认开' : '弹幕默认关',
                      style: theme.textTheme.labelSmall,
                    ),
                    summary: Text(
                      '弹幕：${app.danmakuSettings.enabled ? '开' : '关'}'
                      ' · 字号 ${app.danmakuSettings.fontSize.toStringAsFixed(0)}'
                      ' · assrt：${app.assrtToken.isEmpty ? '未配置' : '已配置'}',
                      style: theme.textTheme.labelSmall?.copyWith(
                        color: theme.colorScheme.onSurface.withValues(
                          alpha: 0.45,
                        ),
                      ),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        _ActionRow(
                          icon: Icons.subtitles_outlined,
                          title: 'assrt 字幕 token',
                          subtitle: app.assrtToken.isEmpty
                              ? '未配置（SubtitleCat 免 token，仍可在线搜字幕）'
                              : '已配置（在线字幕会同时查 assrt 与 SubtitleCat）',
                          onTap: () => _editAssrtToken(context),
                        ),
                        _ActionRow(
                          icon: Icons.link_rounded,
                          title: '自定义字幕 API',
                          subtitle: app.customSubtitleApis.trim().isEmpty
                              ? '未配置；支持返回 JSON 列表或字幕文件的 URL 模板'
                              : '已配置 ${_customLineCount(app.customSubtitleApis)} 个接口',
                          onTap: () => _editSubtitleApis(context),
                        ),
                        SwitchListTile.adaptive(
                          value: app.danmakuSettings.enabled,
                          onChanged: (v) => app.setDanmakuSettings(
                            app.danmakuSettings.copyWith(enabled: v),
                          ),
                          title: const Text('默认开启弹幕'),
                          subtitle: const Text('优先使用已启用接口；未命中会自动扩大搜索'),
                          contentPadding: EdgeInsets.zero,
                        ),
                        _ActionRow(
                          icon: Icons.chat_bubble_outline_rounded,
                          title: '弹幕样式',
                          subtitle:
                              '字号 ${app.danmakuSettings.fontSize.toStringAsFixed(0)} · '
                              '${(app.danmakuSettings.regionRatio * 100).round()}% 屏 · '
                              '透明度 ${(app.danmakuSettings.opacity * 100).round()}% · '
                              '速度 ${app.danmakuSettings.speed.round()} · '
                              '偏移 ${app.danmakuSettings.offset.toStringAsFixed(1)}s'
                              '${app.danmakuSettings.blockWords.isEmpty ? '' : ' · 屏蔽 ${app.danmakuSettings.blockWords.length} 词'}',
                          onTap: () => _editDanmakuStyle(context),
                        ),
                        _ActionRow(
                          icon: Icons.travel_explore_rounded,
                          title: '弹幕接口',
                          subtitle: _danmakuEndpointsSubtitle(
                            app.danmakuSettings,
                          ),
                          onTap: () => _editDanmakuEndpoints(context),
                        ),
                      ],
                    ),
                  ),
                  if (isWindows || isAndroid) ...[
                    const SizedBox(height: 16),
                    _Section(
                      title: '运行时组件',
                      icon: Icons.memory_rounded,
                      collapsible: true,
                      initiallyExpanded: false,
                      trailing: Text(
                        isWindows
                            ? 'MPV / 字体可选 · Python / JVM / 加固壳已内置'
                            : 'Python（内置）',
                        style: theme.textTheme.labelSmall,
                      ),
                      summary: Text(
                        isWindows
                            ? 'Python / JVM / 加固壳随包内置；MPV 与标题字体仍可按需下载'
                            : 'Python 3.12 随 APK 内置，PY 蜘蛛源可直接使用',
                        style: theme.textTheme.labelSmall?.copyWith(
                          color: theme.colorScheme.onSurface.withValues(
                            alpha: 0.45,
                          ),
                        ),
                      ),
                      child: Column(
                        children: [
                          if (isWindows) ...[
                            const _MpvExtensionTile(),
                            const Divider(height: 24),
                          ],
                          _PythonRuntimeTile(),
                          if (isWindows) ...[
                            const Divider(height: 24),
                            _JvmRuntimeTile(),
                            const Divider(height: 24),
                            _ArmBridgeTile(),
                            const Divider(height: 24),
                            AnimatedBuilder(
                              animation: HeroFontService.instance,
                              builder: (context, _) => _ActionRow(
                                icon: Icons.font_download_outlined,
                                title: '沉浸标题字体',
                                subtitle: HeroFontService.instance.supported
                                    ? '已安装 '
                                          '${HeroFontService.instance.installedCount}/'
                                          '${heroFontPacks.length} 个字体包'
                                          ' · 按地区与类型自动匹配'
                                    : '当前平台不支持运行时字体扩展',
                                onTap: HeroFontService.instance.supported
                                    ? () => _openHeroFonts(context)
                                    : null,
                              ),
                            ),
                            const Divider(height: 24),
                            _ActionRow(
                              icon: Icons.extension_outlined,
                              title: '网盘下载支持库',
                              subtitle: '在浏览器中打开 123 云盘分享页（提取码 Misa）',
                              onTap: () => launchUrl(
                                Uri.parse(
                                  'https://1824896562.share.123pan.cn/123pan/syh2jv-j1p6h?pwd=Misa#',
                                ),
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                  ],
                ],
                if (_pageIndex == _accountPage) ...[
                  if (!kIsWeb) const SizedBox(height: 16),
                  _Section(
                    title: '数据',
                    icon: Icons.storage_rounded,
                    collapsible: true,
                    initiallyExpanded: false,
                    summary: _DataSummary(app: app),
                    child: Column(
                      children: [
                        if (!kIsWeb) ...[
                          _ActionRow(
                            icon: Icons.family_restroom_rounded,
                            title: '家庭档案',
                            subtitle: '成员、儿童限制、切换与按成员备份',
                            onTap: () => openFamilyProfilesPage(context),
                          ),
                          _ActionRow(
                            icon: Icons.insights_rounded,
                            title: '年度观看报告',
                            subtitle: '实际播放时长、观看天数与作品分布（按成员隔离）',
                            onTap: () => openViewingStatsPage(context),
                          ),
                          _ActionRow(
                            icon: Icons.backup_outlined,
                            title: '导出设置备份',
                            subtitle: '订阅、收藏、历史、播放设置与网盘 Cookie（备份文件为明文）',
                            onTap: () => _exportBackup(context),
                          ),
                          _ActionRow(
                            icon: Icons.settings_backup_restore_rounded,
                            title: '导入设置备份',
                            subtitle: '支持 MisaTV 备份与旧版 Win-Box 备份',
                            onTap: () => _restoreBackup(context),
                          ),
                          _ActionRow(
                            icon: Icons.monitor_heart_outlined,
                            title: '近期线路质量',
                            subtitle: '本次运行内最近线路样本；按成员隔离，仅当前窗口',
                            onTap: () => showRecentLineStatsDialog(
                              context,
                              memberKey: app.activeMemberKey,
                            ),
                          ),
                          const Divider(height: 24),
                          _ActionRow(
                            icon: Icons.content_cut_rounded,
                            title: '导出片头片尾',
                            subtitle:
                                '${app.skipSegments.length} 条记录（JSON，可分享给其他设备）',
                            onTap: app.skipSegments.isEmpty
                                ? null
                                : () => _exportSkipSegments(app),
                          ),
                          _ActionRow(
                            icon: Icons.file_download_outlined,
                            title: '导入片头片尾',
                            subtitle: '合并 JSON 记录；同键以导入文件为准',
                            onTap: () => _importSkipSegments(app),
                          ),
                          _ActionRow(
                            icon: Icons.clear_all_rounded,
                            title: '清空片头片尾',
                            subtitle: '${app.skipSegments.length} 条记录',
                            onTap: app.skipSegments.isEmpty
                                ? null
                                : () async {
                                    final ok = await _confirm(
                                      context,
                                      '清空全部片头片尾记录？',
                                      '此操作不可恢复',
                                    );
                                    if (ok == true) {
                                      await app.clearSkipSegments();
                                    }
                                  },
                          ),
                          const Divider(height: 24),
                        ],
                        _ActionRow(
                          icon: Icons.history_rounded,
                          title: '清空观看历史',
                          subtitle: '${app.history.length} 条记录',
                          onTap: app.history.isEmpty
                              ? null
                              : () async {
                                  final ok = await _confirm(
                                    context,
                                    '清空全部观看历史？',
                                    '此操作不可恢复',
                                  );
                                  if (ok == true) await app.clearHistory();
                                },
                        ),
                        _ActionRow(
                          icon: Icons.favorite_border_rounded,
                          title: '清空收藏',
                          subtitle: '${app.favorites.length} 条收藏',
                          onTap: app.favorites.isEmpty
                              ? null
                              : () async {
                                  final ok = await _confirm(
                                    context,
                                    '清空全部收藏？',
                                    '此操作不可恢复',
                                  );
                                  if (ok == true) {
                                    for (final item in List.of(app.favorites)) {
                                      await app.removeFavorite(item.key);
                                    }
                                  }
                                },
                        ),
                        _ActionRow(
                          icon: Icons.search_off_rounded,
                          title: '清空搜索历史',
                          subtitle: '${app.searchHistory.length} 条关键词',
                          onTap: app.searchHistory.isEmpty
                              ? null
                              : app.clearSearchHistory,
                        ),
                        const Divider(height: 24),
                        _ActionRow(
                          icon: Icons.folder_open_rounded,
                          title: '运行日志',
                          subtitle: AppLog.directory.isEmpty
                              ? 'Web 版不写本地日志'
                              : '${AppLog.directory}（点此打开目录或导出到下载/MisaTV）',
                          onTap: AppLog.directory.isEmpty
                              ? null
                              : () async {
                                  try {
                                    final exported =
                                        await AppLog.exportLatestLog();
                                    if (exported != null) {
                                      if (!context.mounted) return;
                                      final msg = exported.isEmpty
                                          ? '暂无可导出的日志文件'
                                          : '已导出运行日志到：$exported';
                                      ScaffoldMessenger.of(context)
                                          .showSnackBar(
                                            SnackBar(content: Text(msg)),
                                          );
                                      return;
                                    }
                                  } catch (e) {
                                    if (context.mounted) {
                                      ScaffoldMessenger.of(
                                        context,
                                      ).showSnackBar(
                                        SnackBar(content: Text('导出日志失败：$e')),
                                      );
                                    }
                                    return;
                                  }
                                  await AppLog.openDirectory();
                                },
                        ),
                        if (!kIsWeb &&
                            defaultTargetPlatform ==
                                TargetPlatform.android) ...[
                          const SizedBox(height: 8),
                          _ActionRow(
                            icon: Icons.share_rounded,
                            title: '发送最新日志',
                            subtitle: '拉起系统分享，自己选用哪个应用把日志发出去',
                            onTap: AppLog.directory.isEmpty
                                ? null
                                : () async {
                                    try {
                                      final sent =
                                          await AppLog.shareLatestLog();
                                      if (!context.mounted) return;
                                      if (sent == false) {
                                        ScaffoldMessenger.of(context)
                                            .showSnackBar(
                                              const SnackBar(
                                                content: Text('暂无可发送的日志文件'),
                                              ),
                                            );
                                      }
                                    } catch (e) {
                                      if (!context.mounted) return;
                                      ScaffoldMessenger.of(
                                        context,
                                      ).showSnackBar(
                                        SnackBar(content: Text('发送日志失败：$e')),
                                      );
                                    }
                                  },
                          ),
                        ],
                      ],
                    ),
                  ),
                ],
                if (_pageIndex == _safetyPage) ...[
                  const SizedBox(height: 10),
                  _Section(
                    title: '关于',
                    icon: Icons.info_outline_rounded,
                    // 关于是设置页唯一常驻展开的父分类（其余分类都必须可折叠）。
                    collapsible: false,
                    trailing: Text(
                      'v$kAppVersion',
                      style: theme.textTheme.labelSmall,
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            ClipRRect(
                              borderRadius: BorderRadius.circular(14),
                              child: Image.asset(
                                'assets/images/app_icon.png',
                                width: 44,
                                height: 44,
                                fit: BoxFit.cover,
                                filterQuality: FilterQuality.medium,
                              ),
                            ),
                            const SizedBox(width: 12),
                            Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                const Text(
                                  'MisaTV',
                                  style: TextStyle(
                                    fontWeight: FontWeight.w800,
                                    fontSize: 16,
                                  ),
                                ),
                                Text(
                                  'v$kAppVersion · 多平台影音播放器',
                                  style: theme.textTheme.labelSmall?.copyWith(
                                    color: theme.colorScheme.onSurface
                                        .withValues(alpha: 0.70),
                                  ),
                                ),
                              ],
                            ),
                          ],
                        ),
                        const SizedBox(height: 12),
                        Text(
                          '在首页继续上次的播放，或从搜索、追片和私人片库找片。'
                          'MisaTV 支持 TVBox 和 CatVod 生态，不提供或分发影视内容。'
                          '请自行配置有权使用的来源，仅用于个人学习与研究。',
                          style: theme.textTheme.bodySmall?.copyWith(
                            height: 1.6,
                          ),
                        ),
                        const SizedBox(height: 8),
                        _ActionRow(
                          icon: Icons.article_outlined,
                          title: '本版更新',
                          subtitle: '手动搜索弹幕、媒体库续播、共享缓存上限和播放器按钮显隐',
                          onTap: () => launchUrl(Uri.parse(kVersionNotesUrl)),
                        ),
                        SwitchListTile.adaptive(
                          contentPadding: EdgeInsets.zero,
                          title: const Text('启动时自动检查更新'),
                          subtitle: const Text('仅检查 MisaTV 新版本，关闭后仍可手动检查'),
                          value: app.playerSettings.checkUpdatesOnStartup,
                          onChanged: (value) => app.setPlayerSettings(
                            app.playerSettings.copyWith(
                              checkUpdatesOnStartup: value,
                            ),
                          ),
                        ),
                        _ActionRow(
                          icon: Icons.system_update_alt_rounded,
                          title: '检查更新',
                          subtitle: '当前 v$kAppVersion · 有新版本会显示更新内容',
                          onTap: () => _checkUpdates(context),
                        ),
                        const SizedBox(height: 4),
                        Wrap(
                          spacing: 10,
                          runSpacing: 8,
                          children: [
                            FilledButton.tonalIcon(
                              onPressed: () => launchUrl(
                                Uri.parse(
                                  'https://github.com/yagami-hue/MisaTV',
                                ),
                              ),
                              icon: const Icon(
                                Icons.open_in_new_rounded,
                                size: 16,
                              ),
                              label: const Text('官方网站'),
                            ),
                            FilledButton.tonalIcon(
                              onPressed: () =>
                                  launchUrl(Uri.parse('https://t.me/MisaTV1')),
                              icon: const Icon(Icons.groups_rounded, size: 16),
                              label: const Text('官方群组'),
                            ),
                          ],
                        ),
                        const SizedBox(height: 16),
                        const Divider(height: 1),
                        const SizedBox(height: 16),
                        const SpecialThanksSection(),
                      ],
                    ),
                  ),
                ],
              ],
            ),
          ),
        );
      },
    );
  }

  /// 手动检查更新：没有新版本就给一条提示，有就直接弹更新框。
  Future<void> _checkUpdates(BuildContext context) async {
    _settingsSnack(context, '正在检查更新…');
    final release = await UpdateService().check();
    if (!context.mounted) return;
    if (release == null) {
      _settingsSnack(context, '已经是最新版本（v$kAppVersion）');
      return;
    }
    await showUpdateDialog(context, release);
  }

  Future<bool?> _confirm(BuildContext context, String title, String message) {
    return showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(title),
        content: Text(message),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('确认'),
          ),
        ],
      ),
    );
  }
}

/// 设置页的父分类（分页）。原有的可折叠分类分别挂在这四页下面。
const _allSettingsPages = <(IconData, String)>[
  (Icons.video_library_outlined, '内容与订阅'),
  (Icons.play_circle_outline_rounded, '播放与外观'),
  (Icons.cloud_outlined, '网盘与数据'),
  (Icons.info_outline_rounded, '关于'),
];

/// 分页条要显示的 (真实下标, 图标, 标题)。
///
/// TV 版 / 沉浸观影模式不再走这个页面（见 `immersive_settings_page.dart`），
/// 所以这里不需要任何按构建裁剪的逻辑。
List<(int, IconData, String)> get _visibleSettingsPages => [
  for (var i = 0; i < _allSettingsPages.length; i++)
    (i, _allSettingsPages[i].$1, _allSettingsPages[i].$2),
];

/// 设置页卡片容器：桌面沿用玻璃面板，安卓换成扁平 Material 卡片。
class _SettingsCard extends StatelessWidget {
  const _SettingsCard({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    if (_androidSettingsUi) {
      return Material(
        color: Theme.of(context).colorScheme.surfaceContainerLow,
        borderRadius: BorderRadius.circular(16),
        clipBehavior: Clip.antiAlias,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 4),
          child: child,
        ),
      );
    }
    return GlassPanel(
      padding: const EdgeInsets.fromLTRB(18, 4, 18, 4),
      borderRadius: 12,
      child: child,
    );
  }
}

class _SettingsLayout extends StatelessWidget {
  const _SettingsLayout({
    required this.narrow,
    required this.gutter,
    required this.heading,
    required this.pager,
    required this.child,
  });
  final bool narrow;
  final double gutter;
  final Widget heading, pager, child;

  @override
  Widget build(BuildContext context) {
    return ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 1160),
      child: Padding(
        padding: EdgeInsets.fromLTRB(gutter, narrow ? 12 : 24, gutter, 0),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            heading,
            SizedBox(height: narrow ? 8 : 20),
            if (narrow) ...[pager, const SizedBox(height: 12)],
            Expanded(
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (!narrow)
                    SizedBox(
                      width: 216,
                      child: SingleChildScrollView(
                        padding: const EdgeInsets.only(right: 24),
                        child: pager,
                      ),
                    ),
                  Expanded(child: child),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _SettingsPager extends StatelessWidget {
  const _SettingsPager({
    required this.index,
    required this.onChanged,
    required this.rail,
  });
  final int index;
  final ValueChanged<int> onChanged;
  final bool rail;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final accent = AppTheme.accentForeground(colors);
    final items = <Widget>[];
    for (final (id, icon, label) in _visibleSettingsPages) {
      final selected = id == index;
      final fg = selected ? accent : colors.onSurfaceVariant;
      items.add(
        Semantics(
          selected: selected,
          button: true,
          child: Material(
            color: selected && rail
                ? colors.primary.withValues(alpha: .12)
                : Colors.transparent,
            borderRadius: BorderRadius.circular(10),
            child: InkWell(
              onTap: () => onChanged(id),
              borderRadius: BorderRadius.circular(10),
              child: Container(
                constraints: const BoxConstraints(minHeight: 48),
                padding: EdgeInsets.symmetric(
                  horizontal: rail ? 14 : 8,
                  vertical: 10,
                ),
                decoration: BoxDecoration(
                  border: rail
                      ? null
                      : Border(
                          bottom: BorderSide(
                            width: 2,
                            color: selected ? accent : Colors.transparent,
                          ),
                        ),
                ),
                child: Row(
                  mainAxisSize: rail ? MainAxisSize.max : MainAxisSize.min,
                  mainAxisAlignment: rail
                      ? MainAxisAlignment.start
                      : MainAxisAlignment.center,
                  children: [
                    if (rail) ...[
                      Icon(icon, size: 20, color: fg),
                      const SizedBox(width: 12),
                    ],
                    Text(
                      label,
                      style: theme.textTheme.labelLarge?.copyWith(
                        color: fg,
                        fontWeight: selected
                            ? FontWeight.w700
                            : FontWeight.w500,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
    }
    if (rail) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final item in items)
            Padding(padding: const EdgeInsets.only(bottom: 4), child: item),
        ],
      );
    }
    return LayoutBuilder(
      builder: (context, box) {
        // 放大文字时给后两项换行，所有分类都能被发现。
        final scaler = MediaQuery.textScalerOf(context);
        final oneLine = scaler.scale(14) * 17 + 64;
        if (box.maxWidth < oneLine &&
            box.maxWidth >= scaler.scale(14) * 10 + 36 &&
            MediaQuery.sizeOf(context).height > 490) {
          return Wrap(
            children: [
              for (final item in items)
                SizedBox(width: box.maxWidth / 2, child: item),
            ],
          );
        }
        return SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: ConstrainedBox(
            constraints: BoxConstraints(minWidth: box.maxWidth),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: items,
            ),
          ),
        );
      },
    );
  }
}

class _HoldRateSelector extends StatelessWidget {
  const _HoldRateSelector({required this.app});

  final AppState app;

  @override
  Widget build(BuildContext context) => ListTile(
    contentPadding: EdgeInsets.zero,
    leading: const Icon(Icons.fast_forward_rounded),
    title: const Text('长按快进倍率'),
    subtitle: Text(
      defaultTargetPlatform == TargetPlatform.windows
          ? '鼠标左键按住点播画面临时加速，松开恢复原倍速。仅在所选倍率高于当前倍速时生效。'
          : '按住点播画面临时加速，松开恢复原倍速。仅在所选倍率高于当前倍速时生效。',
    ),
    trailing: DropdownButton<double>(
      value: app.playerSettings.holdToSpeedRate,
      underline: const SizedBox.shrink(),
      items: [
        for (final rate in kHoldToSpeedRateChoices)
          DropdownMenuItem(
            value: rate,
            child: Text(holdToSpeedRateLabel(rate)),
          ),
      ],
      onChanged: (value) {
        if (value == null) return;
        app.setPlayerSettings(
          app.playerSettings.copyWith(holdToSpeedRate: value),
        );
      },
    ),
  );
}

class _Section extends StatefulWidget {
  const _Section({
    super.key,
    required this.title,
    required this.icon,
    required this.child,
    this.trailing,
    this.collapsible = true,
    this.initiallyExpanded = false,
    this.summary,
  });

  final String title;
  final IconData icon;
  final Widget child;
  final Widget? trailing;

  /// 设置页的每个父分类都必须可折叠（默认收起），点标题栏切换。
  final bool collapsible;
  final bool initiallyExpanded;

  /// 折叠时替代内容显示的一行摘要。
  final Widget? summary;

  @override
  State<_Section> createState() => _SectionState();
}

class _SectionState extends State<_Section> {
  late bool _expanded = widget.initiallyExpanded;

  /// 供设置页跳转展开使用（折叠态下的 child 不在树里）。
  void expand() {
    if (!widget.collapsible || _expanded) return;
    setState(() => _expanded = true);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final header = Row(
      children: [
        Icon(
          widget.icon,
          size: 21,
          color: AppTheme.accentForeground(theme.colorScheme),
        ),
        const SizedBox(width: 12),
        Expanded(child: Text(widget.title, style: theme.textTheme.titleMedium)),
        ?widget.trailing,
        if (widget.collapsible) ...[
          const SizedBox(width: 4),
          AnimatedRotation(
            turns: _expanded ? 0.5 : 0,
            duration: const Duration(milliseconds: 150),
            child: Icon(
              Icons.expand_more_rounded,
              size: 20,
              color: theme.colorScheme.onSurface.withValues(alpha: 0.65),
            ),
          ),
        ],
      ],
    );
    final label = Padding(
      padding: const EdgeInsets.fromLTRB(16, 15, 16, 15),
      child: header,
    );
    return Material(
      color: theme.colorScheme.surfaceContainerLow,
      borderRadius: BorderRadius.circular(12),
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (widget.collapsible)
            Semantics(
              expanded: _expanded,
              button: true,
              child: InkWell(
                onTap: () => setState(() => _expanded = !_expanded),
                child: label,
              ),
            )
          else
            label,
          if (!widget.collapsible || _expanded) ...[
            const Divider(height: 1, indent: 16, endIndent: 16),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
              child: widget.child,
            ),
          ] else if (widget.summary != null)
            Padding(
              padding: const EdgeInsets.fromLTRB(49, 0, 16, 14),
              child: widget.summary!,
            ),
        ],
      ),
    );
  }
}

class _WindowsRenderSettings extends StatelessWidget {
  const _WindowsRenderSettings({required this.value, required this.update});
  final WindowsRender value;
  final ValueChanged<WindowsRender> update;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          defaultTargetPlatform == TargetPlatform.linux
              ? '适用于 Linux 内置 MDK 播放器。自动模式优先尝试 VAAPI / CUDA / VDPAU 硬解，不可用时回落软解。更改后请重启应用。'
              : '适用于 Windows 内置 MDK 播放器。更改解码或纹理选项后，请重启应用。',
        ),
        const SizedBox(height: 16),
        if (defaultTargetPlatform == TargetPlatform.linux)
          DropdownButtonFormField<LinuxDecoder>(
            key: ValueKey(value.linuxDecoder),
            initialValue: value.linuxDecoder,
            isExpanded: true,
            decoration: const InputDecoration(labelText: '视频解码器'),
            items: [
              for (final item in LinuxDecoder.values)
                DropdownMenuItem(value: item, child: Text(item.label)),
            ],
            onChanged: (v) {
              if (v != null) update(value.copyWith(linuxDecoder: v));
            },
          )
        else
          DropdownButtonFormField<WindowsDecoder>(
            key: ValueKey(value.decoder),
            initialValue: value.decoder,
            isExpanded: true,
            decoration: const InputDecoration(labelText: '视频解码器'),
            items: [
              for (final item in WindowsDecoder.values)
                DropdownMenuItem(value: item, child: Text(item.label)),
            ],
            onChanged: (v) {
              if (v != null) update(value.copyWith(decoder: v));
            },
          ),
        const SizedBox(height: 16),
        DropdownButtonFormField<TextureLimit>(
          key: ValueKey(value.limit),
          initialValue: value.limit,
          isExpanded: true,
          decoration: const InputDecoration(labelText: '输出纹理尺寸'),
          items: [
            for (final item in TextureLimit.values)
              DropdownMenuItem(value: item, child: Text(item.label)),
          ],
          onChanged: (v) {
            if (v != null) update(value.copyWith(limit: v));
          },
        ),
        const SizedBox(height: 8),
        Text(
          '限制输出可降低显存占用，不改变片源。匹配窗口仅在开播时取尺寸，之后全屏可能变模糊。',
          style: Theme.of(context).textTheme.bodySmall,
        ),
        SwitchListTile.adaptive(
          contentPadding: EdgeInsets.zero,
          title: const Text('复用未变化的纹理（实验性）'),
          subtitle: const Text('仅在两次取图间没有新渲染时跳过复制。出现画面异常时请关闭。'),
          value: value.reuse,
          onChanged: (v) => update(value.copyWith(reuse: v)),
        ),
        SwitchListTile.adaptive(
          contentPadding: EdgeInsets.zero,
          title: const Text('视频性能统计'),
          subtitle: const Text('点播时在播放诊断和本地日志中记录渲染、复制和界面耗时。下次播放生效。'),
          value: value.statistics,
          onChanged: (v) => update(value.copyWith(statistics: v)),
        ),
        Align(
          alignment: Alignment.centerLeft,
          child: TextButton(
            onPressed: () => update(const WindowsRender()),
            child: const Text('恢复渲染默认值'),
          ),
        ),
      ],
    );
  }
}
