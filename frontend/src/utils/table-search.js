// Table search: space-separated terms that must all match. "quoted words" stay together,
// column:value searches one column (by its id or header), and -term excludes rows that match.
// A regular expression can hold spaces, so in Regex mode the whole search is one pattern.
// The table's global filter holds { query, mode }, so changing the mode alone refilters.
export const SEARCH_MODES = [
  { mode: 'contains', label: 'Contains' },
  { mode: 'startsWith', label: 'Starts with' },
  { mode: 'equals', label: 'Exact match' },
  { mode: 'notContains', label: 'Does not contain' },
  { mode: 'regex', label: 'Regex' },
]

export const searchFilter = (query, mode = 'contains') =>
  query
    ? {
        query,
        mode: SEARCH_MODES.some((m) => m.mode === mode) ? mode : 'contains',
      }
    : undefined

const TOKEN = /(-)?(?:([^\s:"]+):)?(?:"([^"]*)"?|(\S+))/g
const PATTERN = /^(-)?(?:([^\s:"]+):)?(.*)$/s
const normalise = (text) =>
  String(text ?? '')
    .toLowerCase()
    .replace(/[^a-z0-9]/g, '')

const initials = (words) =>
  words.length > 1
    ? words
        .map((w) => w[0])
        .join('')
        .toLowerCase()
    : null

// The names a column answers to in column:value. Besides its id and header (spaces and case
// ignored), the initials of their words work as a short alias: upn for User Principal Name.
export const columnNames = ({ id, header }) => {
  const headerText = typeof header === 'string' ? header : ''
  const idWords = id
    .split('.')
    .pop()
    .split(/(?=[A-Z])|[^A-Za-z0-9]+/)
    .filter(Boolean)
  const headerWords = headerText.split(/[^A-Za-z0-9]+/).filter(Boolean)
  const aliases = [initials(idWords), initials(headerWords)].filter(Boolean)
  return {
    names: [normalise(id), normalise(headerText)].filter(Boolean),
    aliases,
  }
}

const isColumnNamed = (column, wanted) => {
  const { names, aliases } = columnNames(column)
  return names.includes(wanted) || aliases.includes(wanted)
}

const makeTerm = (pattern, mode) => {
  if (mode !== 'regex') return { value: pattern.toLowerCase(), re: null }
  try {
    return { value: pattern, re: new RegExp(pattern, 'i') }
  } catch {
    return null // an unfinished pattern filters nothing
  }
}

// A plain string (a ?search= link or an older saved filter) is a Contains search.
export const parseTableSearch = (filter) => {
  const { query, mode } =
    typeof filter === 'string'
      ? { query: filter, mode: 'contains' }
      : (filter ?? {})
  const terms = []
  const source = String(query ?? '')
  const tokens =
    mode === 'regex'
      ? [PATTERN.exec(source.trim())].map(([text, negate, column, pattern]) => [
          text,
          negate,
          column,
          undefined,
          pattern,
        ])
      : source.matchAll(TOKEN)
  for (const [text, negate, column, quoted, bare] of tokens) {
    const value = quoted ?? bare ?? ''
    if (!value) continue
    const term = makeTerm(value, mode)
    if (!term) continue
    terms.push({
      ...term,
      column,
      // used as the whole pattern when column: names no column
      text: negate ? text.slice(1) : text,
      negate: Boolean(negate) !== (mode === 'notContains'),
      columnIds: null,
    })
  }
  return { mode: mode ?? 'contains', terms, resolved: false }
}

const cellText = (value) => {
  if (value === null || value === undefined) return ''
  if (value instanceof Date)
    return `${value.toISOString()} ${value.toLocaleString()}`
  if (Array.isArray(value))
    return value.filter((v) => typeof v !== 'object').join(', ')
  return typeof value === 'object' ? '' : String(value)
}

const matches = (term, mode, text) => {
  if (term.re) return term.re.test(text)
  const lower = text.toLowerCase()
  if (mode === 'startsWith') return lower.startsWith(term.value)
  if (mode === 'equals') return lower === term.value
  return lower.includes(term.value)
}

// Columns are resolved from the first row checked. Plain terms search the columns the table
// searches by default; column:value searches columns whose id or header matches, and when none
// does the whole term (a URL, a time) is searched as plain text.
const resolveColumns = (search, row) => {
  const cells = row.getAllCells()
  const searchable = cells
    .filter((c) => c.column.getCanGlobalFilter())
    .map((c) => c.column.id)
  for (const term of search.terms) {
    const wanted = term.column ? normalise(term.column) : null
    const ids = wanted
      ? cells
          .filter((c) =>
            isColumnNamed(
              { id: c.column.id, header: c.column.columnDef.header },
              wanted
            )
          )
          .map((c) => c.column.id)
      : []
    term.columnIds = ids.length ? ids : searchable
    if (wanted && !ids.length) {
      Object.assign(
        term,
        makeTerm(term.text, search.mode) ?? { value: '', re: null }
      )
    }
  }
  search.resolved = true
}

export const rowMatchesSearch = (row, search) => {
  if (!search.resolved) resolveColumns(search, row)
  return search.terms.every((term) => {
    const hit = term.columnIds.some((id) =>
      matches(term, search.mode, cellText(row.getValue(id)))
    )
    return term.negate ? !hit : hit
  })
}

// TanStack calls a global filter fn once per searchable column until one returns true, so the
// whole-row answer is kept for the row being checked. The filter value is resolved again before
// each filtering pass, which clears it.
let lastRow = null
let lastResult = false
export const tableSearchFilterFn = (row, _columnId, search) => {
  if (row === lastRow) return lastResult
  lastRow = row
  lastResult = search.terms.length === 0 || rowMatchesSearch(row, search)
  return lastResult
}
tableSearchFilterFn.resolveFilterValue = (filter) => {
  lastRow = null
  return parseTableSearch(filter)
}

// ── Suggestions while typing ──────────────────────────────────────────────────────────────────
const MAX_SUGGESTIONS = 10

// The word the caret is in: from the last space outside quotes before it to the next one after it.
const wordAt = (query, caret) => {
  let start = 0
  let inQuote = false
  for (let i = 0; i < caret; i++) {
    if (query[i] === '"') inQuote = !inQuote
    else if (!inQuote && /\s/.test(query[i])) start = i + 1
  }
  let end = caret
  while (end < query.length && (inQuote || !/\s/.test(query[end]))) {
    if (query[end] === '"') inQuote = !inQuote
    end++
  }
  return { start, end, text: query.slice(start, caret) }
}

const isSuggestible = (v) =>
  (typeof v === 'string' || typeof v === 'number' || typeof v === 'boolean') &&
  String(v).trim() !== '' &&
  String(v).length <= 200 &&
  !String(v).includes('"')

// A list column offers its items from the row's own data, as the table shows the list as one
// joined text; anything else offers the text the table shows and searches. Dates and objects are
// left out.
const rawAt = (original, id) =>
  id.includes('@odata')
    ? original?.[id]
    : id.split('.').reduce((v, key) => v?.[key], original)

const addSuggestionValues = (entries, row, id) => {
  const raw = rawAt(row.original, id)
  const values =
    Array.isArray(raw) && raw.some(isSuggestible) ? raw : [row.getValue(id)]
  for (const value of values) {
    if (!isSuggestible(value)) continue
    const text = String(value).trim()
    const entry = entries.get(text)
    if (entry) {
      entry.count++
    } else {
      const lower = text.toLowerCase()
      // share the string when it is already lower case
      entries.set(text, {
        value: text,
        lower: lower === text ? text : lower,
        count: 1,
      })
    }
  }
}

// Each column's values are counted once per set of loaded rows and reused while the user types,
// held against the rows array so a data change drops them. A large table is counted
// SUGGESTION_CHUNK rows at a time: the first part at once, the rest by countMoreSuggestionValues
// between keystrokes, so typing never waits for the whole table.
export const SUGGESTION_CHUNK = 20000
const valueCache = new WeakMap()
const valueState = (rows, ids) => {
  let byColumns = valueCache.get(rows)
  if (!byColumns) valueCache.set(rows, (byColumns = new Map()))
  const key = ids.join('\n')
  let state = byColumns.get(key)
  if (!state) byColumns.set(key, (state = { byValue: new Map(), next: 0 }))
  return state
}

const countChunk = (state, rows, ids) => {
  const stop = Math.min(rows.length, state.next + SUGGESTION_CHUNK)
  for (let i = state.next; i < stop; i++) {
    for (const id of ids) addSuggestionValues(state.byValue, rows[i], id)
  }
  state.next = stop
}

// Counts the next part of a partly counted column; true once the column is complete.
export const countMoreSuggestionValues = (rows, ids) => {
  const state = valueState(rows, ids)
  if (state.next < rows.length) countChunk(state, rows, ids)
  return state.next >= rows.length
}

const columnValues = (rows, ids) => {
  const state = valueState(rows, ids)
  if (state.next === 0 && rows.length) countChunk(state, rows, ids)
  return {
    entries: state.byValue.values(),
    complete: state.next >= rows.length,
  }
}

// Most common first, then alphabetical. Plain comparison: localeCompare is several times slower.
const ranksBefore = (a, b) =>
  b.count - a.count || (a.lower < b.lower ? -1 : a.lower > b.lower ? 1 : 0)

// Keeps the best MAX_SUGGESTIONS entries in order, so no list is ever sorted whole.
const keepTop = (top, entry) => {
  if (
    top.length === MAX_SUGGESTIONS &&
    ranksBefore(entry, top[top.length - 1]) >= 0
  )
    return
  let i = top.length
  while (i > 0 && ranksBefore(entry, top[i - 1]) < 0) i--
  top.splice(i, 0, entry)
  if (top.length > MAX_SUGGESTIONS) top.pop()
}

/**
 * Suggestions for the word at the caret: column names for a plain word, and the column's values
 * (most common first) after column:. columns are { id, header }, rows are table rows.
 * Returns { start, end, items: [{ key, label, detail, insert, kind }], counting } or null, where
 * counting lists the column ids still being counted.
 */
export const getSearchSuggestions = (
  query,
  caret,
  columns,
  rows,
  mode = 'contains'
) => {
  const { start, end, text } = wordAt(query, caret)
  const negate = text.startsWith('-') ? '-' : ''
  const body = text.slice(negate.length)
  const colon = body.indexOf(':')
  let items = []
  let counting = null

  if (colon === -1) {
    const wanted = normalise(body)
    // a number or a quoted phrase is a value, not the start of a column name
    if (!/[a-z]/.test(wanted) || body.startsWith('"')) return null
    const starts = []
    const contains = []
    for (const column of columns) {
      const { names, aliases } = columnNames(column)
      if (
        names.some((n) => n.startsWith(wanted)) ||
        aliases.some((a) => a.startsWith(wanted))
      ) {
        starts.push(column)
      } else if (names.some((n) => n.includes(wanted))) {
        contains.push(column)
      }
    }
    items = [...starts, ...contains]
      .slice(0, MAX_SUGGESTIONS)
      .map((column) => ({
        key: `column:${column.id}`,
        kind: 'column',
        label: column.header,
        detail: `${column.id}:`,
        insert: `${negate}${column.id}:`,
      }))
  } else {
    if (mode === 'regex') return null
    const typedColumn = body.slice(0, colon)
    const name = normalise(typedColumn)
    const ids = name
      ? columns.filter((c) => isColumnNamed(c, name)).map((c) => c.id)
      : []
    if (!ids.length) return null
    const typed = body
      .slice(colon + 1)
      .replace(/^"|"$/g, '')
      .toLowerCase()
    // values that start with the typed text first, topped up with ones that only contain it
    const starts = []
    const contains = []
    const { entries, complete } = columnValues(rows, ids)
    if (!complete) counting = ids
    for (const entry of entries) {
      if (entry.lower.startsWith(typed)) keepTop(starts, entry)
      else if (entry.lower.includes(typed)) keepTop(contains, entry)
    }
    items = [...starts, ...contains]
      .slice(0, MAX_SUGGESTIONS)
      .map(({ value, count }) => ({
        key: `value:${value}`,
        kind: 'value',
        label: value,
        detail: String(count),
        insert: `${negate}${typedColumn}:${/\s/.test(value) ? `"${value}"` : value}`,
      }))
  }

  return items.length || counting ? { start, end, items, counting } : null
}

// The search with the word at the caret replaced by a suggestion, and where the caret goes next:
// after a column's colon, or past the space that follows a value.
export const applySearchSuggestion = (query, suggestions, item) => {
  const after = query.slice(suggestions.end)
  const space = item.kind === 'value' && !/^\s/.test(after) ? ' ' : ''
  const head = query.slice(0, suggestions.start) + item.insert + space
  const caret = head.length + (item.kind === 'value' && !space ? 1 : 0)
  return { query: head + after, caret }
}
