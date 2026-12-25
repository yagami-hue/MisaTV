import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:desktop_multi_window/desktop_multi_window.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:screen_retriever/screen_retriever.dart';
import 'package:window_manager/window_manager.dart';

import '../../services/player/player_window_session.dart';
import '../logging/app_log.dart';
import 'window_service.dart';

/// 独立播放器窗口的最小尺寸：比主窗口小，小屏上也能压到 720×405。
const _standaloneMinimumSize = Size(720, 405);

const _channelToMain = 'misa_player_to_main';
const _channelControl = 'misa_player_control';

bool _mainBridgeRegistered = false;
bool _childControlRegistered = false;

/// Linux 独立播放器使用单独进程，避免同进程多引擎的 GL/Impeller 冲突。
/// 进程间通过 `player-windows/` 下的小 JSON 事件/命令文件通信。
String? _linuxPlayerPayloadPath;
Timer? _linuxIpcTimer;
Map<String, Future<void> Function(Object?)>? _linuxBridgeHandlers;

void setStandalonePlayerWindowPayloadPath(String path) {
  _linuxPlayerPayloadPath = path;
}

Future<Directory> _linuxPlayerWindowDir() async {
  final support = await getApplicationSupportDirectory();
  final dir = Directory(p.join(support.path, 'player-windows'));
  await dir.create(recursive: true);
  return dir;
}

Future<void> _linuxSendEvent(
  String payload,
  String method,
  Object? arguments,
) async {
  try {
    final name =
        '${p.basenameWithoutExtension(payload)}-${DateTime.now().microsecondsSinceEpoch}-$pid.event.json';
    final file = File(p.join(p.dirname(payload), name));
    await file.writeAsString(
      jsonEncode({'method': method, 'arguments': arguments}),
      flush: true,
    );
  } catch (_) {}
}

Future<void> _linuxStartIpcPoller() async {
  if (_linuxIpcTimer != null) return;
  final dir = await _linuxPlayerWindowDir();
  AppLog.i('window', 'Linux IPC 轮询已启动');
  // 清理上次异常退出遗留的事件，避免启动后重复触发旧同步。
  final cutoff = DateTime.now().subtract(const Duration(minutes: 10));
  await for (final entity in dir.list()) {
    if (entity is! File || !entity.path.endsWith('.event.json')) continue;
    try {
      if ((await entity.lastModified()).isBefore(cutoff)) await entity.delete();
    } catch (_) {}
  }
  _linuxIpcTimer = Timer.periodic(const Duration(milliseconds: 700), (_) async {
    final handlers = _linuxBridgeHandlers;
    if (handlers == null) return;
    try {
      await for (final entity in dir.list()) {
        if (entity is! File || !entity.path.endsWith('.event.json')) continue;
        try {
          final data =
              jsonDecode(await entity.readAsString()) as Map<String, dynamic>;
          await entity.delete();
          final handler = handlers[data['method']?.toString()];
          if (handler != null) await handler(data['arguments']);
        } catch (_) {}
      }
    } catch (_) {}
  });
}

bool get supportsStandalonePlayerWindow =>
    Platform.isWindows || Platform.isLinux;

/// 当前引擎所在的窗口参数（`misa-player:<载荷路径>`）；主窗口返回 null。
///
/// 只在按 Dart 入口参数判不出子窗口时兜底用。
Future<String?> standalonePlayerWindowArgument() async {
  if (!supportsStandalonePlayerWindow) return null;
  try {
    final controller = await WindowController.fromCurrentEngine();
    return controller.arguments;
  } catch (_) {
    // 主窗口 / 非桌面环境没有窗口定义
    return null;
  }
}

/// 主窗口：创建独立播放器窗口。已有播放器窗口时先关掉再建新的。
Future<bool> openStandalonePlayerWindow({
  required PlayerWindowPayload payload,
}) async {
  if (!supportsStandalonePlayerWindow) return false;
  await closeAllStandalonePlayerWindows();
  String? path;
  try {
    final support = await getApplicationSupportDirectory();
    final dir = Directory(p.join(support.path, 'player-windows'));
    await dir.create(recursive: true);
    await _prunePayloads(dir);
    path = p.join(
      dir.path,
      'session-${DateTime.now().microsecondsSinceEpoch}.json',
    );
    await File(path).writeAsString(payload.encode(), flush: true);
    AppLog.i('window', '准备创建独立播放器窗口 ${p.basename(path)}');
    if (Platform.isLinux) {
      // Normal 模式在 Linux 上走 posix_spawn，避免从 GTK/GL 多线程进程 fork
      // 导致主进程偶发崩溃；播放器进程不需要 detached。
      final proc = await Process.start(Platform.resolvedExecutable, [
        '--misa-player-window',
        path,
      ], mode: ProcessStartMode.normal);
      await File('$path.pid').writeAsString('${proc.pid}', flush: true);
      AppLog.i('window', '已以独立进程启动播放器 pid=${proc.pid}');
      return true;
    }
    await WindowController.create(
      WindowConfiguration(
        arguments: '$standalonePlayerWindowArgPrefix$path',
        hiddenAtLaunch: true,
      ),
    );
    AppLog.i('window', '已创建独立播放器窗口 ${p.basename(path)}');
    return true;
  } catch (e, s) {
    AppLog.e('window', '创建独立播放器窗口失败', e, s);
    if (path != null) {
      try {
        await File(path).delete();
      } catch (_) {}
    }
    return false;
  }
}

/// 主窗口：处理子窗口发回的消息（关闭后同步历史/设置、换源搜索）。
Future<void> registerMainPlayerWindowBridge({
  required Future<void> Function() onSync,
  required Future<void> Function(String keyword) onSearch,
  required Future<void> Function() onClosed,
  Future<void> Function()? onViewerSync,
}) async {
  if (!supportsStandalonePlayerWindow || _mainBridgeRegistered) return;
  _mainBridgeRegistered = true;
  final handlers = <String, Future<void> Function(Object?)>{
    'sync': (_) => onSync(),
    'viewer-sync': (_) => (onViewerSync ?? onSync)(),
    'closed': (_) => onClosed(),
    'search': (args) async {
      final keyword = args is Map
          ? (args['keyword']?.toString() ?? '').trim()
          : '';
      if (keyword.isNotEmpty) await onSearch(keyword);
    },
  };
  if (Platform.isLinux) {
    _linuxBridgeHandlers = handlers;
    await _linuxStartIpcPoller();
    return;
  }
  const channel = WindowMethodChannel(
    _channelToMain,
    mode: ChannelMode.unidirectional,
  );
  await channel.setMethodCallHandler((call) async {
    final handler = handlers[call.method];
    if (handler == null) return null;
    await handler(call.arguments);
    return true;
  });
}

/// 子窗口：把清理/同步消息发回主窗口。
Future<void> notifyMainPlayerWindow(String method, {Object? arguments}) async {
  if (!supportsStandalonePlayerWindow) return;
  if (Platform.isLinux) {
    final payload = _linuxPlayerPayloadPath;
    if (payload != null) {
      await _linuxSendEvent(payload, method, arguments);
    }
    return;
  }
  try {
    const channel = WindowMethodChannel(
      _channelToMain,
      mode: ChannelMode.unidirectional,
    );
    await channel.invokeMethod(method, arguments);
  } catch (_) {
    // 主窗口已退出时忽略
  }
}

/// 子窗口：配置窗口并显示。
///
/// Windows 隐藏系统标题栏并使用 Flutter 自绘拖拽；Linux 保留 GTK 系统标题栏，
/// 避免无边框又没自绘拖拽导致窗口无法移动。
Future<void> setupStandalonePlayerWindow({required String title}) async {
  if (!supportsStandalonePlayerWindow) return;
  try {
    final isLinux = Platform.isLinux;
    await windowManager.ensureInitialized();
    await windowManager.setPreventClose(true);
    setAppWindowMinimumSize(_standaloneMinimumSize);
    final options = WindowOptions(
      size: await _standaloneWindowSize(),
      minimumSize: _standaloneMinimumSize,
      center: true,
      title: title,
      backgroundColor: Colors.black,
      // Linux 保留系统标题栏：可拖动、可关闭，避免无边框又没自绘拖拽。
      titleBarStyle: isLinux ? TitleBarStyle.normal : TitleBarStyle.hidden,
      skipTaskbar: false,
      windowButtonVisibility: !isLinux,
    );
    await windowManager.waitUntilReadyToShow(options, () async {
      if (!isLinux) await windowManager.setAsFrameless();
      await windowManager.show();
      await windowManager.focus();
    });
    AppLog.i('window', '独立播放器窗口初始化完成 title=$title linux=$isLinux');
  } catch (e, s) {
    AppLog.e('window', '独立播放器窗口初始化失败', e, s);
  }
}

/// 子窗口：注册主窗口发来的控制指令。
Future<void> registerPlayerWindowControls({
  required Future<void> Function() onClose,
}) async {
  if (!supportsStandalonePlayerWindow || _childControlRegistered) return;
  _childControlRegistered = true;
  if (Platform.isLinux) {
    final payload = _linuxPlayerPayloadPath;
    if (payload != null) {
      final cmd = File('$payload.cmd');
      Timer.periodic(const Duration(milliseconds: 500), (_) async {
        if (!cmd.existsSync()) return;
        try {
          await cmd.delete();
        } catch (_) {}
        await onClose();
      });
    }
    return;
  }
  const channel = WindowMethodChannel(
    _channelControl,
    mode: ChannelMode.unidirectional,
  );
  try {
    await channel.setMethodCallHandler((call) async {
      if (call.method == 'close') {
        await onClose();
        return true;
      }
      return null;
    });
  } catch (e, s) {
    // 上一个播放器窗口还没完全注销时会有注册冲突；本次仍可播放，
    // 只是主窗口退出时可能无法主动关这个窗口。
    AppLog.w('window', '播放器控制通道注册失败', e, s);
  }
}

/// 子窗口清理完成后真正关窗。
Future<void> closeStandalonePlayerWindowNow() async {
  if (!supportsStandalonePlayerWindow) return;
  if (Platform.isLinux) {
    exit(0);
  }
  try {
    await windowManager.setPreventClose(false);
    await windowManager.close();
  } catch (_) {}
}

/// 主窗口退出 / 重开播前：关掉所有独立播放器窗口。
Future<void> closeAllStandalonePlayerWindows() async {
  if (!supportsStandalonePlayerWindow) return;
  if (Platform.isLinux) {
    final dir = await _linuxPlayerWindowDir();
    final pidFiles = (await dir.list().toList())
        .whereType<File>()
        .where((f) => f.path.endsWith('.pid'))
        .toList();
    for (final pidFile in pidFiles) {
      final payload = pidFile.path.substring(0, pidFile.path.length - 4);
      try {
        await File('$payload.cmd').writeAsString('close', flush: true);
      } catch (_) {}
      try {
        final pid = int.parse((await pidFile.readAsString()).trim());
        await Future<void>.delayed(const Duration(milliseconds: 300));
        if (Process.killPid(pid, ProcessSignal.sigterm)) {
          // 子进程已收到退出信号
        }
      } catch (_) {}
      try {
        await pidFile.delete();
      } catch (_) {}
    }
    return;
  }
  List<WindowController> windows;
  try {
    windows = await WindowController.getAll();
  } catch (_) {
    return;
  }
  final players = windows
      .where((w) => w.arguments.startsWith(standalonePlayerWindowArgPrefix))
      .toList();
  if (players.isEmpty) return;
  const channel = WindowMethodChannel(
    _channelControl,
    mode: ChannelMode.unidirectional,
  );
  for (final _ in players) {
    try {
      await channel
          .invokeMethod('close')
          .timeout(const Duration(milliseconds: 800));
    } catch (_) {
      // 子窗口可能正在退出 / 引擎已先销毁
    }
  }
  // 等子窗口真正销毁（引擎注销后再建下一个，避免控制通道注册冲突）。
  for (var i = 0; i < 10; i++) {
    await Future<void>.delayed(const Duration(milliseconds: 100));
    try {
      final remaining = (await WindowController.getAll())
          .where((w) => w.arguments.startsWith(standalonePlayerWindowArgPrefix))
          .toList();
      if (remaining.isEmpty) return;
    } catch (_) {
      return;
    }
  }
}

Future<void> deletePlayerWindowPayload(String path) async {
  try {
    final file = File(path);
    if (await file.exists()) await file.delete();
  } catch (_) {}
}

Future<Size> _standaloneWindowSize() async {
  const fallback = Size(1280, 720);
  try {
    final display = await screenRetriever.getPrimaryDisplay();
    final work = display.visibleSize ?? display.size;
    if (work.width <= 0 || work.height <= 0) return fallback;
    final height = (work.height * 0.8).clamp(540.0, work.height).toDouble();
    final width = (height * 16 / 9).clamp(720.0, work.width * 0.92).toDouble();
    return Size(width, width * 9 / 16);
  } catch (_) {
    return fallback;
  }
}

Future<void> _prunePayloads(Directory dir) async {
  try {
    final now = DateTime.now();
    await for (final entity in dir.list()) {
      if (entity is! File ||
          (!entity.path.endsWith('.json') &&
              !entity.path.endsWith('.pid') &&
              !entity.path.endsWith('.cmd'))) {
        continue;
      }
      try {
        final stat = await entity.stat();
        if (now.difference(stat.modified) > const Duration(days: 1)) {
          await entity.delete();
        }
      } catch (_) {}
    }
  } catch (_) {}
}
