// Spec 2026-12-06 §6-§10 — orchestration des mises à jour : proposition au
// démarrage (§6, garde §10.4 des 3 échecs consécutifs), téléchargement en
// arrière-plan (§7 : accept/later/annuler/panneau), installation au moment
// choisi (§8/§9 : attente du sync en cours §8.5, fenêtre unique §8.3).
// Le téléchargement/vérification/persistance vit dans [UpdateManager] ;
// le controller relaye ses notifications pour que l'UI n'écoute que lui.
import "dart:async";

import "package:flutter/foundation.dart";

import "../data/update_manager.dart";
import "../data/update_service.dart";

class UpdateController extends ChangeNotifier {
  UpdateController({required this.manager, bool Function()? syncIsBusy})
      : _syncIsBusy = syncIsBusy {
    manager.addListener(notifyListeners);
  }

  final UpdateManager manager;
  final bool Function()? _syncIsBusy;

  /// Proposition en cours (état 1) — null si rien à proposer / consommée.
  UpdateInfo? proposal;
  String? _proposalPlatform;
  String? _proposalUrl;
  String? _proposalSha256;

  /// Panneau de progression (état 2) visible. Le fermer ne stoppe PAS le
  /// téléchargement (§7.3) ; [accept] le rouvre.
  bool panelOpen = false;

  bool _installing = false;
  bool _failureShown = false;

  bool get hasProposal => proposal != null;

  /// §10.1 : un échec de téléchargement n'a pas encore été signalé à
  /// l'utilisateur (dialog d'état 5 à présenter une fois).
  bool get failureDialogPending =>
      manager.phase == UpdatePhase.failed && !_failureShown;

  void markFailureShown() => _failureShown = true;

  /// §8.2 : restauration du repère « Mise à jour prête » au lancement.
  Future<void> loadPersisted({String? currentVersion}) =>
      manager.loadPersisted(currentVersion: currentVersion);

  /// §6 : proposition d'une mise à jour. Aucune proposition si :
  /// - pas de paquet pour la plateforme ([packageUrl] null — §5 « null si
  ///   paquet absent ») ;
  /// - §10.4 : [info.latest] a déjà échoué 3 fois de façon CONSÉCUTIVE
  ///   (l'accès manuel via Réglages → Mises à jour reste disponible).
  Future<void> offer(UpdateInfo info,
      {required String platform, String? packageUrl, String? sha256}) async {
    if (packageUrl == null || packageUrl.isEmpty) return;
    if (await manager.failCountFor(info.latest) >= 3) return;
    proposal = info;
    _proposalPlatform = platform;
    _proposalUrl = packageUrl;
    _proposalSha256 = sha256;
    notifyListeners();
  }

  /// §7.1 « Télécharger » : lance le téléchargement en arrière-plan et
  /// ferme la proposition (l'app reste utilisable ; panneau état 2).
  void accept() {
    final info = proposal;
    final url = _proposalUrl;
    final platform = _proposalPlatform;
    final sha = _proposalSha256;
    if (info == null || url == null || platform == null) return;
    proposal = null;
    _proposalUrl = null;
    _proposalSha256 = null;
    _proposalPlatform = null;
    _failureShown = false;
    panelOpen = true;
    notifyListeners();
    unawaited(manager.start(
        url: url,
        version: info.latest,
        platform: platform,
        expectedSha256: sha));
  }

  /// §6.3 « Plus tard » : la proposition est repoussée — elle sera
  /// re-proposée au prochain lancement (rien n'est persisté).
  void later() {
    proposal = null;
    _proposalUrl = null;
    _proposalSha256 = null;
    _proposalPlatform = null;
    notifyListeners();
  }

  /// §7.3 : fermeture du panneau — le téléchargement continue.
  void closePanel() {
    panelOpen = false;
    notifyListeners();
  }

  /// §7.6 « Annuler » : stoppe le téléchargement ET supprime le partiel.
  Future<void> cancel() async {
    panelOpen = false;
    notifyListeners();
    await manager.cancel();
  }

  /// §10.2 « Réessayer » : relance le téléchargement (reprise si possible).
  Future<void> retry() async {
    _failureShown = false;
    panelOpen = true;
    notifyListeners();
    await manager.retry();
  }

  /// §8.4/§9 « Redémarrer maintenant » : attend un sync en cours (§8.5),
  /// puis installe le fichier déjà vérifié via [run] (action plateforme).
  /// §8.3 : une seule installation à la fois (fenêtre unique) ; sans mise à
  /// jour prête : no-op.
  Future<void> install({
    required Future<void> Function(String path, String version) run,
  }) async {
    if (_installing) return;
    _installing = true;
    notifyListeners();
    try {
      final path = await manager.readyFilePath();
      final version = manager.version;
      if (path == null || version == null) return;
      // §8.5 : le redémarrage attend la fin d'un sync en cours — les
      // modifications sont enregistrées avant (max ~30 s d'attente).
      final busy = _syncIsBusy;
      if (busy != null) {
        for (var i = 0; i < 150; i++) {
          if (!busy()) break;
          await Future<void>.delayed(const Duration(milliseconds: 200));
        }
      }
      await run(path, version);
    } finally {
      _installing = false;
      notifyListeners();
    }
  }
}