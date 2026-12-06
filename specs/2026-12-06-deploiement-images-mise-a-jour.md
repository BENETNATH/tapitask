# Spec : Déploiement par images et mise à jour de l'application au démarrage

Date : 2026-12-06 — Statut : brouillon

## Contexte

Le déploiement actuel compile le serveur sur la machine qui l'héberge (`build: ./server`),
ce qui y impose les sources et les outils de compilation. L'application, elle, va chercher
ses mises à jour sur GitHub : un serveur privé ne peut donc pas servir les siennes, et le
téléchargement bloque la fenêtre jusqu'à la fin.

Cette spec regroupe deux chantiers qui reposent sur les mêmes fichiers publiés : des images
construites par GitHub et déployées par un compose sans compilation, et une mise à jour de
l'application proposée au démarrage, téléchargée en arrière-plan et installée au moment
choisi par l'utilisateur.

Dépôt public : les images publiées sur GitHub sont téléchargeables sans identifiant.

## Périmètre

- §1 Image du serveur construite et publiée par GitHub.
- §2 Image de l'application web construite et publiée par GitHub.
- §3 Compose de déploiement sans compilation.
- §4 Script de publication d'une version.
- §5 Serveur de mise à jour : le serveur publie sa version et les paquets de l'application.
- §6 Application : proposition de mise à jour au démarrage.
- §7 Application : téléchargement en arrière-plan, avec reprise.
- §8 Application : installation et redémarrage au moment choisi (Windows).
- §9 Application : parcours Android.
- §10 Application : états d'échec et de récupération.

Hors périmètre, listé en fin de document.

## Maquettes

- Niveau : statique — Statut : validée par l'utilisateur le 2026-12-06.
- Chemin : `specs/mockups/2026-12-06-mise-a-jour-demarrage/mise-a-jour-demarrage.html`
- Les états 1 à 6 de la maquette sont la référence des sections §6 à §10.

## Conventions

- Les versions suivent `X.Y.Z`. Une version publiée porte un tag git `vX.Y.Z`.
- Deux numéros existent et doivent rester alignés : `server/VERSION` (lu par `GET /version`)
  et la version de l'application (injectée à la construction). §4 les aligne.

## §1 Image du serveur

1. Un workflow GitHub construit l'image du serveur depuis `server/Dockerfile` et la publie
   dans le registre de conteneurs de GitHub, sous `ghcr.io/benetnath/tapitask-server`.
2. Le workflow se déclenche à la publication d'une version. Il est aussi lançable à la main
   sur une branche, pour vérifier une construction sans publier de version.
3. L'image est publiée avec deux étiquettes : `X.Y.Z` (la version) et `latest`.
4. Le workflow vérifie que l'image construite démarre et répond à `GET /version` avec le
   numéro attendu, avant de la publier.
5. La construction ne modifie pas `server/Dockerfile` dans son principe : image de base
   Python officielle, utilisateur non root, un seul processus serveur.

## §2 Image de l'application web

1. Un workflow GitHub construit l'application web en mode production et la place dans une
   image nginx, publiée sous `ghcr.io/benetnath/tapitask-web`.
2. L'image est publiée avec les mêmes étiquettes que celle du serveur.
3. L'image nginx configure le type MIME `application/wasm` pour les fichiers `.wasm` : sans
   cela, l'application web ne se charge pas.
4. Le workflow vérifie, avant publication, que le fichier `sqlite3.wasm` est servi avec ce
   type MIME et que la page d'accueil répond.
5. La construction utilise la même version de Flutter que `release-artifacts.yml`.

## §3 Compose de déploiement

1. Un fichier `docker-compose.prod.yml` référence les images publiées au lieu de les
   construire. Il ne contient aucune directive `build:`.
2. Ce fichier reprend la structure du compose actuel : base de données sous le profil `pg`,
   serveur, application web sous le profil `web`, proxy TLS sous le profil `caddy`.
3. L'étiquette d'image est lue depuis une variable `TAPITASK_VERSION` du fichier `.env`.
   Cette variable est optionnelle (arbitrage utilisateur 2026-12-06) : renseignée, elle
   épingle la version déployée ; absente ou vide, le compose retombe sur l'étiquette
   `latest`.
4. Les réglages d'exposition sont inchangés : le serveur et l'application web écoutent sur
   `127.0.0.1` par défaut. Les autres variables gardent leur nom et leur valeur par défaut
   actuels.
5. Le compose actuel (`docker-compose.yml`) et le compose SQLite ne sont pas modifiés.
6. Le proxy TLS sert aussi les fichiers de mise à jour décrits en §5.

## §4 Script de publication

1. Un script `scripts/release.sh <X.Y.Z>` crée une version en une commande.
2. Il refuse de démarrer si le dépôt a des modifications non commitées, si la version
   demandée n'est pas au format `X.Y.Z`, ou si un tag identique existe déjà.
3. Il écrit la version dans `server/VERSION`, commit ce changement, crée le tag et le pousse.
4. Il crée la publication GitHub avec un titre et des notes. Les notes sont relues et
   modifiables par l'utilisateur avant la création : le script les propose, l'utilisateur
   confirme.
5. Après la publication, le script attend la fin des constructions GitHub et affiche leur
   résultat. Il signale toute construction en échec sans s'arrêter sur un succès partiel.
6. Le script n'écrit aucun secret. Il utilise la connexion GitHub déjà configurée sur la
   machine de l'utilisateur.

## §5 Serveur de mise à jour

1. Le serveur expose une route publique `GET /releases/latest` qui renvoie, en JSON :
   - `version` : la version la plus récente de l'application publiée sur ce serveur ;
   - `notes` : les notes de cette version, en texte brut ;
   - `windows_url` : l'adresse du paquet Windows ;
   - `android_url` : l'adresse du paquet Android.
2. Le serveur expose une route publique `GET /releases/download/{fichier}` qui sert un
   paquet. Le nom du fichier est validé : il doit correspondre au motif
   `tapitask-v?X.Y.Z-windows-x64.zip` ou `tapitask-v?X.Y.Z-android.apk` — le `v` optionnel
   reprend le tag git dont les artefacts GitHub héritent du nom (`v0.6.2` →
   `tapitask-v0.6.2-android.apk`, cf. release-artifacts.yml). Toute autre valeur est
   refusée.
3. Les fichiers sont cherchés dans un dossier `RELEASES_DIR`, réglé par une variable
   d'environnement, monté en lecture seule dans le conteneur. Le dossier est absent ou vide :
   `GET /releases/latest` répond `404`, sans erreur.
4. Aucun fichier hors de ce dossier n'est accessible par ces routes.
5. Les deux routes sont publiques : l'application les appelle avant toute connexion. Elles
   sont exclues de la limite de débit par compte, qui n'a pas de compte à appliquer ici.
6. Le script de publication (§4) propose, après publication, de télécharger les paquets dans
   le dossier `RELEASES_DIR` du serveur de mise à jour. Cette étape est manuelle : le script
   n'a pas accès au serveur.

## §6 Proposition au démarrage

1. Au lancement, l'application interroge `GET /releases/latest` sur son serveur. La requête
   a un délai maximal de 5 secondes et ne bloque jamais l'affichage.
2. Si la version reçue est plus récente que celle de l'application, la boîte de dialogue de
   l'état 1 est affichée après la première frame. Ses libellés sont ceux de la maquette.
3. La boîte propose trois actions : « Télécharger », « Voir les notes » et « Plus tard ».
4. « Plus tard » ferme la boîte. La proposition sera refaite au prochain lancement.
5. « Voir les notes » affiche les notes de la version dans la boîte.
6. Aucune installation ne démarre sans action de l'utilisateur.
7. Si le serveur ne répond pas ou répond `404`, l'application interroge GitHub comme
   aujourd'hui. Si aucune des deux sources ne répond, aucun message n'est affiché.
8. Si la version du serveur est plus ancienne que celle de l'application, aucune mise à jour
   n'est proposée.

## §7 Téléchargement en arrière-plan

1. « Télécharger » démarre le téléchargement et ferme la boîte de dialogue.
2. L'application reste entièrement utilisable pendant le téléchargement.
3. La progression est visible à deux endroits : un panneau de progression (état 2) tant que
   l'utilisateur ne l'a pas refermé, et un repère dans la barre de titre de l'application
   (état 3) dès que le téléchargement est terminé.
4. Le panneau de progression affiche le pourcentage, la taille reçue, la taille totale quand
   le serveur la fournit, et un bouton « Annuler ».
5. Fermer le panneau n'arrête pas le téléchargement.
6. « Annuler » arrête le téléchargement et supprime le fichier partiel. Aucune mise à jour
   n'est alors proposée avant le prochain lancement.
7. En cas d'interruption (coupure réseau, serveur indisponible), le téléchargement reprend
   là où il s'était arrêté, à condition que le serveur accepte la reprise. Sinon, il repart
   du début.
8. Le fichier est écrit dans le dossier de cache de l'application, jamais dans son dossier
   d'installation.
9. Le téléchargement n'est tenté que si l'adresse est en `https`.

## §8 Installation et redémarrage sous Windows

1. Une fois le téléchargement terminé, le fichier est vérifié : taille reçue égale à la
   taille annoncée, et archive lisible. Un contrôle par somme de contrôle est appliqué si le
   serveur en fournit une. Un fichier qui ne passe pas cette vérification est supprimé et
   signalé (état 5).
2. Le repère « Mise à jour prête » reste affiché tant que la mise à jour n'est pas
   installée, y compris après une interruption de l'application.
3. Un clic sur le repère ouvre la boîte de dialogue de l'état 4, avec « Redémarrer
   maintenant » et « Plus tard ».
4. « Plus tard » ferme la boîte. Le fichier téléchargé est conservé.
5. « Redémarrer maintenant » vérifie d'abord qu'aucune synchronisation n'est en cours. Si
   une synchronisation est en cours, l'application attend la fin de l'envoi, avec un message
   qui l'indique, puis redémarre.
6. L'installation suit le mécanisme existant : écriture dans un dossier temporaire, puis
   remplacement des fichiers une fois l'application arrêtée, puis redémarrage.
7. Pendant l'installation, une fenêtre unique affiche la progression (état 6). Elle ne
   propose aucune action.
8. Si l'installation échoue, l'ancienne version est conservée, redémarrée, et l'échec est
   signalé au lancement suivant.
9. Les chemins extraits de l'archive sont vérifiés : un fichier qui sortirait du dossier
   d'installation est refusé. Cette protection existe déjà et est conservée.

## §9 Parcours Android

1. Les sections §6 et §7 s'appliquent à l'identique : proposition au démarrage, puis
   téléchargement en arrière-plan.
2. À la fin du téléchargement, l'application téléchargée est vérifiée comme en §8.1.
3. Un clic sur le repère lance l'installeur du système Android. Android demande alors sa
   propre confirmation : ce comportement ne peut pas être contourné hors boutique
   d'applications.
4. Si l'utilisateur refuse dans l'installeur du système, le fichier est conservé et le
   repère reste affiché.

## §10 Échecs et récupération

1. Échec du téléchargement : la boîte de dialogue de l'état 5 est affichée. Elle indique que
   la version actuelle continue de fonctionner, et propose « Réessayer » et « Plus tard ».
2. « Réessayer » relance le téléchargement, avec reprise si possible.
3. Une mise à jour incomplète ne remplace jamais la version installée.
4. Une même version en échec trois fois de suite n'est plus proposée automatiquement. Elle
   reste disponible depuis l'écran des mises à jour dans les réglages.
5. Tous les libellés nouveaux passent par le fichier central des chaînes de l'application,
   en français et en anglais.

## Tests

- §1, §2 : le workflow est vérifié par un lancement à la main sur une branche. Les images
  construites sont examinées : étiquettes, utilisateur non root pour le serveur, type MIME
  des fichiers `.wasm` pour l'application web.
- §3 : les tests existants du compose sont complétés. Ils vérifient que
  `docker-compose.prod.yml` n'a aucune directive `build:`, que `TAPITASK_VERSION` absente
  fait retomber les images sur l'étiquette `latest`, que sa valeur est utilisée quand elle
  est renseignée, et que les ports et les variables gardent leurs valeurs par défaut.
- §4 : le script est testé sur ses cas de refus (dépôt modifié, version mal formée, tag
  existant) sans créer de version réelle.
- §5 : tests serveur pour chaque route : version la plus récente, `404` sans dossier,
  refus d'un nom de fichier hors motif, refus d'un chemin qui remonte, exclusion de la
  limite de débit.
- §6 à §10 : tests de l'application pour chaque propriété. La comparaison de versions, le
  choix de la source et les transitions d'état sont testés avec un serveur simulé.
- TDD : tests rouges avant implémentation. Pas de test qui réécrit l'implémentation.
- En fin de run : suite complète du serveur, puis analyse statique et suite complète de
  l'application, puis construction Android.

## Déroulement

Le travail est découpé en lots indépendants, dans cet ordre :

1. Lot A : §1 à §3 (images et compose de déploiement).
2. Lot B : §4 (script de publication).
3. Lot C : §5 (serveur de mise à jour).
4. Lot D : §6 à §10 (application).

Chaque lot est développé, vérifié et commité séparément. Le lot « clés d'API » déjà présent
dans le dépôt, non commité, est commité avant le lot A.

## Hors périmètre (noté, non tranché)

- Publication sur une boutique d'applications (Google Play, F-Droid), qui permettrait une
  mise à jour silencieuse sous Android.
- Copie automatique des paquets vers le serveur de mise à jour : le script de publication
  n'a pas accès au serveur (§5.6).
- Mise à jour de l'application web : elle est servie par le serveur et se met à jour avec
  lui.
- Signature cryptographique des paquets, au-delà de la somme de contrôle décrite en §8.1.
- Vérification périodique des mises à jour en cours d'utilisation : seule la vérification
  au démarrage est couverte.
- Lot « clés d'API » : les deux comportements restant à arbitrer (jeton de session valable
  15 minutes après une déconnexion ; abandon d'une modification hors-ligne de plus de
  5 secondes) ne font pas partie de cette spec.
