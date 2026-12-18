import { Blob } from 'node:buffer'
import { describe, expect, it } from 'vitest'
import {
  BackupValidator,
  chunkRows,
  isGzipBackup,
  readGzipLines,
  readTenantBackup,
} from '../../src/utils/backupValidation'

// A backup file as CIPP stores it: gzip of one JSON object per line.
const gzipBlob = async (text, name) => {
  const compressed = await new Response(
    new Blob([text]).stream().pipeThrough(new CompressionStream('gzip'))
  ).arrayBuffer()
  const blob = new Blob([compressed], { type: 'application/gzip' })
  if (name) Object.defineProperty(blob, 'name', { value: name })
  return blob
}

describe('gzipped backups', () => {
  it('reads every line, including a long one split across chunks, and counts unreadable lines', async () => {
    const long = 'x'.repeat(300000)
    const blob = await gzipBlob(
      `{"table":"Domains","PartitionKey":"d","RowKey":"one"}\nnot json\n{"table":"BecResults","PartitionKey":"c","RowKey":"b","Results":"${long}"}`
    )
    const { rows, badLines } = await readGzipLines(blob)
    expect(rows.map((r) => r.RowKey)).toEqual(['one', 'b'])
    expect(rows[1].Results).toHaveLength(300000)
    expect(badLines).toBe(1)
  })

  it('validates a gzipped CIPP backup with the JSON backup rules', async () => {
    const blob = await gzipBlob(
      '{"table":"Domains","PartitionKey":"d","RowKey":"one"}\n{"PartitionKey":"d","RowKey":"no-table"}\n'
    )
    const result = await BackupValidator.validateGzipBackup(blob)
    expect(result.isValid).toBe(true)
    expect(result.validRows).toBe(1)
    expect(result.data).toEqual([
      { table: 'Domains', PartitionKey: 'd', RowKey: 'one' },
    ])
  })

  it('keeps a row larger than 10 MB, as a big BEC result is', async () => {
    const blob = await gzipBlob(
      `{"table":"BecResults","PartitionKey":"c","RowKey":"b","Results":"${'x'.repeat(11000000)}"}`
    )
    const result = await BackupValidator.validateGzipBackup(blob)
    expect(result.validRows).toBe(1)
    expect(result.warnings).toEqual([])
  })

  it('recognises a gzip file by its type or its name', async () => {
    expect(isGzipBackup(await gzipBlob('{}'))).toBe(true)
    const file = new Blob(['x'])
    Object.defineProperty(file, 'name', {
      value: 'CIPPBackup_2026-12-15-0100.ndjson.gz',
    })
    expect(isGzipBackup(file)).toBe(true)
    expect(isGzipBackup(new Blob(['[]'], { type: 'application/json' }))).toBe(
      false
    )
  })

  it('still validates an older JSON backup returned as rows', async () => {
    const response = new Blob(
      [
        JSON.stringify([
          {
            Backup: JSON.stringify([
              { table: 'Domains', PartitionKey: 'd', RowKey: 'one' },
            ]),
          },
        ]),
      ],
      { type: 'application/json' }
    )
    const result = await BackupValidator.validateBackupResponse(response)
    expect(result.validRows).toBe(1)
  })
})

describe('readTenantBackup', () => {
  it('groups a gzipped tenant backup by item, with a single entry standing alone', async () => {
    const blob = await gzipBlob(
      [
        { item: 'users', data: { id: 'u1' } },
        { item: 'ca', data: '{"displayName":"Block legacy"}' },
        { item: 'users', data: { id: 'u2' } },
      ]
        .map((line) => JSON.stringify(line))
        .join('\n')
    )
    expect(await readTenantBackup(blob)).toEqual({
      users: [{ id: 'u1' }, { id: 'u2' }],
      ca: '{"displayName":"Block legacy"}',
    })
  })

  it('reads an older backup from the row it is returned in', async () => {
    const stored = new Blob(
      [JSON.stringify([{ Backup: '{"users":[{"id":"u1"}]}' }])],
      {
        type: 'application/json',
      }
    )
    expect(await readTenantBackup(stored)).toEqual({ users: [{ id: 'u1' }] })
    const tableRow = new Blob([JSON.stringify([{ RowKey: 'r', users: '[]' }])])
    expect(await readTenantBackup(tableRow)).toEqual({
      RowKey: 'r',
      users: '[]',
    })
  })
})

describe('chunkRows', () => {
  it('splits rows into bodies of about the given size, never splitting a row', () => {
    const rows = [
      { a: 'x'.repeat(40) },
      { a: 'x'.repeat(40) },
      { a: 'x'.repeat(200) },
      { a: 'y' },
    ]
    const chunks = chunkRows(rows, 100)
    expect(chunks.map((c) => c.length)).toEqual([2, 1, 1])
    expect(chunks.flat()).toEqual(rows)
  })
})
