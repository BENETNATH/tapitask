import "package:flutter/services.dart";
import "package:material_ui/material_ui.dart";

import "../data/database.dart";
import "../data/update_service.dart";
import "../state/app_state.dart";
import "admin_screen.dart";
import "due_format.dart";
import "due_picker.dart";
import "task_details.dart";
import "list_dialogs.dart";
import "list_screen.dart";
import "search_screen.dart";
import "share_screen.dart";
import "update_badge.dart";
import "update_dialog.dart";
import "../l10n/s.dart";

class HomeScreen extends StatefulWidget {
  final AppState state;
  const HomeScreen({super.key, required this.state});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  /// Lists whose inline items are COLLAPSED. Items are shown by default.
  final Set<String> _collapsed = {};
  final _newList = TextEditingController();

  /// Dernière liste choisie dans « Nouvelle tâche » (présélectionnée).
  String? _lastTaskListId;

  static const _templates = {
    "Courses": [
      "Fruits et légumes", "Pain", "Lait", "Viande / poisson",
      "Produits d'entretien",
    ],
    "Voyage": [
      "Réserver l'hébergement", "Billets de transport", "Assurance",
      "Papiers d'identité", "Chargeurs et adaptateurs", "Médicaments",
    ],
    "Réunion": [
      "Ordre du jour", "Compte-rendu précédent", "Points à décider",
      "Invitations envoyées",
    ],
  };

  late final Stream<List<LocalList>> _listsStream;

  @override
  void initState() {
    super.initState();
    // 3.1 (prod3) : le flux watch() est créé une seule fois — recréé à
    // chaque build, il faisait flasher l'état vide.
    _listsStream = widget.state.db.watchVisibleLists();
    widget.state.addListener(_onChanged);
    WidgetsBinding.instance.addPostFrameCallback((_) => _maybeQuickAdd());
  }

  void _onChanged() {
    setState(() {});
    // Relance depuis le widget pendant que l'app est déjà ouverte.
    if (widget.state.quickAddRequested) _maybeQuickAdd();
  }

  @override
  void dispose() {
    widget.state.removeListener(_onChanged);
    _newList.dispose(); // 3.2 (prod3) : jamais disposé.
    super.dispose();
  }

  /// Opened from the 1x1 quick-add widget: preselect a list and focus add.
  Future<void> _maybeQuickAdd() async {
    // `quickAddRequested` EST la garde par requête (le latch permanent
    // bloquait toute relance warm — lot Q / Q1). Lecture → effacement
    // synchrones avant tout await : le 2e call-site du même post-frame
    // voit false → no-op, pas de double-push.
    if (!widget.state.quickAddRequested) return;
    widget.state.quickAddRequested = false;
    final target = widget.state.quickAddListId;
    widget.state.quickAddListId = null;
    if (target != null) {
      // Garde double : la liste doit exister encore (la validation amont
      // rend ce cas théorique, mais la défense coûte 3 lignes).
      final visible = await widget.state.db.visibleLists();
      if (!visible.any((l) => l.id == target)) return;
      if (!mounted) return;
      await Navigator.push(
        context,
        MaterialPageRoute(
          builder: (_) =>
              ListScreen(state: widget.state, listId: target, focusAdd: true),
        ),
      );
      return;
    }
    final lists = await widget.state.db.visibleLists();
    if (!mounted) return;
    if (lists.isEmpty) {
      await _promptNewList();
    } else {
      final pinned = await widget.state.db.pinnedLists();
      final fallback = widget.state.addTargetAmong(lists, pinned: pinned)!;
      if (!mounted) return;
      await Navigator.push(
        context,
        MaterialPageRoute(
          builder: (_) => ListScreen(
              state: widget.state, listId: fallback, focusAdd: true),
        ),
      );
    }
  }

  Future<void> _createList(String title, {List<String>? items}) async {
    final id = await widget.state.createList(title);
    if (items != null && items.isNotEmpty) {
      await widget.state.addQuickItems(id, items.join("\n"));
    }
    if (!mounted) return;
    final share = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text("« $title » créée"),
        content: const Text("Voulez-vous la partager avec d'autres membres ?"),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: Text(S.later)),
          FilledButton.icon(
              icon: const Icon(Icons.share),
              onPressed: () => Navigator.pop(context, true),
              label: Text(S.share)),
        ],
      ),
    );
    if (share == true && mounted) {
      await Navigator.push(
        context,
        MaterialPageRoute(
          builder: (_) => ShareScreen(state: widget.state, listId: id),
        ),
      );
    }
  }

  Future<void> _renameList(LocalList list) async {
    final title = await renameListDialog(context, list);
    if (title != null && title.trim().isNotEmpty) {
      await widget.state.renameList(list.id, title.trim());
    }
  }

  Future<void> _deleteList(LocalList list) async {
    if (await deleteListDialog(context, list)) {
      await widget.state.deleteList(list.id);
    }
  }

  Future<void> _pickColor(LocalList list) async {
    final choice = await pickListColorDialog(context);
    if (choice != list.color) {
      await widget.state.setListColor(list.id, choice);
    }
  }

  Future<void> _pickFolder(LocalList list) async {
    final folders = await _existingFolders();
    if (!mounted) return;
    final controller = TextEditingController(text: list.folder ?? "");
    final choice = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(S.folder),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: controller,
              autofocus: true,
              decoration: InputDecoration(hintText: S.folderName),
              onSubmitted: (v) => Navigator.pop(context, v),
            ),
            if (folders.isNotEmpty) ...[
              const SizedBox(height: 12),
              Wrap(
                spacing: 8,
                children: [
                  for (final f in folders)
                    ActionChip(
                      label: Text(f),
                      onPressed: () => Navigator.pop(context, f),
                    ),
                ],
              ),
            ],
          ],
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(context, ""),
              child: Text(S.none)),
          FilledButton(
              onPressed: () => Navigator.pop(context, controller.text),
              child: Text(S.ok)),
        ],
      ),
    );
    if (choice != null) {
      await widget.state.setListFolder(list.id,
          choice.trim().isEmpty ? null : choice.trim());
    }
  }

  Future<Set<String>> _existingFolders() async {
    final lists = await widget.state.db.visibleLists();
    return lists
        .map((l) => l.folder)
        .whereType<String>()
        .where((f) => f.isNotEmpty)
        .toSet();
  }

  /// Bouton ＋ de l'accueil : nouvelle tâche ou nouvelle liste.
  Future<void> _onAddPressed() async {
    final lists = await widget.state.db.visibleLists();
    if (!mounted) return;
    if (lists.isEmpty) {
      await _promptNewList();
      return;
    }
    final choice = await showModalBottomSheet<String>(
      context: context,
      builder: (context) => SafeArea(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          ListTile(
            leading: const Icon(Icons.add_task),
            title: Text(S.newTask),
            onTap: () => Navigator.pop(context, "task"),
          ),
          ListTile(
            leading: const Icon(Icons.playlist_add),
            title: Text(S.newList),
            onTap: () => Navigator.pop(context, "list"),
          ),
        ]),
      ),
    );
    if (!mounted) return;
    if (choice == "task") await _promptNewTask(lists);
    if (choice == "list") await _promptNewList();
  }

  /// Nouvelle tâche depuis l'accueil : libellé, liste cible, échéance.
  Future<void> _promptNewTask(List<LocalList> lists) async {
    final pinned = await widget.state.db.pinnedLists();
    if (!mounted) return;
    final initial = widget.state
        .addTargetAmong(lists, fallback: _lastTaskListId, pinned: pinned)!;
    final result = await showDialog<_NewTask>(
      context: context,
      builder: (_) => _NewTaskDialog(lists: lists, initialListId: initial),
    );
    if (result == null || result.text.trim().isEmpty) return;
    _lastTaskListId = result.listId;
    await widget.state
        .addQuickItems(result.listId, result.text,
            dueDate: result.due?.date, dueDay: result.due?.day);
  }

  Future<void> _promptNewList() async {
    final state = widget.state;
    if (state.featureTemplates) {
      final choice = await showDialog<_TemplateChoice>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text(S.newList),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              ListTile(
                leading: const Icon(Icons.edit_outlined),
                title: Text(S.emptyList),
                onTap: () =>
                    Navigator.pop(context, const _TemplateChoice.empty()),
              ),
              for (final entry in _templates.entries)
                ListTile(
                  leading: const Icon(Icons.content_copy),
                  title: Text(entry.key),
                  subtitle: Text(entry.value.take(3).join(", ")),
                  onTap: () => Navigator.pop(
                      context, _TemplateChoice.template(entry.key)),
                ),
            ],
          ),
        ),
      );
      if (choice == null) return;
      if (choice.isTemplate) {
        await _createList(choice.name, items: _templates[choice.name]);
        return;
      }
    }
    final title = await _promptTitle();
    if (title != null && title.trim().isNotEmpty) {
      await _createList(title.trim());
    }
  }

  Future<String?> _promptTitle() {
    _newList.clear();
    return showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(S.newList),
        content: TextField(
          controller: _newList,
          autofocus: true,
          onSubmitted: (v) => Navigator.pop(context, v),
          decoration: const InputDecoration(hintText: "Nom de la liste"),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(context), child: Text(S.cancel)),
          FilledButton(
              onPressed: () => Navigator.pop(context, _newList.text),
              child: Text(S.create)),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final state = widget.state;
    final scheme = Theme.of(context).colorScheme;
    // Badge « Mise à jour requise » (spec 2026-11-27) : résultat du check de
    // boot uniquement (MD-4) — null = aucune surface.
    final updateInfo = state.updateInfo;
    final badge = updateBadge(updateInfo);
    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.keyN, control: true):
            _promptNewList,
        const SingleActivator(LogicalKeyboardKey.keyF, control: true): () =>
            Navigator.push(context,
                MaterialPageRoute(builder: (_) => SearchScreen(state: state))),
        const SingleActivator(LogicalKeyboardKey.keyZ, control: true):
            state.undoLast,
      },
      child: Scaffold(
        appBar: AppBar(
          title: Text("Tapitask",
              maxLines: 1, overflow: TextOverflow.ellipsis,
              style: TextStyle(
                  color: scheme.onSurface, fontWeight: FontWeight.w600)),
          actions: [
            IconButton(
              icon: const Icon(Icons.checklist),
              tooltip: S.todoAllTooltip,
              onPressed: () => Navigator.pushNamed(context, "/todo"),
            ),
            IconButton(
              icon: const Icon(Icons.today_outlined),
              tooltip: S.today,
              onPressed: () => Navigator.pushNamed(context, "/today"),
            ),
            // MD-5 (spec 2026-11-27, mesuré 2026-12-07) : à 320 logiques,
            // badge + 7 actions (pire cas admin, 48 px chacune) →
            // RenderFlex overflow de 16 px. Correction 2026-12-08 (audit K3) :
            // le menu ⋮ n'existe QUE sous 560 px logiques ; au-delà, search
            // et calendar restent des icônes directes (ergonomie bureau).
            if (MediaQuery.of(context).size.width >= 560) ...[
              IconButton(
                icon: const Icon(Icons.calendar_month_outlined),
                tooltip: S.calendar,
                onPressed: () => Navigator.pushNamed(context, "/calendar"),
              ),
              IconButton(
                icon: const Icon(Icons.search),
                tooltip: S.search,
                onPressed: () => Navigator.push(
                    context,
                    MaterialPageRoute(
                        builder: (_) => SearchScreen(state: state))),
              ),
            ] else
              PopupMenuButton<String>(
                icon: const Icon(Icons.more_vert),
                tooltip: S.moreActions,
                onSelected: (action) {
                  switch (action) {
                    case "calendar":
                      Navigator.pushNamed(context, "/calendar");
                      break;
                    case "search":
                      Navigator.push(
                          context,
                          MaterialPageRoute(
                              builder: (_) => SearchScreen(state: state)));
                      break;
                  }
                },
                itemBuilder: (context) => [
                  PopupMenuItem(
                    value: "calendar",
                    child: Row(children: [
                      Icon(Icons.calendar_month_outlined),
                      SizedBox(width: 12),
                      Flexible(
                          child: Text(S.calendar,
                              maxLines: 1, overflow: TextOverflow.ellipsis)),
                    ]),
                  ),
                  PopupMenuItem(
                    value: "search",
                    child: Row(children: [
                      Icon(Icons.search),
                      SizedBox(width: 12),
                      Flexible(
                          child: Text(S.search,
                              maxLines: 1, overflow: TextOverflow.ellipsis)),
                    ]),
                  ),
                ],
              ),
            if (widget.state.isAdmin)
              IconButton(
                icon: const Icon(Icons.admin_panel_settings),
                tooltip: S.administration,
                onPressed: () => Navigator.push(
                  context,
                  MaterialPageRoute(
                      builder: (_) => AdminScreen(state: widget.state)),
                ),
              ),
            // Badge « Mise à jour requise » (MD-1/AM-5) : AVANT settings,
            // APRÈS [admin].
            if (badge != null && updateInfo != null)
              _updateBadgeAction(updateInfo, badge),
            IconButton(
              icon: const Icon(Icons.settings_outlined),
              tooltip: S.settings,
              onPressed: () => Navigator.pushNamed(context, "/settings"),
            ),
          ],
        ),
        body: StreamBuilder<List<LocalList>>(
          stream: _listsStream,
          initialData: const [],
          builder: (context, snapshot) {
            final lists = snapshot.data ?? [];
            if (lists.isEmpty) {
              return Center(
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Icon(Icons.checklist_rounded,
                        size: 64, color: scheme.outline),
                    const SizedBox(height: 12),
                    Text("Aucune liste",
                        style: TextStyle(color: scheme.outline)),
                    const SizedBox(height: 4),
                    Text(S.createOneBelow,
                        style:
                            TextStyle(color: scheme.outline, fontSize: 12)),
                  ],
                ),
              );
            }
            if (state.featureFolders) {
              return _folderListView(lists);
            }
            return _listView("Vos listes", lists);
          },
        ),
        floatingActionButton: FloatingActionButton.extended(
          icon: const Icon(Icons.add),
          label: Text(S.add),
          onPressed: _onAddPressed,
        ),
      ),
    );
  }

  /// Badge « Mise à jour requise » (spec 2026-11-27, MD-1/MD-2) : icône +
  /// tooltip tapable (même pattern que les aides des réglages : Tooltip +
  /// InkWell — hover desktop = tooltip, tap = action). Le tap ouvre
  /// l'UpdateDialog EXISTANT en mode legacy (AM-2 : onDownload null, jamais
  /// en proposition — pas de conflit avec le flux du lot D).
  Widget _updateBadgeAction(UpdateInfo info, UpdateBadge badge) => Tooltip(
        message: badge.lines.join("\n"),
        preferBelow: false,
        child: InkWell(
          onTap: () => showDialog<void>(
            context: context,
            builder: (_) => UpdateDialog(info: info),
          ),
          child: SizedBox(
            width: 48,
            height: 48,
            child: Center(child: Icon(badge.icon, size: 24)),
          ),
        ),
      );

  Widget _folderListView(List<LocalList> lists) {
    final children = <Widget>[];
    final noFolder = lists.where((l) => (l.folder ?? "").isEmpty).toList();
    children.addAll(_folderSection("Vos listes", noFolder, isDefault: true));
    for (final folder in _existingFoldersSync(lists)) {
      final inFolder = lists.where((l) => l.folder == folder).toList();
      children.addAll(_folderSection(folder, inFolder));
    }
    return ListView(
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 96),
      children: children,
    );
  }

  /// A folder section: a drop target (drag a list card onto it) + its cards.
  List<Widget> _folderSection(String folder, List<LocalList> inFolder,
      {bool isDefault = false}) {
    final scheme = Theme.of(context).colorScheme;
    return [
      DragTarget<LocalList>(
        onWillAcceptWithDetails: (details) => details.data.folder != folder,
        onAcceptWithDetails: (details) => widget.state
            .setListFolder(details.data.id, isDefault ? null : folder),
        builder: (context, candidates, rejected) {
          final highlighted = candidates.isNotEmpty;
          return Container(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
            decoration: BoxDecoration(
              color: highlighted
                  ? scheme.primaryContainer
                  : Colors.transparent,
              borderRadius: BorderRadius.circular(8),
            ),
            child: Row(children: [
              Icon(isDefault ? Icons.list_rounded : Icons.folder_outlined,
                  size: 16, color: scheme.outline),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  isDefault ? "Vos listes" : folder,
                  style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      color: scheme.outline),
                ),
              ),
              Text("${inFolder.length}",
                  style: TextStyle(fontSize: 12, color: scheme.outline)),
              if (!isDefault) ...[
                const SizedBox(width: 8),
                InkWell(
                  onTap: () => _shareFolder(folder, inFolder),
                  child: Icon(Icons.share, size: 16, color: scheme.outline),
                ),
              ],
            ]),
          );
        },
      ),
      ...inFolder.map((list) => Draggable<LocalList>(
            data: list,
            feedback: SizedBox(
              width: 220,
              child: Card(
                child: Padding(
                  padding: const EdgeInsets.all(8),
                  child: Text(list.title),
                ),
              ),
            ),
            childWhenDragging: Opacity(opacity: 0.4, child: _listCard(list)),
            child: _listCard(list),
          )),
    ];
  }

  /// Share every list of a folder with a member (roles apply per list).
  Future<void> _shareFolder(String folder, List<LocalList> lists) async {
    final controller = TextEditingController();
    final result = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(S.shareFolderOf(folder)),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
                "La personne sera ajoutée à ${lists.length} liste(s) du dossier."),
            const SizedBox(height: 8),
            TextField(
              controller: controller,
              decoration:
                  InputDecoration(labelText: S.memberEmail),
              keyboardType: TextInputType.emailAddress,
            ),
          ],
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(context),
              child: Text(S.cancel)),
          FilledButton(
              onPressed: () => Navigator.pop(context, controller.text),
              child: Text(S.share)),
        ],
      ),
    );
    if (result == null || result.trim().isEmpty) return;
    final state = widget.state;
    var ok = 0;
    for (final list in lists) {
      try {
        await state.api
            .post("/lists/${list.id}/members", {"email": result.trim()});
        ok++;
      } catch (e) {
        debugPrint("tapitask: share list failed: $e");
      }
    }
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text(
              "$ok / ${lists.length} liste(s) partagées avec ${result.trim()}")));
    }
  }

  Iterable<String> _existingFoldersSync(List<LocalList> lists) sync* {
    final seen = <String>{};
    for (final l in lists) {
      final f = l.folder ?? "";
      if (f.isNotEmpty && seen.add(f)) yield f;
    }
  }

  Widget _listView(String header, List<LocalList> lists) {
    return ListView(
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 96),
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(4, 4, 4, 4),
          child: Text(header,
              style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  color: Theme.of(context).colorScheme.outline)),
        ),
        ...lists.map((list) => _listCard(list)),
      ],
    );
  }

  Widget _listCard(LocalList list) {
    final state = widget.state;
    final scheme = Theme.of(context).colorScheme;
    return Card(
      elevation: 0,
      margin: const EdgeInsets.symmetric(vertical: 4),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: BorderSide(
            color: parseColor(list.color) ?? scheme.outlineVariant,
            width: parseColor(list.color) != null ? 1.5 : 1),
      ),
      child: Column(
        children: [
      ListTile(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
        leading: Container(
          width: 12,
          height: 12,
          margin: const EdgeInsets.only(right: 4),
          decoration: BoxDecoration(
            color: parseColor(list.color) ?? scheme.outline,
            shape: BoxShape.circle,
          ),
        ),
        title: Row(children: [
          if (state.defaultListId == list.id)
            Padding(
              padding: const EdgeInsets.only(right: 4),
              child: Tooltip(
                message: S.defaultList,
                child: Icon(Icons.star, size: 14, color: scheme.primary),
              ),
            ),
          if (list.pinned)
            Padding(
              padding: const EdgeInsets.only(right: 4),
              child: Icon(Icons.push_pin,
                  size: 14,
                  color: Theme.of(context).colorScheme.primary),
            ),
          // Sync state at a glance: local-only lists are flagged.
          Padding(
            padding: const EdgeInsets.only(right: 4),
            child: Icon(
                list.localOnly
                    ? Icons.cloud_off_outlined
                    : Icons.cloud_done_outlined,
                size: 14,
                color: list.localOnly
                    ? Theme.of(context).colorScheme.outline
                    : Theme.of(context).colorScheme.primary),
          ),
          Flexible(
              child: Text(list.title,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontWeight: FontWeight.w500))),
        ]),
        trailing: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            // Collapse the inline items (shown by default).
            IconButton(
              visualDensity: VisualDensity.compact,
              icon: Icon(
                  _collapsed.contains(list.id)
                      ? Icons.expand_more
                      : Icons.expand_less,
                  size: 20),
              onPressed: () => setState(() {
                _collapsed.contains(list.id)
                    ? _collapsed.remove(list.id)
                    : _collapsed.add(list.id);
              }),
            ),
            PopupMenuButton<String>(
          onSelected: (action) {
            switch (action) {
              case "pin":
                state.pinList(list.id, !list.pinned);
                break;
              case "default":
                state.setDefaultList(
                    state.defaultListId == list.id ? null : list.id);
                break;
              case "rename":
                _renameList(list);
                break;
              case "color":
                _pickColor(list);
                break;
              case "folder":
                _pickFolder(list);
                break;
              case "duplicate":
                state.duplicateList(list.id);
                break;
              case "sync":
                state.setListLocalOnly(list.id, !list.localOnly);
                break;
              case "share":
                Navigator.push(
                  context,
                  MaterialPageRoute(
                    builder: (_) =>
                        ShareScreen(state: widget.state, listId: list.id),
                  ),
                );
                break;
              case "delete":
                _deleteList(list);
                break;
            }
          },
          itemBuilder: (context) => [
            PopupMenuItem(
              value: "pin",
              child: Row(children: [
                Icon(list.pinned ? Icons.push_pin_outlined : Icons.push_pin),
                const SizedBox(width: 12),
                Text(list.pinned ? S.unpin : S.pin),
              ]),
            ),
            PopupMenuItem(
              value: "default",
              child: Row(children: [
                Icon(state.defaultListId == list.id
                    ? Icons.star
                    : Icons.star_border),
                const SizedBox(width: 12),
                Flexible(
                  child: Text(state.defaultListId == list.id
                      ? S.unsetDefaultList
                      : S.setDefaultList),
                ),
              ]),
            ),
            PopupMenuItem(
              value: "rename",
              child: Row(children: [
                Icon(Icons.drive_file_rename_outline),
                SizedBox(width: 12),
                Text(S.rename),
              ]),
            ),
            PopupMenuItem(
              value: "color",
              child: Row(children: [
                Icon(Icons.palette_outlined,
                    color: parseColor(list.color)),
                const SizedBox(width: 12),
                Text(S.color),
              ]),
            ),
            if (state.featureFolders)
              PopupMenuItem(
                value: "folder",
                child: Row(children: [
                  Icon(Icons.folder_outlined),
                  SizedBox(width: 12),
                  Text(S.folderEllipsis),
                ]),
              ),
            PopupMenuItem(
              value: "duplicate",
              child: Row(children: [
                Icon(Icons.content_copy),
                SizedBox(width: 12),
                Text(S.duplicate),
              ]),
            ),
            PopupMenuItem(
              value: "sync",
              child: Row(children: [
                Icon(list.localOnly
                    ? Icons.cloud_off_outlined
                    : Icons.cloud_done_outlined),
                const SizedBox(width: 12),
                Text(list.localOnly
                    ? "Activer la synchro"
                    : "Local uniquement"),
              ]),
            ),
            PopupMenuItem(
              value: "share",
              child: Row(children: [
                Icon(Icons.share),
                SizedBox(width: 12),
                Text(S.share),
              ]),
            ),
            PopupMenuItem(
              value: "delete",
              child: Row(children: [
                Icon(Icons.delete_outline),
                SizedBox(width: 12),
                Text(S.delete),
              ]),
            ),
          ],
            ),
          ],
        ),
        onTap: () =>
            Navigator.pushNamed(context, "/list", arguments: list.id),
      ),
          if (!_collapsed.contains(list.id)) _itemsPreview(list),
        ],
      ),
    );
  }

  /// Inline unchecked items on the home card (checkable directly).
  Widget _itemsPreview(LocalList list) {
    final state = widget.state;
    final scheme = Theme.of(context).colorScheme;
    return FutureBuilder<List<LocalItem>>(
      future: state.db.uncheckedItemsOf(list.id),
      builder: (context, snapshot) {
        final items = snapshot.data ?? const [];
        if (items.isEmpty) return const SizedBox.shrink();
        final shown = items.take(3).toList();
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Divider(
                height: 1,
                indent: 16,
                endIndent: 16,
                color: scheme.outlineVariant.withValues(alpha: 0.5)),
            for (final item in shown)
              InkWell(
                onTap: () => showTaskDetails(context, state, item),
                child: Padding(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 16, vertical: 5),
                  child: Row(
                    children: [
                      Checkbox(
                        value: item.done,
                        semanticLabel: item.label,
                        visualDensity: VisualDensity.compact,
                        onChanged: (value) => state.toggleItem(item.id, value == true),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Flexible(
                                  child: Text(item.label,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style:
                                          const TextStyle(fontSize: 13.5))),
                              if (state.dueSuffix(item)
                                  case final badge? when badge.isNotEmpty)
                                ...[
                                  const SizedBox(width: 8),
                                  Text(badge,
                                      style: TextStyle(
                                          fontSize: 11.5,
                                          color: scheme.outline)),
                                ],
                            ],
                          )),
                    ],
                  ),
                ),
              ),
            if (items.length > 3)
              Padding(
                padding:
                    const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
                child: Text("+${items.length - 3}",
                    style: TextStyle(fontSize: 12, color: scheme.outline)),
              ),
          ],
        );
      },
    );
  }
}

class _TemplateChoice {
  final String name;
  final bool isTemplate;
  const _TemplateChoice.empty() : name = "", isTemplate = false;
  const _TemplateChoice.template(this.name) : isTemplate = true;
}

/// Résultat du dialogue « Nouvelle tâche ».
class _NewTask {
  final String text;
  final String listId;
  final DueChoice? due;
  const _NewTask(this.text, this.listId, this.due);
}

/// Dialogue « Nouvelle tâche » : libellé (1 ligne = 1 tâche), liste cible
/// et échéance. Possède son contrôleur (libéré après l'animation de sortie).
class _NewTaskDialog extends StatefulWidget {
  final List<LocalList> lists;
  final String initialListId;
  const _NewTaskDialog({required this.lists, required this.initialListId});

  @override
  State<_NewTaskDialog> createState() => _NewTaskDialogState();
}

class _NewTaskDialogState extends State<_NewTaskDialog> {
  final _text = TextEditingController();
  late String _listId = widget.initialListId;
  DueChoice? _due;

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  Future<void> _pickDue() async {
    final first = _text.text.trim().split("\n").first;
    final choice =
        await chooseDueDate(context, first.isEmpty ? S.newTask : first, _due?.date,
            allDay: _due?.allDay ?? true);
    if (choice != null && mounted) setState(() => _due = choice.date == null ? null : choice);
  }

  void _submit() =>
      Navigator.pop(context, _NewTask(_text.text, _listId, _due));

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return AlertDialog(
      title: Text(S.newTask),
      content: SizedBox(
        width: 400,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              TextField(
                controller: _text,
                autofocus: true,
                minLines: 1,
                maxLines: 4,
                textInputAction: TextInputAction.newline,
                decoration: InputDecoration(hintText: S.newTaskHint),
              ),
              const SizedBox(height: 16),
              DropdownButtonFormField<String>(
                initialValue: _listId,
                isExpanded: true,
                decoration: InputDecoration(
                  labelText: S.listTitleFallback,
                  prefixIcon: const Icon(Icons.list_alt_outlined),
                  isDense: true,
                ),
                items: [
                  for (final l in widget.lists)
                    DropdownMenuItem(
                      value: l.id,
                      child: Text(l.title,
                          maxLines: 1, overflow: TextOverflow.ellipsis),
                    ),
                ],
                onChanged: (v) {
                  if (v != null) setState(() => _listId = v);
                },
              ),
              const SizedBox(height: 12),
              InputChip(
                avatar: Icon(_due == null ? Icons.event_outlined : Icons.event,
                    size: 18,
                    color: _due == null ? scheme.outline : scheme.primary),
                label: Text(_due == null ? S.setDueDate : dueLabel(_due!.date!,
                    withTime: true, allDay: _due!.allDay)),
                onPressed: _pickDue,
                onDeleted: _due == null ? null : () => setState(() => _due = null),
              ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
            onPressed: () => Navigator.pop(context), child: Text(S.cancel)),
        FilledButton(onPressed: _submit, child: Text(S.add)),
      ],
    );
  }
}
