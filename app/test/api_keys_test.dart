// Spec 2026-12-02 — panneau « Clés API » : ApiClient (GET/POST/DELETE
// /api-keys sur transport fake) + ApiKeysScreen (badges, état vide,
// création, révélation + copier, révocation) + section Réglages +
// géométrie device-faithful.
import "dart:convert";

import "package:drift/native.dart";
import "package:flutter/services.dart";
import "package:flutter_test/flutter_test.dart";
import "package:http/http.dart" as http;
import "package:http/testing.dart";
import "package:flutter_secure_storage/flutter_secure_storage.dart";
import "package:material_ui/material_ui.dart";
import "package:shared_preferences/shared_preferences.dart";

import "package:tapitask/data/api_client.dart";
import "package:tapitask/data/database.dart";
import "package:tapitask/l10n/s.dart";
import "package:tapitask/state/app_state.dart";
import "package:tapitask/ui/api_keys_screen.dart";
import "package:tapitask/ui/settings_screen.dart";

const _keyFull = "chk_9f3a1c2e88b74d05a2f6c4e91d30b7aa4e58c210f6b9d07a";

const _keys = [
  {
    "id": "k1",
    "name": "agent",
    "key_prefix": "chk_9f3a",
    "read_only": false,
    "list_scope": null,
    "created_at": "2026-12-02T10:00:00Z",
  },
  {
    "id": "k2",
    "name": "sync-lire",
    "key_prefix": "chk_c81d",
    "read_only": true,
    "list_scope": "l1",
    "created_at": "2026-11-18T09:00:00Z",
  },
];

const _lists = [
  {
    "id": "l1",
    "owner_id": "o1",
    "title": "Cuisine",
    "updated_at": "2026-12-01T00:00:00Z",
    "role": "owner"
  },
  {
    "id": "l2",
    "owner_id": "o1",
    "title": "Courses",
    "updated_at": "2026-12-01T00:00:00Z",
    "role": "owner"
  },
];

/// MockClient /api-keys + /lists ; chaque appel est loggé dans [calls]
/// ("METHOD path" puis le body POST). [keys] fournit la liste courante.
http.Client mockApiKeys({
  required List<String> calls,
  required List<Map<String, dynamic>> Function() keys,
}) {
  return MockClient((request) async {
    final p = request.url.path;
    final m = request.method;
    calls.add("$m $p ${request.body}");
    if (m == "GET" && p == "/api-keys") {
      return http.Response(jsonEncode(keys()), 200);
    }
    if (m == "GET" && p == "/lists") {
      return http.Response(jsonEncode(_lists), 200);
    }
    if (m == "POST" && p == "/api-keys") {
      final body = jsonDecode(request.body) as Map<String, dynamic>;
      return http.Response(
          jsonEncode({
            "key": _keyFull,
            "id": "k3",
            "name": body["name"],
            "read_only": body["read_only"] == true,
            "note": "Store this key now, it will not be shown again"
          }),
          201);
    }
    if (m == "DELETE" && p.startsWith("/api-keys/")) {
      return http.Response("", 204);
    }
    return http.Response("not found", 404);
  });
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  // ---- ApiClient ----------------------------------------------------

  test("ApiClient : GET /api-keys 200 → décodage liste", () async {
    final api = ApiClient("https://srv", client: mockApiKeys(
        calls: <String>[], keys: () => _keys));
    final keys = await api.listApiKeys();
    expect(keys.length, 2);
    expect(keys[0]["name"], "agent");
    expect(keys[1]["read_only"], true);
    expect(keys[1]["list_scope"], "l1");
  });

  test("ApiClient : POST /api-keys 201 → payload exact, optionnels absents",
      () async {
    final calls = <String>[];
    final api = ApiClient("https://srv", client: mockApiKeys(
        calls: calls, keys: () => _keys));

    final r = await api.createApiKey("agent");
    expect(calls.length, 1);
    expect(calls.single, startsWith("POST /api-keys {"));
    expect(jsonDecode(calls.single.split(" ").last) as Map<String, dynamic>,
        {"name": "agent"},
        reason: "read_only/list_scope absents quand non choisis");
    expect(r["key"], _keyFull);
    expect(r["name"], "agent");

    final calls2 = <String>[];
    final api2 = ApiClient("https://srv", client: mockApiKeys(
        calls: calls2, keys: () => _keys));
    await api2.createApiKey("agent", readOnly: true, listScope: "l1");
    expect(jsonDecode(calls2.single.split(" ").last) as Map<String, dynamic>,
        {"name": "agent", "read_only": true, "list_scope": "l1"},
        reason: "les champs choisis sont dans le payload exact");
  });

  test("ApiClient : DELETE /api-keys/{id} 204 → révocation", () async {
    final calls = <String>[];
    final api = ApiClient("https://srv", client: mockApiKeys(
        calls: calls, keys: () => _keys));
    await api.revokeApiKey("k1");
    expect(calls.single, startsWith("DELETE /api-keys/k1"),
        reason: "l'identifiant est dans le path");
  });

  test("ApiClient : 401 → refresh échoué → onSessionExpired + ApiException",
      () async {
    // persist() pendant le refresh 401 : storage mocké (sinon persist lève,
    // le catch de _doRefresh l'avale et onSessionExpired n'est pas appelé).
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
    var expired = 0;
    final api = ApiClient("https://srv", client: MockClient((request) async {
      if (request.url.path == "/auth/refresh") {
        return http.Response(jsonEncode({"detail": "expired"}), 401);
      }
      return http.Response(jsonEncode({"detail": "nope"}), 401);
    }));
    api.accessToken = "a";
    api.refreshTokenValue = "r";
    api.onSessionExpired = () => expired++;
    await expectLater(api.listApiKeys(), throwsA(isA<ApiException>()));
    expect(expired, 1);
    expect(api.accessToken, isNull);
    expect(api.refreshTokenValue, isNull);
  });

  // ---- ApiKeysScreen : liste ----------------------------------------

  testWidgets("liste : clés rendues (nom, préfixe mono, badges, date)",
      (tester) async {
    S.setLocale("fr");
    final state = AppState(db: AppDb.forTesting(NativeDatabase.memory()));
    state.api = ApiClient("https://srv",
        client: mockApiKeys(calls: <String>[], keys: () => _keys));
    await tester.pumpWidget(
        MaterialApp(home: ApiKeysScreen(state: state)));
    await tester.pumpAndSettle();

    expect(find.text("agent"), findsOneWidget);
    expect(find.text("sync-lire"), findsOneWidget);
    expect(find.text("chk_9f3a"), findsOneWidget);
    expect(find.text(S.readOnlyBadge), findsOneWidget,
        reason: "badge lecture seule (sync-lire)");
    expect(find.text(S.scopeAll), findsOneWidget,
        reason: "badge « toutes mes listes » (agent)");
    expect(find.text(S.scopeBadge("Cuisine")), findsOneWidget,
        reason: "le scope affiche le TITRE de la liste, pas l'uuid");
    expect(find.text("l1"), findsNothing,
        reason: "l'uuid du scope n'est pas affiché");
    expect(find.text(S.createdOn(DateTime(2026, 12, 2))), findsOneWidget);
    expect(tester.takeException(), isNull);
    await state.db.close();
  });

  testWidgets("vide : GET /api-keys → [] → « Aucune clé »", (tester) async {
    S.setLocale("fr");
    final state = AppState(db: AppDb.forTesting(NativeDatabase.memory()));
    state.api = ApiClient("https://srv",
        client: mockApiKeys(calls: <String>[], keys: () => []));
    await tester.pumpWidget(
        MaterialApp(home: ApiKeysScreen(state: state)));
    await tester.pumpAndSettle();

    expect(find.text(S.noKeys), findsOneWidget);
    expect(tester.takeException(), isNull);
    await state.db.close();
  });

  // ---- Révocation -----------------------------------------------------

  testWidgets(
      "révoquer : sans confirmation rien n'est envoyé ; après confirmation "
      "DELETE + rechargement (clé absente)", (tester) async {
    S.setLocale("fr");
    final calls = <String>[];
    var store = List<Map<String, dynamic>>.from(_keys);
    final state = AppState(db: AppDb.forTesting(NativeDatabase.memory()));
    state.api = ApiClient("https://srv", client: MockClient((request) async {
      final p = request.url.path;
      calls.add("${request.method} $p");
      if (request.method == "GET" && p == "/api-keys") {
        return http.Response(jsonEncode(store), 200);
      }
      if (request.method == "DELETE" && p.startsWith("/api-keys/")) {
        store.removeWhere((k) => k["id"] == p.substring("/api-keys/".length));
        return http.Response("", 204);
      }
      return http.Response("not found", 404);
    }));
    await tester.pumpWidget(
        MaterialApp(home: ApiKeysScreen(state: state)));
    await tester.pumpAndSettle();

    final revokeFinder = find
        .descendant(of: find.byType(Card), matching: find.text(S.revoke));
    expect(revokeFinder, findsNWidgets(2), reason: "une ligne « Révoquer » par clé");

    // 1er tap → dialog → Annuler : aucun DELETE.
    await tester.tap(revokeFinder.first);
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsOneWidget);
    await tester.tap(find
        .descendant(of: find.byType(AlertDialog), matching: find.text(S.cancel)));
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsNothing);
    expect(calls.where((c) => c.startsWith("DELETE")), isEmpty,
        reason: "sans confirmation, rien n'est envoyé");

    // 2e tap → dialog → Révoquer : DELETE + rechargement.
    await tester.tap(revokeFinder.first);
    await tester.pumpAndSettle();
    await tester.tap(find
        .descendant(
            of: find.byType(AlertDialog),
            matching: find.text(S.revoke)));
    await tester.pumpAndSettle();

    expect(
        calls.where((c) => c.startsWith("DELETE /api-keys/k1")),
        hasLength(1),
        reason: "une seule DELETE après confirmation");
    expect(calls.where((c) => c.startsWith("GET /api-keys")), isNotEmpty,
        reason: "la liste est rechargée après révocation");
    expect(find.text("agent"), findsNothing,
        reason: "la clé révoquée n'est plus affichée");
    expect(tester.takeException(), isNull);
    await state.db.close();
  });

  // ---- Création -------------------------------------------------------

  testWidgets("créer : nom vide → pas de POST, dialog reste ouvert",
      (tester) async {
    S.setLocale("fr");
    final calls = <String>[];
    final state = AppState(db: AppDb.forTesting(NativeDatabase.memory()));
    state.api = ApiClient("https://srv",
        client: mockApiKeys(calls: calls, keys: () => _keys));
    await tester.pumpWidget(
        MaterialApp(home: ApiKeysScreen(state: state)));
    await tester.pumpAndSettle();

    await tester.tap(find.text(S.createApiKey));
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsOneWidget);

    await tester.tap(find
        .descendant(of: find.byType(AlertDialog), matching: find.text(S.create)));
    await tester.pumpAndSettle();

    expect(calls.where((c) => c.startsWith("POST")), isEmpty,
        reason: "nom vide → pas de POST");
    expect(find.byType(AlertDialog), findsOneWidget,
        reason: "le dialog reste ouvert");
    await state.db.close();
  });

  testWidgets(
      "créer : nom + lecture seule + scope → POST payload exact → écran clé "
      "complète + copier (clipboard mocké) + Terminé → rechargement",
      (tester) async {
    S.setLocale("fr");
    final calls = <String>[];
    final clipCalls = <MethodCall>[];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform, (call) async {
      if (call.method == "Clipboard.setData") clipCalls.add(call);
      return null;
    });
    final state = AppState(db: AppDb.forTesting(NativeDatabase.memory()));
    state.api = ApiClient("https://srv",
        client: mockApiKeys(calls: calls, keys: () => _keys));
    await tester.pumpWidget(
        MaterialApp(home: ApiKeysScreen(state: state)));
    await tester.pumpAndSettle();

    await tester.tap(find.text(S.createApiKey));
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsOneWidget);

    await tester.enterText(
        find.descendant(
            of: find.byType(AlertDialog), matching: find.byType(TextField)),
        "agent");
    await tester.tap(find
        .descendant(of: find.byType(AlertDialog), matching: find.byType(Switch)));
    await tester.pumpAndSettle();
    await tester.tap(find
        .descendant(
            of: find.byType(AlertDialog),
            matching: find.byType(DropdownButtonFormField<String>)));
    await tester.pumpAndSettle();
    await tester.tap(find.text("Cuisine"));
    await tester.pumpAndSettle();

    await tester.tap(find
        .descendant(of: find.byType(AlertDialog), matching: find.text(S.create)));
    await tester.pumpAndSettle();

    final posts =
        calls.where((c) => c.startsWith("POST /api-keys")).toList();
    expect(posts, hasLength(1));
    expect(jsonDecode(posts.single.split(" ").last) as Map<String, dynamic>,
        {"name": "agent", "read_only": true, "list_scope": "l1"},
        reason: "payload exact — lecture seule + scope cuisine");

    // 201 : plein écran d'affichage — clé complète mono + bandeau rouge.
    expect(find.text(_keyFull), findsOneWidget,
        reason: "la clé complète s'affiche une seule fois");
    expect(find.text(S.shownOnce), findsOneWidget);
    expect(find.byType(ApiKeysScreen, skipOffstage: false), findsOneWidget,
        reason: "la liste reste derrière (push modal)");

    await tester.tap(find.text(S.copy));
    await tester.pumpAndSettle();
    expect(clipCalls, hasLength(1),
        reason: "Copier appelle le presse-papier (mocké)");
    final args = clipCalls.single.arguments as Map<dynamic, dynamic>;
    expect(args["text"], _keyFull,
        reason: "le contenu copié est la clé complète");
    expect(find.text(S.keyCopied), findsOneWidget,
        reason: "SnackBar « Clé copiée »");

    // pumpAndSettle n'avance pas le timer d'automasque du SnackBar :
    // faire avancer l'horloge factice, sinon il couvre « Terminé ».
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();
    expect(find.text(S.keyCopied), findsNothing);

    await tester.tap(find.text(S.done));
    await tester.pumpAndSettle();
    expect(calls.where((c) => c.startsWith("GET /api-keys")),
        hasLength(greaterThanOrEqualTo(2)),
        reason: "retour à la liste + rechargement");
    expect(tester.takeException(), isNull);
    await state.db.close();
  });

  // ---- Réglages -------------------------------------------------------

  testWidgets("réglages : section « Clés API » pousse ApiKeysScreen",
      (tester) async {
    S.setLocale("fr");
    final state = AppState(db: AppDb.forTesting(NativeDatabase.memory()));
    state.api = ApiClient("https://srv",
        client: mockApiKeys(calls: <String>[], keys: () => _keys));
    // ListView paresseux : le pli masque la section « Clés API » → vue
    // assez haute pour que toute la page soit construite.
    tester.view.physicalSize = const Size(720, 4000);
    tester.view.devicePixelRatio = 2.0;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp(home: SettingsScreen(state: state)));
    await tester.pumpAndSettle();

    // Header + row portent le même libellé : la row est la 2e occurrence.
    await tester.tap(find.text(S.apiKeys).last);
    await tester.pumpAndSettle();
    expect(find.byType(ApiKeysScreen), findsOneWidget,
        reason: "le tap pousse l'écran dédié");
    await state.db.close();
  });

  // ---- Géométrie device-faithful --------------------------------------

  testWidgets(
      "géométrie 640×1280 @2.0 : poussé via Navigator, pas d'overflow",
      (tester) async {
    S.setLocale("fr");
    final state = AppState(db: AppDb.forTesting(NativeDatabase.memory()));
    state.api = ApiClient("https://srv", client: mockApiKeys(
        calls: <String>[],
        keys: () => [
              {
                "id": "k1",
                "name": "Agent de synchronisation très long très long",
                "key_prefix": "chk_9f3a1c2e88b7",
                "read_only": true,
                "list_scope": "l1",
                "created_at": "2026-12-02T10:00:00Z",
              },
            ]));

    tester.view.physicalSize = const Size(640, 1280);
    tester.view.devicePixelRatio = 2.0;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(MaterialApp(
      localizationsDelegates: const [GlobalMaterialLocalizations.delegate],
      home: Builder(
        builder: (context) => Scaffold(
          body: Center(
            child: ElevatedButton(
              onPressed: () => Navigator.push(
                context,
                MaterialPageRoute(
                    builder: (_) => ApiKeysScreen(state: state)),
              ),
              child: const Text("go"),
            ),
          ),
        ),
      ),
    ));
    await tester.pumpAndSettle();
    await tester.tap(find.text("go"));
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull,
        reason: "aucun RenderFlex overflow sur 320 dp de large");
    await state.db.close();
  });
}
