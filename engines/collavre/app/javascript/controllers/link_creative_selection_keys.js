// Minimum characters before a text search fires. Below this the popup shows the
// browsable mini-tree instead (empty input => tree, >= MIN_QUERY chars => search).
const MIN_QUERY = 2

// Only the tree picker requires two characters. Scoped lookups accept single characters.
export function searchQuery(picker) {
    const query = picker.inputTarget.value.trim()
    return picker.lookup || query.length >= MIN_QUERY ? query : ''
}

// Enter and Tab select the highlighted row, but only a row the user can have
// meant. Returns true when the key was handled.
export function handleSelectionKey(picker, event) {
    if (event.key !== 'Enter' && event.key !== 'Tab') return false

    // Until the search for the typed text has rendered, the highlighted row
    // belongs to the tree or an earlier query. Run the search now rather than
    // select a creative the user never asked for.
    if (searchQuery(picker) !== picker._rowsQuery) {
        event.preventDefault()
        picker._flushSearch()
        return true
    }

    if (!picker._activeEl) return false

    // The tree's first row is auto-highlighted but unchosen until the user
    // navigates. Tab then moves focus as usual; Enter takes the row only when
    // nothing is typed, since text too short to search does not name it.
    const chosen = picker._mode === 'search' || picker._navigated
    if (event.key === 'Tab' && !chosen) return false

    event.preventDefault()
    if (chosen || !picker.inputTarget.value.trim()) picker._activateRow(picker._activeEl)
    return true
}
