import { describe, it, expect } from 'vitest'
import fs from 'node:fs'
import path from 'node:path'

// A table inside a Dialog must pass isInDialog, or its API Response, row details and Edit Filters
// drawers open behind the dialog's backdrop and cannot be used.

const SRC = path.resolve(__dirname, '../../src')

const walk = (dir) =>
  fs.readdirSync(dir, { withFileTypes: true }).flatMap((entry) => {
    const full = path.join(dir, entry.name)
    if (entry.isDirectory()) return walk(full)
    return /\.(js|jsx)$/.test(entry.name) ? [full] : []
  })

describe('tables inside a Dialog', () => {
  it('pass isInDialog', () => {
    const offenders = walk(SRC).flatMap((file) => {
      const source = fs.readFileSync(file, 'utf8')
      if (!source.includes('<CippDataTable') || !source.includes('<Dialog'))
        return []
      let depth = 0
      return [
        ...source.matchAll(/<Dialog(?=[\s>])|<\/Dialog>|<CippDataTable\b/g),
      ].flatMap((match) => {
        if (match[0] === '</Dialog>') depth--
        else if (match[0] !== '<CippDataTable') depth++
        else if (depth > 0) {
          const rest = source.slice(match.index)
          const openingTag = rest.slice(0, rest.search(/\n\s*\/?>/))
          // A spread ({...props}) may carry isInDialog, so it is trusted
          if (!/isInDialog|\{\.\.\./.test(openingTag)) {
            const line = source.slice(0, match.index).split('\n').length
            return [`${path.relative(SRC, file)}:${line}`]
          }
        }
        return []
      })
    })

    expect(offenders).toEqual([])
  })
})
