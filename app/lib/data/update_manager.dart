// Spec 2026-12-06 §7-§10 — gestion du téléchargement de mise à jour en
// arrière-plan : progression, annulation (suppression du partiel), reprise
// (en-tête Range : 206 = reprise, 200 = depuis le début), écriture dans le
// dossier de cache (§7.8), https uniquement (§7.9), vérification du fichier
// (§8.1 : taille annoncée, archive lisible, somme de contrôle SI le serveur
// en fournit une), repère « prête » persistant (§8.2) et compteur
// d'échecs par version (§10.4).
import "dart:async";
import "dart:io";

import "package:archive/archive.dart";
import "package:crypto/crypto.dart";
import "package:flutter/foundation.dart";
import "package:http/http.dart" as http;
import "package:path/path.dart" as p;
import "package:path_provider/path_provider.dart";
import "package:shared_preferences/shared_preferences.dart";

import "app_version.dart";
import "update_service.dart";

enum UpdatePhase { idle, downloading, ready, failed }

/// Signale une annulation (§7.6) : ni échec, ni persistence.
class _UpdateCancelled implements Exception {}

class UpdateManager extends ChangeNotifier {
  UpdateManager({http.Client? httpClient, Future<String> Function()? cacheDir})
      : _client = httpClient ?? http.Client(),
        _cacheDir = cacheDir;

  final http.Client _client;
  final Future<String> Function()? _cacheDir;

  UpdatePhase _phase = UpdatePhase.idle;
  String? _version;
  String? _platform;
  String? _url;
  String? _expectedSha256;
  String? _readyFile;
  String? _failureReason;
  int _received = 0;
  int? _total;
  bool _cancelRequested = false;
  StreamSubscription<List<int>>? _activeSub;
  Completer<void>? _done;

  UpdatePhase get phase => _phase;
  String? get version => _version;
  int get receivedBytes => _received;
  int? get totalBytes => _total;
  String? get failureReason => _failureReason;

  /// Nom du fichier prêt dans le cache (phase [UpdatePhase.ready]).
  String? get readyFile => _readyFile;

  static const _readyVersionPref = "update_ready_version";
  static const _readyFilePref = "update_ready_file";
  static const _failVersionPref = "update_fail_version";
  static const _failCountPref = "update_fail_count";

  Future<String> _defaultCacheDir() async =>
      (await getTemporaryDirectory()).path;

  static String _fileName(String version, String platform) =>
      "tapitask-update-$version-$platform."
      "${platform == "windows" ? "zip" : "apk"}";

  /// §6.3/§7.1 : démarre le téléchargement en arrière-plan (no-op si un
  /// téléchargement est déjà en cours). Ne lève jamais : toute erreur passe
  /// par [UpdatePhase.failed] (§10.1).
  Future<void> start({
    required String url,
    required String version,
    required String platform,
    String? expectedSha256,
  }) async {
    if (_phase == UpdatePhase.downloading) return;
    _url = url;
    _version = version;
    _platform = platform;
    _expectedSha256 = expectedSha256;
    _cancelRequested = false;
    _failureReason = null;
    _received = 0;
    _total = null;
    _setPhase(UpdatePhase.downloading);
    try {
      await _download(url, version, platform, expectedSha256);
      _readyFile = _fileName(version, platform);
      await _persistReady(version, _readyFile!);
      _setPhase(UpdatePhase.ready);
    } on _UpdateCancelled {
      _readyFile = null;
      _setPhase(UpdatePhase.idle);
    } catch (e) {
      _failureReason = e.toString();
      await _registerFailure(version);
      _setPhase(UpdatePhase.failed);
    }
  }

  /// §10.2 : « Réessayer » — relance avec les mêmes paramètres ; la reprise
  /// (Range) se fait si le fichier partiel existe encore.
  Future<void> retry() {
    final url = _url, version = _version, platform = _platform;
    if (url == null || version == null || platform == null) return Future.value();
    return start(
        url: url,
        version: version,
        platform: platform,
        expectedSha256: _expectedSha256);
  }

  /// §7.6 : « Annuler » — arrête le téléchargement ET supprime le fichier
  /// partiel. Aucune proposition avant le prochain lancement (rien n'est
  /// persisté) ; ce n'est pas un échec (compteur §10.4 intact).
  Future<void> cancel() async {
    if (_phase != UpdatePhase.downloading) return;
    _cancelRequested = true;
    final sub = _activeSub;
    _activeSub = null;
    await sub?.cancel();
    // Débloque l'attente de _download si le flux est suspendu.
    final d = _done;
    if (d != null && !d.isCompleted) d.complete();
  }

  Future<void> _download(String url, String version, String platform,
      String? expectedSha) async {
    // §7.9 : https uniquement — vérifié AVANT toute écriture de fichier.
    if (!url.startsWith("https://")) {
      throw StateError("URL de téléchargement non https : $url");
    }
    final dir = Directory(await (_cacheDir ?? _defaultCacheDir)());
    if (!dir.existsSync()) dir.createSync(recursive: true);
    final fileName = _fileName(version, platform);
    // §7.8 : le fichier vit dans le dossier de cache, jamais dans
    // l'installation. Le partiel porte le suffixe .part.
    final part = File(p.join(dir.path, "$fileName.part"));
    final startAt = part.existsSync() ? part.lengthSync() : 0;
    final request = http.Request("GET", Uri.parse(url));
    if (startAt > 0) request.headers["range"] = "bytes=$startAt-";
    final streamed =
        await _client.send(request).timeout(const Duration(seconds: 30));
    if (_cancelRequested) {
      // Annulation arrivée pendant l'envoi : rien d'écrit, on supprime
      // l'éventuel partiel d'une tentative précédente (§7.6).
      if (part.existsSync()) part.deleteSync();
      throw _UpdateCancelled();
    }
    final int? expectedTotal;
    final IOSink sink;
    if (streamed.statusCode == 206) {
      // §7.7 : le serveur accepte la reprise — on ajoute à la suite.
      final len = _contentLength(streamed);
      expectedTotal = _contentRangeTotal(streamed) ??
          (startAt > 0 && len != null ? startAt + len : null);
      sink = part.openWrite(mode: FileMode.append);
      _received = startAt;
    } else if (streamed.statusCode == 200) {
      // §7.7 : pas de reprise possible — on repart du début (troncature).
      expectedTotal = _contentLength(streamed);
      sink = part.openWrite(mode: FileMode.write);
      _received = 0;
    } else {
      throw StateError("téléchargement échoué : HTTP ${streamed.statusCode}");
    }
    _total = expectedTotal;
    notifyListeners();
    final done = _done = Completer<void>();
    _activeSub = streamed.stream.listen(
      (chunk) {
        if (_cancelRequested) {
          unawaited(_activeSub?.cancel());
          return;
        }
        _received += chunk.length;
        sink.add(chunk);
        notifyListeners();
      },
      onDone: () => done.complete(),
      onError: (Object e, StackTrace st) => done.completeError(e, st),
    );
    try {
      await done.future;
      await sink.close();
    } catch (e) {
      try {
        await sink.close();
      } catch (_) {}
      rethrow;
    } finally {
      _activeSub = null;
      _done = null;
    }
    if (_cancelRequested) {
      // §7.6 : annulation → le partiel est supprimé.
      if (part.existsSync()) part.deleteSync();
      throw _UpdateCancelled();
    }
    // §8.1 : taille reçue == taille annoncée (quand le serveur la fournit).
    if (expectedTotal != null && _received != expectedTotal) {
      if (part.existsSync()) part.deleteSync();
      throw StateError(
          "taille reçue ($_received) ≠ taille annoncée ($expectedTotal)");
    }
    final finalFile = File(p.join(dir.path, fileName));
    if (finalFile.existsSync()) finalFile.deleteSync();
    part.renameSync(finalFile.path);
    // §8.1 : archive lisible + somme de contrôle SI fournie (le contrat §5
    // n'en fournit pas — chemin conditionnel testé avec un serveur simulé).
    final bytes = await finalFile.readAsBytes();
    try {
      ZipDecoder().decodeBytes(bytes);
    } catch (e) {
      finalFile.deleteSync();
      throw StateError("archive téléchargée illisible : $e");
    }
    if (expectedSha != null && expectedSha.trim().isNotEmpty) {
      final digest = sha256.convert(bytes).toString();
      if (digest.toLowerCase() != expectedSha.trim().toLowerCase()) {
        finalFile.deleteSync();
        throw StateError("somme de contrôle divergente : attendue $expectedSha, "
            "reçue $digest");
      }
    }
  }

  int? _contentLength(http.StreamedResponse r) =>
      int.tryParse(r.headers["content-length"] ?? "");

  /// « bytes 0-99/1234 » → 1234 (total connu du serveur).
  int? _contentRangeTotal(http.StreamedResponse r) {
    final m = RegExp(r"/(\d+)$").firstMatch(r.headers["content-range"] ?? "");
    return m == null ? null : int.tryParse(m.group(1)!);
  }

  // ---- persistance (§8.2 repère, §10.4 compteur) -------------------------

  Future<void> _persistReady(String version, String fileName) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_readyVersionPref, version);
      await prefs.setString(_readyFilePref, fileName);
    } catch (e) {
      debugPrint("tapitask: update ready persist failed: $e");
    }
  }

  /// §8.2 : restaure le repère « Mise à jour prête » au lancement — il survit
  /// à une interruption de l'app TANT QUE le fichier cache existe et que la
  /// version est plus récente que la version installée (sinon : mise à jour
  /// déjà installée ou cache nettoyé → repère effacé).
  Future<void> loadPersisted({String? currentVersion}) async {
    if (_phase != UpdatePhase.idle) return;
    try {
      final prefs = await SharedPreferences.getInstance();
      final version = prefs.getString(_readyVersionPref);
      final fileName = prefs.getString(_readyFilePref);
      if (version == null || fileName == null) return;
      Future<void> clear() async {
        await prefs.remove(_readyVersionPref);
        await prefs.remove(_readyFilePref);
      }

      final current = currentVersion ?? appVersion;
      // Version installée non parsable (build « dev » sans APP_VERSION) :
      // comparaison impossible → on NE détruit pas le repère.
      if (parseSemver(current) != null && !isNewer(version, current)) {
        await clear();
        return;
      }
      final dir = Directory(await (_cacheDir ?? _defaultCacheDir)());
      if (!File(p.join(dir.path, fileName)).existsSync()) {
        await clear();
        return;
      }
      _version = version;
      _readyFile = fileName;
      _setPhase(UpdatePhase.ready);
    } catch (e) {
      debugPrint("tapitask: update loadPersisted failed: $e");
    }
  }

  /// Chemin complet du fichier prêt (null si aucune mise à jour prête).
  Future<String?> readyFilePath() async {
    if (_phase != UpdatePhase.ready) return null;
    final fileName = _readyFile;
    if (fileName == null) return null;
    final dir = Directory(await (_cacheDir ?? _defaultCacheDir)());
    return p.join(dir.path, fileName);
  }

  /// §10.4 : nombre d'échecs CONSÉCUTIFS de [version] (0 si le compteur
  /// porte sur une autre version). Persisté : survit au relancement.
  Future<int> failCountFor(String version) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      if (prefs.getString(_failVersionPref) != version) return 0;
      return prefs.getInt(_failCountPref) ?? 0;
    } catch (_) {
      return 0;
    }
  }

  Future<void> _registerFailure(String version) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final previous = prefs.getString(_failVersionPref) == version
          ? (prefs.getInt(_failCountPref) ?? 0)
          : 0;
      await prefs.setString(_failVersionPref, version);
      await prefs.setInt(_failCountPref, previous + 1);
    } catch (e) {
      debugPrint("tapitask: update failure count persist failed: $e");
    }
  }

  void _setPhase(UpdatePhase phase) {
    _phase = phase;
    notifyListeners();
  }
}