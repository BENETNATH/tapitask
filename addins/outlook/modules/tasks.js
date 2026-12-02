// Tâches (spec MD-5) : lecture des listes/items non faits, cochage → PATCH
// done puis rechargement. Polling 20 s + focus, câblés dans app.js.
export async function loadLists(api) {
  const r = await api.request('/lists');
  return r.status === 200 ? r.data : [];
}

export async function loadItems(api, listId) {
  const r = await api.request(`/lists/${listId}/items?unchecked_only=true`);
  if (r.status !== 200) return [];
  return [...r.data].sort((a, b) => a.position - b.position);
}

export async function toggleDone({ api, listId, itemId, loadItems }) {
  const r = await api.request(`/lists/${listId}/items/${itemId}`, {
    // route serveur : PATCH /lists/{list_id}/items/{item_id}
    method: 'PATCH',
    body: { done: true },
  });
  if (r.status === 200 && loadItems) await loadItems();
  return r;
}
