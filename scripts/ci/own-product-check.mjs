#!/usr/bin/env node
/**
 * own-product: this repo's files name this product only, so nobody working
 * here, or their AI tool, is told about the owner's other products.
 *
 *   node scripts/ci/own-product-check.mjs              check every tracked file
 *   node scripts/ci/own-product-check.mjs --hash "<name>"   print the line that adds a name
 *
 * The names are kept only as hashes, and a hit prints the file and line, never
 * the word: a list in plain text would itself be the leak. This repo's own
 * name is recognised from GITHUB_REPOSITORY or the origin remote, so the same
 * file works unchanged in every repo. Names match as whole words, whatever the
 * case or joiner ("two words", two-words, twoWords, TWO_WORDS).
 *
 * A line that really has to name another product carries
 * `own-product-ok: <reason>`. Node builtins only; no install needed.
 */
import { execFileSync } from 'node:child_process'
import { createHash } from 'node:crypto'
import { readFileSync, realpathSync } from 'node:fs'
import { join } from 'node:path'
import { fileURLToPath } from 'node:url'

/** Hash of the joined lower-case name, and its length. */
export const NAMES = new Map([
  ['3fb1101c01cc25a5', 5],
  ['ff50202855f1e013', 10],
  ['418a58b9a7e32afb', 7],
  ['3c2a8f4c6de50b99', 9],
  ['a4bcfba946ce7a03', 10],
  ['92837a8d11093990', 11],
  ['9dc2cbe1cdce93a3', 12],
  ['d7bf15826fcfdd91', 11],
  ['afda58da56c9edf7', 12],
])
const WORD = /[A-Z]+(?![a-z])|[A-Z]?[a-z]+|\d+/g
const SKIP =
  /\.(?:svg|png|jpe?g|webp|avif|gif|ico|pdf|mp[34]|mov|webm|wav|pcm|m4a|woff2?|ttf|otf|glb|zip|gz|jar|lock|map)$|(?:^|\/)(?:package-lock\.json|pnpm-lock\.yaml)$|\.min\.js$/i
const ALLOW = /own-product-ok:\s*\S/

export function hashName(name) {
  const joined = name.toLowerCase().replace(/[^a-z0-9]/g, '')
  return createHash('sha256').update(joined).digest('hex').slice(0, 16)
}

/** Every listed name a text holds, by hash: one word, or two joined ones. */
export function finder(names) {
  const lengths = new Set(names.values())
  const seen = new Map()
  const listed = (word) => {
    if (!lengths.has(word.length)) return null
    if (!seen.has(word)) seen.set(word, names.has(hashName(word)) ? hashName(word) : null)
    return seen.get(word)
  }
  return (line) => {
    const found = []
    let before = ''
    let end = -1
    for (const m of line.matchAll(WORD)) {
      const word = m[0].toLowerCase()
      const hit = listed(word) ?? (before && m.index - end <= 1 ? listed(before + word) : null)
      if (hit) found.push(hit)
      before = word
      end = m.index + m[0].length
    }
    return found
  }
}

/** The list without this repo's own names (owner/name). */
export function othersFor(repo, names = NAMES) {
  const own = new Set(finder(names)(repo))
  return new Map([...names].filter(([hash]) => !own.has(hash)))
}

/** Line numbers that name another product. */
export function hitLines(text, find) {
  if (text.includes('\0')) return []
  return text
    .split('\n')
    .flatMap((line, i) => (find(line).length && !ALLOW.test(line) ? [i + 1] : []))
}

function git(root, ...args) {
  return execFileSync('git', ['-C', root, ...args], { encoding: 'utf8', maxBuffer: 1 << 28 })
}

function repoName(root) {
  if (process.env.GITHUB_REPOSITORY) return process.env.GITHUB_REPOSITORY
  try {
    return git(root, 'remote', 'get-url', 'origin').trim().replace(/\.git$/, '')
  } catch {
    return ''
  }
}

function main() {
  const at = process.argv.indexOf('--hash')
  if (at !== -1) {
    const name = process.argv.slice(at + 1).join(' ')
    console.log(`  ['${hashName(name)}', ${name.replace(/[^a-z0-9]/gi, '').length}],`)
    return
  }
  const root = process.cwd()
  const find = finder(othersFor(repoName(root)))
  const hits = []
  for (const file of git(root, 'ls-files', '-z').split('\0')) {
    if (!file || SKIP.test(file)) continue
    let text
    try {
      text = readFileSync(join(root, file), 'utf8')
    } catch {
      continue // deleted, a submodule or a dangling link
    }
    for (const line of hitLines(text, find)) hits.push(`${file}:${line}`)
  }
  if (!hits.length) return console.log('own-product: ok, every file names this product only.')
  console.error("own-product: these lines name one of the owner's other products:")
  for (const hit of hits) console.error(`  ${hit}`)
  console.error(
    'Say what the thing does without naming where else it is used ("another repo", "the shared\n' +
      'template"). If the name has to stay, add `own-product-ok: <reason>` to the line.',
  )
  process.exit(1)
}

if (process.argv[1] && realpathSync(process.argv[1]) === fileURLToPath(import.meta.url)) main()
