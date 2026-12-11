const {readFileSync, writeFileSync} = require('node:fs');
const path = require('node:path');

const pluginDir = path.join(
  __dirname,
  '../node_modules/@react-native/gradle-plugin',
);
const {version} = require(path.join(pluginDir, 'package.json'));
if (version !== '0.74.89') {
  throw new Error(
    `Recheck the Gradle compatibility backport for @react-native/gradle-plugin ${version}`,
  );
}

const changes = [
  // React Native #46369 removes the safe call on the non-null JVM instance.
  [
    'ReactPlugin.kt',
    [
      [
        'Jvm.current()?.javaVersion?.majorVersion',
        'Jvm.current().javaVersion?.majorVersion',
      ],
    ],
  ],
  // React Native #48026 replaces Project.exec with Gradle's task execution service.
  [
    'tasks/BundleHermesCTask.kt',
    [
      [
        'import java.io.File\n',
        'import java.io.File\nimport javax.inject.Inject\n',
      ],
      [
        'import org.gradle.api.tasks.*\n',
        'import org.gradle.api.tasks.*\nimport org.gradle.process.ExecOperations\n',
      ],
      [
        '  @get:Internal abstract val root: DirectoryProperty',
        '  @get:Inject abstract val execOperations: ExecOperations\n\n  @get:Internal abstract val root: DirectoryProperty',
      ],
      [
        '    project.exec {\n      it.workingDir(root.get().asFile)\n      it.commandLine(command)',
        '    execOperations.exec { exec ->\n      exec.workingDir(root.get().asFile)\n      exec.commandLine(command)',
      ],
    ],
  ],
];

const sourceDir = path.join(
  pluginDir,
  'react-native-gradle-plugin/src/main/kotlin/com/facebook/react',
);
const patches = changes.map(([name, replacements]) => {
  const file = path.join(sourceDir, name);
  const original = readFileSync(file, 'utf8');
  let updated = original;
  for (const [before, after] of replacements) {
    if (updated.includes(after)) {
      continue;
    }
    if (updated.split(before).length !== 2) {
      throw new Error(
        `Gradle compatibility backport no longer matches ${name}`,
      );
    }
    updated = updated.replace(before, after);
  }
  return {file, original, updated};
});

for (const {file, original, updated} of patches) {
  if (updated !== original) {
    writeFileSync(file, updated);
  }
}
