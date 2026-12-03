// Adresse de l'API pour l'add-in (spec 2026-12-03, MD-1). Deux modes :
//   "" — même origine que cette page : les fetch restent relatifs. Recommandé
//        pour le déploiement servi par le serveur tapitask (/outlook/) :
//        zéro configuration, zéro CORS.
//   "https://api.mon-domaine.fr" — API sur une autre origine : les fetch
//        deviennent absolus. Règle : SANS slash final. En mode séparé,
//        l'origine statique qui sert cette page doit être ajoutée à
//        CORS_ORIGINS du serveur tapitask.
export const API_BASE = "";
