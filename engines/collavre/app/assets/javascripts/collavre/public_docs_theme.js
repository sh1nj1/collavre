// Runs before the first paint. Without a saved choice the system setting applies.
try {
  const theme = localStorage.getItem('public-docs-theme')
  if (['light', 'dark'].includes(theme)) document.documentElement.dataset.theme = theme
} catch {
  // Storage is blocked: keep following the system.
}
