import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:kniephos/services/player/yaozhi_launch.dart';
import 'package:path/path.dart' as p;

void main() {
  const seek = '--stream-lavf-o-append=short_seek_size=1';
  late Directory root;

  setUp(() async {
    root = await Directory.systemTemp.createTemp('MisaTV MPV ');
    addTearDown(() => root.delete(recursive: true));
  });

  for (final (version, runtime) in [
    ('Yaoplayer-1.1.3-1', false),
    ('Yaoplayer-1.1.7-2-公开版', true),
  ]) {
    test('$version 使用实际播放内核和同一版本的配置，支持安装前和安装后查找', () async {
      final app = Directory(p.join(root.path, 'app'));
      final package = p.join(app.path, version);
      final config = p.join(package, 'portable_config');
      final base = runtime ? p.join(package, 'runtime') : package;
      final core = p.join(base, 'core-builds', 'current', 'Yaoplayer.exe');
      // 刻意先创建外壳和实验内核，不能靠文件枚举顺序定位播放器。
      await File(p.join(package, 'Yaoplayer.exe')).create(recursive: true);
      await File(p.join(config, 'experimental', 'mpv.exe'))
          .create(recursive: true);
      await File(p.join(config, 'mpv.conf')).create();
      await File(core).create(recursive: true);

      for (final dir in [app, root]) {
        final player = (await YaozhiPlayer.find(dir))!;
        expect(player.executable, core);
        final list = p.join(root.path, '本地 列表.m3u');
        final args = player.arguments(list, playlist: true);
        expect(args.where((a) => a.startsWith('--config-dir')), [
          '--config-dir=$config',
        ]);
        expect(args.where((a) => a.startsWith('--stream-lavf-o')), [seek]);
        expect(args.last, '--playlist=$list');
        expect(args, isNot(contains('--')));
      }
    });
  }

  test('单集 /chunk、代理 MKV / MP4 和网络 HLS 只追加短跳转选项，保留续播及请求头', () async {
    final exe = p.join(root.path, 'mpv.exe');
    await File(exe).create();
    final player = (await YaozhiPlayer.find(root))!;
    expect(player.executable, exe);
    for (final url in [
      'http://127.0.0.1:19979/chunk?id=1',
      'http://127.0.0.1:6677/proxy/play/E01.mkv',
      'http://127.0.0.1:6677/proxy/play/E02.mp4',
      'https://example.invalid/test.m3u8',
    ]) {
      final args = player.arguments(
        url,
        startSeconds: 90,
        headers: {'User-Agent': 'test', 'X-Example': '1'},
        logPath: 'mpv-last.log',
      );
      expect(args.where((a) => a.startsWith('--stream-lavf-o')), [seek]);
      expect(
        args,
        containsAllInOrder([
          '--force-window=yes',
          seek,
          '--start=90',
          '--http-header-fields=User-Agent: test,X-Example: 1',
          '--log-file=mpv-last.log',
          '--',
          url,
        ]),
      );
      expect(args.any((a) => a.startsWith('--playlist=')), isFalse);
    }
  });

  test('无配套配置时不借用上层目录，也不启动实验内核', () async {
    final config = p.join(root.path, 'portable_config');
    await File(p.join(config, 'experimental', 'mpv.exe'))
        .create(recursive: true);
    expect(await YaozhiPlayer.find(root), isNull);
    final core = p.join(
      root.path,
      'app',
      'core-builds',
      'current',
      'Yaoplayer.exe',
    );
    await File(core).create(recursive: true);
    final player = (await YaozhiPlayer.find(root))!;
    expect(player.executable, core);
    expect(
      player.arguments('movie.mkv').any((a) => a.startsWith('--config-dir')),
      isFalse,
    );
  });
}
