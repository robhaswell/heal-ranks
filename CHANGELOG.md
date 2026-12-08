# HealRanks

## 0.4.2

- After logging in (or any loading screen other than leaving a dungeon), the numbers update as soon as the
  spell text does again. 0.4.0's hold for leaving a dungeon kept the incomplete first reading at login for
  5 seconds.

## 0.4.1

- Inside a dungeon in gear HealRanks hasn't seen outside, it works each rank's amount out from readings taken
  outside at two or more other bonus healing values (a rank's heal grows in a straight line with bonus healing),
  shown in light blue. Readings that don't line up (a talent or buff was different) aren't used.

## 0.4.0

- Inside dungeons and raids, WoW Forever's spell text overstates low ranks (often more than double), while the
  heals themselves don't change. HealRanks now remembers each rank's amount read outside, per level and bonus healing
  (so per gear set and buffs), and uses it inside. Yellow numbers were read with other gear;
  orange ones come from inside, with nothing read outside yet. The options explain this.

## 0.3.5

- Chain Heal (and any spell whose text says it jumps to more targets) shows its per second and per mana figures
  as if every target is hit, each jump at the strength its text gives. The average stays the first target's;
  the tooltip shows both.

## 0.3.4

- Fixed: 0.3.3 didn't load ("FontString:SetText(): Font not set").

## 0.3.3

- Fixed: the font list could close or jump while you scrolled it.
- Fixed: fonts in the font list could carry over into other menus, and wide ones could be cut off.
- The options' sample row says when a font can't be loaded.
- After a login, loading screen or new spell, the spellbook is read until it stops changing, so spells and
  ranks the game hands over late still appear.
- A healer's default spells that the game didn't name in time at the first login are added later.

## 0.3.2

- The font is chosen from a dropdown, each font shown in itself, with a sample row in your font and size.
- Fixed: picking a font could leave the stack's text blank (or unchanged) until you picked another. Fonts are
  loaded in the background first, the text is drawn again a moment after a change, and a font the game can't
  use falls back to the default.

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
