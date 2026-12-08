import "dart:async";
import "dart:convert";
import "dart:math";

import "package:flutter/foundation.dart";
import "package:flutter/scheduler.dart";
import "package:flutter/services.dart";
import "package:drift/drift.dart";
import "package:shared_preferences/shared_preferences.dart";
import "package:uuid/uuid.dart";

import "../data/api_client.dart";
import "../l10n/s.dart";
import "../data/database.dart";
import "../data/google_tasks_api.dart";
import "../data/sync_service.dart";
import "../data/update_manager.dart";
import "../data/update_service.dart";
import "../ui/due_format.dart";
import "update_controller.dart";

import "../platform/alert_service.dart";
import "../platform/widget_service_web.dart"
    if (dart.library.io) "../platform/widget_service.dart";
import "widget_intent.dart";

class AppState extends ChangeNotifier {
  final AppDb db;
  AppState({AppDb? db}) : db = db ?? AppDb();
  /// Seam test (D-7, spec 2026-11-25) : posé par [init] (ApiClient.load),
  /// assignable pour que les widget tests injectent un client espion.
  late ApiClient api;
  late final SyncService sync;

  bool isAdmin = false;
  /// Profil serveur (GET /auth/me) : email du compte, changement en attente,
  /// 2FA activée (le dialogue de changement d'email en dépend).
  String? email;
  String? pendingEmail;
  bool totp = false;
  bool quickAddRequested = false;
  LocalItem? requestedTask;
  String? quickAddListId;
  StreamSubscription<Uri?>? _widgetClickSub;
  final MethodChannel _widgetChannel = MethodChannel("com.tapitask/tapitask/widget");

  /// A2 : MAJ trouvée par le check de boot (main.dart) — présentée par
  /// ChecklistsApp en post-frameCallback, desktop uniquement.
  UpdateInfo? pendingBootUpdate;

  /// Badge « Mise à jour requise » (spec 2026-11-27, AM-4) : résultat du
  /// check de boot — posé quand `info.latest.isNotEmpty` (GitHub/serveur a
  /// répondu, y compris serveur-seul, y compris web), null sinon (neutre /
  /// échec réseau → pas de badge). Rôle distinct de [pendingBootUpdate]
  /// (proposition boot du lot D) et de [updates] (contrôleur du flux client).
  UpdateInfo? updateInfo;

  void setUpdateInfo(UpdateInfo? info) {
    updateInfo = info;
    indicatorInfo = info;
    notifyListeners();
  }

  /// Spec 2026-12-08 : source de l'indicateur NATIF (tray + ligne de tête
  /// du flyout) — posée par le check de boot ([setUpdateInfo]) et par le
  /// check manuel des réglages, SANS toucher au badge home (réservé au
  /// check de boot).
  UpdateInfo? indicatorInfo;

  void setUpdateIndicator(UpdateInfo? info) {
    // Vérification sans réponse (réseau, serveur muet) : on ne sait rien de
    // nouveau, l'indicateur garde le dernier état connu.
    if (info != null && info.latest.isEmpty) return;
    indicatorInfo = info;
    notifyListeners();
  }

  /// Spec 2026-12-08 : clic sur la ligne de mise à jour du flyout natif —
  /// demande d'ouverture de l'UpdateDialog EXISTANT (mode legacy) dans la
  /// fenêtre principale (restaure la fenêtre si elle était cachée).
  bool openUpdateRequested = false;

  void requestOpenUpdate() {
    final restore = restoreMainWindow;
    if (restore != null) unawaited(restore());
    openUpdateRequested = true;
    notifyListeners();
  }

  /// Spec 2026-12-06 §6-§10 : orchestration des mises à jour (proposition
  /// au boot, téléchargement en arrière-plan, repère « prête »,
  /// installation). Créé à la première utilisation — les tests qui
  /// n'en usent pas ne paient rien. §8.5 : l'installation attend un sync
  /// en cours (`sync.isSyncing`).
  late final UpdateController updates = UpdateController(
      manager: UpdateManager(), syncIsBusy: () => sync.isSyncing);

  /// Seam : posé par main() (le check de boot est hors de la classe).
  void setPendingBootUpdate(UpdateInfo info) {
    pendingBootUpdate = info;
    notifyListeners();
  }

  /// Per-user feature toggles (server-side, synced between devices).
  Map<String, dynamic> settings = {
    "folders": false,
    "alerts": false,
    "templates": false,
    "visible_actions": true,
    "poll_interval": 30,
    "theme": "system",
    "lang": "fr",
    "notify_app": true,
    "notify_email": true,
    // Mots-clés d'échéance personnels pour l'ajout rapide :
    // {"j+1": "+1", "next week": "+7", "réunion": "lundi"}
    "due_keywords": <String, String>{},
    // Fonctions visibles dans le volet / widget
    "compact_due": true,
    "flyout_open_button": true,
    "start_hidden": false,
    // Volet/widget : masquer les items cochés. App : même feature, réglage
    // distinct (lot W — le réglage app ne pilote pas les surfaces compactes).
    "hide_done": true,
    "hide_done_app": false,
  };
  final List<void Function()> _undoStack = [];

  bool get featureFolders => settings["folders"] == true;
  bool get featureAlerts => settings["alerts"] == true;
  bool get featureTemplates => settings["templates"] == true;

  /// Actions d'item visibles (icônes calendrier/⋯ sur chaque ligne) vs
  /// accès par appui long uniquement.
  bool get visibleActions => settings["visible_actions"] != false;

  /// Mots-clés d'échéance personnels (ajout rapide), ex. {"j+1": "+7"}.
  Map<String, String> get dueKeywords {
    final raw = settings["due_keywords"];
    if (raw is Map) {
      return raw.map((k, v) => MapEntry(k.toString(), v.toString()));
    }
    return {};
  }

  /// Échéances affichées dans le volet / widget.
  bool get compactDueDates => settings["compact_due"] != false;

  /// [lightweight] skips everything network-related (full sync, profile,
  /// alerts, widget-launch URI): used by the Windows flyout, which must be
  /// instant and only reads/writes the local database.
  Future<void> init({bool lightweight = false}) async {
    api = await ApiClient.load();
    await _loadDefaultList();
    sync = SyncService(
        api: api, db: db, onChanged: notifyListeners, onSynced: _refreshWidget);
    // 1.4 (prod3) : session expirée (refresh 401) → état déconnecté.
    api.onSessionExpired = handleSessionExpired;
    // C1.6 : les réglages en cache sont TOUJOURS appliqués au démarrage
    // (et non seulement en mode lightweight) : theme/lang/folders/…
    // survivent à un démarrage hors-ligne.
    await _loadCachedSettings();
    if (lightweight) {
      // The flyout reads the locally cached settings (written by the main
      // window on every profile reload / settings save) — no network needed.
      notifyListeners();
      return;
    }
    // C1.6 : init ne bloque que sur la partie locale — la partie réseau
    // (fullSync, profil, realtime, alertes) tourne en tâche de fond
    // non fatale ; runApp n'attend plus un serveur muet.
    unawaited(_initNetwork());
    await applyWidgetToggles();
    // Sur web : pas de widget, rien à rejouer (defaultTargetPlatform est
    // android sur web, d'où le garde kIsWeb au-dessus du bloc widget).
    if (!kIsWeb) {
      if (defaultTargetPlatform == TargetPlatform.android) {
        // Android : action privée + MethodChannel natif (pas de plugin
        // home_widget pour le lancement — vérif d'expéditeur impossible,
        // validation stricte côté Dart).
        // La spec prévoyait receiveBroadcastStream(), retirée de MethodChannel
        // dans les Flutter récents : équivalent = handler de méthode pour le
        // push natif « widgetLaunch ».
        _widgetChannel.setMethodCallHandler(_onWidgetLaunch);
        // C1.6 : le canal d'widget est optionnel — son absence ne doit pas
        // faire crasher le démarrage (URI de lancement perdue, pas l'app).
        String? cold;
        try {
          cold = await _widgetChannel.invokeMethod<String>("getLaunchUri");
        } catch (_) {}
        await _applyWidgetUri(cold == null ? null : Uri.parse(cold));
      } else {
        try {
          final uri = await WidgetService.initiallyLaunched();
          _applyWidgetUri(uri);
        } catch (_) {}
        // Relance depuis le widget alors que l'app est DÉJÀ ouverte :
        // launchMode=singleTask route vers onNewIntent → home_widget émet ici.
        _widgetClickSub = WidgetService.clicks.listen(_applyWidgetUri);
      }
    }
    notifyListeners();
  }

  /// C1.6 : partie réseau du démarrage — fond, non fatale (erreurs
  /// loguées, jamais de crash).
  Future<void> _initNetwork() async {
    // B1 (D-1, prod4) : le profil D'ABORD (required), puis onAccountSwitch
    // (purge éventuelle du compte précédent), PUIS le sync — un échec de
    // reloadProfile avant le sync conduit à l'état déconnecté, jamais à un
    // sync avec les données du compte précédent.
    try {
      await reloadProfile(required: true);
    } catch (e) {
      debugPrint("tapitask: background init failed: $e");
      if (api.accessToken != null || api.refreshTokenValue != null) {
        api.accessToken = null;
        api.refreshTokenValue = null;
        await api.persist();
      }
      handleSessionExpired();
      return;
    }
    try {
      await onAccountSwitch();
      await sync.init();
      await _refreshWidget();
      if (featureAlerts && settings["notify_app"] != false) {
        await AlertService.ensureInitialized();
        final due = await db.dueItems();
        await AlertService.notifyDueToday(due);
      }
    } catch (e) {
      debugPrint("tapitask: background init failed: $e");
    }
  }

  /// Seam test : _applyWidgetUri est private (scopée à ce library).
  @visibleForTesting
  Future<void> applyWidgetUriForTesting(Uri? uri) => _applyWidgetUri(uri);

  /// Seam test : _initNetwork est private (scopée à ce library) — le test
  /// B1 (prod4) pilote l'ordre reloadProfile → onAccountSwitch → sync.init
  /// et l'échec de reloadProfile (état déconnecté, pas de sync).
  @visibleForTesting
  Future<void> initNetworkForTesting() => _initNetwork();

  /// Push natif « widgetLaunch » (relance depuis le widget, app déjà ouverte).
  Future<void> _onWidgetLaunch(MethodCall call) async {
    if (call.method != "widgetLaunch") return;
    final arg = call.arguments;
    await _applyWidgetUri(arg is String ? Uri.parse(arg) : null);
  }

  /// URI de lancement d'un widget : validation stricte (scheme/path/uuid)
  /// + membership via les listes visibles localement. Local-first : la
  /// navigation et l'écriture locale marchent hors session ; l'item sera
  /// synchronisé au prochain login (dirty outbox).
  Future<void> _applyWidgetUri(Uri? uri) async {
    if (uri == null || uri.scheme != "tapitask") {
      return;
    }
    if (uri.host == "task") {
      final id = uri.queryParameters["item"];
      if (id != null) await openTaskFromShortcut(id);
      return;
    }
    if (uri.path != "quickadd" && uri.host != "quickadd") {
      return;
    }
    final ids = (await db.visibleLists()).map((l) => l.id).toSet();
    final list = validateQuickAddUri(uri, ids);
    if (list == null) {
      return;
    }
    quickAddRequested = true;
    quickAddListId = list.isEmpty ? null : list;
    // Post-frame : le push natif ne doit pas muter l'arbre au milieu d'une
    // frame (spec lot F, crash 2).
    SchedulerBinding.instance
        .addPostFrameCallback((_) {
      notifyListeners();
    });
  }

  Future<void> openTaskFromShortcut(String id) async {
    final task = await db.getItem(id);
    if (task == null) return;
    final list = await db.getList(task.listId);
    if (list == null || list.deleted) return;
    requestedTask = task;
    notifyListeners();
  }

  /// (Re)load the user profile: admin flag + per-user feature settings.
  /// Called at startup and after every login.
  ///
  /// 1.4 (prod3) : [required] = l'échec est FATAL pour l'appelant —
  /// rethrow au lieu d'être avalé. Au login, un profil non chargé laisse
  /// `email` sur le compte PRÉCÉDENT → onAccountSwitch() ne purgerait pas
  /// → données du compte A poussées dans le sync du compte B.
  Future<void> reloadProfile({bool required = false}) async {
    if (api.isConfigured && api.accessToken != null) {
      try {
        final me = await api.get("/auth/me");
        isAdmin = me["is_admin"] == true;
        email = me["email"] as String?;
        pendingEmail = me["pending_email"] as String?;
        totp = me["totp"] == true;
        final remote = me["settings"];
        if (remote is Map<String, dynamic>) {
          settings = {...settings, ...remote};
        }
        S.setLocale(settings["lang"] as String?);
        await _cacheSettings();
      } catch (e) {
        if (required) rethrow;
        debugPrint("tapitask: reloadProfile failed: $e");
      }
    } else if (required) {
      throw StateError(
          "session non prête (serveur non configuré ou token absent)");
    }
    // Apply the synced parameters (polling delay).
    final poll = settings["poll_interval"];
    if (poll is int && poll != sync.pollSeconds) {
      sync.applyPollInterval(poll);
    }
    notifyListeners();
  }

  /// 1.4 (prod3) : session définitivement expirée (refresh 401, branché par
  /// [init] sur [ApiClient.onSessionExpired]) — retour à l'état déconnecté :
  /// profil effacé + WebSocket fermé.
  void handleSessionExpired() {
    email = null;
    pendingEmail = null;
    isAdmin = false;
    totp = false;
    sync.stopRealtime();
    notifyListeners();
  }

  /// Called after a successful login: refresh UI, widgets and badge.
  Future<void> refreshAfterLogin() async {
    await _refreshWidget();
    notifyListeners();
  }

  /// C2.8 : compte différent du dernier → les tables locales
  /// (LocalLists/LocalItems) sont vidées et last_sync réinitialisé AVANT le
  /// premier fullSync du nouveau compte (sinon : mélangement de données +
  /// pull incrémental qui rate l'historique).
  static const _accountEmailPref = "account_email";

  Future<void> onAccountSwitch() async {
    final emailNow = email;
    if (emailNow == null) return;
    final prefs = await SharedPreferences.getInstance();
    final previous = prefs.getString(_accountEmailPref);
    if (previous != null && previous != emailNow) {
      await db.wipeLocalData();
      await prefs.remove("last_sync");
    }
    await prefs.setString(_accountEmailPref, emailNow);
  }

  /// Items checked from the home-screen widget: apply them to the local DB
  /// so the next sync pushes them to the server. Public + also called on app
  /// resume (singleTask activity is RESUMED, not re-created): clearToggles()
  /// makes repeated calls idempotent.
  Future<void> applyWidgetToggles() async {
    try {
      final ids = await WidgetService.pendingToggles();
      if (ids.isEmpty) return;
      final now = DateTime.now().toUtc();
      final applied = <String>[];
      for (final id in ids) {
        try {
          final completedAt = await WidgetService.pendingCompletionTime(id);
          await db.setDone(id, true, now, completedAt: Value(completedAt ?? now));
          applied.add(id);
        } catch (e) {
          // L'id reste en attente (pas de clear) : rejoué au prochain resume.
          debugPrint("applyWidgetToggles: setDone failed for $id: $e");
        }
      }
      if (applied.isEmpty) return;
      notifyListeners();
      await WidgetService.clearToggles(applied);
      if (api.isConfigured && api.accessToken != null) {
        sync.syncSoon();
      }
    } catch (e) {
      debugPrint("applyWidgetToggles: $e");
    }
  }

  Future<String> createList(String title, {bool localOnly = false}) async {
    final id = _uuid();
    final now = DateTime.now().toUtc();
    await db.upsertList(LocalListsCompanion(
      id: Value(id),
      title: Value(title),
      ownerId: const Value(""),
      updatedAt: Value(now),
      dirty: Value(!localOnly), // pushed as list.create unless local-only
      localOnly: Value(localOnly),
    ));
    notifyListeners();
    if (!localOnly && api.isConfigured && api.accessToken != null) {
      sync.syncSoon();
    }
    return id;
  }

  Future<void> pinList(String id, bool pinned) async {
    final list = await (db.select(db.localLists)..where((l) => l.id.equals(id)))
        .getSingle();
    await db.update(db.localLists).replace(list.copyWith(pinned: pinned));
    await _refreshWidget();
    notifyListeners();
  }

  Future<void> renameList(String id, String title) async {
    await db.renameList(id, title, DateTime.now().toUtc());
    notifyListeners();
    if (api.isConfigured && api.accessToken != null) {
      sync.syncSoon();
    }
    // 2.2 (prod3) : le widget suit le renommage en LOCAL — avant le fix,
    // _refreshWidget était DANS le if : hors-ligne, une liste épinglée
    // renommée ne mettait pas le widget à jour.
    await _refreshWidget();
    notifyListeners();
  }

  Future<void> setListColor(String id, String? color) async {
    final list = await (db.select(db.localLists)..where((l) => l.id.equals(id)))
        .getSingle();
    await (db.update(db.localLists)..where((l) => l.id.equals(id)))
        .write(LocalListsCompanion(
      color: Value(color),
      updatedAt: Value(DateTime.now().toUtc()),
      dirty: Value(!list.localOnly),
    ));
    notifyListeners();
    if (!list.localOnly && api.isConfigured && api.accessToken != null) {
      sync.syncSoon();
    }
    await _refreshWidget();
    notifyListeners();
  }

  Future<void> setListLocalOnly(String id, bool localOnly) async {
    await (db.update(db.localLists)..where((l) => l.id.equals(id)))
        .write(LocalListsCompanion(
      localOnly: Value(localOnly),
      updatedAt: Value(DateTime.now().toUtc()),
      dirty: Value(localOnly ? false : true),
    ));
    if (!localOnly && api.isConfigured && api.accessToken != null) {
      sync.syncSoon();
    }
    await _refreshWidget();
    notifyListeners();
  }

  // Main-window hooks, set by main() once the TrayController exists
  // (avoids a circular import app_state <-> tray_controller).
  Future<bool> Function()? isMainWindowVisible;
  Future<void> Function()? restoreMainWindow;

  /// W1 : posé par le TrayController (Windows) → flyout.refresh() à chaque
  /// changement de réglage (le volet suit hide_done comme le widget).
  VoidCallback? onSettingsChanged;

  /// Localized due-date badge for compact surfaces (Windows flyout, Android
  /// widget), shown only if the user enabled it (settings["compact_due"]).
  String? dueSuffix(LocalItem item) {
    if (!compactDueDates) return null;
    final due = item.localDue;
    if (due == null) return null;
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final d = DateTime(due.year, due.month, due.day);
    if (d.isBefore(today)) return S.t("overdueSuffix").trim();
    return dueLabel(d, withTime: false);
  }

  // ---- Liste par défaut (propre à l'appareil, non synchronisée) ----

  static const _defaultListPref = "default_list_id";

  /// Liste présélectionnée pour l'ajout d'une tâche sur CET appareil
  /// (dialogue « Nouvelle tâche », widget d'ajout rapide, volet Windows).
  String? defaultListId;

  Future<void> _loadDefaultList() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      defaultListId = prefs.getString(_defaultListPref);
    } catch (e) {
      debugPrint("tapitask: _loadDefaultList failed: $e");
    }
  }

  /// [id] null = aucune liste par défaut.
  Future<void> setDefaultList(String? id) async {
    defaultListId = id;
    notifyListeners();
    try {
      final prefs = await SharedPreferences.getInstance();
      if (id == null) {
        await prefs.remove(_defaultListPref);
      } else {
        await prefs.setString(_defaultListPref, id);
      }
    } catch (e) {
      debugPrint("tapitask: setDefaultList persist failed: $e");
    }
  }

  /// Liste cible d'un nouvel ajout parmi [lists] : la liste par défaut si
  /// elle existe encore, sinon [fallback] (si présent dans [lists]), sinon
  /// la 1re épinglée, sinon la 1re. Null si [lists] est vide.
  String? addTargetAmong(List<dynamic> lists,
      {String? fallback, List<dynamic> pinned = const []}) {
    bool has(String? id) => id != null && lists.any((l) => l.id == id);
    if (has(defaultListId)) return defaultListId;
    if (has(fallback)) return fallback;
    for (final p in pinned) {
      if (has(p.id as String)) return p.id as String;
    }
    return lists.isEmpty ? null : lists.first.id as String;
  }

  // ---- Flyout pin (native Win32 popup) ----

  Future<bool> flyoutPinned() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getBool("flyout_pinned") ?? false;
  }

  Future<void> setFlyoutPinned(bool value) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool("flyout_pinned", value);
  }

  Future<void> saveSettings() async {
    S.setLocale(settings["lang"] as String?);
    // 1.3 (prod3) : d'abord local (cache + notification + widget), puis le
    // PATCH serveur en fond — hors-ligne, plus de gel de 15 s et le
    // réglage n'est pas perdu ; l'échec réseau est silencieux (le réglage
    // est déjà local, il partira au prochain sync).
    await _cacheSettings();
    notifyListeners();
    // W1 : les surfaces compactes (widget, flyout) suivent IMMÉDIATEMENT
    // tout changement de réglage — le widget n'était réécrit que sur les
    // mutations d'items (bug W0 : le toggle hide_done n'avait aucun effet).
    await _refreshWidget();
    onSettingsChanged?.call();
    unawaited(api.patch("/auth/me", {"settings": settings})
        .catchError((Object _) => <String, dynamic>{}));
  }

  static const _cachedSettingsPref = "cached_settings";

  Future<void> _cacheSettings() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_cachedSettingsPref, jsonEncode(settings));
    } catch (e) {
      debugPrint("tapitask: _cacheSettings failed: $e");
    }
  }

  Future<void> _loadCachedSettings() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_cachedSettingsPref);
      if (raw != null && raw.isNotEmpty) {
        final cached = jsonDecode(raw);
        if (cached is Map<String, dynamic>) {
          settings = {...settings, ...cached};
        }
        S.setLocale(settings["lang"] as String?);
      }
    } catch (e) {
      debugPrint("tapitask: _loadCachedSettings failed: $e");
    }
  }

  void pushUndo(void Function() undo) {
    _undoStack.add(undo);
    if (_undoStack.length > 50) _undoStack.removeAt(0);
    notifyListeners();
  }

  Future<void> undoLast() async {
    if (_undoStack.isEmpty) return;
    final undo = _undoStack.removeLast();
    undo();
    notifyListeners();
  }

  Future<void> setItemDetails(String id,
      {String? notes, DateTime? dueDate, String? dueDay, bool clearDue = false}) async {
    await db.setItemDetails(id, DateTime.now().toUtc(),
        notes: notes, dueDate: dueDate, dueDay: dueDay, clearDue: clearDue);
    notifyListeners();
    if (api.isConfigured && api.accessToken != null) {
      sync.syncSoon();
    }
    await _refreshWidget();
  }

  Future<int> importGoogleTasks(String listId, String sourceId, List<GoogleTask> tasks) async {
    final count = await db.transaction(() async {
      final list = await db.getList(listId);
      if (list == null || list.deleted || list.role == "viewer") {
        throw StateError("Tapitask list is unavailable for import");
      }
      String idFor(String id) => const Uuid().v5(Namespace.url.value,
          jsonEncode(["tapitask/google-tasks", listId, sourceId, id]));
      final parents = {for (final task in tasks) task.id: task.parent};
      var position = await db.nextPosition(listId);
      var imported = 0;
      final now = DateTime.now().toUtc();
      for (final task in tasks) {
        final id = idFor(task.id);
        final exists = await (db.select(db.localItems)..where((i) => i.id.equals(id)))
            .getSingleOrNull();
        if (exists != null) continue;
        final parent = task.parent;
        await db.addItem(id, listId, task.title, position++, now,
            parentId: parent != null && parents.containsKey(parent) && parents[parent] == null
                ? idFor(parent) : null,
            dueDate: task.dueDay == null ? null : DateTime.parse(task.dueDay!),
            dueDay: task.dueDay,
            notes: task.notes,
            done: task.done,
            completedAt: task.completedAt);
        imported++;
      }
      return imported;
    });
    if (count > 0) {
      if (api.isConfigured && api.accessToken != null) sync.syncSoon();
      notifyListeners();
      await _refreshWidget();
    }
    return count;
  }

  /// Duplicate a list (title, color, folder, items).
  Future<String> duplicateList(String sourceId, {String? title}) async {
    final source = await (db.select(db.localLists)
          ..where((l) => l.id.equals(sourceId)))
        .getSingle();
    final newId = _uuid();
    final now = DateTime.now().toUtc();
    await db.upsertList(LocalListsCompanion(
      id: Value(newId),
      title: Value(title ?? "${source.title} (copie)"),
      ownerId: const Value(""),
      updatedAt: Value(now),
      dirty: Value(!source.localOnly),
      color: Value(source.color),
      folder: Value(source.folder),
      localOnly: Value(source.localOnly),
    ));
    var position = 0;
    for (final item in await db.itemsOf(sourceId)) {
      await db.addItem(_uuid(), newId, item.label, position++, now,
          recurrence: item.recurrence,
          notes: item.notes,
          dueDate: item.dueDate,
          dueDay: item.dueDay);
    }
    notifyListeners();
    if (!source.localOnly && api.isConfigured && api.accessToken != null) {
      sync.syncSoon();
    }
    return newId;
  }

  Future<void> setListFolder(String id, String? folder) async {
    await (db.update(db.localLists)..where((l) => l.id.equals(id)))
        .write(LocalListsCompanion(
      folder: Value(folder),
      updatedAt: Value(DateTime.now().toUtc()),
      dirty: const Value(true),
    ));
    notifyListeners();
    if (api.isConfigured && api.accessToken != null) {
      sync.syncSoon();
    }
    await _refreshWidget();
    notifyListeners();
  }

  Future<void> deleteList(String id) async {
    await db.deleteList(id, DateTime.now().toUtc());
    notifyListeners();
    if (api.isConfigured && api.accessToken != null) {
      sync.syncSoon();
    }
    await _refreshWidget();
    notifyListeners();
  }

  /// Quick add: one line = one item. Optional recurrence / parent (sub-task).
  /// Parser: "demain" / "aujourd'hui" / "après-demain" / "lundi".."dimanche"
  /// set a due date, "#nomdelaliste" also adds the item to that list.
  /// [dueDate] : échéance choisie explicitement (puce de la zone d'ajout).
  /// Elle s'applique à chaque ligne et désactive les mots-clés de date,
  /// pour ne pas retirer « lundi »… d'un libellé qui n'en est pas un.
  Future<void> addQuickItems(String listId, String text,
      {String? parentId, String recurrence = "none", DateTime? dueDate,
      String? dueDay}) async {
    final lists = await db.visibleLists();
    for (final raw in text.split("\n")) {
      final line = raw.trim();
      if (line.isEmpty) continue;
      await _addParsedLine(listId, line, lists,
          parentId: parentId, recurrence: recurrence, dueDate: dueDate, dueDay: dueDay);
    }
    // offline-first: items go through the outbox on the next sync,
    // never through a direct POST (it created server-side duplicates).
    if (api.isConfigured && api.accessToken != null) {
      sync.syncSoon();
    }
    await _refreshWidget();
    notifyListeners();
  }

  /// Résout une valeur de mot-clé d'échéance en date :
  /// "+N" / "j+N" = dans N jours ; "lundi".."dimanche" = prochain jour
  /// de la semaine ; "aujourd'hui" / "demain" / "après-demain" = built-ins.
  DateTime? _resolveDueValue(String value) {
    final now = DateTime.now();
    DateTime day(int delta) => DateTime(now.year, now.month, now.day + delta);
    final v = value.trim().toLowerCase();
    final plus = RegExp(r"^(?:\+|j\+|j)(\d+)$").firstMatch(v);
    if (plus != null) {
      final n = int.parse(plus.group(1)!);
      return day(n);
    }
    const weekdays = {
      "lundi": 1, "mardi": 2, "mercredi": 3, "jeudi": 4,
      "vendredi": 5, "samedi": 6, "dimanche": 7,
    };
    if (weekdays.containsKey(v)) {
      var delta = (weekdays[v]! - now.weekday + 7) % 7;
      if (delta == 0) delta = 7;
      return day(delta);
    }
    if (v == "aujourd'hui" || v == "aujourdhui" || v == "today") return day(0);
    if (v == "demain" || v == "tomorrow") {
      return day(1);
    }
    if (v == "après-demain" || v == "apres-demain") {
      return day(2);
    }
    return null;
  }

  Future<void> _addParsedLine(String listId, String line, List<dynamic> lists,
      {String? parentId, String recurrence = "none", DateTime? dueDate,
      String? dueDay}) async {
    var label = line;
    final explicitDue = dueDate != null;
    String? extraListId;

    // 1) Mots-clés personnels (réglages synchronisés) — le plus long d'abord.
    // Ignorés si une échéance a été choisie explicitement.
    final custom = explicitDue
        ? <MapEntry<String, String>>[]
        : (dueKeywords.entries.toList()
          ..sort((a, b) => b.key.length.compareTo(a.key.length)));
    for (final entry in custom) {
      final word = entry.key.toLowerCase();
      final idx = label.toLowerCase().indexOf(word);
      if (idx >= 0) {
        final resolved = _resolveDueValue(entry.value);
        if (resolved != null) {
          dueDate = resolved;
          label = (label.substring(0, idx) + label.substring(idx + word.length))
              .trim();
          break;
        }
      }
    }
    // 2) Mots-clés intégrés.
    if (dueDate == null) {
      final dateWords = {
        "aujourd'hui": 0,
        "aujourdhui": 0,
        "demain": 1,
        "après-demain": 2,
        "apres-demain": 2,
        "lundi": 1,
        "mardi": 2,
        "mercredi": 3,
        "jeudi": 4,
        "vendredi": 5,
        "samedi": 6,
        "dimanche": 7,
      };
      for (final word in dateWords.keys) {
        final idx = label.toLowerCase().indexOf(word);
        if (idx >= 0) {
          final now = DateTime.now();
          if (word == "aujourd'hui" || word == "aujourdhui") {
            dueDate = DateTime(now.year, now.month, now.day);
          } else if (word == "demain") {
            dueDate = DateTime(now.year, now.month, now.day + 1);
          } else if (word == "après-demain" || word == "apres-demain") {
            dueDate = DateTime(now.year, now.month, now.day + 2);
          } else {
            final target = dateWords[word]!;
            var delta = (target - now.weekday + 7) % 7;
            if (delta == 0) delta = 7;
            dueDate = DateTime(now.year, now.month, now.day + delta);
          }
          label = (label.substring(0, idx) + label.substring(idx + word.length))
              .trim();
          break;
        }
      }
    }

    final hashMatch = RegExp(r"#([\p{L}0-9_-]+)", unicode: true).firstMatch(label);
    if (hashMatch != null) {
      final name = hashMatch.group(1)!.toLowerCase();
      for (final l in lists) {
        if ((l.title as String).toLowerCase() == name) {
          extraListId = l.id as String;
          break;
        }
      }
      if (extraListId != null) {
        label = label.replaceFirst(hashMatch.group(0)!, "").trim();
      }
    }

    // C1.1a (A1) : plus de libellé après les mots-clés → pas d'item (ni
    // local, ni outbox) ; le reste de la saisie est ignoré avec elle.
    if (label.trim().isEmpty) return;

    final targets = {listId, if (extraListId != null) extraListId};
    if (!explicitDue && dueDate != null) dueDay = calendarDay(dueDate);
    final now = DateTime.now().toUtc();
    for (final target in targets) {
      final position = await db.nextPosition(target);
      await db.addItem(_uuid(), target, label, position, now,
          parentId: parentId,
          recurrence: recurrence,
          dueDate: dueDate, dueDay: dueDay);
    }
  }

  /// Toggle an item. If it is recurring, the server spawns the next
  /// occurrence on sync; locally we optimistically keep it simple.
  Future<void> toggleItem(String id, bool done) async {
    final previous = await db.transaction(() async {
      final item = await db.getItem(id);
      if (item == null || item.done == done) return null;
      await db.setDone(id, done, DateTime.now().toUtc());
      return item;
    });
    if (previous == null) return;
    notifyListeners();
    if (api.isConfigured && api.accessToken != null) {
      sync.syncSoon();
    }
    await _refreshWidget();
    // Undoable: an accidental check (widget, flyout, inline home row) is
    // restorable via Ctrl+Z.
    pushUndo(() async {
      await db.setDone(id, previous.done, DateTime.now().toUtc(),
          completedAt: Value(previous.completedAt));
      notifyListeners();
      if (api.isConfigured && api.accessToken != null) {
        sync.syncSoon();
      }
      await _refreshWidget();
    });
  }

  /// Delete with undo support: returns a closure that restores the item
  /// and registers it in the global undo stack (Ctrl+Z).
  Future<void Function()> deleteItem(String id) async {
    await db.deleteItem(id, DateTime.now().toUtc());
    notifyListeners();
    if (api.isConfigured && api.accessToken != null) {
      sync.syncSoon();
    }
    await _refreshWidget();
    Future<void> restore() async {
      await db.restoreItem(id, DateTime.now().toUtc());
      notifyListeners();
      if (api.isConfigured && api.accessToken != null) {
        sync.syncSoon();
      }
      await _refreshWidget();
    }
    pushUndo(restore);
    return restore;
  }

  Future<void> reorderOpenItems(List<LocalItem> items) async {
    final slots = items.map((item) => item.position).toList()..sort();
    final now = DateTime.now().toUtc();
    await db.transaction(() async {
      for (var i = 0; i < items.length; i++) {
        if (i > 0) slots[i] = max(slots[i], slots[i - 1] + 1);
        if (items[i].position != slots[i]) {
          await db.reorder(items[i].id, slots[i], now);
        }
      }
    });
    notifyListeners();
    if (api.isConfigured && api.accessToken != null) {
      sync.syncSoon();
    }
  }

  Future<void> purgeDone(String listId) async {
    await db.purgeDone(listId, DateTime.now().toUtc());
    notifyListeners();
    if (api.isConfigured && api.accessToken != null) {
      try {
        await api.delete("/lists/$listId/done-items");
      } catch (e) {
        debugPrint("tapitask: purgeDone remote delete failed: $e");
      }
      sync.syncSoon();
    }
    await _refreshWidget();
  }

  Future<void> _refreshWidget() async {
    try {
      final pinned = await db.pinnedLists();
      await WidgetService.update(this, db, pinned);
    } catch (e) {
      debugPrint("tapitask: widget refresh failed: $e");
    }
  }

  String _uuid() {
    final r = Random.secure();
    final b = List<int>.generate(16, (_) => r.nextInt(256));
    b[6] = (b[6] & 0x0f) | 0x40;
    b[8] = (b[8] & 0x3f) | 0x80;
    final hex = b.map((x) => x.toRadixString(16).padLeft(2, "0")).join();
    return "${hex.substring(0, 8)}-${hex.substring(8, 12)}-"
        "${hex.substring(12, 16)}-${hex.substring(16, 20)}-${hex.substring(20)}";
  }

  @override
  void dispose() {
    _widgetClickSub?.cancel();
    if (defaultTargetPlatform == TargetPlatform.android) {
      _widgetChannel.setMethodCallHandler(null);
    }
    sync.dispose();
    db.close();
    super.dispose();
  }
}
