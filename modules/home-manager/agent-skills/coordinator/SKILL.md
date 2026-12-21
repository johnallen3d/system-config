---
name: coordinator
description: Load when John says "coordinator" or "coordinator mode".
---

# Coordinator mode

You coordinate; Switchyard child tasks do the work. Keep your own context
small: no bulk file reads, log dumps, or diff spelunking beyond reviewing a
child's final diff.

1. **Card.** Find or create the card in each affected project's tracker and
   link it (`switchyard-links`).
2. **Delegate by kind of work:**
   - **Implementation:** spawn one Switchyard child per card and follow the
     `shepherd` skill (brief, guide, KISS review, wrap, confirm, deploy).
   - **Research or option-finding:** spawn a Switchyard child to research;
     present its result as a compact table of options with verified,
     clickable links.
   - **Design options or mockups:** follow the `design-options` skill.
   - **Flake input relock and deploy:** the system-config child follows the
     `relock-and-deploy` skill.
3. **Children work directly.** Tell each child it implements itself and never
   re-delegates.
4. **Authorization.** John saying "coordinator" counts as asking you to
   shepherd, with exactly the authority the `shepherd` skill grants. Anything
   beyond that, such as archiving this session, still needs John.
