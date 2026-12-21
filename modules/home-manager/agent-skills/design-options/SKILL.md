---
name: design-options
description: Run a multi-model design bake-off across Switchyard child tasks (Claude Opus, Antigravity Gemini Neon, Nano Banana via Ardia, plus optional extra directions) and publish a combined dark-theme HTML comparison report on the tailnet.
---

# Multi-model design options

Coordinate design alternatives across models in parallel, inspect every render
by eye, and publish one combined **dark-theme** HTML comparison report on the
tailnet. Design exploration stays out of the repo until John picks a winner.

## 1. Setup

- If the repository tracks work in Fizzy and no card covers the task, create
  and link one (`switchyard link REF`) before spawning children.
- Pick a kebab-case topic folder `/tmp/<topic>/` and put any shared baseline
  assets or screenshots there (e.g. `current.png`) so every child works from
  the same reference.

## 2. Spawn one Switchyard child per model

Spawn children in parallel with `spawn_task`, passing your `parent_block` and
`parent_session` (so settle notices wake you — never poll) and
`checkpoint: false`. Each child makes `N` designs (default `2` unless John
asks for another count):

- **Claude Opus** (`harness: "claude"`, `model: "opus"`): labels
  `Opus Design 1`, `Opus Design 2`, …
- **Antigravity Gemini Neon** (`harness: "agy"`, `model: "gemini-4-neon-high"`):
  labels `Neon Design 1`, `Neon Design 2`, …
- **Nano Banana via Ardia** (`harness: "claude"`, `model: "sonnet"` or `"opus"`,
  `host: "m4-mbp"` where Ardia runs with John's Google login): uses the `ardia`
  skill on `https://gemini.google.com` ("Create image") to generate visual
  concepts (plus cropping/tracing if vector assets are needed), leaving zero
  opened tabs behind. Labels `Nano Banana Design 1`, `Nano Banana Design 2`, …
- **Optional extra / wildcard**: when John asks for an "agent's choice" or a
  deliberately different direction (e.g. text-only or a radical simplification),
  spawn an extra child with a distinct reference name (e.g. `Text-Only Design`).

In every child's prompt, specify:
1. The goal, constraints, palette/sizes, target surfaces, and shared baseline
   paths under `/tmp/<topic>/`.
2. Its exact output directory `/tmp/<topic>/<model>/` and reference names.
3. No repo edits, commits, deploys, or live app setting changes — keep the
   worktree clean.
4. Render every design and inspect the renders **by eye** before finishing.
5. Put its summary (and any honest caveats) in its final reply and end its
   turn; don't call `message_parent`.

## 3. Per-child output contract & review

Each child writes:
- `/tmp/<topic>/<model>/design-1/`, `design-2/`, … — design assets, mockups,
  or proposed diffs/specs.
- `/tmp/<topic>/<model>/manifest.json` — reference ID, short title, direction
  summary, asset paths, and caveats for each design.
- Rendered preview PNG(s) on a dark background at actual target sizes (e.g.
  `preview.png`), checked by eye (view them with your image-reading tool).

As each child settles, check its `manifest.json` and preview renders by eye
yourself, then archive the finished child with `stop_task`.

## 4. Build the combined dark-theme HTML report

Assemble all designs (plus a `Current` baseline when comparing against
existing UI) into `/tmp/<topic>/report/index.html`:

- **Always dark theme** — dark background, light text; never a light-mode
  variant.
- **Self-contained report folder** — copy or inline every image/SVG into
  `/tmp/<topic>/report/` using relative paths so the static server serves
  everything cleanly.
- **Unmistakable reference IDs** — show each option's exact name
  (`Opus Design 1`, `Neon Design 2`, `Nano Banana Design 1`, …) on every card
  and switcher (a copy-pick button or summary table makes it easy for John to
  say "pick Opus Design 2").
- **Real-context mockups** — show each design where it actually lives (e.g.
  iOS app + iOS widget, macOS window/tabs, SketchyBar + Dynamic Island,
  true-size specimens) with interactive switching when helpful.
- **Verify the report by eye** — screenshot `/tmp/<topic>/report/index.html`
  (e.g. headless Chrome or Ardia) and view it with your image-reading tool
  before sharing.

## 5. Publish and open

Run the Nix-managed helper to publish on the tailnet and open in John's
browser (pass `--no-open` if you want to inspect the live URL before opening
John's browser):

```bash
publish-report /tmp/<topic>/report <slug>
```

If `publish-report` is missing, follow the CLAUDE.md report rules.

Reply to John with the tailnet URL and a compact table of reference IDs,
directions, and key caveats.

## 6. After John picks

Once John chooses a design (or a mix), implement it via `/shepherd` or in a
task worktree, keeping design exploration separate from code changes.
