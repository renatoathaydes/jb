import 'dart:async';
import 'dart:io' hide pid;
import 'dart:isolate';

import 'package:actors/actors.dart';
import 'package:conveniently/conveniently.dart';
import 'package:dartle/dartle.dart';
import 'package:logging/logging.dart';
import 'package:path/path.dart' as p;
import 'package:structured_async/structured_async.dart'
    show FutureCancelled, CancellableFuture;

import 'config.dart' show logger;
import 'java_info.dart';
import 'output_consumer.dart';
import 'utils.dart';
import 'xml_rpc.dart';

typedef JBuildSender = Sendable<JavaCommand, Object?>;

class _Proc {
  final Process _process;
  final int port;
  final String authorizationHeader;
  final int? javaVersion;
  bool _closed = false;

  bool get isClosed => _closed;

  Future<int> get exit => _process.exitCode;

  _Proc(this._process, this.port, this.javaVersion, String token)
    : authorizationHeader = 'Bearer $token';

  bool destroy() {
    if (_closed) return false;
    _closed = true;
    return _process.kill(ProcessSignal.sigkill);
  }
}

final class _JBuildActor implements Handler<JvmExecutorMessage, Object?> {
  final Level _level;
  final bool _colorfulLog;
  final String jbuildJar;
  final String jvmCdsFile;
  final List<String> _javaRuntimeArgs;
  final JavaInfo? javaInfo;
  final Map<String, Future<_JBuildRpc>> _rpc = {};

  // may be set to true by tasks running before compilation.
  bool _forceCompilation = false;

  _JBuildActor(
    this._level,
    this._colorfulLog,
    this.jbuildJar,
    this.jvmCdsFile,
    this._javaRuntimeArgs,
    this.javaInfo,
  );

  @override
  void init() {
    activateLogging(_level, colorfulLog: _colorfulLog);
  }

  Future<_JBuildRpc> _startRpc(
    String jbuildJar,
    String jvmCdsFile,
    List<String> javaRuntimeArgs,
    String workingDirectory,
  ) async {
    final stopwatch = Stopwatch()..start();

    final javaVersion = javaInfo?.majorVersion ?? 0;
    String? sharedArchiveOption;
    if (javaVersion >= 12) {
      sharedArchiveOption = await File(jvmCdsFile).exists()
          ? '-XX:SharedArchiveFile=$jvmCdsFile'
          : '-XX:ArchiveClassesAtExit=$jvmCdsFile';
    }

    final args = [
      // See https://docs.oracle.com/en/java/javase/17/docs/specs/man/java.html#application-class-data-sharing
      ?sharedArchiveOption,
      ...javaRuntimeArgs,
      '-cp',
      jbuildJar,
      'jbuild.cli.RpcMain',
      if (logger.isLoggable(Level.FINE)) '-V',
    ];

    rpcLogger.fine(
      () =>
          'Starting JBuild RPC on Isolate ${Isolate.current.debugName} '
          'on directory $workingDirectory '
          'with args: $args',
    );

    final javaHome = javaInfo?.javaHome;

    // on Windows, run the JVM without a shell, so that destroying the process
    // also stops the JVM: killing the shell would leave the JVM running
    final proc = await Process.start(
      javaHome.vmapOr((home) => p.join(home, 'bin', 'java'), () => 'java'),
      args,
      runInShell: !Platform.isWindows,
      workingDirectory: workingDirectory,
    );

    final pout = proc.stdout.linesDefaultEncoding().asBroadcastStream();
    final lines = await pout.take(3).toList();
    final port = lines.isEmpty ? '' : lines.first;
    final token = lines.length >= 2 ? lines[1] : '';
    // maybe check the java version printed by JBuild matches?
    // final javaVersion = lines.length == 3 ? lines[2] : '';
    final portNumber = int.tryParse(port);
    if (portNumber == null) {
      // could be that the JVM process failed to start, so have a look
      final exitCode = await proc.exitCode.timeout(
        Duration.zero,
        onTimeout: () => 0,
      );
      if (exitCode != 0) {
        throw DartleException(
          message:
              'Failed to start JVM (exit code: $exitCode). Stderr:\n'
              '${await proc.stderr.linesDefaultEncoding().join('\n')}',
        );
      }
      throw DartleException(
        message:
            'Could not obtain port from RpcMain JBuild Process. '
            'Expected the port number to be printed, but got: "$port"',
      );
    }
    if (token.isEmpty) {
      throw DartleException(
        message: 'Could not obtain token from RpcMain JBuild Process',
      );
    }

    stopwatch.stop();
    logger.log(
      profile,
      () =>
          'Initialized JVM version "$javaVersion" in ${elapsedTime(stopwatch)}',
    );

    final perr = proc.stderr.linesDefaultEncoding();
    final stdoutLogger = _RpcExecLogger('stdout', proc.pid);
    final stderrLogger = _RpcExecLogger('stderr', proc.pid);
    pout.listen(stdoutLogger.call);
    perr.listen(stderrLogger.call);

    return _JBuildRpc(
      _Proc(proc, portNumber, javaVersion, token),
      stdoutLogger,
    );
  }

  Future<_JBuildRpc> _getOrStartRpc(String workingDir) async {
    return _rpc.update(
      workingDir,
      (rpc) => rpc,
      ifAbsent: () =>
          _startRpc(jbuildJar, jvmCdsFile, _javaRuntimeArgs, workingDir),
    );
  }

  @override
  Future<Object?> handle(JvmExecutorMessage message) async {
    return switch (message) {
      CurrentJavaVersion() => javaInfo?.version,
      PreviousJavaVersion(version: var v) => _handlePreviousJavaVersion(v),
      ShouldForceCompilation(force: var f) => f.vmap((force) {
        if (force != null) {
          _forceCompilation = force;
        }
        return _forceCompilation;
      }),
      JavaCommand() => _runCommand(message),
    };
  }

  /// Check the current Java version matches the previous version.
  /// Return the current version if it's different, or null otherwise.
  Future<String?> _handlePreviousJavaVersion(String? prevVersion) async {
    final currentVersion = javaInfo?.version;
    if (currentVersion == null) {
      logger.warning(
        'Cannot check current JVM version, check JVM installation',
      );
      return null;
    }
    if (currentVersion == prevVersion) {
      logger.fine('JVM version matches previous build JVM version');
      return null;
    }

    // the JVM version changed, this breaks the CDS file.
    if (await ignoreExceptions(File(jvmCdsFile).delete)) {
      logger.fine(
        () => 'Deleted JVM CSF file since it may be stale: $jvmCdsFile',
      );
    }

    final prevMessage = prevVersion == null
        ? 'no previous build information is available.'
        : 'previous build was on version $prevVersion. ';

    logger.info(
      () =>
          'Current JVM version is $currentVersion, $prevMessage '
          'Will force full recompilation.',
    );

    _forceCompilation = true;

    return currentVersion;
  }

  Future<Object?> _runCommand(JavaCommand command) async {
    final rpc = await _getOrStartRpc(command.workingDir);
    final stopwatch = Stopwatch()..start();
    final Future<Object?> result = _run(command, rpc);

    return result.whenComplete(() {
      logger.log(
        profile,
        () => 'Java command completed in ${elapsedTime(stopwatch)}: $command',
      );
    });
  }

  @override
  Future<void> close() async {
    if (_rpc.isEmpty) {
      logger.finest(
        'JBuild Actor did not use JVM Executor, no need to stop it',
      );
      return;
    }
    await CancellableFuture.group(
      debugName: 'JVM Executors Stopper',
      _rpc.entries.map(
        (entry) => () async {
          final workingDir = entry.key;
          final rpc = await entry.value;
          logger.fine(() => 'Stopping JVM Executor at workingDir: $workingDir');
          try {
            await rpc.stop();
          } catch (e) {
            logger.warning(() => 'Error closing JVM Executor: $e');
          }
        },
      ),
    );
    logger.fine('All JVM Executors stopped');
  }
}

Future<Object?> _run(JavaCommand command, _JBuildRpc rpc) {
  final taskName = command.taskName;
  return switch (command) {
    RunJBuild jb => rpc.runJBuild(
      taskName,
      jb.allArgs.toList(growable: false),
      jb.stdoutConsumer,
    ),
    RunJava(
      classpath: var classpath,
      className: var className,
      methodName: var methodName,
      args: var args,
      constructorData: var constructorData,
    ) =>
      rpc.runJava(
        taskName,
        classpath,
        className,
        methodName,
        args,
        constructorData,
      ),
  };
}

sealed class JvmExecutorMessage {
  const JvmExecutorMessage();
}

/// Message to query for the current Java version.
final class CurrentJavaVersion extends JvmExecutorMessage {
  const CurrentJavaVersion();
}

/// This message is used to ask the JVM Executor whether the Java version
/// has changed since the last build.
/// If it did, the new version is returned, otherwise `null` is returned.
final class PreviousJavaVersion extends JvmExecutorMessage {
  final String? version;

  const PreviousJavaVersion(this.version);
}

/// Message for getting or setting the `force` flag.
/// If non-null is sent, it sets the `force` flag.
/// The value of the `force` flag is always returned.
final class ShouldForceCompilation extends JvmExecutorMessage {
  final bool? force;

  const ShouldForceCompilation([this.force]);
}

sealed class JavaCommand extends JvmExecutorMessage {
  final String taskName;
  final String classpath;

  // This is instantiated when we create the JavaCommand, but NOT when
  // an Actor de-serializes the value.
  final String workingDir = Directory.current.path;

  JavaCommand(this.taskName, this.classpath);

  @override
  String toString() {
    return 'JavaCommand{task: $taskName}';
  }
}

final class RunJBuild extends JavaCommand {
  final List<String> preArgs;
  final String command;
  final List<String> args;
  final Sendable<String, void>? stdoutConsumer;

  RunJBuild(
    String taskName,
    this.preArgs,
    this.command,
    this.args, [
    this.stdoutConsumer,
  ]) : super(taskName, '');

  /// Put pre-args, JBuild command and command args together.
  Iterable<String> get allArgs sync* {
    yield* preArgs;
    yield command;
    yield* args;
  }
}

final class RunJava extends JavaCommand {
  final String className;
  final String methodName;
  final List<Object?> args;
  final List<Object?> constructorData;

  RunJava(
    super.taskName,
    super.classpath,
    this.className,
    this.methodName,
    this.args,
    this.constructorData,
  );
}

/// Create a Java [Actor] which can be used to run JBuild commands and
/// arbitrary Java methods (for jb extensions).
///
/// The Actor sender returns whatever the Java method returned.
Actor<JvmExecutorMessage, Object?> createJavaActor(
  Level level,
  bool colorfulLog,
  String jbuildJar,
  String jvmCdsFile,
  List<String> javaRuntimeArgs,
  JavaInfo? javaInfo,
) {
  return Actor.create(
    wrapHandlerWithCurrentDir(
      () => _JBuildActor(
        level,
        colorfulLog,
        jbuildJar,
        jvmCdsFile,
        javaRuntimeArgs,
        javaInfo,
      ),
    ),
  );
}

/// Marks the end of a request's stdout lines. Must match `RpcMain.REQUEST_END_MARKER` in JBuild.
const _requestEndMarker = 'JBUILD_RPC_REQUEST_END';

/// How long to wait for the end marker of a request before giving up on its stdout lines.
const _requestEndTimeout = Duration(seconds: 10);

class _RpcRequestMetadata {
  final int id;
  final String logPrefix;
  final Sendable<String, void>? stdoutConsumer;
  final _endOfOutput = Completer<void>();

  _RpcRequestMetadata(this.id, this.logPrefix, [this.stdoutConsumer]);

  void addTo(_RpcExecLogger logger) {
    logger.metadataByTrackId[id] = this;
  }

  void removeFrom(_RpcExecLogger logger) {
    logger.metadataByTrackId.remove(id);
  }

  /// Stdout and the HTTP response are read through different channels, so a request's
  /// last stdout lines may still be on their way when its response arrives.
  /// JBuild prints [_requestEndMarker] after the last line, so waiting for it guarantees
  /// the stdout consumer has received all the request's lines.
  void markEndOfOutput() {
    if (!_endOfOutput.isCompleted) _endOfOutput.complete();
  }

  Future<void> awaitEndOfOutput() async {
    try {
      await _endOfOutput.future.timeout(_requestEndTimeout);
    } on TimeoutException {
      rpcLogger.warning(
        () =>
            'Did not receive the end of the output of JBuild request '
            '$id ($logPrefix): some of its output may be missing',
      );
    }
  }
}

/// Class executed by the _JBuildActor in its own Isolate.
class _JBuildRpc {
  final _Proc proc;
  final client = HttpClient();
  final _RpcExecLogger stdoutLogger;
  int _currentMessageIndex = -65536;

  _JBuildRpc(this.proc, this.stdoutLogger);

  /// Run a JBuild command.
  Future<void> runJBuild(
    String taskName,
    Iterable<String> args,
    Sendable<String, void>? stdoutConsumer,
  ) async {
    final trackId = _currentMessageIndex++;
    final Object? result;
    try {
      result = await _runJava('runJBuild', [
        args,
      ], _RpcRequestMetadata(trackId, taskName, stdoutConsumer));
    } on FutureCancelled {
      rpcLogger.fine('Jobs cancelled, forcibly stopping the Java process');
      proc.destroy();
      rethrow;
    }
    if (result is! int) {
      throw DartleException(
        message: 'JBuild did not return an integer: $result',
      );
    }
    if (result != 0) {
      throw DartleException(
        message: 'JBuild execution failed, exit code: $result',
      );
    }
  }

  /// Run a particular class' method with the provided arguments.
  ///
  /// The classpath should include the class and its dependencies if it's not
  /// included in the JBuild jar.
  Future<Object?> runJava(
    String taskName,
    String classpath,
    String className,
    String methodName,
    List<Object?> args,
    List<Object?> constructorData,
  ) async {
    // This class should run the JBuild RpcMain's run method:
    // Object run(String classpath, List<?> constructorData,
    //            String className, String methodName, String... args)
    try {
      return await _runJava('run', [
        classpath,
        constructorData,
        className,
        methodName,
        args,
      ], _RpcRequestMetadata(_currentMessageIndex++, taskName));
    } on FutureCancelled {
      rpcLogger.fine('Jobs cancelled, forcibly stopping the Java process');
      proc.destroy();
      rethrow;
    }
  }

  Future<Object?> _runJava(
    String methodName,
    List<Object> args,
    _RpcRequestMetadata requestMetadata,
  ) async {
    final req = await client.post('localhost', proc.port, '/jbuild');
    req.headers
      ..add('Content-Type', 'text/xml; charset=utf-8')
      ..add('Authorization', proc.authorizationHeader)
      ..add('Track-Id', requestMetadata.id);

    req.add(createRpcMessage(methodName, args));
    requestMetadata.addTo(stdoutLogger);

    var responded = false;
    try {
      final resp = await req.close();
      responded = true;
      if (resp.statusCode == 200) {
        return await parseRpcResponse(resp);
      }
      throw DartleException(
        message:
            'RPC request failed (code=${resp.statusCode}): ${await resp.textUtf8()}',
      );
    } on DartleException {
      rethrow;
    } catch (e) {
      throw DartleException(message: 'RPC request failed: $e');
    } finally {
      // the end marker is only sent by JBuild once it has handled the request
      if (responded) await requestMetadata.awaitEndOfOutput();
      requestMetadata.removeFrom(stdoutLogger);
    }
  }

  Future<void> stop() async {
    try {
      await _sendStopMessage();
    } finally {
      proc.destroy();
    }
  }

  Future<void> _sendStopMessage() async {
    try {
      final req = await client.delete('localhost', proc.port, '/jbuild');
      req.headers.add('Authorization', proc.authorizationHeader);
      final resp = await req.close();
      rpcLogger.finer(
        () => 'RPC Server responded with ${resp.statusCode} to request to stop',
      );
    } catch (e) {
      rpcLogger.finer(
        () =>
            'Got an expected error '
            'after stopping the RPC Server: $e',
      );
    }
  }
}

final _trackIdPattern = RegExp(r'^(-)?\d{1,9}\s');

class _RpcExecLogger extends JbOutputConsumer {
  final String prompt;
  final Map<int, _RpcRequestMetadata> metadataByTrackId = {};

  _RpcExecLogger(this.prompt, super.pid);

  LogColor? _colorFor(Level level) {
    return switch (level) {
      Level.SEVERE => LogColor.red,
      Level.WARNING => LogColor.yellow,
      _ => null,
    };
  }

  @override
  void consume(Level Function(String) getLevel, String line) {
    var prefix = '?';
    var message = line;
    final trackIdEndIndex = _trackIdPattern.firstMatch(line)?.end;
    if (trackIdEndIndex != null) {
      final trackId = int.tryParse(line.substring(0, trackIdEndIndex - 1));
      final metadata = trackId == null ? null : metadataByTrackId[trackId];
      if (metadata != null) {
        prefix = metadata.logPrefix;
        message = line.substring(trackIdEndIndex);
        if (message.trim() == _requestEndMarker) {
          metadata.markEndOfOutput();
          return; // the marker is not logged.
        }
        final stdoutConsumer = metadata.stdoutConsumer;
        if (stdoutConsumer != null) {
          unawaited(stdoutConsumer.send(message));
          return; // the message is not logged as it's been consumed.
        }
      }
    }
    final level = getLevel(message);
    if (!logger.isLoggable(level)) return;
    final color = _colorFor(level);
    final text = '$prefix:$prompt [jvm $pid]: $message';
    logger.log(
      level,
      color != null ? ColoredLogMessage(text, color) : PlainMessage(text),
    );
  }
}
