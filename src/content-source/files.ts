import { readdir, readFile } from 'node:fs/promises'
import { basename, extname, join } from 'node:path'
import { parse } from 'yaml'
import type { ContentEntry, ContentSource } from './source.ts'

/** Splits a Markdown file into its front matter and its body. */
export function parseEntry(id: string, text: string): ContentEntry {
  const match = /^---\r?\n([\s\S]*?)\r?\n---\r?\n?([\s\S]*)$/.exec(text)
  if (!match) return { id, data: {}, body: text }
  const data = parse(match[1]) as Record<string, unknown> | null
  return { id, data: data ?? {}, body: match[2].trim() }
}

/** A folder of Markdown files: one entry per file, named after the file. */
export function filesSource(directory: string): ContentSource {
  return {
    async list() {
      const names = (await readdir(directory)).filter((name) => extname(name) === '.md').sort()
      return Promise.all(
        names.map(async (name) =>
          parseEntry(basename(name, '.md'), await readFile(join(directory, name), 'utf8')),
        ),
      )
    },
  }
}
