/// 随包运行时：Windows / Linux 放在 `<exe>/runtime/<name>`，macOS 放在
/// `<app>/Contents/Resources/runtime/<name>`。
///
/// Windows / Linux 安装目录可写时直连随包目录（[directMode]），不再往 userdata
/// 复制整份副本；只读安装目录与 macOS 仍走复制：运行时要往自己目录写 shims、
/// 版本标记和缓存，而 macOS 往签名过的 .app 包内写文件会破坏签名。随包缺失
/// 才回落下载逻辑。
library;

import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;

class BundledRuntime {
  const BundledRuntime._();

  /// 测试注入的 exe 目录；注入时跳过平台限制。
  @visibleForTesting
  static String? debugExeDir;

  /// 测试注入的安装目录可写性；null 表示真实探测。
  @visibleForTesting
  static bool? debugWritable;

  static bool? _directCache;

  /// 随包根目录（`runtime/` 或 `Contents/Resources/runtime/`）；不存在返回 null。
  static Directory? root({String? exeDir}) {
    final injected = exeDir ?? debugExeDir;
    if (!Platform.isWindows &&
        !Platform.isMacOS &&
        !Platform.isLinux &&
        injected == null) {
      return null;
    }
    try {
      final base = injected ?? File(Platform.resolvedExecutable).parent.path;
      for (final path in [
        p.join(base, 'runtime'),
        p.join(base, '..', 'Resources', 'runtime'),
      ]) {
        final dir = Directory(path);
        if (dir.existsSync()) return dir;
      }
      return null;
    } catch (_) {
      return null;
    }
  }

  /// 随包目录；不存在或非桌面平台返回 null。
  /// [exeDir] 仅供测试注入；注入时跳过平台限制。
  static Directory? locate(String name, {String? exeDir}) {
    final base = root(exeDir: exeDir);
    if (base == null) return null;
    final dir = Directory(p.join(base.path, name));
    return dir.existsSync() ? dir : null;
  }

  /// 安装目录可写时直连随包运行时，省掉 userdata 里整份副本。
  /// Windows / Linux 可写安装目录允许直连；macOS 往 .app 包内写 shims / runner
  /// 会破坏代码签名，因此始终走 userdata 副本。
  static bool get directMode {
    final cached = _directCache;
    if (cached != null) return cached;
    final exeDir = debugExeDir;
    var ok = false;
    if (Platform.isWindows || Platform.isLinux || exeDir != null) {
      final base = root(exeDir: exeDir);
      if (base != null) ok = debugWritable ?? _probeWritable(base);
    }
    _directCache = ok;
    return ok;
  }

  @visibleForTesting
  static void resetDirectCache() => _directCache = null;

  /// 真实写一个探针文件再删掉：ACL 可能允许建目录却不允许写文件。
  static bool _probeWritable(Directory dir) {
    try {
      final probe = File(p.join(dir.path, '.misa-write-probe'));
      probe.writeAsStringSync('ok', flush: true);
      probe.deleteSync();
      return true;
    } catch (_) {
      return false;
    }
  }

  /// 把 `<exe>/runtime/<name>` 复制到 target。
  /// 仅补充缺失文件，不覆盖用户目录中已有的文件；返回 true 表示随包内容已复制。
  static bool seed(String name, Directory target, {String? exeDir}) {
    final src = locate(name, exeDir: exeDir);
    if (src == null) return false;
    // 直连模式下 target 就是随包目录本身，自复制会无限递归。
    if (p.equals(src.path, target.path)) return true;
    try {
      _copyTree(src, target);
      return true;
    } catch (_) {
      return false;
    }
  }

  static void _copyTree(Directory src, Directory dst) {
    dst.createSync(recursive: true);
    for (final entity in src.listSync()) {
      final dest = p.join(dst.path, p.basename(entity.path));
      if (entity is Directory) {
        _copyTree(entity, Directory(dest));
      } else if (entity is File) {
        if (!File(dest).existsSync()) {
          entity.copySync(dest);
          if (!Platform.isWindows) {
            final mode = entity.statSync().mode & 0x777;
            if (mode & 0x111 != 0) {
              Process.runSync('/bin/chmod', [mode.toRadixString(8), dest]);
            }
          }
        }
      }
    }
  }
}
