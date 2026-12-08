// Badge « Mise à jour requise » au boot : fonction pure updateBadge, badge de
// l'AppBar du HomeScreen (4 états + tap → UpdateDialog legacy), géométrie à
// 320 et 1280 logiques.
//
// Icônes : cloud_sync_outlined (serveur seul), cloud_sync (serveur + client),
// system_update_alt (client seul) ; les cloud_update_* de la spec n'existent
// pas dans la police Material Icons du projet.
import "package:drift/native.dart";
import "package:flutter_test/flutter_test.dart";
import "package:material_ui/material_ui.dart";
import "package:tapitask/data/database.dart";
import "package:tapitask/data/update_service.dart";
import "package:tapitask/l10n/s.dart";
import "package:tapitask/state/app_state.dart";
import "package:tapitask/ui/home_screen.dart";
import "package:tapitask/ui/update_badge.dart";

// Fixtures : serveur 0.5.0 en retard, client 0.6.0, latest 0.7.0.
const _serverOnly = UpdateInfo(
    clientAvailable: false,
    latest: "0.7.0",
    clientCurrent: "0.6.0",
    serverRequired: true,
    serverVersion: "0.5.0");
const _clientOnly = UpdateInfo(
    clientAvailable: true,
    latest: "0.7.0",
    clientCurrent: "0.6.0",
    serverRequired: false);
const _both = UpdateInfo(
    clientAvailable: true,
    latest: "0.7.0",
    clientCurrent: "0.6.0",
    serverRequired: true,
    serverVersion: "0.5.0");
const _neutral = UpdateInfo(
    clientAvailable: false,
    latest: "",
    clientCurrent: "0.6.0",
    serverRequired: false);

void main() {
  setUp(() => S.setLocale("fr"));

  // ---- unit : fonction pure updateBadge ------------------------------------

  group("updateBadge — fonction pure", () {
    test("latest vide (neutre) ou info absente → null", () {
      expect(updateBadge(_neutral), isNull);
      expect(updateBadge(null), isNull);
    });

    test("serveur seul → icône nuage contour + 1 ligne serveur", () {
      final badge = updateBadge(_serverOnly)!;
      expect(badge.icon, Icons.cloud_sync_outlined);
      expect(badge.lines, ["Serveur à mettre à jour : v0.5.0 → v0.7.0"]);
    });

    test("client seul → system_update_alt + 1 ligne client", () {
      final badge = updateBadge(_clientOnly)!;
      expect(badge.icon, Icons.system_update_alt);
      expect(badge.lines, ["App à mettre à jour : v0.6.0 → v0.7.0"]);
    });

    test("les deux → nuage plein + 2 lignes (serveur puis client), FR+EN",
        () {
      final badge = updateBadge(_both)!;
      expect(badge.icon, Icons.cloud_sync);
      expect(badge.lines, [
        "Serveur à mettre à jour : v0.5.0 → v0.7.0",
        "App à mettre à jour : v0.6.0 → v0.7.0",
      ]);
      S.setLocale("en");
      expect(updateBadge(_both)!.lines, [
        "Server update: v0.5.0 → v0.7.0",
        "App update: v0.6.0 → v0.7.0",
      ]);
      S.setLocale("fr");
    });

    test("ni l'un ni l'autre (tout à jour) → null", () {
      expect(
          updateBadge(const UpdateInfo(
              clientAvailable: false,
              latest: "0.7.0",
              clientCurrent: "0.7.0",
              serverRequired: false)),
          isNull);
    });
  });

  // ---- widget : badge dans l'AppBar du HomeScreen --------------------------

  group("HomeScreen — badge (widget)", () {
    Future<AppDb> pumpHome(WidgetTester tester, UpdateInfo? info,
        {bool admin = false}) async {
      final db = AppDb.forTesting(NativeDatabase.memory());
      final state = AppState(db: db)
        ..isAdmin = admin
        ..updateInfo = info;
      await tester.pumpWidget(MaterialApp(
          localizationsDelegates: const [GlobalMaterialLocalizations.delegate],
          home: HomeScreen(state: state)));
      await tester.pumpAndSettle();
      return db;
    }

    testWidgets("updateInfo null → aucun badge", (tester) async {
      final db = await pumpHome(tester, null);
      expect(find.byIcon(Icons.cloud_sync_outlined), findsNothing);
      expect(find.byIcon(Icons.system_update_alt), findsNothing);
      expect(find.byIcon(Icons.cloud_sync), findsNothing);
      await db.close();
    });

    testWidgets("latest vide (neutre) → aucun badge", (tester) async {
      final db = await pumpHome(tester, _neutral);
      expect(find.byIcon(Icons.cloud_sync_outlined), findsNothing);
      expect(find.byIcon(Icons.system_update_alt), findsNothing);
      expect(find.byIcon(Icons.cloud_sync), findsNothing);
      await db.close();
    });

    testWidgets("serveur seul → badge nuage contour + tooltip serveur",
        (tester) async {
      final db = await pumpHome(tester, _serverOnly);
      expect(find.byIcon(Icons.cloud_sync_outlined), findsOneWidget);
      expect(
          find.byTooltip("Serveur à mettre à jour : v0.5.0 → v0.7.0"),
          findsOneWidget);
      await db.close();
    });

    testWidgets("client seul → badge system_update_alt", (tester) async {
      final db = await pumpHome(tester, _clientOnly);
      expect(find.byIcon(Icons.system_update_alt), findsOneWidget);
      expect(find.byIcon(Icons.cloud_sync_outlined), findsNothing);
      await db.close();
    });

    testWidgets("les deux → badge nuage plein + tooltip 2 lignes",
        (tester) async {
      final db = await pumpHome(tester, _both);
      expect(find.byIcon(Icons.cloud_sync), findsOneWidget);
      expect(
          find.byTooltip(
              "Serveur à mettre à jour : v0.5.0 → v0.7.0\n"
              "App à mettre à jour : v0.6.0 → v0.7.0"),
          findsOneWidget);
      await db.close();
    });

    testWidgets("tap badge → UpdateDialog legacy (title « Mises à jour »)",
        (tester) async {
      final db = await pumpHome(tester, _serverOnly);
      await tester.tap(find.byIcon(Icons.cloud_sync_outlined));
      await tester.pumpAndSettle();
      expect(find.text(S.updates), findsOneWidget,
          reason: "title du dialog existant (mode legacy)");
      expect(find.text("Serveur 0.5.0"), findsOneWidget,
          reason: "la section serveur est déjà affichée par le dialog");
      expect(find.text(S.serverUpdateRequired), findsOneWidget);
      expect(tester.takeException(), isNull);
      await db.close();
    });
  });

  // ---- géométrie de l'AppBar ------------------------------------------------

  testWidgets(
      "géométrie 320 logique (640×1280 @2.0) : pire cas AM-5 (admin + badge) "
      "sans RenderFlex overflow — MD-5 appliqué après mesure", (tester) async {
    // À 320 logiques, le pire cas (checklist, today, calendar, search, admin,
    // badge, settings = 7 × 48 px) déborde de 16 px. Le menu ⋮ absorbe
    // search + calendar : checklist, today, admin, badge, settings et ⋮
    // tiennent avec de la marge.
    tester.view.physicalSize = const Size(640, 1280);
    tester.view.devicePixelRatio = 2.0;
    addTearDown(tester.view.reset);

    final db = AppDb.forTesting(NativeDatabase.memory());
    final state = AppState(db: db)
      ..isAdmin = true
      ..updateInfo = _both;
    await tester.pumpWidget(MaterialApp(
        localizationsDelegates: const [GlobalMaterialLocalizations.delegate],
        home: HomeScreen(state: state)));
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull,
        reason: "badge + toutes les actions : aucun RenderFlex overflow "
            "à 320 logiques (MD-5)");
    // Le badge est bien présent dans le pire cas.
    expect(find.byIcon(Icons.cloud_sync), findsOneWidget);
    // search + calendar vivent dans le menu ⋮, plus d'icônes directes.
    expect(find.byIcon(Icons.search), findsNothing);
    expect(find.byIcon(Icons.calendar_month_outlined), findsNothing);
    await tester.tap(find.byIcon(Icons.more_vert));
    await tester.pumpAndSettle();
    expect(find.text(S.calendar), findsOneWidget);
    expect(find.text(S.search), findsOneWidget);
    await db.close();
  });

  testWidgets(
      "largeur bureau (1280 logiques) : recherche et calendrier restent des "
      "icônes directes, pas de menu ⋮", (tester) async {
    tester.view.physicalSize = const Size(2560, 1600);
    tester.view.devicePixelRatio = 2.0;
    addTearDown(tester.view.reset);

    final db = AppDb.forTesting(NativeDatabase.memory());
    final state = AppState(db: db)
      ..isAdmin = true
      ..updateInfo = _both;
    await tester.pumpWidget(MaterialApp(
        localizationsDelegates: const [GlobalMaterialLocalizations.delegate],
        home: HomeScreen(state: state)));
    await tester.pumpAndSettle();

    expect(find.byIcon(Icons.more_vert), findsNothing);
    expect(find.byIcon(Icons.search), findsOneWidget);
    expect(find.byIcon(Icons.calendar_month_outlined), findsOneWidget);
    expect(find.byIcon(Icons.cloud_sync), findsOneWidget);
    await db.close();
  });
}
