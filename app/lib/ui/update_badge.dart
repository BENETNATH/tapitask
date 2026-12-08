// Badge « Mise à jour requise » de l'AppBar de l'accueil : fonction pure
// (icône + lignes du tooltip), testable sans widget.
//
// La spec nomme Icons.cloud_update_outlined / Icons.cloud_update, absents de
// la police Material Icons du projet (Flutter 3.50.0, material_ui 1.11.0) :
// cloud_sync_outlined (serveur seul) et cloud_sync (serveur + client) les
// remplacent. Nuage = côté serveur, system_update_alt = client seul.
import "package:material_ui/material_ui.dart";

import "../data/update_service.dart";
import "../l10n/s.dart";

/// Badge calculé : [icon] (Material) + [lines] (tooltip, une ligne par côté
/// en retard). Null = pas de badge (neutre, échec réseau, tout à jour).
typedef UpdateBadge = ({IconData icon, List<String> lines});

/// Résultat du check de boot uniquement : [info] null (pas de check /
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