# Idée : tâches tapitask dans Crest (crestisland.app)

**Statut : évalué le 2026-11-30 — faisable, un blocage matériel (à trancher).
Aucun code écrit, évaluation seule.**

## Contexte

Crest (https://crestisland.app, repo GitHub `andrealo20/crest`) : app desktop
open source (Windows 10/11, macOS 12+ en preview), un « notch » de 36 outils +
taskbar. Version courante : 1.4. L'outil **To-dos** est 100 % local, sans
sync intégrée → le seul point d'entrée pour tapitask est un **plugin Crest**.

## Verdict : faisable, via un plugin

Le mécanisme plugin répond au besoin (guide :
https://github.com/andrealo20/crest/blob/main/docs/plugins.md) :

- `crest.fetch` : GET/POST/PUT/PATCH/DELETE vers les hôtes déclarés (max 8),
  corps 64 Ko, réponse 1 Mo, timeout 15 s, 4 requêtes simultanées → suffit pour
  lister les tâches + cocher (PATCH).
- `crest.storage` : 256 clés × 32 Ko → cache des tâches, dedup.
- `crest.notify` : 3 notif/min dans le notch fermé → « tâche terminée »,
  « prochaine tâche ».
- Sandbox stricte (iframe sans origine, pas de cookies, pas de réseau direct de
  la page, tout passe par Crest) : le plugin n'écrit **pas** dans l'outil
  To-dos natif (stockage fermé) → les tâches tapitask vivraient dans une
  section dédiée du notch, pas merge dans To-dos. C'est le scénario demandé.

## Contraintes vérifiées (compatibles avec tapitask)

| Contrainte plugin | État tapitask | Verdict |
|---|---|---|
| https uniquement, **hôte public** exact (pas loopback/IP privée, pas de sous-domaine, pas de redirect) | domaine public `https://task.benetnath.fr` (`.env` : CORS_ORIGINS) | ✓ — déclarer l'hôte exact du API (à confirmer : l'API doit être sur cet hôte, sans sous-domaine) |
| pas de cookies ; auth par headers (16 headers max) | **clés API existent** (`server/app/routers/apikeys.py`, créables, scopables `list_scope`) | ✓ — clé dédiée basse permission pour le plugin (jamais la session Google) |
| pas de flux OAuth (redirects non suivis, pas de cookies) | login Google = hors sujet | ✓ — API key uniquement, compatible |

## Le vrai blocage : machine hôte

- **Plugins = Windows uniquement** (« On a Mac they are not available yet »).
- PC quotidien de l'user = Ubuntu (Crest n'existe pas pour Linux).
→ Il faut une machine **Windows 10/11** (ou attendre le support plugins
macOS) pour que ça tourne. C'est l'arbitrage à trancher avant tout autre
chose.

## Ce qui ne sera pas possible

- Synchronisation en arrière-plan quand le notch est fermé : la page du
  plugin s'arrête à la fermeture du notch (aucun polling persistant). Le
  plugin est « pull » à l'ouverture de l'outil ; les notif fermées passent
  par `crest-notify` (mécanisme système à part, pas un plugin).
- Écrire dans l'outil To-dos natif de Crest (stockage fermé au plugin).
- Plus de 8 hôtes déclarés, ou un hôte qui change d'IP privée (pinning
  d'adresse public par Crest).

## Effort estimé (si on démarre)

1. POC lecture seule (5 prochaines tâches d'une liste, https + API key) :
   1 page HTML/JS + manifest — quelques heures, risque faible.
2. v2 deux sens (cocher une tâche dans le notch → PATCH tapitask) : mêmes
   endpoints, ajout minimal.
3. Création de la clé API scoping sur la liste concernée.

## Garde-fous

- Serveur tapitask : zéro sortant (le plugin appelle le serveur, jamais
  l'inverse).
- Clé API narrow (scope liste) ; le code du plugin est lisible par l'user
  (c'est sa machine) — pas de secret qu'on ne veut pas voir dans un dossier
  local.
