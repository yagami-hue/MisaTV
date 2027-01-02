import 'dart:collection';
import 'dart:io';

import 'package:path/path.dart' as p;

/// Yaozhi 的窗口检测和退出清理都依赖实际播放进程的 PID。
class YaozhiPlayer {
  const YaozhiPlayer._(this.executable, this.configDir);

  final String executable;
  final String? configDir;

  /// 从外向内识别整包，避免递归遍历顺序决定启动的是外壳还是内核。
  static Future<YaozhiPlayer?> find(Directory root) async {
    final pending = Queue<Directory>()..add(root);
    while (pending.isNotEmpty) {
      final dir = pending.removeFirst();
      // 1.1.7-2 把 1.1.3-1 的 core-builds 移到了 runtime 下，
      // 两版的 portable_config 都在整合包根目录。
      for (final base in [p.join(dir.path, 'runtime'), dir.path]) {
        final core = p.join(base, 'core-builds', 'current', 'Yaoplayer.exe');
        if (await File(core).exists()) {
          final config = p.join(dir.path, 'portable_config');
          return YaozhiPlayer._(
            core,
            await Directory(config).exists() ? config : null,
          );
        }
      }
      for (final name in ['mpv.exe', 'Yaoplayer.exe']) {
        final exe = p.join(dir.path, name);
        if (await File(exe).exists()) return YaozhiPlayer._(exe, null);
      }
      try {
        await for (final child in dir.list(followLinks: false)) {
          if (child is Directory &&
              p.basename(child.path).toLowerCase() != 'portable_config') {
            pending.add(child);
          }
        }
      } on FileSystemException {
        // 未安装或子目录不可读时继续查找其他候选目录。
      }
    }
    return null;
  }

  List<String> arguments(
    String url, {
    bool playlist = false,
    int startSeconds = 0,
    Map<String, String> headers = const {},
    String? logPath,
  }) => [
    if (configDir != null) '--config-dir=$configDir',
    '--force-window=yes',
    '--title=MisaTV · Yaozhi MPV',
    // #116：部分 Windows FFmpeg 会把负的 TCP 短跳转阈值当作无符号数，
    // 导致读尾部索引时先耗尽旧连接。只覆盖此键，保留其他流选项。
    '--stream-lavf-o-append=short_seek_size=1',
    if (startSeconds > 0) '--start=$startSeconds',
    if (headers.isNotEmpty) '--http-header-fields=${_headerFields(headers)}',
    if (logPath != null) '--log-file=$logPath',
    // 只对自建多集 M3U 显式启用列表解析，网络 HLS 仍用普通媒体输入。
    if (playlist) '--playlist=$url' else ...['--', url],
  ];

  static String _headerFields(Map<String, String> headers) =>
      headers.entries.map((e) => '${e.key}: ${e.value}').join(',');
}
