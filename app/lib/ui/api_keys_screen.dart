import "package:flutter/services.dart";
import "package:material_ui/material_ui.dart";

import "../data/api_client.dart";
import "../state/app_state.dart";
import "../l10n/s.dart";

/// Spec 2026-12-02 — panneau « Clés API » : liste des clés (nom, préfixe
/// mono, badges lecture seule / scope, date), création (dialog),
/// révélation d'une fois, révocation (confirmation destructive).
class ApiKeysScreen extends StatefulWidget {
  final AppState state;
  const ApiKeysScreen({super.key, required this.state});

  @override
  State<ApiKeysScreen> createState() => _ApiKeysScreenState();
}

class _ApiKeysScreenState extends State<ApiKeysScreen> {
  List<dynamic>? _keys;
  /// uuid de liste → titre (les badges de scope affichent le titre,
  /// pas l'uuid — spec MD-2).
  final _listTitles = <String, String>{};
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final keys = await widget.state.api.listApiKeys();
      try {
        final lists = await widget.state.api.getList("/lists");
        _listTitles
          ..clear()
          ..addAll(
              {for (final l in lists) l["id"].toString(): l["title"].toString()});
      } catch (_) {}
      // Hors-ligne pour /lists : les badges de scope tombent sur
      // S.listTitleFallback, pas de crash.
      if (!mounted) return;
      setState(() => _keys = keys);
    } on ApiException catch (e) {
      if (!mounted) return;
      setState(() => _error = e.message);
    } catch (e) {
      // 3.2 (prod3) : hors-ligne / timeout — un message visible au lieu
      // d'une exception non gérée.
      if (!mounted) return;
      setState(() => _error = '$e');
    }
  }

  Future<void> _create() async {
    final created = await showDialog<Map<String, dynamic>>(
      context: context,
      builder: (context) => _CreateKeyDialog(api: widget.state.api),
    );
    if (created == null || !mounted) return;
    // 201 : révélation plein écran — la clé complète n'est montrée qu'une
    // fois (sémantique API, à ne pas refermer sans copier).
    await Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => ApiKeyRevealScreen(
            apiKey: created["key"] as String,
            name: created["name"] as String),
      ),
    );
    if (!mounted) return;
    await _load();
  }

  Future<void> _revoke(String id, String name) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(S.revokeTitle(name)),
        content: Text(S.revokeBody),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: Text(S.cancel)),
          FilledButton(
            style: FilledButton.styleFrom(
                backgroundColor: Theme.of(context).colorScheme.error),
            onPressed: () => Navigator.pop(context, true),
            child: Text(S.revoke),
          ),
        ],
      ),
    );
    if (ok != true) return; // sans confirmation, rien n'est envoyé
    try {
      await widget.state.api.revokeApiKey(id);
      await _load();
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } catch (e) {
      if (mounted) setState(() => _error = '$e');
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final keys = _keys;
    return Scaffold(
      appBar: AppBar(
        title: Text(S.apiKeys),
        actions: [
          FilledButton.icon(
            icon: const Icon(Icons.add, size: 16),
            label: Text(S.createApiKey),
            onPressed: keys == null ? null : _create,
          ),
          const SizedBox(width: 4),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          if (keys == null)
            const Padding(
                padding: EdgeInsets.all(16),
                child: CircularProgressIndicator())
          else if (keys.isEmpty)
            Padding(
              padding: const EdgeInsets.all(22),
              child: Center(
                child: Text(S.noKeys,
                    style: TextStyle(color: scheme.outline, fontSize: 13)),
              ),
            )
          else
            ...keys.map(_keyCard),
          if (_error != null)
            Padding(
              padding: const EdgeInsets.only(top: 16),
              child: Text(_error!,
                  style: TextStyle(color: scheme.error)),
            ),
        ],
      ),
    );
  }

  Widget _keyCard(dynamic raw) {
    final scheme = Theme.of(context).colorScheme;
    final k = raw as Map<String, dynamic>;
    final name = k["name"]?.toString() ?? "";
    final prefix = k["key_prefix"]?.toString() ?? "";
    final readOnly = k["read_only"] == true;
    final scope = k["list_scope"]?.toString();
    final created =
        DateTime.tryParse(k["created_at"]?.toString() ?? "") ?? DateTime.now();
    return Card(
      elevation: 0,
      margin: const EdgeInsets.symmetric(vertical: 5),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: BorderSide(color: scheme.outlineVariant),
      ),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 12, 8, 8),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                    child: Text(name,
                        style: const TextStyle(
                            fontWeight: FontWeight.w600, fontSize: 14),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis)),
                if (prefix.isNotEmpty) ...[
                  const SizedBox(width: 8),
                  Flexible(
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 7, vertical: 2),
                      decoration: BoxDecoration(
                          color: scheme.surfaceContainerHighest,
                          borderRadius: BorderRadius.circular(6)),
                      child: Text(prefix,
                          style: const TextStyle(
                              fontFamily: "monospace", fontSize: 12),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis),
                    ),
                  ),
                ],
              ],
            ),
            const SizedBox(height: 7),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                if (readOnly) _badge(S.readOnlyBadge, danger: true),
                _badge(scope == null
                    ? S.scopeAll
                    : S.scopeBadge(_listTitles[scope] ?? S.listTitleFallback)),
              ],
            ),
            const SizedBox(height: 8),
            Row(
              children: [
                Expanded(
                    child: Text(S.createdOn(created),
                        style:
                            TextStyle(fontSize: 11.5, color: scheme.outline))),
                TextButton(
                    onPressed: () => _revoke(k["id"]?.toString() ?? "", name),
                    child:
                        Text(S.revoke, style: TextStyle(color: scheme.error))),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _badge(String text, {bool danger = false}) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
      decoration: BoxDecoration(
          color: danger
              ? scheme.errorContainer
              : scheme.surfaceContainerHighest,
          borderRadius: BorderRadius.circular(6)),
      child: Text(text,
          style: TextStyle(
              fontSize: 11, color: danger ? scheme.error : scheme.onSurface)),
    );
  }
}

/// 201 : la clé complète est affichée UNE FOIS — bandeau rouge de
/// conservation, copie presse-papier, « Terminé » pour revenir à la liste.
class ApiKeyRevealScreen extends StatelessWidget {
  final String apiKey;
  final String name;
  const ApiKeyRevealScreen({super.key, required this.apiKey, required this.name});

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(title: Text(S.newKey)),
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(18),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                    color: scheme.errorContainer,
                    borderRadius: BorderRadius.circular(10)),
                child: Text(S.shownOnce,
                    style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                        color: scheme.error)),
              ),
              const SizedBox(height: 14),
              Text(S.keyOf(name),
                  style: TextStyle(fontSize: 12.5, color: scheme.outline)),
              const SizedBox(height: 5),
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(13),
                decoration: const BoxDecoration(
                    color: Color(0xFF12141a),
                    borderRadius: BorderRadius.all(Radius.circular(10))),
                child: Text(apiKey,
                    maxLines: null,
                    style: const TextStyle(
                        fontFamily: "monospace",
                        fontSize: 12.5,
                        height: 1.5,
                        color: Color(0xFFd7e0da))),
              ),
              const Spacer(),
              Row(
                children: [
                  TextButton.icon(
                    onPressed: () => _copy(context),
                    icon: const Icon(Icons.copy, size: 16),
                    label: Text(S.copy),
                  ),
                  const Spacer(),
                  FilledButton(
                      onPressed: () => Navigator.pop(context),
                      child: Text(S.done)),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _copy(BuildContext context) async {
    await Clipboard.setData(ClipboardData(text: apiKey));
    if (context.mounted) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(S.keyCopied)));
    }
  }
}

/// Dialog de création : nom (1–100), lecture seule, scope (aucune / une
/// des listes de l'user — chargées via GET /lists).
class _CreateKeyDialog extends StatefulWidget {
  final ApiClient api;
  const _CreateKeyDialog({required this.api});

  @override
  State<_CreateKeyDialog> createState() => _CreateKeyDialogState();
}

class _CreateKeyDialogState extends State<_CreateKeyDialog> {
  final _name = TextEditingController();
  bool _readOnly = false;
  String _scope = "";
  List<dynamic> _lists = const [];
  String? _error;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _loadLists();
  }

  Future<void> _loadLists() async {
    try {
      final lists = await widget.api.getList("/lists");
      if (mounted) setState(() => _lists = lists);
    } catch (_) {
      // Hors-ligne : le scope reste « Aucune » — pas de crash.
    }
  }

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_busy) return; // S3 (prod4) : pas de double submit
    final name = _name.text.trim();
    if (name.isEmpty || name.length > 100) {
      setState(() => _error = S.apiKeyNameError);
      return;
    }
    _busy = true;
    try {
      final created = await widget.api.createApiKey(name,
          readOnly: _readOnly, listScope: _scope.isEmpty ? null : _scope);
      if (!mounted) return;
      Navigator.pop(context, created);
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = S.loginFailed(e));
    } catch (e) {
      if (mounted) setState(() => _error = S.loginFailed(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(S.createKeyTitle),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          TextField(
            controller: _name,
            autofocus: true,
            decoration: InputDecoration(labelText: S.apiKeyName),
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              Expanded(
                  child: Text(S.readOnlySwitch,
                      style: const TextStyle(fontSize: 14))),
              Switch(
                  value: _readOnly,
                  onChanged:
                      _busy ? null : (v) => setState(() => _readOnly = v)),
            ],
          ),
          DropdownButtonFormField<String>(
            initialValue: _scope,
            isDense: true,
            decoration: InputDecoration(labelText: S.limitedTo),
            items: [
              DropdownMenuItem(value: "", child: Text(S.scopeNone)),
              for (final l in _lists)
                DropdownMenuItem(
                    value: l["id"].toString(),
                    child: Text(l["title"].toString(),
                        overflow: TextOverflow.ellipsis)),
            ],
            onChanged:
                _busy ? null : (v) => setState(() => _scope = v ?? ""),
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
        FilledButton(onPressed: _busy ? null : _submit, child: Text(S.create)),
      ],
    );
  }
}
