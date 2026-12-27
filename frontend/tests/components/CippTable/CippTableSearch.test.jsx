import React, { useState } from 'react'
import { describe, it, expect, vi } from 'vitest'
import { screen, waitFor, within } from '@testing-library/react'
import userEvent from '@testing-library/user-event'
import { renderWithProviders, settingsWith } from '../../test-utils'
import { CippDataTable } from '../../../src/components/CippTable/CippDataTable'
import { SettingsContext } from '../../../src/contexts/settings-context'
import { SUGGESTION_CHUNK } from '../../../src/utils/table-search'

vi.mock('../../../src/api/ApiCall', async () =>
  (await import('../../mocks/api-call')).apiCallMock()
)
import {
  api,
  getResult,
  paginatedResult,
  postResult,
} from '../../mocks/api-call'

const rows = [
  { displayName: 'Alice Smith', mail: 'alice@contoso.com', department: 'IT' },
  { displayName: 'Bob Johnson', mail: 'bob@fabrikam.com', department: 'Sales' },
  {
    displayName: 'Carol Williams',
    mail: 'carol@contoso.com',
    department: 'Sales Ops',
  },
]
const tableData = paginatedResult(rows)
const emptyGetResult = getResult({ isSuccess: false })
api.get = () => emptyGetResult
// StaticData* stays idle so the data prop drives the table
const idlePaginated = paginatedResult([], { isSuccess: false })
api.paginated = (opts) =>
  opts.queryKey?.startsWith('StaticData') ? idlePaginated : tableData
api.post = postResult()

const PAGE = 'SearchTest'

// Settings that keep what the table writes, as the real provider does
function SettingsHarness({ initial, onUpdate, onLastUsedFilter, children }) {
  const [state, setState] = useState(initial)
  const value = {
    ...settingsWith(state),
    handleUpdate: (update) => {
      onUpdate?.(update)
      setState((prev) => ({ ...prev, ...update }))
    },
    setLastUsedFilter: (page, filter) => {
      onLastUsedFilter?.(page, filter)
      setState((prev) => ({
        ...prev,
        lastUsedFilters: { ...prev.lastUsedFilters, [page]: filter },
      }))
    },
  }
  return (
    <SettingsContext.Provider value={value}>
      {children}
    </SettingsContext.Provider>
  )
}

function renderTable({
  settings = {},
  onUpdate,
  onLastUsedFilter,
  ...props
} = {}) {
  return renderWithProviders(
    <SettingsHarness
      initial={settings}
      onUpdate={onUpdate}
      onLastUsedFilter={onLastUsedFilter}
    >
      <CippDataTable
        api={{
          url: '/api/ListGraphRequest',
          dataKey: 'Results',
          data: { Endpoint: 'users' },
        }}
        queryKey="SearchTest"
        simpleColumns={['displayName', 'mail', 'department']}
        filters={[]}
        maxHeightOffset="100px"
        persistenceKey={PAGE}
        {...props}
      />
    </SettingsHarness>
  )
}

// jsdom renders no row cells, so the pager's row count is what the search left showing;
// tests/utils/table-search.test.js pins which rows each search keeps.
const expectRows = (names) =>
  waitFor(() =>
    expect(
      screen.getByText(
        names.length ? `1-${names.length} of ${names.length}` : '0-0 of 0'
      )
    ).toBeInTheDocument()
  )

const searchBox = () => screen.getByPlaceholderText(/^Search( \(.+\))?\.\.\.$/)

async function chooseMode(user, label) {
  await user.click(screen.getByRole('button', { name: 'Search options' }))
  await user.click(await screen.findByRole('menuitem', { name: label }))
}

async function openFilters(user) {
  await user.click(screen.getByRole('button', { name: /Filters/ }))
  return screen.findByRole('menu')
}

describe('table search modes', () => {
  it('offers every mode', async () => {
    const user = userEvent.setup()
    renderTable()
    await screen.findByText('1-3 of 3')

    await user.click(screen.getByRole('button', { name: 'Search options' }))
    const menu = await screen.findByRole('menu')
    expect(
      within(menu)
        .getAllByRole('menuitem')
        .map((i) => i.textContent)
    ).toEqual([
      'Contains',
      'Starts with',
      'Exact match',
      'Does not contain',
      'Regex',
    ])
  }, 30000)

  it('refilters the typed search when the mode changes, without retyping', async () => {
    const user = userEvent.setup()
    renderTable()
    await screen.findByText('1-3 of 3')

    await user.type(screen.getByPlaceholderText('Search...'), 'sales')
    await expectRows(['Bob Johnson', 'Carol Williams'])

    await chooseMode(user, 'Exact match')
    expect(screen.getByPlaceholderText('Search (Exact match)...')).toHaveValue(
      'sales'
    )
    await expectRows(['Bob Johnson'])

    await chooseMode(user, 'Does not contain')
    await expectRows(['Alice Smith'])

    await chooseMode(user, 'Starts with')
    await expectRows(['Bob Johnson', 'Carol Williams'])

    await chooseMode(user, 'Contains')
    expect(screen.getByPlaceholderText('Search...')).toHaveValue('sales')
    await expectRows(['Bob Johnson', 'Carol Williams'])
  }, 30000)

  it('searches with the chosen mode as the user types', async () => {
    const user = userEvent.setup()
    renderTable()
    await screen.findByText('1-3 of 3')

    await chooseMode(user, 'Regex')
    await user.type(
      screen.getByPlaceholderText('Search (Regex)...'),
      '@contoso\\.com$'
    )
    await expectRows(['Alice Smith', 'Carol Williams'])
  }, 30000)

  it('marks a mode other than Contains on the search button', async () => {
    const user = userEvent.setup()
    renderTable()
    await screen.findByText('1-3 of 3')

    await chooseMode(user, 'Regex')
    await user.click(screen.getByRole('button', { name: 'Search options' }))
    const selected = within(await screen.findByRole('menu')).getByRole(
      'menuitem',
      {
        name: 'Regex',
      }
    )
    expect(selected).toHaveClass('Mui-selected')
  }, 30000)
})

describe('table search syntax', () => {
  it.each([
    ['department:sales', ['Bob Johnson', 'Carol Williams']],
    ['displayname:carol', ['Carol Williams']],
    ['-contoso', ['Bob Johnson']],
    ['contoso -department:it', ['Carol Williams']],
    ['"sales ops"', ['Carol Williams']],
    ['contoso sales', ['Carol Williams']],
  ])(
    'filters %s',
    async (query, expected) => {
      const user = userEvent.setup()
      renderTable()
      await screen.findByText('1-3 of 3')

      await user.type(screen.getByPlaceholderText('Search...'), query)
      await expectRows(expected)
    },
    30000
  )
})

describe('saved searches', () => {
  it('saves the search and its mode to this page, then marks it active', async () => {
    const user = userEvent.setup()
    const onUpdate = vi.fn()
    renderTable({ onUpdate })
    await screen.findByText('1-3 of 3')

    await chooseMode(user, 'Does not contain')
    await user.type(
      screen.getByPlaceholderText('Search (Does not contain)...'),
      'contoso'
    )
    await expectRows(['Bob Johnson'])

    await openFilters(user)
    await user.click(
      screen.getByRole('menuitem', { name: 'Save current search' })
    )
    const dialog = await screen.findByRole('dialog', { name: 'Save search' })
    expect(within(dialog).getByText(/Does not contain/)).toBeInTheDocument()
    const name = within(dialog).getByLabelText('Name')
    expect(name).toHaveValue('contoso')
    await user.clear(name)
    await user.type(name, 'Outside contoso')
    await user.click(within(dialog).getByRole('button', { name: 'Save' }))

    await waitFor(() =>
      expect(screen.queryByRole('dialog')).not.toBeInTheDocument()
    )
    expect(onUpdate).toHaveBeenCalledWith({
      savedSearches: {
        [PAGE]: [
          expect.objectContaining({
            filterName: 'Outside contoso',
            value: 'contoso',
            mode: 'notContains',
            type: 'global',
            saved: true,
          }),
        ],
      },
    })
    expect(
      screen.getByRole('button', { name: 'Filters (1)' })
    ).toBeInTheDocument()
    const menu = await openFilters(user)
    expect(
      within(menu).getByRole('menuitem', { name: /Outside contoso/ })
    ).toBeInTheDocument()
  }, 30000)

  it('saves with Enter and refuses an empty name', async () => {
    const user = userEvent.setup()
    const onUpdate = vi.fn()
    renderTable({ onUpdate })
    await screen.findByText('1-3 of 3')

    await user.type(screen.getByPlaceholderText('Search...'), 'smith')
    await openFilters(user)
    await user.click(
      screen.getByRole('menuitem', { name: 'Save current search' })
    )
    const dialog = await screen.findByRole('dialog', { name: 'Save search' })
    const name = within(dialog).getByLabelText('Name')
    await user.clear(name)
    expect(within(dialog).getByRole('button', { name: 'Save' })).toBeDisabled()
    await user.type(name, '{Enter}')
    expect(onUpdate).not.toHaveBeenCalled()

    await user.type(name, 'Smiths{Enter}')
    await waitFor(() => expect(onUpdate).toHaveBeenCalledTimes(1))
  }, 30000)

  it('cancelling the dialog saves nothing', async () => {
    const user = userEvent.setup()
    const onUpdate = vi.fn()
    renderTable({ onUpdate })
    await screen.findByText('1-3 of 3')

    await user.type(screen.getByPlaceholderText('Search...'), 'smith')
    await openFilters(user)
    await user.click(
      screen.getByRole('menuitem', { name: 'Save current search' })
    )
    const dialog = await screen.findByRole('dialog', { name: 'Save search' })
    await user.click(within(dialog).getByRole('button', { name: 'Cancel' }))
    await waitFor(() =>
      expect(screen.queryByRole('dialog')).not.toBeInTheDocument()
    )
    expect(onUpdate).not.toHaveBeenCalled()
  }, 30000)

  it('cannot save an empty search', async () => {
    const user = userEvent.setup()
    renderTable()
    await screen.findByText('1-3 of 3')

    await openFilters(user)
    expect(
      screen.getByRole('menuitem', { name: 'Save current search' })
    ).toHaveAttribute('aria-disabled', 'true')
  }, 30000)

  it('is not offered on a table with no page to save to', async () => {
    const user = userEvent.setup()
    // jsdom's route is '/', so without a persistenceKey the table has no page name
    renderTable({ persistenceKey: undefined })
    await screen.findByText('1-3 of 3')

    await user.type(screen.getByPlaceholderText('Search...'), 'smith')
    await openFilters(user)
    expect(
      screen.queryByRole('menuitem', { name: 'Save current search' })
    ).toBeNull()
  }, 30000)

  const saved = {
    id: 'saved-1',
    filterName: 'Not contoso',
    value: 'contoso',
    mode: 'notContains',
    type: 'global',
    saved: true,
  }

  it('applies a saved search with its mode, and clears it when chosen again', async () => {
    const user = userEvent.setup()
    renderTable({ settings: { savedSearches: { [PAGE]: [saved] } } })
    await screen.findByText('1-3 of 3')

    await openFilters(user)
    await user.click(screen.getByRole('menuitem', { name: /Not contoso/ }))
    expect(
      await screen.findByPlaceholderText('Search (Does not contain)...')
    ).toHaveValue('contoso')
    await expectRows(['Bob Johnson'])

    await openFilters(user)
    await user.click(screen.getByRole('menuitem', { name: /Not contoso/ }))
    await expectRows(['Alice Smith', 'Bob Johnson', 'Carol Williams'])
    expect(searchBox()).toHaveValue('')
  }, 30000)

  it('only lists saved searches for their own page', async () => {
    const user = userEvent.setup()
    renderTable({ settings: { savedSearches: { OtherPage: [saved] } } })
    await screen.findByText('1-3 of 3')

    const menu = await openFilters(user)
    expect(
      within(menu).queryByRole('menuitem', { name: /Not contoso/ })
    ).toBeNull()
  }, 30000)

  it('deletes a saved search without applying it', async () => {
    const user = userEvent.setup()
    const onUpdate = vi.fn()
    renderTable({ onUpdate, settings: { savedSearches: { [PAGE]: [saved] } } })
    await screen.findByText('1-3 of 3')

    await openFilters(user)
    await user.click(
      screen.getByRole('button', { name: 'Delete saved search Not contoso' })
    )
    expect(onUpdate).toHaveBeenCalledWith({ savedSearches: { [PAGE]: [] } })
    await waitFor(() =>
      expect(screen.queryByRole('menuitem', { name: /Not contoso/ })).toBeNull()
    )
    expect(searchBox()).toHaveValue('')
    await expectRows(['Alice Smith', 'Bob Johnson', 'Carol Williams'])
  }, 30000)

  it('deleting the active saved search clears its Filters count', async () => {
    const user = userEvent.setup()
    renderTable({ settings: { savedSearches: { [PAGE]: [saved] } } })
    await screen.findByText('1-3 of 3')

    await openFilters(user)
    await user.click(screen.getByRole('menuitem', { name: /Not contoso/ }))
    await screen.findByRole('button', { name: 'Filters (1)' })
    await openFilters(user)
    await user.click(
      screen.getByRole('button', { name: 'Delete saved search Not contoso' })
    )
    await waitFor(() =>
      expect(
        screen.queryByRole('button', { name: 'Filters (1)' })
      ).not.toBeInTheDocument()
    )
  }, 30000)
})

describe('presets, reset and restore with a mode', () => {
  it('applies a page preset that sets a mode', async () => {
    const user = userEvent.setup()
    renderTable({
      filters: [
        {
          filterName: 'Exact sales',
          value: 'sales',
          type: 'global',
          mode: 'equals',
        },
      ],
    })
    await screen.findByText('1-3 of 3')

    await openFilters(user)
    await user.click(screen.getByRole('menuitem', { name: 'Exact sales' }))
    expect(
      await screen.findByPlaceholderText('Search (Exact match)...')
    ).toHaveValue('sales')
    await expectRows(['Bob Johnson'])
  }, 30000)

  it('a page preset without a mode searches with Contains', async () => {
    const user = userEvent.setup()
    renderTable({
      filters: [{ filterName: 'Sales', value: 'sales', type: 'global' }],
    })
    await screen.findByText('1-3 of 3')

    await chooseMode(user, 'Regex')
    await openFilters(user)
    await user.click(screen.getByRole('menuitem', { name: 'Sales' }))
    expect(await screen.findByPlaceholderText('Search...')).toHaveValue('sales')
    await expectRows(['Bob Johnson', 'Carol Williams'])
  }, 30000)

  it('reset all filters clears the search and returns to Contains', async () => {
    const user = userEvent.setup()
    renderTable()
    await screen.findByText('1-3 of 3')

    await chooseMode(user, 'Regex')
    await user.type(screen.getByPlaceholderText('Search (Regex)...'), '^bob')
    await expectRows(['Bob Johnson'])
    await openFilters(user)
    await user.click(
      screen.getByRole('menuitem', { name: 'Reset all filters' })
    )
    expect(await screen.findByPlaceholderText('Search...')).toHaveValue('')
    await expectRows(['Alice Smith', 'Bob Johnson', 'Carol Williams'])
  }, 30000)

  it('restores a remembered search with its mode', async () => {
    renderTable({
      settings: {
        persistFilters: true,
        lastUsedFilters: {
          [PAGE]: {
            graph: null,
            table: {
              id: 'saved-1',
              name: 'Not contoso',
              type: 'global',
              value: 'contoso',
              mode: 'notContains',
            },
          },
        },
      },
    })
    expect(
      await screen.findByPlaceholderText(
        'Search (Does not contain)...',
        {},
        { timeout: 5000 }
      )
    ).toHaveValue('contoso')
    await expectRows(['Bob Johnson'])
  }, 30000)

  it('remembers a saved search with its mode when filters are kept', async () => {
    const user = userEvent.setup()
    const onLastUsedFilter = vi.fn()
    renderTable({
      onLastUsedFilter,
      settings: { persistFilters: true, lastUsedFilters: {} },
    })
    await screen.findByText('1-3 of 3')

    await chooseMode(user, 'Starts with')
    await user.type(
      screen.getByPlaceholderText('Search (Starts with)...'),
      'bob'
    )
    await openFilters(user)
    await user.click(
      screen.getByRole('menuitem', { name: 'Save current search' })
    )
    await user.click(
      within(await screen.findByRole('dialog')).getByRole('button', {
        name: 'Save',
      })
    )
    // the remembered slot is what the restore test above reads back on the next visit
    await waitFor(() =>
      expect(onLastUsedFilter).toHaveBeenLastCalledWith(PAGE, {
        graph: null,
        table: expect.objectContaining({
          type: 'global',
          value: 'bob',
          mode: 'startsWith',
        }),
      })
    )
  }, 30000)
})

describe('search suggestions', () => {
  const options = () =>
    within(screen.getByRole('listbox', { name: 'Search suggestions' }))
      .getAllByRole('option')
      .map((o) => o.textContent)

  it('suggests a column, then its values, and filters on the one chosen', async () => {
    const user = userEvent.setup()
    renderTable()
    await screen.findByText('1-3 of 3')

    const box = screen.getByRole('combobox', { name: 'Search' })
    await user.type(box, 'dep')
    expect(box).toHaveAttribute('aria-expanded', 'true')
    expect(options()).toEqual(['Departmentdepartment:'])

    await user.keyboard('{ArrowDown}{Enter}')
    expect(box).toHaveValue('department:')
    // each value with how many rows hold it
    expect(options()).toEqual(['IT1', 'Sales1', 'Sales Ops1'])

    await user.keyboard('{ArrowDown}{ArrowDown}{ArrowDown}')
    expect(screen.getByRole('option', { name: /Sales Ops/ })).toHaveAttribute(
      'aria-selected',
      'true'
    )
    await user.keyboard('{Enter}')
    expect(box).toHaveValue('department:"Sales Ops" ')
    await expectRows(['Carol Williams'])
    expect(screen.queryByRole('listbox')).not.toBeInTheDocument()
  }, 30000)

  it('narrows values as the user types and accepts with Tab', async () => {
    const user = userEvent.setup()
    renderTable()
    await screen.findByText('1-3 of 3')

    const box = screen.getByRole('combobox', { name: 'Search' })
    await user.type(box, 'department:sa')
    expect(options()).toEqual(['Sales1', 'Sales Ops1'])
    await user.keyboard('{ArrowDown}{Tab}')
    expect(box).toHaveValue('department:Sales ')
    expect(box).toHaveFocus()
    await expectRows(['Bob Johnson', 'Carol Williams'])
  }, 30000)

  it('accepts a suggestion clicked with the mouse and keeps focus in the box', async () => {
    const user = userEvent.setup()
    renderTable()
    await screen.findByText('1-3 of 3')

    const box = screen.getByRole('combobox', { name: 'Search' })
    await user.type(box, '-dep')
    await user.click(screen.getByRole('option', { name: /Department/ }))
    expect(box).toHaveValue('-department:')
    expect(box).toHaveFocus()
    await user.click(screen.getByRole('option', { name: /^IT/ }))
    expect(box).toHaveValue('-department:IT ')
    await expectRows(['Bob Johnson', 'Carol Williams'])
  }, 30000)

  it('highlights nothing until an arrow key, so Enter only closes the list', async () => {
    const user = userEvent.setup()
    renderTable()
    await screen.findByText('1-3 of 3')

    const box = screen.getByRole('combobox', { name: 'Search' })
    await user.type(box, 'dep')
    for (const option of screen.getAllByRole('option')) {
      expect(option).toHaveAttribute('aria-selected', 'false')
    }
    await user.keyboard('{Enter}')
    expect(box).toHaveValue('dep')
    expect(screen.queryByRole('listbox')).not.toBeInTheDocument()
  }, 30000)

  it('wraps the highlight with the arrow keys', async () => {
    const user = userEvent.setup()
    renderTable()
    await screen.findByText('1-3 of 3')

    await user.type(
      screen.getByRole('combobox', { name: 'Search' }),
      'department:'
    )
    await user.keyboard('{ArrowUp}')
    expect(screen.getByRole('option', { name: /Sales Ops/ })).toHaveAttribute(
      'aria-selected',
      'true'
    )
    await user.keyboard('{ArrowDown}')
    expect(screen.getByRole('option', { name: /^IT/ })).toHaveAttribute(
      'aria-selected',
      'true'
    )
  }, 30000)

  it('closes with Escape and when the box loses focus, and reopens on typing', async () => {
    const user = userEvent.setup()
    renderTable()
    await screen.findByText('1-3 of 3')

    const box = screen.getByRole('combobox', { name: 'Search' })
    await user.type(box, 'dep')
    await user.keyboard('{Escape}')
    expect(screen.queryByRole('listbox')).not.toBeInTheDocument()
    // Enter with the list closed changes nothing
    await user.keyboard('{Enter}')
    expect(box).toHaveValue('dep')

    await user.type(box, 'a')
    expect(screen.getByRole('listbox')).toBeInTheDocument()
    await user.click(document.body)
    expect(screen.queryByRole('listbox')).not.toBeInTheDocument()
  }, 30000)

  it('suggests nothing for plain words or an unknown column', async () => {
    const user = userEvent.setup()
    renderTable()
    await screen.findByText('1-3 of 3')

    const box = screen.getByRole('combobox', { name: 'Search' })
    await user.type(box, 'zzz')
    expect(screen.queryByRole('listbox')).not.toBeInTheDocument()
    expect(box).toHaveAttribute('aria-expanded', 'false')
    await user.clear(box)
    await user.type(box, 'nosuch:')
    expect(screen.queryByRole('listbox')).not.toBeInTheDocument()
  }, 30000)

  it('replaces only the word the caret is in', async () => {
    const user = userEvent.setup()
    renderTable()
    await screen.findByText('1-3 of 3')

    const box = screen.getByRole('combobox', { name: 'Search' })
    await user.type(box, 'contoso dep -bob')
    // put the caret back at the end of "dep"
    box.setSelectionRange(11, 11)
    await user.keyboard('{ArrowLeft}{ArrowRight}')
    await user.click(screen.getByRole('option', { name: /Department/ }))
    expect(box).toHaveValue('contoso department: -bob')
  }, 30000)
})

describe('search suggestions on a large table', () => {
  it('finishes counting a column between keystrokes and shows exact counts', async () => {
    const user = userEvent.setup()
    // one row past the first counting step
    const bigRows = Array.from({ length: SUGGESTION_CHUNK + 1 }, (_, i) => ({
      team: i % 4 === 0 ? 'Rare' : 'Common',
    }))
    renderWithProviders(
      <CippDataTable
        data={bigRows}
        queryKey="StaticDataBig"
        simpleColumns={['team']}
        title="Big"
        maxHeightOffset="100px"
      />
    )
    const box = await screen.findByRole('combobox', { name: 'Search' })
    await user.type(box, 'team:')
    await waitFor(() =>
      expect(screen.getByRole('option', { name: /^Rare/ })).toHaveTextContent(
        `Rare${Math.ceil((SUGGESTION_CHUNK + 1) / 4)}`
      )
    )
    expect(screen.getByRole('option', { name: /^Common/ })).toHaveTextContent(
      `Common${SUGGESTION_CHUNK - Math.ceil((SUGGESTION_CHUNK + 1) / 4) + 1}`
    )
  }, 60000)
})
