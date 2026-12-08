import { defineCollection, z } from 'astro:content';
import { glob } from 'astro/loaders';

// One markdown file per experience format (what we plan to host, not dated
// events: those live in src/data/events.ts). Add a file and it appears on the
// Experiences page, in `order`.
const experiences = defineCollection({
  loader: glob({ pattern: '*.md', base: './src/content/experiences' }),
  schema: z.object({
    title: z.string(),
    kind: z.string(),
    summary: z.string(),
    order: z.number(),
  }),
});

export const collections = { experiences };
