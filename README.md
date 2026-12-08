# HealRanks

A World of Warcraft: Forever addon that puts **any rank of your spells on your keys, and lets you change which rank
in the middle of a fight**.

Healers in Forever choose between ranks all the time: a cheap rank for the rogue, a big one for the tank. With
HealRanks you keep a few keys (1, 2, 3, ...) that cast on whoever is under your mouse, and a small stack of your
spell ranks beside your party frames. Hover a rank and press a number key: that key now casts that rank. It works
in combat.

- One column per spell you choose, lowest rank at the bottom. Healers start with their main heals (Shaman: Healing
  Wave; Priest: Flash Heal, Greater Heal, Heal; Paladin: Holy Light, Flash of Light; Druid: Healing Touch,
  Regrowth). Any class can show any ranked spell.
- Each rank shows its average amount, amount per second of casting and per mana, read from the spell's own
  tooltip (your spell power included). Over-time heals show their total. Jumping heals (Chain Heal) count every
  target in their per second and per mana figures.
- Inside dungeons and raids the game's spell text overstates low ranks (the heals don't change), so HealRanks uses
  the amounts it read outside with the same gear and buffs, or works them out from readings with other gear (light
  blue). Yellow: read with other gear; orange: inside, may be too high.
- Coloured key badges show which rank is on which key.
- New ranks appear as you learn them.
- Options (Options > AddOns > HealRanks, or `/healranks`): which spells, how many keys (1-9), when the stack shows
  (always, in a group, in a party, in combat, ...), font, font size, opacity, background, position.

## Setting up

1. Open the options and click **Make macros**. It makes character macros `HealRanks1`, `HealRanks2`, ... (one per
   key), each `/click HealRanksN`. Each casts the rank on that key at the unit under your mouse.
2. Put the macros where you press them:
   - **Action bars:** drag each macro to an action button and bind that button to a key. Hover a party or raid
     frame and press it.
   - **Click-cast addons** (EllesmereUI, Clique, Cell, ...): make each macro the hover-cast for a key, for example
     in EllesmereUI's click-cast a Macro binding, `HealRanks1`, on hover key 1.
3. Hover a rank in the stack and press a number key to put that rank on that key.

If a key casts on you rather than the frame you hover, check Options > Combat > Self Cast key.

## Why the macros

In Forever, `/cast Healing Wave` always casts your highest rank. A lower rank has to be cast by its spell ID, which
HealRanks does with a hidden button per key; the macros press those buttons. Changing what a button casts in combat
goes through Blizzard's secure handlers, the same way action bar paging works, so the addon never casts anything
itself: every cast is your key press.

## Commands

`/healranks` opens the options. `/healranks lock`, `unlock`, `macros`, `reset`, `status`.

## Development

Pure logic and the secure snippets are tested offline with LuaJIT: `luajit tests/run.lua` from the repo root.

## License

MIT. See [LICENSE](LICENSE).
