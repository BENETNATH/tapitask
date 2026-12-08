// Spec 2026-12-08 (tray update indicator) : mapping d'état porté au natif
// (tray + ligne de tête du flyout). Fonctions pures + notification sur le
// channel existant "tapitask/win32" (dédup par changement d'état).
import "package:drift/native.dart";
import "package:flutter/services.dart";
import "package:flutter_test/flutter_test.dart";
import "package:tapitask/data/database.dart";
import "package:tapitask/data/update_indicator.dart";
import "package:tapitask/data/update_service.dart";
import "package:tapitask/l10n/s.dart";
import "package:tapitask/platform/flyout_bridge.dart";
import "package:tapitask/state/app_state.dart";

UpdateInfo makeInfo({
  bool client = false,
  bool server = false,
  String latest = "1.2.0",
  String? serverVersion = "1.1.0",
}) =>
    UpdateInfo(
        clientAvailable: client,
        latest: latest,
        clientCurrent: "1.0.0",
        serverRequired: server,
        serverVersion: serverVersion);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group("mapping updateIndicatorFor", () {
    test("client passe devant serveur (priorité d'affichage)", () {
      final ind = updateIndicatorFor(makeInfo(client: true, server: true));
      expect(ind.kind, "client");
      expect(ind.clientLatest, "1.2.0");
      expect(ind.serverLatest, "1.1.0");
    });

    test("serveur seul → kind server", () {
      final ind = updateIndicatorFor(makeInfo(client: false, server: true));
      expect(ind.kind, "server");
      expect(ind.clientLatest, "1.2.0");
    });

    test("none quand tout à jour, neutre ou sans info — ligne cachée", () {
      expect(updateIndicatorFor(null).kind, "none");
      expect(updateIndicatorFor(makeInfo(latest: "")).kind, "none");
      expect(updateIndicatorFor(makeInfo()).kind, "none");
      expect(updateIndicatorFor(makeInfo()).isVisible, false);
      expect(updateIndicatorFor(makeInfo(client: true)).isVisible, true);
    });

    test("version serveur inconnue → serverLatest vide", () {
      final ind =
          updateIndicatorFor(makeInfo(client: true, serverVersion: null));
      expect(ind.serverLatest, "");
    });
  });

  group("messages flyout FR/EN", () {
    test("FR client — sous-ligne compatible", () {
      S.setLocale("fr");
      final m = updateIndicatorMessages(
          updateIndicatorFor(makeInfo(client: true, server: false)));
      expect(m.title, "Mise à jour client dispo :");
      expect(m.version, "1.2.0");
      expect(m.sub, "le serveur 1.1.0 est compatible");
    });

    test("FR client — état serveur exact quand le serveur est en retard", () {
      S.setLocale("fr");
      final m = updateIndicatorMessages(
          updateIndicatorFor(makeInfo(client: true, server: true)));
      expect(m.sub, "le serveur 1.1.0 a une mise à jour");
    });

    test("FR serveur seul — sous-ligne admin", () {
      S.setLocale("fr");
      final m = updateIndicatorMessages(
          updateIndicatorFor(makeInfo(client: false, server: true)));
      expect(m.title, "Mise à jour serveur dispo :");
      expect(m.version, "1.2.0");
      expect(m.sub, "côté serveur, contactez l'admin");
    });

    test("FR client — serveur muet → pas de sous-ligne", () {
      S.setLocale("fr");
      final m = updateIndicatorMessages(updateIndicatorFor(
          makeInfo(client: true, serverVersion: null)));
      expect(m.sub, "");
    });

    test("EN — titres et sous-lignes traduits", () {
      S.setLocale("en");
      final c = updateIndicatorMessages(
          updateIndicatorFor(makeInfo(client: true, server: false)));
      expect(c.title, "Client update available:");
      expect(c.sub, "server 1.1.0 is compatible");
      final b = updateIndicatorMessages(
          updateIndicatorFor(makeInfo(client: true, server: true)));
      expect(b.sub, "server 1.1.0 has an update");
      final s = updateIndicatorMessages(
          updateIndicatorFor(makeInfo(client: false, server: true)));
      expect(s.title, "Server update available:");
      expect(s.sub, "server-side, contact your admin");
      S.setLocale("fr");
    });
  });

  group("notification native setUpdateIndicator", () {
    late AppDb db;
    late AppState state;
    late FlyoutBridge bridge;
    final calls = <MethodCall>[];

    setUp(() async {
      calls.clear();
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(
              const MethodChannel("tapitask/win32"), (call) async {
        calls.add(call);
        return null;
      });
      db = AppDb.forTesting(NativeDatabase.memory());
      state = AppState(db: db);
      bridge = FlyoutBridge(state);
    });

    tearDown(() async {
      bridge.dispose();
      await db.close();
      S.setLocale("fr");
    });

    test("manifest envoyé tel quel, dédupliqué, renvoyé au changement de kind",
        () async {
      S.setLocale("fr");
      final client = updateIndicatorFor(makeInfo(client: true));
      await bridge.pushUpdateIndicator(client);
      expect(calls.length, 1);
      final args = calls.single.arguments as Map;
      expect(args["kind"], "client");
      expect(args["clientLatest"], "1.2.0");
      expect(args["serverLatest"], "1.1.0");
      expect(args["title"], "Mise à jour client dispo :");
      expect(args["version"], "1.2.0");
      expect(args["sub"], "le serveur 1.1.0 est compatible");

      // État identique : aucune re-notification (manifest = changement).
      await bridge.pushUpdateIndicator(client);
      expect(calls.length, 1,
          reason: "dédup : un état identique ne redemande pas la notif");

      // Changement de kind → nouvelle notif.
      await bridge.pushUpdateIndicator(
          updateIndicatorFor(makeInfo(client: false, server: true)));
      expect(calls.length, 2);
      expect((calls.last.arguments as Map)["kind"], "server");

      // none → notif de masquage.
      await bridge.pushUpdateIndicator(updateIndicatorFor(null));
      expect(calls.length, 3);
      expect((calls.last.arguments as Map)["kind"], "none");
    });
  });

  test("une vérification sans réponse ne fait pas disparaître l'indicateur",
      () async {
    final db = AppDb.forTesting(NativeDatabase.memory());
    final state = AppState(db: db);
    final known = makeInfo(client: true);
    state.setUpdateIndicator(known);
    // Ce que renvoie checkForUpdates quand le réseau échoue.
    state.setUpdateIndicator(makeInfo(latest: "", serverVersion: null));
    expect(state.indicatorInfo, same(known));
    expect(updateIndicatorFor(state.indicatorInfo).kind, "client");
    await db.close();
  });
}
