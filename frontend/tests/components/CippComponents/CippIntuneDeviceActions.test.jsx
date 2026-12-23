import { describe, expect, it } from 'vitest'
import {
  getBecIntuneDeviceActions,
  getIntuneDeviceActions,
} from '../../../src/components/CippComponents/CippIntuneDeviceActions'

const windowsRow = { id: 'device-1', deviceName: 'WIN-1', operatingSystem: 'Windows' }
const macRow = { id: 'device-2', deviceName: 'MAC-1', operatingSystem: 'macOS' }

const getActions = () => getIntuneDeviceActions({ tenantFilter: 'contoso.onmicrosoft.com' })

const findWipeActions = (actions) => actions.filter((action) => action.label === 'Wipe Device')

describe('getIntuneDeviceActions wipe/reset consolidation', () => {
  it('hides the Windows wipe entry for a macOS row and shows it for a Windows row', () => {
    const actions = getActions()
    const windowsWipe = findWipeActions(actions).find(
      (action) => action.data?.keepUserData === false && !action.fields?.some((f) => f.name === 'macOsUnlockCode')
    )
    expect(windowsWipe).toBeDefined()
    expect(windowsWipe.hideCondition(macRow)).toBe(true)
    expect(windowsWipe.hideCondition(windowsRow)).toBe(false)
  })

  it('hides the macOS wipe entry for a Windows row and shows it for a macOS row', () => {
    const actions = getActions()
    const macWipe = findWipeActions(actions).find((action) =>
      action.fields?.some((f) => f.name === 'macOsUnlockCode')
    )
    expect(macWipe).toBeDefined()
    expect(macWipe.hideCondition(windowsRow)).toBe(true)
    expect(macWipe.hideCondition(macRow)).toBe(false)
  })

  it('keeps the Autopilot Reset payload as keepUserData:false, keepEnrollmentData:true', () => {
    const actions = getActions()
    const autopilotReset = actions.find((action) => action.label === 'Autopilot Reset')
    expect(autopilotReset).toBeDefined()
    expect(autopilotReset.data).toMatchObject({
      GUID: 'id',
      Action: 'wipe',
      keepUserData: false,
      keepEnrollmentData: true,
    })
    expect(autopilotReset.hideCondition(macRow)).toBe(true)
    expect(autopilotReset.hideCondition(windowsRow)).toBe(false)
  })

  it('declares the consolidated Windows wipe action with required radio fields for keepEnrollmentData and useProtectedWipe with boolean option values', () => {
    const actions = getActions()
    const windowsWipe = findWipeActions(actions).find(
      (action) => action.data?.keepUserData === false && !action.fields?.some((f) => f.name === 'macOsUnlockCode')
    )
    expect(windowsWipe).toBeDefined()

    const keepEnrollmentField = windowsWipe.fields.find((f) => f.name === 'keepEnrollmentData')
    expect(keepEnrollmentField.type).toBe('radio')
    expect(keepEnrollmentField.validators?.required).toBeTruthy()
    expect(keepEnrollmentField.options.map((o) => o.value).sort()).toEqual([false, true])

    const protectedWipeField = windowsWipe.fields.find((f) => f.name === 'useProtectedWipe')
    expect(protectedWipeField.type).toBe('radio')
    expect(protectedWipeField.validators?.required).toBeTruthy()
    expect(protectedWipeField.options.map((o) => o.value).sort()).toEqual([false, true])
  })

  it('declares the consolidated Fresh Start action with a required keepUserData radio field', () => {
    const actions = getActions()
    const freshStart = actions.find((action) => action.label === 'Fresh Start')
    expect(freshStart).toBeDefined()
    expect(freshStart.data).toMatchObject({ GUID: 'id', Action: 'cleanWindowsDevice' })

    const keepUserDataField = freshStart.fields.find((f) => f.name === 'keepUserData')
    expect(keepUserDataField.type).toBe('radio')
    expect(keepUserDataField.validators?.required).toBeTruthy()
    expect(keepUserDataField.options.map((o) => o.value).sort()).toEqual([false, true])

    expect(freshStart.hideCondition(macRow)).toBe(true)
    expect(freshStart.hideCondition(windowsRow)).toBe(false)
  })

  it('offers Remove Primary User right after Change Primary User, only on rows that have one', () => {
    const actions = getActions()
    const changeIndex = actions.findIndex((action) => action.label === 'Change Primary User')
    const removeAction = actions[changeIndex + 1]
    expect(removeAction.label).toBe('Remove Primary User')
    expect(removeAction.url).toBe('/api/ExecDeviceAction')
    expect(removeAction.data).toEqual({ GUID: 'id', Action: '!removePrimaryUser' })
    expect(removeAction.hideCondition(windowsRow)).toBe(true)
    expect(removeAction.hideCondition({ ...windowsRow, userPrincipalName: '' })).toBe(true)
    expect(removeAction.hideCondition({ ...windowsRow, userPrincipalName: 'user@contoso.com' })).toBe(false)
  })

  it('no action in the file uses a pure-OS condition any more', () => {
    const actions = getActions()
    const pureOsConditionActions = actions.filter((action) => typeof action.condition === 'function')
    expect(pureOsConditionActions).toEqual([])
  })
})

describe('getIntuneDeviceActions lock and key rotation', () => {
  const find = (label) => getActions().find((action) => action.label === label)
  const row = (operatingSystem, managedDeviceOwnerType) => ({ operatingSystem, managedDeviceOwnerType })

  it('offers Remote Lock on Apple mobile devices and corporate Android only, never in bulk', () => {
    const remoteLock = find('Remote Lock')
    expect(remoteLock.data).toEqual({ GUID: 'id', Action: 'remoteLock' })
    expect(remoteLock.hideBulk).toBe(true)
    expect(remoteLock.hideCondition(row('iOS', 'personal'))).toBe(false)
    expect(remoteLock.hideCondition(row('iPadOS', 'company'))).toBe(false)
    expect(remoteLock.hideCondition(row('Android', 'company'))).toBe(false)
    expect(remoteLock.hideCondition(row('Android', 'personal'))).toBe(true)
    expect(remoteLock.hideCondition(row('Android', undefined))).toBe(true)
    expect(remoteLock.hideCondition(row('macOS', 'company'))).toBe(true)
    expect(remoteLock.hideCondition(row('Windows', 'company'))).toBe(true)
  })

  it('offers Rotate BitLocker Keys on Windows only', () => {
    const rotate = find('Rotate BitLocker Keys')
    expect(rotate.data).toEqual({ GUID: 'id', Action: 'rotateBitLockerKeys' })
    expect(rotate.hideCondition(windowsRow)).toBe(false)
    expect(rotate.hideCondition(macRow)).toBe(true)
  })

  it('offers Rotate FileVault Key on corporate Macs only', () => {
    const rotate = find('Rotate FileVault Key')
    expect(rotate.data).toEqual({ GUID: 'id', Action: 'rotateFileVaultKey' })
    expect(rotate.hideCondition(row('macOS', 'company'))).toBe(false)
    expect(rotate.hideCondition(row('macOS', 'personal'))).toBe(true)
    expect(rotate.hideCondition(row('macOS', 'unknown'))).toBe(true)
    expect(rotate.hideCondition(row('Windows', 'company'))).toBe(true)
  })
})

describe('View in Intune link', () => {
  const link = (tenantFilter) =>
    getIntuneDeviceActions({ tenantFilter }).find((action) => action.label === 'View in Intune').link

  it('takes the tenant from the row when the selection is not a single tenant', () => {
    expect(link('AllTenants')).toContain('intune.microsoft.com/[Tenant]/')
    expect(link('group:1234')).toContain('intune.microsoft.com/[Tenant]/')
    expect(getBecIntuneDeviceActions({ tenantFilter: 'AllTenants' })[1].link).toContain(
      'intune.microsoft.com/[Tenant]/'
    )
  })

  it('uses the selected tenant otherwise', () => {
    expect(link('contoso.onmicrosoft.com')).toContain('intune.microsoft.com/contoso.onmicrosoft.com/')
  })
})
