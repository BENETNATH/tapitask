// Spec 2026-12-06 §6.7 — choix de la source de mise à jour : le serveur de
// l'application (`GET {baseUrl}/releases/latest`, contrat §5) passe en
// PRIORITÉ ; GitHub devient le repli (serveur muet ou 404). Aucune des deux
// sources ne répond → aucune proposition (info neutre).
import "dart:convert";

import "package:flutter_test/flutter_test.dart";
import "package:http/http.dart" as http;
import "package:http/testing.dart";
import "package:tapitask/data/api_client.dart";
import "package:tapitask/data/update_service.dart";

/// Client http factice : routes explicites, 404 partout ailleurs (aucun
/// réseau dans les tests).
class FakeClient implements http.Client {
  final Map<String, (int, String)> routes;
  FakeClient(this.routes);

  @override
  Future<http.Response> get(Uri url, {Map<String, String>? headers}) async {
    final r = routes[url.toString()];
    if (r == null) return http.Response("not found", 404);
    return http.Response(r.$2, r.$1,
        headers: {"content-type": "application/json"});
  }

  @override
  void close() {}

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnimplementedError("non utilisé : ${invocation.memberName}");
}

const _gh = "https://api.github.com/repos/BENETNATH/tapitask/releases/latest";

String _githubPayload(String tag) => jsonEncode({
      "tag_name": tag,
      "body": "notes github $tag",
      "assets": [
        {
          "name": "tapitask-$tag-windows-x64.zip",
          "browser_download_url": "https://gh.io/tapitask-$tag-windows-x64.zip",
        },
        {
          "name": "tapitask-$tag-android.apk",
          "browser_download_url": "https://gh.io/tapitask-$tag-android.apk",
        },
      ],
    });

String _serverPayload({
  String version = "0.7.0",
  String notes = "notes serveur",
  String? windowsUrl = "/releases/download/tapitask-0.7.0-windows-x64.zip",
  String? androidUrl = "/releases/download/tapitask-0.7.0-android.apk",
  String? windowsSha256,
  String? androidSha256,
}) =>
    jsonEncode({
      "version": version,
      "notes": notes,
      "windows_url": windowsUrl,
      "android_url": androidUrl,
      if (windowsSha256 != null) "windows_sha256": windowsSha256,
      if (androidSha256 != null) "android_sha256": androidSha256,
    });

const _srv = "https://srv.example.com";

FakeClient _client({
  String base = _srv,
  int releasesStatus = 200,
  String releasesBody = "{}",
  int versionStatus = 200,
  String serverVersion = "0.7.0",
  int githubStatus = 200,
  String githubBody = "ok",
}) =>
    FakeClient({
      "$base/releases/latest": (releasesStatus, releasesBody),
      "$base/version": (versionStatus, jsonEncode({"version": serverVersion})),
      _gh: (githubStatus, githubBody),
    });

void main() {
  test("§6.7 : le serveur passe devant GitHub (source prioritaire)", () async {
    final c = _client(
        releasesBody: _serverPayload(version: "0.7.0"),
        githubBody: _githubPayload("v9.9.9"));
    final info =
        await checkForUpdates(client: c, api: ApiClient(_srv), clientVersion: "0.6.9");
    expect(info.clientAvailable, isTrue);
    expect(info.latest, "0.7.0",
        reason: "version du serveur, pas le 9.9.9 de GitHub");
    expect(info.notes, "notes serveur",
        reason: "notes texte brut du serveur, sans stripping markdown");
    expect(
        info.windowsUrl,
        "https://srv.example.com/releases/download/tapitask-0.7.0-windows-x64.zip",
        reason: "URL relative résolue contre l'adresse du serveur");
    expect(
        info.apkUrl,
        "https://srv.example.com/releases/download/tapitask-0.7.0-android.apk");
  });

  test("§6.2 : 0.6.10 > 0.6.9 via la source serveur (tuple, pas lexicographique)",
      () async {
    final c = _client(releasesBody: _serverPayload(version: "0.6.10"));
    final info =
        await checkForUpdates(client: c, api: ApiClient(_srv), clientVersion: "0.6.9");
    expect(info.clientAvailable, isTrue);
    expect(info.latest, "0.6.10");
  });

  test("§6.8 : serveur plus ancien que l'app → aucune proposition", () async {
    final c = _client(
        releasesBody: _serverPayload(version: "0.6.9"),
        githubBody: _githubPayload("v9.9.9"));
    final info =
        await checkForUpdates(client: c, api: ApiClient(_srv), clientVersion: "0.6.9");
    expect(info.clientAvailable, isFalse,
        reason: "la source serveur (prioritaire) fait foi : 0.6.9 n'est pas plus récent");
    expect(info.latest, "0.6.9");
  });

  test("§6.7 : serveur 404 → repli GitHub comme aujourd'hui", () async {
    final c = _client(
        releasesStatus: 404,
        releasesBody: jsonEncode({"detail": "No releases published"}),
        githubBody: _githubPayload("v0.8.0"));
    final info =
        await checkForUpdates(client: c, api: ApiClient(_srv), clientVersion: "0.6.9");
    expect(info.clientAvailable, isTrue);
    expect(info.latest, "0.8.0");
    expect(info.windowsUrl, "https://gh.io/tapitask-v0.8.0-windows-x64.zip");
  });

  test("§6.7 : serveur muet (500) → repli GitHub", () async {
    final c = _client(
        releasesStatus: 500, releasesBody: "boom",
        githubBody: _githubPayload("v0.8.0"));
    final info =
        await checkForUpdates(client: c, api: ApiClient(_srv), clientVersion: "0.6.9");
    expect(info.latest, "0.8.0");
    expect(info.clientAvailable, isTrue);
  });

  test("§6.7 : payload serveur illisible → repli GitHub", () async {
    final c = _client(releasesBody: "pas-du-json", githubBody: _githubPayload("v0.8.0"));
    final info =
        await checkForUpdates(client: c, api: ApiClient(_srv), clientVersion: "0.6.9");
    expect(info.latest, "0.8.0");
  });

  test("§6.7 : aucune des deux sources ne répond → AUCUN message (neutre)",
      () async {
    final c = _client(
        releasesStatus: 500,
        releasesBody: "boom",
        versionStatus: 500,
        githubStatus: 403,
        githubBody: jsonEncode({"message": "rate limit"}));
    final info =
        await checkForUpdates(client: c, api: ApiClient(_srv), clientVersion: "0.6.9");
    expect(info.clientAvailable, isFalse);
    expect(info.latest, isEmpty);
    expect(info.windowsUrl, isNull);
    expect(info.apkUrl, isNull);
  });

  test("§6.7 : serveur non configuré → GitHub seul (comportement actuel)",
      () async {
    final c = FakeClient({_gh: (200, _githubPayload("v0.8.0"))});
    final info =
        await checkForUpdates(client: c, api: ApiClient(""), clientVersion: "0.6.9");
    expect(info.latest, "0.8.0");
    expect(info.clientAvailable, isTrue);
  });

  test("§6.1 : délai max 5 s sur /releases/latest — muet → repli GitHub rapide",
      () async {
    final c = MockClient((request) async {
      if (request.url.path == "/releases/latest") {
        await Future<void>.delayed(const Duration(seconds: 30));
        return http.Response(_serverPayload(), 200);
      }
      if (request.url.path == "/version") {
        return http.Response(jsonEncode({"version": "0.7.0"}), 200);
      }
      return http.Response(_githubPayload("v0.8.0"), 200);
    });
    final sw = Stopwatch()..start();
    final info = await checkForUpdates(
        client: c,
        api: ApiClient(_srv),
        clientVersion: "0.6.9",
        releaseCheckTimeout: const Duration(milliseconds: 200));
    sw.stop();
    expect(sw.elapsed, lessThan(const Duration(seconds: 5)),
        reason: "le timeout 5 s coupe la requête serveur lente");
    expect(info.latest, "0.8.0", reason: "repli GitHub");
  });

  test("§7.9 : URL résolue non-https (serveur http://) → non retenue", () async {
    final c = _client(base: "http://srv.example.com", releasesBody: _serverPayload());
    final info = await checkForUpdates(
        client: c, api: ApiClient("http://srv.example.com"), clientVersion: "0.6.9");
    expect(info.clientAvailable, isTrue, reason: "la version est plus récente");
    expect(info.windowsUrl, isNull,
        reason: "téléchargement tenté uniquement en https");
    expect(info.apkUrl, isNull);
  });

  test("§8.1 : sommes de contrôle fournies par le serveur → transmises", () async {
    final c = _client(
        releasesBody: _serverPayload(
            windowsSha256: "aa" * 32, androidSha256: "bb" * 32));
    final info =
        await checkForUpdates(client: c, api: ApiClient(_srv), clientVersion: "0.6.9");
    expect(info.windowsSha256, "aa" * 32);
    expect(info.androidSha256, "bb" * 32);
  });

  test("§8.1 : sommes de contrôle absentes du contrat → null (chemin conditionnel)",
      () async {
    final c = _client(releasesBody: _serverPayload());
    final info =
        await checkForUpdates(client: c, api: ApiClient(_srv), clientVersion: "0.6.9");
    expect(info.windowsSha256, isNull);
    expect(info.androidSha256, isNull);
  });

  test("§5 : paquet absent (windows_url null) → windowsUrl null, apk conservé",
      () async {
    final c = _client(releasesBody: _serverPayload(windowsUrl: null));
    final info =
        await checkForUpdates(client: c, api: ApiClient(_srv), clientVersion: "0.6.9");
    expect(info.windowsUrl, isNull);
    expect(info.apkUrl, isNotNull);
  });
}