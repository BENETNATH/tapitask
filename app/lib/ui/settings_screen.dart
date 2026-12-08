import "package:flutter/foundation.dart" show defaultTargetPlatform, TargetPlatform;
import "package:http/http.dart" as http;
import "package:material_ui/material_ui.dart";

import "../data/android_updater.dart";
import "../data/api_client.dart";
import "../data/app_version.dart";
import "../data/update_service.dart";
import "../data/windows_updater.dart";
import "../platform/file_service.dart";
import "../state/app_state.dart";
import "../l10n/s.dart";
import "api_keys_screen.dart";
import "update_dialog.dart";

/// Réglages : chaque utilisateur active uniquement ce qu'il veut.
/// Design compact : sections plates, une ligne par réglage, aides en info-bulle.
class SettingsScreen extends StatefulWidget {
  final AppState state;
  const SettingsScreen({super.key, required this.state});

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  @override
  void initState() {
    super.initState();
    widget.state.addListener(_onChanged);
  }

  void _onChanged() => setState(() {});

  @override
  void dispose() {
    widget.state.removeListener(_onChanged);
    super.dispose();
  }

  Future<void> _toggle(String key, bool value) async {
    widget.state.settings[key] = value;
    await widget.state.saveSettings();
  }

  /// S2 (prod4) : « Se déconnecter » — logout volontaire : endpoint serveur
  /// (révocation du refresh token, best effort) puis purge locale (tokens
  /// null + persist) + état déconnecté (profil effacé, WS fermé) + retour
  /// LoginScreen. C'est une déconnexion volontaire : pas de
  /// onSessionExpired (c'est pour l'expiration définitive).
  bool _loggingOut = false;

  Future<void> _logout() async {
    if (_loggingOut) return; // S3 (prod4) : pas de double logout
    _loggingOut = true;
    final s = widget.state;
    try {
      await s.api.logout();
      s.api.accessToken = null;
      s.api.refreshTokenValue = null;
      await s.api.persist();
      s.handleSessionExpired();
      if (mounted) {
        Navigator.pushNamedAndRemoveUntil(context, "/login", (route) => false);
      }
    } finally {
      _loggingOut = false;
    }
  }

  // ---- petits composants compacts (pas de cartes, pas de bordures) ----

  Widget _header(String title) => Padding(
        padding: const EdgeInsets.fromLTRB(16, 22, 16, 6),
        child: Text(title,
            style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w700,
                letterSpacing: 0.5,
                color: Theme.of(context).colorScheme.primary)),
      );

  Widget _switchRow(String title, bool value, void Function(bool) onChanged,
          {String? info}) =>
      SizedBox(
        height: 44,
        child: Row(
          children: [
            Expanded(
                child: Text(title,
                    style: const TextStyle(fontSize: 14.5),
                    maxLines: 1, overflow: TextOverflow.ellipsis)),
            if (info != null)
              Tooltip(
                message: info,
                preferBelow: false,
                child: InkWell(
                  onTap: () => _showInfo(title, info),
                  child: SizedBox(
                      width: 24,
                      height: 24,
                      child: Icon(Icons.info_outline,
                          size: 16,
                          color:
                              Theme.of(context).colorScheme.outline)),
                ),
              ),
            Switch(value: value, onChanged: onChanged),
          ],
        ),
      );

  Widget _tapRow(String title, String value, VoidCallback? onTap,
          {String? subtitle, Widget? trailing}) =>
      SizedBox(
        height: subtitle == null ? 44 : 56,
        child: InkWell(
          onTap: onTap,
          child: Row(
            children: [
              Expanded(
                  child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(title,
                      style: const TextStyle(fontSize: 14.5),
                      maxLines: 1, overflow: TextOverflow.ellipsis),
                  if (subtitle != null)
                    Text(subtitle,
                        style: const TextStyle(fontSize: 12),
                        maxLines: 1, overflow: TextOverflow.ellipsis),
                ],
              )),
              Text(value,
                  style: TextStyle(
                      fontSize: 13,
                      color: Theme.of(context).colorScheme.outline)),
              const SizedBox(width: 2),
              if (trailing != null)
                trailing
              else
                Icon(Icons.chevron_right,
                    size: 18,
                    color: Theme.of(context).colorScheme.outline),
            ],
          ),
        ),
      );

  Widget _divider() => Divider(
      height: 1,
      indent: 16,
      endIndent: 16,
      color: Theme.of(context).colorScheme.outlineVariant.withValues(alpha: 0.5));

  // ---- mots-clés ----

  static final _keywordValues = [
    "aujourd'hui", "demain", S.dayAfterTomorrow,
    "lundi", "mardi", "mercredi", "jeudi", "vendredi", "samedi", "dimanche",
    "+1", "+2", "+3", "+7", "+14", "+30",
  ];

  Future<void> _removeKeyword(String key) async {
    widget.state.settings["due_keywords"] = {
      ...widget.state.dueKeywords,
    }..remove(key);
    await widget.state.saveSettings();
  }

  Future<void> _addKeyword() async {
    final controller = TextEditingController();
    String value = "demain";
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(S.newKeyword),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: controller,
              autofocus: true,
              decoration: InputDecoration(labelText: S.keywordLabel),
            ),
            const SizedBox(height: 12),
            DropdownButtonFormField<String>(
              initialValue: value,
              decoration: InputDecoration(labelText: S.dueDate),
              items: [
                for (final v in _keywordValues)
                  DropdownMenuItem(value: v, child: Text(v)),
              ],
              onChanged: (v) => value = v!,
            ),
          ],
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: Text(S.cancel)),
          FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: Text(S.add)),
        ],
      ),
    );
    final key = controller.text.trim().toLowerCase();
    if (ok != true || key.isEmpty) return;
    widget.state.settings["due_keywords"] = {
      ...widget.state.dueKeywords,
      key: value,
    };
    await widget.state.saveSettings();
  }

  // ---- Mises à jour (spec §B) ----

  // C1.5 : la row est désactivée pendant le check. L'état du téléchargement
  // est détenu par UpdateDialog lui-même (1.2 prod3 — source unique).
  bool _checkingUpdates = false;

  Future<void> _showUpdates() async {
    final s = widget.state;
    if (_checkingUpdates) return;
    setState(() => _checkingUpdates = true);
    final client = http.Client();
    UpdateInfo info;
    try {
      info = await checkForUpdates(client: client, api: s.api);
    } finally {
      client.close();
    }
    if (!mounted) return;
    setState(() => _checkingUpdates = false);
    // Spec 2026-12-08 : le check manuel nourrit aussi l'indicateur natif
    // (tray + flyout) ; le badge home reste réservé au check de boot.
    // Correction audit K3 : une vérification en échec (latest vide et pas de
    // version serveur) ne doit PAS effacer l'indicateur existant.
    if (info.latest.isNotEmpty || info.serverVersion != null) {
      s.setUpdateIndicator(info);
    }
    await showDialog<void>(
      context: context,
      builder: (context) => UpdateDialog(
        info: info,
        // Le bouton n'existe que si une MAJ client est dispo.
        onUpdate: info.clientAvailable
            ? () async {
                switch (defaultTargetPlatform) {
                  case TargetPlatform.windows:
                    await runSelfUpdate(info);
                  case TargetPlatform.android:
                    await installApk(info);
                  default:
                    break;
                }
              }
            : null,
      ),
    );
  }

  // ---- Exporter / Importer (spec 2026-11-25, D-7) ----
  // Site minimal choisi pour l'export/import GLOBAL : les réglages (le
  // spec laissait le choix réglages/home — ici pas d'écran home dédié,
  // les réglages sont le seul écran global stable).

  Future<void> _exportAll(String fmt) async {
    final messenger = ScaffoldMessenger.of(context);
    try {
      final saved = await runExport(
          widget.state.api, "/export.$fmt?scope=all", "tapitask-all.$fmt");
      if (saved) {
        messenger.showSnackBar(SnackBar(content: Text(S.exportedOk)));
      }
    } catch (_) {
      messenger.showSnackBar(SnackBar(content: Text(S.exportFailed)));
    }
  }

  Future<void> _importFile() async {
    final messenger = ScaffoldMessenger.of(context);
    try {
      final count = await runImport(widget.state.api);
      if (count != null) {
        messenger.showSnackBar(SnackBar(content: Text(S.importedOk)));
      }
    } catch (_) {
      messenger.showSnackBar(SnackBar(content: Text(S.importFailed)));
    }
  }

  // ---- dialogues ----

  /// Changement d'email (spec 2026-11-22 §6) : collage du code de
  /// confirmation si un changement est en attente, sinon nouvelle demande
  /// (nouvel email + mot de passe + code 2FA si activée).
  Future<void> _showEmailDialog() => showDialog<void>(
        context: context,
        builder: (context) =>
            _EmailDialog(state: widget.state, pending: widget.state.pendingEmail != null),
      );

  /// Changement de mot de passe (spec 2026-12-07) : dialogue 3 champs
  /// (actuel, nouveau, confirmation). Succès → les nouveaux tokens sont
  /// déjà persistés par ApiClient.changePassword + snackbar ; 401/400 →
  /// message dédié dans le dialogue.
  Future<void> _showChangePasswordDialog() => showDialog<void>(
        context: context,
        builder: (context) => _ChangePasswordDialog(state: widget.state),
      );

  /// Aides des réglages : tapable sur Android (Tooltip seul = long-press).
  Future<void> _showInfo(String title, String text) => showDialog<void>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text(title),
          content: Text(text),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(context),
                child: Text(S.close)),
          ],
        ),
      );

  Future<void> _pickTheme() async {
    final s = widget.state;
    final choice = await showDialog<String>(
      context: context,
      builder: (context) => SimpleDialog(
        title: Text(S.theme),
        children: [
          for (final (label, value) in [
            (S.themeSystem, "system"),
            (S.themeLight, "light"),
            (S.themeDark, "dark"),
          ])
            SimpleDialogOption(
              onPressed: () => Navigator.pop(context, value),
              child: Text(label),
            ),
        ],
      ),
    );
    if (choice != null) {
      s.settings["theme"] = choice;
      await s.saveSettings();
      setState(() {});
    }
  }

  Future<void> _pickLanguage() async {
    final s = widget.state;
    final choice = await showDialog<String>(
      context: context,
      builder: (context) => SimpleDialog(
        title: const Text("Langue / Language"),
        children: [
          for (final (label, value) in [
            ("Français", "fr"),
            ("English", "en"),
          ])
            SimpleDialogOption(
              onPressed: () => Navigator.pop(context, value),
              child: Text(label),
            ),
        ],
      ),
    );
    if (choice != null) {
      s.settings["lang"] = choice;
      await s.saveSettings();
      setState(() {});
    }
  }

  Future<void> _pickInterval() async {
    final s = widget.state;
    final choice = await showDialog<int>(
      context: context,
      builder: (context) => SimpleDialog(
        title: Text(S.syncDelay),
        children: [
          for (final (label, value) in [
            (S.every10s, 10),
            (S.every30s, 30),
            (S.everyMinute, 60),
            (S.every5min, 300),
            (S.pollOff, 0),
          ])
            SimpleDialogOption(
              onPressed: () => Navigator.pop(context, value),
              child: Text(label),
            ),
        ],
      ),
    );
    if (choice != null) {
      s.settings["poll_interval"] = choice;
      await s.saveSettings();
      s.sync.applyPollInterval(choice);
      setState(() {});
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = widget.state;
    bool flag(String key, {bool dflt = false}) =>
        (s.settings[key] as bool?) ?? dflt;

    return Scaffold(
      appBar: AppBar(title: Text(S.settings)),
      body: ListView(
        padding: const EdgeInsets.symmetric(vertical: 8),
        children: [
          // ---- Apparence ----
          _header(S.appearance),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Column(
              children: [
                _tapRow(S.theme, _themeLabel(s.settings["theme"] as String?),
                    _pickTheme),
                _divider(),
                _tapRow("Langue / Language",
                    s.settings["lang"] == "en" ? "English" : "Français",
                    _pickLanguage),
              ],
            ),
          ),

          // ---- Fonctionnalités ----
          _header(S.features),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Column(
              children: [
                _switchRow(S.folders, flag("folders", dflt: false),
                    (v) => _toggle("folders", v)),
                _divider(),
                _switchRow(S.alerts, flag("alerts", dflt: false),
                    (v) => _toggle("alerts", v),
                    info: S.alertsHelp),
                _divider(),
                _switchRow(S.templates, flag("templates", dflt: false),
                    (v) => _toggle("templates", v),
                    info: S.templatesHelp),
                _divider(),
                _switchRow(S.visibleActions, flag("visible_actions", dflt: true),
                    (v) => _toggle("visible_actions", v),
                    info: S.visibleActionsHelp),
                _divider(),
                _switchRow(S.hideDoneApp, flag("hide_done_app", dflt: false),
                    (v) => _toggle("hide_done_app", v),
                    info: S.hideDoneAppHelp),
              ],
            ),
          ),

          // ---- Volet & widget ----
          _header(S.compact),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Column(
              children: [
                _switchRow(S.hideDone, flag("hide_done", dflt: true),
                    (v) => _toggle("hide_done", v),
                    info: S.hideDoneHelp),
                _divider(),
                _switchRow(S.compactDue, flag("compact_due", dflt: true),
                    (v) => _toggle("compact_due", v),
                    info: S.compactDueHelp),
                _divider(),
                _switchRow(S.openAppBtn, flag("flyout_open_button", dflt: true),
                    (v) => _toggle("flyout_open_button", v)),
                _divider(),
                _switchRow(S.startHidden, flag("start_hidden"),
                    (v) => _toggle("start_hidden", v)),
              ],
            ),
          ),

          // ---- Notifications ----
          _header(S.notifications),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Column(
              children: [
                _switchRow(S.inApp, flag("notify_app", dflt: true),
                    (v) => _toggle("notify_app", v)),
                _divider(),
                _switchRow(S.byEmail, flag("notify_email", dflt: true),
                    (v) => _toggle("notify_email", v),
                    info: S.byEmailHelp),
              ],
            ),
          ),

          // ---- Mots-clés d'échéance ----
          _header(S.dueKeywords),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: [
                    for (final entry in s.dueKeywords.entries)
                      InputChip(
                        label: Text("${entry.key} → ${entry.value}"),
                        visualDensity: VisualDensity.compact,
                        onDeleted: () => _removeKeyword(entry.key),
                      ),
                  ],
                ),
                const SizedBox(height: 8),
                SizedBox(
                  height: 40,
                  child: OutlinedButton.icon(
                    onPressed: _addKeyword,
                    icon: const Icon(Icons.add, size: 16),
                    label: Text(S.addKeyword),
                  ),
                ),
              ],
            ),
          ),

          // ---- Synchronisation ----
          _header(S.syncSection),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: _tapRow(
                S.syncDelay,
                _intervalLabel(
                    (s.settings["poll_interval"] as num?)?.toInt() ?? 30),
                _pickInterval),
          ),

          // ---- Mises à jour ----
          _header(S.updates),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: _tapRow(
                S.updates, appVersion,
                // C1.5 : row désactivée + spinner pendant le check.
                _checkingUpdates ? null : _showUpdates,
                trailing: _checkingUpdates
                    ? const SizedBox(
                        width: 16, height: 16,
                        child: CircularProgressIndicator(strokeWidth: 2))
                    : null),
          ),

          // ---- Exporter / Importer (spec 2026-11-25, D-7) ----
          _header(S.importExport),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Column(
              children: [
                _tapRow(S.exportAllJson, "", () => _exportAll("json")),
                _divider(),
                _tapRow(S.exportAllCsv, "", () => _exportAll("csv")),
                _divider(),
                _tapRow(S.importFile, "", _importFile,
                    subtitle: S.importFileHint),
              ],
            ),
          ),

          // ---- Clés API (spec 2026-12-02) ----
          _header(S.apiKeys),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: _tapRow(S.apiKeys, "", () =>
                Navigator.push(context,
                    MaterialPageRoute(
                        builder: (_) => ApiKeysScreen(state: s)))),
          ),

          // ---- Compte ----
          _header(S.account),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            // C1.7 : « connecté » exige un token NON VIDE ("" persisté par
            // l'ancienne version n'est pas une session).
            child: (s.api.accessToken == null || s.api.accessToken!.isEmpty)
                ? SizedBox(
                    height: 44,
                    child: ElevatedButton.icon(
                      onPressed: () =>
                          Navigator.pushNamed(context, "/login"),
                      icon: const Icon(Icons.login),
                      label: Text(S.login),
                    ),
                  )
                : Column(
                    children: [
                      _tapRow(S.email, s.email ?? '…', _showEmailDialog,
                          subtitle: s.pendingEmail != null
                              ? S.emailChangePending
                              : null),
                      _divider(),
                      // Spec 2026-12-07 : changement de mot de passe
                      // self-service (POST /auth/change-password).
                      _tapRow(S.changePassword, "", _showChangePasswordDialog),
                      _divider(),
                      _tapRow(
                          S.accountAndServer,
                          s.api.baseUrl.isEmpty
                              ? S.notConfigured
                              : s.api.baseUrl,
                          () => Navigator.pushNamed(context, "/login")),
                      _divider(),
                      // S2 (prod4) : « Se déconnecter » — libellé FR en dur
                      // (pas de clé l10n existante ; D-9 : pas de création
                      // de clé).
                      SizedBox(
                        height: 44,
                        child: TextButton.icon(
                          onPressed: _loggingOut ? null : _logout,
                          icon: const Icon(Icons.logout, size: 18),
                          label: const Text("Se déconnecter"),
                        ),
                      ),
                    ],
                  ),
          ),
          const SizedBox(height: 48),
        ],
      ),
    );
  }

  String _themeLabel(String? theme) {
    switch (theme) {
      case "light":
        return S.themeLight;
      case "dark":
        return S.themeDark;
      default:
        return S.themeSystem;
    }
  }

  String _intervalLabel(int seconds) {
    switch (seconds) {
      case 0:
        return S.pollOff;
      case 10:
        return S.every10s;
      case 60:
        return S.everyMinute;
      case 300:
        return S.every5min;
      default:
        return S.every30sShort;
    }
  }
}

/// Dialogue changement d'email (spec 2026-11-22 §6) : [pending] = un
/// changement est en attente -> seul le collage du code reste à faire.
/// Erreurs affichées dans le dialogue (404 code invalide ; 401/409/503).
class _EmailDialog extends StatefulWidget {
  final AppState state;
  final bool pending;
  const _EmailDialog({required this.state, required this.pending});

  @override
  State<_EmailDialog> createState() => _EmailDialogState();
}

class _EmailDialogState extends State<_EmailDialog> {
  final _email = TextEditingController();
  final _password = TextEditingController();
  final _totp = TextEditingController();
  final _code = TextEditingController();
  String? _error;
  // 3.2 (prod3) : action en cours — bouton désactivé, pas de relance
  // pendant le timeout réseau.
  bool _busy = false;

  @override
  void dispose() {
    _email.dispose();
    _password.dispose();
    _totp.dispose();
    _code.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_busy) return;
    if (widget.pending) {
      final code = _code.text.trim();
      if (code.isEmpty) return;
      _busy = true;
      try {
        await widget.state.api.verifyEmail(code);
        await widget.state.reloadProfile();
        if (mounted) Navigator.pop(context);
      } on ApiException catch (e) {
        _error = e.status == 404 ? S.invalidCode : S.loginFailed(e);
      } catch (e) {
        // 3.2 (prod3) : hors-ligne / timeout — message visible au lieu
        // d'une exception non gérée.
        _error = S.loginFailed(e);
      } finally {
        _busy = false;
      }
    } else {
      final email = _email.text.trim();
      final code = _totp.text.trim();
      if (email.isEmpty || _password.text.isEmpty) return;
      _busy = true;
      try {
        await widget.state.api.changeEmail(
            email, _password.text,
            totpCode: code.isEmpty ? null : code);
        await widget.state.reloadProfile();
        if (mounted) Navigator.pop(context);
      } on ApiException catch (e) {
        _error = switch (e.status) {
          401 => S.passwordOrTotpInvalid,
          409 => S.emailAlreadyUsed,
          503 => S.emailVerifyUnavailable,
          _ => S.loginFailed(e),
        };
      } catch (e) {
        _error = S.loginFailed(e);
      } finally {
        _busy = false;
      }
    }
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(widget.pending ? S.emailChangePending : S.changeEmail),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (widget.pending)
            TextField(
              controller: _code,
              autofocus: true,
              decoration: InputDecoration(labelText: S.codeFromEmail),
            )
          else ...[
            TextField(
              controller: _email,
              autofocus: true,
              keyboardType: TextInputType.emailAddress,
              decoration: InputDecoration(labelText: S.newEmail),
            ),
            const SizedBox(height: 8),
            TextField(
              controller: _password,
              obscureText: true,
              decoration: InputDecoration(labelText: S.currentPassword),
            ),
            if (widget.state.totp) ...[
              const SizedBox(height: 8),
              TextField(
                controller: _totp,
                keyboardType: TextInputType.number,
                decoration: InputDecoration(labelText: S.totpCode),
              ),
            ],
          ],
          if (_error != null)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text(_error!,
                  style: TextStyle(
                      fontSize: 13,
                      color: Theme.of(context).colorScheme.error)),
            ),
        ],
      ),
      actions: [
        TextButton(
            onPressed: () => Navigator.pop(context), child: Text(S.cancel)),
        FilledButton(
            onPressed: _busy ? null : _submit, child: Text(S.ok)),
      ],
    );
  }
}

/// Dialogue changement de mot de passe (spec 2026-12-07, durci W2 audit
/// 2026-12-08) : actuel + (code 2FA si activé) + nouveau + confirmation.
/// Le serveur durci ne renvoie PLUS de jeton et révoque tous les refresh
/// tokens du compte → retour login après succès (W2-5) ; la branche
/// défense « serveur plus ancien » (tokens persistés + snackbar) est
/// conservée. 401 = actuel faux ou code 2FA invalide, 400 = nouveau
/// rejeté (règle register). Erreurs affichées dans le dialogue (même
/// pattern que [_EmailDialog]).
class _ChangePasswordDialog extends StatefulWidget {
  final AppState state;
  const _ChangePasswordDialog({required this.state});

  @override
  State<_ChangePasswordDialog> createState() => _ChangePasswordDialogState();
}

class _ChangePasswordDialogState extends State<_ChangePasswordDialog> {
  final _current = TextEditingController();
  final _totp = TextEditingController();
  final _new = TextEditingController();
  final _confirm = TextEditingController();
  String? _error;
  bool _busy = false;

  @override
  void dispose() {
    _current.dispose();
    _totp.dispose();
    _new.dispose();
    _confirm.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_busy) return;
    if (_new.text != _confirm.text) {
      setState(() => _error = S.passwordMismatch);
      return;
    }
    final code = _totp.text.trim();
    _busy = true;
    // Capture avant le premier await : le contexte meurt au pop.
    final nav = Navigator.of(context);
    final messenger = ScaffoldMessenger.of(context);
    try {
      await widget.state.api.changePassword(_current.text, _new.text,
          totpCode: code.isEmpty ? null : code);
      if (!mounted) return;
      nav.pop();
      if (widget.state.api.accessToken == null) {
        // W2-5 : serveur durci — aucun jeton en réponse et tous les
        // refresh tokens du compte révoqués, session courante expirée
        // (onSessionExpired déjà tiré) → retour login, comme _logout.
        // (Cette branche était la défense MD-6 « serveur plus ancien » ;
        // elle est devenue le chemin normal.)
        nav.pushNamedAndRemoveUntil("/login", (route) => false);
        return;
      }
      messenger.showSnackBar(
          SnackBar(content: Text(S.passwordChanged)));
    } on ApiException catch (e) {
      _error = switch (e.status) {
        // W2-3 : 2FA activée, le 401 couvre aussi code absent/invalide
        // (même mapping que [_EmailDialog]).
        401 => widget.state.totp
            ? S.passwordOrTotpInvalid
            : S.currentPasswordWrong,
        400 => S.newPasswordInvalid,
        _ => S.loginFailed(e),
      };
    } catch (e) {
      _error = S.loginFailed(e);
    } finally {
      _busy = false;
    }
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(S.changePassword),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          TextField(
            controller: _current,
            autofocus: true,
            obscureText: true,
            decoration: InputDecoration(labelText: S.currentPassword),
          ),
          if (widget.state.totp) ...[
            const SizedBox(height: 8),
            TextField(
              controller: _totp,
              keyboardType: TextInputType.number,
              decoration: InputDecoration(labelText: S.totpCode),
            ),
          ],
          const SizedBox(height: 8),
          TextField(
            controller: _new,
            obscureText: true,
            decoration: InputDecoration(labelText: S.newPassword),
          ),
          const SizedBox(height: 8),
          TextField(
            controller: _confirm,
            obscureText: true,
            decoration: InputDecoration(labelText: S.confirmPassword),
          ),
          if (_error != null)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text(_error!,
                  style: TextStyle(
                      fontSize: 13,
                      color: Theme.of(context).colorScheme.error)),
            ),
        ],
      ),
      actions: [
        TextButton(
            onPressed: () => Navigator.pop(context), child: Text(S.cancel)),
        FilledButton(
            onPressed: _busy ? null : _submit, child: Text(S.ok)),
      ],
    );
  }
}
