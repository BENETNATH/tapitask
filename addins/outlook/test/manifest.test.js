import { test } from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import path from 'node:path';

// Manifest V2 unifié = JSON (pas XML) : le test vérifie la validité JSON +
// les éléments requis pour le sideload classic Outlook.
test('manifest : JSON valide + éléments requis', () => {
  const raw = fs.readFileSync(
    path.join(path.dirname(new URL(import.meta.url).pathname), '..', 'manifest.json'),
    'utf-8'
  );
  const m = JSON.parse(raw); // lève si invalide

  assert.match(m.Id, /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i);
  assert.ok(m.Version);
  assert.equal(m.Name.Default, 'Tapitask');
  assert.ok(m.Description.Default.length > 0);

  // Icônes 32/64/80, fichiers présents sur disque
  for (const px of ['32', '64', '80']) {
    assert.ok(m.IconUrl[px], `icône ${px} px manquante`);
    assert.ok(
      fs.existsSync(path.join(path.dirname(new URL(import.meta.url).pathname), '..', m.IconUrl[px])),
      `fichier icône ${px} px absent`
    );
  }

  // Task pane read + compose, URL /outlook/
  const boxes = m.Hosts?.Desktop?.Mailboxes;
  assert.ok(Array.isArray(boxes) && boxes.length > 0);
  const panes = boxes[0].TaskPane;
  const fors = panes.map((p) => p.For);
  assert.ok(fors.includes('Read'), 'contexte Read manquant');
  assert.ok(fors.includes('Compose'), 'contexte Compose manquant');
  for (const p of panes) {
    assert.match(p.Url, /^https:\/\/.+\/outlook\/$/);
  }

  // Cibles des groupes
  const groups = m.Requirements?.GroupsTarget ?? [];
  assert.ok(groups.includes('MessageRead'));
  assert.ok(groups.includes('MessageCompose'));
});
