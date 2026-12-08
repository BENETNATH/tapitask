import "dart:async";

import "package:flutter/foundation.dart"
    show
        defaultTargetPlatform,
        debugPrint,
        kIsWeb,
        TargetPlatform,
        visibleForTesting;
import "package:http/http.dart" as http;
import "package:material_ui/material_ui.dart";
import "package:cupertino_ui/cupertino_ui.dart";
import "package:flutter_localizations/flutter_localizations.dart"
    hide GlobalMaterialLocalizations, GlobalCupertinoLocalizations;

import "data/android_updater.dart";
import "data/app_version.dart";
import "data/update_manager.dart";
import "data/update_service.dart";
import "data/windows_updater.dart";
import "platform/tray_controller_web.dart"
    if (dart.library.io) "platform/tray_controller.dart";
import "state/update_controller.dart";
import "ui/update_dialog.dart";
import "ui/update_flow.dart";
import "l10n/s.dart";
import "state/app_state.dart";
import "ui/calendar_screen.dart";
import "ui/home_screen.dart";
import "ui/list_screen.dart";
import "ui/login_screen.dart";
import "ui/settings_screen.dart";
import "ui/today_screen.dart";
import "ui/todo_all_screen.dart";
import "ui/task_details.dart";

final appState = AppState();
TrayController? trayController;

// Routes nommées partagées par MaterialApp (test de régression
// red_screen_regression_test.dart importe ce map). "/home" passe par le gate
// comme "/" : aucune route n'affiche HomeScreen sans session.
final appRoutes = <String, WidgetBuilder>{
  "/home": (_) => AuthGate(state: appState),
  "/list": (_) => const ListScreenRoute(),
  "/login": (_) => LoginScreen(state: appState),
  "/settings": (_) => SettingsScreen(state: appState),
  "/today": (_) => TodayScreen(state: appState),
  "/calendar": (_) => CalendarScreen(state: appState),
  "/todo": (_) => TodoAllScreen(state: appState),
};

/// Bannière persistante (audit lot T) : visible sur tous les écrans tant que
/// l'URL serveur est en http:// (connexion non chiffrée).
/// Spec 2026-12-06 §7-§8 : même emplacement pour le panneau de progression
/// (état 2) et le repère « Mise à jour prête » (état 3) — la mise à jour
/// n'interrompt jamais le travail en cours. [navigatorKey] : le contexte du
/// builder est AU-DESSUS du Navigator — les dialogues d'états 4-6 passent
/// par sa clé (même raison que _ChecklistsAppState, prod3 1.1).
Widget appShell(
    {required String serverUrl,
    required Widget child,
    GlobalKey<NavigatorState>? navigatorKey}) {
  return _AppShell(
      serverUrl: serverUrl, navigatorKey: navigatorKey, child: child);
}

class _AppShell extends StatefulWidget {
  const _AppShell(
      {required this.serverUrl, required this.child, this.navigatorKey});

  final String serverUrl;
  final Widget child;
  final GlobalKey<NavigatorState>? navigatorKey;

  @override
  State<_AppShell> createState() => _AppShellState();
}

class _AppShellState extends State<_AppShell> {
  @override
  void initState() {
    super.initState();
    appState.updates.addListener(_onUpdatesChanged);
  }

  @override
  void dispose() {
    appState.updates.removeListener(_onUpdatesChanged);
    super.dispose();
  }

  void _onUpdatesChanged() {
    final c = appState.updates;
    if (c.failureDialogPending) {
      // §10.1 : l'échec n'est présenté qu'une fois par épisode.
      c.markFailureShown();
      WidgetsBinding.instance
          .addPostFrameCallback((_) => _showFailureDialog());
    }
    setState(() {});
  }

  BuildContext? get _dialogContext => widget.navigatorKey?.currentContext;

  /// État 5 : échec de téléchargement — « la version actuelle continue de
  /// fonctionner » ; « Réessayer » relance (§10.2).
  void _showFailureDialog() {
    final ctx = _dialogContext;
    if (ctx == null || !mounted) return;
    showDialog<void>(
      context: ctx,
      barrierDismissible: false,
      builder: (_) => UpdateFailureDialog(
          currentVersion: appVersion,
          onRetry: () => unawaited(appState.updates.retry())),
    );
  }

  /// État 4 : clic sur le repère (état 3) → proposition de redémarrage.
  void _showReadyDialog() {
    final c = appState.updates;
    final ctx = _dialogContext;
    final version = c.manager.version;
    if (ctx == null || version == null) return;
    showDialog<void>(
      context: ctx,
      barrierDismissible: false,
      builder: (_) => UpdateReadyDialog(
          version: version,
          onRestart: () => unawaited(_restartAndInstall(c))),
    );
  }

  /// État 6 : UNE seule fenêtre, sans action (§8.3), pendant l'attente du
  /// sync en cours (§8.5) puis l'installation depuis le cache. Échec →
  /// l'ancienne version est conservée et le repère resservira au prochain
  /// lancement (signalement §8).
  Future<void> _restartAndInstall(UpdateController c) async {
    final version = c.manager.version ?? "";
    final ctx = _dialogContext;
    if (ctx == null) return;
    BuildContext? installingCtx;
    showDialog<void>(
      context: ctx,
      barrierDismissible: false,
      builder: (dialogCtx) {
        installingCtx = dialogCtx;
        return UpdateInstallingDialog(version: version);
      },
    );
    try {
      await c.install(run: _installFromCache);
    } catch (e) {
      debugPrint("tapitask: update install failed: $e");
    }
    final ic = installingCtx;
    if (ic != null && ic.mounted) Navigator.of(ic).pop();
  }

  Future<void> _installFromCache(String path, String version) async {
    switch (defaultTargetPlatform) {
      case TargetPlatform.windows:
        await installUpdateZip(path);
      case TargetPlatform.android:
        await installApkFromFile(path);
      default:
        break;
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = appState.updates;
    final phase = c.manager.phase;
    final chrome = <Widget>[
      if (widget.serverUrl.startsWith("http://"))
        // C2.2 : Material + SafeArea(top) — la bannière ne passe plus sous la
        // barre de statut Android.
        const Material(
            color: Colors.transparent,
            child: SafeArea(top: true, child: _InsecureServerBanner())),
      // État 2 : progression du téléchargement en arrière-plan (§7).
      if (phase == UpdatePhase.downloading && c.panelOpen)
        UpdateDownloadPanel(
            receivedBytes: c.manager.receivedBytes,
            totalBytes: c.manager.totalBytes,
            onCancel: () => unawaited(c.cancel()),
            onClose: c.closePanel),
      // État 3 : repère « Mise à jour prête » (§8.2 — survit au relancement).
      if (phase == UpdatePhase.ready)
        UpdateReadyMarker(onTap: _showReadyDialog),
    ];
    if (chrome.isEmpty) return widget.child;
    return Column(children: [...chrome, Expanded(child: widget.child)]);
  }
}

class _InsecureServerBanner extends StatelessWidget {
  const _InsecureServerBanner();

  @override
  Widget build(BuildContext context) {
    return Container(
      color: Colors.orange.shade800,
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
      child: Row(children: [
        const Icon(Icons.warning_amber_rounded, size: 18, color: Colors.white),
        const SizedBox(width: 8),
        Expanded(
          child: Text(S.insecureServer,
              style: const TextStyle(color: Colors.white),
              overflow: TextOverflow.ellipsis),
        ),
      ]),
    );
  }
}

/// Spec 2026-12-07 §1 : gate d'authentification STRICT au boot —
/// HomeScreen uniquement si une session (token restauré) existe, sinon
/// LoginScreen (pas de mode hors-ligne anonyme au premier boot). Le gate
/// écoute [AppState] : un refresh 401 (tokens nuls par ApiClient +
/// notification handleSessionExpired) le fait basculer vers login sans
/// framework de routage ajouté.
class AuthGate extends StatefulWidget {
  const AuthGate({super.key, required this.state});

  final AppState state;

  @override
  State<AuthGate> createState() => _AuthGateState();
}

class _AuthGateState extends State<AuthGate> {
  late bool _signedIn = widget.state.api.accessToken != null;

  @override
  void initState() {
    super.initState();
    widget.state.addListener(_onStateChanged);
  }

  @override
  void dispose() {
    widget.state.removeListener(_onStateChanged);
    super.dispose();
  }

  void _onStateChanged() {
    final signedIn = widget.state.api.accessToken != null;
    if (_signedIn && !signedIn) {
      // Session perdue sous un écran empilé (liste, réglages, dialogue) :
      // l'écran de connexion doit redevenir visible, pas seulement le fond.
      final gate = ModalRoute.of(context);
      if (gate != null) Navigator.of(context).popUntil((r) => r == gate);
    }
    _signedIn = signedIn;
    setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    return widget.state.api.accessToken != null
        ? HomeScreen(state: widget.state)
        : LoginScreen(state: widget.state);
  }
}

Future<void> main(List<String> args) async {
  WidgetsFlutterBinding.ensureInitialized();
  await appState.init();
  // Spec §B + A2 : vérification des MAJ au démarrage — fond ; si une MAJ
  // est trouvée, le dialog est présenté par ChecklistsApp post-frame
  // (Windows + Android, comme le reste du flux update).
  unawaited(_checkUpdatesAtBoot());
  trayController = TrayController(appState);
  await trayController!.init();
  // Window hooks used by the flyout bridge (guarantee: opening the flyout
  // never hides the main window).
  appState.isMainWindowVisible = trayController!.isMainWindowVisible;
  appState.restoreMainWindow = trayController!.restoreMainWindow;
  runApp(const ChecklistsApp());
}

/// M6 (D-4, prod4) : condition du dialog de MAJ au boot — desktop
/// uniquement (l'app web n'offre pas d'installateur). Extraite en
/// fonction testable : kIsWeb est un const, insimulable en test.
@visibleForTesting
bool shouldShowBootUpdateDialog({
  required bool clientAvailable,
  required bool isWeb,
  required TargetPlatform platform,
}) =>
    clientAvailable &&
    !isWeb &&
    (platform == TargetPlatform.windows || platform == TargetPlatform.android);

/// A2 + spec 2026-12-06 §6 : check de boot — d'abord le repère « prête »
/// persistant (§8.2 : il survit au relancement de l'app), sinon la
/// vérification de version (§6.7 : serveur d'abord, GitHub en repli). La
/// proposition (état 1) est présentée APRÈS la 1re frame (ChecklistsApp),
/// Windows + Android, jamais sur web (M6 / D-4, prod4). §10.4 : 3 échecs
/// consécutifs de la même version → pas de proposition auto (l'accès
/// manuel via Réglages → Mises à jour reste disponible).
Future<void> _checkUpdatesAtBoot() async {
  final controller = appState.updates;
  await controller.loadPersisted(currentVersion: appVersion);
  if (controller.manager.phase == UpdatePhase.ready) return;
  final client = http.Client();
  try {
    final info = await checkForUpdates(client: client, api: appState.api);
    // Badge « Mise à jour requise » (spec 2026-11-27, MD-4) : posé dès que
    // la source de versions a répondu — TOUJOURS (y compris serveur-seul,
    // y compris web) ; null en cas neutre/échec → pas de badge.
    if (info.latest.isNotEmpty) appState.setUpdateInfo(info);
    if (!shouldShowBootUpdateDialog(
        clientAvailable: info.clientAvailable,
        isWeb: kIsWeb,
        platform: defaultTargetPlatform)) {
      return;
    }
    final isAndroid = defaultTargetPlatform == TargetPlatform.android;
    await controller.offer(
      info,
      platform: isAndroid ? "android" : "windows",
      packageUrl: isAndroid ? info.apkUrl : info.windowsUrl,
      sha256: isAndroid ? info.androidSha256 : info.windowsSha256,
    );
    if (controller.hasProposal) appState.setPendingBootUpdate(info);
  } catch (_) {} finally {
    client.close();
  }
}

class ChecklistsApp extends StatefulWidget {
  const ChecklistsApp({super.key});

  @override
  State<ChecklistsApp> createState() => _ChecklistsAppState();
}

class _ChecklistsAppState extends State<ChecklistsApp>
    with WidgetsBindingObserver {
  // 1.1 (prod3) : le context de ce state est AU-DESSUS du MaterialApp →
  // showDialog(context: context) crashe (pas de Navigator). Le key du
  // Navigator de MaterialApp est la source des dialogues boot.
  final _navigatorKey = GlobalKey<NavigatorState>();

  @override
  void initState() {
    super.initState();
    appState.addListener(_onChanged);
    WidgetsBinding.instance.addObserver(this);
    _openRequestedTask();
    _maybeShowBootUpdate();
  }

  void _onChanged() {
    setState(() {});
    _openRequestedTask();
    _maybeShowBootUpdate();
    _maybeShowUpdateDialog();
  }

  /// Spec 2026-12-08 : clic sur la ligne de mise à jour du flyout natif
  /// (événement "openUpdate") — ouvre l'UpdateDialog EXISTANT en mode
  /// legacy (même surface que le tap du badge home), jamais en proposition.
  void _maybeShowUpdateDialog() {
    if (!appState.openUpdateRequested) return;
    appState.openUpdateRequested = false;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final ctx = _navigatorKey.currentContext;
      final info = appState.indicatorInfo ?? appState.updateInfo;
      if (ctx == null || info == null) return;
      showDialog<void>(
        context: ctx,
        builder: (_) => UpdateDialog(info: info),
      );
    });
  }

  void _openRequestedTask() {
    if (appState.requestedTask == null) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final task = appState.requestedTask;
      final context = _navigatorKey.currentContext;
      if (!mounted || task == null || context == null) return;
      appState.requestedTask = null;
      unawaited(showTaskDetails(context, appState, task));
    });
  }

  /// A2 : MAJ trouvée au boot → dialog post-frameCallback (jamais au milieu
  /// d'une frame). Gère les deux ordres : check terminé avant ou après la
  /// 1re frame.
  void _maybeShowBootUpdate() {
    final info = appState.pendingBootUpdate;
    if (info == null) return;
    appState.pendingBootUpdate = null;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final navContext = _navigatorKey.currentContext;
      if (navContext == null) {
        // Navigator pas encore monté (frame 0) : on re-planifie.
        WidgetsBinding.instance.addPostFrameCallback((_) =>
            _maybeShowBootUpdateWith(info));
        return;
      }
      _showBootDialog(navContext, info);
    });
  }

  void _maybeShowBootUpdateWith(UpdateInfo info) {
    appState.pendingBootUpdate = info;
    _maybeShowBootUpdate();
  }

  void _showBootDialog(BuildContext navContext, UpdateInfo info) {
    showDialog<void>(
      context: navContext,
      barrierDismissible: false,
      builder: (context) => UpdateDialog(
        info: info,
        // Spec 2026-12-06 §6 état 1 : « Télécharger » lance le
        // téléchargement en arrière-plan (l'app reste utilisable) ;
        // « Plus tard » repousse — re-proposé au prochain lancement.
        onDownload: () => appState.updates.accept(),
        onLater: () => appState.updates.later(),
      ),
    );
  }

  @override
  void dispose() {
    appState.removeListener(_onChanged);
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  /// Sync on every app resume (window focus, Android foreground) on top of
  /// the WebSocket push and the periodic poll.
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      // Item coché dans le widget : l'activity singleTask est resumée, pas
      // re-créée → init() ne rejoue pas ; applyWidgetToggles() au resume
      // (idempotent via clearToggles).
      appState.applyWidgetToggles();
      appState.sync.fullSync();
    }
  }

  ThemeMode get _themeMode {
    switch (appState.settings["theme"]) {
      case "light":
        return ThemeMode.light;
      case "dark":
        return ThemeMode.dark;
      default:
        return ThemeMode.system;
    }
  }

  @override
  Widget build(BuildContext context) {
    final lang = appState.settings["lang"] as String? ?? "fr";
    return MaterialApp(
      navigatorKey: _navigatorKey,
      title: "Tapitask",
      debugShowCheckedModeBanner: false,
      // Material widgets (date/time pickers, dialogs) follow the synced
      // per-user language, like every Tapitask string (S.*).
      locale: Locale(lang),
      supportedLocales: const [Locale("fr"), Locale("en")],
      localizationsDelegates: const [
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
      theme: ThemeData(
        colorScheme: ColorScheme.fromSeed(seedColor: Colors.teal),
        useMaterial3: true,
      ),
      darkTheme: ThemeData(
        colorScheme: ColorScheme.fromSeed(
            seedColor: Colors.teal, brightness: Brightness.dark),
        useMaterial3: true,
      ),
      themeMode: _themeMode,
      // Bannière http:// persistante au-dessus de TOUS les écrans (lot T) +
      // chrome de mise à jour (spec 2026-12-06, états 2-3).
      builder: (context, child) => appShell(
          serverUrl: appState.api.baseUrl,
          navigatorKey: _navigatorKey,
          child: child ?? const SizedBox.shrink()),
      // home: au lieu de initialRoute — le fallback "/" du moteur résout
      // toujours, quelle que soit l'initial route envoyée (launcher "/",
      // widget "tapitask://home" / "tapitask://quickadd/<id>"). Le gate
      // (spec 2026-12-07 §1) résout HomeScreen ou LoginScreen selon la
      // session restaurée.
      home: AuthGate(state: appState),
      routes: appRoutes,
    );
  }
}

class ListScreenRoute extends StatelessWidget {
  const ListScreenRoute({super.key});

  @override
  Widget build(BuildContext context) {
    final listId = ModalRoute.of(context)?.settings.arguments as String;
    return ListScreen(state: appState, listId: listId);
  }
}
