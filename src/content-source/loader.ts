import type { Loader } from 'astro/loaders'
import type { ContentSource } from './source.ts'

/** Astro loader that fills a collection from a content source. */
export function sourceLoader(source: ContentSource): Loader {
  return {
    name: 'content-source',
    async load({ store, parseData, renderMarkdown, generateDigest }) {
      store.clear()
      for (const entry of await source.list()) {
        const data = await parseData({ id: entry.id, data: entry.data })
        store.set({
          id: entry.id,
          data,
          body: entry.body,
          digest: generateDigest({ data: entry.data, body: entry.body }),
          rendered: await renderMarkdown(entry.body),
        })
      }
    },
  }
}
