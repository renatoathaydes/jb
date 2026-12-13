import 'dart:convert';
import 'dart:io';

import 'package:collection/collection.dart';
import 'package:dartle/dartle.dart';
import 'package:jb/jb.dart' show JbFiles;
import 'package:logging/logging.dart' show Level;
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

import '../dartle-src/paths.dart';
import 'pom_test.dart' show nonTransitiveDependency;
import 'test_helper.dart';

const projectsDir = 'test/test-projects';
const helloProjectDir = '$projectsDir/hello';
const emptyProjectDir = '$projectsDir/empty';
const withDepsProjectDir = '$projectsDir/with-deps';
const withSubProjectDir = '$projectsDir/with-sub-project';
const withConflictsProjectDir = '$projectsDir/with-version-conflicts';
const exampleExtensionDir = '$projectsDir/example-extension';
const usesExtensionDir = '$projectsDir/uses-extension';
const sharedExtensionDir = '$projectsDir/with-shared-extension';
const testsProjectDir = '$projectsDir/tests';
const runEnvProjectDir = '$projectsDir/run-env';
const javaModulesProjectDir = '$projectsDir/java-modules';

const _expectedWithSubProjectPom =
    '''\
<?xml version="1.0" encoding="UTF-8"?>
<project xmlns="http://maven.apache.org/POM/4.0.0" xmlns:xsi="http://www.w3.org/2001/XMLSchema-instance" xsi:schemaLocation="http://maven.apache.org/POM/4.0.0 http://maven.apache.org/xsd/maven-4.0.0.xsd">
  <modelVersion>4.0.0</modelVersion>
  <groupId>tests</groupId>
  <artifactId>greetings-app</artifactId>
  <version>1.0</version>
  <name>Greetings App</name>
  <dependencies>
    <dependency>
      <groupId>tests</groupId>
      <artifactId>greetings</artifactId>
      <version>1.0</version>
      <scope>compile</scope>
$nonTransitiveDependency
    </dependency>
  </dependencies>
</project>''';

const _fooJavaFileContents = '''\
package foo;

import jbuild.api.*;

@JbTaskInfo( name = "bar", description = "Bars everything!" )
public final class Bar implements JbTask {
    @Override
    public void run( String... args ) {
        System.out.println( "Hello from Bar!" );
    }
}
''';

void main() {
  activateLogging(Level.INFO);

  // read before any test modifies it, so it can always be restored
  final committedUsesExtensionYaml = File(
    p.join(usesExtensionDir, 'jbuild.yaml'),
  ).readAsStringSync();
  // some tests rewrite this file while the tests are being defined, and their
  // own teardown may not run when tests are filtered out, so restore it here too
  tearDownAll(() => _restoreExtensionProjectYaml(committedUsesExtensionYaml));

  projectGroup(helloProjectDir, 'hello project', () {
    test('can compile basic Java class and cache result', () async {
      final jbResult = await runJb(Directory(helloProjectDir));
      expectSuccess(jbResult);
      expect(
        await File(p.join(helloProjectDir, 'out', 'Hello.class')).exists(),
        isTrue,
      );
      expect(
        await File(p.join(helloProjectDir, JbFiles.dependenciesChecksum))
            .exists(),
        isFalse,
        reason: 'The dependencies checksum file should not be created in a project without any dependencies.',
      );

      final javaResult = await runJava(Directory(helloProjectDir), const [
        '-cp',
        'out',
        'Hello',
      ]);
      expectSuccess(javaResult);
      expect(javaResult.stdout, equals(const ['Hi Dartle!']));
    });
  });

  projectGroup(withDepsProjectDir, 'with-deps project', () {
    test('can install dependencies and compile project', () async {
      final expectedListsSha = await File(
        p.join(
          testMavenRepo,
          'com',
          'example',
          'lists',
          '1.0',
          'lists-1.0.jar.sha1',
        ),
      ).readAsString();
      final jbResult = await runJb(Directory(withDepsProjectDir), const []);
      expectSuccess(jbResult);
      await verifyDependenciesChecksums(Directory(withDepsProjectDir), {
        'com.example:lists:1.0': expectedListsSha,
        'org.slf4j:slf4j-api:1.7.36':
            '6c62681a2f655b49963a5983b8b0950a6120ae14',
        'org.slf4j:slf4j-simple:1.7.36':
            'a41f9cfe6faafb2eb83a1c7dd2d0dfd844e2a936',
      });

      await assertDirectoryContents(
        Directory(p.join(withDepsProjectDir, 'build')),
        [
          'with-deps.jar',
          'compile-libs',
          p.join('compile-libs', 'lists-1.0.pom'),
          p.join('compile-libs', 'lists-1.0.jar'),
          p.join('compile-libs', 'minimal-java-project.jar'),
          p.join('compile-libs', 'slf4j-api-1.7.36.jar'),
          p.join('compile-libs', 'slf4j-api-1.7.36.pom'),
        ],
        reason:
            'Did not create all artifacts.\n\n'
            'Stdout:\n${jbResult.stdout.join('\n')}\n\n'
            'Stderr:\n${jbResult.stderr.join('\n')}',
      );

      final javaResult = await runJava(Directory(withDepsProjectDir), [
        '-cp',
        classpath(['build/with-deps.jar', 'build/compile-libs/*']),
        'com.foo.Foo',
      ]);

      expectSuccess(javaResult);
      expect(javaResult.stdout, equals(const ['Minimal jb project[1, 2, 3]']));
    });

    test('can print dependencies', () async {
      final jbResult = await runJb(Directory(withDepsProjectDir), [
        'dependencies',
        '--no-color',
      ]);
      expectSuccess(jbResult);
      final lines = jbResult.stdout as List<String>;
      final runningTaskIndex = lines.indexWhere(
        (line) => line.endsWith("INFO - Running task 'dependencies'"),
      );
      expect(runningTaskIndex, greaterThan(0));

      final endIndex = lines.indexWhere(
        (line) => line.startsWith("Build succeeded in "),
      );
      expect(endIndex, greaterThan(runningTaskIndex));

      expect(
        lines.sublist(runningTaskIndex + 1, endIndex).join('\n'),
        equals(
          'Project Dependencies:\n'
          'com.example:with-deps:1.2.3:\n'
          '├── com.example:lists:1.0\n'
          '├── example:minimal-sample:latest (local)\n'
          '├── org.slf4j:slf4j-api:1.7.36\n'
          '└── org.slf4j:slf4j-simple:1.7.36\n'
          '    └── org.slf4j:slf4j-api:1.7.36 (-)',
        ),
      );
    });
  });

  projectGroup(withConflictsProjectDir, 'with-version-conflicts project', () {
    tearDown(() async {
      await deleteAll(
        dirs([
          '$withConflictsProjectDir/.jb-cache',
          '$withConflictsProjectDir/build',
        ], includeHidden: true),
      );
    });
    test('can print dependencies', () async {
      final jbResult = await runJb(Directory(withConflictsProjectDir), [
        'dependencies',
        '--no-color',
      ]);
      expectSuccess(jbResult);
      final lines = jbResult.stdout as List<String>;
      final runningTaskIndex = lines.indexWhere(
        (line) => line.endsWith("INFO - Running task 'dependencies'"),
      );
      expect(runningTaskIndex, greaterThan(0));

      final endIndex = lines.indexWhere(
        (line) => line.startsWith("Build succeeded in "),
      );
      expect(endIndex, greaterThan(runningTaskIndex));

      expect(
        lines.sublist(runningTaskIndex + 1, endIndex).join('\n'),
        equals(
          'Project Dependencies:\n'
          'com.athaydes.tests:my-app:0.0.0:\n'
          '├── com.example:with-deps:1.2.3 (local)\n'
          '│   ├── com.example:lists:1.0\n'
          '│   ├── example:minimal-sample:latest (local)\n'
          '│   ├── org.slf4j:slf4j-api:1.7.36\n'
          '│   └── org.slf4j:slf4j-simple:1.7.36\n'
          '│       └── org.slf4j:slf4j-api:1.7.36 (-)\n'
          '├── org.slf4j:slf4j-api:2.0.16\n'
          '└── tests:greetings-app:1.0 (local)\n'
          '    └── tests:greetings:1.0 (local)\n'
          'Dependency tree contains conflicts:\n'
          '  * org.slf4j:slf4j-api:\n'
          '    - 1.7.36: com.example:with-deps:1.2.3\n'
          '    - 2.0.16: (direct dependency)\n',
        ),
      );
    });
  });

  projectGroup(withSubProjectDir, 'with-sub-project project', () {
    tearDown(() async {
      await deleteAll(
        dirs([
          '$withSubProjectDir/greeting/build',
          '$withSubProjectDir/greeting/.jb-cache',
        ], includeHidden: true),
      );
    });

    test('can install dependencies and compile project', () async {
      var jbResult = await runJb(Directory(withSubProjectDir));
      expectSuccess(jbResult);
      await assertDirectoryContents(
        Directory(p.join(withSubProjectDir, 'build')),
        [
          p.join('out'),
          p.join('out', 'app'),
          p.join('out', 'app', 'App.class'),
          p.join('comp'),
          p.join('comp', 'greeting.jar'),
        ],
      );
    });

    test('can run project', () async {
      var jbResult = await runJb(Directory(withSubProjectDir), const [
        'run',
        '--no-color',
      ]);
      expectSuccess(jbResult);
      expect(
        jbResult.stdout.join('\n'),
        contains(RegExp(r'runJavaMainClass \[java \d+\]: Hello Mary!')),
      );
      expect(jbResult.stderr, isEmpty);
    });

    test('can generate POM', () async {
      final tempPom = tempFile(extension: '.xml');
      await tempPom.delete(); // ensure  that the task can create the file
      var jbResult = await runJb(Directory(withSubProjectDir), [
        'generatePom',
        ':${tempPom.path}',
        '--no-color',
      ]);
      expectSuccess(jbResult);
      expect(
        jbResult.stdout.join('\n'),
        contains("Running task 'generatePom'"),
      );
      expect(jbResult.stderr, isEmpty);
      expect(await tempPom.readAsString(), equals(_expectedWithSubProjectPom));
    });
  });

  projectGroup(testsProjectDir, 'tests project', () {
    tearDown(() async {
      await deleteAll(
        dirs([
          // this project depends on the with-sub-project project
          p.join(withSubProjectDir, 'build'),
          p.join(withSubProjectDir, '.jb-cache'),
          p.join(withSubProjectDir, 'greeting/build'),
          p.join(withSubProjectDir, 'greeting/.jb-cache'),
        ], includeHidden: true),
      );
    });

    test('can run Java tests using two levels of sub-projects', () async {
      final jbResult = await runJb(Directory(testsProjectDir), const [
        'test',
        '--no-color',
      ]);
      expectSuccess(jbResult);
      await assertDirectoryContents(
        Directory(p.join(testsProjectDir, 'build')),
        [
          p.join('out', 'tests', 'AppTest.class'),
          p.join('comp', 'greeting.jar'),
          p.join('runtime', 'app', 'App.class'),
        ],
        checkLength: false,
      ); // build/runtime will contain test lib jars

      const asciiResults =
          '+-- JUnit Jupiter [OK]\n'
          '| \'-- AppTest [OK]\n'
          '|   +-- canGetNameFromArgs() [OK]\n'
          '|   \'-- canGetDefaultName() [OK]\n'
          '\'-- JUnit Vintage [OK]\n';
      const unicodeResults =
          '├─ JUnit Jupiter ✔\n'
          '│  └─ AppTest ✔\n'
          '│     ├─ canGetNameFromArgs() ✔\n'
          '│     └─ canGetDefaultName() ✔\n'
          '└─ JUnit Vintage ✔\n';

      expect(
        jbResult.stdout.join('\n'),
        anyOf(contains(unicodeResults), contains(asciiResults)),
      );
    }, testOn: '!windows');

    test('test task triggers compile as dependency from clean state', () async {
      final jbResult = await runJb(Directory(testsProjectDir), [
        'test',
        '--no-color',
      ]);
      expectSuccess(jbResult);
      final output = jbResult.stdout.join('\n');
      expect(
        output,
        contains("Running task 'compile'"),
        reason: 'compile task should run as a dependency of test',
      );
      expect(
        output,
        contains("Running task 'test'"),
        reason: 'test task should run',
      );
    });

    test(
      'test runner checksum is recorded, and a wrong one fails the build',
      () async {
        final checksumFile = File(
          p.join(testsProjectDir, JbFiles.testRunnerChecksum),
        );
        const runnerPrefix =
            'org.junit.platform:junit-platform-console-standalone:';

        final jbResult = await runJb(Directory(testsProjectDir), const [
          'downloadTestRunner',
          '--no-color',
        ]);
        expectSuccess(jbResult);
        final recorded = (await checksumFile.readAsLines()).singleWhere(
          (line) => line.startsWith(runnerPrefix),
          orElse: () => fail('no test runner checksum was recorded'),
        );
        expect(recorded.split(' ').last, matches(RegExp(r'^[0-9a-f]{40}$')));

        // a wrong recorded checksum must fail the build, as for project dependencies
        final coordinates = recorded.substring(0, recorded.lastIndexOf(' '));
        final wrongChecksum = '0' * 40;
        await checksumFile.writeAsString('$coordinates $wrongChecksum\n');
        await deleteAll(
          dirs([
            p.join(testsProjectDir, '.jb-cache', 'test-runner'),
          ], includeHidden: true),
        );

        final result = await runJb(Directory(testsProjectDir), const [
          'downloadTestRunner',
          '--no-color',
        ]);
        expect(result.exitCode, isNot(0));
        expect(
          [...result.stdout, ...result.stderr].join('\n'),
          contains('Checksum mismatch for $runnerPrefix'),
        );
      },
    );

    test('can run single Java test', () async {
      // install compile dependencies and check they are installed
      final jbInstallResult = await runJb(Directory(testsProjectDir), const [
        'installCompileDependencies',
        '--no-color',
      ]);
      expectSuccess(jbInstallResult);
      await assertDirectoryContents(
        Directory(p.join(testsProjectDir, 'build', 'comp')),
        ['app', p.join('app', 'App.class')],
        checkLength: false,
      );
      // the dependencies.sum file must exist after install tasks run
      expect(
        await File(p.join(testsProjectDir, 'dependencies.sum')).exists(),
        isTrue,
      );

      // run the test
      final jbResult = await runJb(Directory(testsProjectDir), const [
        'test',
        ':--include-tag',
        ':t1',
        '--no-color',
      ]);
      expectSuccess(jbResult);
      const asciiResults =
          '+-- JUnit Jupiter [OK]\n'
          '| \'-- AppTest [OK]\n'
          '|   \'-- canGetDefaultName() [OK]\n'
          '\'-- JUnit Vintage [OK]\n';
      const unicodeResults =
          '├─ JUnit Jupiter ✔\n'
          '│  └─ AppTest ✔\n'
          '│     └─ canGetDefaultName() ✔\n'
          '└─ JUnit Vintage ✔\n';

      expect(
        jbResult.stdout.join('\n'),
        anyOf(contains(unicodeResults), contains(asciiResults)),
      );

      // verify that the test-reports were generated
      await assertDirectoryContents(
        Directory(p.join(testsProjectDir, 'build', 'test-reports')),
        ['TEST-junit-jupiter.xml', 'TEST-junit-vintage.xml'],
      );

      // clean everything and make sure it did clean everything
      final jbCleanResult = await runJb(Directory(testsProjectDir), const [
        'clean',
        '--no-color',
      ]);
      expectSuccess(jbCleanResult);

      await assertDirectoryContents(
        Directory(p.join(testsProjectDir, 'build')),
        const [],
      );

      // clean tasks do not clean dependencies.sum
      expect(
        await File(p.join(testsProjectDir, 'dependencies.sum')).exists(),
        isTrue,
      );
    });
  });

  projectGroup(exampleExtensionDir, 'extension project', () {
    test('can compile extension project', () async {
      var jbResult = await runJb(Directory(exampleExtensionDir));
      expectSuccess(jbResult);
      await verifyDependenciesChecksums(Directory(exampleExtensionDir), {
        'com.athaydes.jbuild:jbuild-api:0.10.0':
            'a1e84f7d2602bf5071fc3990bc65ea2402743590',
      });
      await assertDirectoryContents(
        Directory(p.join(exampleExtensionDir, 'build')),
        [
          'example-extension.jar',
          'compile-libs',
          p.join('compile-libs', 'jbuild-api-0.10.0.pom'),
          p.join('compile-libs', 'jbuild-api-0.10.0.jar'),
        ],
      );
    });
  });

  projectGroup(usesExtensionDir, 'uses dependency extension with wrong checksum', () {
    final extensionDir = p.join(
      usesExtensionDir,
      '.jb-cache',
      'extension-dependencies',
      'com.example#example-extension#1.0',
    );
    final wrongChecksum = '0' * 40;

    setUp(() async {
      // start from the committed file, as the loop above may have rewritten it
      await _restoreExtensionProjectYaml(committedUsesExtensionYaml);
      _changeExtensionProjectYaml('com.example:example-extension:1.0');
    });

    tearDown(() async {
      await _restoreExtensionProjectYaml(committedUsesExtensionYaml);
      await deleteAll(
        MultiFileCollection([
          dirs([extensionDir], includeHidden: true),
          file(p.join(usesExtensionDir, JbFiles.extensionDependenciesChecksum)),
        ]),
      );
    });

    test(
      'fails when downloaded jar does not match the recorded checksum',
      () async {
        // record a wrong checksum, and make sure the extension is downloaded again
        await File(
          p.join(usesExtensionDir, JbFiles.extensionDependenciesChecksum),
        ).writeAsString('com.example:example-extension:1.0 $wrongChecksum\n');
        await deleteAll(dir(extensionDir));

        final result = await runJb(Directory(usesExtensionDir), const [
          'sample-task',
          '--no-color',
        ]);

        expect(result.exitCode, isNot(0));
        expect(
          [...result.stdout, ...result.stderr].join('\n'),
          contains(
            'Checksum mismatch for com.example:example-extension:1.0: '
            'expected $wrongChecksum',
          ),
        );
        expect(
          Directory(extensionDir).existsSync(),
          isFalse,
          reason: 'the jars that do not match must not be kept',
        );
      },
    );
  });

  for (var i = 0; i < 2; i++) {
    // first iteration: use the extension as a dependency
    final kind = (i == 0) ? 'dependency' : 'local';
    projectGroup(usesExtensionDir, 'uses $kind extension project', () {
      // the YAML must be selected when the tests run, not when they are defined,
      // as the tests of other groups rewrite it in the meantime
      setUp(() async {
        await _restoreExtensionProjectYaml(committedUsesExtensionYaml);
        if (kind == 'dependency') {
          _changeExtensionProjectYaml('com.example:example-extension:1.0');
        }
      });

      tearDown(() async {
        await _restoreExtensionProjectYaml(committedUsesExtensionYaml);
        await deleteAll(
          MultiFileCollection([
            dirs([
              // uses the example extension project
              p.join(exampleExtensionDir, 'build'),
              p.join(exampleExtensionDir, '.jb-cache'),
              p.join(usesExtensionDir, 'output-resources'),
              p.join(exampleExtensionDir, 'src', 'foo'),
            ], includeHidden: true),
            // these files are created by the test
            file(p.join(usesExtensionDir, 'input-resources', 'new.txt')),
            file(
              p.join(usesExtensionDir, JbFiles.extensionDependenciesChecksum),
            ),
          ]),
        );
      });

      test('does not start the JVM to load an unchanged extension', () async {
        // the first run loads the extension, which may need the JVM
        expectSuccess(
          await runJb(Directory(usesExtensionDir), const [
            'sample-task',
            '--no-color',
          ]),
        );

        // a task which does not need the JVM must not start it to load the extension
        final result = await runJb(Directory(usesExtensionDir), const [
          '-l',
          'debug',
          'showJbConfiguration',
          '--no-color',
        ]);
        expectSuccess(result);
        expect(
          [...result.stdout, ...result.stderr].join('\n'),
          isNot(contains('Starting JBuild RPC')),
        );
      });

      test('reloads the extension when its task configuration changes', () async {
        final yamlFile = File(p.join(usesExtensionDir, 'jbuild.yaml'));
        final original = await yamlFile.readAsString();
        try {
          await yamlFile.writeAsString(
            original.replaceAll(
              'extensions: ["*.txt"]',
              'extensions: ["*.md"]',
            ),
          );
          // the task summary depends on the configuration, so the JVM is needed
          final changed = await runJb(Directory(usesExtensionDir), const [
            '-l',
            'debug',
            'showJbConfiguration',
            '--no-color',
          ]);
          expectSuccess(changed);
          expect(
            [...changed.stdout, ...changed.stderr].join('\n'),
            contains('Starting JBuild RPC'),
          );

          // and once reloaded, it is not loaded again
          final unchanged = await runJb(Directory(usesExtensionDir), const [
            '-l',
            'debug',
            'showJbConfiguration',
            '--no-color',
          ]);
          expectSuccess(unchanged);
          expect(
            [...unchanged.stdout, ...unchanged.stderr].join('\n'),
            isNot(contains('Starting JBuild RPC')),
          );
        } finally {
          await yamlFile.writeAsString(original);
        }
      });

      test('can run custom task defined by extension project', () async {
        var jbResult = await runJb(Directory(usesExtensionDir), const [
          'sample-task',
          '--no-color',
        ]);
        expectSuccess(jbResult);
        expect(
          jbResult.stdout.join('\n'),
          contains('Extension task running: SampleTask'),
        );
      }, timeout: const Timeout(Duration(seconds: 10)));

      test(
        'can run custom task defined by extension project from another dir',
        () async {
          var jbResult = await runJb(Directory(projectsDir), [
            'copyFile',
            '--no-color',
            '-p',
            p.basename(usesExtensionDir),
          ]);
          expectSuccess(jbResult);

          // ensure we did not copy the file to the wrong place
          expect(
            await Directory(p.join(projectsDir, 'output-resources')).exists(),
            isFalse,
          );

          await assertDirectoryContents(
            Directory(p.join(usesExtensionDir, 'output-resources')),
            ['hello.txt', 'bye.txt'],
          );
          expect(
            await File(
              p.join(usesExtensionDir, 'output-resources', 'hello.txt'),
            ).readAsString(),
            equals('Hello'),
          );
          expect(
            await File(p.join(usesExtensionDir, 'output-resources', 'bye.txt'))
                .readAsString(),
            equals('Bye'),
          );

          // should not run again as the task output is cached
          jbResult = await runJb(Directory(projectsDir), [
            'copyFile',
            '--no-color',
            '-p',
            p.basename(usesExtensionDir),
          ]);
          expectSuccess(jbResult);
          expect(
            jbResult.stdout.where(
              (String line) => line.endsWith('to output-resources directory'),
            ),
            isEmpty,
          );
          expect(jbResult.stdout, hasLength(greaterThan(2)));
          expect(lastItems(2, jbResult.stdout), [
            endsWith('${toCurrentOsPath(usesExtensionDir)} is up-to-date'),
            startsWith('Build succeeded in '),
          ]);

          if (kind == 'local') {
            // modify a file in the extension project (adds task "bar")
            await Directory(p.join(exampleExtensionDir, 'src', 'foo')).create();
            await File(p.join(exampleExtensionDir, 'src', 'foo', 'Bar.java'))
                .writeAsString(_fooJavaFileContents);

            // run the task "bar" newly defined by the extension project
            jbResult = await runJb(Directory(projectsDir), [
              'bar',
              '-l',
              'debug',
              '--no-color',
              '-p',
              p.basename(usesExtensionDir),
            ]);
            expectSuccess(jbResult);
            expect(jbResult.stdout, isA<List<String>>());
            var lines = (jbResult.stdout as List<String>)
                .where(
                  (line) =>
                      line.contains('=========') ||
                      line.contains('INFO - Executing ') ||
                      line.contains('Running task ') ||
                      line.endsWith('Hello from Bar!'),
                )
                .toList();
            var loadingLineIndex =
                lines.indexed
                    .where(
                      (e) => e.$2.endsWith(
                        '========= Loading jb extension project: ../example-extension =========',
                      ),
                    )
                    .map((e) => e.$1)
                    .firstOrNull ??
                fail('Could not find line for Loading extension');

            // the extension project is loaded by its own build run first
            expect(lines.length, greaterThan(loadingLineIndex + 8));
            loadingLineIndex++;
            expect(
              lines[loadingLineIndex++],
              endsWith(
                'Executing 3 tasks out of a total of 3 tasks: '
                '1 task selected, 2 dependencies',
              ),
            );
            expect(
              lines[loadingLineIndex++],
              endsWith("Running task '_buildExtension#my-extension'"),
            );

            // the extension project is re-compiled
            expect(
              lines[loadingLineIndex++],
              endsWith(
                'Executing 3 tasks out of a '
                'total of 24 tasks: 2 tasks selected, 1 requirement, '
                '6 dependencies, 6 up-to-date',
              ),
            );
            expect(
              lines[loadingLineIndex++],
              endsWith(" Running task 'checkJavaVersion'"),
            );
            expect(
              lines[loadingLineIndex++],
              endsWith(" Running task 'compile'"),
            );
            expect(
              lines[loadingLineIndex++],
              endsWith(" Running task 'installRuntimeDependencies'"),
            );
            expect(
              lines[loadingLineIndex++],
              endsWith(
                "Running task '_checkExtensionJavaVersion#my-extension'",
              ),
            );
            expect(
              lines[loadingLineIndex++],
              endsWith("Running task '_loadExtension#my-extension'"),
            );
            expect(
              lines[loadingLineIndex++],
              endsWith("========= jb extension loaded ========="),
            );
            expect(lines[loadingLineIndex++], contains("Executing 1 task"));
            expect(
              lines[loadingLineIndex++],
              endsWith("Running task 'bar#my-extension'"),
            );

            // the new custom task is run
            expect(
              lines[loadingLineIndex++],
              matches(RegExp(r'^\?:stdout \[jvm \d+]: Hello from Bar!$')),
            );

            // change the inputs and make sure the previous task runs incrementally
            await File(p.join(usesExtensionDir, 'input-resources', 'new.txt'))
                .writeAsString('hello there');

            jbResult = await runJb(Directory(projectsDir), [
              'copyFile',
              '--no-color',
              '-p',
              p.basename(usesExtensionDir),
            ]);
            expectSuccess(jbResult);

            expect(
              jbResult.stdout,
              contains(
                matches(
                  RegExp(
                    r'^copyFile:stdout \[jvm \d+]: '
                    r'Copying 1 file\(s\) to output-resources directory$',
                  ),
                ),
              ),
            );
            await assertDirectoryContents(
              Directory(p.join(usesExtensionDir, 'output-resources')),
              ['hello.txt', 'bye.txt', 'new.txt'],
            );

            // remove the new task
            await deleteAll(dir(p.join(exampleExtensionDir, 'src', 'foo')));
          }

          // ensure that the task no longer exists
          jbResult = await runJb(Directory(projectsDir), [
            'bar',
            '--no-color',
            '-p',
            p.basename(usesExtensionDir),
          ]);

          expect(jbResult.exitCode, isNot(0));
          expect(
            jbResult.stdout,
            contains(matches(RegExp(r" Task 'bar' does not exist$"))),
          );
        },
        timeout: const Timeout(Duration(seconds: 15)),
      );

      test(
        'can run custom task with config defined by extension project',
        () async {
          var jbResult = await runJb(Directory(usesExtensionDir), const [
            'copyFile',
            '--no-color',
          ]);
          expectSuccess(jbResult);
          expect(
            jbResult.stdout,
            contains(
              matches(
                RegExp(
                  r'^copyFile:stdout \[jvm \d+]: '
                  r'Copying 2 file\(s\) to output-resources directory$',
                ),
              ),
            ),
          );
          await assertDirectoryContents(
            Directory(p.join(usesExtensionDir, 'output-resources')),
            ['hello.txt', 'bye.txt'],
          );
          expect(
            await File(
              p.join(usesExtensionDir, 'output-resources', 'hello.txt'),
            ).readAsString(),
            equals('Hello'),
          );
          expect(
            await File(p.join(usesExtensionDir, 'output-resources', 'bye.txt'))
                .readAsString(),
            equals('Bye'),
          );

          // should not run again as the task output is cached
          jbResult = await runJb(Directory(usesExtensionDir), const [
            'copyFile',
            '--no-color',
          ]);
          expectSuccess(jbResult);
          expect(
            jbResult.stdout.where(
              (String line) => line.endsWith('to output-resources directory'),
            ),
            isEmpty,
          );
          expect(jbResult.stdout, hasLength(greaterThan(2)));
          expect(lastItems(2, jbResult.stdout), [
            endsWith('${toCurrentOsPath(usesExtensionDir)} is up-to-date'),
            startsWith('Build succeeded in '),
          ]);

          // change the inputs and make sure the task runs incrementally
          await File(p.join(usesExtensionDir, 'input-resources', 'new.txt'))
              .writeAsString('hello there');

          jbResult = await runJb(Directory(usesExtensionDir), const [
            'copyFile',
            '--no-color',
          ]);
          expectSuccess(jbResult);

          expect(
            jbResult.stdout,
            contains(
              matches(
                RegExp(
                  r'^copyFile:stdout \[jvm \d+]: '
                  r'Copying 1 file\(s\) to output-resources directory$',
                ),
              ),
            ),
          );
          await assertDirectoryContents(
            Directory(p.join(usesExtensionDir, 'output-resources')),
            ['hello.txt', 'bye.txt', 'new.txt'],
          );

          await File(p.join(usesExtensionDir, 'input-resources', 'new.txt'))
              .delete();

          jbResult = await runJb(Directory(usesExtensionDir), const [
            'copyFile',
            '--no-color',
          ]);
          expectSuccess(jbResult);

          expect(
            jbResult.stdout,
            contains(
              matches(
                RegExp(
                  r'^copyFile:stdout \[jvm \d+]: '
                  r'Deleted new.txt$',
                ),
              ),
            ),
          );
          await assertDirectoryContents(
            Directory(p.join(usesExtensionDir, 'output-resources')),
            ['hello.txt', 'bye.txt'],
          );

          // skip on Windows because the jar command fails due to the jar being
          // used by another process.
        },
        timeout: const Timeout(Duration(seconds: 20)),
        testOn: '!windows',
      );
    });
  }

  projectGroup(usesExtensionDir, 'uses two extension projects', () {
    late String otherExtensionPath;

    setUp(() async {
      otherExtensionPath = await _copyExampleExtension('other-extension');
      await _useTwoExtensionProjects(otherExtensionPath);
    });

    tearDown(() async {
      await _restoreExtensionProjectYaml(committedUsesExtensionYaml);
      await deleteAll(
        dirs([
          p.join(exampleExtensionDir, 'build'),
          p.join(exampleExtensionDir, '.jb-cache'),
          p.join(usesExtensionDir, 'output-resources'),
          p.join('build', 'test-extensions'),
        ], includeHidden: true),
      );
      await deleteAll(
        files([p.join(exampleExtensionDir, JbFiles.dependenciesChecksum)]),
      );
    });

    test('ambiguous extension task must be qualified to run', () async {
      // 'copyFile' is defined by both extension projects, so it is ambiguous
      final ambiguous = await runJb(Directory(usesExtensionDir), const [
        'copyFile',
        '--no-color',
      ]);
      expect(
        ambiguous.exitCode,
        isNot(0),
        reason: 'unqualified ambiguous task should fail',
      );
      expect(
        [...ambiguous.stdout, ...ambiguous.stderr].join('\n'),
        contains(
          "Invocation problem: Invocation 'copyFile' is ambiguous, it could match tasks "
          '"copyFile#other-extension", "copyFile#my-extension"',
        ),
      );
      expect(
        Directory(p.join(usesExtensionDir, 'output-resources')).existsSync(),
        isFalse,
        reason: 'ambiguous task must not run',
      );

      // each qualified name runs its own task without problems
      for (final qualified in const [
        'copyFile#my-extension',
        'copyFile#other-extension',
      ]) {
        final jbResult = await runJb(Directory(usesExtensionDir), [
          qualified,
          '--no-color',
        ]);
        expectSuccess(jbResult);
        expect(
          jbResult.stdout,
          contains(endsWith("Running task '$qualified'")),
        );
        await assertDirectoryContents(
          Directory(p.join(usesExtensionDir, 'output-resources')),
          ['hello.txt', 'bye.txt'],
        );
        await deleteAll(dirs([p.join(usesExtensionDir, 'output-resources')]));
      }
    }, timeout: const Timeout(Duration(seconds: 60)));
  });

  projectGroup(
    sharedExtensionDir,
    'project and its dependency share an extension',
    () {
      // the bug only shows when each project computes the extension's paths from scratch
      final caches = [
        p.join(exampleExtensionDir, 'build'),
        p.join(exampleExtensionDir, '.jb-cache'),
        p.join(sharedExtensionDir, 'app', 'build'),
        p.join(sharedExtensionDir, 'app', '.jb-cache'),
        p.join(sharedExtensionDir, 'sub', 'build'),
        p.join(sharedExtensionDir, 'sub', '.jb-cache'),
      ];

      setUp(() async {
        await deleteAll(dirs(caches, includeHidden: true));
      });

      tearDown(() async {
        await deleteAll(dirs(caches, includeHidden: true));
      });

      test('compiles when the root project and its dependency use the same extension', () async {
        // both projects compute the compilation path of the same extension
        final jbResult = await runJb(
          Directory(p.join(sharedExtensionDir, 'app')),
          const ['compile', '--no-color'],
        );
        expectSuccess(jbResult);
        expect(
          [...jbResult.stdout, ...jbResult.stderr].join('\n'),
          isNot(contains('Not expecting JBuild module output')),
        );
      }, timeout: const Timeout(Duration(seconds: 120)));
    },
  );

  projectGroup(runEnvProjectDir, 'Run with Env Var project', () {
    test('can run Java class that uses the environment', () async {
      var jbResult = await runJb(Directory(runEnvProjectDir), const ['run']);
      expectSuccess(jbResult);
      expect(jbResult.stdout.join('\n'), contains("MY_VAR is 'hello jbuild'"));
    }, timeout: const Timeout(Duration(seconds: 10)));
  });

  projectGroup(javaModulesProjectDir, 'Java Modules Project', () {
    test('can build simple Java module', () async {
      final mod1 = p.join(javaModulesProjectDir, 'mod1');
      var jbResult = await runJb(Directory(mod1));
      expectSuccess(jbResult);
      await expectCompilationPath(mod1, modules: {'org.slf4j'});
    }, timeout: const Timeout(Duration(seconds: 10)));

    test('can compile Java module that depends on jars and modules', () async {
      final mod2 = p.join(javaModulesProjectDir, 'mod2');
      var jbResult = await runJb(Directory(mod2));
      expectSuccess(jbResult);
      await expectCompilationPath(mod2, modules: {'mod.one', 'org.slf4j'});
    }, timeout: const Timeout(Duration(seconds: 10)));

    test('can run Java module that depends on jars and modules', () async {
      final mod2 = p.join(javaModulesProjectDir, 'mod2');
      var jbResult = await runJb(Directory(mod2), const ['run']);
      expectSuccess(jbResult);
      await expectCompilationPath(
        mod2,
        modules: {'mod.one', 'mod.two', 'org.slf4j.simple', 'org.slf4j'},
        runtime: true,
      );
      expect(jbResult.stdout.join('\n'), contains("M1{value=This is M1}"));
    }, timeout: const Timeout(Duration(seconds: 10)));

    test('can recompile module project incrementally', () async {
      final mod1 = p.join(javaModulesProjectDir, 'mod1');
      final mod2 = p.join(javaModulesProjectDir, 'mod2');
      final m1File = File(p.join(mod1, 'src', 'm1', 'M1.java'));
      final originalContent = await m1File.readAsString();
      addTearDown(() => m1File.writeAsString(originalContent));

      // First build (full compilation)
      var jbResult = await runJb(Directory(mod1));
      expectSuccess(jbResult);

      final jarFile = File(p.join(mod1, 'build', 'mod1.jar'));
      expect(await jarFile.exists(), isTrue);

      // Modify M1.java (not module-info.java) to trigger incremental build
      await m1File.writeAsString(
        originalContent.replaceFirst(
          '"M1{value=" + value + "}"',
          '"M1{val=" + value + "!}"',
        ),
      );

      // Second build (incremental - should use classpath mode for modules)
      jbResult = await runJb(Directory(mod1), const ['--no-color']);
      expectSuccess(jbResult);
      expect(jbResult.stdout.join('\n'), contains("Running task 'compile'"));

      // run mod2 to confirm the mod1 change was picked up and is valid
      jbResult = await runJb(Directory(mod2), const ['run', '--no-color']);
      expectSuccess(jbResult);

      // make sure the compile task of m1 did not run again
      expect(
        outputOfProjectDependencies(jbResult).join('\n'),
        allOf(
          contains("Running task 'installRuntimeDependencies'"),
          isNot(contains("Running task 'compile'")),
        ),
      );

      // assert that the change was actually picked up
      expect(jbResult.stdout.join('\n'), contains("M1{val=This is M1!}"));
    }, timeout: const Timeout(Duration(seconds: 20)));

    test('changing module-info.java causes full re-compilation', () async {
      final mod1 = p.join(javaModulesProjectDir, 'mod1');
      final moduleInfoFile = File(p.join(mod1, 'src', 'module-info.java'));
      final originalContent = await moduleInfoFile.readAsString();
      addTearDown(() => moduleInfoFile.writeAsString(originalContent));

      // First build (full compilation)
      var jbResult = await runJb(Directory(mod1));
      expectSuccess(jbResult);

      // Modify module-info.java (should trigger full re-compilation)
      await moduleInfoFile.writeAsString('''module mod.one {
            requires org.slf4j;
        }''');

      // Second build - should fall back to full compilation
      jbResult = await runJb(Directory(mod1), const [
        '--no-color',
        '-l',
        'debug',
      ]);
      expectSuccess(jbResult);
      expect(
        jbResult.stdout.join('\n'),
        allOf(
          contains("Collected 1 input and 0 output change(s) for 'compile'"),
          contains(
            'module-info.java changed, falling back to full module compilation',
          ),
        ),
      );
    }, timeout: const Timeout(Duration(seconds: 20)));
  }, subDirectories: ['mod1', 'mod2']);

  Future<void> cleanupEmptyProjectDir() async {
    await for (final entity in Directory(emptyProjectDir).list()) {
      if (entity.path.endsWith('.gitkeep')) continue;
      try {
        await entity.delete(recursive: true);
      } on PathAccessException catch (e) {
        print("cleanupEmptyProjectDir: UNABLE TO CLEANUP: $e");
      }
    }
  }

  projectGroup(emptyProjectDir, 'jb create', () {
    test('can create and run a jb project', () async {
      final jbProc = await startJb(Directory(emptyProjectDir), const [
        'create',
        '--no-color',
      ]);
      addTearDown(jbProc.kill);
      addTearDown(cleanupEmptyProjectDir);
      final out = jbProc.stdout.transform(utf8.decoder).asBroadcastStream();
      expect(await out.first, equals('Please enter a project group ID: '));
      jbProc.stdin.writeln('testing.foo');
      expect(
        await out.first,
        equals('\nEnter the artifact ID of this project: '),
      );
      jbProc.stdin.writeln();
      expect(
        await out.first,
        equals('\nEnter the root package [testing.foo.my_app]: '),
      );
      jbProc.stdin.writeln('testing.foo');
      expect(
        await out.first,
        equals('\nWould you like to create a test module [Y/n]? '),
      );
      jbProc.stdin.writeln('n');
      expect(
        await out.first,
        equals(
          '\nSelect a project type:\n'
          '  1. basic project.\n'
          '  2. jb extension.\n'
          'Choose [1]: ',
        ),
      );
      jbProc.stdin.writeln();
      expect(await out.first, startsWith('\njb project created at '));
      expect(await jbProc.exitCode, isZero);

      await assertDirectoryContents(Directory(emptyProjectDir), [
        '.gitkeep',
        'jbuild.yaml',
        'src',
        p.join('src', 'testing'),
        p.join('src', 'testing', 'foo'),
        p.join('src', 'testing', 'foo', 'Main.java'),
      ]);

      // ensure everything is valid by running a build
      final runResult = await runJb(Directory(emptyProjectDir), const ['run']);
      expectSuccess(runResult);
      expect(runResult.stdout.join('\n'), contains('Hello world!'));
    }, timeout: const Timeout(Duration(seconds: 15)));

    test('can create and test a jb project', () async {
      final jbProc = await startJb(
        Directory(emptyProjectDir),
        const ['create', '--no-color'],
        // freeze the test lib versions so the tests work on Java 11 forever
        const {
          'ASSERTJ_VERSION': '3.27.3',
          'JUNIT_JUPITER_API_VERSION': '5.8.2',
        },
      );
      addTearDown(jbProc.kill);
      addTearDown(cleanupEmptyProjectDir);

      // group ID
      jbProc.stdin.writeln('testing.foo');
      // artifact ID
      jbProc.stdin.writeln();
      // root package
      jbProc.stdin.writeln('testing.foo');
      // test module?
      jbProc.stdin.writeln('y');
      // 1. basic, 2. jb-extension
      jbProc.stdin.writeln('1');
      // done
      expect(await jbProc.exitCode, isZero);

      // ensure everything is valid by running a build
      final runResult = await runJb(Directory(emptyProjectDir), const [
        '-p',
        'test',
        'test',
      ]);
      expectSuccess(runResult);
      final allOutput = runResult.stdout.join('\n');
      expect(allOutput, contains('Test run finished after '));
      expect(allOutput, contains(' 1 tests found '));
      expect(allOutput, contains(' 1 tests successful '));
    }, timeout: const Timeout(Duration(seconds: 15)));

    test('cannot configure non-existing tasks', () async {
      addTearDown(cleanupEmptyProjectDir);
      await File(p.join(emptyProjectDir, 'jbuild.json')).writeAsString(
        '{'
        ' "module": "test",'
        ' "foo": { "bar": "zort" }'
        '}',
      );
      await Directory(p.join(emptyProjectDir, 'src')).create();
      await File(p.join(emptyProjectDir, 'src', 'Hi.java'))
          .writeAsString('class Hi {}');

      final runResult = await runJb(Directory(emptyProjectDir));
      expect(runResult.exitCode, isNot(0));
      final allOutput = runResult.stdout.join('\n');
      expect(
        allOutput,
        contains(
          'The following keys are not jb configuration entries, '
          'nor custom tasks configurations: "foo"',
        ),
      );
    }, timeout: const Timeout(Duration(seconds: 15)));
  });
}

/// Changes the YAML file to use the given location.
///
/// Returns the exact contents of the file so it can be restored.
String _changeExtensionProjectYaml(String locationToUse) {
  const lineMarker = '# line marker for extension project location';
  final yamlFile = File(p.join(usesExtensionDir, 'jbuild.yaml'));
  final originalContents = yamlFile.readAsStringSync();
  // on Windows the file may be checked out with CRLF line endings
  final eol = originalContents.contains('\r\n') ? '\r\n' : '\n';
  // single-quoted YAML scalar: backslashes in Windows paths are taken literally
  final repoPath = p.join(Directory.current.path, testMavenRepo);
  final yamlRepoPath = "'${repoPath.replaceAll("'", "''")}'";
  final lines = originalContents.split(RegExp(r'\r?\n')).map((line) {
    if (line.endsWith(lineMarker)) {
      return '  - $locationToUse $lineMarker$eol'
          'repositories: [$yamlRepoPath]';
    }
    // dependency extensions name their tasks after the artifact (see dependency_extension.dart)
    if (locationToUse.contains(':') && line.startsWith('"copyFile#')) {
      return '"copyFile#example-extension":';
    }
    return line;
  });
  yamlFile.writeAsStringSync(lines.join(eol));
  return originalContents;
}

/// Copies the example extension project (its sources and jbuild.yaml) into a
/// directory under the gitignored `build` directory, renaming its module to
/// [module]. Returns the path to that copy, relative to [usesExtensionDir].
///
/// The copy must live inside the project: jb only accepts local extension paths
/// starting with `.`, and an absolute path or a path on another drive (the
/// system temp directory on Windows CI) cannot be expressed relative to it.
Future<String> _copyExampleExtension(String module) async {
  final copyDir = p.join('build', 'test-extensions', module);
  await deleteAll(dirs([copyDir]));
  await for (final entity in Directory(
    p.join(exampleExtensionDir, 'src'),
  ).list(recursive: true)) {
    if (entity is File) {
      final target = p.join(
        copyDir,
        'src',
        p.relative(entity.path, from: p.join(exampleExtensionDir, 'src')),
      );
      await File(target).parent.create(recursive: true);
      await entity.copy(target);
    }
  }
  final yaml = await File(p.join(exampleExtensionDir, 'jbuild.yaml'))
      .readAsString();
  const originalModule = 'module: my-extension';
  if (!yaml.contains(originalModule)) {
    fail('example extension jbuild.yaml does not declare $originalModule');
  }
  await File(p.join(copyDir, 'jbuild.yaml'))
      .writeAsString(yaml.replaceFirst(originalModule, 'module: $module'));
  return p
      .relative(p.absolute(copyDir), from: p.absolute(usesExtensionDir))
      .replaceAll(r'\', '/');
}

/// Rewrites uses-extension's jbuild.yaml to declare both the example extension
/// and [otherExtensionPath], and to configure the `copyFile` task of each one.
/// The caller must restore the file afterwards.
Future<void> _useTwoExtensionProjects(String otherExtensionPath) async {
  final yamlFile = File(p.join(usesExtensionDir, 'jbuild.yaml'));
  await yamlFile.writeAsString('''
extension-projects:
  - ../example-extension
  - $otherExtensionPath
source-dirs: [ src ]
resource-dirs: [ resources ]
javac-args: ["--release", "11"]

# extension tasks
"copyFile#my-extension":
  extensions: ["*.txt"]
"copyFile#other-extension":
  extensions: ["*.txt"]
''');
}

Future<void> _restoreExtensionProjectYaml(String extensionProjectYaml) async {
  final yamlFile = File(p.join(usesExtensionDir, 'jbuild.yaml'));
  await yamlFile.writeAsString(extensionProjectYaml);
}
