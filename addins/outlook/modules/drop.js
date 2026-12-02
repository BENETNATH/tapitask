// Drag & drop mail → tâche (spec MD-6) : .msg (Outlook classique) ou .eml
// (new Outlook/web, bonus). Premier fichier traité, les suivants ignorés
// avec note visible.
import { parseMsgFile } from './parse/msg.js';
import { parseEml } from './parse/eml.js';
import { buildPrefill } from './prefill.js';

export async function handleDrop(files, { currentListId = null, openDialog } = {}) {
  const file = files[0];
  if (!file) return null;
  let parsed;
  if (file.name?.toLowerCase().endsWith('.eml')) {
    parsed = parseEml(await file.text());
  } else {
    parsed = await parseMsgFile(file);
  }
  const prefill = buildPrefill(parsed, { defaultListId: currentListId });
  const multiNote = files.length > 1 ? `1 mail sur ${files.length} traité` : null;
  openDialog?.(prefill, { multiNote, attachmentCount: parsed.attachmentCount });
  return { prefill, multiNote };
}

export async function submitTask({ api, prefill, showToast }) {
  const r = await api.request(`/lists/${prefill.list_id}/items`, {
    method: 'POST',
    body: {
      label: prefill.label,
      notes: prefill.notes || null,
      due_date: prefill.due_date || null,
    },
  });
  if (r.status === 200 || r.status === 201) {
    showToast?.('Tâche créée');
    return { ok: true, item: r.data };
  }
  // Erreur API : le dialog reste ouvert (aucune perte de saisie)
  return { ok: false, status: r.status, detail: r.data?.detail };
}

// Session : zone de drop active seulement si un JWT est en cours.
export function setDropState(dropEl, enabled) {
  dropEl.classList.toggle('off', !enabled);
  if (enabled) dropEl.removeAttribute('aria-disabled');
  else dropEl.setAttribute('aria-disabled', 'true');
}
