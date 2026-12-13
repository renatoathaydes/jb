import 'dart:convert';
import 'dart:io';

import 'package:dartle/dartle.dart';
import 'package:io/ansi.dart';
import 'package:jb/jb.dart';
import 'package:test/test.dart';

import 'config_matcher.dart';

const _fullConfig = '''
  properties:
    versions:
      guava: "1.2.3"
  group: my-group
  module: mod1
  name: Module 1
  version: '0.1'
  description: A simple module
  url: https://my.mod
  licenses:
    - "0BSD"
  developers:
    - name: Joe
      email: joe
      organization: ACME
      organization-url: http://acme.org
  scm:
    connection: git
    developer-connection: git-dev
    url: github
  source-dirs:
    - src/main/groovy
    - src/test/kotlin
  dependencies:
    com.google:guava:{{versions.guava}}:
  dependency-exclusion-patterns:
    - test.*
    - .*other\\d+.*
  
  processor-dependencies:
    foo.bar:zort:1.0:
        scope: runtime-only
        path: foo/bar/zort
        exclusions: [foo, bar]
  processor-dependency-exclusion-patterns:
    - others
  output-dir: target/
  resource-dirs:
    - src/resources
  
  compile-libs-dir: libs
  runtime-libs-dir: all-libs
  test-reports-dir: reports-dir

  main-class: my.Main
  manifest: src/MANIFEST.txt

  javac-args:
    - -Xmx2G
    - --verbose
  javac-env:
    CLASSPATH: foo
  run-java-args: [ -Xmx1G ]
  run-java-env:
    HELLO: hi
    FOO: bar
  test-java-args: [ -Xmx2G, -Xms512m ]
  test-java-env:
    TESTING: 'true'
  repositories:
    - https://maven.org
    - ftp://foo.bar
  ''';

const _fullConfigExpanded = '''
\x1B[90m######################## Full jb configuration ########################

### For more information, visit https://github.com/renatoathaydes/jb
\x1B[0m
\x1B[90m# Maven artifact groupId\x1B[0m
group: \x1B[34m"my-group"\x1B[0m
\x1B[90m# Module name (Maven artifactId)\x1B[0m
module: \x1B[34m"mod1"\x1B[0m
\x1B[90m# Human readable name of this project\x1B[0m
name: \x1B[34m"Module 1"\x1B[0m
\x1B[90m# Maven version\x1B[0m
version: \x1B[34m"0.1"\x1B[0m
\x1B[90m# Description for this project\x1B[0m
description: \x1B[34m"A simple module"\x1B[0m
\x1B[90m# URL of this project\x1B[0m
url: \x1B[34m"https://my.mod"\x1B[0m
\x1B[90m# Licenses this project uses\x1B[0m
licenses: [\x1B[34m"0BSD"\x1B[0m]
\x1B[90m# Developers who have contributed to this project\x1B[0m
developers:
  - name: \x1B[34m"Joe"\x1B[0m
    email: \x1B[34m"joe"\x1B[0m
    organization: \x1B[34m"ACME"\x1B[0m
    organization-url: \x1B[34m"http://acme.org"\x1B[0m
\x1B[90m# Source control management\x1B[0m
scm:
  connection: \x1B[34m"git"\x1B[0m
  developer-connection: \x1B[34m"git-dev"\x1B[0m
  url: \x1B[34m"github"\x1B[0m
\x1B[90m# List of source directories\x1B[0m
source-dirs: [\x1B[34m"src/main/groovy"\x1B[0m, \x1B[34m"src/test/kotlin"\x1B[0m]
\x1B[90m# List of resource directories (assets)\x1B[0m
resource-dirs: [\x1B[34m"src/resources"\x1B[0m]
\x1B[90m# Output directory (class files)\x1B[0m
output-dir: \x1B[34m"target/"\x1B[0m
\x1B[90m# Output jar (may be used instead of output-dir)\x1B[0m
output-jar: \x1B[35mnull\x1B[0m
\x1B[90m# Java Main class name\x1B[0m
main-class: \x1B[34m"my.Main"\x1B[0m
\x1B[90m# Manifest file to include in the jar\x1B[0m
manifest: \x1B[34m"src/MANIFEST.txt"\x1B[0m
\x1B[90m# Java Compiler arguments\x1B[0m
javac-args: [\x1B[34m"-Xmx2G"\x1B[0m, \x1B[34m"--verbose"\x1B[0m]
\x1B[90m# Java Compiler environment variables\x1B[0m
javac-env:
  \x1B[34m"CLASSPATH"\x1B[0m: \x1B[34m"foo"\x1B[0m
\x1B[90m# Java Runtime arguments\x1B[0m
run-java-args: [\x1B[34m"-Xmx1G"\x1B[0m]
\x1B[90m# Java Runtime environment variables\x1B[0m
run-java-env:
  \x1B[34m"HELLO"\x1B[0m: \x1B[34m"hi"\x1B[0m
  \x1B[34m"FOO"\x1B[0m: \x1B[34m"bar"\x1B[0m
\x1B[90m# Java Test run arguments\x1B[0m
test-java-args: [\x1B[34m"-Xmx2G"\x1B[0m, \x1B[34m"--verbose"\x1B[0m]
\x1B[90m# Java Test environment variables\x1B[0m
test-java-env:
  \x1B[34m"TESTING"\x1B[0m: \x1B[34m"true"\x1B[0m
\x1B[90m# Maven repositories (URLs or directories)\x1B[0m
repositories: [\x1B[34m"https://maven.org"\x1B[0m, \x1B[34m"ftp://foo.bar"\x1B[0m]
\x1B[90m# Maven dependencies\x1B[0m
dependencies:
  \x1B[34m"com.google:guava:1.2.3"\x1B[0m:
    scope: \x1B[34m"all"\x1B[0m
    path: \x1B[35mnull\x1B[0m
    exclusions: []
\x1B[90m# Dependency exclusions (regular expressions)\x1B[0m
dependency-exclusion-patterns:
  - \x1B[34m"test.*"\x1B[0m
  - \x1B[34m".*other\\d+.*"\x1B[0m
\x1B[90m# Annotation processor Maven dependencies\x1B[0m
processor-dependencies:
  \x1B[34m"foo.bar:zort:1.0"\x1B[0m:
    scope: \x1B[34m"runtime-only"\x1B[0m
    path: \x1B[34m"foo/bar/zort"\x1B[0m
    exclusions: [\x1B[34m"foo"\x1B[0m, \x1B[34m"bar"\x1B[0m]
\x1B[90m# Annotation processor dependency exclusions (regular expressions)\x1B[0m
processor-dependency-exclusion-patterns:
  - \x1B[34m"others"\x1B[0m
\x1B[90m# Compile-time libs output dir\x1B[0m
compile-libs-dir: \x1B[34m"libs"\x1B[0m
\x1B[90m# Runtime libs output dir\x1B[0m
runtime-libs-dir: \x1B[34m"all-libs"\x1B[0m
\x1B[90m# Test reports output dir\x1B[0m
test-reports-dir: \x1B[34m"reports-dir"\x1B[0m
\x1B[90m# jb extension project path (for custom tasks)\x1B[0m
extension-projects: []
''';

const _basicConfigWithDependencies = '''
module: basic
output-jar: "my.jar"
dependencies:
 foo:bar:zort:1.0:
 other-dep:
     path: "../"
 more-dep:1.0:
     scope: runtime-only
''';

const _basicConfigWithDependenciesExpanded = '''
######################## Full jb configuration ########################

### For more information, visit https://github.com/renatoathaydes/jb

# Maven artifact groupId
group: null
# Module name (Maven artifactId)
module: "basic"
# Human readable name of this project
name: null
# Maven version
version: null
# Description for this project
description: null
# URL of this project
url: null
# Licenses this project uses
licenses: []
# Developers who have contributed to this project
developers: []
# Source control management
scm: null
# List of source directories
source-dirs: []
# List of resource directories (assets)
resource-dirs: []
# Output directory (class files)
output-dir: null
# Output jar (may be used instead of output-dir)
output-jar: "my.jar"
# Java Main class name
main-class: null
# Manifest file to include in the jar
manifest: null
# Java Compiler arguments
javac-args: []
# Java Compiler environment variables
javac-env: {}
# Java Runtime arguments
run-java-args: []
# Java Runtime environment variables
run-java-env: {}
# Java Test run arguments
test-java-args: []
# Java Test environment variables
test-java-env: {}
# Maven repositories (URLs or directories)
repositories: []
# Maven dependencies
dependencies:
  "foo:bar:zort:1.0":
    scope: "all"
    path: null
    exclusions: []
  "other-dep":
    scope: "all"
    path: "../"
    exclusions: []
  "more-dep:1.0":
    scope: "runtime-only"
    path: null
    exclusions: []
# Dependency exclusions (regular expressions)
dependency-exclusion-patterns: []
# Annotation processor Maven dependencies
processor-dependencies: {}
# Annotation processor dependency exclusions (regular expressions)
processor-dependency-exclusion-patterns: []
# Compile-time libs output dir
compile-libs-dir: "build/compile-libs"
# Runtime libs output dir
runtime-libs-dir: "build/runtime-libs"
# Test reports output dir
test-reports-dir: "build/test-reports"
# jb extension project path (for custom tasks)
extension-projects: []
''';

const _versionsConfig = '''
properties:
    versions:
        jbuild: 0.12.0  
''';

const _basicConfigWithExtensions = '''
group: com.example
module: basic-with-extensions
extensionTask:
  inputs: [a, b]
  outputs: "foo"
anotherTask:
  verbose: true
''';

const _basicConfigWithExtensionsExpanded = '''
######################## Full jb configuration ########################

### For more information, visit https://github.com/renatoathaydes/jb

# Maven artifact groupId
group: "com.example"
# Module name (Maven artifactId)
module: "basic-with-extensions"
# Human readable name of this project
name: null
# Maven version
version: null
# Description for this project
description: null
# URL of this project
url: null
# Licenses this project uses
licenses: []
# Developers who have contributed to this project
developers: []
# Source control management
scm: null
# List of source directories
source-dirs: []
# List of resource directories (assets)
resource-dirs: []
# Output directory (class files)
output-dir: null
# Output jar (may be used instead of output-dir)
output-jar: null
# Java Main class name
main-class: null
# Manifest file to include in the jar
manifest: null
# Java Compiler arguments
javac-args: []
# Java Compiler environment variables
javac-env: {}
# Java Runtime arguments
run-java-args: []
# Java Runtime environment variables
run-java-env: {}
# Java Test run arguments
test-java-args: []
# Java Test environment variables
test-java-env: {}
# Maven repositories (URLs or directories)
repositories: []
# Maven dependencies
dependencies: {}
# Dependency exclusions (regular expressions)
dependency-exclusion-patterns: []
# Annotation processor Maven dependencies
processor-dependencies: {}
# Annotation processor dependency exclusions (regular expressions)
processor-dependency-exclusion-patterns: []
# Compile-time libs output dir
compile-libs-dir: "build/compile-libs"
# Runtime libs output dir
runtime-libs-dir: "build/runtime-libs"
# Test reports output dir
test-reports-dir: "build/test-reports"
# jb extension project path (for custom tasks)
extension-projects: []
############################
# Custom tasks configuration
############################
"extensionTask":
    "inputs": ["a", "b"]
    "outputs": "foo"
"anotherTask":
    "verbose": true
''';

String _configImportingVersionsConfig(String importPath) =>
    '''
imports:
    - ${jsonEncode(importPath)}

module: importing-versions-config
dependencies:
  com.athaydes.jbuild:jbuild:{{versions.jbuild}}:
''';

void main() {
  group('JBuildConfiguration', () {
    test('can load', () async {
      final cwi = await loadConfigString('''
      output-jar: lib.jar
      ''');

      final config = cwi.config;

      expect(config.sourceDirs, equals(const []));
      expect(config.outputJar, 'lib.jar');
      expect(config.outputDir, isNull);

      expect(cwi.imports, equals(const []));
    });

    test('can parse full config', () async {
      final cwi = await loadConfigString(_fullConfig);

      expect(
        cwi.config,
        equalsConfig(
          JbConfiguration(
            group: 'my-group',
            module: 'mod1',
            name: 'Module 1',
            version: '0.1',
            description: 'A simple module',
            url: 'https://my.mod',
            licenses: ['0BSD'],
            developers: [
              Developer(
                name: 'Joe',
                email: 'joe',
                organization: 'ACME',
                organizationUrl: 'http://acme.org',
              ),
            ],
            scm: SourceControlManagement(
              connection: 'git',
              developerConnection: 'git-dev',
              url: 'github',
            ),
            sourceDirs: ['src/main/groovy', 'src/test/kotlin'],
            outputDir: 'target/',
            resourceDirs: ['src/resources'],
            mainClass: 'my.Main',
            manifest: 'src/MANIFEST.txt',
            javacArgs: ['-Xmx2G', '--verbose'],
            runJavaArgs: ['-Xmx1G'],
            testJavaArgs: ['-Xmx2G', '-Xms512m'],
            javacEnv: {'CLASSPATH': 'foo'},
            runJavaEnv: {'HELLO': 'hi', 'FOO': 'bar'},
            testJavaEnv: {'TESTING': 'true'},
            repositories: ['https://maven.org', 'ftp://foo.bar'],
            dependencies: {'com.google:guava:1.2.3': null},
            processorDependencies: {
              'foo.bar:zort:1.0': DependencySpec(
                exclusions: ['foo', 'bar'],
                scope: DependencyScope.runtimeOnly,
                path: 'foo/bar/zort',
              ),
            },
            processorDependencyExclusionPatterns: ['others'],
            dependencyExclusionPatterns: ['test.*', '.*other\\d+.*'],
            compileLibsDir: 'libs',
            runtimeLibsDir: 'all-libs',
            testReportsDir: 'reports-dir',
            properties: {
              'versions': {'guava': '1.2.3'},
            },
          ),
        ),
      );
    });

    test('can print full config as YAML', () async {
      final cwi = await loadConfigString(_fullConfig);
      expect(
        overrideAnsiOutput(true, () => cwi.config.toYaml(false)),
        equals(_fullConfigExpanded),
      );
    });

    test('can print basic config with dependencies as YAML', () async {
      expect(
        (await loadConfigString(_basicConfigWithDependencies)).config
            .toYaml(true),
        equals(_basicConfigWithDependenciesExpanded),
      );
    });

    test('can print basic config with extensions as YAML', () async {
      expect(
        (await loadConfigString(_basicConfigWithExtensions)).config
            .toYaml(true),
        equals(_basicConfigWithExtensionsExpanded),
      );
    });

    test('can parse unquoted string in iterable', () async {
      final cwi = await loadConfigString('''
      source-dirs: [src/java]
      dependency-exclusion-patterns: [one]  
      output-dir: out
      resource-dirs: [resources]
      javac-args: [-X]
      repositories: [https://maven.org]
      test-reports-dir: reports
      ''');

      expect(
        cwi.config,
        equalsConfig(
          const JbConfiguration(
            licenses: [],
            developers: [],
            sourceDirs: ['src/java'],
            outputDir: 'out',
            resourceDirs: ['resources'],
            javacArgs: ['-X'],
            runJavaArgs: [],
            testJavaArgs: [],
            javacEnv: {},
            runJavaEnv: {},
            testJavaEnv: {},
            repositories: ['https://maven.org'],
            dependencies: {},
            processorDependencies: {},
            processorDependencyExclusionPatterns: [],
            dependencyExclusionPatterns: ['one'],
            compileLibsDir: 'build/compile-libs',
            runtimeLibsDir: 'build/runtime-libs',
            testReportsDir: 'reports',
          ),
        ),
      );
    });

    test('can parse basic string dependencies', () async {
      final cwi = await loadConfigString('''
      dependencies:
        foo:
        var:
      ''');

      expect(cwi.config.dependencies, equals(const {'foo': null, 'var': null}));
    });

    test('can parse map dependencies', () async {
      final cwi = await loadConfigString('''
      dependencies:
        foo:bar:1.0:
            scope: runtime-only
        second:dep:0.1:
        var:
      ''');

      expect(
        cwi.config.dependencies,
        equals(const {
          'foo:bar:1.0': DependencySpec(scope: DependencyScope.runtimeOnly),
          'second:dep:0.1': null,
          'var': null,
        }),
      );
    });

    final config1 = JbConfiguration.fromJson(const {
      'group': 'g1',
      'module': 'm1',
      'version': 'v1',
      'main-class': 'm1',
      'source-dirs': ['source', 'other-src'],
      'output-jar': 'my.jar',
      'resource-dirs': ['rsrc'],
      'javac-args': ['-Xmx1G'],
      'run-java-args': ['-D'],
      'test-java-args': ['-T'],
      'javac-env': {'A': 'B'},
      'run-java-env': {'C': 'D'},
      'test-java-env': {'E': 'F'},
      'repositories': {'r1', 'r2'},
      'dependencies': {
        'dep1': {
          'exclusions': ['.*'],
        },
      },
      'dependency-exclusion-patterns': {'e1'},
      'compile-libs-dir': 'comp',
      'runtime-libs-dir': 'runtime',
      'test-reports-dir': 'reports',
    });

    test('invalid keys are allowed on top config', () async {
      final cwi = await loadConfigString('''
      module: foo
      version: "1.0"
      custom: true
      ''');

      expect(
        cwi.config,
        equals(
          JbConfiguration(
            module: 'foo',
            version: '1.0',
            extras: {'custom': true},
          ),
        ),
      );
    });

    test('can merge two full configurations', () async {
      final config2 = JbConfiguration.fromJson(const {
        'group': 'g2',
        'module': 'm2',
        'version': 'v2',
        'main-class': 'm2',
        'source-dirs': ['source2'],
        'output-jar': 'my2.jar',
        'resource-dirs': ['rsrc2'],
        'javac-args': ['-Xmx2G'],
        'run-java-args': ['-E'],
        'test-java-args': ['-V'],
        'javac-env': {'P': 'Q'},
        'run-java-env': {'Q': 'R'},
        'test-java-env': {'S': 'T'},
        'repositories': {'r3', 'r4'},
        'dependencies': {'dep2': {}},
        'dependency-exclusion-patterns': {'e2'},
        'compile-libs-dir': 'comp2',
        'runtime-libs-dir': 'runtime2',
        'test-reports-dir': 'reports2',
      });

      expect(
        config1.merge(config2),
        equalsConfig(
          JbConfiguration.fromJson(const {
            'group': 'g2',
            'module': 'm2',
            'version': 'v2',
            'main-class': 'm2',
            'source-dirs': ['source', 'other-src', 'source2'],
            'output-jar': 'my2.jar',
            'resource-dirs': ['rsrc', 'rsrc2'],
            'javac-args': ['-Xmx1G', '-Xmx2G'],
            'run-java-args': ['-D', '-E'],
            'test-java-args': ['-T', '-V'],
            'javac-env': {'A': 'B', 'P': 'Q'},
            'run-java-env': {'C': 'D', 'Q': 'R'},
            'test-java-env': {'E': 'F', 'S': 'T'},
            'repositories': {'r1', 'r2', 'r3', 'r4'},
            'dependencies': {
              'dep1': {
                'exclusions': ['.*'],
              },
              'dep2': {},
            },
            'dependency-exclusion-patterns': {'e1', 'e2'},
            'compile-libs-dir': 'comp2',
            'runtime-libs-dir': 'runtime2',
            'test-reports-dir': 'reports2',
          }),
        ),
      );

      expect(
        config2.merge(config1),
        equalsConfig(
          JbConfiguration.fromJson(const {
            'group': 'g1',
            'module': 'm1',
            'version': 'v1',
            'main-class': 'm1',
            'source-dirs': ['source2', 'source', 'other-src'],
            'output-jar': 'my.jar',
            'resource-dirs': ['rsrc2', 'rsrc'],
            'javac-args': ['-Xmx2G', '-Xmx1G'],
            'run-java-args': ['-E', '-D'],
            'test-java-args': ['-V', '-T'],
            'javac-env': {'P': 'Q', 'A': 'B'},
            'run-java-env': {'Q': 'R', 'C': 'D'},
            'test-java-env': {'S': 'T', 'E': 'F'},
            'repositories': {'r3', 'r4', 'r1', 'r2'},
            'dependencies': {
              'dep1': {
                'exclusions': ['.*'],
              },
              'dep2': {},
            },
            'dependency-exclusion-patterns': {'e2', 'e1'},
            'compile-libs-dir': 'comp',
            'runtime-libs-dir': 'runtime',
            'test-reports-dir': 'reports',
          }),
        ),
      );
    });

    test('can merge small config into full configuration and vice-versa', () {
      final smallConfig = JbConfiguration.fromJson({
        'module': 'small',
        'dependencies': {'big': {}},
      });
      expect(
        config1.merge(smallConfig),
        equalsConfig(
          JbConfiguration.fromJson(const {
            'group': 'g1',
            'module': 'small',
            'version': 'v1',
            'main-class': 'm1',
            'source-dirs': ['source', 'other-src'],
            'output-jar': 'my.jar',
            'resource-dirs': ['rsrc'],
            'javac-args': ['-Xmx1G'],
            'run-java-args': ['-D'],
            'test-java-args': ['-T'],
            'javac-env': {'A': 'B'},
            'run-java-env': {'C': 'D'},
            'test-java-env': {'E': 'F'},
            'repositories': {'r1', 'r2'},
            'dependencies': {
              'dep1': {
                'exclusions': ['.*'],
              },
              'big': {},
            },
            'dependency-exclusion-patterns': {'e1'},
            'compile-libs-dir': 'comp',
            'runtime-libs-dir': 'runtime',
            'test-reports-dir': 'reports',
          }),
        ),
      );

      expect(
        smallConfig.merge(config1),
        equalsConfig(
          JbConfiguration.fromJson(const {
            'group': 'g1',
            'module': 'm1',
            'version': 'v1',
            'main-class': 'm1',
            'source-dirs': ['source', 'other-src'],
            'output-jar': 'my.jar',
            'resource-dirs': ['rsrc'],
            'javac-args': ['-Xmx1G'],
            'run-java-args': ['-D'],
            'test-java-args': ['-T'],
            'javac-env': {'A': 'B'},
            'run-java-env': {'C': 'D'},
            'test-java-env': {'E': 'F'},
            'repositories': {'r1', 'r2'},
            'dependencies': {
              'dep1': {
                'exclusions': ['.*'],
              },
              'big': {},
            },
            'dependency-exclusion-patterns': {'e1'},
            'compile-libs-dir': 'comp',
            'runtime-libs-dir': 'runtime',
            'test-reports-dir': 'reports',
          }),
        ),
      );
    });

    test('can merge two small configurations using properties', () {
      final smallConfig1 = JbConfiguration.fromJson({
        'version': 'v1',
        'dependencies': {'{{DEP}}': {}},
        'test-reports-dir': '{{REPORTS_DIR}}',
        'properties': {'REPORTS_DIR': 'reports'},
      });
      final smallConfig2 = JbConfiguration.fromJson({
        'module': 'small',
        'dependencies': {'big2': {}},
        'properties': {'DEP': 'big1'},
      });

      expect(
        smallConfig1.merge(smallConfig2),
        equalsConfig(
          JbConfiguration.fromJson({
            'module': 'small',
            'version': 'v1',
            'dependencies': {'big1': {}, 'big2': {}},
            'test-reports-dir': 'reports',
            'properties': {'DEP': 'big1', 'REPORTS_DIR': 'reports'},
          }),
        ),
      );

      expect(
        smallConfig2.merge(smallConfig1),
        equalsConfig(
          JbConfiguration.fromJson({
            'module': 'small',
            'version': 'v1',
            'dependencies': {'big1': {}, 'big2': {}},
            'test-reports-dir': 'reports',
            'properties': {'DEP': 'big1', 'REPORTS_DIR': 'reports'},
          }),
        ),
      );
    });

    test('can import configuration with properties', () async {
      final versionsFile = await tempFile(extension: '.yaml')
          .writeAsString(_versionsConfig);
      final cwi = await loadConfigString(
        _configImportingVersionsConfig(versionsFile.path),
      );
      final config = cwi.config;
      expect(config.module, equals('importing-versions-config'));
      expect(
        config.dependencies,
        equals({'com.athaydes.jbuild:jbuild:0.12.0': null}),
      );
      expect(cwi.imports, equals([versionsFile.path]));
    });

    test('can import file from imported file', () async {
      final importFile1 = tempFile(extension: '.yaml');
      await importFile1.writeAsString('''
        version: 1.2.3
      ''');
      final importFile2 = tempFile(extension: '.yaml');
      await importFile2.writeAsString('''
        imports:
          - ${importFile1.path}
        group: foo.bar
      ''');
      final importFile3 = tempFile(extension: '.yaml');
      await importFile3.writeAsString('''
        name: Test Module
      ''');
      final cwi = await loadConfigString('''
      imports:
        - ${importFile2.path}
        - ${importFile3.path}
      module: testing
      ''', File('test.yaml'));
      final config = cwi.config;
      expect(cwi.configFile, equals('test.yaml'));
      expect(
        cwi.imports,
        // all transitive imports should show up
        equals({importFile1.path, importFile2.path, importFile3.path}),
      );
      expect(config.module, equals('testing')); // from main file
      expect(config.group, equals('foo.bar')); // main -> file2
      expect(config.name, equals('Test Module')); // main -> file3
      expect(config.version, equals('1.2.3')); // main -> file2 -> file1
    });
  });

  group('Parsing Errors', () {
    test('cannot parse invalid config', () async {
      createConfig() => loadConfigString('''
      source-dirs: true
      ''');

      expect(
        createConfig,
        throwsA(
          isA<DartleException>().having(
            (e) => e.message,
            'message',
            equals(
              "Invalid jb configuration: "
              "at 'source-dirs': cannot cast true (type bool) to List<String>",
            ),
          ),
        ),
      );
    });

    test('cannot parse invalid dependencies', () async {
      createConfig() => loadConfigString('''
      dependencies:
        - foo:
      ''');

      expect(
        createConfig,
        throwsA(
          isA<DartleException>().having(
            (e) => e.message,
            'message',
            equals(
              "Invalid jb configuration: "
              "at 'dependencies': invalid syntax.\n"
              "$dependenciesSyntaxHelp",
            ),
          ),
        ),
      );
    });

    test('dependency syntax help only documents supported attributes', () {
      expect(dependenciesSyntaxHelp, isNot(contains('transitive:')));
      expect(dependenciesSyntaxHelp, contains('scope:'));
      expect(dependenciesSyntaxHelp, contains('path:'));
      expect(dependenciesSyntaxHelp, contains('exclusions:'));
    });

    test('invalid keys are not allowed in dependency', () async {
      createConfig() => loadConfigString('''
      module: foo
      dependencies:
        foo:
          checked: true
      ''');

      expect(
        createConfig,
        throwsA(
          isA<DartleException>().having(
            (e) => e.message,
            'message',
            equals(
              'Invalid jb configuration: '
              "at 'dependencies/foo/checked': property does not exist.\n"
              "$dependenciesSyntaxHelp",
            ),
          ),
        ),
      );
    });

    test('invalid keys are not allowed in scm', () async {
      createConfig() => loadConfigString('''
      module: foo
      scm:
        connection: foo
        developer-connection: bar
        url: url
        developer: me
      ''');

      expect(
        createConfig,
        throwsA(
          isA<DartleException>().having(
            (e) => e.message,
            'message',
            equals(
              'Invalid jb configuration: '
              "at 'scm/developer': property does not exist.\n"
              "$scmSyntaxHelp",
            ),
          ),
        ),
      );
    });

    test('invalid keys are not allowed in developer', () async {
      createConfig() => loadConfigString('''
      module: foo
      developers:
        - name: Renato
          email: a@b.com
          organization: ACEM
          organization-url: acme.org
          surname: Athaydes
      ''');

      expect(
        createConfig,
        throwsA(
          isA<DartleException>().having(
            (e) => e.message,
            'message',
            equals(
              'Invalid jb configuration: '
              "at 'developers/surname': property does not exist.\n"
              "$developerSyntaxHelp",
            ),
          ),
        ),
      );
    });

    test('duplicate keys are not allowed', () async {
      createConfig() => loadConfigString('''
      module: foo
      version: 1.0
      module: foo
      ''');

      expect(
        createConfig,
        throwsA(
          isA<DartleException>().having(
            (e) => e.message,
            'message',
            startsWith(
              'Invalid jbuild configuration: parsing error: '
              'Error on line 3, column 7: Duplicate mapping key.',
            ),
          ),
        ),
      );
    });
  });
}
