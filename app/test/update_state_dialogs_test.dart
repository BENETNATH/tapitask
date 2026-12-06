// Spec 2026-12-06 §6-§10 — états UI d'après la maquette validée
// (specs/mockups/2026-12-06-mise-a-jour-demarrage) : état 1 (mode
// proposition de UpdateDialog), état 2 (panneau de progression), état 3
// (repère « Mise à jour prête »), état 4 (prêt à installer), état 5
// (échec), état 6 (installation, sans action) + formatage l10n.
import "package:flutter_test/flutter_test.dart";
import "package:material_ui/material_ui.dart";
import "package:tapitask/data/update_service.dart";
import "package:tapitask/l10n/s.dart";
import "package:tapitask/ui/update_dialog.dart";
import "package:tapitask/ui/update_flow.dart";

const _info = UpdateInfo(
    clientAvailable: true,
    latest: "0.7.0",
    clientCurrent: "0.6.1",
    notes: "corrections",
    serverRequired: false);

Future<void> pumpWithDialog(WidgetTester tester, Widget dialog) async {
  await tester.pumpWidget(MaterialApp(
    home: Scaffold(
        body: Center(
            child: Builder(
                builder: (context) => TextButton(
                    onPressed: () => showDialog<void>(
                        context: context,
                        barrierDismissible: false,
                        builder: (_) => dialog),
                    child: const Text("open"))))),
  ));
  await tester.tap(find.text("open"));
  await tester.pumpAndSettle();
}

void main() {
  setUp(() => S.setLocale("fr"));

  // ---- état 1 : proposition au démarrage ---------------------------------

  testWidgets("§6 état 1 : mode proposition — titre, corps, trois choix",
      (tester) async {
    await pumpWithDialog(
        tester,
        UpdateDialog(
            info: _info,
            onDownload: () {},
            onLater: () {}));
    expect(find.text(S.updateAvailableTitle("0.7.0")), findsOneWidget);
    expect(find.text(S.updateDownloadBg), findsOneWidget);
    expect(find.text(S.later), findsOneWidget);
    expect(find.text(S.seeNotes), findsOneWidget);
    expect(find.text(S.download), findsOneWidget);
    expect(find.text("corrections"), findsNothing,
        reason: "notes repliées derrière « Voir les notes »");
  });

  testWidgets("§6 état 1 : « Voir les notes » déplie les notes",
      (tester) async {
    await pumpWithDialog(
        tester, UpdateDialog(info: _info, onDownload: () {}));
    await tester.tap(find.text(S.seeNotes));
    await tester.pumpAndSettle();
    expect(find.text("corrections"), findsOneWidget);
  });

  testWidgets("§7.1 : « Télécharger » → onDownload + dialog fermé "
      "(le téléchargement continue en arrière-plan)", (tester) async {
    var downloaded = false;
    await pumpWithDialog(
        tester,
        UpdateDialog(
            info: _info,
            onDownload: () => downloaded = true));
    await tester.tap(find.text(S.download));
    await tester.pumpAndSettle();
    expect(downloaded, isTrue);
    expect(find.text(S.download), findsNothing);
  });

  testWidgets("§6.3 : « Plus tard » → onLater + dialog fermé", (tester) async {
    var laterCalled = false;
    await pumpWithDialog(
        tester,
        UpdateDialog(
            info: _info,
            onDownload: () {},
            onLater: () => laterCalled = true));
    await tester.tap(find.text(S.later));
    await tester.pumpAndSettle();
    expect(laterCalled, isTrue);
    expect(find.text(S.updateAvailableTitle("0.7.0")), findsNothing);
  });

  // ---- état 2 : panneau de progression ------------------------------------

  testWidgets("§7.2 état 2 : progression, Annuler, fermeture sans stop",
      (tester) async {
    var cancelled = false;
    var closed = false;
    await tester.pumpWidget(MaterialApp(
        home: Scaffold(
            body: UpdateDownloadPanel(
                receivedBytes: 24 * 1024 * 1024,
                totalBytes: 38 * 1024 * 1024,
                onCancel: () => cancelled = true,
                onClose: () => closed = true))));
    expect(find.text(S.downloading), findsOneWidget);
    expect(
        find.text(S.downloadProgress(24 * 1024 * 1024, 38 * 1024 * 1024)),
        findsOneWidget);
    await tester.tap(find.text(S.cancel));
    expect(cancelled, isTrue);
    await tester.tap(find.byKey(updatePanelCloseKey));
    expect(closed, isTrue,
        reason: "fermer le panneau ne stoppe pas le téléchargement");
  });

  // ---- état 3 : repère « Mise à jour prête » ------------------------------

  testWidgets("§8.2 état 3 : le repère est cliquable", (tester) async {
    var tapped = false;
    await tester.pumpWidget(MaterialApp(
        home:
            Scaffold(body: UpdateReadyMarker(onTap: () => tapped = true))));
    expect(find.text(S.updateReady), findsOneWidget);
    await tester.tap(find.text(S.updateReady));
    expect(tapped, isTrue);
  });

  // ---- état 4 : prêt à installer ------------------------------------------

  testWidgets("§8.4 état 4 : libellés + « Redémarrer maintenant »",
      (tester) async {
    var restarted = false;
    await pumpWithDialog(
        tester,
        UpdateReadyDialog(
            version: "0.7.0", onRestart: () => restarted = true));
    expect(find.text(S.readyTitle("0.7.0")), findsOneWidget);
    expect(find.text(S.readyBody), findsOneWidget);
    expect(find.text(S.readySaved), findsOneWidget);
    expect(find.text(S.later), findsOneWidget);
    expect(find.text(S.restartNow), findsOneWidget);
    await tester.tap(find.text(S.restartNow));
    await tester.pumpAndSettle();
    expect(restarted, isTrue);
    expect(find.text(S.restartNow), findsNothing,
        reason: "le dialog se ferme, l'installation prend la main");
  });

  // ---- état 5 : échec de téléchargement ------------------------------------

  testWidgets("§10.1 état 5 : l'app continue, Réessayer / Plus tard",
      (tester) async {
    var retried = false;
    await pumpWithDialog(
        tester,
        UpdateFailureDialog(
            currentVersion: "0.6.1", onRetry: () => retried = true));
    expect(find.text(S.downloadFailedTitle), findsOneWidget);
    expect(find.text(S.downloadFailedBody("0.6.1")), findsOneWidget,
        reason: "« Vous utilisez toujours Tapitask X, qui fonctionne "
            "normalement »");
    expect(find.text(S.downloadFailedNext), findsOneWidget);
    expect(find.text(S.later), findsOneWidget);
    await tester.tap(find.text(S.retry));
    await tester.pumpAndSettle();
    expect(retried, isTrue);
    expect(find.text(S.retry), findsNothing);
  });

  // ---- état 6 : installation ------------------------------------------------

  testWidgets("§8.3 état 6 : installation — aucune action possible",
      (tester) async {
    await pumpWithDialog(
        tester, const UpdateInstallingDialog(version: "0.7.0"));
    expect(find.text(S.installingTitle("0.7.0")), findsOneWidget);
    expect(find.text(S.installingBody), findsOneWidget);
    // Aucune action dans le dialog (le bouton « open » du harness est sous
    // la route, d'où le descendant d'AlertDialog).
    expect(
        find.descendant(
            of: find.byType(AlertDialog), matching: find.byType(TextButton)),
        findsNothing);
    expect(
        find.descendant(
            of: find.byType(AlertDialog), matching: find.byType(FilledButton)),
        findsNothing);
  });

  // ---- l10n : formatage de la progression ----------------------------------

  group("l10n formatage (§7.4)", () {
    test("taille : Mo/Ko/o en fr, MB/KB/B en en", () {
      S.setLocale("fr");
      expect(S.formatSize(24 * 1024 * 1024), "24 Mo");
      expect(S.formatSize(2048), "2 Ko");
      expect(S.formatSize(512), "512 o");
      S.setLocale("en");
      expect(S.formatSize(24 * 1024 * 1024), "24 MB");
      expect(S.formatSize(2048), "2 KB");
      expect(S.formatSize(512), "512 B");
      S.setLocale("fr");
    });

    test("progression : « p % · reçu sur total », reçu seul sans total", () {
      S.setLocale("fr");
      // floor(24/38 × 100) = 63
      expect(S.downloadProgress(24 * 1024 * 1024, 38 * 1024 * 1024),
          "63 % · 24 Mo sur 38 Mo");
      expect(S.downloadProgress(24 * 1024 * 1024, null), "24 Mo");
      S.setLocale("en");
      expect(S.downloadProgress(24 * 1024 * 1024, 38 * 1024 * 1024),
          "63 % · 24 MB of 38 MB");
      S.setLocale("fr");
    });
  });
}