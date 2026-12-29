import React from 'react'
import { describe, it, expect, vi, beforeEach } from 'vitest'
import { screen } from '@testing-library/react'
import { renderWithProviders, settingsWith } from '../test-utils'
import router from '../mocks/next-router'

const formPage = vi.hoisted(() => ({ props: null }))
vi.mock('../../src/api/ApiCall', async () => (await import('../mocks/api-call')).apiCallMock())
vi.mock('../../src/components/CippFormPages/CippFormPage', () => ({
  default: (props) => {
    formPage.props = props
    return <div>{props.children}</div>
  },
}))
import { api, getResult as baseResult } from '../mocks/api-call'
import Page from '../../src/pages/email/administration/exchange-retention/policies/policy.jsx'

const getResult = (overrides) => baseResult({ isFetchedAfterMount: true, ...overrides })
const tags = getResult({ data: [{ Name: 'Tag 1', Type: 'Personal' }] })
const policy = getResult({ data: { Name: 'Policy', RetentionPolicyTagLinks: ['Tag 1'] } })
const failed = getResult({ isSuccess: false, isError: true, error: new Error('Exchange is unavailable') })

describe('Retention policy page', () => {
  let calls

  const open = ({ policyResult = policy, tagsResult = tags } = {}) => {
    router.query = { name: 'Policy' }
    calls = []
    api.get = (opts) => {
      calls.push(opts)
      return opts.url?.startsWith('/api/ExecManageRetentionTags') ? tagsResult : policyResult
    }
    renderWithProviders(<Page />, { settings: settingsWith({ currentTenant: 'contoso.com' }) })
  }
  const nameField = () => screen.queryByRole('textbox', { name: /Policy Name/ })

  beforeEach(() => {
    formPage.props = null
  })

  it('reads the policy and the tag list again when it is reopened and lets it be edited', () => {
    open()
    const reads = calls.filter((opts) => opts.url?.startsWith('/api/ExecManageRetention'))
    expect(reads).not.toHaveLength(0)
    // A reload while editing resets the form, so a short loss of connection must not start one
    for (const read of reads) expect(read).toMatchObject({ staleTime: 0, refetchOnReconnect: false })
    expect(nameField()).toHaveValue('Policy')
    expect(formPage.props.hideSubmit).toBe(false)
  })

  it.each([
    ['next to a listed tag', tags, ['Tag 1', 'AutoGroup']],
    ['when no tag is listed', getResult({ data: [] }), ['AutoGroup']],
  ])('keeps a system tag, which Exchange leaves out of the tag list, %s', (_, tagsResult, links) => {
    open({ tagsResult, policyResult: getResult({ data: { Name: 'Policy', RetentionPolicyTagLinks: links } }) })
    const { customDataformatter, formControl } = formPage.props
    expect(customDataformatter(formControl.getValues()).ModifyPolicies[0].RetentionPolicyTagLinks).toEqual(links)
  })

  it('reloads the policy list of the tenant after a save', () => {
    open()
    expect([].concat(formPage.props.queryKey)).toContain('RetentionPolicies-contoso.com')
  })

  it.each([
    ['policy', { policyResult: { ...policy, isFetching: true } }],
    ['tag list', { tagsResult: { ...tags, isFetching: true } }],
    ['policy, paused by a lost connection,', { policyResult: getResult({ isSuccess: false }) }],
    ['policy, cancelled with an older copy cached,', { policyResult: { ...policy, isFetchedAfterMount: false } }],
  ])('does not offer the form while the %s is still being read', (_, results) => {
    open(results)
    expect(nameField()).toBeNull()
    expect(formPage.props.hideSubmit).toBe(true)
  })

  it.each([
    ['policy', { policyResult: failed }],
    ['tags', { tagsResult: failed }],
    ['policy, with an older copy cached', { policyResult: { ...failed, data: policy.data } }],
  ])('shows the error and cannot be saved when loading fails: %s', (_, results) => {
    open(results)
    expect(screen.getByRole('alert')).toHaveTextContent('Exchange is unavailable')
    expect(nameField()).toBeNull()
    expect(formPage.props.hideSubmit).toBe(true)
  })
})
