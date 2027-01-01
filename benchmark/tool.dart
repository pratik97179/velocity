import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'phone.dart';
import 'scenarios.dart';
import 'stats.dart';

const String _help = '''
Measures how fast the app is on a real phone.

  dart benchmark/tool.dart record  [scenario...]   Record your touches, once.
  dart benchmark/tool.dart measure [scenario...]   Replay them and save the results.
  dart benchmark/tool.dart compare [old new]       Compare two result files.
  dart benchmark/tool.dart versus  <commit>        Compare a commit with the code as it is now.
  dart benchmark/tool.dart long    [scenario]      Replay for 15 minutes, to find slowdown and leaks.
  dart benchmark/tool.dart startup                 Time how long the app takes to open.
  dart benchmark/tool.dart inspect <scenario>      Replay with DevTools open.

  --device=<id>    Which phone, if more than one is connected.
  --runs=<n>       Replays of each scenario. Default 5.
  --minutes=<n>    Length of the long test. Default 15.
''';

final StreamIterator<String> _input = StreamIterator(
  stdin.transform(utf8.decoder).transform(const LineSplitter()),
);

Future<void> main(List<String> arguments) async {
  final options = {
    for (final argument in arguments.where((a) => a.startsWith('--')))
      argument.substring(2).split('=').first: argument.split('=').last,
  };
  final [command, ...names] = [
    ...arguments.where((a) => !a.startsWith('--')),
    if (arguments.every((a) => a.startsWith('--'))) 'help',
  ];
  final runs = int.parse(options['runs'] ?? '5');
  try {
    switch (command) {
      case 'record':
        await _record(await _device(options), _known(names));
      case 'measure':
        await _measure(await _device(options), _known(names), runs);
      case 'compare':
        _compare(names);
      case 'versus' when names.isNotEmpty:
        final scenarios = _known(names.skip(1).toList());
        await _versus(await _device(options), names.first, scenarios, runs);
      case 'long':
        final minutes = int.parse(options['minutes'] ?? '15');
        final scenario = names.firstOrNull ?? 'worst-case';
        await _long(await _device(options), _known([scenario]).first, minutes);
      case 'startup':
        await _startup(await _device(options), runs);
      case 'inspect' when names.isNotEmpty:
        await _inspect(await _device(options), _known(names).first);
      default:
        stdout.write(_help);
    }
  } on Object catch (error) {
    stderr.writeln(error);
    exitCode = 1;
  }
  await _input.cancel();
}

List<String> _known(List<String> names) {
  for (final name in names) {
    if (!scenarios.containsKey(name)) {
      throw 'There is no scenario "$name". Choose from: '
          '${scenarios.keys.join(', ')}';
    }
  }
  return names.isEmpty ? scenarios.keys.toList() : names;
}

Future<String> _device(Map<String, String> options) async {
  final chosen = options['device'];
  if (chosen != null) return chosen;
  final result = await Process.run('flutter', ['devices', '--machine']);
  final text = result.stdout as String;
  final phones = [
    for (final device
        in (jsonDecode(text.substring(text.indexOf('['))) as List).cast<Map>())
      if (device['emulator'] == false &&
          RegExp('ios|android').hasMatch('${device['targetPlatform']}'))
        device,
  ];
  if (phones.length == 1) return phones.single['id'] as String;
  throw phones.isEmpty
      ? 'No phone found. Connect it with a cable and unlock it.'
      : 'More than one phone is connected. Add one of these:\n'
            '${[for (final phone in phones) '  --device=${phone['id']}  ${phone['name']}'].join('\n')}';
}

File _recordingFile(Phone phone, String scenario) =>
    File('benchmark/recordings/${phone.info['system']}/$scenario.json');

Map<String, Object?> _read(File file) =>
    jsonDecode(file.readAsStringSync()) as Map<String, Object?>;

void _write(File file, Object? json, {bool isPretty = false}) {
  file.parent.createSync(recursive: true);
  final encoder = isPretty ? const JsonEncoder.withIndent('  ') : _compact;
  file.writeAsStringSync('${encoder.convert(json)}\n');
}

const JsonEncoder _compact = JsonEncoder();

Future<String> _ask(String question) async {
  stdout.write(question);
  await _input.moveNext();
  return _input.current.trim();
}

Future<void> _record(String device, List<String> names) async {
  final phone = await Phone.start(device);
  try {
    for (final name in names) {
      final scenario = scenarios[name]!;
      var isDone = false;
      while (!isDone) {
        final start = await phone.call('prepare', {
          'equations': jsonEncode(scenario.equations),
          'is3D': '${scenario.is3D}',
        });
        await phone.call('open', {'model': jsonEncode(start)});
        stdout.writeln('\n$name');
        for (final step in scenario.steps) {
          stdout.writeln('  - $step');
        }
        await _ask(
          'Press Enter here, then use the phone for 20 to 30 seconds.',
        );
        await phone.call('startRecording');
        await _ask('Recording. Press Enter when you are done.');
        final recorded =
            await phone.call('stopRecording') as Map<String, Object?>;
        final recording = {
          'recorded': DateTime.now().toIso8601String(),
          'screen': phone.info['screen'],
          'start': start,
          ...recorded,
        };
        stdout.writeln('Checking it by replaying. Do not touch the phone...');
        final (:end, run: _, timeline: _) = await _replay(phone, recording);
        isDone = matches(recording['end'], end);
        if (isDone) {
          _write(_recordingFile(phone, name), recording);
          stdout.writeln('Saved.');
        } else {
          stdout.writeln('The replay ended differently:');
          stdout.writeln('  recorded ${jsonEncode(recording['end'])}');
          stdout.writeln('  replayed ${jsonEncode(end)}');
          final answer = await _ask('Press Enter to try again, or type skip: ');
          isDone = answer == 'skip';
        }
      }
    }
  } finally {
    await phone.stop();
  }
}

/// Loads a recording and makes sure that it fits the phone.
Map<String, Object?> _load(Phone phone, String name) {
  final file = _recordingFile(phone, name);
  if (!file.existsSync()) {
    throw 'Nothing is recorded for "$name". Run: '
        'dart benchmark/tool.dart record $name';
  }
  final recording = _read(file);
  if (jsonEncode(recording['screen']) != jsonEncode(phone.info['screen'])) {
    throw '"$name" was recorded on another screen, or with the phone turned. '
        'Hold it upright, or record again.';
  }
  return recording;
}

Future<
  ({Object? end, Map<String, double> run, List<Map<String, Object?>> timeline})
>
_replay(Phone phone, Map<String, Object?> recording) async {
  await phone.call('open', {'model': jsonEncode(recording['start'])});
  await phone.memory();
  await phone.clearTimeline();
  final result = await phone.call('replay', {
    'recording': jsonEncode({
      for (final key in ['length', 'touches', 'texts']) key: recording[key],
    }),
  }) as Map<String, Object?>;
  final timeline = await phone.timeline();
  final run = summarize(
    result,
    timeline,
    refreshRate: (phone.info['refreshRate']! as num).toDouble(),
    memory: await phone.memory(),
  );
  return (end: result['end'], run: run, timeline: timeline);
}

/// Replays one scenario, and skips runs where a touch missed its target.
Future<List<Map<String, double>>> _runs(
  Phone phone,
  String name,
  int count,
) async {
  final recording = _load(phone, name);
  final result = <Map<String, double>>[];
  var failures = 0;
  while (result.length < count) {
    stdout.write('\r$name: ${result.length + 1} of $count   ');
    final (:end, :run, :timeline) = await _replay(phone, recording);
    if (matches(recording['end'], end)) {
      result.add(run);
      // The latest timeline opens at https://ui.perfetto.dev.
      _write(File('build/benchmark/$name.json'), {'traceEvents': timeline});
    } else if (++failures > 2) {
      throw '\n"$name" no longer ends where it did. '
          'The layout has probably changed. Record it again.';
    }
    // Lets the phone cool down.
    await Future<void>.delayed(const Duration(seconds: 5));
  }
  stdout.writeln('\r$name: done          ');
  return result;
}

Future<String> _git(List<String> arguments) async {
  final result = await Process.run('git', arguments);
  if (result.exitCode != 0) throw result.stderr as String;
  return (result.stdout as String).trim();
}

Future<Map<String, Object?>> _describe(Phone phone) async {
  final version = await Process.run('flutter', ['--version', '--machine']);
  return {
    'date': DateTime.now().toIso8601String(),
    'commit': await _git(['rev-parse', '--short', 'HEAD']),
    // Anything here was measured too, although it is not in the commit.
    'uncommitted': (await _git([
      'diff',
      '--name-only',
      'HEAD',
      '--',
      'lib',
      'pubspec.lock',
    ])).split('\n').where((name) => name.isNotEmpty).toList(),
    'flutter':
        (jsonDecode(version.stdout as String) as Map)['frameworkVersion'],
    ...phone.info,
  };
}

Future<void> _measure(String device, List<String> names, int count) async {
  final phone = await Phone.start(device);
  try {
    for (final name in names) {
      _load(phone, name);
    }
    final about = await _describe(phone);
    stdout.writeln('Do not touch the phone.');
    final results = <String, Object?>{};
    for (final name in names) {
      results[name] = {
        'recorded': _load(phone, name)['recorded'],
        'runs': await _runs(phone, name, count),
      };
    }
    final day = (about['date']! as String).split('T');
    final time = day.last.substring(0, 5).replaceAll(':', '');
    final file = File(
      'benchmark/results/${about['system']}/'
      '${day.first}-$time-${about['commit']}.json',
    );
    _write(file, {...about, 'scenarios': results}, isPretty: true);
    _show(results);
    stdout.writeln('\nSaved to ${file.path}');
  } finally {
    await phone.stop();
  }
}

List<double> _values(Object? runs, String measure) => [
  for (final run in (runs! as List).cast<Map<String, Object?>>())
    if (run[measure] case final num value) value.toDouble(),
];

void _show(Map<String, Object?> results) {
  for (final MapEntry(key: name, :value) in results.entries) {
    final runs = (value! as Map<String, Object?>)['runs'];
    stdout.writeln('\n$name');
    for (final MapEntry(key: measure, value: label) in measures.entries) {
      final values = _values(runs, measure);
      if (values.isEmpty) continue;
      stdout.writeln(
        '  ${label.padRight(38)}${median(values).toStringAsFixed(1).padLeft(9)}'
        '   varies ${(noise(values) * 100).toStringAsFixed(0)}%',
      );
    }
  }
}

/// Without files, compares the newest result with the one before it on the same
/// kind of phone.
void _compare(List<String> files) {
  var chosen = files;
  if (chosen.isEmpty) {
    final folder = Directory('benchmark/results');
    final all = [
      if (folder.existsSync())
        for (final file in folder.listSync(recursive: true).whereType<File>())
          (path: file.path, json: _read(file)),
    ].where((file) => file.json.containsKey('scenarios')).toList();
    all.sort(
      (a, b) =>
          (a.json['date']! as String).compareTo(b.json['date']! as String),
    );
    final system = all.lastOrNull?.json['system'];
    all.removeWhere((file) => file.json['system'] != system);
    if (all.length < 2) throw 'There are not two results to compare yet.';
    chosen = [for (final file in all.skip(all.length - 2)) file.path];
  }
  if (chosen.length != 2) throw 'Give two result files.';
  final [before, after] = [for (final path in chosen) _read(File(path))];
  for (final key in ['system', 'version', 'flutter', 'refreshRate']) {
    if (before[key] != after[key]) {
      stdout.writeln(
        'Warning: $key differs (${before[key]} and ${after[key]}), '
        'so this may not be a fair comparison.',
      );
    }
  }
  stdout.writeln('${chosen.first}  ->  ${chosen.last}');
  _showChanges(
    before['scenarios']! as Map<String, Object?>,
    after['scenarios']! as Map<String, Object?>,
  );
}

void _showChanges(Map<String, Object?> before, Map<String, Object?> after) {
  for (final name in before.keys.where(after.containsKey)) {
    final old = before[name]! as Map<String, Object?>;
    final now = after[name]! as Map<String, Object?>;
    stdout.writeln('\n$name');
    if (old['recorded'] != now['recorded']) {
      stdout.writeln('  Skipped: it was recorded again in between.');
      continue;
    }
    for (final MapEntry(key: measure, value: label) in measures.entries) {
      final from = _values(old['runs'], measure);
      final to = _values(now['runs'], measure);
      if (from.isEmpty || to.isEmpty) continue;
      final result = judge(from, to);
      stdout.writeln(
        '  ${label.padRight(38)}'
        '${result.before.toStringAsFixed(1).padLeft(9)}'
        '${result.after.toStringAsFixed(1).padLeft(9)}   ${result.verdict}',
      );
    }
  }
}

/// Takes turns between the two versions, so heat does not favour either one.
Future<void> _versus(
  String device,
  String commit,
  List<String> names,
  int count,
) async {
  final folder = Directory('build/benchmark/old');
  await _git(['worktree', 'add', '--detach', '--force', folder.path, commit]);
  try {
    // Both versions are measured the same way, and signed the same way.
    for (final path in [
      'benchmark/app.dart',
      'ios/Runner.xcodeproj/project.pbxproj',
    ]) {
      final copy = File('${folder.path}/$path');
      copy.parent.createSync(recursive: true);
      File(path).copySync(copy.path);
    }
    final results = [
      for (var i = 0; i < 2; i++)
        {
          for (final name in names)
            name: <String, Object?>{'runs': <Map<String, double>>[]},
        },
    ];
    for (var round = 1; round <= count; round++) {
      for (final (i, path) in [folder.path, '.'].indexed) {
        stdout.writeln('\nRound $round of $count, ${i == 0 ? commit : 'now'}');
        final phone = await Phone.start(device, folder: path);
        try {
          for (final name in names) {
            final runs = await _runs(phone, name, 1);
            (results[i][name]!['runs']! as List).addAll(runs);
          }
        } finally {
          await phone.stop();
        }
      }
    }
    stdout.writeln('\n$commit  ->  now');
    _showChanges(results.first, results.last);
  } finally {
    await _git(['worktree', 'remove', '--force', folder.path]);
  }
}

/// Replays again and again without closing the app, to see whether it slows down
/// or keeps more and more memory.
Future<void> _long(String device, String name, int minutes) async {
  final phone = await Phone.start(device);
  try {
    final recording = _load(phone, name);
    final clock = Stopwatch()..start();
    stdout.writeln('Do not touch the phone for $minutes minutes.\n');
    stdout.writeln('minute   slow frames (ms)   3D wait (ms)   memory (MB)');
    final runs = <Map<String, double>>[];
    while (clock.elapsed.inMinutes < minutes) {
      final (end: _, :run, timeline: _) = await _replay(phone, recording);
      runs.add(run);
      String column(String measure, int width) =>
          (run[measure]?.toStringAsFixed(1) ?? '-').padLeft(width);
      stdout.writeln(
        '${clock.elapsed.inMinutes.toString().padLeft(6)}'
        '${column('ui.p99', 19)}${column('wait.p50', 15)}'
        '${column('memory', 14)}',
      );
    }
    final about = await _describe(phone);
    final file = File(
      'benchmark/results/${about['system']}/long/'
      '${(about['date']! as String).split('T').first}-${about['commit']}.json',
    );
    _write(file, {
      ...about,
      'scenario': name,
      'recorded': recording['recorded'],
      'runs': runs,
    }, isPretty: true);
    stdout.writeln('\nSaved to ${file.path}');
  } finally {
    await phone.stop();
  }
}

/// Opens the normal app, with whatever equations are saved on the phone.
Future<void> _startup(String device, int count) async {
  final times = <double>[];
  for (var i = 1; i <= count; i++) {
    stdout.write('\rOpening $i of $count   ');
    final result = await Process.run('flutter', [
      'run',
      '--profile',
      '--trace-startup',
      '--device-id=$device',
    ]);
    if (result.exitCode != 0) throw '${result.stdout}\n${result.stderr}';
    final info = _read(File('build/start_up_info.json'));
    times.add((info['timeToFirstFrameRasterizedMicros']! as num) / 1000);
  }
  stdout.writeln(
    '\rTime until the graph appears: ${median(times).toStringAsFixed(0)} ms '
    '(varies ${(noise(times) * 100).toStringAsFixed(0)}%)',
  );
}

Future<void> _inspect(String device, String name) async {
  final phone = await Phone.start(device, isInspected: true);
  try {
    final recording = _load(phone, name);
    stdout.writeln(
      'Open the DevTools address above and start recording there.',
    );
    while (await _ask('Press Enter to replay, or type stop: ') != 'stop') {
      await _replay(phone, recording);
    }
  } finally {
    await phone.stop();
  }
}
