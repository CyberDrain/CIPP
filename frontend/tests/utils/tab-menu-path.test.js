import { describe, it, expect } from 'vitest'
import { getMenuPathname } from '../../src/utils/tab-menu-path'
import { nativeMenuItems } from '../../src/layouts/config'

describe('getMenuPathname', () => {
  it('keeps a page that has its own menu entry', () => {
    expect(
      getMenuPathname('/identity/administration/users', nativeMenuItems)
    ).toBe('/identity/administration/users')
    expect(
      getMenuPathname('/identity/administration/groups/edit', nativeMenuItems)
    ).toBe('/identity/administration/groups/edit')
  })

  it('points a template tab and its edit page at the page that carries the tab', () => {
    expect(
      getMenuPathname(
        '/identity/administration/group-templates',
        nativeMenuItems
      )
    ).toBe('/identity/administration/groups')
    expect(
      getMenuPathname('/tenant/conditional/list-template/edit', nativeMenuItems)
    ).toBe('/tenant/conditional/list-policies')
  })

  it('leaves a page that is neither in the menu nor a tab alone', () => {
    expect(getMenuPathname('/unknown/page', nativeMenuItems)).toBe(
      '/unknown/page'
    )
  })
})
