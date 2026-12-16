import {
  JIT_TEMPLATE_VARIABLES,
  JIT_USERNAME_VARIABLES,
  resolveJitTemplateVariables,
} from '../../src/utils/jit-template-variables'

const TECHNICIAN = {
  upn: 'kbk@complea.dk',
  displayName: 'Søren Kristensen',
  givenName: 'Søren',
  surname: 'Kristensen',
}

describe('resolveJitTemplateVariables', () => {
  it('fills %cipptechnician% with the part of the signed-in UPN before @', () => {
    expect(resolveJitTemplateVariables('jit-%cipptechnician%', TECHNICIAN)).toBe('jit-kbk')
  })

  it('fills %cipptechnicianupn% with the full UPN, case-insensitively', () => {
    expect(resolveJitTemplateVariables('Requested by %CIPPTECHNICIANUPN%', TECHNICIAN)).toBe(
      'Requested by kbk@complea.dk'
    )
  })

  it('fills the name tokens from the technician profile', () => {
    expect(
      resolveJitTemplateVariables(
        '%cipptechnicianfirstname%|%cipptechnicianlastname%|%cipptechniciandisplayname%',
        TECHNICIAN
      )
    ).toBe('Søren|Kristensen|Søren Kristensen')
  })

  it('leaves unknown tokens as written so a typo stays visible', () => {
    expect(resolveJitTemplateVariables('%tenantname%-%cipptechnician%', TECHNICIAN)).toBe(
      '%tenantname%-kbk'
    )
  })

  it('passes empty template text through unchanged so the caller guards still work', () => {
    expect(resolveJitTemplateVariables(undefined, TECHNICIAN)).toBeUndefined()
    expect(resolveJitTemplateVariables('', TECHNICIAN)).toBe('')
  })

  it('resolves every token the % popup offers, so the list cannot drift from the resolver', () => {
    for (const { variable } of JIT_TEMPLATE_VARIABLES) {
      expect(resolveJitTemplateVariables(variable, TECHNICIAN)).not.toContain('%')
    }
  })

  it('offers only UPN-safe values in the username popup', () => {
    for (const { variable } of JIT_USERNAME_VARIABLES) {
      expect(resolveJitTemplateVariables(variable, TECHNICIAN)).toMatch(/^[A-Za-z0-9._-]+$/)
    }
  })

  it('blanks the tokens when the profile is not known yet', () => {
    expect(resolveJitTemplateVariables('jit-%cipptechnician%', undefined)).toBe('jit-')
    expect(
      resolveJitTemplateVariables('%cipptechnicianfirstname% %cipptechnicianlastname%', {
        upn: 'kbk@complea.dk',
      })
    ).toBe(' ')
  })
})