# DressForTheOccasion

WoW **Forever** addon that reminds you to equip location-specific
gear when you enter a zone that wants it ("wear the Argent Dawn Commission
in Stratholme"). The core lives in `DressForTheOccasion.lua` (gear scan,
zone detection and enumeration, reminder banner, the secret say, slash
commands); `DressForTheOccasion_Options.lua` holds the configuration panel
and the zone picker (a plain, self-contained window -- see the Settings-API
note below for why it is not an Interface Options category);
`DressForTheOccasion.toc` wires both up. There is no build step, package
manager, test suite, or CI. This folder is the addon's own git repository,
living inside the Forever client's `Interface/AddOns/` path.

## Table of Contents

- [Forever client facts](#forever-client-facts)
- [How it works](#how-it-works)
- [Code constraints](#code-constraints)
- [Verifying changes](#verifying-changes)
- [Tooling](#tooling)

## Forever client facts

- World of Warcraft: Forever is an **official Blizzard product** -- the third
  version of WoW alongside retail and Classic, built by the Classic team,
  announced at BlizzCon in September 2026 and released 2026-11-04 (internal
  codename Camelot; the community's shorthand is "Classic+"). It is set in a
  separate-continuity time bubble of original Azeroth's first year, frozen
  before Molten Core, and grows without expansions. Official page:
  <https://worldofwarcraft.blizzard.com/en-us/forever> -- never mistake it for
  a private server or a custom client; Blizzard bug fixes and addon
  restrictions apply (an in-game `/bug` report reaches Blizzard QA).
- Forever is a **Mainline-family client**: the UI codebase follows the
  modern retail line. The TOC's `## Interface` must match the running
  client's build; verify in-game with
  `/run print((select(4, GetBuildInfo())))`.
- Legacy bare globals are gone: use `C_Item.GetItemInfo`, `C_Container.*`,
  `C_Timer.*`, `C_Map.*`. Never call bare `GetItemInfo` /
  `GetContainerItemInfo`. The removals continue past the ones this addon
  uses: the bare `GetItemQualityColor` global is nil here (deprecated
  10.2.6, fallback removed 12.1.5) -- the live API is
  `C_Item.GetItemQualityColor(quality)` with the same returns. Nil-guarding
  a gone global silently skips the code that depends on it (the panel's
  rarity tints rendered white for a whole session that way, found
  2026-12-20).
- Item hyperlinks on this client carry a **named** colour escape, not raw
  RGB: `C_Item.GetItemInfo`'s link reads
  `|cnIQ<quality>:|Hitem:...|h[Name]|h|r` (e.g. Carrot on a Stick is
  `|cnIQ2:`). A `|c` escape followed by non-hex means "named colour
  `IQ<quality>`", so a `^|c%x%x` parse matches nothing; read the quality
  from `^|cnIQ(%d+):` and feed it to the colour API instead (found
  2026-12-20).
- The `INVTYPE_*` globals are localized display strings ("Bag", "Trinket"),
  not the tokens `GetItemInfo` returns ("INVTYPE_BAG", "INVTYPE_TRINKET").
  The original gear filter keyed its slot blacklist with the globals, no
  lookup ever hit, and every item with a non-empty equipLoc entered the
  list -- tools, quest items and bags included (found 2026-12-20). Compare
  equipLoc values against literal tokens, never against the globals.
- Midnight's addon restrictions (secret values, no `COMBAT_LOG_EVENT`
  registration) are active but do not touch bag/item/map data.
- Addon chat sends (`SendChatMessage`, SAY/YELL/EMOTE included) are blocked
  outside instances without a hardware event: the client reports
  `ADDON_ACTION_BLOCKED` blaming an `UNKNOWN()` protected function and
  silently drops the text -- a blocked call raises no Lua error, so `pcall`
  cannot catch it. Inside party/raid instances the send goes through even
  in combat (verified 2026-12-19: the say fired on a mid-pull combat entry
  in the Stockade). Event-driven chat lines can therefore only ever fire
  from inside instances.
- Bag layout: reagent bag exists; a keyring is likely but its `Enum.BagIndex`
  member is unconfirmed. Both are feature-detected in `BuildBagIndexList()`
  with `GetContainerNumSlots(bag) > 0` guards -- never assume bag indexes.
- Instance maps do not exist as uiMaps on this client: `C_Map.GetMapInfo`
  returns nothing for Stratholme or Scholomance under any id (probed
  1-6000), and the map tree yields world zones only. Measured
  `Enum.UIMapType` values: Cosmic 0, World 1, Continent 2, Zone 3,
  Dungeon 4, Micro 5, Orphan 6. Dungeon and raid reminders therefore match
  by zone name via `GetRealZoneText` against seeded cache entries
  (synthetic ids from 100001), never by resolved map id. Seed names must be
  the client's exact zone text, which is not always the vanilla name:
  inside The Stockade `GetRealZoneText` reports "Stormwind Stockade"
  (verified in game 2026-12-19). Instance names unknown to the cache are
  learned at runtime (`IsInInstance`-gated) under learned ids from 110001,
  so a wrong or missing seed name is collected on first visit; correcting
  a seed name in place heals the cache at its existing id, keeping old
  assignments valid.
- `GetRealZoneText` follows the zone-level area, not the minimap subzone:
  standing in Booty Bay it reports "Stranglethorn Vale" while
  `GetSubZoneText` reports "Booty Bay" (verified 2026-12-20). An
  instance's name is still reported by outdoor territory at zone level:
  standing in Western Plaguelands at Scholomance reported
  `GetRealZoneText` "Scholomance" while `GetBestMapForUnit` resolved to
  the Western Plaguelands uiMap (observed 2026-12-20, with the WPL zone
  channels joined -- outdoors, not inside). Raw zone text alone therefore
  cannot distinguish "at the instance door" from "inside the instance";
  gate instance-name matching on `IsInInstance()`. Subzones have no uiMap
  of their own on this client (Booty Bay never shows up through the tree
  walk or the 1-5000 `GetMapInfo` sweep) and are learned from
  `GetSubZoneText` at runtime instead.
- The options panel is a self-contained frame, not a Settings-API category:
  registering settings writes addon-owned entries into Blizzard's shared
  Settings registry, and the action bar's secure click handler reads that
  registry (`Settings.GetValue "lockActionBars"`) on every bar click. On
  Forever that read taints the click, and a tainted secure click cannot call
  `UseAction` during combat lockdown -- every bar click in combat fails with
  `ADDON_ACTION_FORBIDDEN` blaming the addon. Do NOT move the panel back to
  the Settings API on this client. No installed addon on this client uses
  `UIDropDownMenu` either, so the zone picker is a plain scroll list rather
  than a dropdown.
- `UI-DialogBox-Background` reads as translucent: two windows built
  identically with it rendered different interior shades over different
  world content (observed 2026-12-19: the picker read darker than the
  panel with both backdrops untouched). The config windows therefore use
  a solid `Interface\\Buttons\\WHITE8X8` fill tinted by
  `CONFIG_UI_BACKDROP_COLOR`, keeping the ornate DialogBox border.
- WoW addons have no clipboard-write API: the import/export window's copy
  flow is focus + `HighlightText()` + the user's Ctrl+C. Edit boxes do
  paste (`Ctrl+V`) natively, so only the write side needs this dance.
- SavedVariables (`## SavedVariablesPerCharacter: DressForTheOccasionDB`) are
  only guaranteed loaded when `ADDON_LOADED` names the addon; both files
  initialize through it. The panel reads and writes `DressForTheOccasionDB`
  directly (no proxy settings), so a control's change applies immediately.
- Frames that draw a backdrop must carry the `BackdropTemplate` mixin --
  plain frames have no `SetBackdrop` on this client family. Only templates
  in use: `UIPanelScrollFrameTemplate`, `UIPanelButtonTemplate`,
  `UIPanelCloseButton`, and the `BackdropTemplate` mixin, all ancient core
  FrameXML.
- Escape closes our frames via `UISpecialFrames` (names, not references).

## How it works

- **Data model** (`DressForTheOccasionDB`, per character):
  `configVersion`, `items = { [itemID] = { name, link, icon, zones =
  { [mapID] = true }, lastSeen } }`, `zoneCache = { [mapID] = name }`.
  `zones` keys may also be special-case pseudo-ids (90001+, the
  `SPECIAL_ZONE_CASES` registry exposed on the shared namespace:
  `<Any Outdoor Area>`, `<Any City>`, `<In Instance>`, `<Swimming>`,
  `<Anywhere>`, `<Mounted>`) -- conditions rather than places, never cache
  entries.
  Items persist once seen, so gear
  parked in the bank stays configurable; scans refresh `lastSeen` and fill
  missing display data. `configVersion` exists for future migrations; there
  is no seed data in this addon. Panel row expansion is deliberately not
  saved: it is session-local state, every open of the panel starts fully
  collapsed, and old `ui.expanded` keys are retired from saved files on
  init.
- **Gear scan** runs on `PLAYER_ENTERING_WORLD`, `BAG_UPDATE_DELAYED`
  (loot), and `PLAYER_LEVEL_UP` (new gear passes the required-level gate),
  plus a `PLAYER_EQUIPMENT_CHANGED` refresh of the equipped set. It walks
  every bag (backpack, equipped bags, reagent bag, keyring where present)
  and the 19 worn equipment slots. "Usable equippable" means: equipLoc on
  the `equipSlotWhitelist` of true gear slots (literal `INVTYPE_*` tokens;
  bags, quivers, ammo and non-equip are out -- see the client fact above),
  `requiredLevel` at or below the player's level, and -- for armour -- a
  subclass at or below the class's cap (vanilla one-way rule) with shields
  only for warrior/paladin/shaman. Weapon and jewellery class restrictions
  are not exposed by `GetItemInfo`, so those are accepted broadly; a rare
  false positive in the list is preferable to a missed reminder. Every scan
  re-validates the whole recorded list with the same rules and prunes
  failures together with their zone assignments (entries recorded under
  older rules self-clean; items with uncached data stay). Items whose
  client data is not cached yet are parked in `pendingItemData` and
  re-checked on `ITEM_DATA_LOAD_RESULT` or the next scan.
- **Zone detection** resolves `C_Map.GetBestMapForUnit("player")` on
  `ZONE_CHANGED`, `ZONE_CHANGED_INDOORS`, `ZONE_CHANGED_NEW_AREA`, and
  `PLAYER_ENTERING_WORLD`, with 0.5 s, 1.5 s, and 4 s re-checks
  (generation-guarded) because best-map resolution settles slightly after
  a loading screen -- instance screens can outlast the first two, and no
  `ZONE_CHANGED` fires inside. Reminders match by resolved map ID first,
  then by zone name against `zoneCache`, so a configured zone still matches
  when the client reports a phased variant, has no best map yet, or you are
  inside an instance (no uiMap exists for it). Outside an instance the
  zone-name fallback only reaches real uiMap entries
  (`mapID < SYNTHETIC_ZONE_ID_BASE`): the outdoor territory around an
  instance entrance reports the instance's name through `GetRealZoneText`,
  and letting that reach seeded/learned entries fired dungeon reminders
  while still outdoors in the containing zone (fixed 2026-12-20). Subzone
  assignments (learned from `GetSubZoneText`, e.g. Booty Bay) match
  outdoors through the subzone text alone -- `GetRealZoneText` ignores
  subzones -- and never when the subzone name is also the current
  zone-level name, which keeps an instance-door area from firing the
  instance's reminder outdoors. Inside an instance every cache entry may
  match -- `GetRealZoneText` is the instance's own name there and the best
  map is missing or too coarse. Special-case assignments are the fallback
  layer on top: they never match through the paths above and fire only
  where no item has a specific assignment matching the current location
  (configuration-based, regardless of equipped state -- one assigned zone
  covers the place and silences every fallback there; a fallback never
  covers anything). `<Any Outdoor Area>` is the not-in-instance test
  (there is no indoor/outdoor API beyond that on this client), `<Any
  City>` is a case-insensitive zone-text list (Stormwind City, Ironforge,
  Darnassus, Orgrimmar, Undercity, Thunder Bluff), `<In Instance>` is any
  instance, `<Swimming>` is `IsSwimming()`, `<Mounted>` is `IsMounted()`,
  `<Anywhere>` always applies.
  Swimming and mounting change with no event, so evaluations also run on a 1 s
  `C_Timer.NewTicker` started on `PLAYER_ENTERING_WORLD`; identical
  evaluations already return early in the banner signature check.
  `/dfto debug` prints the `IsInInstance()`
  state the matcher reads, alongside the zone and subzone texts and the
  subzone's cache state, plus the special cases' live state (which
  fallbacks apply here, or that the zone is covered or none assigned).
- **Zone enumeration** runs once per session (3 s after the first
  `PLAYER_ENTERING_WORLD`; retried at 15 s if nothing was collected) and
  merges into `zoneCache` from five sources. World zones come from walking
  the map tree from roots 947 (Azeroth world map) and 946 (cosmic,
  defensive), recording every `Enum.UIMapType.Zone` and
  `Enum.UIMapType.Micro` (subzone, e.g. Booty Bay) name and pulling in
  `C_Map.GetMapGroupMembersInfo` siblings (dungeon wings are sometimes not
  direct children). A direct sweep of `C_Map.GetMapInfo` over uiMapIDs
  1-5000 records any `Enum.UIMapType.Dungeon`/`UIMapType.Raid` maps, should
  the client ever expose them, plus every Micro map the walk missed.
  Instances have no uiMaps at all on this
  client, so the classic dungeon and raid names are seeded from the
  `SEED_ZONE_NAMES` list under synthetic ids from 100001; seed slots are
  written unconditionally so a corrected seed name heals the cache in
  place. Finally, names unknown to the cache are learned at runtime under
  learned ids from 110001: instance names from `GetRealZoneText`
  (`IsInInstance`-gated) and outdoor subzone names from `GetSubZoneText`
  (outdoors-gated; subzones have no uiMap of their own on this client).
  The cache merges over previous sessions and never clears;
  seed keys derive from list position, so the seed list is append-only.
  The picker dedupes by name keeping the lowest map ID, matching the world
  map's rule for phased duplicates.
- **Reminder banner** shows when the current zone has a configured item the
  character is not wearing: top centre, `FULLSCREEN_DIALOG` strata, one
  line per missing item (hyperlink for colour when cached), auto-hides
  after 15 s, X button, hidden on loading-screen zone changes. Every
  evaluation re-reads the worn set together with the zone (`RefreshEquippedSet`
  inside `EvaluateZoneState`) -- the set is never carried across evaluations
  as a snapshot, so an equip transaction that settled after
  `PLAYER_EQUIPMENT_CHANGED` fired cannot leave the banner up for an item
  already being worn; the equipment-change handler also schedules one
  0.25 s follow-up evaluation for that settle window. The X button and the
  15 s auto-hide are dismissals: they record the reminder content they
  dismissed, and `ShowBanner` stays hidden while the same content would be
  shown again -- otherwise the 1 s evaluation ticker would resurrect the
  dismissed banner within a second of either hide. A dismissal ends when
  the missing content changes, when nothing is missing any more (even while
  hidden, so an unequip after the resolution re-nags), or on a
  loading-screen zone change (a new zone is a fresh occasion even for
  identical content). The body
  takes clicks and is wired to the first not-yet-attempted missing item in
  the alphabetical sequence -- that line reads "Click to equip:" in gold,
  the rest stay plain -- and a click equips the wired item from the bags
  via `C_Container.UseContainerItem`, gated on `InCombatLockdown()` (the
  click itself is the hardware event that lets the bag use through). The
  following `PLAYER_EQUIPMENT_CHANGED` evaluation re-wires the banner to
  the next item; items already attempted this banner cycle are skipped, so
  once everything firing has been attempted and some are still missing
  (two trinkets for one zone: the next equip can only displace the previous
  one) the banner goes inert until it hides or freshly reappears. The wired
  id rides in the rebuild signature, and a fresh appearance (after auto-hide
  or a hide) resets the cycle. Failed clicks are silent: no wiring, combat,
  or an item that is not in the player's bags (bank-only) all just do
  nothing, and a not-in-bags attempt advances the wiring past the item.
  Identical-content evaluations
  return early *before* bumping the hide-timer generation -- reordering
  that would cancel the pending auto-hide without scheduling a new one.
  `/dfto test` never wires (its sample entry has no itemID); the sample
  banner is exempt from the ticker's hide path and sets no dismissal
  marker, while a real reminder shown by `/dfto test` behaves exactly like
  the real one. A per-item display budget caps repetition within one
  occasion: an item is listed in at most `BANNER_MAX_ITEM_DISPLAYS` (2)
  banners between loading-screen zone changes, which refill every budget
  together with the fresh occasion. Counting is per item and per
  continuous showing -- a wiring advance or an item joining an
  already-shown banner never spends the same display twice, and the items
  a shown banner was counted for stay on it instead of vanishing
  mid-display. A capped item is filtered out of the reminder: it stays
  missing (the say and the assignment logic still see it, and
  `/dfto debug` reports capped items on their own line), only the banner
  goes quiet about it; with every missing item capped the banner does not
  show. A dismissal still records the whole situation (the names joined
  before the filter), so a capped item dropping out of the display cannot
  turn a dismissal into a fresh appearance for the rest. The
  `/dfto test` sample never spends budget.
- **The secret say**: on `PLAYER_REGEN_DISABLED`, when the current zone has
  a configured item that is not equipped, one roll per combat entry (flag
  reset on `PLAYER_REGEN_ENABLED`) at `FORGOTTEN_OUTFIT_SAY_CHANCE` (top of
  `DressForTheOccasion.lua`; 0 disables) says "I'm so silly! I forgot to
  dress for the occasion! `<Zone>`? Without my `<item>` equipped?". The
  send is only attempted inside party/raid instances -- outside them the
  client blocks addon chat without a hardware event -- so zoning out in
  combat (which re-arms the roll and refires the event outside) silently
  skips, and outdoor configured zones only ever get the banner. It is
  deliberately not exposed in the panel.
- **The only equip path is the banner click.** Equipping runs through
  `C_Container.UseContainerItem` from the banner's own `OnMouseUp` -- a
  hardware event, which is what lets the bag use through -- and is gated on
  `InCombatLockdown()`, so no equip is ever attempted inside combat lockdown
  (where equipment changes are protected and an addon call would fail with
  `ADDON_ACTION_FORBIDDEN` and taint). Nothing else equips, moves, or sells.
- **Panel**: item filter box (name or ID), manual Rescan button, and a
  scroll list of items sorted alphabetically.
  Item names render in the item's rarity colour (`C_Item.GetItemQualityColor`
  on the quality `C_Item.GetItemInfo` reports, falling back to the quality
  named in the stored link's leading `|cnIQ<n>:` escape while the client's
  item data is still uncached; white until either source is known).
  Each item row expands (chevron; session-local state -- every open of
  the panel starts with all rows collapsed) to its
  assigned zones alphabetically with an X remove button each, plus an
  "Add zone..." button that opens the zone picker: a separate frame with a
  filter box and the full alphabetical zone list, select a row then press
  Add zone. The special-case options pin above the alphabetical list and
  filter like any row. Assigned zones are dimmed and unselectable there.
  The picker is
  a separate frame because a scroll frame nested inside the panel's scroll
  frame would fight over the mouse wheel. Both windows take their opacity
  from `CONFIG_UI_ALPHA` and their opaque interior shade from
  `CONFIG_UI_BACKDROP_COLOR` at the top of `DressForTheOccasion_Options.lua`
  (1 is fully opaque). Every text field in the config UI (the two filter
  boxes and the two import/export areas) draws a gold focus ring
  (`CONFIG_UI_FOCUS_RING_COLOR`, same place) while it holds input focus --
  the engine caret hides while text is selected and is easy to miss in the
  dark fields -- and clicking anywhere in a recessed multi-line field
  focuses its box, not just the edit box inside it, which is shorter than
  the field while its text is short.
- **Import and export**: an Import / Export button beside Rescan opens a
  third window (same construction as the others) with the export string
  focused and pre-selected -- Ctrl+C copies it, since addons cannot write
  the clipboard. The payload (`DFTO1:` + unpadded arithmetic base64 of a
  checksummed record set; format documented atop the import/export section
  of `DressForTheOccasion.lua`) carries only items that have assignments,
  as itemID to zone-id lists, plus the name of every referenced zone
  (learned instance ids are per character, so names are the portable
  truth) -- with nothing assigned the export is nil and the box shows its
  ghost hint. Item display data is refilled from the client on import.
  Import resolves
  zones name-first against the local cache (creating a learned entry for
  unknown names, trusting a bare id only when the cache knows it), admits
  every item through the same `IsUsableEquippableData` rules as the scan,
  and parks items whose data is not cached yet in `pendingImports`
  (completed by `ITEM_DATA_LOAD_RESULT` or the next scan's drain). Items
  with no resolvable zones are skipped and counted, never seeded into the
  list. Merge
  unions onto the current config; replace wipes the item list first (the
  backup-restore path) and collapses every panel row, and either way a
  successful import is followed by
  a gear scan -- the Rescan path -- so the list shows the restored
  assignments among the character's own gear. Results report on the
  window's status line; chat
  stays silent. A new import discards still-pending items from an earlier
  one.

## Code constraints

- WoW addon Lua is sandboxed: no `require`, no standard Lua/OS libraries.
  Use only the WoW API.
- Keep source files ASCII-only, UTF-8 without BOM, LF line endings.
- One slash command by design: `/dfto` with the subcommands `help`, `debug`
  (a live snapshot of the zone and evaluation state), and `test`. Keep the
  registration discipline:
  never assign the `SlashCmdList` global itself, reach it through a local
  and write only `slashCmdList.DRESSFORTHEOCCASION` (a field write taints
  only our own entry, which is what Blizzard's own
  `RegisterNewSlashCommand` does; writing the variable taints the chat
  module's whole `secureexecuterange()` import into `hash_SlashCmdList`,
  making every slash command dispatch tainted and protected ones such as
  `/tm` fail with ADDON_ACTION_FORBIDDEN naming this addon).
- The only global namespace is `DressForTheOccasion` (shared event
  registration, `TogglePanel`, `ScanGear`, `EvaluateReminders`, the
  `SYNTHETIC_ZONE_ID_BASE` constant the options UI uses to spot seeded
  ids, and the `SPECIAL_ZONE_ID_BASE` / `SPECIAL_ZONE_CASES` registry the
  picker and display names share); the only SavedVariables table is
  `DressForTheOccasionDB`.
- Never assign a Blizzard global variable or table, only its fields.
- A bare `CreateFrame("EditBox")` (no template) has no font on this client
  family: typed text renders as nothing. Call
  `SetFontObject("ChatFontNormal")` right after creation.
- Lua coding style: lowercase locals with clear names, single event frame
  with a per-event handler dispatch table, comments explaining why.
- Chat output stays minimal: the `/dfto help` list, the `/dfto debug` state
  dump, and the secret say. Scans, panel operations, and banner logic are
  silent.
- Forward-declare locals (`local RelayoutList`, `local OpenZonePicker`)
  whenever a handler defined earlier needs a function defined later; a
  plain `local function` defined after the reference resolves to a nil
  global.

## Verifying changes

- There is no way to run this outside the game client. Functional checks
  require loading it in WoW (restart, or `/reload` after editing Lua/TOC).
- Watch for the standard Lua error frame; the client rejects some mistakes
  silently at load.
- `/run print((select(4, GetBuildInfo())))` prints the client's interface
  build, which must match the `## Interface` value in `DressForTheOccasion.toc`.
- Zone cache spot check: `/run for id, n in
  pairs(DressForTheOccasionDB.zoneCache) do if n:find("Strath") or
  n:find("Schol") then print(id, n) end end` should list Stratholme and
  Scholomance. (Do NOT probe `C_Map.GetMapInfo(2017)`/`(2057)`: those are
  Wowhead area IDs, not uiMapIDs -- `GetMapInfo(2017)` is nil on this
  client.)
- Subzone check: visit Booty Bay (or any named subzone) outdoors --
  `/dfto debug` shows `GetSubZoneText: Booty Bay` and, right below it, the
  learned cache id; the zone picker then offers the name (filter "boo").
  Assign an item to it, unequip the item, re-enter the subzone -- the
  banner fires; ride out into the containing zone -- it clears. Regression:
  standing outdoors at the Scholomance entrance must not fire a Scholomance
  reminder even if the subzone text there echoes the instance's name.
- Special-case check: assign `<Any Outdoor Area>` to an item through the
  picker's pinned top row. In an outdoor zone with no assignment from any
  item the banner fires; enter a zone another item is assigned to -- it
  goes quiet there and returns in the next uncovered zone
  (`/dfto debug` shows `suppressed - a specific assignment covers this
  zone` in the covered one). Inside an instance it never fires, and
  `<In Instance>` is its mirror. `<Any City>` needs a visit to each
  capital (`/dfto debug` shows whether the city list matched; correct
  `CITY_ZONE_NAMES` if a client spelling differs). `<Swimming>` toggles
  within about a second of entering or leaving water (the evaluation
  ticker; `C_Timer.NewTicker` must exist); `<Mounted>` toggles the same
  way on mounting up and dismounting. Export, delete the
  SavedVariables file, reload, replace import -- the special assignments
  come back; importing on a client whose registry lacks a special name
  must not create a learned cache entry for it.
- Test checklist: `/dfto` opens the panel (also toggles it closed);
  `/dfto help` prints the command list; `/dfto debug` dumps the live zone and
  evaluation state;
  `/dfto test` shows the banner (with a real configured reminder when one
  applies, else the Argent Dawn Commission sample). Loot or equip some
  gear -- it appears in the list; the Rescan button does the same without
  looting. Expand an item, open the zone picker, filter for "Stratholme",
  select and Add zone -- the assignment appears with an X button and the
  item's count badge updates. Enter Stratholme unequipped -- the banner
  appears within about 1.5 s and auto-hides after 15 s; equip the item --
  the banner disappears immediately. Dismissal stickiness: with the banner
  up and the item still unequipped, click the X -- the banner stays hidden
  across at least half a minute of the evaluation ticker (it used to
  resurrect within a second); the 15 s auto-hide behaves the same, staying
  hidden past the next ticker ticks. The dismissal ends when the situation
  resolves: equip the item (nothing is missing), then unequip it -- the
  banner shows again; and a new missing item in the same zone ends a
  dismissal too. Display budget: the resolve-and-regress cycle above
  spends the item's `BANNER_MAX_ITEM_DISPLAYS` (2) budget -- a third
  resolve-and-regress within the same occasion stays silent, and
  `/dfto debug` lists the item under "capped this occasion"; riding
  through a loading screen to another zone and back refills the budget
  and the banner nags again. Two missing items with one capped: the
  banner lists only the item still under budget, and a capped item stays
  on a banner already showing it until the banner hides rather than
  vanishing the moment it hits the cap. `/dfto test` with no real
  reminder pending: the sample
  banner survives the ticker and auto-hides at 15 s (it used to be killed
  about a second after appearing), and dismissing it does not silence a
  later real reminder with the same content. Banner click: with the banner
  up and the item in your bags, click the banner body -- the item equips
  and the gold "Click to equip:" line advances to the next missing item
  (or the banner hides when the last one lands), with no
  `ADDON_ACTION_FORBIDDEN`. Click during combat -- nothing happens and no
  error. An item parked in the bank: the click advances the wiring past it
  instead of equipping. Two trinkets assigned to one zone with both
  trinket slots full: after both have been clicked the banner goes inert
  (plain lines again) rather than swapping one for the other forever; a
  fresh appearance after auto-hide starts the cycle over. `/dfto test`'s
  banner never wires, so clicking it does nothing, and the close button
  still dismisses without equipping. `/dfto test` still works with
  everything equipped. Assignments and the zone cache survive
  `/reload`; deleting
  `WTF\Account\<account>\SavedVariables\DressForTheOccasion.lua` reseeds.
  Expansion is transient: expand an item, close and reopen the panel (or
  `/reload`) -- every open starts with all rows collapsed; a Replace
  import also collapses everything, while a Merge import leaves the
  current expansion alone.
  Secret say: temporarily set
  `FORGOTTEN_OUTFIT_SAY_CHANCE` to `1.0`, `/reload`, enter a configured
  zone unequipped, enter combat -- the say fires once; leave and re-enter
  combat -- it fires again; restore `0.10` afterwards. Transition
  regression: with the say armed, zone out of the configured instance
  still in combat -- no `ADDON_ACTION_BLOCKED` (outside the instance the
  say silently skips; at `1.0` this deterministically exercises the path
  that used to send). No errors, and no
  `ADDON_ACTION_FORBIDDEN` blaming the addon (in particular while clicking
  action bars in combat). Import/export: the Import / Export button opens
  the window with the export string focused and pre-selected and its field
  ringed gold -- Ctrl+C copies it; clicking the import field (anywhere in
  its recessed area) moves the ring there, and pasting the same string
  back and pressing Merge import
  reports every item as imported without changing anything (union of
  identical zones). Full restore: delete
  `WTF\Account\<account>\SavedVariables\DressForTheOccasion.lua`,
  `/reload`, paste the copied string, Replace import -- items and zone
  assignments come back exactly. A garbage or truncated
  paste reports an inline error and changes nothing; importing another
  class's export skips its unusable items and says how many; the panel
  reflects an import immediately.

## Tooling

`install.ps1` / `pack.ps1` / `cleanup.ps1` handle distribution (see README
[Install](README.md#install)). There is no scraper or generator in this
repo: unlike ClamShucker, nothing here is generated, so there are no
generated blocks to preserve.
