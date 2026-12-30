import { describe, expect, it } from 'vitest'
import {
  createTable,
  getCoreRowModel,
  getFilteredRowModel,
} from '@tanstack/table-core'
import {
  SEARCH_MODES,
  parseTableSearch,
  searchFilter,
  tableSearchFilterFn,
  getSearchSuggestions,
  applySearchSuggestion,
  countMoreSuggestionValues,
  SUGGESTION_CHUNK,
} from '../../src/utils/table-search'

const rows = [
  {
    displayName: 'Alice Smith',
    mail: 'alice@contoso.com',
    department: 'IT',
    city: 'New York',
    accountEnabled: true,
    licenses: ['E5', 'Visio'],
    created: new Date('2026-01-15T00:00:00Z'),
    signIns: 12,
    url: 'https://contoso.com/alice',
  },
  {
    displayName: 'Bob Johnson',
    mail: 'bob@fabrikam.com',
    department: 'Sales',
    city: 'York',
    accountEnabled: false,
    licenses: ['E3'],
    created: new Date('2025-06-01T00:00:00Z'),
    signIns: 3,
    url: null,
  },
  {
    displayName: 'Carol Williams',
    mail: 'carol@contoso.com',
    department: 'Sales Ops',
    city: null,
    accountEnabled: true,
    licenses: [],
    created: null,
    signIns: 120,
    url: 'https://fabrikam.com/carol',
  },
]

const columns = [
  { id: 'displayName', header: 'Display Name', accessorKey: 'displayName' },
  { id: 'mail', header: 'Mail', accessorKey: 'mail' },
  { id: 'department', header: 'Department', accessorKey: 'department' },
  { id: 'city', header: 'Office City', accessorKey: 'city' },
  // first row holds a boolean, so TanStack leaves it out of plain search
  {
    id: 'accountEnabled',
    header: 'Account Enabled',
    accessorKey: 'accountEnabled',
  },
  { id: 'licenses', header: 'Licenses', accessorKey: 'licenses' },
  { id: 'created', header: 'Created', accessorKey: 'created' },
  { id: 'signIns', header: 'Sign Ins', accessorKey: 'signIns' },
  { id: 'url', header: 'Url', accessorKey: 'url' },
]

// A real TanStack table, so the filter runs the way the app runs it: values resolved once per
// pass, the fn called per searchable column until one matches.
const makeTable = (data = rows) => {
  let state = { globalFilter: undefined, columnFilters: [] }
  const table = createTable({
    data,
    columns,
    state,
    onStateChange: () => {},
    renderFallbackValue: null,
    getCoreRowModel: getCoreRowModel(),
    getFilteredRowModel: getFilteredRowModel(),
    globalFilterFn: tableSearchFilterFn,
  })
  table.setOptions((prev) => ({ ...prev, state, onStateChange: () => {} }))
  return (filter) => {
    state = { ...state, globalFilter: filter }
    table.setOptions((prev) => ({ ...prev, state }))
    return table
      .getFilteredRowModel()
      .rows.map((r) => r.original.displayName.split(' ')[0])
  }
}

const search = (query, mode) => makeTable()(searchFilter(query, mode))

describe('searchFilter', () => {
  it('is undefined for an empty search and keeps a known mode', () => {
    expect(searchFilter('', 'regex')).toBeUndefined()
    expect(searchFilter('a', 'regex')).toEqual({ query: 'a', mode: 'regex' })
  })

  it('falls back to Contains for an unknown mode', () => {
    expect(searchFilter('a', 'bogus')).toEqual({ query: 'a', mode: 'contains' })
    expect(searchFilter('a')).toEqual({ query: 'a', mode: 'contains' })
  })

  it('lists the five modes the search menu offers', () => {
    expect(SEARCH_MODES.map((m) => m.mode)).toEqual([
      'contains',
      'startsWith',
      'equals',
      'notContains',
      'regex',
    ])
  })
})

describe('parseTableSearch', () => {
  it('splits words, keeps quoted phrases and reads column and exclude markers', () => {
    const { terms } = parseTableSearch({
      query: 'alice "new york" -dept:it city:"Office A"',
      mode: 'contains',
    })
    expect(
      terms.map(({ value, column, negate }) => ({ value, column, negate }))
    ).toEqual([
      { value: 'alice', column: undefined, negate: false },
      { value: 'new york', column: undefined, negate: false },
      { value: 'it', column: 'dept', negate: true },
      { value: 'office a', column: 'city', negate: false },
    ])
  })

  it('reads a plain string as a Contains search', () => {
    expect(parseTableSearch('Alice')).toMatchObject({
      mode: 'contains',
      terms: [{ value: 'alice' }],
    })
  })

  it('skips empty terms, a bare dash is searched as text', () => {
    expect(parseTableSearch({ query: '   ', mode: 'contains' }).terms).toEqual(
      []
    )
    expect(parseTableSearch({ query: '""', mode: 'contains' }).terms).toEqual(
      []
    )
    expect(
      parseTableSearch({ query: '-', mode: 'contains' }).terms
    ).toMatchObject([{ value: '-', negate: false }])
  })

  it('reads an unclosed quote to the end of the search', () => {
    expect(
      parseTableSearch({ query: '"new yo', mode: 'contains' }).terms
    ).toMatchObject([{ value: 'new yo' }])
  })
})

describe('Contains (default)', () => {
  it('matches any searchable column, ignoring case', () => {
    expect(search('CONTOSO')).toEqual(['Alice', 'Carol'])
    expect(search('smith')).toEqual(['Alice'])
  })

  it('requires every word to match, in any column', () => {
    expect(search('contoso sales')).toEqual(['Carol'])
    expect(search('alice sales')).toEqual([])
  })

  it('keeps a quoted phrase together', () => {
    expect(search('"new york"')).toEqual(['Alice'])
    expect(search('york')).toEqual(['Alice', 'Bob'])
  })

  it('searches number values; array columns only by name, as TanStack leaves them out', () => {
    expect(search('120')).toEqual(['Carol'])
    expect(search('visio')).toEqual([])
    expect(search('licenses:visio')).toEqual(['Alice'])
  })

  it('shows every row for an empty or blank search', () => {
    expect(search('')).toEqual(['Alice', 'Bob', 'Carol'])
    expect(search('   ')).toEqual(['Alice', 'Bob', 'Carol'])
  })

  it('reads a plain string filter, as a ?search= link sets it', () => {
    expect(makeTable()('bob')).toEqual(['Bob'])
  })
})

describe('column:value', () => {
  it('searches only the named column, by id or by header with spaces and case ignored', () => {
    expect(search('department:sales')).toEqual(['Bob', 'Carol'])
    expect(search('displayname:carol')).toEqual(['Carol'])
    expect(search('officecity:york')).toEqual(['Alice', 'Bob'])
    expect(search('Mail:fabrikam')).toEqual(['Bob'])
  })

  it('does not match the value in other columns', () => {
    // "contoso" appears in Alice's mail and url, not her name
    expect(search('displayName:contoso')).toEqual([])
  })

  it('takes a quoted value', () => {
    expect(search('city:"new york"')).toEqual(['Alice'])
  })

  it('searches a column plain search leaves out', () => {
    expect(search('true')).toEqual([])
    expect(search('accountEnabled:true')).toEqual(['Alice', 'Carol'])
    expect(search('licenses:e3')).toEqual(['Bob'])
  })

  it('matches a date column by year or ISO date', () => {
    expect(search('created:2026')).toEqual(['Alice'])
    expect(search('created:2025-06-01')).toEqual(['Bob'])
  })

  it('searches the whole term as text when the name is not a column', () => {
    expect(search('https://fabrikam.com')).toEqual(['Carol'])
    expect(search('nosuchcolumn:alice')).toEqual([])
  })

  it('combines with plain words', () => {
    expect(search('department:sales contoso')).toEqual(['Carol'])
  })
})

describe('-exclude', () => {
  it('hides rows where any searchable column matches', () => {
    expect(search('-contoso')).toEqual(['Bob'])
  })

  it('hides rows where the named column matches', () => {
    expect(search('-department:sales')).toEqual(['Alice'])
    expect(search('-department:"sales ops"')).toEqual(['Alice', 'Bob'])
  })

  it('combines with words that must match', () => {
    expect(search('contoso -carol')).toEqual(['Alice'])
  })

  it('keeps rows where the named column is empty', () => {
    expect(search('-city:york')).toEqual(['Carol'])
  })
})

describe('Starts with', () => {
  it('matches values that begin with each word', () => {
    expect(search('ali', 'startsWith')).toEqual(['Alice'])
    expect(search('smith', 'startsWith')).toEqual([])
    expect(search('city:york', 'startsWith')).toEqual(['Bob'])
  })
})

describe('Exact match', () => {
  it('matches whole values only', () => {
    expect(search('sales', 'equals')).toEqual(['Bob'])
    expect(search('"sales ops"', 'equals')).toEqual(['Carol'])
    expect(search('sale', 'equals')).toEqual([])
    expect(search('department:it', 'equals')).toEqual(['Alice'])
  })
})

describe('Does not contain', () => {
  it('hides rows where any searchable column contains the word', () => {
    expect(search('contoso', 'notContains')).toEqual(['Bob'])
    expect(search('contoso sales', 'notContains')).toEqual([])
  })

  it('applies to the named column only', () => {
    expect(search('department:sales', 'notContains')).toEqual(['Alice'])
  })

  it('turns a -word back into a word that must match', () => {
    expect(search('-contoso', 'notContains')).toEqual(['Alice', 'Carol'])
  })
})

describe('Regex', () => {
  it('matches a pattern in any searchable column, ignoring case', () => {
    expect(search('^(alice|bob)', 'regex')).toEqual(['Alice', 'Bob'])
    expect(search('@contoso\\.com$', 'regex')).toEqual(['Alice', 'Carol'])
  })

  it('keeps the pattern case so classes like \\D still work', () => {
    expect(search('signIns:^\\d{3}$', 'regex')).toEqual(['Carol'])
    expect(search('signIns:^\\D', 'regex')).toEqual([])
  })

  it('takes column and exclude markers', () => {
    expect(search('department:^sales$', 'regex')).toEqual(['Bob'])
    expect(search('-department:^sales', 'regex')).toEqual(['Alice'])
  })

  it('reads the whole search as one pattern, spaces included', () => {
    expect(search('^carol williams$', 'regex')).toEqual(['Carol'])
    expect(search('smith|johnson', 'regex')).toEqual(['Alice', 'Bob'])
    expect(search('city:^new york$', 'regex')).toEqual(['Alice'])
    expect(search('-city:new york', 'regex')).toEqual(['Bob', 'Carol'])
    // words are not split, so two plain words must appear side by side
    expect(search('alice contoso', 'regex')).toEqual([])
  })

  it('ignores surrounding spaces', () => {
    expect(search('  ^bob  ', 'regex')).toEqual(['Bob'])
  })

  it('ignores a pattern that is not valid yet, as while typing', () => {
    expect(search('(alice', 'regex')).toEqual(['Alice', 'Bob', 'Carol'])
    expect(search('(alice bob', 'regex')).toEqual(['Alice', 'Bob', 'Carol'])
  })

  it('searches the whole term when the name is not a column', () => {
    expect(search('https://fabrikam', 'regex')).toEqual(['Carol'])
  })
})

describe('across searches', () => {
  it('refilters the same rows when the search or mode changes', () => {
    const filter = makeTable()
    expect(filter(searchFilter('sales'))).toEqual(['Bob', 'Carol'])
    expect(filter(searchFilter('sales', 'equals'))).toEqual(['Bob'])
    expect(filter(searchFilter('sales', 'notContains'))).toEqual(['Alice'])
    expect(filter(searchFilter('alice'))).toEqual(['Alice'])
    expect(filter(undefined)).toEqual(['Alice', 'Bob', 'Carol'])
  })

  it('gives each row its own answer when a single-row table is searched twice', () => {
    const filter = makeTable(rows.slice(0, 1))
    expect(filter(searchFilter('alice'))).toEqual(['Alice'])
    expect(filter(searchFilter('bob'))).toEqual([])
  })
})

describe('search suggestions', () => {
  const coreRows = createTable({
    data: rows,
    columns,
    state: {},
    onStateChange: () => {},
    renderFallbackValue: null,
    getCoreRowModel: getCoreRowModel(),
  }).getCoreRowModel().rows
  const searchColumns = columns.map(({ id, header }) => ({ id, header }))
  // caret at the end unless the query marks it with |
  const suggest = (typed, mode) => {
    const caret = typed.includes('|') ? typed.indexOf('|') : typed.length
    const query = typed.replace('|', '')
    return {
      query,
      result: getSearchSuggestions(query, caret, searchColumns, coreRows, mode),
    }
  }
  const labels = (typed, mode) =>
    suggest(typed, mode).result?.items.map((i) => i.label) ?? null
  const accept = (typed, label) => {
    const { query, result } = suggest(typed)
    return applySearchSuggestion(
      query,
      result,
      result.items.find((i) => i.label === label)
    )
  }

  it('suggests columns by header or id, those starting with the word first', () => {
    expect(labels('dep')).toEqual(['Department'])
    expect(labels('city')).toEqual(['Office City'])
    expect(labels('officec')).toEqual(['Office City'])
    expect(labels('na')).toEqual(['Display Name', 'Account Enabled'])
    expect(labels('en')).toEqual(['Department', 'Account Enabled', 'Licenses'])
    // Sign Ins starts with the word, so it leads the columns that only contain it
    expect(labels('s')).toEqual(['Sign Ins', 'Display Name', 'Licenses'])
  })

  it('inserts the column id and a colon, keeping a leading -', () => {
    expect(accept('dep', 'Department')).toEqual({
      query: 'department:',
      caret: 11,
    })
    expect(accept('-dep', 'Department')).toEqual({
      query: '-department:',
      caret: 12,
    })
  })

  it('suggests nothing for an empty word, a quoted phrase or an unknown name', () => {
    expect(suggest('').result).toBeNull()
    expect(suggest('alice ').result).toBeNull()
    expect(suggest('"dep').result).toBeNull()
    expect(suggest('zzz').result).toBeNull()
  })

  it('lists the values of a column after the colon, most common first', () => {
    expect(labels('department:')).toEqual(['IT', 'Sales', 'Sales Ops'])
    expect(
      suggest('accountEnabled:').result.items.map((i) => [i.label, i.detail])
    ).toEqual([
      ['true', '2'],
      ['false', '1'],
    ])
  })

  it('narrows values to what has been typed, those starting with it first', () => {
    expect(labels('department:sa')).toEqual(['Sales', 'Sales Ops'])
    expect(labels('department:ops')).toEqual(['Sales Ops'])
    expect(labels('department:"sales o')).toEqual(['Sales Ops'])
    expect(labels('city:york')).toEqual(['York', 'New York'])
  })

  it('finds the column by header with spaces dropped, and splits list values', () => {
    expect(labels('officecity:')).toEqual(['New York', 'York'])
    expect(labels('licenses:')).toEqual(['E3', 'E5', 'Visio'])
  })

  it('leaves out empty values and dates', () => {
    expect(labels('city:')).not.toContain('')
    expect(suggest('created:').result).toBeNull()
  })

  it('quotes values with spaces and adds a space after, keeping a leading -', () => {
    expect(accept('department:sa', 'Sales Ops')).toEqual({
      query: 'department:"Sales Ops" ',
      caret: 23,
    })
    expect(accept('-department:sa', 'Sales')).toEqual({
      query: '-department:Sales ',
      caret: 18,
    })
  })

  it('replaces only the word at the caret', () => {
    expect(accept('contoso dep| -bob', 'Department')).toEqual({
      query: 'contoso department: -bob',
      caret: 19,
    })
    // a value before an existing space reuses it
    expect(accept('department:it| contoso', 'IT')).toEqual({
      query: 'department:IT contoso',
      caret: 14,
    })
  })

  it('suggests no values for a name that is not a column, and keeps the name as typed', () => {
    expect(suggest('Dept:').result).toBeNull()
    expect(accept('Department:s', 'Sales')).toEqual({
      query: 'Department:Sales ',
      caret: 17,
    })
  })

  it('offers column names but not values in Regex mode', () => {
    expect(labels('dep', 'regex')).toEqual(['Department'])
    expect(suggest('department:', 'regex').result).toBeNull()
  })

  it('shows at most ten suggestions', () => {
    const many = Array.from({ length: 30 }, (_, i) => ({
      ...rows[0],
      department: `Team ${i}`,
    }))
    const manyRows = createTable({
      data: many,
      columns,
      state: {},
      onStateChange: () => {},
      renderFallbackValue: null,
      getCoreRowModel: getCoreRowModel(),
    }).getCoreRowModel().rows
    expect(
      getSearchSuggestions('department:', 11, searchColumns, manyRows).items
    ).toHaveLength(10)
  })
})

describe('column aliases', () => {
  it('searches a column by the initials of its header or id', () => {
    expect(search('oc:york')).toEqual(['Alice', 'Bob'])
    expect(search('dn:carol')).toEqual(['Carol'])
    expect(search('-ae:true')).toEqual(['Bob'])
  })

  it('reads upn as User Principal Name', () => {
    const upnRows = [
      { userPrincipalName: 'alice@contoso.com', displayName: 'Alice' },
      { userPrincipalName: 'bob@fabrikam.com', displayName: 'Bob' },
    ]
    const upnColumns = [
      {
        id: 'userPrincipalName',
        header: 'User Principal Name',
        accessorKey: 'userPrincipalName',
      },
      { id: 'displayName', header: 'Display Name', accessorKey: 'displayName' },
    ]
    let state = {
      globalFilter: searchFilter('upn:fabrikam'),
      columnFilters: [],
    }
    const table = createTable({
      data: upnRows,
      columns: upnColumns,
      state,
      onStateChange: () => {},
      renderFallbackValue: null,
      getCoreRowModel: getCoreRowModel(),
      getFilteredRowModel: getFilteredRowModel(),
      globalFilterFn: tableSearchFilterFn,
    })
    expect(
      table.getFilteredRowModel().rows.map((r) => r.original.displayName)
    ).toEqual(['Bob'])
    const cols = upnColumns.map(({ id, header }) => ({ id, header }))
    const rowsUpn = table.getCoreRowModel().rows
    expect(
      getSearchSuggestions('upn', 3, cols, rowsUpn).items.map((i) => i.insert)
    ).toEqual(['userPrincipalName:'])
    expect(
      getSearchSuggestions('upn:a', 5, cols, rowsUpn).items.map((i) => i.label)
    ).toEqual(['alice@contoso.com', 'bob@fabrikam.com'])
  })

  it('needs an alias to match from its start, so it adds no noise', () => {
    // "c" is inside the alias "oc" but starts no name or alias of Display Name
    const cols = columns.map(({ id, header }) => ({ id, header }))
    const names = (q) =>
      getSearchSuggestions(q, q.length, cols, [], 'contains')?.items.map(
        (i) => i.label
      ) ?? []
    expect(names('oc')).toEqual(['Office City'])
    expect(names('ae')).toEqual(['Account Enabled'])
  })
})

describe('suggested values', () => {
  const build = (data, cols) =>
    createTable({
      data,
      columns: cols,
      state: {},
      onStateChange: () => {},
      renderFallbackValue: null,
      getCoreRowModel: getCoreRowModel(),
    }).getCoreRowModel().rows

  it('suggests no columns for a word that is only a number', () => {
    const cols = [{ id: 'prop1', header: 'Prop 1' }]
    expect(getSearchSuggestions('1', 1, cols, [])).toBeNull()
    expect(getSearchSuggestions('p1', 2, cols, [])).not.toBeNull()
    expect(getSearchSuggestions('prop', 4, cols, []).items).toHaveLength(1)
  })

  it('offers the items of a list the table shows as one joined text', () => {
    const data = [
      {
        proxyAddresses: [
          'SMTP:a@contoso.com',
          'smtp:a@contoso.onmicrosoft.com',
        ],
      },
      { proxyAddresses: ['SMTP:b@contoso.com'] },
    ]
    const cols = [
      {
        id: 'proxyAddresses',
        header: 'Proxy Addresses',
        accessorFn: (r) => r.proxyAddresses.join(', '),
      },
    ]
    const result = getSearchSuggestions(
      'proxyaddresses:smtp:',
      20,
      [{ id: 'proxyAddresses', header: 'Proxy Addresses' }],
      build(data, cols)
    )
    expect(result.items.map((i) => i.label)).toEqual([
      'SMTP:a@contoso.com',
      'smtp:a@contoso.onmicrosoft.com',
      'SMTP:b@contoso.com',
    ])
  })

  it('reads each cell once, however many keystrokes follow', () => {
    let reads = 0
    const cols = [
      { id: 'team', header: 'Team', accessorFn: (r) => (reads++, r.team) },
    ]
    const rowsTeam = build(
      Array.from({ length: 50 }, (_, i) => ({ team: `Team ${i % 5}` })),
      cols
    )
    const meta = [{ id: 'team', header: 'Team' }]
    for (const q of ['team:', 'team:t', 'team:te', 'team:team 3']) {
      getSearchSuggestions(q, q.length, meta, rowsTeam)
    }
    expect(reads).toBe(50)
  })

  it('counts a large table in parts, with exact counts once done', () => {
    const total = SUGGESTION_CHUNK * 2 + 1
    const cols = [{ id: 'team', header: 'Team', accessorKey: 'team' }]
    const data = Array.from({ length: total }, (_, i) => ({
      team: i % 4 === 0 ? 'Rare' : 'Common',
    }))
    const big = build(data, cols)
    const meta = [{ id: 'team', header: 'Team' }]
    const counts = () =>
      Object.fromEntries(
        getSearchSuggestions('team:', 5, meta, big).items.map((i) => [
          i.label,
          Number(i.detail),
        ])
      )

    const first = getSearchSuggestions('team:', 5, meta, big)
    expect(first.counting).toEqual(['team'])
    expect(counts()).toEqual({
      Common: SUGGESTION_CHUNK * 0.75,
      Rare: SUGGESTION_CHUNK * 0.25,
    })

    expect(countMoreSuggestionValues(big, ['team'])).toBe(false)
    expect(countMoreSuggestionValues(big, ['team'])).toBe(true)
    expect(getSearchSuggestions('team:', 5, meta, big).counting).toBeNull()
    const rare = data.filter((r) => r.team === 'Rare').length
    expect(counts()).toEqual({ Common: total - rare, Rare: rare })
  })

  it('counts afresh when the table loads new rows', () => {
    const cols = [{ id: 'team', header: 'Team', accessorKey: 'team' }]
    const meta = [{ id: 'team', header: 'Team' }]
    const before = build([{ team: 'Old' }], cols)
    const after = build([{ team: 'New' }], cols)
    expect(getSearchSuggestions('team:', 5, meta, before).items[0].label).toBe(
      'Old'
    )
    expect(getSearchSuggestions('team:', 5, meta, after).items[0].label).toBe(
      'New'
    )
  })
})
