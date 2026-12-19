# DressForTheOccasion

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

Built for **WoW: Forever (1.60.1)** -- Blizzard's third WoW version alongside
retail and Classic. Forever is a Mainline-family client, so the addon uses
the modern `C_Item` / `C_Container` / `C_Map` API.

## What it does

- Scans your bags and worn equipment for usable, equippable gear when you
  sign in, loot something, or level up, and keeps the list current (items
  stay listed once seen, so gear in the bank remains configurable).
- Lets you attach zones to items in the `/dfto` panel: pick from an
  alphabetical, filterable list of every zone and dungeon in the game.
- When you enter or spawn into a configured zone without the item equipped,
  a large warning banner appears at the top of the screen -- one line per
  missing item, auto-hiding after 15 seconds, dismissable with its X button,
  and it clears itself the moment you equip the item.
- Never equips anything for you: it is a reminder, not an auto-equipper, so
  there is no protected-function taint to worry about.
- Has a small secret for players who enter combat anyway (see if you can
  find it -- the configuration lives at the top of `DressForTheOccasion.lua`).

## Slash commands

```text
/dfto          toggle the configuration panel
/dfto help     print the command list
/dfto debug    show debug info (not yet implemented)
/dfto test     show a test reminder banner
```

## Configuration

Open the panel with `/dfto`:

- **Enable reminders** -- the master switch. When off, no banners and no
  say lines; the addon stays idle until you turn it back on.
- **Show zone banner** -- silences only the banner; the secret say (if
  enabled at the top of the Lua file) keeps working.
- **Filter box** -- narrows the item list by name or item ID.
- **Item rows** -- sorted alphabetically with an icon and a count of
  assigned zones. Click a row to expand it: its assigned zones are listed
  alphabetically, each with an X button that removes the assignment, plus
  an **Add zone...** button.
- **Add zone...** -- opens the zone picker: a filter box and the full
  alphabetical zone list (zones and dungeons, deduplicated). Click a zone
  to select it, then press **Add zone**. Zones the item already has are
  dimmed. Escape or the close button dismisses the picker.
- **Rescan** -- re-scans bags and worn equipment immediately.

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
`DressForTheOccasion_Options.lua`, `DressForTheOccasion.toc`, `LICENSE`, and
`README.md`. Packaging tooling never lands in the installed folder.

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

1. `/run print((select(4, GetBuildInfo())))` should print `16001`.
2. Restart or `/reload` -- no Lua error frame, "DressForTheOccasion" listed
   as loaded.
3. `/dfto` opens the panel; `/dfto help` prints the commands; `/dfto test`
   shows a banner.
4. Loot or equip some gear -- it appears in the list.
5. Expand an item, add a zone through the picker, then enter that zone
   without the item equipped -- the banner appears and auto-hides after
   15 seconds; equipping the item dismisses it immediately.
6. Remove the zone with the X button -- no banner in that zone anymore.
7. Toggle **Enable reminders** off -- nothing shows or says anything.

## Files

| File | Purpose |
| --- | --- |
| `DressForTheOccasion.lua` | Gear scan, zone detection and enumeration, reminder banner, the secret say, slash commands |
| `DressForTheOccasion_Options.lua` | Configuration panel and zone picker bound to the saved config |
| `DressForTheOccasion.toc` | Addon manifest (`## Interface: 16001`, `## SavedVariablesPerCharacter`) |
| `install.ps1` / `pack.ps1` / `cleanup.ps1` | Distribution scripts (see [Install](#install)) |
| `AGENTS.md` | Notes for agent contributors: client facts, internals, verification checklist |
