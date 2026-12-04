import 'dart:io';

void main() {
  final kotlinGradle = File('android/app/build.gradle.kts');
  final groovyGradle = File('android/app/build.gradle');
  final gradle = kotlinGradle.existsSync() ? kotlinGradle : groovyGradle;
  if (!gradle.existsSync()) {
    stderr.writeln('Generated Android app Gradle file was not found.');
    exitCode = 1;
    return;
  }

  var source = gradle.readAsStringSync();
  const applicationId = 'com.infinititechnologies.lifeos.test';
  final applicationIdPattern = RegExp(r'applicationId\s*=\s*"[^"]+"');
  if (!applicationIdPattern.hasMatch(source)) {
    stderr.writeln('Could not locate applicationId in generated Gradle configuration.');
    exitCode = 1;
    return;
  }
  source = source.replaceFirst(applicationIdPattern,
      kotlinGradle.existsSync()
          ? 'applicationId = "$applicationId"'
          : 'applicationId "$applicationId"');
  gradle.writeAsStringSync(source);

  final manifest = File('android/app/src/main/AndroidManifest.xml');
  if (!manifest.existsSync()) {
    stderr.writeln('Generated Android manifest was not found.');
    exitCode = 1;
    return;
  }
  var xml = manifest.readAsStringSync();
  final labelPattern = RegExp(r'android:label="[^"]+"');
  if (labelPattern.hasMatch(xml)) {
    xml = xml.replaceFirst(labelPattern, 'android:label="LifeOS Test"');
  } else {
    stderr.writeln('Could not locate the Android app label in the manifest.');
    exitCode = 1;
    return;
  }
  manifest.writeAsStringSync(xml);
  stdout.writeln('Configured isolated test identity: $applicationId (LifeOS Test).');
}
