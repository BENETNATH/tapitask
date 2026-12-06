// Spec 2026-12-06 §7-§10 — widgets des états 2 à 6 de la maquette validée
// (specs/mockups/2026-12-06-mise-a-jour-demarrage) : panneau de progression
// (état 2), repère « Mise à jour prête » (état 3), dialog prêt à installer
// (état 4), dialog d'échec (état 5), dialog d'installation sans action
// (état 6). L'état 1 (proposition) vit dans UpdateDialog (mode proposition).
import "package:material_ui/material_ui.dart";

import "../l10n/s.dart";

/// Clé du bouton de fermeture du panneau (état 2) — Point de repère stable
/// pour les tests (fermer le panneau ne stoppe PAS le téléchargement).
const ValueKey<String> updatePanelCloseKey = ValueKey("update-panel-close");

/// État 2 : progression du téléchargement en arrière-plan.
/// « Annuler » stoppe et supprime le partiel (§7.6) ; la croix ferme le
/// panneau SANS stopper le téléchargement (§7.3).
class UpdateDownloadPanel extends StatelessWidget {
  const UpdateDownloadPanel({
    super.key,
    required this.receivedBytes,
    this.totalBytes,
    required this.onCancel,
    required this.onClose,
  });

  final int receivedBytes;
  final int? totalBytes;
  final VoidCallback onCancel;
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.teal.shade50,
      child: SafeArea(
        bottom: false,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
          child: Row(children: [
            const SizedBox(
                width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2)),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(S.downloading,
                        style: const TextStyle(fontWeight: FontWeight.w600)),
                    Text(S.downloadProgress(receivedBytes, totalBytes),
                        style: const TextStyle(fontSize: 12)),
                  ]),
            ),
            TextButton(onPressed: onCancel, child: Text(S.cancel)),
            IconButton(
                key: updatePanelCloseKey,
                onPressed: onClose,
                icon: const Icon(Icons.close, size: 18),
                tooltip: S.close),
          ]),
        ),
      ),
    );
  }
}

/// État 3 : repère discret « Mise à jour prête » — un clic propose le
/// redémarrage (état 4). Il survit au relancement de l'app (§8.2).
class UpdateReadyMarker extends StatelessWidget {
  const UpdateReadyMarker({super.key, required this.onTap});

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        margin: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
        decoration: BoxDecoration(
            color: Colors.teal.shade700,
            borderRadius: BorderRadius.circular(999)),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          const Icon(Icons.system_update_alt, size: 14, color: Colors.white),
          const SizedBox(width: 6),
          Text(S.updateReady,
              style: const TextStyle(
                  color: Colors.white,
                  fontSize: 12,
                  fontWeight: FontWeight.w600)),
        ]),
      ),
    );
  }
}

/// État 4 : « Redémarrer maintenant » déclenche [onRestart] (le dialog se
/// ferme ; l'écran d'installation prend la main). « Plus tard » reporte —
/// le repère reste tant que la mise à jour n'est pas installée (§8.2).
class UpdateReadyDialog extends StatelessWidget {
  const UpdateReadyDialog({
    super.key,
    required this.version,
    required this.onRestart,
  });

  final String version;
  final VoidCallback onRestart;

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(S.readyTitle(version)),
      content: Column(mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(S.readyBody),
        const SizedBox(height: 8),
        Text(S.readySaved),
      ]),
      actions: [
        TextButton(
            onPressed: () => Navigator.pop(context), child: Text(S.later)),
        FilledButton(
            onPressed: () {
              onRestart();
              Navigator.pop(context);
            },
            child: Text(S.restartNow)),
      ],
    );
  }
}

/// État 5 : échec de téléchargement — « la version actuelle continue de
/// fonctionner » (§10.1). « Réessayer » relance (§10.2) ; « Plus tard »
/// referme (nouvelle tentative au prochain lancement).
class UpdateFailureDialog extends StatelessWidget {
  const UpdateFailureDialog({
    super.key,
    required this.currentVersion,
    required this.onRetry,
  });

  final String currentVersion;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(S.downloadFailedTitle),
      content: Column(mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(S.downloadFailedBody(currentVersion)),
        const SizedBox(height: 8),
        Text(S.downloadFailedNext),
      ]),
      actions: [
        TextButton(
            onPressed: () => Navigator.pop(context), child: Text(S.later)),
        FilledButton(
            onPressed: () {
              onRetry();
              Navigator.pop(context);
            },
            child: Text(S.retry)),
      ],
    );
  }
}

/// État 6 : installation en cours — UNE seule fenêtre, sans action possible
/// (§8.3). Le caller la monte avec barrierDismissible: false.
class UpdateInstallingDialog extends StatelessWidget {
  const UpdateInstallingDialog({super.key, required this.version});

  final String version;

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(S.installingTitle(version)),
      content: Text(S.installingBody),
    );
  }
}