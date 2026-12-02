// Point d'entrée pour `node --test addins/outlook/test/` : Node exécute le
// dossier comme entrée de test et résout cet index.js, qui importe tous les
// fichiers de test (zéro dépendance).
import './parse-msg.test.js';
import './parse-eml.test.js';
import './prefill.test.js';
import './drop.test.js';
import './api.test.js';
import './session.test.js';
import './manifest.test.js';
