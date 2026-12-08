// Spec 2026-12-07-change-password + W2 (audit 2026-12-08) : ligne
// « Changer le mot de passe » de la section Compte + dialogue (actuel /
// code 2FA si activé / nouveau / confirmation). Contrat durci : payload
// exact, réponse SANS jeton → re-login (chemin normal W2-5), défense
// « serveur plus ancien » conservée (tokens persistés + snackbar),
// erreurs 401/400 avec strings dédiées (401 → « mot de passe ou code 2FA
// incorrect » si la 2FA est activée), mismatch local.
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
      // Re-login W2-5 / défense MD-6 : retour /login (écran factice).
      routes: {"/login": (_) => const Scaffold(body: Text("LOGIN"))},
      home: SettingsScreen(state: state)));
  await tester.pumpAndSettle();
  // la section Compte est en bas de la liste (construction paresseuse)
  await tester.scrollUntilVisible(find.text("a@b.fr"), 300);
}

/// Ouvre le dialogue via la ligne « Changer le mot de passe » et vérifie
/// le nombre de champs ([fields] = 3 sans 2FA, 4 avec).
Future<void> _openDialog(WidgetTester tester, {int fields = 3}) async {
  await tester.scrollUntilVisible(find.text(S.changePassword), 300);
  await tester.tap(find.text(S.changePassword));
  await tester.pumpAndSettle();
  expect(find.byType(TextField), findsNWidgets(fields));
}

Future<void> _fill(WidgetTester tester,
    {required String current,
    required String newPass,
    String? confirm,
    String? totpCode}) async {
  // Ordre des champs : actuel, [code 2FA], nouveau, confirmation.
  final texts = <String>[current];
  if (totpCode != null) texts.add(totpCode);
  texts.addAll([newPass, confirm ?? newPass]);
  for (var i = 0; i < texts.length; i++) {
    await tester.enterText(find.byType(TextField).at(i), texts[i]);
  }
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
      "succès (serveur durci W2) : payload exact, réponse sans jeton → "
      "tokens nuls + re-login", (tester) async {
    S.setLocale("fr");
    final calls = <String>[];
    var expired = 0;
    final state = await _state(
        _handler(calls, (body) => http.Response(jsonEncode({"status": "ok"}), 200)));
    state.api.onSessionExpired = () => expired++;
    await _pumpSettings(tester, state);
    await _openDialog(tester);
    await _fill(tester,
        current: "AncienPassw0rd!x", newPass: "NouveauPassw0rd!x");

    final cp = calls.where((c) => c.startsWith("POST /auth/change-password"));
    expect(cp, hasLength(1));
    expect(
        jsonDecode(cp.single.split(" ").skip(2).join(" "))
            as Map<String, dynamic>,
        {
          "current_password": "AncienPassw0rd!x",
          "new_password": "NouveauPassw0rd!x",
        },
        reason: "pas de totp_code quand le champ 2FA est absent");
    // W2-5 : 200 sans jeton = chemin normal → session expirée + /login.
    expect(expired, 1, reason: "onSessionExpired déclenché une fois");
    expect(state.api.accessToken, isNull);
    expect(state.api.refreshTokenValue, isNull);
    // dialogue fermé + retour login (même motif que _logout)
    expect(find.byType(AlertDialog), findsNothing);
    expect(find.text("LOGIN"), findsOneWidget);
    expect(tester.takeException(), isNull);
    await state.db.close();
  });

  testWidgets(
      "serveur plus ancien : 200 avec tokens → tokens persistés + snackbar "
      "(défense MD-6 conservée)", (tester) async {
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

  testWidgets("2FA activée : 4e champ, totp_code au payload, re-login",
      (tester) async {
    S.setLocale("fr");
    final calls = <String>[];
    final state = await _state(
        _handler(calls, (body) => http.Response(jsonEncode({"status": "ok"}), 200)));
    state.totp = true;
    await _pumpSettings(tester, state);
    await _openDialog(tester, fields: 4);
    await _fill(tester,
        current: "AncienPassw0rd!x",
        newPass: "NouveauPassw0rd!x",
        totpCode: "123456");

    final cp = calls.where((c) => c.startsWith("POST /auth/change-password"));
    expect(cp, hasLength(1));
    expect(
        jsonDecode(cp.single.split(" ").skip(2).join(" "))
            as Map<String, dynamic>,
        {
          "current_password": "AncienPassw0rd!x",
          "totp_code": "123456",
          "new_password": "NouveauPassw0rd!x",
        });
    expect(state.api.accessToken, isNull);
    expect(find.text("LOGIN"), findsOneWidget);
    await state.db.close();
  });

  testWidgets("2FA activée + 401 → « mot de passe ou code 2FA incorrect »",
      (tester) async {
    S.setLocale("fr");
    final calls = <String>[];
    final state = await _state(_handler(calls,
        (body) => http.Response(
            jsonEncode({"detail": "Code 2FA requis ou invalide"}), 401)));
    state.totp = true;
    await _pumpSettings(tester, state);
    await _openDialog(tester, fields: 4);
    await _fill(tester,
        current: "AncienPassw0rd!x", newPass: "NouveauPassw0rd!x", totpCode: "000000");

    expect(find.text(S.passwordOrTotpInvalid), findsOneWidget);
    expect(find.text(S.currentPasswordWrong), findsNothing);
    expect(find.byType(AlertDialog), findsOneWidget);
    await state.db.close();
  });
}