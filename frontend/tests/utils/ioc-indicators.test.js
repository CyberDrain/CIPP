import { describe, expect, it } from 'vitest'
import {
  indicatorsFromJson,
  parseIndicatorText,
  indicatorType,
  summariseIndicators,
} from '../../src/utils/ioc-indicators'

describe('parseIndicatorText', () => {
  it('reads one indicator per line, comma or semicolon, once each', () => {
    expect(
      parseIndicatorText(
        '47.74.8.171\r\n 192.34.22.4 ,102.206.48.0/22;47.74.8.171\n\n'
      )
    ).toEqual(['47.74.8.171', '192.34.22.4', '102.206.48.0/22'])
  })

  it('keeps the spaces of a user agent', () => {
    expect(
      parseIndicatorText('Mozilla/5.0 (Windows NT 10.0)\nPython-urllib/3.6')
    ).toEqual(['Mozilla/5.0 (Windows NT 10.0)', 'Python-urllib/3.6'])
  })

  it('gives nothing for nothing', () => {
    expect(parseIndicatorText(undefined)).toEqual([])
    expect(parseIndicatorText('  \n ')).toEqual([])
  })
})

describe('indicatorsFromJson', () => {
  it.each([
    ['a list of texts', '["47.74.8.171","192.34.22.4"]'],
    [
      'a list of objects with a value',
      '[{"type":"ip","value":"47.74.8.171"},{"value":"192.34.22.4","note":"MSPbots"}]',
    ],
    [
      'an indicators list of mixed entries',
      '{"source":"vendor","indicators":["47.74.8.171",{"ip":"192.34.22.4"}]}',
    ],
    [
      'objects naming the indicator differently',
      '[{"indicator":"47.74.8.171"},{"ipAddress":"192.34.22.4"}]',
    ],
  ])('reads %s', (_name, json) => {
    expect(indicatorsFromJson(json)).toEqual(['47.74.8.171', '192.34.22.4'])
  })

  it('skips entries it cannot read and gives nothing for another shape', () => {
    expect(indicatorsFromJson('[null,{"hash":"abc"},7,"47.74.8.171"]')).toEqual(
      ['7', '47.74.8.171']
    )
    expect(indicatorsFromJson('{"ips":["47.74.8.171"]}')).toEqual([])
  })

  it('throws on a file that is not JSON', () => {
    expect(() => indicatorsFromJson('47.74.8.171')).toThrow()
  })
})

describe('indicator summary', () => {
  it('tells addresses, ranges, app ids and user agents apart, also when written so they cannot be clicked', () => {
    expect(
      [
        '192.34.22[.]4',
        '2001:db8::1',
        '102.206.48.0/22',
        '04b07795-8ddb-461a-bbee-02f9e1bf7b46',
        'Python-urllib/3.6',
        'AppName: Foxit',
        'UserName: zz',
      ].map(indicatorType)
    ).toEqual([
      'IP',
      'IP',
      'Range',
      'AppId',
      'UserAgent',
      'AppName',
      'UserName',
    ])
  })

  it('counts each kind in a fixed order and leaves out kinds that are not there', () => {
    expect(
      summariseIndicators(['UserName', 'AppId', 'IP', 'IP', 'Range'])
    ).toBe('2 IP addresses, 1 IP range, 1 app id, 1 user name')
    expect(summariseIndicators([])).toBe('')
  })
})

describe('pasted indicators', () => {
  it('drops bullets, numbering, labels and bold, code and quote marks', () => {
    expect(
      parseIndicatorText(
        [
          '- 192.34.22[.]4',
          '* **47.74.8.171**,',
          '3. `102.206.48.0/22`',
          'User-Agent: "Python-urllib/3.6"',
          '\u2022 App ID: 04b07795-8ddb-461a-bbee-02f9e1bf7b46.',
          '> python_requests/2.31',
        ].join('\n')
      )
    ).toEqual([
      '192.34.22[.]4',
      '47.74.8.171',
      '102.206.48.0/22',
      'Python-urllib/3.6',
      '04b07795-8ddb-461a-bbee-02f9e1bf7b46',
      'python_requests/2.31',
    ])
  })

  it('splits a line of addresses on commas, and keeps a browser user agent whole', () => {
    expect(
      parseIndicatorText(
        '1.1.1.1, 2.2.2.2; 3.3.3.3\nMozilla/5.0 (Windows NT 10.0; Win64; x64) EvilTool'
      )
    ).toEqual([
      '1.1.1.1',
      '2.2.2.2',
      '3.3.3.3',
      'Mozilla/5.0 (Windows NT 10.0; Win64; x64) EvilTool',
    ])
  })
})
