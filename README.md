# ZUKA — Project Workspace

**ZUKA is Human Participation Infrastructure.** *The city just came alive.*
Founder: Kiyingi James · Kampala, Uganda.

---

## This is the ZUKA project code repository

This is the **real ZUKA application git repository** — the Flutter app, Supabase
backend, migrations, Edge Functions, and all production code live here. It is
**not** a clone of, nor related to, `github.com/migmatNails/zukabible`.

### Relationship to the architecture bible repo

> **github.com/migmatNails/zukabible** — planning & architecture reference only

`zukabible` is the architecture bible and planning repo. It contains the
ZukaBibleV4 documents reproduced under `docs/architecture/` here as a local
reference. It is **not** this project's git remote and has no application code.
Keep the two repos mentally separate:

```
github.com/migmatNails/zukabible   →  planning & architecture (reference only)
this repo (~/zuka)                 →  the real ZUKA project code — you are here
```

---

## Directory layout

```
~/zuka/
├── README.md                      ← you are here
├── SOUL.md                        ← immutable identity anchor (read first, every session)
├── CLAUDE.md                      ← Claude Code operating contract
├── .gitignore
├── skills-lock.json               ← installed Claude Code skills lockfile
├── .claude/
│   └── agents/
│       ├── zuka-designer.md       ← UX/UI design subagent
│       ├── zuka-reviewer.md       ← read-only architectural auditor
│       ├── zuka-researcher.md     ← research & documentation agent
│       └── zuka-legal.md          ← legal awareness agent (Uganda context)
├── supabase/                      ← Supabase project scaffold (migrations live here)
├── docs/
│   ├── README_BUNDLE.md           ← original bundle manifest
│   ├── architecture/
│   │   ├── bible-v4/              ← ZukaBibleV4 — THE unified source of truth (24 vols)
│   │   ├── canonical-volumes/     ← canonical operational volumes II–XXII + constitution
│   │   └── books-appendices/      ← root Books II–XII + Master Registries A–J
│   ├── design/
│   │   └── ZUKA_DESIGN_LIVING_DOC.md  ← living UX/UI spec (grows as backend grows)
│   ├── sessions/                  ← session prompt chain (S001 → S002 → …)
│   └── archive/                   ← intermediate zip snapshots (historical, not in git)
├── brand/
│   └── zuka-brand-identity.html   ← brand identity (open in a browser)
└── scripts/
    ├── zuka_arsenal_install.sh    ← Claude Code setup (SOUL, agents, plugins, aliases)
    └── termux/                    ← Android/Termux repo-access utilities
```

---

## Where to start

1. **`docs/architecture/bible-v4/00_ZukaBibleV4_Master_Index.md`** — the map of the
   entire architecture. ZukaBibleV4 supersedes the canonical-volumes and
   books-appendices folders (those are the source material it was built from).
2. **`scripts/zuka_arsenal_install.sh`** — run to set up your Claude Code
   environment (SOUL files, subagents, security baseline, bible-fetch aliases).
3. **`docs/design/ZUKA_DESIGN_LIVING_DOC.md`** — the design spec the
   `zuka-designer` agent appends to as you build each backend capability.

---

## The one action no document can substitute for

Engage qualified Ugandan legal counsel for **DPPA 2019** compliance before
significant user growth. The DPPA applies from the first user. See
`docs/architecture/bible-v4/23_Legal_Compliance_Monetization.md`.

---

*Built in Kampala. Built for Africa. Built for the world.*
