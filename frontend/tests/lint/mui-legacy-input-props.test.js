import { describe, it, expect } from 'vitest'
import fs from 'node:fs'
import path from 'node:path'

// MUI 9 removed the old input props: Switch, Checkbox and Radio take slotProps.input instead of inputRef and
// inputProps, and TextField takes slotProps (htmlInput, input, inputLabel, formHelperText, select) instead of
// inputProps, InputProps, InputLabelProps, FormHelperTextProps and SelectProps. A removed prop is not an error: it
// reaches the DOM with a console warning and whatever it set (an aria-label, a maxLength, a react-hook-form ref) is
// silently lost. This walks src/ and fails on any of them. InputBase still takes inputProps and inputRef.

const SRC = path.resolve(__dirname, '../../src')
const REMOVED = {
  Switch: ['inputRef', 'inputProps'],
  Checkbox: ['inputRef', 'inputProps'],
  Radio: ['inputRef', 'inputProps'],
  TextField: [
    'inputProps',
    'InputProps',
    'InputLabelProps',
    'FormHelperTextProps',
    'SelectProps',
  ],
}

const walk = (dir) =>
  fs.readdirSync(dir, { withFileTypes: true }).flatMap((entry) => {
    const full = path.join(dir, entry.name)
    if (entry.isDirectory()) return walk(full)
    return /\.(jsx?|tsx?)$/.test(entry.name) ? [full] : []
  })

// The attribute text of each JSX opening tag for the given component, up to the > that closes the tag (braces skipped).
const openingTags = (source, component) => {
  const tags = []
  const start = new RegExp(`<${component}\\b`, 'g')
  let match
  while ((match = start.exec(source))) {
    let depth = 0
    let i = match.index + match[0].length
    for (; i < source.length; i++) {
      const c = source[i]
      if (c === '{') depth++
      else if (c === '}') depth--
      else if (c === '>' && depth === 0) break
    }
    tags.push({
      text: source.slice(match.index, i),
      line: source.slice(0, match.index).split('\n').length,
    })
  }
  return tags
}

// Props passed directly on the tag, not inside a nested object or expression.
const topLevelProps = (tag) => {
  const props = []
  let depth = 0
  const re = /([A-Za-z]+)=\{/g
  for (let i = 0; i < tag.length; i++) {
    const c = tag[i]
    if (c === '{') depth++
    else if (c === '}') depth--
    else if (depth === 0 && /\s/.test(tag[i - 1] ?? '')) {
      re.lastIndex = i
      const m = re.exec(tag)
      if (m && m.index === i) props.push(m[1])
    }
  }
  return props
}

describe('MUI 9 input props', () => {
  it('passes no removed input prop to Switch, Checkbox, Radio or TextField', () => {
    const offenders = []
    for (const file of walk(SRC)) {
      const source = fs.readFileSync(file, 'utf8')
      for (const [component, removed] of Object.entries(REMOVED)) {
        if (!source.includes(`<${component}`)) continue
        for (const tag of openingTags(source, component)) {
          for (const prop of topLevelProps(tag.text)) {
            if (removed.includes(prop))
              offenders.push(
                `${path.relative(SRC, file)}:${tag.line} <${component} ${prop}>`
              )
          }
        }
      }
    }
    expect(offenders).toEqual([])
  })

  it('finds a removed prop in a multi-line tag', () => {
    const tag = openingTags(
      '<Switch\n  checked={a > b}\n  inputRef={field.ref}\n/>',
      'Switch'
    )[0]
    expect(topLevelProps(tag.text)).toEqual(['checked', 'inputRef'])
    expect(
      topLevelProps('<TextField slotProps={{ htmlInput: { inputProps: {} } }}')
    ).toEqual(['slotProps'])
  })
})
