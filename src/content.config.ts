import { defineCollection } from 'astro:content'
import { docsLoader } from '@astrojs/starlight/loaders'
import { docsSchema } from '@astrojs/starlight/schema'
import { z } from 'astro/zod'
import { filesSource } from './content-source/files.ts'
import { sourceLoader } from './content-source/loader.ts'

export const collections = {
  // Documentation: copied from the release of Girdra, see scripts/sync-docs.sh.
  docs: defineCollection({ loader: docsLoader(), schema: docsSchema() }),
  // The features of the landing page. The source is a folder of files today; a CMS can replace it.
  features: defineCollection({
    loader: sourceLoader(filesSource('./src/content/features')),
    schema: z.object({ title: z.string(), order: z.number() }),
  }),
}
