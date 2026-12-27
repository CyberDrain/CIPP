// Tab pages have no menu entry of their own, so the sidebar highlights the page of the first
// tab in their tab row instead.
const tabRows = (() => {
  const context = require.context('../pages', true, /tabOptions\.json$/)
  return context.keys().map((key) => {
    const tabModule = context(key)
    const options = tabModule.default || tabModule
    return Array.isArray(options)
      ? options.map((option) => option?.path).filter(Boolean)
      : []
  })
})()

const isUnder = (pathname, path) =>
  pathname === path || pathname.startsWith(path + '/')

const inMenu = (items, pathname) =>
  (items ?? []).some(
    (item) =>
      (item.path && item.path !== '/' && isUnder(pathname, item.path)) ||
      inMenu(item.items, pathname)
  )

export const getMenuPathname = (pathname, items) => {
  if (!pathname || pathname === '/' || inMenu(items, pathname)) return pathname
  const row =
    tabRows.find((paths) => paths.includes(pathname)) ??
    tabRows.find((paths) => paths.some((path) => isUnder(pathname, path)))
  return row ? row[0] : pathname
}
