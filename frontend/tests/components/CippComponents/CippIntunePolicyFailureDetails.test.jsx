import React, { useState } from 'react'
import { describe, it, expect, vi, beforeEach } from 'vitest'
import { screen, fireEvent } from '@testing-library/react'
import { renderWithProviders } from '../../test-utils'
import {
  CippIntunePolicyDeviceCheck,
  CippIntunePolicyFailureDetails,
} from '../../../src/components/CippComponents/CippIntunePolicyFailureDetails'

// One answer per request, keyed by its detail ('' for the devices and settings). With retain, a
// request that is switched off still hands back its answer, as a cached query does.
let answers
let retain
const calls = []
vi.mock('../../../src/api/ApiCall', () => ({
  ApiGetCall: (options) => {
    calls.push(options)
    const idle = { isSuccess: false, isError: false, isFetching: false, refetch: vi.fn() }
    if (!options.waiting && !retain) return idle
    return { ...idle, ...answers[options.data.detail ?? ''] }
  },
}))

// Rows as their visible columns joined by ' | '; a row with a drawer gets a button that opens it
vi.mock('../../../src/components/CippTable/CippDataTable', () => ({
  CippDataTable: ({ title, data, simpleColumns, offCanvas, refreshFunction }) => {
    const [open, setOpen] = useState(null)
    return (
      <ul aria-label={title}>
        <li>
          <button onClick={refreshFunction}>Refresh {title}</button>
        </li>
        {data.map((item) => (
          <li key={item.id}>
            <span>{simpleColumns.map((column) => item[column] ?? '-').join(' | ')}</span>
            {offCanvas?.children && <button onClick={() => setOpen(item)}>Open {item.id}</button>}
          </li>
        ))}
        {open && <li>{offCanvas.children(open)}</li>}
      </ul>
    )
  },
}))

const ok = (Results) => ({ isSuccess: true, data: { Results } })
const loading = { isFetching: true }
const catalogRow = { id: 'p1', PolicyBaseTypeName: 'DeviceManagementConfigurationPolicy' }
const device = { IntuneDeviceId: 'd1', UserId: 'u1', DeviceName: 'PC1', ReportStatus: 'Conflict' }
const details = (status = 'Conflict') =>
  ok({
    settings: [{ settingName: 'Firewall', errorDevices: 0, conflictDevices: 2 }],
    devices: [{ ...device, ReportStatus: status }],
    errors: {},
  })
const requested = (detail) => calls.filter((call) => call.waiting && call.data.detail === detail)
const renderDetails = (row = catalogRow) =>
  renderWithProviders(<CippIntunePolicyFailureDetails row={row} tenant="contoso.com" />)
const renderCheck = (row = catalogRow, checked = device) =>
  renderWithProviders(
    <CippIntunePolicyDeviceCheck row={row} device={checked} tenant="contoso.com" />
  )

describe('CippIntunePolicyFailureDetails', () => {
  beforeEach(() => {
    calls.length = 0
    retain = false
    answers = { '': details() }
  })

  it('shows the devices and settings while the conflicting policies are still being looked up', () => {
    answers.conflicts = loading
    renderDetails()

    expect(screen.getByText('PC1 | - | Conflict | -')).toBeInTheDocument()
    expect(screen.getByText('Firewall | 0 | 2 | Looking up...')).toBeInTheDocument()
    expect(screen.getByText(/Looking up the policies in conflict/)).toBeInTheDocument()
    expect(requested('deletedPolicies')).toHaveLength(0)
  })

  it('names each conflicting policy with how many of the conflicting devices it covers', () => {
    answers.conflicts = ok({
      settings: [
        {
          settingName: 'Firewall',
          conflictingPolicies: [{ id: 'p2', name: 'Baseline', devices: 77 }],
        },
      ],
      conflictDevices: 78,
      partnerIds: ['p2'],
      unexplainedDevices: 0,
    })
    renderDetails()

    expect(screen.getByText('Firewall | 0 | 2 | Baseline (also in conflict on 77 of 78 devices)')).toBeInTheDocument()
    expect(requested('deletedPolicies')).toHaveLength(0)
  })

  it('adds a setting only the other policy reports as failing', () => {
    answers.conflicts = ok({
      settings: [
        { settingName: 'Logging', conflictingPolicies: [{ id: 'p2', name: 'Baseline', devices: 1 }] },
      ],
      conflictDevices: 1,
      partnerIds: ['p2'],
      unexplainedDevices: 0,
    })
    renderDetails()

    expect(screen.getByText('Firewall | 0 | 2 | None found')).toBeInTheDocument()
    expect(screen.getByText('Logging | - | - | Baseline (also in conflict on 1 of 1 devices)')).toBeInTheDocument()
  })

  it('checks unexplained devices for deleted policies, passing the policies already found', () => {
    answers.conflicts = ok({
      settings: [{ settingName: 'Firewall', conflictingPolicies: [] }],
      conflictDevices: 3,
      partnerIds: ['p2', 'p3'],
      unexplainedDevices: 2,
    })
    answers.deletedPolicies = ok({ deletedPolicies: ['Old policy'], devicesChecked: 2 })
    renderDetails()

    expect(screen.getByText('Firewall | 0 | 2 | None found')).toBeInTheDocument()
    expect(screen.getByText(/2 of 3 devices in conflict could not be matched/)).toBeInTheDocument()
    expect(requested('deletedPolicies')[0].data.partnerIds).toBe('p2,p3')
    expect(screen.getByText(/policies that have been deleted: Old policy/)).toBeInTheDocument()
  })

  it('shows no conflicting policies at all when the lookup fails', () => {
    answers.conflicts = { isError: true, error: { message: 'Intune said no' } }
    renderDetails()

    expect(screen.getByText('Firewall | 0 | 2 | Lookup failed')).toBeInTheDocument()
    expect(screen.getByText(/the list would be incomplete/)).toBeInTheDocument()
    expect(requested('deletedPolicies')).toHaveLength(0)
  })

  it('does not show an earlier answer while the conflicting policies are loaded again', () => {
    answers.conflicts = {
      ...ok({
        settings: [
          { settingName: 'Firewall', conflictingPolicies: [{ id: 'p2', name: 'Baseline', devices: 2 }] },
        ],
        conflictDevices: 2,
        partnerIds: ['p2'],
        unexplainedDevices: 0,
      }),
      isFetching: true,
    }
    renderDetails()

    expect(screen.getByText('Firewall | 0 | 2 | Looking up...')).toBeInTheDocument()
  })

  it('drops an earlier deleted-policy answer once the lookup before it fails', () => {
    retain = true
    answers.conflicts = { isError: true, error: { message: 'Intune said no' } }
    answers.deletedPolicies = ok({ deletedPolicies: ['Old policy'], devicesChecked: 2 })
    renderDetails()

    expect(screen.getByText('Firewall | 0 | 2 | Lookup failed')).toBeInTheDocument()
    expect(screen.queryByText(/Old policy/)).not.toBeInTheDocument()
  })

  it('drops earlier conflicting policies once no device is in conflict any more', () => {
    retain = true
    answers[''] = details('Error')
    answers.conflicts = ok({
      settings: [
        { settingName: 'Logging', conflictingPolicies: [{ id: 'p2', name: 'Baseline', devices: 1 }] },
      ],
      conflictDevices: 1,
      partnerIds: ['p2'],
      unexplainedDevices: 1,
    })
    renderDetails()

    expect(screen.getByText('Firewall | 0 | 2 |')).toBeInTheDocument()
    expect(screen.queryByText(/Logging/)).not.toBeInTheDocument()
    expect(screen.queryByText(/could not be matched/)).not.toBeInTheDocument()
  })

  it('starts the later lookups again when the step before them is refreshed', () => {
    answers[''] = { ...details(), dataUpdatedAt: 111 }
    answers.conflicts = {
      ...ok({ settings: [], conflictDevices: 2, partnerIds: ['p2'], unexplainedDevices: 1 }),
      dataUpdatedAt: 222,
    }
    answers.deletedPolicies = loading
    renderDetails()

    expect(requested('conflicts')[0].queryKey).toContain('-conflicts-111')
    expect(requested('deletedPolicies')[0].queryKey).toContain('-deleted-p2-222')
  })

  it('hides the later answers while the devices and settings are loading again', () => {
    retain = true
    answers[''] = { ...details(), isFetching: true }
    answers.conflicts = ok({
      settings: [],
      conflictDevices: 2,
      partnerIds: [],
      unexplainedDevices: 2,
    })
    answers.deletedPolicies = ok({ deletedPolicies: ['Old policy'], devicesChecked: 2 })
    renderDetails()

    expect(screen.getByText('Firewall | 0 | 2 | Looking up...')).toBeInTheDocument()
    expect(screen.queryByText(/could not be matched/)).not.toBeInTheDocument()
    expect(screen.queryByText(/Old policy/)).not.toBeInTheDocument()
    expect(requested('conflicts')).toHaveLength(0)
  })

  it('asks every step for a new answer under a new key on refresh', () => {
    answers.conflicts = ok({
      settings: [],
      conflictDevices: 2,
      partnerIds: [],
      unexplainedDevices: 2,
    })
    answers.deletedPolicies = ok({ deletedPolicies: [], devicesChecked: 2 })
    renderDetails()
    const before = ['', 'conflicts', 'deletedPolicies'].map((detail) =>
      calls.find((call) => call.waiting && (call.data.detail ?? '') === detail)
    )
    before.forEach((call) => expect(call.data.InvalidateCIPPCache).toBeUndefined())

    calls.length = 0
    fireEvent.click(screen.getByRole('button', { name: 'Refresh Devices' }))

    before.forEach((call) => {
      const after = calls.find(
        (next) => next.waiting && (next.data.detail ?? '') === (call.data.detail ?? '')
      )
      expect(after.data.InvalidateCIPPCache).toBe(true)
      expect(after.queryKey).not.toBe(call.queryKey)
    })
  })

  it('does not look up conflicting policies when no device is in conflict', () => {
    answers[''] = details('Error')
    renderDetails()

    expect(screen.getByText('Firewall | 0 | 2 |')).toBeInTheDocument()
    expect(requested('conflicts')).toHaveLength(0)
  })

  it('does not look up conflicting policies for a policy type that cannot be paired', () => {
    renderDetails({ id: 'p1', PolicyBaseTypeName: 'DeviceConfigurationAdmxPolicy' })

    expect(screen.getByText('Firewall | 0 | 2 |')).toBeInTheDocument()
    expect(requested('conflicts')).toHaveLength(0)
  })

  it('keeps one row per device and user, and checks the device whose row is opened', () => {
    answers[''] = ok({
      settings: [],
      devices: [device, { ...device, UserId: 'u2' }],
      errors: {},
    })
    answers.conflicts = loading
    answers.device = ok({ settings: [], policies: [], errors: {} })
    renderDetails()

    // nothing is asked per device until a row is opened
    expect(requested('device')).toHaveLength(0)
    fireEvent.click(screen.getByRole('button', { name: 'Open d1-u2' }))

    expect(requested('device')[0].data).toMatchObject({
      policyId: 'p1',
      deviceId: 'd1',
      userId: 'u2',
    })
  })
})

describe('CippIntunePolicyDeviceCheck', () => {
  beforeEach(() => {
    calls.length = 0
    retain = false
    answers = {}
  })

  it('lists the failing settings and the other policies in conflict on the device', () => {
    answers.device = ok({
      settings: [
        {
          settingName: 'Firewall',
          status: 'Conflict',
          errorCode: -2016281211,
          conflictingPolicies: [{ id: 'p2', name: 'Baseline' }],
        },
        { settingName: 'Orphan', status: 'Conflict', errorCode: null, conflictingPolicies: [] },
        { settingName: 'Broken', status: 'Error', errorCode: null, conflictingPolicies: [] },
        {
          settingName: 'Logging',
          status: 'Conflict in the other policy only',
          errorCode: null,
          conflictingPolicies: [{ id: 'p2', name: 'Baseline' }],
        },
      ],
      policies: [
        { id: 'p2', name: 'Baseline', type: 'SettingsCatalog', deleted: false, setsFailingSetting: true },
        { id: 'p3', name: 'Other', type: 'SettingsCatalog', deleted: false, setsFailingSetting: false },
        { id: 'p4', name: 'Old', type: 'SettingsCatalog', deleted: true, setsFailingSetting: null },
      ],
      errors: {},
    })
    renderCheck()

    expect(screen.getByText('Firewall | Conflict | Baseline | -2016281211')).toBeInTheDocument()
    expect(screen.getByText('Orphan | Conflict | None found | -')).toBeInTheDocument()
    // an error is not a conflict, so there is no policy to look for
    expect(screen.getByText('Broken | Error | | -')).toBeInTheDocument()
    expect(screen.getByText('Logging | Conflict in the other policy only | Baseline | -')).toBeInTheDocument()
    expect(screen.getByText('Baseline | Yes | Active | Settings Catalog')).toBeInTheDocument()
    expect(screen.getByText('Other | No | Active | Settings Catalog')).toBeInTheDocument()
    expect(screen.getByText('Old | Unknown | Deleted | Settings Catalog')).toBeInTheDocument()
  })

  it('does not present an unknown match as none found', () => {
    answers.device = ok({
      settings: [
        { settingName: 'Firewall', status: 'Conflict', errorCode: null, conflictingPolicies: null },
      ],
      policies: [
        { id: 'p2', name: 'Baseline', type: 'SettingsCatalog', deleted: false, setsFailingSetting: null },
      ],
      errors: { match: 'Failed to work out which policies set the failing settings: Graph down' },
    })
    renderCheck()

    expect(screen.getByText(/Graph down/)).toBeInTheDocument()
    expect(screen.getByText('Firewall | Conflict | | -')).toBeInTheDocument()
    expect(screen.getByText('Baseline | Unknown | Active | Settings Catalog')).toBeInTheDocument()
  })

  it('shows the table that loaded when the other failed', () => {
    answers.device = ok({
      settings: null,
      policies: [{ id: 'p5', name: 'Classic', type: 'DeviceRestrictions', deleted: false }],
      errors: { settings: 'Failed to load the settings failing on this device: nope' },
    })
    renderCheck({ id: 'p1', PolicyBaseTypeName: 'DeviceConfigurationAdmxPolicy' })

    expect(screen.getByText(/nope/)).toBeInTheDocument()
    expect(screen.queryByText('Failing settings on this device')).not.toBeInTheDocument()
    // no setting match for this policy type, so no column for it either
    expect(screen.getByText('Classic | Active | Device Restrictions')).toBeInTheDocument()
  })

  it('leaves the conflicting policies out for a device in error', () => {
    answers.device = ok({
      settings: [{ settingName: 'Broken', status: 'Error', errorCode: 5, conflictingPolicies: [] }],
      policies: [{ id: 'p2', name: 'Baseline', type: 'SettingsCatalog', deleted: false }],
      errors: {},
    })
    renderCheck(catalogRow, { ...device, ReportStatus: 'Error' })

    expect(screen.getByText('Broken | Error | | 5')).toBeInTheDocument()
    expect(screen.queryByText('Other policies in conflict on this device')).not.toBeInTheDocument()
  })

  it('says so when Intune reports nothing failing or nothing else in conflict', () => {
    answers.device = ok({ settings: [], policies: [], errors: {} })
    renderCheck()

    expect(screen.getByText(/reports no failing setting/)).toBeInTheDocument()
    expect(screen.getByText('No other policy is in conflict on this device.')).toBeInTheDocument()
  })

  it('asks for a new answer under a new key on refresh', () => {
    answers.device = ok({
      settings: [{ settingName: 'Firewall', status: 'Error', conflictingPolicies: [] }],
      policies: [],
      errors: {},
    })
    renderCheck()
    const before = calls[0]
    expect(before.data.InvalidateCIPPCache).toBeUndefined()

    calls.length = 0
    fireEvent.click(screen.getByRole('button', { name: /^Refresh Failing settings/ }))

    expect(calls[0].data.InvalidateCIPPCache).toBe(true)
    expect(calls[0].queryKey).not.toBe(before.queryKey)
  })
})
