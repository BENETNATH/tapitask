# Add-in Outlook (classique Windows) — Tapitask

Task pane vanilla JS (ES modules, zéro build step) : voir/résoudre les tâches
Tapitask + glisser-déposer un mail pour en créer une (`.msg` binaire sur
Outlook **classique** Windows, `.eml` en bonus sur new Outlook/web).

La page est servie par défaut par le serveur Tapitask sur
`https://<domain>/outlook/` (même origine que l'API → zéro CORS), mais
peut être hébergée sur n'importe quelle autre origine HTTPS (voir
« Deux modes d'hébergement » ci-dessous).

## Fichiers

- `index.html` — la page du task pane
- `app.js` — câblage DOM (login, listes, drop, dialog, polling 20 s + focus)
- `config.js` — adresse API configurable : `API_BASE` (défaut `""` = même
  origine que la page, zéro configuration)
- `modules/api.js` — client API : JWT en localStorage, refresh silencieux sur
  401, 401 persistant → retour écran login (spec MD-4)
- `modules/auth.js`, `modules/tasks.js`, `modules/drop.js`, `modules/theme.js`
- `modules/parse/msg.js` — wrapper du vendored `msgreader` (`.msg` binaire)
- `modules/parse/eml.js` — parseur MIME minimal maison (`.eml`)
- `vendor/msgreader.esm.js` — msgreader 1.0.1, **ISC**
- `vendor/office.js` — Office.js hébergé, licence **Microsoft**
- `manifest.json` — manifest unifié V2, task pane « Tapitask »
  (contextes read + compose, bouton ruban « Tapitask » fourni automatiquement
  par le task pane)
- `icons/` — icônes 32/64/80 (carrés pleins, régénérables :
  `node scripts/make-icons.js`)
- `test/` — tests `node --test` (zéro dépendance)

Garde-fou (spec MD-3) : la page fait **zéro appel sortant** hors de l'API
Tapitask (office.js et parsers vendés localement).

## Deux modes d'hébergement

1. **Servi par le serveur tapitask (recommandé)** : rien à configurer.
   `API_BASE` reste `""`, l'URL du manifest pointe sur
   `https://<domaine>/outlook/` → même origine que l'API, zéro CORS.
2. **Hébergé ailleurs** : servir le dossier sur ton HTTPS (n'importe quel
   serveur statique), poser `API_BASE` dans `config.js`
   (ex. `https://api.mondomaine.fr` — **sans slash final**), et ajouter
   l'origine statique qui sert la page à `CORS_ORIGINS` du serveur tapitask.
   Le JWT reste en localStorage de la page (pas de cookie cross-site —
   pas d'impact).

## Installation (sur ta machine, pas sur le serveur)

Prérequis : l'add-in servi par le serveur (`/outlook/` accessible en HTTPS),
domaine remplacé dans le manifest (ci-dessous). **Le certificat doit être
trusté par Windows** (Let's Encrypt, CA d'entreprise…) : Outlook desktop
rejette les certificats self-signed.

1. Remplacer le domaine placeholder du manifest :
   dans `manifest.json`, `https://tapitask.example.com/outlook/`
   (2 occurrences) → l'URL réelle de ton serveur Tapitask
   (ex. `https://tapitask.mon-domaine.fr/outlook/`).
2. Option A — CLI office-addin :
   ```
   npm install -g @officeDev/office-addin
   office-add-in sideload --manifest addins/outlook/manifest.json
   ```
3. Option B — Outlook classique : l'onglet **Développeur d'Outlook n'a pas de
   bouton Sideload** (celui-ci existe dans Word/Excel/PowerPoint). La voie
   officielle est la boîte de dialogue **Compléments pour Outlook** :
   - ouvrir `https://aka.ms/olksideload` dans le navigateur (ou depuis
     Outlook : **Fichier → Informations → Gérer les compléments**), la boîte
     « Compléments pour Outlook » s'ouvre dans Outlook web ;
   - **Mes compléments** → en bas **Compléments personnalisés** →
     **Ajouter un complément personnalisé** → **Ajouter à partir d'un
     fichier** → choisir `manifest.json`
     (« Ajouter à partir d'une URL » n'existe plus, toujours un fichier local).

   **Délai** : l'add-in peut mettre **jusqu'à 24 h** à apparaître dans
   l'Outlook classique (cache client) ; il apparaît bien plus vite dans
   Outlook web. Retrait : même boîte de dialogue, `…` → **Retirer**.

Puis ouvrir un mail : le bouton **Tapitask** apparaît dans le ruban ; le
task pane ouvre sur l'écran de connexion (tes identifiants Tapitask).

## Tests

```
node --test addins/outlook/test/
```

Suite : parser `.msg` (fixture réel `test/fixtures/test.msg`), parser `.eml`,
pré-remplissage du dialog (troncage 2000 = limite `ItemIn`), drop handler
(multi-dépôt : premier traité + note), client API (fetch mocké : login →
JWT stocké, refresh sur 401, PATCH done → rechargement, POST item 401 →
retour login), session (sans token, drop désactivé), manifest (JSON valide +
éléments requis).

## Provenance et licences des fichiers vendés

| Fichier | Origine | Licence |
|---|---|---|
| `vendor/msgreader.esm.js` | package npm `msgreader` 1.0.1 (bundle ES) | ISC |
| `vendor/office.js` | Office.js hébergé (Microsoft, CDN Microsoft mis en miroir local) | licence Microsoft Office.js |
