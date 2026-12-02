// Thème : suit le thème Outlook si l'API office.js est dispo
// (Office.context.theme), sinon prefers-color-scheme.
export function applyTheme(documentEl) {
  function officeTheme() {
    try {
      const O = globalThis.Office;
      const name = O?.context?.theme?.themeName;
      if (name) return /dark/i.test(name) ? 'dark' : 'light';
    } catch {
      // office.js absent (dev hors Outlook) : fallback ci-dessous
    }
    return null;
  }
  function compute() {
    return (
      officeTheme() ||
      (documentEl.matchMedia?.('(prefers-color-scheme: dark)')?.matches ? 'dark' : 'light')
    );
  }
  function set() {
    documentEl.documentElement.dataset.theme = compute();
  }
  set();
  documentEl.matchMedia?.('(prefers-color-scheme: dark)')?.addEventListener?.('change', set);
  try {
    globalThis.Office?.context?.theme?.onThemeChanged?.(set);
  } catch {
    // pas de re-lance si l'API n'existe pas
  }
  return set;
}
