# DressForTheOccasion

![The reminder banner for Scholomance telling you to equip the Argent Dawn Commission.](doc/img/screenshot-banner.png)

Reminds you to equip the right gear for the zone you are entering. Assign
zones to items once -- "wear the Argent Dawn Commission in Stratholme" --
and whenever you enter or spawn into a configured zone without the item
equipped, a large banner at the top of the screen tells you what you forgot
to put on.

## Table of Contents

- [What it does](#what-it-does)
- [Slash commands](#slash-commands)
- [Configuration](#configuration)
- [Install](#install)
- [Verifying in game](#verifying-in-game)
- [Files](#files)
- [AI Advisory / Warranty](#ai-advisory--warranty)

Built for **WoW: Forever** -- Blizzard's third WoW version alongside
retail and Classic. Forever is a Mainline-family client, so the addon uses
the modern `C_Item` / `C_Container` / `C_Map` API.

## What it does

- Scans your bags and worn equipment for usable, equippable gear when you
  sign in, loot something, or level up, and keeps the list current (items
  stay listed once seen, so gear in the bank remains configurable).
- Lets you attach zones to items in the `/dfto` panel: pick from an
  alphabetical, filterable list of every zone, dungeon and named subzone
  in the game (subzones such as Booty Bay join the list as you visit
  them), with the special cases pinned at the top.
- Special cases are fallbacks: assign an item to **\<Any Outdoor Area\>**,
  **\<Any City\>**, **\<In Instance\>**, **\<Swimming\>**, **\<Mounted\>**
  or **\<Anywhere\>** and it is suggested in every matching place that no
  item has a specific zone assignment for -- one configured zone covers
  that place and silences the fallbacks there until you leave it.
- When you enter or spawn into a configured zone without the item equipped,
  a large warning banner appears at the top of the screen -- one line per
  missing item, auto-hiding after 15 seconds, dismissable with its X button,
  and it clears itself the moment you equip the item. Within one occasion an
  item is reminded about at most twice by default; riding through a loading
  screen into another zone refills the count.
- Only equips when you tell it to: the banner never acts on its own, but
  clicking it equips the wired item from your bags -- one click per item,
  the wiring advancing through the reminder sequence (the gold
  "Click to equip:" line names it). Clicks are ignored in combat, so no
  protected path is ever touched, and a reminder that can only swap with
  itself (two trinkets for one zone) leaves the banner inert for you to
  finish by hand.

## Slash commands

```text
/dfto          toggle the configuration panel
/dfto help     print the command list
/dfto debug    show debug info
/dfto test     show a test reminder banner
```

## Configuration

![The DressForTheOccasion configuration panel and the zone picker.](doc/img/screenshot-config.jpg)

*The panel with the Argent Dawn Commission expanded (left) and the zone
picker about to assign Scholomance to it (right).*

Open the panel with `/dfto`:

- **Filter box** -- narrows the item list by name or item ID.
- **Item rows** -- sorted alphabetically with an icon and a count of
  assigned zones. Click a row to expand it: its assigned zones are listed
  alphabetically, each with an X button that removes the assignment, plus
  an **Add zone...** button.
- **Add zone...** -- opens the zone picker: a filter box and the full
  alphabetical zone list (zones, dungeons and visited subzones,
  deduplicated), with the special cases -- **\<Any Outdoor Area\>**,
  **\<Any City\>**, **\<In Instance\>**, **\<Swimming\>**, **\<Mounted\>**,
  **\<Anywhere\>** -- pinned at the top. Click a zone to select it, then
  press **Add zone**. Zones the item already has are dimmed. Escape or the
  close button dismisses the picker.
- **Rescan** -- re-scans bags and worn equipment immediately.
- **Import / Export** -- opens a window for backing up, sharing, and
  restoring the configuration. The export string (one copyable line)
  covers every item you have assigned zones to, with those assignments --
  unassigned gear stays out, and with nothing assigned the box shows a
  hint instead of a string; open the window and press **Ctrl+C** to copy.
  Paste a string into the import
  box: **Merge import** adds the incoming items and zones on top of what
  you already have, **Replace import** wipes the item list first and
  restores the export exactly (the backup-restore path). Imports apply the
  same gear rules as scanning, so another class's configuration imports
  with its unusable items skipped and counted on the status line.

![The Import / Export window over the configuration panel.](doc/img/screenshot-import-export.png)

*The panel with the Import / Export window open: the export string is
pre-selected -- press **Ctrl+C** to copy it -- and the import box takes a
pasted string for **Merge import** or **Replace import**.*

Choices persist per character in the SavedVariables file
(`WTF\Account\<account>\SavedVariables\DressForTheOccasion.lua`), which the
addon creates on first save. To reset everything, delete that file and
reload.

## Install

### From the repository

Run `install.ps1` from the repository root. It resolves the Forever client's
AddOns folder automatically (Blizzard registry keys, then well-known install
roots), clean-replaces any existing `DressForTheOccasion` folder there, and
copies the payload: `DressForTheOccasion.lua`,
`DressForTheOccasion_Options.lua`, `DressForTheOccasion.toc`, `LICENSE`,
`README.md`, and the screenshots under `doc\img`. Packaging tooling never
lands in the installed folder.

```powershell
.\install.ps1                                  # auto-detected destination
.\install.ps1 -Destination '<client>\Interface\AddOns'
.\install.ps1 -WhatIf                          # dry run, nothing is touched
```

The script refuses to install when the resolved destination is this
repository itself (the development checkout lives in AddOns already, so a
clean replace there would delete the git repository and tooling) and throws
with manual-install instructions when no writable destination is found --
system-wide locations may require an elevated session.

### From a zip

```powershell
.\pack.ps1         # builds dist\DressForTheOccasion-<version>.zip (version from the .toc)
.\cleanup.ps1      # removes dist\ and other known build artifacts
```

The zip root contains a `DressForTheOccasion\` folder with `install.ps1`
bundled, so recipients have two install paths: extract it straight into the
client's `Interface\AddOns\` folder, or extract anywhere and run the bundled
`install.ps1` from the `DressForTheOccasion\` folder. All three scripts
support `-WhatIf`; `cleanup.ps1` is allowlist-driven and only ever removes
the known artifact categories.

Then restart the client or `/reload`.

## Verifying in game

The addon can only be tested in the game client:

1. `/run print((select(4, GetBuildInfo())))` prints the client's interface
   build, which must match the TOC's `## Interface` value.
2. Restart or `/reload` -- no Lua error frame, "DressForTheOccasion" listed
   as loaded.
3. `/dfto` opens the panel; `/dfto help` prints the commands; `/dfto test`
   shows a banner.
4. Loot or equip some gear -- it appears in the list.
5. Expand an item, add a zone through the picker, then enter that zone
   without the item equipped -- the banner appears and auto-hides after
   15 seconds; equipping the item dismisses it immediately. Click the
   banner body instead -- the item equips from your bags and the gold
   "Click to equip:" line advances to the next reminder (clicks do nothing
   in combat).
6. Remove the zone with the X button -- no banner in that zone anymore.
7. Assign **\<Any Outdoor Area\>** to an item (the picker's pinned top
   row) -- the banner appears in outdoor zones that no item is assigned
   to, and goes quiet inside a zone another item is assigned to.
8. Open **Import / Export** -- the export string is pre-selected; Ctrl+C
   copies it. Paste it back and **Merge import** -- every item reports as
   imported and nothing changes. Delete the SavedVariables file, reload,
   paste and **Replace import** -- the configuration comes back exactly,
   special-case assignments included.

## Files

| File | Purpose |
| --- | --- |
| `DressForTheOccasion.lua` | Gear scan, zone detection and enumeration, reminder banner, slash commands |
| `DressForTheOccasion_Options.lua` | Configuration panel and zone picker bound to the saved config |
| `DressForTheOccasion.toc` | Addon manifest (`## Interface`, `## SavedVariablesPerCharacter`) |
| `install.ps1` / `pack.ps1` / `cleanup.ps1` | Distribution scripts (see [Install](#install)) |
| `AGENTS.md` | Notes for agent contributors: client facts, internals, verification checklist |

## AI Advisory / Warranty

While a human is responsible for the design, overall architecture, and
testing of this project, AI was used to produce the codebase.

This project is a hobby addon offered as-is, with no warranty of any kind:
use it at your own risk. It only reads your bags, shows reminders, and --
when you click the reminder banner -- equips the item the banner names,
out of combat only. It never moves, sells, or deletes anything on its own
initiative, so it cannot lose you an item or your coin.

This project is unofficial and not affiliated with or endorsed by Blizzard
Entertainment.
