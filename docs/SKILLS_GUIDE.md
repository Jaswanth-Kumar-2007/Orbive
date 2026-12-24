# Skills guide

A skill is **data**: Markdown instructions plus the ids of tools Orbive already has. It cannot add code, and listing a permission in it grants nothing.

## Package layout
```
skills/<name>/SKILL.md        required: YAML frontmatter + Markdown instructions
skills/<name>/manifest.yaml   optional: overrides/extends the frontmatter
```
`manifest.yaml` fields: `id` (e.g. `android.my-skill`, default `android.<name>`), `category`, `min_android`, `author`, `permissions`, `optional_permissions`, `tools`, `requires`.

## Frontmatter
`name` (lowercase, hyphens), `version` (1.2.3), `description`, `platforms: [android]`, `tools: [...]`, `requires: [...]`, `sensitivity`.

## Validation (every skill, built-in or imported)
Unknown tool ids make a skill non-functional; key/token-looking text is rejected; ids, names and versions are checked; dependencies must exist; built-in skills cannot be replaced.

## Lifecycle (Skills tab)
- **Import**: paste SKILL.md (+ optional manifest.yaml). You see id, version, tools and every problem before anything is written.
- **Install** never enables. Turning a user skill on shows each tool with its risk, required capability and data class; you approve or cancel.
- **Update**: installing a newer version keeps the old one; **Roll back** swaps them.
- **Export**: copies SKILL.md. **Uninstall** removes user skills. On/off state survives restarts.
- Tools run only if an *enabled* skill lists them, and then pass the shared guard (see SECURITY.md).

## Not built yet
AI-assisted skill drafting, signed remote packages/marketplace, per-skill configuration screens.
