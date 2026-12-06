// Spec 2026-12-06 §7/§8/§10 — UpdateManager : téléchargement en arrière-plan
// (reprise Range, annulation, https only, dossier de cache), vérification
// (§8.1 : taille, archive lisible, somme de contrôle conditionnelle),
// persistance du repère « prête » (§8.2) et compteur d'échecs (§10.4).
// Serveur simulé = client http bouché — AUCUN réseau dans les tests.
import "dart:async";
import "dart:convert";
import "dart:io";

import "package:archive/archive.dart";
import "package:crypto/crypto.dart";
import "package:flutter_test/flutter_test.dart";
import "package:http/http.dart" as http;
import "package:shared_preferences/shared_preferences.dart";
import "package:tapitask/data/update_manager.dart";

/// Client http factice : [handler] choisit la réponse (statut, en-têtes,
/// corps streamé) ; chaque requête est enregistrée (vérification des
/// en-têtes Range).
class FakeStreamClient implements http.Client {
  final Future<http.StreamedResponse> Function(http.Request) handler;
  final requests = <http.Request>[];
  FakeStreamClient(this.handler);

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    final req = request as http.Request;
    requests.add(req);
    return handler(req);
  }

  @override
  void close() {}

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnimplementedError("non utilisé : ${invocation.memberName}");
}

List<int> fakeZipBytes() {
  final archive = Archive()
    ..addFile(ArchiveFile("tapitask.exe", 3, [1, 2, 3]))
    ..addFile(ArchiveFile("data/ICU.dat", 2, [4, 5]));
  return ZipEncoder().encode(archive)!;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory cache;
  late UpdateManager manager;
  const url = "https://srv.example.com/releases/download/tapitask-0.7.0-windows-x64.zip";

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    cache = Directory.systemTemp.createTempSync("tapitask-updmgr");
    manager = UpdateManager(cacheDir: () async => cache.path);
  });

  tearDown(() {
    if (cache.existsSync()) cache.deleteSync(recursive: true);
  });

  Future<void> settle([int times = 8]) async {
    for (var i = 0; i < times; i++) {
      await Future<void>.delayed(Duration.zero);
    }
  }

  FakeStreamClient fullZipServer({String? sha256}) {
    final bytes = fakeZipBytes();
    return FakeStreamClient((request) async => http.StreamedResponse(
        Stream.value(bytes), 200,
        headers: {
          "content-length": "${bytes.length}",
          if (sha256 != null) "x-check": sha256,
        }));
  }

  // ---- §7.9 : https uniquement -----------------------------------------

  test("§7.9 : URL http:// refusée — aucun fichier, aucune requête", () async {
    final client = fullZipServer();
    manager = UpdateManager(httpClient: client, cacheDir: () async => cache.path);
    await manager.start(
        url: "http://srv.example.com/x.zip",
        version: "0.7.0",
        platform: "windows");
    expect(manager.phase, UpdatePhase.failed);
    expect(manager.failureReason, contains("https"));
    expect(client.requests, isEmpty, reason: "rien ne part avant le garde https");
    expect(cache.listSync().where((f) => f.path.endsWith(".part")), isEmpty);
  });

  // ---- §7.1/§7.8/§8.2 : téléchargement nominal → prêt + persisté --------

  test("§7/§8.2 : téléchargement complet → fichier dans le cache, repère persisté",
      () async {
    final bytes = fakeZipBytes();
    manager = UpdateManager(
        httpClient: fullZipServer(), cacheDir: () async => cache.path);
    await manager.start(url: url, version: "0.7.0", platform: "windows");
    expect(manager.phase, UpdatePhase.ready);
    expect(manager.version, "0.7.0");
    expect(manager.receivedBytes, bytes.length);
    expect(manager.totalBytes, bytes.length);
    final file = File("${cache.path}/tapitask-update-0.7.0-windows.zip");
    expect(file.existsSync(), isTrue,
        reason: "§7.8 : écrit dans le dossier de cache, jamais l'installation");
    expect(file.readAsBytesSync(), bytes);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString("update_ready_version"), "0.7.0");
    expect(prefs.getString("update_ready_file"),
        "tapitask-update-0.7.0-windows.zip");
    expect(await manager.readyFilePath(), file.path);
  });

  test("§7.4 : progression — reçu/total alimentés pendant le téléchargement",
      () async {
    final bytes = fakeZipBytes();
    final controller = StreamController<List<int>>();
    manager = UpdateManager(
        httpClient: FakeStreamClient((request) async {
          // Corps livré en deux morceaux, le second contrôlé par le test.
          unawaited(Future<void>.delayed(Duration.zero, () {
            controller.add(bytes.sublist(0, 4));
          }));
          return http.StreamedResponse(
              controller.stream, 200,
              headers: {"content-length": "${bytes.length}"});
        }),
        cacheDir: () async => cache.path);
    final f = manager.start(url: url, version: "0.7.0", platform: "windows");
    await settle();
    expect(manager.phase, UpdatePhase.downloading);
    expect(manager.totalBytes, bytes.length,
        reason: "taille totale lue dans content-length");
    expect(manager.receivedBytes, 4);
    controller.add(bytes.sublist(4));
    await controller.close();
    await f;
    expect(manager.phase, UpdatePhase.ready);
    expect(manager.receivedBytes, bytes.length);
  });

  // ---- §7.7 : reprise Range (206) et repli 200 --------------------------

  test("§7.7 : reprise — serveur 206 → suite ajoutée au fichier partiel",
      () async {
    final bytes = fakeZipBytes();
    final part = File("${cache.path}/tapitask-update-0.7.0-windows.zip.part");
    part.writeAsBytesSync(bytes.sublist(0, 4), flush: true);
    final client = FakeStreamClient((request) async {
      expect(request.headers["range"], "bytes=4-",
          reason: "reprise à l'octet où le fichier s'est arrêté");
      return http.StreamedResponse(Stream.value(bytes.sublist(4)), 206,
          headers: {
            "content-length": "${bytes.length - 4}",
            "content-range": "bytes 4-${bytes.length - 1}/${bytes.length}",
          });
    });
    manager = UpdateManager(httpClient: client, cacheDir: () async => cache.path);
    await manager.start(url: url, version: "0.7.0", platform: "windows");
    expect(manager.phase, UpdatePhase.ready);
    expect(File("${cache.path}/tapitask-update-0.7.0-windows.zip")
        .readAsBytesSync(), bytes,
        reason: "4 octets repris + suite = archive complète");
  });

  test("§7.7 : serveur sans reprise (200) → téléchargement depuis le début",
      () async {
    final bytes = fakeZipBytes();
    final part = File("${cache.path}/tapitask-update-0.7.0-windows.zip.part");
    part.writeAsBytesSync(List.filled(4, 0xFF), flush: true);
    final client = FakeStreamClient((request) async => http.StreamedResponse(
        Stream.value(bytes), 200,
        headers: {"content-length": "${bytes.length}"}));
    manager = UpdateManager(httpClient: client, cacheDir: () async => cache.path);
    await manager.start(url: url, version: "0.7.0", platform: "windows");
    expect(manager.phase, UpdatePhase.ready);
    expect(
        File("${cache.path}/tapitask-update-0.7.0-windows.zip")
            .readAsBytesSync(),
        bytes,
        reason: "200 ignore la reprise : le fichier repart de zéro, pas de concaténation");
  });

  // ---- §7.6/§7.7 : annulation et interruption ---------------------------

  test("§7.6 : Annuler → fichier partiel supprimé, rien de persisté", () async {
    final controller = StreamController<List<int>>();
    manager = UpdateManager(
        httpClient: FakeStreamClient((request) async => http.StreamedResponse(
            controller.stream, 200,
            headers: {"content-length": "1000"})),
        cacheDir: () async => cache.path);
    final f = manager.start(url: url, version: "0.7.0", platform: "windows");
    await settle();
    controller.add([1, 2, 3, 4]);
    await settle();
    expect(manager.phase, UpdatePhase.downloading);
    await manager.cancel();
    await f;
    await settle();
    expect(manager.phase, UpdatePhase.idle);
    final part = File("${cache.path}/tapitask-update-0.7.0-windows.zip.part");
    expect(part.existsSync(), isFalse,
        reason: "§7.6 : le partiel est supprimé — aucune proposition avant le prochain lancement");
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString("update_ready_version"), isNull);
    expect(prefs.getInt("update_fail_count"), isNull,
        reason: "annuler n'est pas un échec : compteur intact");
  });

  test("§7.7/§10 : coupure en cours → échec, partiel CONSERVÉ pour la reprise",
      () async {
    final controller = StreamController<List<int>>();
    manager = UpdateManager(
        httpClient: FakeStreamClient((request) async => http.StreamedResponse(
            controller.stream, 200,
            headers: {"content-length": "1000"})),
        cacheDir: () async => cache.path);
    final f = manager.start(url: url, version: "0.7.0", platform: "windows");
    await settle();
    controller.add([1, 2, 3, 4]);
    await settle();
    controller.addError(StateError("connexion coupée"));
    await f;
    expect(manager.phase, UpdatePhase.failed);
    final part = File("${cache.path}/tapitask-update-0.7.0-windows.zip.part");
    expect(part.existsSync(), isTrue,
        reason: "§7.7 : le partiel sert à la reprise");
    expect(part.lengthSync(), 4);
    expect(await manager.failCountFor("0.7.0"), 1);
  });

  test("§10.2 : Réessayer après échec → reprise (Range) jusqu'au succès",
      () async {
    final bytes = fakeZipBytes();
    var attempt = 0;
    final controller = StreamController<List<int>>();
    manager = UpdateManager(
        httpClient: FakeStreamClient((request) async {
          attempt++;
          if (attempt == 1) {
            // Première tentative : coupure après 4 octets.
            unawaited(Future<void>.delayed(Duration.zero,
                () => controller.add(bytes.sublist(0, 4))));
            return http.StreamedResponse(controller.stream, 200,
                headers: {"content-length": "${bytes.length}"});
          }
          // Seconde tentative : le serveur reprend où ça s'est arrêté.
          expect(request.headers["range"], "bytes=4-");
          return http.StreamedResponse(Stream.value(bytes.sublist(4)), 206,
              headers: {
                "content-length": "${bytes.length - 4}",
                "content-range": "bytes 4-${bytes.length - 1}/${bytes.length}",
              });
        }),
        cacheDir: () async => cache.path);
    final first = manager.start(url: url, version: "0.7.0", platform: "windows");
    await settle();
    controller.addError(StateError("coupure"));
    await first;
    expect(manager.phase, UpdatePhase.failed);
    await manager.retry();
    expect(manager.phase, UpdatePhase.ready,
        reason: "§10.2 : la reprise aboutit");
    expect(File("${cache.path}/tapitask-update-0.7.0-windows.zip")
        .readAsBytesSync(), bytes);
  });

  // ---- §8.1 : vérification (taille, archive, checksum conditionnelle) ---

  test("§8.1 : taille reçue ≠ taille annoncée → fichier supprimé, échec",
      () async {
    final bytes = fakeZipBytes();
    manager = UpdateManager(
        httpClient: FakeStreamClient((request) async => http.StreamedResponse(
            Stream.value(bytes), 200,
            headers: {"content-length": "${bytes.length + 50}"})),
        cacheDir: () async => cache.path);
    await manager.start(url: url, version: "0.7.0", platform: "windows");
    expect(manager.phase, UpdatePhase.failed);
    expect(cache.listSync(), isEmpty,
        reason: "§8.1/§10.3 : fichier non conforme → supprimé, rien ne traîne");
    expect(await manager.failCountFor("0.7.0"), 1);
  });

  test("§8.1 : archive illisible → fichier supprimé, échec signalé", () async {
    const garbage = "ce-ci-n-est-pas-un-zip";
    manager = UpdateManager(
        httpClient: FakeStreamClient((request) async => http.StreamedResponse(
            Stream.value(utf8.encode(garbage)), 200,
            headers: {"content-length": "${utf8.encode(garbage).length}"})),
        cacheDir: () async => cache.path);
    await manager.start(url: url, version: "0.7.0", platform: "windows");
    expect(manager.phase, UpdatePhase.failed);
    expect(manager.failureReason, isNotNull);
    expect(cache.listSync(), isEmpty);
  });

  test("§8.1 : checksum fournie et conforme → prêt", () async {
    final bytes = fakeZipBytes();
    final sha = sha256.convert(bytes).toString();
    manager = UpdateManager(
        httpClient: FakeStreamClient((request) async => http.StreamedResponse(
            Stream.value(bytes), 200,
            headers: {"content-length": "${bytes.length}"})),
        cacheDir: () async => cache.path);
    await manager.start(
        url: url, version: "0.7.0", platform: "windows", expectedSha256: sha);
    expect(manager.phase, UpdatePhase.ready);
  });

  test("§8.1 : checksum fournie et divergente → fichier supprimé, échec",
      () async {
    final bytes = fakeZipBytes();
    manager = UpdateManager(
        httpClient: FakeStreamClient((request) async => http.StreamedResponse(
            Stream.value(bytes), 200,
            headers: {"content-length": "${bytes.length}"})),
        cacheDir: () async => cache.path);
    await manager.start(
        url: url,
        version: "0.7.0",
        platform: "windows",
        expectedSha256: "f" * 64);
    expect(manager.phase, UpdatePhase.failed);
    expect(cache.listSync(), isEmpty);
  });

  test("§8.1 : checksum absente du contrat → pas de contrôle (déjà couvert nominal)",
      () async {
    manager = UpdateManager(
        httpClient: fullZipServer(), cacheDir: () async => cache.path);
    await manager.start(url: url, version: "0.7.0", platform: "windows");
    expect(manager.phase, UpdatePhase.ready,
        reason: "le chemin conditionnel sans checksum reste vert");
  });

  // ---- §10.4 : compteur d'échecs persisté -------------------------------

  test("§10.4 : 3 échecs de la même version → compteur 3, persisté entre instances",
      () async {
    Future<void> failOnce(String v) async {
      final controller = StreamController<List<int>>();
      final m = UpdateManager(
          httpClient: FakeStreamClient((request) async =>
              http.StreamedResponse(controller.stream, 200,
                  headers: {"content-length": "100"})),
          cacheDir: () async => cache.path);
      final f = m.start(
          url: url, version: v, platform: "windows");
      await settle();
      controller.addError(StateError("coupure"));
      await f;
      expect(m.phase, UpdatePhase.failed);
    }

    await failOnce("0.7.0");
    await failOnce("0.7.0");
    await failOnce("0.7.0");
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getInt("update_fail_count"), 3);
    expect(prefs.getString("update_fail_version"), "0.7.0");
    // Nouvelle instance (relancement de l'app) : le compteur survit.
    final reopened = UpdateManager(cacheDir: () async => cache.path);
    expect(await reopened.failCountFor("0.7.0"), 3);
    expect(await reopened.failCountFor("0.7.1"), 0,
        reason: "le compteur est par version");
  });

  test("§10.4 : échec d'une AUTRE version → compteur de celle-ci repart à 1",
      () async {
    Future<void> failOnce(String v) async {
      final controller = StreamController<List<int>>();
      final m = UpdateManager(
          httpClient: FakeStreamClient((request) async =>
              http.StreamedResponse(controller.stream, 200,
                  headers: {"content-length": "100"})),
          cacheDir: () async => cache.path);
      final f = m.start(url: url, version: v, platform: "windows");
      await settle();
      controller.addError(StateError("coupure"));
      await f;
    }

    await failOnce("0.7.0");
    await failOnce("0.7.0");
    await failOnce("0.7.1"); // autre version : « à suite » reset
    await failOnce("0.7.0"); // pas 3 consécutives pour 0.7.0
    expect(await manager.failCountFor("0.7.0"), 1,
        reason: "0.7.0 n'a plus 2 échecs consécutifs : l'échec intermédiaire "
            "0.7.1 casse la série");
  });

  // ---- §8.2 : restauration du repère au lancement ------------------------

  Future<void> persistReady(String version, String fileName, List<int> content) async {
    File("${cache.path}/$fileName").writeAsBytesSync(content, flush: true);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString("update_ready_version", version);
    await prefs.setString("update_ready_file", fileName);
  }

  test("§8.2 : repère persisté + fichier présent → prêt restauré au lancement",
      () async {
    final bytes = fakeZipBytes();
    await persistReady("0.7.0", "tapitask-update-0.7.0-windows.zip", bytes);
    await manager.loadPersisted(currentVersion: "0.6.9");
    expect(manager.phase, UpdatePhase.ready);
    expect(manager.version, "0.7.0");
    expect(await manager.readyFilePath(),
        "${cache.path}/tapitask-update-0.7.0-windows.zip");
  });

  test("§8.2 : fichier cache absent (nettoyé / zip consommé par l'install) "
      "→ repère effacé, rien affiché", () async {
    await persistReady("0.7.0", "tapitask-update-0.7.0-windows.zip", [1]);
    File("${cache.path}/tapitask-update-0.7.0-windows.zip").deleteSync();
    await manager.loadPersisted(currentVersion: "0.6.9");
    expect(manager.phase, UpdatePhase.idle);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString("update_ready_version"), isNull);
  });

  test("§8.2 : version prête ≤ version installée → repère effacé (déjà installée)",
      () async {
    await persistReady("0.7.0", "tapitask-update-0.7.0-windows.zip", [1]);
    await manager.loadPersisted(currentVersion: "0.7.0");
    expect(manager.phase, UpdatePhase.idle);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString("update_ready_file"), isNull);
  });

  test("§8.2 : 0.6.10 > 0.6.9 au relancement → le repère survit", () async {
    await persistReady("0.6.10", "tapitask-update-0.6.10-android.apk", [1]);
    await manager.loadPersisted(currentVersion: "0.6.9");
    expect(manager.phase, UpdatePhase.ready);
  });

  test("§8.2 : version installée non parsable (build dev « dev ») → le "
      "repère est CONSERVÉ — on ne peut pas comparer, on ne détruit pas",
      () async {
    await persistReady("0.7.0", "tapitask-update-0.7.0-windows.zip", [1]);
    await manager.loadPersisted(currentVersion: "dev");
    expect(manager.phase, UpdatePhase.ready);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString("update_ready_version"), "0.7.0");
  });
}