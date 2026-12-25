import 'package:flutter_test/flutter_test.dart';
import 'package:kniephos/models/user_data.dart';
import 'package:kniephos/models/windows_render.dart';
import 'package:kniephos/services/diagnostics/windows_render_stats.dart';

void main() {
  test('旧配置默认使用 FVP 顺序，保留原尺寸，不默认跳过复制', () {
    for (final raw in [
      {},
      {
        'windowsRender': {'decoder': 'bad', 'limit': -1, 'reuse': 1},
      },
    ]) {
      final value = PlayerSettings.fromJson(Map<String, dynamic>.from(raw))
          .windowsRender;
      expect(value.decoder.order, isNull);
      expect(value.limit, TextureLimit.original);
      expect(value.reuse, isFalse);
    }
    final settings = const PlayerSettings().copyWith(
      windowsRender: const WindowsRender(
        decoder: WindowsDecoder.d3d11,
        limit: TextureLimit.hd,
        reuse: true,
        statistics: false,
      ),
    );
    final reloaded = PlayerSettings.fromJson(settings.toJson())
        .copyWith(speed: 2);
    expect(reloaded.windowsRender.toJson(), settings.windowsRender.toJson());
    expect(reloaded.windowsRender.decoder.order!.take(2), [
      'D3D11',
      'MFT:d3d=11',
    ]);
    expect(WindowsDecoder.software.order, ['FFmpeg', 'dav1d']);
    expect(
      WindowsDecoder.dxva.order!.toSet(),
      WindowsDecoder.mft.order!.toSet(),
    );
  });

  test('Linux 解码器顺序与持久化不影响 Windows 设置', () {
    expect(LinuxDecoder.automatic.order, isNull);
    expect(LinuxDecoder.vaapi.order!.first, 'VAAPI');
    expect(LinuxDecoder.vdpau.order!.first, 'VDPAU');
    expect(LinuxDecoder.cuda.order!.first, 'CUDA');
    expect(LinuxDecoder.rkmpp.order, ['rockchip', 'rkmpp', 'FFmpeg', 'dav1d']);
    expect(LinuxDecoder.v4l2m2m.order, [
      'V4L2M2M',
      'FFmpeg:hwcontext=drm',
      'FFmpeg',
      'dav1d',
    ]);
    expect(LinuxDecoder.software.order, ['FFmpeg', 'dav1d']);
    final settings = const PlayerSettings().copyWith(
      windowsRender: const WindowsRender(linuxDecoder: LinuxDecoder.software),
    );
    final reloaded = PlayerSettings.fromJson(settings.toJson());
    expect(reloaded.windowsRender.linuxDecoder, LinuxDecoder.software);
    expect(reloaded.windowsRender.decoder, WindowsDecoder.automatic);
  });

  test('纹理只限幅，保留比例，原始和未布局窗口不缩放', () {
    expect(TextureLimit.fullHd.constrain(1280, 720), (1280, 720));
    expect(TextureLimit.fullHd.constrain(3840, 2160), (1920, 1080));
    expect(TextureLimit.original.constrain(3840, 2160), (3840, 2160));
    expect(TextureLimit.hd.constrain(1920, 1080), (1280, 720));
    expect(TextureLimit.hd.constrain(1080, 1920), (405, 720));
    expect(TextureLimit.window.constrain(1920, 1080), (1920, 1080));
    expect(
      TextureLimit.window.constrain(
        1920,
        1080,
        windowWidth: 800,
        windowHeight: 800,
      ),
      (800, 450),
    );
  });

  test('原生计数白名单与时间差，不把取图次数当成视频丢帧', () {
    final raw = <Object?, Object?>{
      'decoder': 'D3D11',
      'textureWidth': 1920,
      'textureHeight': 1080,
      'elapsedUs': 1000000,
      'renders': 24,
      'noFrame': 0,
      'repeatedPts': 0,
      'superseded': 1,
      'copies': 23,
      'reused': 4,
      'renderUs': 1240,
      'submitUs': 350,
      'secret': 'not-for-export',
    };
    WindowsRenderStats? read([WindowsRenderStats? p]) =>
        WindowsRenderStats.read(
          raw,
          policy: 'automatic',
          limit: 'original',
          reuse: true,
          previous: p,
        );
    final first = read()!;
    expect(first.renderFps, isNull);
    expect(first.toJson(), isNot(contains('recovered')));
    raw['fastOverlaps'] = 4;
    raw['recovered'] = 3;
    raw['decoder'] = 'https://example.invalid/private';
    raw['elapsedUs'] = 6000000;
    raw['renders'] = 144;
    final stats = read(first)!;
    expect(stats.renderFps, 24);
    expect(stats.toJson()['fastOverlaps'], 4);
    expect(stats.toJson()['recovered'], 3);
    expect(stats.decoder, 'unknown');
    expect(stats.toJson().toString(), isNot(contains('private')));
    expect(stats.toJson(), isNot(contains('secret')));
    expect(stats.toJson(), isNot(contains('droppedFrames')));
    raw['renders'] = -1;
    expect(read(first), isNull);
  });
}
