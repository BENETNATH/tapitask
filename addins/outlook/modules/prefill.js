// Pré-remplissage du dialog de création (spec MD-6) :
// sujet → titre ; notes = « De: … — date » + corps, tronqué à 2000 (ItemIn).
const NOTES_LIMIT = 2000;

export function formatShort(date) {
  const p = (n) => String(n).padStart(2, '0');
  return `${p(date.getDate())}/${p(date.getMonth() + 1)} ${p(date.getHours())}:${p(
    date.getMinutes()
  )}`;
}

export function buildFromLine(parsed) {
  const name = parsed.senderName || '';
  const email =
    parsed.senderEmail && parsed.senderEmail !== name ? ` <${parsed.senderEmail}>` : '';
  const date = parsed.date ? ` — ${formatShort(parsed.date)}` : '';
  return `De: ${name || 'inconnu'}${email}${date}`;
}

export function buildPrefill(parsed, { defaultListId = null } = {}) {
  const title = (parsed.subject || '').trim() || '(sans objet)';
  let notes = buildFromLine(parsed) + '\n' + (parsed.body || '');
  if (notes.length > NOTES_LIMIT) notes = notes.slice(0, NOTES_LIMIT);
  return {
    label: title,
    notes,
    list_id: defaultListId,
    due_date: null,
    attachmentCount: parsed.attachmentCount ?? 0,
  };
}
