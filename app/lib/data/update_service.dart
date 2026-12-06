import "dart:convert";

import "package:flutter/foundation.dart";
import "package:http/http.dart" as http;

import "api_client.dart";
import "app_version.dart";

/// Résultat d'une vérification de mise à jour.
/// `latest` = "" quand GitHub n'a pas répondu (neutre : aucune version
/// connue, ni MAJ client ni exigence serveur).
class UpdateInfo {
  final bool clientAvailable;
  final String latest;
  final String clientCurrent;
  final String notes;
  final String? windowsUrl;
  final String? apkUrl;
  final bool serverRequired;
  final String? serverVersion;
  /// Spec 2026-12-06 §8.1 : somme de contrôle sha256 du paquet, SI le
  /// serveur en fournit une (le contrat §5 figé n'en fournit pas — chemin
  /// conditionnel). Null = pas de contrôle.
  final String? windowsSha256;
  final String? androidSha256;
  const UpdateInfo({
    required this.clientAvailable,
    required this.latest,
    required this.clientCurrent,
    this.notes = "",
    this.windowsUrl,
    this.apkUrl,
    required this.serverRequired,
    this.serverVersion,
    this.windowsSha256,
    this.androidSha256,
  });
}

const kLatestReleaseUrl =
    "https://api.github.com/repos/BENETNATH/tapitask/releases/latest";
const kReleasePageUrl =
    "https://github.com/BENETNATH/tapitask/releases/latest";

/// Semver minimale sans dépendance : préfixe `v` toléré, tuple numérique
/// (`0.3.10 > 0.3.9` — pas de comparaison lexicographique). null si non
/// parsable (ex. 'dev', 'unknown').
List<int>? parseSemver(String s) {
  s = s.trim();
  if (s.startsWith("v")) s = s.substring(1);
  final parts = s.split(".");
  if (parts.length > 3) return null;
  final out = <int>[];
  for (final p in parts) {
    final v = int.tryParse(p);
    if (v == null) return null;
    out.add(v);
  }
  return out;
}

/// true si `latest` > `current` (les deux non-parsables → false).
bool isNewer(String latest, String current) {
  final a = parseSemver(latest);
  final b = parseSemver(current);
  if (a == null || b == null) return false;
  for (var i = 0; i < 3; i++) {
    final x = i < a.length ? a[i] : 0;
    final y = i < b.length ? b[i] : 0;
    if (x != y) return x > y;
  }
  return false;
}

/// Les notes de release sont du markdown GitHub : on retire les marqueurs
/// gras/code pour que le dialog les affiche en texte brut.
String _plainNotes(String s) => s.replaceAll(RegExp(r"\*{1,2}|`"), "");

/// Spec 2026-12-06 §5.1 : les URLs de paquets du serveur sont des chemins
/// relatifs (`/releases/download/<fichier>`) — résolus contre l'adresse du
/// serveur de l'app. §7.9 : seul un résultat `https` est retenu (le
/// téléchargement refuse tout autre schéma).
String? _packageUrl(String baseUrl, Object? raw) {
  if (raw is! String || raw.trim().isEmpty) return null;
  final resolved = Uri.parse(baseUrl).resolve(raw.trim());
  return resolved.scheme == "https" ? resolved.toString() : null;
}

String? _sha256Field(Object? raw) =>
    (raw is String && raw.trim().isNotEmpty) ? raw.trim() : null;

/// Spec 2026-12-06 §6.7 : source de MAJ propre au serveur de l'app
/// (`GET /releases/latest`, contrat §5). Null si le serveur ne répond pas,
/// répond 404 ou renvoie un payload illisible — l'appelant retombe alors
/// sur GitHub. Notes = texte brut (§5.1), aucun stripping markdown.
Future<UpdateInfo?> _checkServerReleases(
    http.Client client, ApiClient api, String current, Duration timeout) async {
  try {
    final r = await client
        .get(Uri.parse("${api.baseUrl}/releases/latest"))
        .timeout(timeout);
    if (r.statusCode != 200) return null;
    final data = jsonDecode(r.body) as Map<String, dynamic>;
    final version = (data["version"] as String? ?? "").trim();
    if (version.isEmpty) return null;
    return UpdateInfo(
      clientAvailable: isNewer(version, current),
      latest: version,
      clientCurrent: current,
      notes: (data["notes"] as String? ?? "").trim(),
      windowsUrl: _packageUrl(api.baseUrl, data["windows_url"]),
      apkUrl: _packageUrl(api.baseUrl, data["android_url"]),
      windowsSha256: _sha256Field(data["windows_sha256"]),
      androidSha256: _sha256Field(data["android_sha256"]),
      // serverRequired est recalculé par l'appelant avec la version serveur.
      serverRequired: false,
    );
  } catch (_) {
    return null;
  }
}

/// Vérifie les MAJ (fond, sans UI bloquante) :
/// 1. §6.7 : `GET {baseUrl}/releases/latest` (délai max [releaseCheckTimeout],
///    §6.1) — source PRIORITAIRE ;
/// 2. `GET {baseUrl}/version` → version serveur (échec isolé, ne masque pas
///    le repli) ;
/// 3. repli (serveur muet/404 sur la source de paquets) : `GET .../releases/latest`
///    GitHub → tag_name, body (notes), assets par motif de nom
///    (`*-windows-x64.zip`, `*-android.apk`).
/// Échec réseau / 403 GitHub (rate limit) → [UpdateInfo] neutre : §6.7,
/// aucune des deux sources ne répond → aucun message.
Future<UpdateInfo> checkForUpdates({
  required http.Client client,
  required ApiClient api,
  String? clientVersion,
  // 2.5 (prod3) : timeout — sans, un réseau mort fait tourner le check
  // indéfiniment (le boot attendait).
  Duration checkTimeout = const Duration(seconds: 30),
  // Spec 2026-12-06 §6.1 : délai maximal de la requête /releases/latest.
  Duration releaseCheckTimeout = const Duration(seconds: 5),
}) async {
  final current = clientVersion ?? appVersion;

  UpdateInfo? fromServer;
  String? serverVersion;
  if (api.isConfigured) {
    fromServer =
        await _checkServerReleases(client, api, current, releaseCheckTimeout);
    try {
      final r = await client
          .get(Uri.parse("${api.baseUrl}/version"))
          .timeout(checkTimeout);
      if (r.statusCode == 200) {
        final v = (jsonDecode(r.body) as Map<String, dynamic>)["version"];
        if (v is String && v.trim().isNotEmpty) {
          serverVersion = v.trim();
        }
      }
    } catch (e) {
      debugPrint("tapitask: server version check failed: $e");
    }
  }

  // §6.7 : la source serveur a fait foi → GitHub n'est pas interrogé.
  if (fromServer != null) {
    return UpdateInfo(
      clientAvailable: fromServer.clientAvailable,
      latest: fromServer.latest,
      clientCurrent: current,
      notes: fromServer.notes,
      windowsUrl: fromServer.windowsUrl,
      apkUrl: fromServer.apkUrl,
      windowsSha256: fromServer.windowsSha256,
      androidSha256: fromServer.androidSha256,
      serverRequired:
          serverVersion != null && isNewer(fromServer.latest, serverVersion),
      serverVersion: serverVersion,
    );
  }

  UpdateInfo neutral() => UpdateInfo(
        clientAvailable: false,
        latest: "",
        clientCurrent: current,
        serverRequired: false,
        serverVersion: serverVersion,
      );

  try {
    final r = await client.get(Uri.parse(kLatestReleaseUrl)).timeout(checkTimeout);
    if (r.statusCode != 200) return neutral();
    final data = jsonDecode(r.body) as Map<String, dynamic>;
    var latest = (data["tag_name"] as String? ?? "").trim();
    if (latest.startsWith("v")) {
      latest = latest.substring(1);
    }
    String? windowsUrl;
    String? apkUrl;
    final assets = data["assets"];
    if (assets is List) {
      for (final a in assets) {
        if (a is! Map) continue;
        final name = a["name"] as String? ?? "";
        final url = a["browser_download_url"] as String? ?? "";
        // 2.5 (prod3) : seuls les assets https sont retenus — le
        // téléchargement (updaters) refuse tout autre schéma.
        if (name.endsWith("-windows-x64.zip") && url.startsWith("https://")) {
          windowsUrl = url;
        } else if (name.endsWith("-android.apk") &&
            url.startsWith("https://")) {
          apkUrl = url;
        }
      }
    }
    return UpdateInfo(
      clientAvailable: isNewer(latest, current),
      latest: latest,
      clientCurrent: current,
      notes: _plainNotes((data["body"] as String? ?? "").trim()),
      windowsUrl: windowsUrl,
      apkUrl: apkUrl,
      serverRequired:
          serverVersion != null && isNewer(latest, serverVersion),
      serverVersion: serverVersion,
    );
  } catch (_) {
    return neutral();
  }
}
