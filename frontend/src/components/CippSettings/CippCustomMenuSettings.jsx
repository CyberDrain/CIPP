import { useEffect, useState } from 'react'
import {
  Box,
  Button,
  Checkbox,
  Chip,
  Collapse,
  IconButton,
  Stack,
  Typography,
} from '@mui/material'
import { Grid } from '@mui/system'
import { useFieldArray, useForm, useWatch } from 'react-hook-form'
import { ApiGetCall, ApiPostCall } from '../../api/ApiCall'
import { nativeMenuItems } from '../../layouts/config'
import { CippIcons } from '../../utils/icon-registry'
import { isMenuPageShown } from '../../utils/filter-menu-items'
import { menuPages } from '../../utils/menu-pages'
import CippButtonCard from '../CippCards/CippButtonCard'
import CippFormComponent from '../CippComponents/CippFormComponent'
import { CippApiResults } from '../CippComponents/CippApiResults'

const allPaths = menuPages.map((page) => page.value)

const pathsUnder = (item) =>
  item.items?.length ? item.items.flatMap(pathsUnder) : [item.path]

const MenuTreeItem = ({ item, depth, shown, known, onToggle }) => {
  const [open, setOpen] = useState(false)
  const paths = pathsUnder(item)
  const shownCount = paths.filter((path) => shown.has(path)).length
  const isNew = known !== null && paths.some((path) => !known.has(path))
  const isGroup = item.items?.length > 0

  return (
    <>
      <Stack
        direction="row"
        spacing={0.5}
        sx={{ alignItems: 'center', pl: depth * 3 }}
      >
        {isGroup ? (
          <IconButton
            size="small"
            aria-label={open ? `Collapse ${item.title}` : `Expand ${item.title}`}
            aria-expanded={open}
            onClick={() => setOpen(!open)}
          >
            {open ? (
              <CippIcons.KeyboardArrowDown fontSize="small" />
            ) : (
              <CippIcons.KeyboardArrowRight fontSize="small" />
            )}
          </IconButton>
        ) : (
          <Box sx={{ width: 30 }} />
        )}
        <Checkbox
          size="small"
          checked={shownCount === paths.length}
          indeterminate={shownCount > 0 && shownCount < paths.length}
          onChange={(event) => onToggle(paths, event.target.checked)}
          slotProps={{ input: { 'aria-label': `Show ${item.title}` } }}
        />
        <Typography
          variant="body2"
          sx={{ fontWeight: depth === 0 ? 600 : 400 }}
        >
          {item.title}
        </Typography>
        {isGroup && (
          <Typography variant="caption" color="text.secondary">
            {shownCount} of {paths.length}
          </Typography>
        )}
        {isNew && <Chip label="New" size="small" color="primary" />}
      </Stack>
      {isGroup && (
        <Collapse in={open} unmountOnExit>
          {item.items.map((child) => (
            <MenuTreeItem
              key={child.path ?? child.title}
              item={child}
              depth={depth + 1}
              shown={shown}
              known={known}
              onToggle={onToggle}
            />
          ))}
        </Collapse>
      )}
    </>
  )
}

export const CippCustomMenuSettings = () => {
  const [selected, setSelected] = useState(0)
  const savedMenus = ApiGetCall({
    url: '/api/ExecCustomMenus',
    queryKey: 'customMenus',
  })
  const saveMenus = ApiPostCall({
    relatedQueryKeys: ['customMenus', 'userSettings'],
  })
  const formControl = useForm({
    mode: 'onChange',
    defaultValues: { menus: [] },
  })
  const { fields, append, remove, swap } = useFieldArray({
    control: formControl.control,
    name: 'menus',
  })
  const menus = useWatch({ control: formControl.control, name: 'menus' })

  useEffect(() => {
    if (!savedMenus.data) return
    formControl.reset({
      menus: (savedMenus.data.Results ?? []).map((menu) => ({
        name: menu.name,
        roles: (menu.roles ?? []).map((role) => ({ label: role, value: role })),
        autoAdd: menu.autoAdd === true,
        shown: allPaths.filter((path) => isMenuPageShown(path, menu)),
        known: menu.known ?? [],
      })),
    })
  }, [savedMenus.dataUpdatedAt])

  const handleSave = formControl.handleSubmit((values) => {
    saveMenus.mutate({
      url: '/api/ExecCustomMenus',
      data: {
        menus: values.menus.map((menu) => ({
          name: menu.name,
          roles: (menu.roles ?? []).map((role) => role.value),
          autoAdd: menu.autoAdd === true,
          shown: menu.shown ?? [],
          known: allPaths,
        })),
      },
    })
  })

  const current = menus?.[selected]
  const shown = new Set(current?.shown ?? [])
  // A menu that was never saved has nothing to compare against, so nothing in it is new
  const known = current?.known ? new Set(current.known) : null

  const handleToggle = (paths, show) => {
    const next = new Set(shown)
    paths.forEach((path) => (show ? next.add(path) : next.delete(path)))
    formControl.setValue(
      `menus.${selected}.shown`,
      allPaths.filter((path) => next.has(path)),
      { shouldDirty: true }
    )
  }

  return (
    <CippButtonCard
      title="Custom Menus"
      isFetching={savedMenus.isLoading}
      CardButton={
        <Stack direction="row" spacing={1}>
          <Button
            variant="contained"
            size="small"
            onClick={handleSave}
            disabled={saveMenus.isPending}
          >
            Save Menus
          </Button>
          <Button
            size="small"
            disabled={fields.length >= 25}
            startIcon={<CippIcons.Add fontSize="small" />}
            onClick={() => {
              append({
                name: '',
                roles: [],
                autoAdd: true,
                shown: allPaths,
                known: null,
              })
              setSelected(fields.length)
            }}
          >
            Add Menu
          </Button>
        </Stack>
      }
    >
      <Stack spacing={2}>
        <Typography variant="body2">
          A custom menu hides the pages a team does not use. Users with one of
          the menu&apos;s roles see it instead of the full menu. When a user
          has roles on several menus, the first menu in this list is used. A
          menu only changes the sidebar: permissions still decide which pages
          a user can open.
        </Typography>
        <Grid container spacing={3}>
          <Grid size={{ xs: 12, md: 4 }}>
            <Stack spacing={1}>
              {fields.map((field, index) => (
                <Stack
                  key={field.id}
                  direction="row"
                  spacing={0.5}
                  sx={{ alignItems: 'center' }}
                >
                  <Button
                    fullWidth
                    variant={index === selected ? 'contained' : 'outlined'}
                    color={index === selected ? 'primary' : 'inherit'}
                    sx={{ justifyContent: 'flex-start', textAlign: 'left' }}
                    onClick={() => setSelected(index)}
                  >
                    {menus?.[index]?.name || 'Untitled menu'}
                  </Button>
                  <IconButton
                    size="small"
                    aria-label="Move menu up"
                    title="Move menu up"
                    disabled={index === 0}
                    onClick={() => {
                      swap(index, index - 1)
                      setSelected(index - 1)
                    }}
                  >
                    <CippIcons.KeyboardArrowUp fontSize="small" />
                  </IconButton>
                  <IconButton
                    size="small"
                    aria-label="Move menu down"
                    title="Move menu down"
                    disabled={index === fields.length - 1}
                    onClick={() => {
                      swap(index, index + 1)
                      setSelected(index + 1)
                    }}
                  >
                    <CippIcons.KeyboardArrowDown fontSize="small" />
                  </IconButton>
                  <IconButton
                    size="small"
                    aria-label="Remove menu"
                    title="Remove menu"
                    onClick={() => {
                      remove(index)
                      setSelected(0)
                    }}
                  >
                    <CippIcons.Delete fontSize="small" />
                  </IconButton>
                </Stack>
              ))}
              {fields.length === 0 && (
                <Typography variant="body2" color="text.secondary">
                  No custom menus yet. Everyone sees the full menu.
                </Typography>
              )}
            </Stack>
          </Grid>
          {fields[selected] && (
            <Grid size={{ xs: 12, md: 8 }} key={fields[selected].id}>
              <Stack spacing={2}>
                <CippFormComponent
                  type="textField"
                  name={`menus.${selected}.name`}
                  label="Menu name"
                  formControl={formControl}
                  validators={{ required: 'A menu needs a name' }}
                />
                <CippFormComponent
                  type="autoComplete"
                  name={`menus.${selected}.roles`}
                  label="Shown to roles"
                  placeholder="No roles yet, so nobody sees this menu"
                  api={{
                    url: '/api/ListCustomRole',
                    queryKey: 'CustomRoleList',
                    labelField: 'RoleName',
                    valueField: 'RoleName',
                  }}
                  multiple={true}
                  creatable={false}
                  formControl={formControl}
                />
                <CippFormComponent
                  type="switch"
                  name={`menus.${selected}.autoAdd`}
                  label="Automatically add new menu items"
                  formControl={formControl}
                />
                <Typography variant="body2" color="text.secondary">
                  {current?.autoAdd
                    ? 'Pages added to CIPP in a later update appear in this menu.'
                    : 'Pages added to CIPP in a later update stay hidden until you tick them here.'}
                </Typography>
                <Box>
                  <Typography variant="subtitle2">
                    Pages in this menu ({shown.size} of {allPaths.length})
                  </Typography>
                  {nativeMenuItems.map((item) => (
                    <MenuTreeItem
                      key={item.path ?? item.title}
                      item={item}
                      depth={0}
                      shown={shown}
                      known={known}
                      onToggle={handleToggle}
                    />
                  ))}
                </Box>
              </Stack>
            </Grid>
          )}
        </Grid>
        <CippApiResults apiObject={saveMenus} />
      </Stack>
    </CippButtonCard>
  )
}

export default CippCustomMenuSettings
