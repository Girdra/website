/**
 * Where the content of the site comes from.
 *
 * Pages read their content through a source, never from files directly. Today the source is a folder of
 * Markdown files (`files.ts`). A CMS replaces it by implementing this interface, without touching a page.
 */
export interface ContentEntry {
  /** Stable identifier, unique in its collection. */
  id: string
  /** Front matter: the fields that the schema of the collection validates. */
  data: Record<string, unknown>
  /** Markdown body. */
  body: string
}

export interface ContentSource {
  list(): Promise<ContentEntry[]>
}
