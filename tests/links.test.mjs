// Every internal link and image of the built site must point to a file of the build.
import assert from 'node:assert/strict'
import { existsSync } from 'node:fs'
import { readdir, readFile } from 'node:fs/promises'
import { join } from 'node:path'
import { test } from 'node:test'

const dist = new URL('../dist', import.meta.url).pathname

async function pages(directory) {
  const found = []
  for (const entry of await readdir(directory, { withFileTypes: true })) {
    const path = join(directory, entry.name)
    if (entry.isDirectory()) found.push(...(await pages(path)))
    else if (entry.name.endsWith('.html')) found.push(path)
  }
  return found
}

function resolves(target) {
  const path = join(dist, decodeURIComponent(target))
  return existsSync(path) && (!target.endsWith('/') || existsSync(join(path, 'index.html')))
}

test('internal links and images resolve', { skip: !existsSync(dist) && 'run pnpm build first' }, async () => {
  const broken = []
  for (const page of await pages(dist)) {
    const html = await readFile(page, 'utf8')
    for (const [, target] of html.matchAll(/(?:href|src)="(\/[^"#?]*)/g)) {
      if (target.startsWith('//') || resolves(target)) continue
      broken.push(`${page.slice(dist.length)} -> ${target}`)
    }
  }
  assert.deepEqual(broken, [])
})
