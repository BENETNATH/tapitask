// Câblage du task pane (spéc 2026-12-02) : login, listes/items, drop, dialog.
import { createApi } from './modules/api.js';
import { API_BASE } from './config.js';
import { makeAuth } from './modules/auth.js';
import { loadLists, loadItems, toggleDone } from './modules/tasks.js';
import { handleDrop, submitTask, setDropState } from './modules/drop.js';
import { applyTheme } from './modules/theme.js';

const POLL_MS = 20000; // polling v1 (WebSocket hors périmètre)

const $ = (id) => document.getElementById(id);
const els = {
  login: $('view-login'),
  main: $('view-main'),
  email: $('login-email'),
  pass: $('login-pass'),
  loginErr: $('login-err'),
  listSel: $('list-sel'),
  items: $('items'),
  count: $('count'),
  dropzone: $('dropzone'),
  dropHint: $('drop-hint'),
  overlay: $('overlay'),
  dlgMulti: $('dlg-multi'),
  dlgLabel: $('dlg-label'),
  dlgNotes: $('dlg-notes'),
  dlgList: $('dlg-list'),
  dlgDue: $('dlg-due'),
  dlgErr: $('dlg-err'),
  toast: $('toast'),
};

const api = createApi({
  base: API_BASE,
  storage: window.localStorage,
  onUnauthorized: () => showLogin(),
});
let lists = [];
let currentListId = null;
let dialogData = null;

function showLogin() {
  els.main.classList.add('hidden');
  els.login.classList.remove('hidden');
  setDropState(els.dropzone, false);
}

function showMain() {
  els.login.classList.add('hidden');
  els.main.classList.remove('hidden');
  setDropState(els.dropzone, api.hasToken());
  els.dropHint.style.display = 'none';
}

function dueLabel(d) {
  const p = (n) => String(n).padStart(2, '0');
  const dt = new Date(d);
  return `${p(dt.getDate())}/${p(dt.getMonth() + 1)} ${p(dt.getHours())}:${p(dt.getMinutes())}`;
}

async function renderLists() {
  lists = await loadLists(api);
  if (!api.hasToken()) return showLogin();
  const prev = currentListId && lists.some((l) => l.id === currentListId) ? currentListId : null;
  els.listSel.innerHTML = '';
  for (const l of lists) {
    const o = document.createElement('option');
    o.value = l.id;
    o.textContent = l.title ?? l.id;
    els.listSel.appendChild(o);
  }
  currentListId = prev ?? (lists[0]?.id ?? null);
  els.listSel.value = currentListId ?? '';
  if (currentListId) await renderItems();
}

async function renderItems() {
  const items = await loadItems(api, currentListId);
  els.items.innerHTML = '';
  if (!items.length) {
    const e = document.createElement('div');
    e.className = 'empty';
    e.textContent = 'Aucune tâche non faite dans cette liste.';
    els.items.appendChild(e);
  }
  const now = Date.now();
  for (const it of items) {
    const row = document.createElement('div');
    row.className = 'it';
    const cb = document.createElement('button');
    cb.className = 'cb';
    cb.setAttribute('aria-label', `Marquer fait : ${it.label}`);
    cb.addEventListener('click', async () => {
      cb.disabled = true;
      await toggleDone({
        api,
        listId: currentListId,
        itemId: it.id,
        loadItems: () => renderItems(),
      });
    });
    const body = document.createElement('div');
    body.className = 'body';
    const lbl = document.createElement('div');
    lbl.className = 'lbl';
    lbl.textContent = it.label;
    body.appendChild(lbl);
    const meta = document.createElement('div');
    meta.className = 'meta';
    if (it.due_date) {
      const chip = document.createElement('span');
      chip.className = 'chip due' + (new Date(it.due_date).getTime() >= now ? ' ok' : '');
      chip.textContent = dueLabel(it.due_date);
      meta.appendChild(chip);
    }
    body.appendChild(meta);
    if (it.notes) {
      const note = document.createElement('div');
      note.className = 'note';
      note.textContent = it.notes.length > 200 ? it.notes.slice(0, 200) + '…' : it.notes;
      note.title = it.notes; // complet au survol
      body.appendChild(note);
    }
    row.append(cb, body);
    els.items.appendChild(row);
  }
  els.count.textContent =
    `${items.length} tâche${items.length > 1 ? 's' : ''} non faite${items.length > 1 ? 's' : ''} · ` +
    `rafraîchi à ${new Date().toLocaleTimeString('fr-FR')}`;
  // le select du dialog suit la liste de contexte
  if (dialogData !== null) fillDialogList();
}

function toast(msg) {
  els.toast.textContent = msg;
  els.toast.classList.remove('hidden');
  setTimeout(() => els.toast.classList.add('hidden'), 3500);
}

function fillDialogList() {
  els.dlgList.innerHTML = '';
  for (const l of lists) {
    const o = document.createElement('option');
    o.value = l.id;
    o.textContent = l.title ?? l.id;
    els.dlgList.appendChild(o);
  }
  els.dlgList.value = currentListId ?? '';
}

function openDialog(prefill, meta) {
  dialogData = prefill;
  els.dlgLabel.value = prefill.label;
  els.dlgNotes.value = prefill.notes;
  fillDialogList();
  els.dlgDue.value = '';
  els.dlgErr.textContent = '';
  els.dlgMulti.textContent = meta.multiNote ?? '';
  els.dlgMulti.classList.toggle('hidden', !meta.multiNote);
  els.overlay.classList.remove('hidden');
  els.dlgLabel.focus();
}

function closeDialog() {
  dialogData = null;
  els.overlay.classList.add('hidden');
}

// --- login ---
const auth = makeAuth({
  api,
  onLoggedIn: async () => {
    els.loginErr.textContent = '';
    showMain();
    await renderLists();
  },
  onFailed: (r) => {
    els.loginErr.textContent =
      r.status === 429 ? 'Trop de tentatives, réessaie plus tard.' : 'Identifiants invalides.';
  },
});
$('login-btn').addEventListener('click', async () => {
  await auth.submit(els.email.value.trim(), els.pass.value);
});
els.pass.addEventListener('keydown', (e) => {
  if (e.key === 'Enter') $('login-btn').click();
});

// --- dialog ---
$('dlg-cancel').addEventListener('click', closeDialog);
els.overlay.addEventListener('click', (e) => {
  if (e.target === els.overlay) closeDialog();
});
$('dlg-ok').addEventListener('click', async () => {
  const prefill = {
    label: els.dlgLabel.value.trim(),
    notes: els.dlgNotes.value,
    list_id: els.dlgList.value,
    due_date: els.dlgDue.value ? new Date(els.dlgDue.value + 'T00:00:00') : null,
  };
  if (!prefill.label) return (els.dlgErr.textContent = 'Le titre est requis.');
  els.dlgErr.textContent = '';
  const r = await submitTask({ api, prefill, showToast: toast });
  if (r.ok) {
    const list = lists.find((l) => l.id === prefill.list_id);
    toast(`Tâche créée${list ? ` dans « ${list.title} »` : ''}`);
    closeDialog();
    await renderItems();
  } else {
    els.dlgErr.textContent =
      typeof r.detail === 'string' ? r.detail : `Erreur API (${r.status}) — rien n'a été envoyé.`;
  }
});

// --- drop (Outlook classique : .msg ; new Outlook/web en bonus : .eml) ---
const dz = els.dropzone;
dz.addEventListener('dragover', (e) => {
  e.preventDefault();
  if (api.hasToken()) dz.classList.add('active');
});
dz.addEventListener('dragleave', () => dz.classList.remove('active'));
dz.addEventListener('drop', async (e) => {
  e.preventDefault();
  dz.classList.remove('active');
  if (!api.hasToken()) return;
  const files = [...(e.dataTransfer?.files || [])].filter((f) =>
    /\.(msg|eml)$/i.test(f.name)
  );
  if (!files.length) return toast('Dépose un fichier .msg ou .eml.');
  await handleDrop(files, {
    currentListId,
    openDialog: (prefill, meta) => openDialog(prefill, meta),
  });
});

// --- refresh : polling 20 s + retour de focus ---
$('btn-refresh').addEventListener('click', () => renderLists());
async function tick() {
  if (document.hidden) return;
  if (!api.hasToken()) return;
  await renderLists();
}
setInterval(tick, POLL_MS);
document.addEventListener('visibilitychange', () => {
  if (!document.hidden) tick();
});

// --- Office.js (bonus new Outlook/web) : thème + DragAndDropEvent ---
function initOffice() {
  const O = globalThis.Office;
  if (!O?.onReady) return;
  O.onReady(async (info) => {
    if (info?.isInitialized) applyTheme(document);
    try {
      // new Outlook / web : le mail déposé arrive en .eml via l'événement
      // Office.js (Outlook classique n'a pas cette API : HTML5 DnD d'abord).
      const item = O.context?.mailbox?.item;
      item?.registerCallbackAsync?.(O.EventType.DragAndDropEvent, async (event) => {
        if (!api.hasToken() || !event?.data?.file) return;
        const file = new File([event.data.file], event.data.fileName || 'mail.eml');
        await handleDrop([file], {
          currentListId,
          openDialog: (p, meta) => openDialog(p, meta),
        });
      });
    } catch {
      // surface non disponible : on reste en HTML5 DnD uniquement
    }
  });
}
initOffice();

// --- démarrage : session restaurée (JWT en localStorage) ou écran login ---
applyTheme(document);
if (api.hasToken()) {
  showMain();
  renderLists();
} else {
  showLogin();
}
