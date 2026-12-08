// Spec 2026-12-07-change-password : ligne « Changer le mot de passe » de
// la section Compte + dialogue (actuel / nouveau / confirmation) : payload
// exact, erreurs 401/400 avec strings dédiées, persistance des nouveaux
// tokens, mismatch local, callback session-expired si le serveur ne
// renvoie pas de tokens.
//
// Transport : MockClient injecté dans ApiClient (pattern api_keys_test —
// déterministe en fake-async, pas de vrai serveur ni de runAsync).
import "dart:convert";

import "package:drift/native.dart";
import "package:flutter_test/flutter_test.dart";
import "package:flutter_secure_storage/flutter_secure_storage.dart";
import "package:http/http.dart" as http;
import "package:http/testing.dart";
import "package:material_ui/material_ui.dart";
import "package:shared_preferences/shared_preferences.dart";

import "package:tapitask/data/api_client.dart";
import "package:tapitask/data/database.dart";
import "package:tapitask/data/sync_service.dart";
import "package:tapitask/l10n/s.dart";
import "package:tapitask/state/app_state.dart";
import "package:tapitask/ui/settings_screen.dart";

/// AppState minimal (init() non appelé) avec un ApiClient sur [handler].
Future<AppState> _state(MockClient handler) async {
  SharedPreferences.setMockInitialValues({});
  FlutterSecureStorage.setMockInitialValues({});
  final state = AppState(db: AppDb.forTesting(NativeDatabase.memory()));
  state.api = ApiClient("https://srv", client: handler);
  state.api.accessToken = "test-token";
  // init() n'est pas appelé : sync est un late final que reloadProfile()
  // utilise.
  state.sync = SyncService(
      api: state.api, db: state.db, onChanged: state.notifyListeners);
  state.email = "a@b.fr";
  return state;
}

Future<void> _pumpSettings(WidgetTester tester, AppState state) async {
  tester.view.physicalSize = const Size(720, 1280);
  tester.view.devicePixelRatio = 2.0;
  await tester.pumpWidget(MaterialApp(
      localizationsDelegates: const [GlobalMaterialLocalizations.delegate],
      // Branche session-expired : retour /login (écran factice).
      routes: {"/login": (_) => const Scaffold(body: Text("LOGIN"))},
      home: SettingsScreen(state: state)));
  await tester.pumpAndSettle();
  // la section Compte est en bas de la liste (construction paresseuse)
  await tester.scrollUntilVisible(find.text("a@b.fr"), 300);
}

/// Ouvre le dialogue via la ligne « Changer le mot de passe » et vérifie
/// les trois champs (actuel, nouveau, confirmation).
Future<void> _openDialog(WidgetTester tester) async {
  await tester.scrollUntilVisible(find.text(S.changePassword), 300);
  await tester.tap(find.text(S.changePassword));
  await tester.pumpAndSettle();
  expect(find.byType(TextField), findsNWidgets(3));
}

Future<void> _fill(WidgetTester tester,
    {required String current, required String newPass, String? confirm}) async {
  await tester.enterText(find.byType(TextField).at(0), current);
  await tester.enterText(find.byType(TextField).at(1), newPass);
  await tester.enterText(
      find.byType(TextField).at(2), confirm ?? newPass);
  await tester.tap(find.text(S.ok));
  await tester.pumpAndSettle();
}

/// Handler : logge chaque appel ; /auth/change-password → [reply].
MockClient _handler(List<String> calls, http.Response Function(String body) reply) {
  return MockClient((request) async {
    calls.add("${request.method} ${request.url.path} ${request.body}");
    if (request.url.path == "/auth/change-password") {
      return reply(request.body);
    }
    return http.Response("not found", 404);
  });
}

void main() {
  testWidgets(
      "succès : payload exact, nouveaux tokens persistés, snackbar de succès",
      (tester) async {
    S.setLocale("fr");
    final calls = <String>[];
    final state = await _state(_handler(calls, (body) => http.Response(
        jsonEncode({
          "access_token": "new-access",
          "refresh_token": "new-refresh",
          "token_type": "bearer",
        }),
        200)));
    await _pumpSettings(tester, state);
    await _openDialog(tester);
    await _fill(tester,
        current: "AncienPassw0rd!x", newPass: "NouveauPassw0rd!x");

    final cp = calls.where((c) => c.startsWith("POST /auth/change-password"));
    expect(cp, hasLength(1));
    expect(
        jsonDecode(cp.single.split(" ").skip(2).join(" ")) as Map<String, dynamic>,
        {
          "current_password": "AncienPassw0rd!x",
          "new_password": "NouveauPassw0rd!x",
        });
    // nouveaux tokens persistés (même chemin que login)
    expect(state.api.accessToken, "new-access");
    expect(state.api.refreshTokenValue, "new-refresh");
    // dialogue fermé + snackbar succès
    expect(find.byType(AlertDialog), findsNothing);
    expect(find.text(S.passwordChanged), findsOneWidget);
    expect(tester.takeException(), isNull);
    await state.db.close();
  });

  testWidgets("401 : mot de passe actuel faux → message dédié, dialogue ouvert",
      (tester) async {
    S.setLocale("fr");
    final calls = <String>[];
    final state = await _state(_handler(calls,
        (body) => http.Response(jsonEncode({"detail": "Invalid credentials"}), 401)));
    await _pumpSettings(tester, state);
    await _openDialog(tester);
    await _fill(tester, current: "MauvaisMdp!xxxx", newPass: "NouveauPassw0rd!x");

    expect(
        calls.where((c) => c.startsWith("POST /auth/change-password")),
        hasLength(1),
        reason: "pas de retry : refreshTokenValue est null");
    expect(find.text(S.currentPasswordWrong), findsOneWidget);
    // le dialogue reste ouvert (pas de navigation, pas de snackbar)
    expect(find.byType(AlertDialog), findsOneWidget);
    expect(find.text(S.passwordChanged), findsNothing);
    await state.db.close();
  });

  testWidgets("400 : nouveau mot de passe refusé → message dédié",
      (tester) async {
    S.setLocale("fr");
    final calls = <String>[];
    final state = await _state(_handler(calls,
        (body) => http.Response(jsonEncode({"detail": "Mot de passe trop courant"}), 400)));
    await _pumpSettings(tester, state);
    await _openDialog(tester);
    await _fill(tester, current: "AncienPassw0rd!x", newPass: "password123");

    expect(
        calls.where((c) => c.startsWith("POST /auth/change-password")),
        hasLength(1));
    expect(find.text(S.newPasswordInvalid), findsOneWidget);
    expect(find.byType(AlertDialog), findsOneWidget);
    await state.db.close();
  });

  testWidgets("confirmation divergente : aucun appel envoyé, message dédié",
      (tester) async {
    S.setLocale("fr");
    final calls = <String>[];
    final state = await _state(_handler(calls, (body) => http.Response("", 200)));
    await _pumpSettings(tester, state);
    await _openDialog(tester);
    await _fill(tester,
        current: "AncienPassw0rd!x",
        newPass: "NouveauPassw0rd!x",
        confirm: "AutrePassw0rd!x");

    expect(calls, isEmpty, reason: "le mismatch local n'envoie rien");
    expect(find.text(S.passwordMismatch), findsOneWidget);
    expect(find.byType(AlertDialog), findsOneWidget);
    await state.db.close();
  });

  testWidgets("200 sans tokens : callback session-expired + retour /login",
      (tester) async {
    S.setLocale("fr");
    final calls = <String>[];
    final state = await _state(
        _handler(calls, (body) => http.Response(jsonEncode({}), 200)));
    var expired = 0;
    state.api.onSessionExpired = () => expired++;
    await _pumpSettings(tester, state);
    await _openDialog(tester);
    await _fill(tester,
        current: "AncienPassw0rd!x", newPass: "NouveauPassw0rd!x");

    expect(expired, 1, reason: "onSessionExpired déclenché une fois");
    expect(state.api.accessToken, isNull);
    expect(state.api.refreshTokenValue, isNull);
    // retour écran login (même motif que _logout)
    expect(find.text("LOGIN"), findsOneWidget);
    await state.db.close();
  });

  testWidgets("2FA activée : champ code affiché et envoyé (totp_code)",
      (tester) async {
    S.setLocale("fr");
    final calls = <String>[];
    final state = await _state(_handler(calls, (body) => http.Response(
        jsonEncode({"access_token": "a2", "refresh_token": "r2"}), 200)));
    state.totp = true;
    await _pumpSettings(tester, state);
    await tester.scrollUntilVisible(find.text(S.changePassword), 300);
    await tester.tap(find.text(S.changePassword));
    await tester.pumpAndSettle();
    expect(find.byType(TextField), findsNWidgets(4));
    await tester.enterText(find.byType(TextField).at(0), "AncienPassw0rd!x");
    await tester.enterText(find.byType(TextField).at(1), "NouveauPassw0rd!x");
    await tester.enterText(find.byType(TextField).at(2), "NouveauPassw0rd!x");
    await tester.enterText(find.byType(TextField).at(3), " 123456 ");
    await tester.tap(find.text(S.ok));
    await tester.pumpAndSettle();

    final cp = calls.where((c) => c.startsWith("POST /auth/change-password"));
    expect(
        jsonDecode(cp.single.split(" ").skip(2).join(" ")) as Map<String, dynamic>,
        {
          "current_password": "AncienPassw0rd!x",
          "new_password": "NouveauPassw0rd!x",
          "totp_code": "123456",
        });
    await state.db.close();
  });
}
