// Spec 2026-12-06 §8.3 (Windows : installation depuis le fichier cache via
// le mécanisme bat EXISTANT) et §9 (Android : installApk depuis le fichier
// cache, refus de l'installateur → fichier + repère conservés).
import "dart:io";

import "package:archive/archive.dart";
import "package:flutter/services.dart";
import "package:flutter_test/flutter_test.dart";
import "package:tapitask/data/android_updater.dart";
import "package:tapitask/data/windows_updater.dart";

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory dir;

  setUp(() {
    dir = Directory.systemTemp.createTempSync("tapitask-install");
  });

  tearDown(() {
    if (dir.existsSync()) dir.deleteSync(recursive: true);
  });

  String zipWith(List<String> names) {
    final archive = Archive();
    for (final name in names) {
      archive.addFile(ArchiveFile(name, 3, [1, 2, 3]));
    }
    final path = "${dir.path}/update.zip";
    File(path).writeAsBytesSync(ZipEncoder().encode(archive)!);
    return path;
  }

  // ---- Windows -----------------------------------------------------------

  test("§8.3 : prepareUpdateFromZip — extraction (garde Zip Slip) + bat existant",
      () {
    final path = zipWith([
      "Release/tapitask.exe",
      "Release/data/ICU.dat",
      "Release/build.vcxproj",
      "Release/../evil.txt",
    ]);
    final appDir = "${dir.path}/app";
    final tmpDir = "${dir.path}/update-tmp";
    Directory(appDir).createSync(recursive: true);
    prepareUpdateFromZip(path, appDir: appDir, tmpDir: tmpDir);
    expect(File("$tmpDir/tapitask.exe").existsSync(), isTrue,
        reason: "wrapper Release/ retiré (comportement existant)");
    expect(File("$tmpDir/data/ICU.dat").existsSync(), isTrue);
    expect(File("$tmpDir/build.vcxproj").existsSync(), isFalse,
        reason: ".vcxproj exclu (comportement existant)");
    expect(File("${dir.path}/evil.txt").existsSync(), isFalse,
        reason: "Zip Slip : l'entrée sortante est ignorée, jamais écrite");
    final bat = File("$tmpDir/run_update.bat");
    expect(bat.existsSync(), isTrue);
    expect(bat.readAsStringSync(),
        buildUpdateBat(appDir: appDir, tmpDir: tmpDir),
        reason: "le bat généré est le mécanisme existant (tests bat intacts)");
  });

  test("§8.3 : fichier cache absent au redémarrage → StateError (rien ne tourne)",
      () {
    expect(
        () => prepareUpdateFromZip("${dir.path}/absent.zip",
            appDir: dir.path, tmpDir: dir.path),
        throwsA(isA<StateError>()));
  });

  // ---- Android -----------------------------------------------------------

  test("§9 : installApkFromFile — fichier absent → StateError", () async {
    await expectLater(installApkFromFile("${dir.path}/absent.apk"),
        throwsA(isA<StateError>()));
  });

  test("§9 : installApkFromFile — chemin transmis au canal natif existant",
      () async {
    String? method;
    Object? args;
    const channel = MethodChannel("com.tapitask/tapitask/updater");
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
      method = call.method;
      args = call.arguments;
      return null;
    });
    try {
      final apk = File("${dir.path}/tapitask-update-0.7.0-android.apk")
        ..writeAsBytesSync([1, 2, 3]);
      await installApkFromFile(apk.path);
      expect(method, "installApk");
      expect((args as Map)["path"], apk.path,
          reason: "le fichier DÉJÀ téléchargé (cache) est passé au canal — "
              "plus de second téléchargement");
    } finally {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, null);
    }
  });
}