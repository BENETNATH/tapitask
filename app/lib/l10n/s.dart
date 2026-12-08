/// Tapitask — chaînes UI centralisées.
///
/// Toutes les chaînes visibles passent par cette classe : ajouter une
/// langue = ajouter une map (ex. `_en`) et renseigner `locale`.
/// Les écrans n'utilisent JAMAIS de littéral en dur.
library;

class S {
  /// Langue courante ("fr" par défaut). Brancher sur un réglage
  /// utilisateur synchronisé le jour où une 2e langue arrive.
  static String locale = "fr";

  static const _fr = <String, String>{
    // --- générique ---
    "ok": "OK",
    "cancel": "Annuler",
    "apply": "Appliquer",
    "close": "Fermer",
    "add": "Ajouter",
    "create": "Créer",
    "delete": "Supprimer",
    "rename": "Renommer",
    "share": "Partager",
    // --- import/export (spec 2026-11-25, D-7) ---
    "importExport": "Exporter / Importer",
    "exportJson": "Exporter en JSON",
    "exportMarkdown": "Exporter en Markdown",
    "exportCsv": "Exporter en CSV",
    "importFile": "Importer un fichier…",
    "importFileHint": "JSON (export Tapitask) ou Markdown (Obsidian)",
    "exportAllJson": "Tout exporter (JSON)",
    "exportAllCsv": "Tout exporter (CSV)",
    "exportedOk": "Export réussi",
    "importedOk": "Import réussi",
    "exportFailed": "Échec de l'export",
    "importFailed": "Échec de l'import",
    "later": "Plus tard",
    "none": "Aucun",
    "remove": "Retirer",
    "today": "Aujourd'hui",
    "tomorrow": "Demain",
    "todayLabel": "aujourd'hui",
    "tomorrowLabel": "demain",
    "dayAfterTomorrow": "après-demain",
    "yesterdayOverdue": "hier (en retard)",
    "inAWeek": "Dans une semaine",
    "chooseDate": "Choisir une date…",
    "overdueSuffix": "  •  en retard",
    // --- navigation / écrans ---
    "settings": "Réglages",
    "account": "Compte",
    "accountAndServer": "Compte & serveur",
    "administration": "Administration",
    "todoAll": "À faire",
    "todoAllTooltip": "À faire : tous les items non cochés",
    "newList": "Nouvelle liste",
    "newTask": "Nouvelle tâche",
    "setDefaultList": "Liste par défaut (cet appareil)",
    "unsetDefaultList": "Ne plus être la liste par défaut",
    "defaultList": "Liste par défaut sur cet appareil",
    "newTaskHint": "Que faut-il faire ? (1 ligne = 1 tâche)",
    "emptyList": "Liste vide",
    "listTitleFallback": "Liste",
    "createOneBelow": "Créez-en une avec le bouton ci-dessous",
    // --- badge « mise à jour » (spec 2026-11-27, MD-5 : menu ⋮) ---
    "moreActions": "Plus d'actions",
    "search": "Rechercher (Ctrl+F)",
    "searchHint": "Rechercher dans toutes les listes…",
    "searchMinChars": "Tape au moins 2 caractères…",
    "noResult": "Aucun résultat",
    // --- connexion ---
    "login": "Se connecter",
    "createAccount": "Créer un compte",
    "haveAccount": "J'ai déjà un compte",
    "serverUrl": "URL du serveur",
    "email": "Email",
    "password": "Mot de passe",
    "newPassword": "Nouveau mot de passe",
    "totpCode": "Code 2FA (si activé)",
    "haveInviteCode": "J'ai un code d'invitation",
    "pasteCode": "Collez le code reçu",
    "codeFromEmail": "Code reçu par email",
    "verifyEmail": "Vérifier mon email",
    "emailVerified": "Email vérifié — tu peux te connecter ✔",
    "emailVerificationSent":
        "Un email de vérification a été envoyé — utilise « Vérifier mon email ».",
    "emailOptional": "facultatif",
    "notConfigured": "Non configuré",
    "insecureServer": "Connexion non chiffrée — le serveur est en http://",
    "insecureServerTitle": "Connexion non chiffrée",
    "insecureServerBody":
        "Le serveur utilise http:// : le mot de passe et les données voyagent en clair. Continuer quand même ?",
    // --- listes / items ---
    "nothingToDo": "Rien à faire",
    "nothingToDoAdd": "Rien à faire — ajoutez un item !",
    "nothingToday": "Rien de prévu aujourd'hui",
    "allDone": "Tout est fait !",
    "addSubtask": "Ajouter une sous-tâche",
    "subtask": "Sous-tâche",
    "subtaskHint": "Sous-tâche… (multi-lignes = multi-items)",
    "setDueDate": "Définir une échéance",
    "editDueDate": "Modifier l'échéance",
    "dueDate": "Échéance",
    "removeDueDate": "Retirer l'échéance",
    "itemActions": "Actions de l'item",
    "sendToGoogleTasks": "Envoyer vers Google Tasks",
    "sendOpenToGoogleTasks": "Envoyer les tâches à faire vers Google Tasks",
    "googleTasksSend": "Envoyer",
    "googleTasksLoading": "Chargement des listes Google Tasks…",
    "googleTasksChooseList": "Choisir une liste Google Tasks",
    "googleTasksTimeNote": "Heure dans Tapitask",
    "importGoogleTasks": "Importer depuis Google Tasks",
    "googleTasksImport": "Importer",
    "googleTasksImportFailed": "Impossible d’importer les tâches Google Tasks.",
    "showCompletedTasks": "Afficher les tâches terminées",
    "completedTasks": "Tâches terminées",
    "undo": "Annuler",
    "calendar": "Calendrier",
    "calendarView": "Vue du calendrier",
    "calendarDay": "1 jour",
    "calendarWeek": "Semaine",
    "calendarMonth": "Mois",
    "calendarPlanned": "Planifiées",
    "calendarEmpty": "Aucune tâche dans cette période",
    "calendarPrevious": "Période précédente",
    "calendarNext": "Période suivante",
    "calendarChooseDate": "Aller à une date",
    "hideCompletedTasks": "Masquer les tâches terminées",
    "addTime": "Ajouter une heure",
    "editTime": "Modifier l’heure",
    "allDay": "Toute la journée",
    "taskCompleted": "Terminée",
    "taskOpen": "À faire",
    "taskNotesHint": "Ajouter du texte ou coller un lien",
    "saveTaskDetails": "Enregistrer",
    "linkFailed": "Impossible d’ouvrir ce lien.",
    "googleTasksAccessCancelled": "L’accès à Google Tasks n’a pas été accordé.",
    "googleTasksAccessFailed": "Impossible d’obtenir l’accès à Google Tasks.",
    "googleTasksListFailed": "Impossible de charger les listes Google Tasks.",
    "googleTasksNoLists": "Aucune liste Google Tasks disponible.",
    "note": "Note",
    "noRepeat": "Sans répétition",
    "addButton": "＋ Ajouter",
    "deleteAction": "Supprimer",
    "openAction": "Ouvrir",
    "daily": "Quotidien",
    "weekly": "Hebdomadaire",
    "monthly": "Mensuel",
    "cleanDone": "Nettoyer les items cochés",
    "cleanDoneConfirm": "Nettoyer les cochés ?",
    "cleanDoneBody": "Les items cochés seront archivés (suppression douce).",
    "clean": "Nettoyer",
    "renameList": "Renommer la liste",
    "listColor": "Couleur de la liste",
    "color": "Couleur…",
    "duplicate": "Dupliquer",
    "deleteListBody": "La liste sera supprimée pour tous les membres. Cette action est définitive.",
    // --- dossiers ---
    "folders": "Dossiers",
    "folder": "Dossier",
    "folderEllipsis": "Dossier…",
    "folderName": "Nom du dossier",
    "shareFolder": "Partager le dossier",
    // --- partage ---
    "shareList": "Partager la liste",
    "noMembers": "Aucun membre partagé pour l'instant.",
    "memberEmail": "Email du membre",
    "addMember": "Ajouter le membre",
    "inviteCode": "Code d'invitation",
    "generateCode": "Générer un code",
    "generateCodeHelp": "Génère un code valable 48h. La personne le colle dans son app (écran de connexion → « J'ai un code d'invitation »).",
    "codeCopied": "Code copié",
    "listAdded": "Liste partagée ajoutée ✔",
    "roleOwner": "propriétaire",
    "roleEditor": "editor",
    "roleViewer": "viewer",
    // --- réglages ---
    "features": "Fonctionnalités",
    "alerts": "Alertes",
    "alertsHelp": "Notification pour les items dus aujourd'hui",
    "templates": "Modèles",
    "templatesHelp": "Modèles de listes prêtes à l'emploi",
    "visibleActions": "Actions visibles sur les items",
    "visibleActionsHelp": "Icônes échéance/actions sur chaque item ; sinon appui long",
    "hideDoneApp": "Cacher les items cochés",
    "hideDoneAppHelp": "La liste de l'application n'affiche plus les items cochés. Indépendant du réglage Volet & widget.",
    "dueKeywords": "Mots-clés d'échéance",
    "addKeyword": "Ajouter un mot-clé…",
    "newKeyword": "Nouveau mot-clé d'échéance",
    "keywordLabel": "Mot-clé (ex. j+7, réunion, next week)",
    "compact": "Volet & widget",
    "compactDue": "Échéances affichées",
    "compactDueHelp": "Badge d'échéance sur les items du volet",
    "hideDone": "Cacher les items cochés",
    "hideDoneHelp": "Le volet et le widget n'affichent plus les items cochés. Les items cochés restent dans la liste (voir dans l'app)",
    "notifications": "Notifications",
    "inApp": "Dans l'application",
    "byEmail": "Par email",
    "byEmailHelp": "Invitations, partages de listes (envoyés par le serveur)",
    "syncSection": "Synchronisation",
    "syncDelay": "Délai de synchronisation",
    "updates": "Mises à jour",
    "updateAvailable": "disponible",
    "updateButton": "Mettre à jour",
    "serverLabel": "Serveur",
    "serverUpdateRequired": "mise à jour serveur requise",
    "openRelease": "Ouvrir le release",
    "updateError": "Mise à jour échouée",
    // --- indicateur tray/flyout (spec 2026-12-08) : titres de la ligne
    // de tête du volet (les sous-lignes sont paramétrées plus bas).
    "flyoutUpdateClient": "Mise à jour client dispo :",
    "flyoutUpdateServer": "Mise à jour serveur dispo :",
    // --- mise à jour au démarrage (spec 2026-12-06 §6-§10) ---
    "updateDownloadBg":
        "La mise à jour se télécharge en arrière-plan. Vous pouvez continuer à travailler.",
    "seeNotes": "Voir les notes",
    "download": "Télécharger",
    "downloading": "Téléchargement…",
    "updateReady": "Mise à jour prête",
    "readyBody":
        "L'installation prend quelques secondes. L'application redémarre ensuite toute seule.",
    "readySaved": "Vos modifications sont enregistrées avant le redémarrage.",
    "restartNow": "Redémarrer maintenant",
    "downloadFailedTitle": "La mise à jour n'a pas pu être téléchargée",
    "downloadFailedNext": "Une nouvelle tentative aura lieu au prochain lancement.",
    "retry": "Réessayer",
    "installingBody":
        "Ne fermez pas cette fenêtre. L'application redémarre toute seule.",
    "appearance": "Apparence",
    "theme": "Thème",
    "themeSystem": "Système",
    "themeLight": "Clair",
    "themeDark": "Sombre",
    "every30s": "Toutes les 30 s (défaut)",
    "every30sShort": "Toutes les 30 s",
    "every10s": "Toutes les 10 s",
    "everyMinute": "Chaque minute",
    "every5min": "Toutes les 5 min",
    "pollOff": "Désactivé (temps réel uniquement)",
    // --- volet tray ---
    "quickPanel": "Volet rapide",
    "quit": "Quitter",
    "openApp": "Ouvrir l'application",
    "pin": "Épingler",
    "unpin": "Détacher",
    "openAppBtn": "Bouton « Ouvrir l'app » du volet",
    "startHidden": "Démarrer dans la barre des tâches",
    "pinListsHelp": "Épinglez des listes dans l'application pour les voir ici.",
    "prevList": "Liste précédente",
    "nextList": "Liste suivante",
    "switchList": "Changer de liste",
    // --- admin ---
    "admin": "admin",
    "promoteAdmin": "Promouvoir admin",
    "demoteAdmin": "Retirer le rôle admin",
    "activate": "Réactiver",
    "deactivate": "Désactiver",
    "active": "actif",
    "disabled": "désactivé",
    "resetPassword": "Réinitialiser le mot de passe",
    // --- changement d'email ---
    "changeEmail": "Changer d'email",
    "newEmail": "Nouvel email",
    "currentPassword": "Mot de passe actuel",
    "emailChangePending": "Changement en attente — collez le code reçu",
    "invalidCode": "Code invalide",
    "passwordOrTotpInvalid": "Mot de passe ou code 2FA incorrect",
    "emailAlreadyUsed": "Cet email est déjà utilisé",
    "emailVerifyUnavailable": "Vérification email indisponible sur ce serveur",
    // --- changement de mot de passe (spec 2026-12-07) ---
    "changePassword": "Changer le mot de passe",
    "confirmPassword": "Confirmer le nouveau mot de passe",
    "passwordMismatch": "Les deux mots de passe ne correspondent pas",
    "currentPasswordWrong": "Mot de passe actuel incorrect",
    "newPasswordInvalid":
        "Nouveau mot de passe invalide — 10 à 128 caractères, différent de l'actuel",
    "passwordChanged": "Mot de passe changé",
    // --- récurrence / dates (libellés) ---
    "monday": "lundi",
    "sunday": "dimanche",
    // --- clés API (spec 2026-12-02) ---
    "apiKeys": "Clés API",
    "createApiKey": "Créer une clé",
    "createKeyTitle": "Créer une clé API",
    "apiKeyName": "Nom",
    "apiKeyNameError": "Nom requis (1–100 caractères).",
    "readOnlyBadge": "lecture seule",
    "readOnlySwitch": "Lecture seule (aucune écriture)",
    "limitedTo": "Limitée à",
    "scopeNone": "Aucune — toutes mes listes",
    "scopeAll": "toutes mes listes",
    "noKeys": "Aucune clé",
    "revoke": "Révoquer",
    "revokeBody":
        "Elle cessera de fonctionner immédiatement. Tout agent qui l'utilise sera déconnecté.",
    "newKey": "Nouvelle clé",
    "shownOnce": "Affichée une seule fois — conservez cette clé maintenant.",
    "copy": "Copier",
    "keyCopied": "Clé copiée",
    "done": "Terminé",
  };

  /// English translation (partial → complete). Adding a language = adding
  /// a map here and a case in [t].
  static const _en = <String, String>{
    "ok": "OK",
    "cancel": "Cancel",
    "apply": "Apply",
    "close": "Close",
    "add": "Add",
    "create": "Create",
    "delete": "Delete",
    "rename": "Rename",
    "share": "Share",
    "importExport": "Export / Import",
    "exportJson": "Export as JSON",
    "exportMarkdown": "Export as Markdown",
    "exportCsv": "Export as CSV",
    "importFile": "Import a file…",
    "importFileHint": "JSON (Tapitask export) or Markdown (Obsidian)",
    "exportAllJson": "Export all (JSON)",
    "exportAllCsv": "Export all (CSV)",
    "exportedOk": "Export saved",
    "importedOk": "Import OK",
    "exportFailed": "Export failed",
    "importFailed": "Import failed",
    "later": "Later",
    "none": "None",
    "remove": "Remove",
    "today": "Today",
    "tomorrow": "Tomorrow",
    "todayLabel": "today",
    "tomorrowLabel": "tomorrow",
    "dayAfterTomorrow": "day after tomorrow",
    "yesterdayOverdue": "yesterday (overdue)",
    "inAWeek": "In a week",
    "chooseDate": "Pick a date…",
    "overdueSuffix": "  •  overdue",
    "settings": "Settings",
    "account": "Account",
    "accountAndServer": "Account & server",
    "administration": "Administration",
    "todoAll": "To do",
    "todoAllTooltip": "To do: all unchecked items",
    "newList": "New list",
    "newTask": "New task",
    "setDefaultList": "Default list (this device)",
    "unsetDefaultList": "Stop being the default list",
    "defaultList": "Default list on this device",
    "newTaskHint": "What needs doing? (1 line = 1 task)",
    "emptyList": "Empty list",
    "listTitleFallback": "List",
    "createOneBelow": "Create one with the button below",
    // --- update badge (spec 2026-11-27, MD-5 : ⋮ menu) ---
    "moreActions": "More actions",
    "search": "Search (Ctrl+F)",
    "searchHint": "Search all lists…",
    "searchMinChars": "Type at least 2 characters…",
    "noResult": "No result",
    "login": "Sign in",
    "createAccount": "Create an account",
    "haveAccount": "I already have an account",
    "serverUrl": "Server URL",
    "email": "Email",
    "password": "Password",
    "newPassword": "New password",
    "totpCode": "2FA code (if enabled)",
    "haveInviteCode": "I have an invite code",
    "pasteCode": "Paste the code you received",
    "codeFromEmail": "Code received by email",
    "verifyEmail": "Verify my email",
    "emailVerified": "Email verified — you can sign in ✔",
    "emailVerificationSent":
        "A verification email was sent — use \"Verify my email\".",
    "emailOptional": "optional",
    "notConfigured": "Not configured",
    "insecureServer": "Unencrypted connection — server is over http://",
    "insecureServerTitle": "Unencrypted connection",
    "insecureServerBody":
        "The server uses http://: your password and data travel in cleartext. Continue anyway?",
    "nothingToDo": "Nothing to do",
    "nothingToDoAdd": "Nothing to do — add an item!",
    "nothingToday": "Nothing due today",
    "allDone": "All done!",
    "addSubtask": "Add a subtask",
    "subtask": "Subtask",
    "subtaskHint": "Subtask… (multi-line = multi-items)",
    "setDueDate": "Set a due date",
    "editDueDate": "Edit due date",
    "dueDate": "Due date",
    "removeDueDate": "Remove due date",
    "itemActions": "Item actions",
    "sendToGoogleTasks": "Send to Google Tasks",
    "sendOpenToGoogleTasks": "Send open tasks to Google Tasks",
    "googleTasksSend": "Send",
    "googleTasksLoading": "Loading Google Tasks lists…",
    "googleTasksChooseList": "Choose a Google Tasks list",
    "googleTasksTimeNote": "Time in Tapitask",
    "importGoogleTasks": "Import from Google Tasks",
    "googleTasksImport": "Import",
    "googleTasksImportFailed": "Couldn’t import Google Tasks.",
    "showCompletedTasks": "Show completed tasks",
    "completedTasks": "Completed tasks",
    "undo": "Undo",
    "calendar": "Calendar",
    "calendarView": "Calendar view",
    "calendarDay": "1 day",
    "calendarWeek": "Week",
    "calendarMonth": "Month",
    "calendarPlanned": "Planned",
    "calendarEmpty": "No tasks in this period",
    "calendarPrevious": "Previous period",
    "calendarNext": "Next period",
    "calendarChooseDate": "Jump to a date",
    "hideCompletedTasks": "Hide completed tasks",
    "addTime": "Add time",
    "editTime": "Edit time",
    "allDay": "All day",
    "taskCompleted": "Completed",
    "taskOpen": "Open",
    "taskNotesHint": "Add text or paste a link",
    "saveTaskDetails": "Save",
    "linkFailed": "Couldn’t open this link.",
    "googleTasksAccessCancelled": "Access to Google Tasks wasn’t granted.",
    "googleTasksAccessFailed": "Couldn’t get access to Google Tasks.",
    "googleTasksListFailed": "Couldn’t load your Google Tasks lists.",
    "googleTasksNoLists": "No Google Tasks lists are available.",
    "note": "Note",
    "noRepeat": "No repeat",
    "daily": "Daily",
    "weekly": "Weekly",
    "monthly": "Monthly",
    "cleanDone": "Clean checked items",
    "cleanDoneConfirm": "Clean checked items?",
    "cleanDoneBody": "Checked items will be archived (soft delete).",
    "clean": "Clean",
    "renameList": "Rename the list",
    "listColor": "List color",
    "color": "Color…",
    "duplicate": "Duplicate",
    "deleteListBody": "The list will be deleted for every member. This cannot be undone.",
    "folders": "Folders",
    "folder": "Folder",
    "folderEllipsis": "Folder…",
    "folderName": "Folder name",
    "shareFolder": "Share folder",
    "shareList": "Share the list",
    "noMembers": "No member shared yet.",
    "memberEmail": "Member email",
    "addMember": "Add member",
    "inviteCode": "Invite code",
    "generateCode": "Generate a code",
    "generateCodeHelp": "Generates a code valid for 48h. The person pastes it in their app (login screen → “I have an invite code”).",
    "codeCopied": "Code copied",
    "listAdded": "Shared list added ✔",
    "roleOwner": "owner",
    "roleEditor": "editor",
    "roleViewer": "viewer",
    "features": "Features",
    "alerts": "Alerts",
    "alertsHelp": "Notification for items due today",
    "templates": "Templates",
    "templatesHelp": "Ready-made list templates",
    "visibleActions": "Visible actions on items",
    "visibleActionsHelp": "Due date/action icons on each item; otherwise long-press",
    "hideDoneApp": "Hide checked items",
    "hideDoneAppHelp": "The app list no longer shows checked items. Independent of the flyout & widget setting.",
    "dueKeywords": "Due-date keywords",
    "addKeyword": "Add a keyword…",
    "newKeyword": "New due-date keyword",
    "keywordLabel": "Keyword (e.g. j+7, meeting, next week)",
    "compact": "Flyout & widget",
    "compactDue": "Show due dates",
    "compactDueHelp": "Due-date badge on flyout items",
    "hideDone": "Hide checked items",
    "hideDoneHelp": "The flyout and the widget no longer show checked items. They stay in the list (see in the app)",
    "notifications": "Notifications",
    "inApp": "In the app",
    "byEmail": "By email",
    "byEmailHelp": "Invitations, list sharing (sent by the server)",
    "syncSection": "Synchronization",
    "syncDelay": "Sync interval",
    "updates": "Updates",
    "updateAvailable": "available",
    "updateButton": "Update",
    "serverLabel": "Server",
    "serverUpdateRequired": "server update required",
    "openRelease": "Open the release",
    "flyoutUpdateClient": "Client update available:",
    "flyoutUpdateServer": "Server update available:",
    "updateError": "Update failed",
    // --- startup update (spec 2026-12-06 §6-§10) ---
    "updateDownloadBg":
        "The update downloads in the background. You can keep working.",
    "seeNotes": "View notes",
    "download": "Download",
    "downloading": "Downloading…",
    "updateReady": "Update ready",
    "readyBody":
        "Installation takes a few seconds. The app then restarts on its own.",
    "readySaved": "Your changes are saved before the restart.",
    "restartNow": "Restart now",
    "downloadFailedTitle": "The update could not be downloaded",
    "downloadFailedNext": "A new attempt will be made at the next launch.",
    "retry": "Retry",
    "installingBody":
        "Don't close this window. The app restarts on its own.",
    "appearance": "Appearance",
    "theme": "Theme",
    "themeSystem": "System",
    "themeLight": "Light",
    "themeDark": "Dark",
    "every30s": "Every 30 s (default)",
    "every30sShort": "Every 30 s",
    "every10s": "Every 10 s",
    "everyMinute": "Every minute",
    "every5min": "Every 5 min",
    "pollOff": "Off (realtime only)",
    "quickPanel": "Quick panel",
    "quit": "Quit",
    "openApp": "Open the app",
    "pin": "Pin",
    "unpin": "Unpin",
    "openAppBtn": "Flyout “open app” button",
    "startHidden": "Start in the system tray",
    "pinListsHelp": "Pin lists in the app to see them here.",
    "prevList": "Previous list",
    "nextList": "Next list",
    "switchList": "Switch list",
    "admin": "admin",
    "promoteAdmin": "Promote to admin",
    "demoteAdmin": "Remove admin role",
    "activate": "Activate",
    "deactivate": "Deactivate",
    "active": "active",
    "disabled": "disabled",
    "resetPassword": "Reset password",
    "changeEmail": "Change email",
    "newEmail": "New email",
    "currentPassword": "Current password",
    "emailChangePending": "Change pending — paste the code you received",
    "invalidCode": "Invalid code",
    "passwordOrTotpInvalid": "Wrong password or 2FA code",
    "emailAlreadyUsed": "This email is already in use",
    "emailVerifyUnavailable": "Email verification unavailable on this server",
    // --- change password (spec 2026-12-07) ---
    "changePassword": "Change password",
    "confirmPassword": "Confirm new password",
    "passwordMismatch": "Passwords do not match",
    "currentPasswordWrong": "Wrong current password",
    "newPasswordInvalid":
        "Invalid new password — 10-128 characters, different from the current one",
    "passwordChanged": "Password changed",
    "monday": "Monday",
    "sunday": "Sunday",
    "addButton": "Add",
    "deleteAction": "Delete",
    "openAction": "Open",
    "apiKeys": "API keys",
    "createApiKey": "Create a key",
    "createKeyTitle": "Create an API key",
    "apiKeyName": "Name",
    "apiKeyNameError": "Name required (1-100 characters).",
    "readOnlyBadge": "read-only",
    "readOnlySwitch": "Read-only (no writes)",
    "limitedTo": "Limited to",
    "scopeNone": "None - all my lists",
    "scopeAll": "all my lists",
    "noKeys": "No key",
    "revoke": "Revoke",
    "revokeBody":
        "It stops working immediately. Any agent using it gets disconnected.",
    "newKey": "New key",
    "shownOnce": "Shown only once - store this key now.",
    "copy": "Copy",
    "keyCopied": "Key copied",
    "done": "Done",
  };

  /// Apply the synced per-user language ("fr", "en"…). Unknown -> French.
  static void setLocale(String? lang) {
    locale = (lang == null || lang.isEmpty) ? "fr" : lang;
  }

  static String t(String key) {
    switch (locale) {
      case "en":
        return _en[key] ?? _fr[key] ?? key;
      default:
        return _fr[key] ?? key;
    }
  }

  // Getters statiques utilisés par l'UI (S.ok, S.cancel, …).
  static String get ok => t("ok");
  static String get cancel => t("cancel");
  static String get apply => t("apply");
  static String get close => t("close");
  static String get add => t("add");
  static String get create => t("create");
  static String get delete => t("delete");
  static String get rename => t("rename");
  static String get share => t("share");
  static String get later => t("later");
  static String get addButton => t("addButton");
  static String get deleteAction => t("deleteAction");
  static String get openAction => t("openAction");
  static String get none => t("none");
  static String get remove => t("remove");
  static String get today => t("today");
  static String get tomorrow => t("tomorrow");
  static String get todayLabel => t("todayLabel");
  static String get tomorrowLabel => t("tomorrowLabel");
  static String get yesterdayOverdue => t("yesterdayOverdue");
  static String get dayAfterTomorrow => t("dayAfterTomorrow");
  static String get every30s => t("every30s");
  static String get every30sShort => t("every30sShort");
  static String get every10s => t("every10s");
  static String get everyMinute => t("everyMinute");
  static String get every5min => t("every5min");
  static String get pollOff => t("pollOff");
  static String get inAWeek => t("inAWeek");
  static String get chooseDate => t("chooseDate");
  static String get settings => t("settings");
  static String get account => t("account");
  static String get accountAndServer => t("accountAndServer");
  static String get administration => t("administration");
  static String get todoAll => t("todoAll");
  static String get todoAllTooltip => t("todoAllTooltip");
  static String get newList => t("newList");
  static String get newTask => t("newTask");
  static String get setDefaultList => t("setDefaultList");
  static String get unsetDefaultList => t("unsetDefaultList");
  static String get defaultList => t("defaultList");
  static String get newTaskHint => t("newTaskHint");
  static String get emptyList => t("emptyList");
  static String get listTitleFallback => t("listTitleFallback");
  static String get createOneBelow => t("createOneBelow");
  static String get moreActions => t("moreActions");
  static String get search => t("search");
  static String get searchHint => t("searchHint");
  static String get searchMinChars => t("searchMinChars");
  static String get noResult => t("noResult");
  static String get login => t("login");
  static String get createAccount => t("createAccount");
  static String get haveAccount => t("haveAccount");
  static String get serverUrl => t("serverUrl");
  static String get email => t("email");
  static String get password => t("password");
  static String get newPassword => t("newPassword");
  static String get totpCode => t("totpCode");
  static String get haveInviteCode => t("haveInviteCode");
  static String get pasteCode => t("pasteCode");
  static String get codeFromEmail => t("codeFromEmail");
  static String get verifyEmail => t("verifyEmail");
  static String get emailVerified => t("emailVerified");
  static String get emailVerificationSent => t("emailVerificationSent");
  static String get emailOptional => t("emailOptional");
  static String get notConfigured => t("notConfigured");
  static String get insecureServer => t("insecureServer");
  static String get insecureServerTitle => t("insecureServerTitle");
  static String get insecureServerBody => t("insecureServerBody");
  static String get nothingToDo => t("nothingToDo");
  static String get nothingToDoAdd => t("nothingToDoAdd");
  static String get nothingToday => t("nothingToday");
  static String get allDone => t("allDone");
  static String get addSubtask => t("addSubtask");
  static String get subtask => t("subtask");
  static String get subtaskHint => t("subtaskHint");
  static String get setDueDate => t("setDueDate");
  static String get editDueDate => t("editDueDate");
  static String get dueDate => t("dueDate");
  static String get removeDueDate => t("removeDueDate");
  static String get itemActions => t("itemActions");
  static String get sendToGoogleTasks => t("sendToGoogleTasks");
  static String get sendOpenToGoogleTasks => t("sendOpenToGoogleTasks");
  static String get googleTasksSend => t("googleTasksSend");
  static String get googleTasksLoading => t("googleTasksLoading");
  static String get googleTasksChooseList => t("googleTasksChooseList");
  static String get googleTasksTimeNote => t("googleTasksTimeNote");
  static String get importGoogleTasks => t("importGoogleTasks");
  static String get googleTasksImport => t("googleTasksImport");
  static String get googleTasksImportFailed => t("googleTasksImportFailed");
  static String get showCompletedTasks => t("showCompletedTasks");
  static String get completedTasks => t("completedTasks");
  static String get undo => t("undo");
  static String get calendar => t("calendar");
  static String get calendarView => t("calendarView");
  static String get calendarDay => t("calendarDay");
  static String get calendarWeek => t("calendarWeek");
  static String get calendarMonth => t("calendarMonth");
  static String get calendarPlanned => t("calendarPlanned");
  static String get calendarEmpty => t("calendarEmpty");
  static String get calendarPrevious => t("calendarPrevious");
  static String get calendarNext => t("calendarNext");
  static String get calendarChooseDate => t("calendarChooseDate");
  static String get hideCompletedTasks => t("hideCompletedTasks");
  static String get addTime => t("addTime");
  static String get editTime => t("editTime");
  static String get allDay => t("allDay");
  static String get taskCompleted => t("taskCompleted");
  static String get taskOpen => t("taskOpen");
  static String get taskNotesHint => t("taskNotesHint");
  static String get saveTaskDetails => t("saveTaskDetails");
  static String get linkFailed => t("linkFailed");
  static String get googleTasksAccessCancelled => t("googleTasksAccessCancelled");
  static String get googleTasksAccessFailed => t("googleTasksAccessFailed");
  static String get googleTasksListFailed => t("googleTasksListFailed");
  static String get googleTasksNoLists => t("googleTasksNoLists");
  static String get note => t("note");
  static String get noRepeat => t("noRepeat");
  static String get daily => t("daily");
  static String get weekly => t("weekly");
  static String get monthly => t("monthly");
  static String get cleanDone => t("cleanDone");
  static String get cleanDoneConfirm => t("cleanDoneConfirm");
  static String get cleanDoneBody => t("cleanDoneBody");
  static String get clean => t("clean");
  static String get renameList => t("renameList");
  static String get listColor => t("listColor");
  static String get color => t("color");
  static String get duplicate => t("duplicate");
  static String get deleteListBody => t("deleteListBody");
  static String get folders => t("folders");
  static String get folder => t("folder");
  static String get folderEllipsis => t("folderEllipsis");
  static String get folderName => t("folderName");
  static String get shareList => t("shareList");
  static String get noMembers => t("noMembers");
  static String get memberEmail => t("memberEmail");
  static String get addMember => t("addMember");
  static String get inviteCode => t("inviteCode");
  static String get generateCode => t("generateCode");
  static String get generateCodeHelp => t("generateCodeHelp");
  static String get codeCopied => t("codeCopied");
  static String get listAdded => t("listAdded");
  static String get roleOwner => t("roleOwner");
  static String get roleEditor => t("roleEditor");
  static String get roleViewer => t("roleViewer");
  static String get features => t("features");
  static String get alerts => t("alerts");
  static String get alertsHelp => t("alertsHelp");
  static String get templates => t("templates");
  static String get templatesHelp => t("templatesHelp");
  static String get visibleActions => t("visibleActions");
  static String get visibleActionsHelp => t("visibleActionsHelp");
  static String get hideDoneApp => t("hideDoneApp");
  static String get hideDoneAppHelp => t("hideDoneAppHelp");
  static String get dueKeywords => t("dueKeywords");
  static String get addKeyword => t("addKeyword");
  static String get newKeyword => t("newKeyword");
  static String get keywordLabel => t("keywordLabel");
  static String get compact => t("compact");
  static String get compactDue => t("compactDue");
  static String get compactDueHelp => t("compactDueHelp");
  static String get hideDone => t("hideDone");
  static String get hideDoneHelp => t("hideDoneHelp");
  static String get notifications => t("notifications");
  static String get inApp => t("inApp");
  static String get byEmail => t("byEmail");
  static String get byEmailHelp => t("byEmailHelp");
  static String get syncSection => t("syncSection");
  static String get syncDelay => t("syncDelay");
  static String get updates => t("updates");
  static String get updateAvailable => t("updateAvailable");
  static String get updateButton => t("updateButton");
  static String get serverLabel => t("serverLabel");
  static String get serverUpdateRequired => t("serverUpdateRequired");
  static String get openRelease => t("openRelease");
  static String get flyoutUpdateClient => t("flyoutUpdateClient");
  static String get flyoutUpdateServer => t("flyoutUpdateServer");
  static String get updateError => t("updateError");

  // --- mise à jour au démarrage (spec 2026-12-06 §6-§10) ---
  static String get updateDownloadBg => t("updateDownloadBg");
  static String get seeNotes => t("seeNotes");
  static String get download => t("download");
  static String get downloading => t("downloading");
  static String get updateReady => t("updateReady");
  static String get readyBody => t("readyBody");
  static String get readySaved => t("readySaved");
  static String get restartNow => t("restartNow");
  static String get downloadFailedTitle => t("downloadFailedTitle");
  static String get downloadFailedNext => t("downloadFailedNext");
  static String get retry => t("retry");
  static String get installingBody => t("installingBody");
  static String get appearance => t("appearance");
  static String get theme => t("theme");
  static String get themeSystem => t("themeSystem");
  static String get themeLight => t("themeLight");
  static String get themeDark => t("themeDark");
  static String get quickPanel => t("quickPanel");
  static String get quit => t("quit");
  static String get openApp => t("openApp");
  static String get pin => t("pin");
  static String get unpin => t("unpin");
  static String get openAppBtn => t("openAppBtn");
  static String get startHidden => t("startHidden");
  static String get pinListsHelp => t("pinListsHelp");
  static String get prevList => t("prevList");
  static String get nextList => t("nextList");
  static String get switchList => t("switchList");
  static String get promoteAdmin => t("promoteAdmin");
  static String get demoteAdmin => t("demoteAdmin");
  static String get activate => t("activate");
  static String get deactivate => t("deactivate");
  static String get active => t("active");
  static String get disabled => t("disabled");
  static String get resetPassword => t("resetPassword");
  static String get changeEmail => t("changeEmail");
  static String get newEmail => t("newEmail");
  static String get currentPassword => t("currentPassword");
  static String get emailChangePending => t("emailChangePending");
  static String get invalidCode => t("invalidCode");
  static String get passwordOrTotpInvalid => t("passwordOrTotpInvalid");
  static String get emailAlreadyUsed => t("emailAlreadyUsed");
  static String get emailVerifyUnavailable => t("emailVerifyUnavailable");

  // --- changement de mot de passe (spec 2026-12-07) ---
  static String get changePassword => t("changePassword");
  static String get confirmPassword => t("confirmPassword");
  static String get passwordMismatch => t("passwordMismatch");
  static String get currentPasswordWrong => t("currentPasswordWrong");
  static String get newPasswordInvalid => t("newPasswordInvalid");
  static String get passwordChanged => t("passwordChanged");

  // --- import/export (spec 2026-11-25, D-7) ---
  static String get importExport => t("importExport");
  static String get exportJson => t("exportJson");
  static String get exportMarkdown => t("exportMarkdown");
  static String get exportCsv => t("exportCsv");
  static String get importFile => t("importFile");
  static String get importFileHint => t("importFileHint");
  static String get exportAllJson => t("exportAllJson");
  static String get exportAllCsv => t("exportAllCsv");
  static String get exportedOk => t("exportedOk");
  static String get importedOk => t("importedOk");
  static String get exportFailed => t("exportFailed");
  static String get importFailed => t("importFailed");

  // --- clés API (spec 2026-12-02) ---
  static String get apiKeys => t("apiKeys");
  static String get createApiKey => t("createApiKey");
  static String get createKeyTitle => t("createKeyTitle");
  static String get apiKeyName => t("apiKeyName");
  static String get apiKeyNameError => t("apiKeyNameError");
  static String get readOnlyBadge => t("readOnlyBadge");
  static String get readOnlySwitch => t("readOnlySwitch");
  static String get limitedTo => t("limitedTo");
  static String get scopeNone => t("scopeNone");
  static String get scopeAll => t("scopeAll");
  static String get noKeys => t("noKeys");
  static String get revoke => t("revoke");
  static String get revokeBody => t("revokeBody");
  static String get newKey => t("newKey");
  static String get shownOnce => t("shownOnce");
  static String get copy => t("copy");
  static String get keyCopied => t("keyCopied");
  static String get done => t("done");

  // --- messages paramétrés ---
  static String calendarDays(int days) => locale == "en" ? "$days days" : "$days jours";
  static String googleTasksImported(int count) => locale == "en"
      ? "New tasks imported ($count)"
      : "Nouvelles tâches importées ($count)";
  static String googleTasksOpenCount(int count) => locale == "en"
      ? "$count open tasks"
      : "$count tâches à faire";
  static String googleTasksCopied(int copied, int total) => locale == "en"
      ? "$copied of $total copied"
      : "$copied sur $total copiées";
  static String googleTasksWriteFailed(String task) => locale == "en"
      ? "Google Tasks rejected “$task”. The export stopped there."
      : "Google Tasks a refusé « $task ». L’envoi s’est arrêté à cette tâche.";
  static String googleTasksWriteUncertain(String task) => locale == "en"
      ? "Couldn’t confirm whether “$task” was copied. Check Google Tasks before trying again."
      : "Impossible de confirmer l’envoi de « $task ». Vérifiez Google Tasks avant de réessayer.";
  static String loginFailed(Object e) => locale == "en" ? "Failed: $e" : "Échec : $e";
  static String shareFolderOf(String folder) => "${t("shareFolder")} « $folder »";

  // --- clés API (spec 2026-12-02) : messages paramétrés ---
  static String scopeBadge(String title) =>
      locale == "en" ? "list: “$title”" : "liste : « $title »";
  static String createdOn(DateTime d) {
    final dm = "${d.day.toString().padLeft(2, "0")}/${d.month.toString().padLeft(2, "0")}/${d.year}";
    return locale == "en" ? "created $dm" : "créée le $dm";
  }
  static String revokeTitle(String name) =>
      locale == "en" ? "Revoke the key “$name”?" : "Révoquer la clé « $name » ?";
  static String keyOf(String name) =>
      locale == "en" ? "Key “$name”" : "Clé « $name »";

  // --- mise à jour au démarrage (spec 2026-12-06 §6-§10) : messages
  // paramétrés d'après la maquette validée (états 1-6).
  static String updateAvailableTitle(String version) => locale == "en"
      ? "Tapitask $version is available"
      : "Tapitask $version est disponible";
  static String readyTitle(String version) => locale == "en"
      ? "Tapitask $version is ready to install"
      : "Tapitask $version est prêt à installer";
  static String downloadFailedBody(String current) => locale == "en"
      ? "The connection was interrupted. You are still using Tapitask "
          "$current, which works normally."
      : "La connexion a été interrompue. Vous utilisez toujours Tapitask "
          "$current, qui fonctionne normalement.";
  static String installingTitle(String version) => locale == "en"
      ? "Installing Tapitask $version…"
      : "Installation de Tapitask $version…";

  // --- badge « mise à jour » au boot (spec 2026-11-27, MD-2) : lignes du
  // tooltip, une par côté en retard.
  static String badgeServerUpdate(String from, String to) => locale == "en"
      ? "Server update: v$from → v$to"
      : "Serveur à mettre à jour : v$from → v$to";
  static String badgeClientUpdate(String from, String to) => locale == "en"
      ? "App update: v$from → v$to"
      : "App à mettre à jour : v$from → v$to";

  // --- spec 2026-12-08 : sous-lignes de la ligne de tête du flyout
  // (état serveur exact côté client, côté serveur seul).
  static String flyoutUpdateServerCompatible(String server) => locale == "en"
      ? "server $server is compatible"
      : "le serveur $server est compatible";
  static String flyoutUpdateServerBehind(String server) => locale == "en"
      ? "server $server has an update"
      : "le serveur $server a une mise à jour";
  static String get flyoutUpdateServerAdmin => locale == "en"
      ? "server-side, contact your admin"
      : "côté serveur, contactez l'admin";

  static String openReleaseFailed(String url) => locale == "en"
      ? "Could not open a browser. Release page: $url"
      : "Impossible d'ouvrir le navigateur. Page du release : $url";

  /// Taille lisible (panneau de progression, état 2) : « 24 Mo » / « 24 MB ».
  static String formatSize(int bytes) {
    final mb = bytes >> 20;
    final kb = bytes >> 10;
    if (locale == "en") {
      if (mb >= 1) return "$mb MB";
      if (kb >= 1) return "$kb KB";
      return "$bytes B";
    }
    if (mb >= 1) return "$mb Mo";
    if (kb >= 1) return "$kb Ko";
    return "$bytes o";
  }

  /// Progression (§7.4) : « 63 % · 24 Mo sur 38 Mo » ; le total n'est
  /// affiché que s'il est fourni par le serveur (content-length).
  static String downloadProgress(int received, int? total) {
    if (total == null || total <= 0) return formatSize(received);
    final pct = received * 100 ~/ total;
    return locale == "en"
        ? "$pct % · ${formatSize(received)} of ${formatSize(total)}"
        : "$pct % · ${formatSize(received)} sur ${formatSize(total)}";
  }
}
