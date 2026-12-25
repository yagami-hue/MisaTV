import 'dart:io';
import 'dart:ui' show PlatformDispatcher;

import 'package:flutter/services.dart';
import 'package:fvp/fvp.dart' as fvp;
import 'package:logging/logging.dart' show Level, Logger, LogRecord;
// FVP 0.39.1 只在内部接口暴露创建纹理时的实际像素尺寸。
// ignore: implementation_imports
import 'package:fvp/src/fvp_method_channel.dart';
// ignore: implementation_imports
import 'package:fvp/src/fvp_platform_interface.dart';

import '../../models/windows_render.dart';
import '../logging/app_log.dart';

WindowsRender activeWindowsRender = const WindowsRender();
bool _mdkLogBridged = false;

/// 把 fvp 转发到 Dart `Logger('mdk')` 的 MDK 日志接入应用日志，
/// 便于确认 Linux 实际用的是 VAAPI 硬解还是 FFmpeg 软解。
void _bridgeMdkLog() {
  if (_mdkLogBridged) return;
  _mdkLogBridged = true;
  Logger.root.level = Level.ALL;
  Logger.root.onRecord.listen((LogRecord record) {
    if (record.loggerName != 'mdk') return;
    final text = record.message.trim();
    if (text.isEmpty) return;
    final lower = text.toLowerCase();
    if (record.level >= Level.WARNING ||
        lower.contains('decoder') ||
        lower.contains('vaapi') ||
        lower.contains('vdpau') ||
        lower.contains('drm') ||
        lower.contains('interop') ||
        lower.contains('copy') ||
        lower.contains('vpp') ||
        lower.contains('display') ||
        lower.contains('fallback')) {
      AppLog.i('mdk', text);
    }
  });
}

/// 每个引擎仅在启动时注册。播放中重新注册会丢失现有控制器的映射。
void setupPlayerEngine([WindowsRender settings = const WindowsRender()]) {
  if (!Platform.isWindows && !Platform.isLinux && !Platform.isMacOS) return;
  if (Platform.isWindows) {
    activeWindowsRender = settings;
    FvpPlatform.instance = _WindowsTextures(settings);
  }
  if (Platform.isLinux) {
    _bridgeMdkLog();
  }
  fvp.registerWith(
    options: <String, dynamic>{
      'platforms': <String>['windows', 'linux', 'macos'],
      if (Platform.isWindows && settings.decoder.order != null)
        'video.decoders': settings.decoder.order,
      if (Platform.isLinux && settings.linuxDecoder.order != null)
        'video.decoders': settings.linuxDecoder.order,
      if (Platform.isLinux)
        'global': <String, Object>{'DRMDevice': '/dev/dri/renderD128'},
    },
  );
}

class _WindowsTextures extends MethodChannelFvp {
  _WindowsTextures(this.settings);
  final WindowsRender settings;
  @override
  Future<int> createTexture(
    int playerHandle,
    int width,
    int height,
    bool tunnel,
  ) async {
    final view = PlatformDispatcher.instance.implicitView;
    final size = view?.physicalSize;
    final (w, h) = settings.limit.constrain(
      width,
      height,
      windowWidth: size?.width.ceil() ?? 0,
      windowHeight: size?.height.ceil() ?? 0,
    );
    return await const MethodChannel('fvp').invokeMethod<int>('CreateRT', {
          'player': playerHandle,
          'width': w,
          'height': h,
          'tunnel': tunnel,
          'misaReuse': settings.reuse,
        }) ??
        -1;
  }
}
