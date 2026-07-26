---
description: Append a timestamped note to docs/NOTES.md
argument-hint: <your note text>
allowed-tools: Bash(date:*), Bash(mkdir:*), Bash(test:*), Bash(printf:*), Read, Edit
---

Append the note below to `docs/NOTES.md` as a single new bullet at the end of the file.

Rules:
- Prefix the bullet with the current timestamp from `date '+%Y-%m-%d %H:%M'`, e.g. `- **2026-07-27 14:30** — <note>`.
- If `docs/NOTES.md` does not exist, create it first with a `# ZUKA Notes` header, then append.
- **Append only.** Never edit, reorder, or delete existing lines. Preserve all prior content exactly.
- Keep the note verbatim — do not summarize, expand, or interpret it.
- After appending, reply with one line confirming exactly what was added. Do nothing else.

Note to add:
$ARGUMENTS
