// Spec 2026-12-08 (indicateur de mise à jour tray/flyout) — état d'affichage
// porté aux surfaces NATIVES Windows : manifest {kind, clientLatest,
// serverLatest} + ligne localisée. Fonctions pures, testées dans
// test/update_indicator_test.dart.
import "../l10n/s.dart";
import "update_service.dart";

/// Manifest d'état : `kind` ∈ {"client", "server", "none"} ; versions
/// connues. `serverRequired` ne voyage pas dans le manifest — il ne sert
/// qu'à la sous-ligne localisée (état serveur exact).
class UpdateIndicator {
  final String kind;
  final String clientLatest;
  final String serverLatest;
  final bool serverRequired;
  const UpdateIndicator({
    required this.kind,
    this.clientLatest = "",
    this.serverLatest = "",
    this.serverRequired = false,
  });

  static const none = UpdateIndicator(kind: "none");

  /// "none" masque la ligne du flyout et l'asset badge du tray.
  bool get isVisible => kind != "none";
}

/// Mapping (maquette 2026-12-08) : une MAJ client passe DEVANT la MAJ
/// serveur ; "none" (neutre, échec réseau, tout à jour) masque tout.
UpdateIndicator updateIndicatorFor(UpdateInfo? info) {
  if (info == null || info.latest.isEmpty) return UpdateIndicator.none;
  if (!info.clientAvailable && !info.serverRequired) {
    return UpdateIndicator.none;
  }
  return UpdateIndicator(
    kind: info.clientAvailable ? "client" : "server",
    clientLatest: info.latest,
    serverLatest: info.serverVersion ?? "",
    serverRequired: info.serverRequired,
  );
}

/// Ligne du flyout : titre + version affichée + sous-ligne (localisés).
/// La version affichée est toujours [UpdateIndicator.clientLatest] — pour
/// "server" c'est la version cible que le serveur doit atteindre (la
/// version serveur courante est déjà installée : l'afficher « dispo » serait
/// faux). Serveur muet → pas de sous-ligne (rien d'exact à dire).
({String title, String version, String sub}) updateIndicatorMessages(
    UpdateIndicator ind) {
  if (!ind.isVisible) return (title: "", version: "", sub: "");
  final title =
      ind.kind == "client" ? S.flyoutUpdateClient : S.flyoutUpdateServer;
  String sub;
  if (ind.kind == "server") {
    sub = S.flyoutUpdateServerAdmin;
  } else if (ind.serverLatest.isEmpty) {
    sub = "";
  } else {
    sub = ind.serverRequired
        ? S.flyoutUpdateServerBehind(ind.serverLatest)
        : S.flyoutUpdateServerCompatible(ind.serverLatest);
  }
  return (title: title, version: ind.clientLatest, sub: sub);
}

/// Manifest envoyé au natif sur le channel "tapitask/win32"
/// (`setUpdateIndicator`) : les trois champs du manifest + la ligne
/// localisée que le natif dessine telle quelle.
Map<String, Object?> updateIndicatorPayload(UpdateIndicator ind) {
  final m = updateIndicatorMessages(ind);
  return {
    "kind": ind.kind,
    "clientLatest": ind.clientLatest,
    "serverLatest": ind.serverLatest,
    "title": m.title,
    "version": m.version,
    "sub": m.sub,
  };
}

/// Clé de dédup : la notif n'est renvoyée qu'au changement réel d'état
/// (kind, versions, langue).
String updateIndicatorKey(UpdateIndicator ind) =>
    updateIndicatorPayload(ind).values.join("\u0000");