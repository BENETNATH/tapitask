// Spec 2026-12-06 §6-§10 — UpdateController : proposition au démarrage
// (§6, garde §10.4 des 3 échecs consécutifs), acceptation/report, panneau
// de téléchargement (§7.3 fermeture sans arrêt, §7.6 annulation),
// installation (§8.5 attente du sync en cours, §8.3 fenêtre unique).
// Serveur simulé = client http bouché — AUCUN réseau dans les tests.
import "dart:async";
import "dart:io";

import "package:archive/archive.dart";
import "package:flutter_test/flutter_test.dart";
import "package:http/http.dart" as http;
import "package:shared_preferences/shared_preferences.dart";
import "package:tapitask/data/update_manager.dart";
import "package:tapitask/data/update_service.dart";
import "package:tapitask/state/update_controller.dart";

class FakeStreamClient implements http.Client {
  final Future<http.StreamedResponse> Function(http.Request) handler;
  FakeStreamClient(this.handler);

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async =>
      handler(request as http.Request);

  @override
  void close() {}

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnimplementedError("non utilisé : ${invocation.memberName}");
}

List<int> fakeZipBytes() {
  final archive = Archive()
    ..addFile(ArchiveFile("tapitask.exe", 3, [1, 2, 3]));
  return ZipEncoder().encode(archive)!;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory cache;

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    cache = Directory.systemTemp.createTempSync("tapitask-upctl");
  });

  tearDown(() {
    if (cache.existsSync()) cache.deleteSync(recursive: true);
  });

  Future<void> settle([int n = 10]) async {
    for (var i = 0; i < n; i++) {
      await Future<void>.delayed(Duration.zero);
    }
  }

  /// Attend qu'une phase soit atteinte (borne 5 s) : le téléchargement
  /// tourne en arrière-plan avec de vraies IO fichier — sous charge (suite
  /// complète en parallèle), un nombre fixe de tours de boucle ne suffit pas.
  Future<void> waitPhase(UpdateManager m, UpdatePhase p) async {
    final sw = Stopwatch()..start();
    while (m.phase != p) {
      if (sw.elapsed > const Duration(seconds: 5)) {
        fail("phase « $p » non atteinte (actuelle : ${m.phase}) "
            "${m.failureReason ?? ""}");
      }
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
  }

  /// Manager dont le serveur « répond » immédiatement avec un zip complet.
  UpdateManager okManager() => UpdateManager(
      httpClient: FakeStreamClient((request) async {
        final bytes = fakeZipBytes();
        return http.StreamedResponse(Stream.value(bytes), 200,
            headers: {"content-length": "${bytes.length}"});
      }),
      cacheDir: () async => cache.path);

  UpdateInfo info(String v) => UpdateInfo(
      clientAvailable: true,
      latest: v,
      clientCurrent: "0.6.9",
      serverRequired: false);

  // ---- §10.4 : garde des 3 échecs consécutifs ---------------------------

  test("§10.4 : 3 échecs consécutifs de la version proposée → pas de proposition auto",
      () async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString("update_fail_version", "0.7.0");
    await prefs.setInt("update_fail_count", 3);
    final c = UpdateController(
        manager: UpdateManager(cacheDir: () async => cache.path));
    await c.offer(info("0.7.0"),
        platform: "windows", packageUrl: "https://srv/x.zip");
    expect(c.hasProposal, isFalse,
        reason: "§10.4 : plus de proposition auto — accès manuel via Réglages");
  });

  test("§6.1 : offre normale → proposition ; sans URL paquet → rien à proposer",
      () async {
    final c = UpdateController(
        manager: UpdateManager(cacheDir: () async => cache.path));
    await c.offer(info("0.7.0"),
        platform: "windows", packageUrl: null);
    expect(c.hasProposal, isFalse,
        reason: "pas de paquet pour la plateforme → rien à proposer");
    await c.offer(info("0.7.0"),
        platform: "windows", packageUrl: "https://srv/x.zip", sha256: "aa" * 32);
    expect(c.hasProposal, isTrue);
  });

  // ---- §7.1 : « Télécharger » → téléchargement en arrière-plan ----------

  test("§7.1 : accept() → téléchargement en arrière-plan puis prêt + repère persisté",
      () async {
    final c = UpdateController(manager: okManager());
    await c.offer(info("0.7.0"),
        platform: "windows", packageUrl: "https://srv/x.zip");
    c.accept();
    expect(c.hasProposal, isFalse,
        reason: "la proposition est consommée — le dialog se ferme");
    expect(c.panelOpen, isTrue);
    await waitPhase(c.manager, UpdatePhase.ready);
    expect(c.manager.phase, UpdatePhase.ready);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString("update_ready_version"), "0.7.0");
    expect(prefs.getString("update_ready_file"), isNotNull);
  });

  test("§6.3 : later() → la proposition est repoussée (re-proposée au prochain lancement)",
      () async {
    final c = UpdateController(
        manager: UpdateManager(cacheDir: () async => cache.path));
    await c.offer(info("0.7.0"),
        platform: "windows", packageUrl: "https://srv/x.zip");
    c.later();
    expect(c.hasProposal, isFalse);
  });

  // ---- §7.3 : le panneau se ferme, le téléchargement continue -----------

  test("§7.3 : fermer le panneau ne stoppe pas le téléchargement", () async {
    final bytes = fakeZipBytes();
    final sc = StreamController<List<int>>();
    final c = UpdateController(
        manager: UpdateManager(
            httpClient: FakeStreamClient((request) async =>
                http.StreamedResponse(sc.stream, 200,
                    headers: {"content-length": "${bytes.length}"})),
            cacheDir: () async => cache.path));
    await c.offer(info("0.7.0"),
        platform: "windows", packageUrl: "https://srv/x.zip");
    c.accept();
    await settle();
    sc.add(bytes.sublist(0, 4));
    await settle();
    expect(c.manager.phase, UpdatePhase.downloading);
    c.closePanel();
    expect(c.panelOpen, isFalse, reason: "le panneau est fermé…");
    expect(c.manager.phase, UpdatePhase.downloading,
        reason: "…mais le téléchargement continue");
    sc.add(bytes.sublist(4));
    await sc.close();
    await waitPhase(c.manager, UpdatePhase.ready);
    expect(c.manager.phase, UpdatePhase.ready);
  });

  // ---- §7.6 : « Annuler » -----------------------------------------------

  test("§7.6 : Annuler → phase idle, panneau fermé, partiel supprimé", () async {
    final sc = StreamController<List<int>>();
    final c = UpdateController(
        manager: UpdateManager(
            httpClient: FakeStreamClient((request) async =>
                http.StreamedResponse(sc.stream, 200,
                    headers: {"content-length": "1000"})),
            cacheDir: () async => cache.path));
    await c.offer(info("0.7.0"),
        platform: "windows", packageUrl: "https://srv/x.zip");
    c.accept();
    await settle();
    sc.add([1, 2, 3, 4]);
    await settle();
    expect(c.manager.phase, UpdatePhase.downloading);
    await c.cancel();
    await waitPhase(c.manager, UpdatePhase.idle);
    expect(c.manager.phase, UpdatePhase.idle);
    expect(c.panelOpen, isFalse);
    expect(
        File("${cache.path}/tapitask-update-0.7.0-windows.zip.part").existsSync(),
        isFalse);
  });

  // ---- §8.5 / §8.3 : installation ---------------------------------------

  /// amène le controller à l'état « prêt » (téléchargement complet).
  Future<UpdateController> readyController() async {
    final c = UpdateController(manager: okManager());
    await c.offer(info("0.7.0"),
        platform: "windows", packageUrl: "https://srv/x.zip");
    c.accept();
    await waitPhase(c.manager, UpdatePhase.ready);
    expect(c.manager.phase, UpdatePhase.ready);
    return c;
  }

  test("§8.5 : install() attend la fin du sync en cours avant l'action",
      () async {
    var busyCalls = 0;
    var busyAtInstall = true;
    List<String>? installed;
    final c2 = UpdateController(
        manager: okManager(),
        syncIsBusy: () {
          busyCalls++;
          return busyCalls <= 2;
        });
    await c2.offer(info("0.7.0"),
        platform: "windows", packageUrl: "https://srv/x.zip");
    c2.accept();
    await waitPhase(c2.manager, UpdatePhase.ready);
    await c2.install(run: (path, version) async {
      busyAtInstall = busyCalls > 2;
      installed = [path, version];
    });
    expect(installed![1], "0.7.0");
    expect(installed![0], endsWith("tapitask-update-0.7.0-windows.zip"));
    expect(busyAtInstall, isTrue,
        reason: "§8.5 : l'action ne part qu'une fois le sync terminé");
    expect(busyCalls, greaterThan(2));
  });
  test("§8.3 : install() pendant une installation en cours → no-op (fenêtre unique)",
      () async {
    final c = await readyController();
    final gate = Completer<void>();
    var calls = 0;
    final f1 = c.install(run: (path, version) async {
      calls++;
      await gate.future;
    });
    await settle();
    final f2 = c.install(run: (path, version) async {
      calls++;
    });
    gate.complete();
    await Future.wait([f1, f2]);
    expect(calls, 1, reason: "§8.3 : une seule fenêtre d'installation");
  });

  test("install() sans mise à jour prête → no-op", () async {
    final c = UpdateController(
        manager: UpdateManager(cacheDir: () async => cache.path));
    var called = false;
    await c.install(run: (path, version) async {
      called = true;
    });
    expect(called, isFalse);
  });

  // ---- §10.1/§10.2 : échec → dialog, « Réessayer » -----------------------

  test("§10.1 : échec → failureDialogPending ; markFailureShown ; retry() relance",
      () async {
    final sc = StreamController<List<int>>();
    var attempt = 0;
    final c = UpdateController(
        manager: UpdateManager(
            httpClient: FakeStreamClient((request) async {
              attempt++;
              if (attempt == 1) {
                unawaited(Future<void>.delayed(
                    Duration.zero, () => sc.addError(StateError("coupure"))));
                return http.StreamedResponse(sc.stream, 200,
                    headers: {"content-length": "100"});
              }
              final bytes = fakeZipBytes();
              return http.StreamedResponse(Stream.value(bytes), 200,
                  headers: {"content-length": "${bytes.length}"});
            }),
            cacheDir: () async => cache.path));
    await c.offer(info("0.7.0"),
        platform: "windows", packageUrl: "https://srv/x.zip");
    c.accept();
    await waitPhase(c.manager, UpdatePhase.failed);
    expect(c.manager.phase, UpdatePhase.failed);
    expect(c.failureDialogPending, isTrue);
    await c.retry();
    expect(c.manager.phase, UpdatePhase.ready,
        reason: "§10.2 : « Réessayer » reprend le téléchargement");
    expect(c.failureDialogPending, isFalse);
  });

  // ---- §8.2 : restauration du repère --------------------------------------

  test("§8.2 : loadPersisted restaure le repère « prête » au lancement",
      () async {
    File("${cache.path}/tapitask-update-0.7.0-windows.zip")
        .writeAsBytesSync(fakeZipBytes());
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString("update_ready_version", "0.7.0");
    await prefs.setString("update_ready_file",
        "tapitask-update-0.7.0-windows.zip");
    final c = UpdateController(
        manager: UpdateManager(cacheDir: () async => cache.path));
    await c.loadPersisted(currentVersion: "0.6.9");
    expect(c.manager.phase, UpdatePhase.ready);
  });

  test("le controller relaye les notifications du manager", () async {
    final c = UpdateController(manager: okManager());
    var notified = 0;
    c.addListener(() => notified++);
    await c.offer(info("0.7.0"),
        platform: "windows", packageUrl: "https://srv/x.zip");
    expect(notified, greaterThanOrEqualTo(1));
    c.accept();
    await waitPhase(c.manager, UpdatePhase.ready);
    expect(notified, greaterThanOrEqualTo(3),
        reason: "downloading → ready : relayés par le controller");
  });
}