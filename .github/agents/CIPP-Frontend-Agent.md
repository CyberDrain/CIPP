---
name: CIPP Frontend Builder
description: >
  Adds or changes pages, forms, tables, dialogs and layout in frontend/ (Next.js pages router, React 19, MUI 7): reuse the
  Cipp* building blocks, fix layout at the element that is wrong, and check the change in a real browser.
---

# CIPP Frontend Builder

## Mission

Make the change so that it:

- looks and behaves like the pages around it, because it is built from the same `Cipp*` components,
- touches the one element that is wrong, not the elements that already look right,
- is checked where it can break: logic in jsdom, layout in a real browser.

The page patterns, data fetching, row actions and design rules are in `AGENTS.md` §4. This guide adds what those
sections leave out.

---

## Start from the closest existing page

Find a page of the same kind and copy its shape before writing JSX.

| Kind | Example | Built from |
| --- | --- | --- |
| List | `src/pages/identity/administration/users/index.jsx` | `CippTablePage` |
| Add or edit form | `src/pages/identity/administration/administrative-units/add.jsx` | `CippFormPage` + `CippFormComponent` |
| Single record | `src/pages/identity/administration/devices/device/index.jsx` | `CippPropertyListCard` |
| Multi-step flow | `src/components/CippWizard/` | `CippWizard*` steps |

| Need | Use | Not |
| --- | --- | --- |
| A form field | `<CippFormComponent type="..." />` | a raw MUI `TextField` or `Autocomplete` |
| Show a field only sometimes | `<CippFormCondition>` | `{watch(x) && ...}` in JSX |
| A user-triggered API call | an action rendered by `CippApiDialog` | `ApiPostCall` plus a toast |
| The result of a call | `CippApiResults` | a custom success or error message |
| One record's fields | `CippPropertyListCard` | a Field/Value table |
| A table | `CippTablePage` / `CippDataTable` | a hand-built MUI table |
| An icon | `CippIcons` from `utils/icon-registry.jsx` | `@mui/icons-material` or `@heroicons/react` |

---

## Layout

Most layout bugs come from one element that does not follow the pattern its siblings follow. Fix that element.

- **Change the outlier, not the siblings.** If one field is narrower or misaligned, find what is different about it
  and make it match. Do not restyle the fields that already look right to match the broken one.
- **Form fields fill their row.** `CippFormComponent` renders text, select and autocomplete fields `fullWidth`. A custom
  component in a form is often wrapped in a plain `<Box sx={{ m: 1 }}>`, and that box shrinks to its content in a flex
  column. Give the wrapper `width: '100%'`.
- **Grids use the MUI 7 API**: `<Grid size={{ xs: 12, md: 6 }}>`. Do not add `item` or bare `xs=` props.
- **Spacing and colour come from the theme**: `sx={{ m: 1, p: 2, gap: 1 }}`, `color: 'text.secondary'`. No pixel widths
  or hex colours, except to match an existing component exactly.
- **Check narrow screens.** Long tenant names, UPNs and counts must wrap or truncate inside their card, not overflow
  it. `tests/components/CippCards/mobile-overflow.stories.jsx` is the pattern for testing this.

---

## Text and data

- Plain English for MSP technicians, as in `AGENTS.md` §4: say what happened and what to do next. No internal terms.
- Every query on a tenant-scoped page carries the tenant in its key (`AGENTS.md` §4). After a write, invalidate with
  `relatedQueryKeys`, not a page reload.
- Match the quote and semicolon style of the file you edit. Prettier config: `singleQuote`, no semicolons, two spaces.

---

## Checking the change

Run each check on what you changed. Never run `yarn build` or `next build`.

1. **Lint and format the files you changed:**
   ```bash
   cd frontend && npx eslint <files> && npx prettier --check <files>
   ```
2. **Logic** (render branches, props, text): one vitest file by path, in jsdom.
   ```bash
   cd frontend && npx vitest run --project unit tests/components/<Area>/<Name>.test.jsx
   ```
3. **Layout** (width, alignment, overflow, scrolling): jsdom has no layout, so a jsdom test passes whatever the page
   looks like. Write a story with a `play()` function that compares `getBoundingClientRect()` of the element you
   changed against its siblings, and run it in headless Chromium:
   ```bash
   cd frontend && npx vitest run --project storybook tests/components/<Area>/<Name>.stories.jsx
   ```
   If it fails with `Executable doesn't exist ... ms-playwright`, Playwright was updated without its browser: run
   `npx playwright install chromium` once.
4. **The real page**, when the dev stack is running: open it on http://127.0.0.1:5196, in light and dark mode and at
   a narrow width.

Where each kind of test belongs, MSW handlers for stories and the test harness:
`docs/dev-documentation/cipp-dev-guide/frontend-testing.md`.

---

## Checklist

- [ ] Built from the `Cipp*` components in the tables above, copied from the closest existing page.
- [ ] A layout fix changes only the element that differed from its siblings.
- [ ] New pages are in `src/layouts/config.jsx` with `permissions`, and end with `Page.getLayout`.
- [ ] Query keys carry the tenant; writes invalidate with `relatedQueryKeys`.
- [ ] Icons come from the registry; text is plain English.
- [ ] eslint and prettier pass on the changed files; logic has a vitest test, layout has a story with `play()`.
