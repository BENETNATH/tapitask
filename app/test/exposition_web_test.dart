// Spec 2026-12-07 « exposition web » : §1 gate d'authentification au boot,
// §2 URL serveur pré-remplie sur web, §3 le detail 403 du serveur ressort
// tel quel via le client HTTP de l'app (affiché par l'écran de login).
import "dart:convert";

import "package:drift/native.dart";
import "package:flutter/services.dart";
import "package:flutter_secure_storage/flutter_secure_storage.dart";
import "package:flutter_test/flutter_test.dart";
import "package:http/http.dart" as http;
import "package:http/testing.dart";
import "package:material_ui/material_ui.dart";
import "package:shared_preferences/shared_preferences.dart";
import "package:tapitask/data/api_client.dart";
import "package:tapitask/data/database.dart";
import "package:tapitask/data/sync_service.dart";
import "package:tapitask/l10n/s.dart";
import "package:tapitask/main.dart" show AuthGate;
import "package:tapitask/state/app_state.dart";
import "package:tapitask/ui/home_screen.dart";
import "package:tapitask/ui/login_screen.dart";

/// Sync neutre : le flux testé est la navigation, pas le contenu du sync.
class _NoopSync extends SyncService {
  _NoopSync(AppState state) : super(api: state.api, db: state.db);

  @override
  Future<void> init() async {}

  @override
  Future<void> fullSync() async {}

  @override
  Future<void> listenRealtime() async {}

  @override
  Future<void> stopRealtime() async {}
}

/// Même forme que l'app : gate en "/", HomeScreen aussi joignable par nom.
Future<AppState> _pumpGatedApp(WidgetTester tester) async {
  S.setLocale("fr");
  // refreshAfterLogin → _refreshWidget appelle le canal home_widget.
  TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
      .setMockMethodCallHandler(
          const MethodChannel("home_widget"), (call) async => true);
  SharedPreferences.setMockInitialValues({});
  FlutterSecureStorage.setMockInitialValues({});
  final state = AppState(db: AppDb.forTesting(NativeDatabase.memory()));
  state.api = ApiClient("https://srv.example.com",
      client: MockClient((req) async {
    if (req.method == "POST" && req.url.path == "/auth/login") {
      return http.Response(
          jsonEncode({"access_token": "a", "refresh_token": "r"}), 200);
    }
    if (req.url.path == "/auth/me") {
      return http.Response(jsonEncode({"email": "u@example.com"}), 200);
    }
    return http.Response("{}", 200);
  }));
  state.sync = _NoopSync(state);
  await tester.pumpWidget(MaterialApp(
    home: AuthGate(state: state),
    routes: {
      "/home": (_) => HomeScreen(state: state),
      "/other": (_) => const Scaffold(body: Text("OTHER")),
    },
  ));
  await tester.pumpAndSettle();
  return state;
}

Future<void> _expireSession(WidgetTester tester, AppState state) async {
  // Ce que fait ApiClient sur un refresh 401.
  state.api.accessToken = null;
  state.api.refreshTokenValue = null;
  state.handleSessionExpired();
  await tester.pumpAndSettle();
}

void main() {
  // ---- §1 : gate d'authentification au boot ------------------------------

  testWidgets("gate : token absent → LoginScreen (pas de HomeScreen anonyme)",
      (tester) async {
    S.setLocale("fr");
    SharedPreferences.setMockInitialValues({});
    final state = AppState(db: AppDb.forTesting(NativeDatabase.memory()));
    state.api = ApiClient("https://srv.example.com");
    await tester.pumpWidget(MaterialApp(home: AuthGate(state: state)));
    await tester.pumpAndSettle();
    expect(find.byType(LoginScreen), findsOneWidget);
    expect(find.byType(HomeScreen), findsNothing);
    await state.db.close();
  });

  testWidgets("gate : token présent (session restaurée) → HomeScreen",
      (tester) async {
    S.setLocale("fr");
    SharedPreferences.setMockInitialValues({});
    final state = AppState(db: AppDb.forTesting(NativeDatabase.memory()));
    state.api = ApiClient("https://srv.example.com")..accessToken = "tok";
    await tester.pumpWidget(MaterialApp(home: AuthGate(state: state)));
    await tester.pumpAndSettle();
    expect(find.byType(HomeScreen), findsOneWidget);
    expect(find.byType(LoginScreen), findsNothing);
    await state.db.close();
  });

  testWidgets(
      "gate : restauration ratée (GET /auth/me 401 + refresh 401 mockés) "
      "→ bascule sur LoginScreen", (tester) async {
    S.setLocale("fr");
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
    final state = AppState(db: AppDb.forTesting(NativeDatabase.memory()));
    final paths = <String>[];
    state.api = ApiClient("https://srv.example.com",
        client: MockClient((request) async {
      paths.add(request.url.path);
      return http.Response(jsonEncode({"detail": "invalid"}), 401);
    }));
    state.api.accessToken = "tok";
    state.api.refreshTokenValue = "ref";
    // init() cable onSessionExpired sur handleSessionExpired — on rejoue ce
    // câblage (le gate vit de la notification, pas du mécanisme réseau).
    state.api.onSessionExpired = state.handleSessionExpired;
    // reloadProfile touche sync.pollSeconds — sans init(), le late final
    // sync n'existe pas (même motif que le test 1.4b d'audit_prod3).
    state.sync = SyncService(api: state.api, db: state.db);

    await tester.pumpWidget(MaterialApp(home: AuthGate(state: state)));
    await tester.pumpAndSettle();
    expect(find.byType(HomeScreen), findsOneWidget,
        reason: "token persisté au boot → home d'abord, la restauration "
            "réactive bascule vers login si le refresh échoue");

    // La restauration tentée : GET /auth/me → 401 → refresh → 401 →
    // tokens nuls + onSessionExpired → le gate bascule.
    await expectLater(state.reloadProfile(required: true),
        throwsA(isA<ApiException>()));
    await tester.pumpAndSettle();
    expect(paths, ["/auth/me", "/auth/refresh"]);
    expect(state.api.accessToken, isNull);
    expect(find.byType(LoginScreen), findsOneWidget);
    expect(find.byType(HomeScreen), findsNothing);
    await state.db.close();
  });

  testWidgets(
      "gate : restauration réussie (GET /auth/me 200 mocké) → reste sur "
      "HomeScreen", (tester) async {
    S.setLocale("fr");
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
    final state = AppState(db: AppDb.forTesting(NativeDatabase.memory()));
    state.api = ApiClient("https://srv.example.com",
        client: MockClient((request) async {
      if (request.url.path == "/auth/me") {
        return http.Response(
            jsonEncode({"email": "u@example.com", "is_admin": false}), 200);
      }
      return http.Response("{}", 404);
    }));
    state.api.accessToken = "tok";
    state.api.onSessionExpired = state.handleSessionExpired;
    state.sync = SyncService(api: state.api, db: state.db);

    await tester.pumpWidget(MaterialApp(home: AuthGate(state: state)));
    await tester.pumpAndSettle();
    await state.reloadProfile(required: true); // ne lève pas
    await tester.pumpAndSettle();
    expect(state.email, "u@example.com");
    expect(find.byType(HomeScreen), findsOneWidget);
    expect(find.byType(LoginScreen), findsNothing);
    await state.db.close();
  });

  testWidgets("gate : connexion puis expiration de session → LoginScreen",
      (tester) async {
    final state = await _pumpGatedApp(tester);
    await tester.enterText(find.byType(TextFormField).at(1), "u@example.com");
    await tester.enterText(find.byType(TextFormField).at(2), "LongPassw0rd!x");
    await tester.tap(find.text(S.login));
    await tester.pumpAndSettle();
    expect(find.byType(HomeScreen), findsOneWidget);

    await _expireSession(tester, state);
    expect(find.byType(LoginScreen), findsOneWidget,
        reason: "la connexion ne doit pas sortir le gate de la pile");
    expect(find.byType(HomeScreen), findsNothing);
    await state.db.close();
  });

  testWidgets("gate : expiration sous un écran empilé → LoginScreen visible",
      (tester) async {
    final state = await _pumpGatedApp(tester);
    state.api.accessToken = "tok";
    state.notifyListeners();
    await tester.pumpAndSettle();
    tester.state<NavigatorState>(find.byType(Navigator)).pushNamed("/other");
    await tester.pumpAndSettle();
    expect(find.text("OTHER"), findsOneWidget);

    await _expireSession(tester, state);
    expect(find.text("OTHER"), findsNothing);
    expect(find.byType(LoginScreen), findsOneWidget);
    await state.db.close();
  });

  // ---- §2 : URL serveur pré-remplie sur web ------------------------------

  test("URL par défaut : précédence define > origine (web) > vide (mobile)",
      () {
    expect(
        resolveDefaultServerUrl(
            define: "https://define.example",
            isWeb: true,
            origin: "https://origin.example"),
        "https://define.example",
        reason: "--dart-define=SERVER_URL l'emporte");
    expect(
        resolveDefaultServerUrl(
            define: "", isWeb: true, origin: "https://origin.example"),
        "https://origin.example",
        reason: "web sans define → origine de la page");
    expect(resolveDefaultServerUrl(define: "", isWeb: false, origin: ""), "",
        reason: "mobile sans define → champ vide (inchangé)");
    expect(
        resolveDefaultServerUrl(
            define: "https://define.example", isWeb: false, origin: ""),
        "https://define.example");
  });

  test("URL persistée conservée : load() ne la remplace jamais par le défaut",
      () async {
    SharedPreferences.setMockInitialValues(
        {"server_url": "https://saved.example.com"});
    FlutterSecureStorage.setMockInitialValues({});
    final client = await ApiClient.load();
    expect(client.baseUrl, "https://saved.example.com",
        reason: "« on n'affiche jamais une URL différente de la réalité »");
  });

  testWidgets("web : champ « URL du serveur » pré-rempli (origine mockée)",
      (tester) async {
    S.setLocale("fr");
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
    final state = AppState(db: AppDb.forTesting(NativeDatabase.memory()));
    // Ce qu'ApiClient.load renvoie sur web sans URL persistée : le défaut
    // résolu = origine de la page (kIsWeb non simulable en test VM — la
    // précédence est couverte par le test unitaire ci-dessus).
    state.api = ApiClient(resolveDefaultServerUrl(
        define: "", isWeb: true, origin: "https://tasks.example.fr"));
    await tester.pumpWidget(MaterialApp(home: LoginScreen(state: state)));
    await tester.pumpAndSettle();
    final controller =
        tester.widget<TextFormField>(find.byType(TextFormField).first).controller!;
    expect(controller.text, "https://tasks.example.fr",
        reason: "valeur visible et éditable, pas masquée");
    await state.db.close();
  });

  // ---- §3 : le 403 « inscription désactivée » ressort du client ----------

  test("register 403 : le detail serveur traverse tel quel dans ApiException",
      () async {
    const detail = "L'inscription est désactivée sur cette instance.";
    final api = ApiClient("https://srv.example.com",
        client: MockClient((request) async =>
            http.Response(jsonEncode({"detail": detail}), 403)));
    await expectLater(
        api.register("a@b.fr", "Passw0rd!x"),
        throwsA(isA<ApiException>()
            .having((e) => e.status, "status", 403)
            .having((e) => e.message, "message", detail)));
    api.close();
  });
}