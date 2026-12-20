<!-- markdownlint-disable MD041 --><!-- CurseForge project description. CurseForge projects can use markdown descriptions, so paste this as-is; no BBCode conversion needed. Keep in sync with README.md: update it whenever a README change affects functionality or configuration. Deliberately terse, and it must stay silent about the addon's easter egg (see AGENTS.md); keep it that way when updating. Do not hard-wrap prose: one paragraph or list item per line, because mid-line breaks cause formatting problems when pasted. -->

DressForTheOccasion is a reminder addon for WoW Forever. Assign zones to items once -- "wear the Argent Dawn Commission in Stratholme" -- and whenever you enter or spawn into a configured zone without that item equipped, a large banner at the top of the screen tells you what you forgot to put on.

## What it does

- Scans your bags and worn equipment for usable, equippable gear when you sign in, loot something, or level up, and keeps the list current. Items stay listed once seen, so gear parked in the bank stays configurable.
- The `/dfto` panel lists that gear alphabetically with a filter box. Expand an item, press **Add zone...**, and pick from a filterable list of every zone, dungeon and named subzone in the game (subzones such as Booty Bay join the list as you visit them); zones the item already has are dimmed. Each assignment gets an X button, and **Rescan** refreshes the list on demand.
- When you enter or spawn into a configured zone without the item equipped, a banner appears at the top of the screen -- one line per missing item, click-through apart from its X button. It auto-hides after 15 seconds, dismisses with the X, and clears the moment you equip the item.
- An **Import / Export** window backs up and shares configurations: the export string covers every assigned item with its zones; **Merge import** adds it on top of what you already have, **Replace import** restores it exactly. Imports apply the same gear rules as scanning, so another class's configuration imports with its unusable items skipped and counted.

## How it works

- A reminder matches the current zone by map ID first and by zone name as a fallback, so a configured zone still triggers when the client reports a phased variant of the zone or you are inside an instance with no map entry of its own.
- Configuration is saved per character in SavedVariables; to reset everything, delete `WTF\Account\<account>\SavedVariables\DressForTheOccasion.lua` and reload.

## Slash commands

```text
/dfto          toggle the configuration panel
/dfto help     print the command list
/dfto debug    show debug info
/dfto test     show a test reminder banner
```

## Notes and limits

- Built for WoW Forever only (`## Interface: 16001`).
- The addon never equips anything: it only reads your bags and shows a banner.

## AI Advisory / Warranty

While a human is responsible for the design, overall architecture, and testing of this project, AI was used to produce the codebase. This is a hobby addon offered as-is, with no warranty of any kind: use it at your own risk. It only reads your bags and shows reminders -- it never equips, moves, or sells anything -- so it cannot lose you an item or your coin. Unofficial, not affiliated with or endorsed by Blizzard Entertainment.
