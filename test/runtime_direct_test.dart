import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kniephos/services/bundled_runtime.dart';
import 'package:kniephos/services/jvm/arm_bridge_runtime.dart';
import 'package:kniephos/services/jvm/jvm_runtime.dart';
import 'package:kniephos/services/py_spider/py_runtime.dart';
import 'package:path/path.dart' as p;

const _libNames = [
  'okhttp-3.14.9.jar',
  'okio-1.17.5.jar',
  'gson-2.10.1.jar',
  'jsoup-1.17.2.jar',
  'json-20180813.jar',
  'slf4j-api-2.0.16.jar',
  'slf4j-simple-2.0.16.jar',
  'bcprov-jdk18on-1.78.1.jar',
  'sqlite-jdbc-3.46.1.0.jar',
];

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory install;
  late Directory support;
  const pathProvider = MethodChannel('plugins.flutter.io/path_provider');

  File put(String rel, [String content = 'x']) {
    final f = File(p.join(install.path, rel));
    f.parent.createSync(recursive: true);
    f.writeAsStringSync(content);
    return f;
  }

  void makeFakeJava(File file) {
    if (Platform.isWindows) {
      file.writeAsStringSync('@echo off\necho openjdk version "17.0.0" 1>&2\n');
      return;
    }
    file.writeAsStringSync(
      '#!/bin/sh\necho \'openjdk version "17.0.0"\' >&2\n',
    );
    Process.runSync('chmod', ['+x', file.path]);
  }

  void makeRuntime() {
    makeFakeJava(put(p.join('runtime', 'jre', JvmRuntime.javaRelativePath)));
    put('runtime/d2j/dex-tools-v2.4.jar');
    for (final name in _libNames) {
      put('runtime/libs/$name', 'y' * 2048);
    }
    put('runtime/shims/keep.txt');
    put(p.join('runtime', 'python', PyRuntime.executableRelativePath));
    put('runtime/python/runner.py');
    put(
      p.join(
        'runtime',
        'python',
        PyRuntime.sitePackagesRelativePath,
        'requests',
        '__init__.py',
      ),
    );
    put('runtime/unidbg/unidbg-android-0.9.9.jar', 'y' * 2048);
    put('runtime/unidbg/unidbg-api-0.9.9.jar', 'y' * 2048);
  }

  setUp(() async {
    install = Directory.systemTemp.createTempSync('misa-direct-install-');
    support = Directory.systemTemp.createTempSync('misa-direct-support-');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(pathProvider, (_) async => support.path);
    makeRuntime();
    BundledRuntime.debugExeDir = install.path;
    BundledRuntime.debugWritable = true;
    BundledRuntime.resetDirectCache();
    JvmRuntime.instance.debugReset();
    PyRuntime.instance.debugReset();
    ArmBridgeRuntime.instance.debugReset();
  });

  tearDown(() async {
    BundledRuntime.debugExeDir = null;
    BundledRuntime.debugWritable = null;
    BundledRuntime.resetDirectCache();
    JvmRuntime.instance.debugReset();
    PyRuntime.instance.debugReset();
    ArmBridgeRuntime.instance.debugReset();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(pathProvider, null);
    if (install.existsSync()) install.deleteSync(recursive: true);
    if (support.existsSync()) support.deleteSync(recursive: true);
  });

  test('JVM 直连随包根目录，准备后清理 userdata 副本且不误删安装目录', () async {
    final copy = Directory(p.join(support.path, 'jvm', JvmRuntime.version));
    final oldJava = File(p.join(copy.path, 'jre', JvmRuntime.javaRelativePath))
      ..parent.createSync(recursive: true);
    makeFakeJava(oldJava);
    final sibling = Directory(p.join(install.path, 'userdata'))
      ..createSync(recursive: true);
    put('keep.txt');

    await JvmRuntime.instance.ensureInstalled();

    expect(
      await JvmRuntime.instance.javaExecutable(),
      p.join(install.path, 'runtime', 'jre', JvmRuntime.javaRelativePath),
    );
    expect(copy.existsSync(), isFalse);
    expect(sibling.existsSync(), isTrue);
    expect(File(p.join(install.path, 'keep.txt')).existsSync(), isTrue);
    expect(
      File(p.join(install.path, 'runtime', 'marker.json')).existsSync(),
      isTrue,
    );

    await JvmRuntime.instance.remove();
    expect(
      File(p.join(install.path, 'runtime', 'jre', JvmRuntime.javaRelativePath))
          .existsSync(),
      isTrue,
    );
  });

  test('只读安装目录回落 userdata 副本', () async {
    BundledRuntime.debugWritable = false;
    BundledRuntime.resetDirectCache();
    JvmRuntime.instance.debugReset();
    final copy = Directory(p.join(support.path, 'jvm', JvmRuntime.version));
    File(p.join(copy.path, 'shims', 'keep.txt'))
      ..parent.createSync(recursive: true)
      ..writeAsStringSync('x');

    await JvmRuntime.instance.ensureInstalled();

    expect(
      await JvmRuntime.instance.javaExecutable(),
      p.join(copy.path, 'jre', JvmRuntime.javaRelativePath),
    );
    expect(
      File(p.join(copy.path, 'libs', _libNames.first)).existsSync(),
      isTrue,
    );
    expect(
      File(p.join(install.path, 'runtime', 'marker.json')).existsSync(),
      isFalse,
    );
  });

  test('Python 直连随包目录，remove 不删随包', () async {
    expect(
      (await PyRuntime.instance.directory()).path,
      p.join(install.path, 'runtime', 'python'),
    );
    expect(await PyRuntime.instance.installed(), isTrue);

    await PyRuntime.instance.remove();

    expect(
      File(
        p.join(
          install.path,
          'runtime',
          'python',
          PyRuntime.executableRelativePath,
        ),
      ).existsSync(),
      isTrue,
    );
    expect(Directory(p.join(support.path, 'python')).existsSync(), isFalse);
  });

  test('Python 只读安装目录回落 userdata 副本', () async {
    BundledRuntime.debugWritable = false;
    BundledRuntime.resetDirectCache();
    PyRuntime.instance.debugReset();

    expect(
      (await PyRuntime.instance.directory()).path,
      p.join(support.path, 'python', PyRuntime.version),
    );
  });

  test('unidbg 直连随包目录并按名字给出 classpath', () async {
    final jars = await ArmBridgeRuntime.instance.jarPaths();
    expect(jars.length, 2);
    expect(
      Directory(p.dirname(jars.first)).path,
      p.join(install.path, 'runtime', 'unidbg'),
    );

    await ArmBridgeRuntime.instance.remove();
    expect(
      Directory(p.join(install.path, 'runtime', 'unidbg')).existsSync(),
      isTrue,
    );
  });
}
