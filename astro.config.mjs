import { defineConfig } from 'astro/config'
import starlight from '@astrojs/starlight'

// The address of the site. Set SITE_URL to build for another address (a preview, for example).
const site = process.env.SITE_URL ?? 'https://girdra.com'

export default defineConfig({
  site,
  trailingSlash: 'always',
  integrations: [
    starlight({
      title: 'Girdra',
      description: 'Self-hosted tasks and lists, with an API and an MCP server.',
      customCss: ['./src/styles/custom.css'],
      social: [{ icon: 'github', label: 'GitHub', href: 'https://github.com/Girdra/girdra' }],
      sidebar: [{ label: 'Documentation', items: [{ autogenerate: { directory: 'docs' } }] }],
    }),
  ],
})
