import assert from 'node:assert/strict'
import { mkdtemp, writeFile } from 'node:fs/promises'
import { tmpdir } from 'node:os'
import { join } from 'node:path'
import { test } from 'node:test'
import { filesSource, parseEntry } from '../src/content-source/files.ts'

test('parseEntry splits the front matter from the body', () => {
  const entry = parseEntry('a', '---\ntitle: One\norder: 2\n---\nHello *world*.\n')
  assert.deepEqual(entry, { id: 'a', data: { title: 'One', order: 2 }, body: 'Hello *world*.' })
})

test('parseEntry accepts a file without front matter', () => {
  assert.deepEqual(parseEntry('a', 'Just text'), { id: 'a', data: {}, body: 'Just text' })
})

test('filesSource lists the Markdown files in order and ignores the others', async () => {
  const directory = await mkdtemp(join(tmpdir(), 'source-'))
  await writeFile(join(directory, 'b.md'), '---\ntitle: B\n---\nsecond')
  await writeFile(join(directory, 'a.md'), '---\ntitle: A\n---\nfirst')
  await writeFile(join(directory, 'notes.txt'), 'ignored')
  const entries = await filesSource(directory).list()
  assert.deepEqual(
    entries.map((entry) => entry.id),
    ['a', 'b'],
  )
  assert.equal(entries[0].data.title, 'A')
})
