// Spec 2026-11-27 (MD-2 / AM-6) — badge « Mise à jour requise » de l'AppBar
// du home. Fonction PURE (icône + lignes du tooltip), testable sans widget
// (test/update_badge_test.dart).
//
// Écart documenté : la spec nomme Icons.cloud_update_outlined /
// Icons.cloud_update — ces glyphes n'existent pas dans la police Material
// Icons du projet (vérifié : SDK Flutter 3.50.0 et material_ui 1.11.0).
// Remplacements sémantiquement équivalents : cloud_sync_outlined (serveur
// seul, contour) et cloud_sync (serveur + client, plein). La sémantique
// AM-6 est conservée : nuage = côté serveur, system_update_alt = client seul.
import "package:material_ui/material_ui.dart";

import "../data/update_service.dart";
import "../l10n/s.dart";

/// Badge calculé : [icon] (Material) + [lines] (tooltip, une ligne par côté
/// en retard). Null = pas de badge (neutre, échec réseau, tout à jour).
typedef UpdateBadge = ({IconData icon, List<String> lines});

/// Résultat du check de boot UNIQUEMENT (MD-4) : [info] null (pas de check /
/// échec) ou `latest` vide (GitHub/serveur muet) → null. Les deux côtés à
/// jour → null (zéro surface). Sinon une ligne par côté en retard.
UpdateBadge? updateBadge(UpdateInfo? info) {
  if (info == null || info.latest.isEmpty) return null;
  final server = info.serverRequired;
  final client = info.clientAvailable;
  if (!server && !client) return null;
  final serverLine =
      server ? S.badgeServerUpdate(info.serverVersion ?? "—", info.latest) : null;
  final clientLine =
      client ? S.badgeClientUpdate(info.clientCurrent, info.latest) : null;
  return (
    icon: server && client
        ? Icons.cloud_sync
        : server
            ? Icons.cloud_sync_outlined
            : Icons.system_update_alt,
    lines: [
      if (serverLine != null) serverLine,
      if (clientLine != null) clientLine,
    ],
  );
}