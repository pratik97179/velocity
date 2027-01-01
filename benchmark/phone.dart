import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:vm_service/vm_service.dart';
import 'package:vm_service/vm_service_io.dart';

/// The benchmark app running on a phone, controlled from the computer.
class Phone {
  Phone._(this._process, this._appId, this._service, this._isolate, this.info);

  final Process _process;
  final String _appId;
  final VmService _service;
  final String _isolate;

  /// The system, screen and refresh rate of the phone.
  final Map<String, Object?> info;

  /// Builds, installs and opens the app. [folder] is the version to run.
  static Future<Phone> start(
    String device, {
    String folder = '.',
    bool isInspected = false,
  }) async {
    stdout.writeln('Building and opening the app. This can take a minute...');
    final process = await Process.start('flutter', [
      'run',
      '--profile',
      '--machine',
      '--endless-trace-buffer',
      // The sampling profiler slows the app down a little.
      if (!isInspected) '--no-enable-dart-profiling',
      '--target=benchmark/app.dart',
      '--device-id=$device',
    ], workingDirectory: folder);
    final ready = Completer<(String, String)>();
    final log = StringBuffer();
    String? uri;
    process.stderr.transform(utf8.decoder).listen(log.write);
    process.stdout
        .transform(utf8.decoder)
        .transform(const LineSplitter())
        .listen(
          (line) {
            final message = _parse(line);
            if (message == null) {
              log.writeln(line);
              return;
            }
            final params = message['params'] as Map<String, Object?>? ?? {};
            switch (message['event']) {
              case 'app.debugPort':
                uri = params['wsUri'] as String;
              case 'app.devTools' when isInspected:
                stdout.writeln('DevTools: ${params['uri']}');
              case 'app.started':
                ready.complete((params['appId'] as String, uri!));
              case 'app.progress' || 'app.log' || 'daemon.logMessage':
                final text = params['message'] ?? params['log'];
                if (text != null) log.writeln(text);
            }
          },
          onDone: () {
            if (ready.isCompleted) return;
            ready.completeError('The app did not open.\n$log');
          },
        );
    final (appId, address) = await ready.future;
    final service = await vmServiceConnectUri(address);
    final isolate = await _findApp(service);
    // The engine alone writes megabytes every second, so it only takes part when
    // somebody is looking.
    await service.setVMTimelineFlags([
      'Dart',
      'GC',
      if (isInspected) 'Embedder',
    ]);
    final info = await _call(service, isolate, 'info', const {});
    return Phone._(
      process,
      appId,
      service,
      isolate,
      info! as Map<String, Object?>,
    );
  }

  static Map<String, Object?>? _parse(String line) {
    if (!line.startsWith('[{')) return null;
    return ((jsonDecode(line) as List).first as Map).cast<String, Object?>();
  }

  /// The app answers once its own code has started.
  static Future<String> _findApp(VmService service) async {
    for (var attempt = 0; attempt < 60; attempt++) {
      for (final isolate
          in (await service.getVM()).isolates ?? <IsolateRef>[]) {
        final details = await service.getIsolate(isolate.id!);
        if (details.extensionRPCs?.contains('ext.benchmark.info') ?? false) {
          return isolate.id!;
        }
      }
      await Future<void>.delayed(const Duration(milliseconds: 500));
    }
    throw StateError('The benchmark app did not answer.');
  }

  static Future<Object?> _call(
    VmService service,
    String isolate,
    String command,
    Map<String, String> options,
  ) async {
    final response = await service.callServiceExtension(
      'ext.benchmark.$command',
      isolateId: isolate,
      args: options,
    );
    return response.json!['value'];
  }

  Future<Object?> call(
    String command, [
    Map<String, String> options = const {},
  ]) => _call(_service, _isolate, command, options);

  Future<void> clearTimeline() => _service.clearVMTimeline();

  Future<List<Map<String, Object?>>> timeline() async => [
    for (final event in (await _service.getVMTimeline()).traceEvents!)
      event.json!.cast<String, Object?>(),
  ];

  /// Memory still in use after everything unused has been cleared, in MB.
  Future<double> memory() async {
    final profile = await _service.getAllocationProfile(_isolate, gc: true);
    final usage = profile.memoryUsage!;
    return (usage.heapUsage! + usage.externalUsage!) / (1024 * 1024);
  }

  Future<void> stop() async {
    await _service.dispose();
    _process.stdin.writeln(
      jsonEncode([
        {
          'id': 1,
          'method': 'app.stop',
          'params': {'appId': _appId},
        },
      ]),
    );
    await _process.exitCode.timeout(
      const Duration(seconds: 15),
      onTimeout: () {
        _process.kill();
        return 0;
      },
    );
  }
}
