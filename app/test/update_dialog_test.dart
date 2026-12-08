import "package:flutter/services.dart";
import "package:flutter_test/flutter_test.dart";
import "package:material_ui/material_ui.dart";
import "package:tapitask/data/update_service.dart";
import "package:tapitask/l10n/s.dart";
import "package:tapitask/ui/update_dialog.dart";

/// Spec §B.4 / R-B5 : le dialog « Mises à jour » affiche les deux versions,
/// le bouton, et le texte « mise à jour serveur requise » ; sans
/// disponibilité → pas de bouton, pas de texte de serveur.
void main() {
  Future<void> pumpDialog(WidgetTester tester, UpdateInfo info) async {
    await tester.pumpWidget(MaterialApp(
      localizationsDelegates: const [GlobalMaterialLocalizations.delegate],
      home: Scaffold(body: Center(child: UpdateDialog(info: info))),
    ));
  }

  testWidgets("R-B5 : dispo + serveur requis — versions, bouton, texte",
      (tester) async {
    await pumpDialog(
        tester,
        UpdateInfo(
          clientAvailable: true,
          latest: "0.4.0",
          clientCurrent: "0.3.0",
          notes: "nouvelle feature",
          windowsUrl: "https://gh.io/tapitask-v0.4.0-windows-x64.zip",
          apkUrl: "https://gh.io/tapitask-v0.4.0-android.apk",
          serverRequired: true,
          serverVersion: "0.2.0",
        ));
    expect(find.text("App 0.3.0"), findsOneWidget);
    expect(find.text("0.4.0 ${S.updateAvailable}"), findsOneWidget);
    expect(find.text("nouvelle feature"), findsOneWidget);
    expect(find.text(S.updateButton), findsOneWidget);
    expect(find.text("Serveur 0.2.0"), findsOneWidget);
    expect(find.text(S.serverUpdateRequired), findsOneWidget);
  });

  testWidgets("R-B5 : neutre (rien de dispo) — pas de bouton, pas de serveur",
      (tester) async {
    await pumpDialog(
        tester,
        const UpdateInfo(
          clientAvailable: false,
          latest: "",
          clientCurrent: "0.3.0",
          serverRequired: false,
        ));
    expect(find.text("App 0.3.0"), findsOneWidget);
    expect(find.text(S.updateButton), findsNothing);
    expect(find.textContaining(S.serverLabel), findsNothing);
    expect(find.text(S.serverUpdateRequired), findsNothing);
  });

  testWidgets("R-B5 : client à jour, serveur en retard — pas de bouton",
      (tester) async {
    await pumpDialog(
        tester,
        const UpdateInfo(
          clientAvailable: false,
          latest: "0.3.0",
          clientCurrent: "0.3.0",
          serverRequired: true,
          serverVersion: "0.2.0",
        ));
    expect(find.text(S.updateButton), findsNothing,
        reason: "bouton seulement si MAJ client disponible");
    expect(find.text("Serveur 0.2.0"), findsOneWidget,
        reason: "le serveur en retard est signalé même sans MAJ client");
    expect(find.text(S.serverUpdateRequired), findsOneWidget);
  });

  // ---- AM-3 (spec 2026-11-27 v2) : « Ouvrir la page release » en legacy ----

  /// Ordre de lecture (Range : même ligne → dx croissant, sinon dy croissant).
  bool isBefore(Offset a, Offset b) =>
      a.dy < b.dy || (a.dy == b.dy && a.dx < b.dx);

  const serverOnlyInfo = UpdateInfo(
      clientAvailable: false,
      latest: "0.7.0",
      clientCurrent: "0.6.0",
      serverRequired: true,
      serverVersion: "0.5.0");

  testWidgets("AM-3 : mode legacy serveur-seul — « Ouvrir la page release » "
      "présent sur VM, avant « Fermer »", (tester) async {
    await pumpDialog(tester, serverOnlyInfo);
    expect(find.text(S.openRelease), findsOneWidget,
        reason: "TextButton via url_launcher, TOUTES plateformes hors web "
            "(la chaîne l10n openRelease existante est réutilisée)");
    expect(find.text(S.updateButton), findsNothing,
        reason: "client à jour → pas de bouton « Mettre à jour »");
    expect(isBefore(tester.getCenter(find.text(S.openRelease)),
        tester.getCenter(find.text(S.close))), isTrue,
        reason: "ordre legacy : [Mettre à jour si clientAvailable] "
            "[Ouvrir la page release] [Fermer]");
  });

  testWidgets("AM-3 : clientAvailable non-web — ordre [Mettre à jour] "
      "[Ouvrir la page release] [Fermer]", (tester) async {
    await pumpDialog(
        tester,
        const UpdateInfo(
          clientAvailable: true,
          latest: "0.7.0",
          clientCurrent: "0.6.0",
          serverRequired: false,
        ));
    final update = tester.getCenter(find.text(S.updateButton));
    final release = tester.getCenter(find.text(S.openRelease));
    final close = tester.getCenter(find.text(S.close));
    expect(isBefore(update, release), isTrue);
    expect(isBefore(release, close), isTrue);
  });

  testWidgets("AM-3 : échec launchUrl → texte d'erreur dans le dialog",
      (tester) async {
    // Échec « schéma non géré » documenté par url_launcher : launchUrl
    // retourne false. Le channel est mocké — en testWidgets (fake async),
    // un channel non mocké ne se résout jamais (le MissingPluginException
    // réel attend la vraie boucle d'événements).
    const channel = MethodChannel("plugins.flutter.io/url_launcher");
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel, (call) async => false);
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    await pumpDialog(tester, serverOnlyInfo);
    await tester.tap(find.text(S.openRelease));
    await tester.pumpAndSettle();
    expect(find.text(S.openReleaseFailed(kReleasePageUrl)), findsOneWidget,
        reason: "message lisible, pas l'URL seule");
    expect(find.textContaining(S.updateError), findsNothing,
        reason: "aucune mise à jour n'a échoué : seule l'ouverture du "
            "navigateur a échoué");
    expect(find.text(S.openRelease), findsOneWidget,
        reason: "l'erreur s'affiche DANS le dialog, il reste ouvert");
  });

  testWidgets("AM-2 : mode PROPOSITION inchangé — pas de « Ouvrir la page "
      "release » (le bouton « Télécharger » reste l'action prioritaire)",
      (tester) async {
    await tester.pumpWidget(MaterialApp(
      localizationsDelegates: const [GlobalMaterialLocalizations.delegate],
      home: Scaffold(
          body: Center(
              child: UpdateDialog(info: serverOnlyInfo, onDownload: () {}))),
    ));
    expect(find.text(S.openRelease), findsNothing);
    expect(find.text(S.download), findsOneWidget);
  });
}
