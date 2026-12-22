# CHANGELOG

## Table of Contents

- [Version 1.3.0](#version-130---2026-12-22)
- [Version 1.2.0](#version-120---2026-12-20)
- [Version 1.1.0](#version-110---2026-12-20)
- [Version 1.0.0](#version-100---2026-12-20)

## Version 1.3.0 - 2026-12-22

### Added - 1.3.0

- **\<Mounted\>** special case: an item assigned to it is suggested while
  mounted, in or out of instances, in every place no other item covers.
  It joins the special cases pinned at the top of the zone picker.

- A per-item display budget for the reminder banner: within one occasion
  an item is listed in at most `BANNER_MAX_ITEM_DISPLAYS` (2) banners, and
  riding through a loading-screen zone change refills every budget with
  the new occasion. Capped items stay missing -- the secret say and the
  zone matching still see them -- but the banner stops listing them, and
  `/dfto debug` reports what is capped.

### Fixed - 1.3.0

- The reminder banner no longer stays up for an item the character is
  wearing. Every evaluation now re-reads the worn equipment together with
  the zone, and an equipment change schedules a short follow-up evaluation,
  so a snapshot taken while an equip was still settling cannot keep the
  banner claiming a missing item until some unrelated bag change happened
  to refresh the set.

- Dismissal sticks: the X button and the 15-second auto-hide are no longer
  undone by the once-per-second evaluation re-check, which used to rebuild
  and re-show the same reminder within a second of either hide. A dismissed
  reminder returns only when its content changes, when nothing is missing
  any more, or on a loading-screen zone change.

- `/dfto test`'s sample banner is no longer hidden by the evaluation
  re-check about a second after it appears; it now survives until its own
  15-second auto-hide, and dismissing it does not silence a later real
  reminder with the same content.

### Changed - 1.3.0

- The reminder banner titles itself "Dress for the occasion!" with no
  location in the title. Matching is unchanged, and a reminder can now
  fire in places the client reports no name for.

## Version 1.2.0 - 2026-12-20

### Added - 1.2.0

- Special-case zone assignments: an item can be assigned to a condition
  instead of a place -- **\<Any Outdoor Area\>**, **\<Any City\>**,
  **\<In Instance\>**, **\<Swimming\>** or **\<Anywhere\>** -- from rows
  pinned at the top of the zone picker. These fire wherever no item has a
  specific zone assignment for the current location; one specific
  assignment covers its place and silences every fallback there.
  `/dfto debug` reports which special cases are live and whether the zone
  is covered or unassigned.

- Rarity colours in the panel: item names render in the item's quality
  colour -- a green uncommon such as Carrot on a Stick shows green -- with
  the tooltip title tinted to match. The colour comes from the client's own
  quality palette, falling back to the quality stored in the item's link
  for gear whose data is not loaded yet.

- Click-to-equip on the reminder banner: the banner body is now clickable
  and wired to the first missing item in the sequence (that line reads
  "Click to equip:" in gold). A click equips the wired item from your bags
  through the ordinary bag-use API -- clicks are ignored in combat, so no
  protected path is ever touched -- and the banner re-wires to the next
  reminder on the following evaluation. Items already attempted this
  banner cycle are skipped, so a reminder that can only swap with itself
  (two trinkets for one zone) leaves the banner inert for you to finish
  by hand.

## Version 1.1.0 - 2026-12-20

### Added - 1.1.0

- Focus indication for text fields: every text field in the config UI --
  the panel and picker filter boxes and the import/export areas -- draws
  a gold outline while it holds input focus, and clicking anywhere in an
  import/export field, not just on its text area, focuses it.

- Subzone assignments: named subzones such as Booty Bay, which have no map
  of their own on this client, are learned from the minimap subzone text as
  you visit them outdoors. They then appear in the zone picker, a reminder
  configured for one fires while the minimap shows that subzone, the banner
  titles itself with the subzone while you stand in it, and `/dfto debug`
  reports the subzone text and its cache state.

### Changed - 1.1.0

- The configuration panel always opens with every item row collapsed;
  row expansion is no longer remembered between sessions or across a
  Replace import (a Merge import leaves the current expansion alone),
  and the retired `ui.expanded` key is cleaned out of saved files on
  init.

## Version 1.0.0 - 2026-12-20

### Initial Release - 1.0.0

Initial release of DressForTheOccasion, a WoW: Forever addon that reminds
you to equip location-specific gear when you enter a zone that wants it.

- Gear scan: walks every bag and the worn equipment slots on sign-in, loot
  and level-up, admitting only usable, equippable gear; items stay listed
  once seen, so gear parked in the bank remains configurable.
- Zone assignments: attach any zone or dungeon in the game to an item from
  the `/dfto` panel through an alphabetical, filterable zone picker, with
  already-assigned zones dimmed and a remove button on each assignment.
- Reminder banner: entering or spawning into a configured zone without the
  item equipped shows a top-of-screen banner, one line per missing item,
  auto-hiding after 15 seconds, dismissable with its X button, and it
  clears the moment the item is equipped. The addon never equips anything
  itself.
- Import / export: back up, share and restore configurations as a single
  copyable string -- merge on top of the current setup or replace it
  exactly, with another class's unusable items skipped and counted.
- Slash commands: `/dfto` toggles the configuration panel, with `help`,
  `debug` and `test` subcommands.
- Distribution: `install.ps1` clean-installs into the Forever client,
  `pack.ps1` builds the release zip, and `cleanup.ps1` removes build
  artifacts.
