import "package:flutter/foundation.dart";
import "package:material_ui/material_ui.dart";
import "package:url_launcher/url_launcher.dart";

import "../data/update_service.dart";
import "../l10n/s.dart";
import "../platform/update_opener_web.dart"
    if (dart.library.io) "../platform/update_opener_stub.dart";

/// Dialog compact « Mises à jour » (spec §B.4).
/// - « App {appVersion} » + (si dispo) « {latest} disponible — {notes} »
///   + bouton « Mettre à jour » (Windows §B.5 / Android §B.6).
/// - Mode legacy : bouton « Ouvrir la page release » sur TOUTES les
///   plateformes hors web (AM-3, spec 2026-11-27 v2 : url_launcher ; le
///   chemin web garde le lien openReleasePage).
/// - « Serveur {serverVersion} » + (si requis) « mise à jour serveur
///   requise » (texte, pas d'action : le serveur se met à jour sur l'infra).
///
/// 1.2 (prod3) : StatefulWidget — le dialog est la source UNIQUE de l'état
/// de téléchargement (`_updating`) et d'erreur (`_error`). Avant, `updating`
/// était capturé à la construction de la route : le setState du parent ne
/// reconstruisait pas le dialog → pas de spinner, bouton non désactivé,
/// erreur jamais affichée.
class UpdateDialog extends StatefulWidget {
  final UpdateInfo info;
  /// Fenêtre du téléchargement/dépatch (Windows §B.5 / Android §B.6).
  final Future<void> Function()? onUpdate;
  /// Spec 2026-12-06 §6 état 1 : mode PROPOSITION — « Télécharger » lance
  /// le téléchargement en arrière-plan ([onDownload], le dialog se ferme,
  /// l'app reste utilisable) ; « Plus tard » reporte ([onLater], re-proposé
  /// au prochain lancement). Null = mode legacy « Mises à jour » (réglages).
  final VoidCallback? onDownload;
  final VoidCallback? onLater;
  const UpdateDialog(
      {super.key,
      required this.info,
      this.onUpdate,
      this.onDownload,
      this.onLater});

  @override
  State<UpdateDialog> createState() => _UpdateDialogState();
}

class _UpdateDialogState extends State<UpdateDialog> {
  bool _updating = false;
  String? _error;
  bool _showNotes = false;

  Future<void> _runUpdate() async {
    final update = widget.onUpdate;
    if (update == null || _updating) return;
    setState(() {
      _updating = true;
      _error = null;
    });
    try {
      await update();
    } catch (e) {
      // L'ancienne version reste intacte ; l'erreur s'affiche DANS le
      // dialog (le parent n'a plus d'état à pousser).
      if (mounted) setState(() => _error = e.toString());
    } finally {
      if (mounted) setState(() => _updating = false);
    }
  }

  /// État 1 (maquette 2026-12-06) : « Tapitask X est disponible » + trois
  /// choix — Télécharger (arrière-plan), Voir les notes (déplie les notes
  /// de la release), Plus tard (re-proposé au prochain lancement).
  Widget _buildProposal(BuildContext context) {
    final info = widget.info;
    return AlertDialog(
      title: Text(S.updateAvailableTitle(info.latest)),
      content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(S.updateDownloadBg),
            if (_showNotes && info.notes.isNotEmpty) ...[
              const SizedBox(height: 8),
              Text(info.notes),
            ],
          ]),
      actions: [
        TextButton(
            onPressed: () {
              widget.onLater?.call();
              Navigator.pop(context);
            },
            child: Text(S.later)),
        if (info.notes.isNotEmpty)
          TextButton(
              onPressed: () => setState(() => _showNotes = !_showNotes),
              child: Text(S.seeNotes)),
        FilledButton(
            onPressed: () {
              widget.onDownload!();
              Navigator.pop(context);
            },
            child: Text(S.download)),
      ],
    );
  }

  /// AM-3 (spec 2026-11-27 v2) : « Ouvrir la page release » en mode legacy,
  /// hors web (le chemin web garde [openReleasePage]). Échec de launchUrl
  /// (schéma non géré, retour false ou exception) → texte d'erreur dans le
  /// dialog via le champ [_error] existant.
  Future<void> _openReleasePage() async {
    try {
      final ok = await launchUrl(Uri.parse(kReleasePageUrl),
          mode: LaunchMode.externalApplication);
      if (!ok && mounted) setState(() => _error = kReleasePageUrl);
    } catch (e) {
      if (mounted) setState(() => _error = "$e");
    }
  }

  @override
  Widget build(BuildContext context) {
    // Spec 2026-12-06 §6 état 1 : mode proposition (boot).
    if (widget.onDownload != null) return _buildProposal(context);
    return AlertDialog(
      title: Text(S.updates),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text("App ${widget.info.clientCurrent}"),
          if (widget.info.clientAvailable) ...[
            Text("${widget.info.latest} ${S.updateAvailable}"),
            if (widget.info.notes.isNotEmpty) Text(widget.info.notes),
          ],
          // Section serveur : seulement quand une version latest est connue
          // (neutre = aucune des deux parties évaluées à afficher).
          if (widget.info.latest.isNotEmpty) ...[
            Text("${S.serverLabel} ${widget.info.serverVersion ?? "—"}"),
            if (widget.info.serverRequired) Text(S.serverUpdateRequired),
          ],
          if (_error != null) ...[
            const SizedBox(height: 8),
            Text("${S.updateError} : $_error",
                style: const TextStyle(color: Colors.red)),
          ],
        ],
      ),
      actions: [
        // AM-3 (spec 2026-11-27 v2) : ordre legacy = [Mettre à jour si
        // clientAvailable non-web] [Ouvrir la page release] [Fermer].
        // Le mode proposition (ci-dessus) est inchangé.
        if (!kIsWeb && widget.info.clientAvailable)
          // C1.5 : bouton désactivé + spinner pendant le téléchargement.
          TextButton(
              onPressed: _updating ? null : _runUpdate,
              child: _updating
                  ? const SizedBox(
                      width: 16, height: 16,
                      child: CircularProgressIndicator(strokeWidth: 2))
                  : Text(S.updateButton)),
        if (kIsWeb)
          // Chemin web : inchangé (MD-3 — openReleasePage, pas d'installer).
          GestureDetector(
            onTap: () => openReleasePage(kReleasePageUrl),
            child: Text(
              S.openRelease,
              style: const TextStyle(
                  color: Colors.blue,
                  decoration: TextDecoration.underline),
            ),
          )
        else
          TextButton(
              onPressed: _openReleasePage, child: Text(S.openRelease)),
        TextButton(
            onPressed: () => Navigator.pop(context), child: Text(S.close)),
      ],
    );
  }
}
