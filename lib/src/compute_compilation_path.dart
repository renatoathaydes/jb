import 'dart:convert';
import 'dart:io';

import 'package:actors/actors.dart';
import 'package:conveniently/conveniently.dart';
import 'package:dartle/dartle.dart' show activateLogging;
import 'package:dartle/dartle_cache.dart';
import 'package:logging/logging.dart';
import 'package:path/path.dart' as p;

import 'compilation_path.g.dart';
import 'config.dart';
import 'jvm_executor.dart';

class CompilationPathFiles {
  final DartleCache cache;
  final String compilePath, runtimePath;

  CompilationPathFiles(this.cache)
    : compilePath = p.join(cache.rootDir, 'compilation-path.json'),
      runtimePath = p.join(cache.rootDir, 'runtime-path.json');

  FileCollection asFileCollection({bool runtime = false}) =>
      file(runtime ? runtimePath : compilePath);
}

sealed class CompilationPathMessage {
  // This is instantiated when we create the object, but NOT when
  // an Actor de-serializes the value.
  final String workingDir = Directory.current.path;

  final String artifactId, libsDir;

  CompilationPathMessage(this.artifactId, this.libsDir);

  String get key =>
      "${p.isAbsolute(libsDir) ? libsDir : p.join(workingDir, libsDir)}"
      ":$artifactId";
}

final class JBuildModuleOutputLine extends CompilationPathMessage {
  final String line;

  JBuildModuleOutputLine(super.artifactId, super.libsDir, this.line);
}

mixin KnowsCompilationPath {
  String get workingDir;

  String get key;

  String get artifactId;

  String get outputFile;
}

final class ReturnCompilationPath extends CompilationPathMessage
    with KnowsCompilationPath {
  @override
  final String outputFile;

  ReturnCompilationPath(super.artifactId, super.libsDir, this.outputFile);
}

final class ComputeCompilationPath extends CompilationPathMessage
    with KnowsCompilationPath {
  @override
  final String outputFile;

  ComputeCompilationPath(super.artifactId, super.libsDir, this.outputFile);
}

/// Discards the JBuild output and the compilation path computed so far for the
/// libs, so that they can be computed again.
///
/// The same libs may be computed more than once in a build, e.g. when a local
/// extension is used by both a project and one of its dependencies, and each
/// computation must start from an empty state.
final class ForgetCompilationPath extends CompilationPathMessage {
  ForgetCompilationPath(super.artifactId, super.libsDir);
}

/// Creates the actor that will consume the output of JBuild's command to
/// obtain the project's compilation path.
Actor<CompilationPathMessage, CompilationPath?> createCompilationPathActor(
  Level level,
  bool colorfulLog,
) => Actor.create(() => _CompilePathsHandler(level, colorfulLog));

/// Get the compilation path either from the Actor (which writes the file)
/// or directly from the file.
Future<CompilationPath> getCompilationPath(
  Sendable<CompilationPathMessage, CompilationPath?> compPathActor,
  String artifactId,
  String libsDir,
  String outputPath,
) async {
  final actorResponse = await compPathActor.send(
    ReturnCompilationPath(artifactId, libsDir, outputPath),
  );
  if (actorResponse == null) {
    throw StateError('CompPathActor returned null');
  }
  return actorResponse;
}

/// Implementation of the 'createJavaCompilationPath' task.
Future<void> computeCompilationPath(
  String taskName,
  JbConfigContainer config,
  JBuildSender jBuildSender,
  Sendable<CompilationPathMessage, CompilationPath?> compPath,
  String compileLibsDir,
  CompilationPathFiles files,
) async {
  final artifactId = config.artifactId;
  final preArgs = config.config.preArgs(Directory.current.path);
  await computeLibsCompilationPath(
    taskName,
    artifactId,
    preArgs,
    jBuildSender,
    compileLibsDir,
    compPath,
    files.compilePath,
  );
}

Future<void> computeRuntimePath(
  String taskName,
  JbConfigContainer config,
  String workingDir,
  JBuildSender jBuildSender,
  String runtimeLibsDir,
  Sendable<CompilationPathMessage, CompilationPath?> compPath,
  CompilationPathFiles files,
) async {
  final artifactId = config.artifactId;
  final preArgs = config.config.preArgs(workingDir);
  await computeLibsCompilationPath(
    taskName,
    artifactId,
    preArgs,
    jBuildSender,
    runtimeLibsDir,
    compPath,
    files.runtimePath,
  );
}

/// Computes the compilation path of all jars in [libsDir] and writes it to
/// [outputFile] (or an empty path if there are no jars).
///
/// The compilation path is also made available to [compPath], so
/// [getCompilationPath] can return it without reading the file.
Future<void> computeLibsCompilationPath(
  String taskName,
  String artifactId,
  List<String> preArgs,
  JBuildSender jBuildSender,
  String libsDir,
  Sendable<CompilationPathMessage, CompilationPath?> compPath,
  String outputFile,
) async {
  // the libs may have changed since they were last computed in this build
  await compPath.send(ForgetCompilationPath(artifactId, p.absolute(libsDir)));
  final directory = Directory(libsDir);
  if (!await directory.exists()) {
    return await _writeEmpty(artifactId, libsDir, outputFile);
  }
  final jars = await directory
      .list()
      .where((f) => p.extension(f.path) == '.jar')
      .map((f) => f.path)
      .toList();
  if (jars.isEmpty) {
    return await _writeEmpty(artifactId, libsDir, outputFile);
  }
  await jBuildSender.send(
    RunJBuild(
      taskName,
      preArgs,
      'module',
      jars,
      _Sender(artifactId, compPath, libsDir),
    ),
  );
  await compPath
      .send(ComputeCompilationPath(artifactId, libsDir, p.absolute(outputFile)))
      .timeout(const Duration(seconds: 10));
}

/// Converts messages of type [String] to [JBuildModuleOutputLine].
class _Sender with Sendable<String, void> {
  final String _artifactId;
  final Sendable<CompilationPathMessage, void> _actor;
  final String _libsDir;

  _Sender(this._artifactId, this._actor, String libsDir)
    : _libsDir = p.absolute(libsDir);

  @override
  Future<void> send(String message) async =>
      await _actor.send(JBuildModuleOutputLine(_artifactId, _libsDir, message));
}

class _CompilePathsState {
  /// lines being parsed
  List<String>? lines = [];

  /// final result (lines must be null after this is set)
  CompilationPath? result;

  void addLine(String line) {
    final currentLines = lines;
    if (currentLines == null) {
      throw StateError('Not expecting JBuild module output');
    }
    currentLines.add(line);
  }
}

class _CompilePathsHandler
    with Handler<CompilationPathMessage, CompilationPath?> {
  static final bool _isWindows = Platform.isWindows;
  final Map<String, _CompilePathsState> _stateByKey = {};
  final Level _level;
  final bool _colorfulLog;

  _CompilePathsHandler(this._level, this._colorfulLog);

  @override
  void init() {
    activateLogging(_level, colorfulLog: _colorfulLog);
  }

  @override
  Future<CompilationPath?> handle(CompilationPathMessage message) async {
    return switch (message) {
      JBuildModuleOutputLine(key: var k, line: var l) => _addLine(k, l),
      ReturnCompilationPath() => _returnCompilationPath(message),
      ComputeCompilationPath() => _computeCompilationPath(message),
      ForgetCompilationPath() => _forgetCompilationPath(message),
    };
  }

  CompilationPath? _forgetCompilationPath(CompilationPathMessage message) {
    var key = message.key;
    // on Windows, the path needs to be case-insensitive
    if (_isWindows) {
      key = key.toLowerCase();
    }
    logger.fine(() => 'Forgetting CompilationPath state for [$key]');
    _stateByKey.remove(key);
    return null;
  }

  CompilationPath? _addLine(String key, String line) {
    // on Windows, the path needs to be case-insensitive
    if (_isWindows) {
      key = key.toLowerCase();
    }
    logger.finer(() => 'Adding line to [$key]: $line');
    _stateByKey.putIfAbsent(key, () => _CompilePathsState()).addLine(line);
    return null;
  }

  Future<Null> _computeCompilationPath(KnowsCompilationPath message) async {
    final String key;
    // on Windows, the path needs to be case-insensitive
    if (_isWindows) {
      key = message.key.toLowerCase();
    } else {
      key = message.key;
    }
    final state = _stateByKey[key];
    final lines = state?.lines;
    if (state == null || lines == null) {
      throw StateError(
        "CompilationPath cannot be computed for key '$key' (no JBuild output). "
        "Available keys: ${_stateByKey.keys.map((s) => "'$s'").join(', ')}",
      );
    }
    logger.fine(() => 'CompilationPath will be computed for $key');
    final result = parseModules(lines);
    logger.fine(
      () => 'CompilationPath was computed successfully for $key, saving it',
    );
    await _write(p.join(message.workingDir, message.outputFile), key, result);
    state.result = result;
    state.lines = null;
  }

  Future<CompilationPath> _returnCompilationPath(
    KnowsCompilationPath message,
  ) async {
    final key = message.key;
    return _stateByKey[key].vmapOr(
      (state) async {
        var result = state.result;
        if (result != null) {
          logger.fine(() => 'CompilationPath already computed for $key');
          return result;
        }
        throw StateError(
          'CompilationPath was not computed for $key, cannot return it',
        );
      },
      () {
        // if the compile-path was not in-memory, it's because the task that
        // creates it did not need to run, which means it must've written
        // the file before... so we can read the file here.
        return _readCompilationPathFile(
          message.artifactId,
          p.join(message.workingDir, message.outputFile),
        );
      },
    );
  }

  Future<CompilationPath> _readCompilationPathFile(
    String artifactId,
    String outputFile,
  ) async {
    var compPathFile = File(outputFile);
    if (!await compPathFile.exists()) {
      failBuild(
        reason: 'Compilation paths file does not exist: ${compPathFile.path}',
      );
    }
    logger.fine(
      () =>
          'CompilationPath not yet available for $artifactId, '
          'reading it from cached file',
    );
    return CompilationPath.fromJson(
      jsonDecode(await compPathFile.readAsString()),
    );
  }
}

Future<void> _writeEmpty(
  String artifactId,
  String libsDir,
  String outputFile,
) async {
  final key = ComputeCompilationPath(artifactId, libsDir, outputFile).key;
  await _write(outputFile, key, const CompilationPath(modules: [], jars: []));
}

Future<void> _write(
  String outputFile,
  String key,
  CompilationPath result,
) async {
  await Directory(p.dirname(outputFile)).create(recursive: true);
  await File(outputFile).writeAsString(jsonEncode(result.toJson()));
  logger.fine(() => 'CompilationPath for $key stored at $outputFile');
}

final _simpleJar = RegExp('File (.*) is not a module.\$');

final _automaticModule = RegExp(
  'File (.*) is an automatic-module: ([a-zA-Z0-9_.]+)\$',
);

// File ../libs/slf4j-simple-2.0.16.jar contains a Java module:
final _javaModule = RegExp('File (.*) contains a Java module:\$');

CompilationPath parseModules(List<String> lines) {
  final jars = <Jar>[];
  final modules = <Module>[];

  final iterator = lines.iterator;
  while (iterator.moveNext()) {
    final line = iterator.current;
    var match = _simpleJar.matchAsPrefix(line);
    if (match != null) {
      final path = match.group(1)!;
      logger.fine(() => 'Simple jar: $path');
      jars.add(_parse(iterator, _jar.curry(path), expectedLine: 'JavaVersion'));
      continue;
    }
    match = _automaticModule.matchAsPrefix(line);
    if (match != null) {
      final path = match.group(1)!;
      final moduleName = match.group(2)!;
      logger.fine(() => 'Automatic-module: $moduleName, path: $path');
      modules.add(
        _parse(
          iterator,
          _autoModule.curry2(moduleName, path),
          expectedLine: 'JavaVersion',
        ),
      );
      continue;
    }
    match = _javaModule.matchAsPrefix(line);
    if (match != null) {
      modules.add(_parseModule(match.group(1)!, iterator));
    }
  }
  return CompilationPath(modules: modules, jars: jars);
}

Jar _jar(String path, String javaVersion) =>
    Jar(javaVersion: javaVersion, path: path);

Module _autoModule(String name, String path, String javaVersion) => Module(
  javaVersion: javaVersion,
  name: name,
  path: path,
  automatic: true,
  version: '',
  flags: '',
  requires: const [],
);

T _parse<T>(
  Iterator<String> iterator,
  T Function(String line) create, {
  required String expectedLine,
  String indentation = '  ',
  bool moveNext = true,
}) {
  if (moveNext && !iterator.moveNext()) {
    throw JBuildModuleOutputParserError('Expected $expectedLine line, got EOF');
  }
  final line = iterator.current;
  final prefix = '$indentation$expectedLine:';
  if (line.startsWith(prefix)) {
    final value = line.substring(prefix.length).trim();
    return create(value);
  }
  throw JBuildModuleOutputParserError(
    'Expected $expectedLine line, got "$line"',
  );
}

Module _parseModule(String path, Iterator<String> iterator) {
  final javaVersion = _parse(iterator, identity, expectedLine: 'JavaVersion');
  final name = _parse(iterator, identity, expectedLine: 'Name');
  final version = _parse(iterator, identity, expectedLine: 'Version');
  final flags = _parse(iterator, identity, expectedLine: 'Flags');
  final requires = _parseRequires(iterator);

  logger.fine(() => 'Java module: $name, path: $path');

  return Module(
    javaVersion: javaVersion,
    path: path,
    name: name,
    automatic: false,
    version: version,
    flags: flags,
    requires: requires,
  );
}

List<Requirement> _parseRequires(Iterator<String> iterator) {
  final result = <Requirement>[];
  final requires = _parse(iterator, identity, expectedLine: 'Requires');
  if (requires.isNotEmpty) {
    throw JBuildModuleOutputParserError(
      'Requires line should have no content, but got "$requires"',
    );
  }
  while (iterator.moveNext()) {
    final line = iterator.current;
    if (!line.startsWith('    Module: ')) {
      // assume there's no more modules to parse
      break;
    }
    final name = _parse(
      iterator,
      identity,
      expectedLine: 'Module',
      indentation: '    ',
      // we already moved above to check if this is a Module
      moveNext: false,
    );
    final version = _parse(
      iterator,
      identity,
      expectedLine: 'Version',
      indentation: '      ',
    );
    final flags = _parse(
      iterator,
      identity,
      expectedLine: 'Flags',
      indentation: '      ',
    );
    result.add(Requirement(module: name, version: version, flags: flags));
  }
  return result;
}

class JBuildModuleOutputParserError extends Error {
  final String message;

  JBuildModuleOutputParserError(this.message);

  @override
  String toString() {
    return 'JBuildModuleOutputError{message: $message}';
  }
}
