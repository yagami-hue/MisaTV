import '../../models/site_config.dart';
import '../../models/spider_dialog.dart';
import '../../models/vod.dart';

typedef SpiderPlaybackDialogPresenter = Future<void> Function(
  SpiderDialogEvent dialog,
  SpiderDialogHost host,
  Future<void> dismissed,
);

/// Web has no local JVM playback dialog bridge; keep the conditional-export API compatible.
void setSpiderPlaybackDialogPresenter(
  SpiderPlaybackDialogPresenter presenter,
) {}

/// Web 版没有 JVM，JAR 蜘蛛不可用；接口保持与 IO 版一致。
class JarSpiderService {
  JarSpiderService({
    Object? runtime,
    Map<String, String> Function()? driveTokens,
    Map<String, String> Function()? driveSeed,
    Object? http,
    this.refreshDriveSession,
  });

  Future<void> Function(String provider)? refreshDriveSession;

  /// 网盘「免登录直链」开关（Web 版没有蜘蛛，保持接口一致）。
  bool Function()? guestDriveEnabled;

  Future<void> resetDriveState() async {}

  Future<void> stopPlayback() async {}

  bool supportsWindowsNativePlaybackScan(String flag) => false;

  String globalJar = '';

  bool supportsAListLogin(SourceBean site) => false;

  Future<bool> prepareAListLogin(
    SourceBean site,
    Future<Map<String, String>?> Function(String origin) prompt,
  ) async => true;

  Future<CmsResult> home(SourceBean site) async => const CmsResult();

  Future<CmsResult> category(
    SourceBean site,
    String tid,
    String pg,
    Map<String, String> filters,
  ) async => const CmsResult();

  Future<VodDetail?> detail(SourceBean site, String id) async => null;

  Future<List<VodItem>> search(SourceBean site, String keyword) async =>
      const [];

  Future<PlayResult?> play(
    SourceBean site,
    String flag,
    String id, {
    List<String> vipFlags = const [],
  }) async => null;

  Future<String> action(SourceBean site, String action) async => '';

  /// Web 版没有壳内取流进程，探针直接视为就绪。
  Future<bool> warmUpLocalPlayUrl(
    String url, {
    Duration timeout = const Duration(seconds: 20),
  }) async => true;
}
