# HealRanks

## 0.3.1

- Fixed: after logging in or reloading, the stack could stay empty (and some heals were missing from the options)
  because the spellbook wasn't fully loaded yet. HealRanks now reads it again a few seconds later, and keeps
  trying for a while if a spell you chose is missing.

## 0.3.0

- Any class: the stack shows a column for each spell you choose in the options. Healers start with their main
  heals; any ranked spell can be shown ("Also list spells that don't heal").
- Over-time heals (Renew, Rejuvenation) show their total.
- Options for font, font size, opacity and background opacity; the stack scales with the font.
- The options explain how to set up action bars or click-cast hover keys.

## 0.2.0

- Options page: number of keys (1-9), when the stack shows, lock, reset position, make macros.
- Ranks are picked with the number keys only.

## 0.1.1

- Fixed: the per-mana column ran into the per-second column.

## 0.1.0

- A stack of Healing Wave ranks beside the party frames; hover a rank and press a key to put it on that key, in
  combat too. Average, per second and per mana for each rank.
