import "dart:async";
import "dart:io";

import "package:archive/archive.dart";
import "package:http/http.dart" as http;
import "package:path/path.dart" as p;

import "update_service.dart";

/// Self-update Windows (spec §B.5) : un exe ne peut pas se remplacer en
/// cours d'exécution → on écrit le contenu du zip dans
/// `<appdir>\update-tmp\` + un bat qui, une fois tapitask.exe arrêté,
/// copie, nettoie, relance, et s'efface. L'app lance le bat détaché puis
/// `exit(0)`. Tant que le bat n'a pas tourné, rien n'est modifié.

/// Contenu du bat de mise à jour (généré en Dart, testable sans Windows).
String buildUpdateBat({required String appDir, required String tmpDir}) {
  return '''
@echo off
rem Attente de la fin de tapitask.exe (boucle tasklist).
:wait
tasklist /FI "IMAGENAME eq tapitask.exe" 2>NUL | find /I "tapitask.exe" >NUL
if not errorlevel 1 (
  timeout /t 1 /nobreak >NUL
  goto wait
)
rem Copie du contenu de update-tmp vers le repertoire de l'app
rem (sans backslash final avant la guillemet fermante : piège de quoting cmd).
xcopy /E /Y /I "$tmpDir\\*" "$appDir"
del "$appDir\\run_update.bat"
rem `del %~f0` est STRICTEMENT la derniere ligne non vide : une ligne apres
rem l'effacement du bat n'est jamais executee (cmd perd le fichier de
rem commandes). Le dossier update-tmp subsiste : un rmdir apres del %~f0
rem reproduirait le meme bug.
start "" "$appDir\\tapitask.exe"
del "%~f0"
''';
}

/// 2.5 (prod3) : garde Zip Slip — true si [name] (tel que normalisé par
/// [extractUpdateZip]) reste dans [baseDir] après canonicalisation.
/// `Release/../evil` → `../evil` → refus.
bool isSafeZipEntry(String name, {required String baseDir}) {
  final base = p.canonicalize(baseDir);
  final target = p.canonicalize(p.join(baseDir, name));
  return target == base || target.startsWith(base + p.separator);
}

/// Décompression du zip de release : le contenu du dossier `Release\`
/// (si présent) est ramené à la racine, les fichiers `.vcxproj` sont
/// exclus. Un zip sans wrapper (contenu à la racine) passe tel quel.
Map<String, List<int>> extractUpdateZip(List<int> zipBytes) {
  final archive = ZipDecoder().decodeBytes(zipBytes);
  final out = <String, List<int>>{};
  for (final f in archive.files) {
    var name = f.name;
    if (name.endsWith("/")) continue;  // entrée dossier
    if (name.startsWith("Release/")) name = name.substring("Release/".length);
    if (name.isEmpty || name.endsWith(".vcxproj")) continue;
    out[name] = f.content as List<int>;
  }
  return out;
}

/// Extrait un zip de mise à jour DÉJÀ téléchargé vers `update-tmp`
/// (garde Zip Slip + wrapper `Release/` + exclusion `.vcxproj` —
/// comportement existant), écrit le bat et supprime le zip. Synchrone et
/// injectable (appDir/tmpDir) : testable sans Windows (spec 2026-12-06 §8.3).
void prepareUpdateFromZip(String zipPath,
    {required String appDir, required String tmpDir}) {
  final zipFile = File(zipPath);
  if (!zipFile.existsSync()) {
    throw StateError("paquet de mise à jour introuvable : $zipPath");
  }
  final dir = Directory(tmpDir);
  if (dir.existsSync()) dir.deleteSync(recursive: true);
  dir.createSync(recursive: true);
  final zipBytes = zipFile.readAsBytesSync();
  for (final entry in extractUpdateZip(zipBytes).entries) {
    // 2.5 : une entrée dont le chemin canonique sort de tmpDir est
    // ignorée (Zip Slip) — elle ne doit jamais être écrite.
    if (!isSafeZipEntry(entry.key, baseDir: tmpDir)) continue;
    final file = File(p.join(tmpDir, entry.key));
    file.parent.createSync(recursive: true);
    file.writeAsBytesSync(entry.value);
  }
  zipFile.deleteSync();
  File(p.join(tmpDir, "run_update.bat"))
      .writeAsStringSync(buildUpdateBat(appDir: appDir, tmpDir: tmpDir));
}

/// Spec 2026-12-06 §8.3/§8.4 : installe depuis un zip DÉJÀ téléchargé et
/// vérifié (dossier de cache) — bat → lancement détaché → `exit(0)`.
/// À n'appeler que sur Windows. En cas d'échec avant le lancement,
/// l'ancienne version tourne toujours et le repère « prête » resservira au
/// prochain lancement (signalement §8).
Future<void> installUpdateZip(String zipPath) async {
  final appDir = p.dirname(Platform.resolvedExecutable);
  final tmpDir = p.join(appDir, "update-tmp");
  prepareUpdateFromZip(zipPath, appDir: appDir, tmpDir: tmpDir);
  final bat = File(p.join(tmpDir, "run_update.bat"));
  // Le bat est détaché : il tourne après notre exit(0), quand tapitask.exe
  // n'est plus dans tasklist.
  final proc = await Process.start("cmd", ["/c", bat.path],
      mode: ProcessStartMode.detached);
  unawaited(proc.exitCode);
  exit(0);
}

/// Orchestration : téléchargement → bat → lancement détaché → exit(0).
/// À n'appeler que sur Windows (bouton du dialog §B.4 — chemin manuel des
/// réglages ; le flux de boot §6-§8 passe par [installUpdateZip]).
Future<void> runSelfUpdate(UpdateInfo info) async {
  final windowsUrl = info.windowsUrl;
  if (windowsUrl == null) {
    throw StateError("pas d'asset Windows pour la MAJ");
  }
  // 2.5 (prod3) : https uniquement — un http:// laisserait l'archive signer
  // sur le fil.
  if (!windowsUrl.startsWith("https://")) {
    throw StateError("URL de téléchargement non https : $windowsUrl");
  }
  final appDir = p.dirname(Platform.resolvedExecutable);
  // 2.5 : téléchargement en STREAM vers le fichier (plus de readBytes
  // plein-charge en RAM) + timeout sur la phase de connexion. Le zip est
  // ensuite lu depuis le fichier (nécessaire pour l'extraire).
  final zipFile = File(p.join(appDir, "update-tmp.zip"));
  final client = http.Client();
  try {
    final streamed = await client
        .send(http.Request("GET", Uri.parse(windowsUrl)))
        .timeout(const Duration(seconds: 30));
    if (streamed.statusCode != 200) {
      throw StateError("téléchargement échoué : HTTP ${streamed.statusCode}");
    }
    await streamed.stream.pipe(zipFile.openWrite());
  } finally {
    client.close();
  }
  await installUpdateZip(zipFile.path);
}
