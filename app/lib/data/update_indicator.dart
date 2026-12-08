// État d'affichage de l'indicateur de mise à jour porté aux surfaces natives
// Windows (icône du tray, ligne de tête du flyout).
import "../l10n/s.dart";
import "update_service.dart";

/// `kind` ∈ {"client", "server", "none"}. [serverRequired] ne voyage pas
/// vers le natif : il ne sert qu'à choisir la sous-ligne localisée.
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

  bool get isVisible => kind != "none";
}

/// Une mise à jour client passe devant une mise à jour serveur ; une
/// vérification sans réponse (`latest` vide) ne montre rien.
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

/// La version affichée est toujours [UpdateIndicator.clientLatest] : pour
/// "server", c'est la version que le serveur doit atteindre (sa version
/// courante est déjà installée, l'annoncer « dispo » serait faux). Version
/// serveur inconnue → pas de sous-ligne.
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

/// Arguments de `setUpdateIndicator` sur le canal "tapitask/win32" : le natif
/// dessine les textes tels quels (la localisation reste côté Dart).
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

/// Clé de déduplication : inclut les textes, donc un changement de langue
/// renvoie l'indicateur.
String updateIndicatorKey(UpdateIndicator ind) =>
    updateIndicatorPayload(ind).values.join("\u0000");
