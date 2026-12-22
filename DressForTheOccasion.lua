-- DressForTheOccasion: reminds you to equip location-specific gear when you
-- enter a zone that wants it, on WoW Forever.
--
-- The addon scans bags and worn equipment for usable, equippable gear, lets
-- you attach zones to items through the /dfto panel ("wear the Argent Dawn
-- Commission in Stratholme"), and raises a large reminder banner at the top
-- of the screen when you enter or spawn into a configured zone without that
-- item equipped.
--
-- The only equip path is the reminder banner: clicking it equips the wired
-- item from the bags through the ordinary bag-use API, outside combat only --
-- equip flows are protected inside combat lockdown and would taint the
-- combat sequence, so the click never runs there. Configuration lives in
-- DressForTheOccasionDB (SavedVariablesPerCharacter, because gear is per
-- character) and is edited through the panel in
-- DressForTheOccasion_Options.lua.

-- === Configuration ==========================================================
-- FORGOTTEN_OUTFIT_SAY_CHANCE: the chance (0 to 1) that entering combat in a
-- zone with a reminder item you are not wearing produces the silly say line
-- ("I'm so silly! I forgot to dress for the occasion! ..."). 0 disables the
-- feature entirely. Spoilsport.
local FORGOTTEN_OUTFIT_SAY_CHANCE = 0.10
-- ============================================================================

local addonChatTag = "|cff00ffffDressForTheOccasion|r"

-- The addon's shared namespace: the options file registers onto the event
-- frame and installs TogglePanel through it. This is the addon's only global.
DressForTheOccasion = DressForTheOccasion or {}

-- The user's configuration, assigned by InitializeConfig on ADDON_LOADED
-- (SavedVariables are only guaranteed loaded then). Shape:
--   DressForTheOccasionDB = {
--       configVersion = 1,       -- bump when a config migration is needed
--       items = {
--           [itemID] = {
--               name     = string, -- client-reported item name
--               link     = string, -- hyperlink, for banner colouring
--               icon     = number, -- texture file ID
--               zones    = { [mapID] = true },
--               lastSeen = number, -- unix time of the latest sighting
--           },
--       },
--       zoneCache = { [mapID] = "Zone Name" }, -- picker list + name fallback
--   }
local configDB = nil

local function InitializeConfig()
    if DressForTheOccasionDB == nil then
        DressForTheOccasionDB = {}
    end
    local config = DressForTheOccasionDB
    if config.configVersion == nil then
        config.configVersion = 1
    end
    -- Older dev configs carried the master/banner switches; both are gone
    -- (the addon is always on), so retire the keys instead of leaving dead
    -- fields in the saved file.
    config.enabled = nil
    config.bannerEnabled = nil
    if config.items == nil then
        config.items = {}
    end
    if config.zoneCache == nil then
        config.zoneCache = {}
    end
    -- Panel expansion state used to live here as config.ui.expanded; it is
    -- session-local now (the panel opens collapsed), so retire the whole
    -- dead ui table like the switches above instead of leaving it in the
    -- saved file.
    config.ui = nil
    configDB = config
end

-- ---------------------------------------------------------------------------
-- Gear scanning
-- ---------------------------------------------------------------------------

-- The equipLoc tokens that count as worn gear, matched literally. The
-- INVTYPE_* globals are localized display strings ("Bag", "Trinket"), not
-- these tokens, so a table keyed with them never matches -- that bug once
-- admitted every item with a non-empty equipLoc, tools and quest items
-- included. Bags, quivers, ammo and non-equip slots are deliberately
-- absent: they are not worn gear.
local equipSlotWhitelist = {
    ["INVTYPE_HEAD"] = true,
    ["INVTYPE_NECK"] = true,
    ["INVTYPE_SHOULDER"] = true,
    ["INVTYPE_BODY"] = true,
    ["INVTYPE_CHEST"] = true,
    ["INVTYPE_ROBE"] = true,
    ["INVTYPE_WAIST"] = true,
    ["INVTYPE_LEGS"] = true,
    ["INVTYPE_FEET"] = true,
    ["INVTYPE_WRIST"] = true,
    ["INVTYPE_HANDS"] = true,
    ["INVTYPE_FINGER"] = true,
    ["INVTYPE_TRINKET"] = true,
    ["INVTYPE_WEAPON"] = true,
    ["INVTYPE_2HWEAPON"] = true,
    ["INVTYPE_WEAPONMAINHAND"] = true,
    ["INVTYPE_WEAPONOFFHAND"] = true,
    ["INVTYPE_HOLDABLE"] = true,
    ["INVTYPE_SHIELD"] = true,
    ["INVTYPE_RANGED"] = true,
    ["INVTYPE_RANGEDONLY"] = true,
    ["INVTYPE_THROWN"] = true,
    ["INVTYPE_RELIC"] = true,
    ["INVTYPE_TABARD"] = true,
}

-- Numeric item class/subclass values as returned by C_Item.GetItemInfo
-- (stable API numbers; the LE_ constants are not guaranteed on this client).
local ITEM_CLASS_ARMOR = 4
local ARMOR_SUBCLASS_CLOTH = 1
local ARMOR_SUBCLASS_LEATHER = 2
local ARMOR_SUBCLASS_MAIL = 3
local ARMOR_SUBCLASS_PLATE = 4
local ARMOR_SUBCLASS_SHIELD = 6

-- Vanilla armour rules are one-way: a class wears its own armour type and
-- every lighter one, so the class cap is all that matters. Classes outside
-- this table fall through to permissive, which keeps the list complete if
-- Forever ever adds a class.
local armorCapByClass = {
    WARRIOR = ARMOR_SUBCLASS_PLATE,
    PALADIN = ARMOR_SUBCLASS_PLATE,
    DEATHKNIGHT = ARMOR_SUBCLASS_PLATE,
    SHAMAN = ARMOR_SUBCLASS_MAIL,
    HUNTER = ARMOR_SUBCLASS_MAIL,
    DRUID = ARMOR_SUBCLASS_LEATHER,
    ROGUE = ARMOR_SUBCLASS_LEATHER,
    MONK = ARMOR_SUBCLASS_LEATHER,
    PRIEST = ARMOR_SUBCLASS_CLOTH,
    MAGE = ARMOR_SUBCLASS_CLOTH,
    WARLOCK = ARMOR_SUBCLASS_CLOTH,
    EVOKER = ARMOR_SUBCLASS_CLOTH,
}

local shieldClasses = {
    WARRIOR = true,
    PALADIN = true,
    SHAMAN = true,
}

local playerClassToken = nil

local function GetPlayerClassToken()
    if playerClassToken == nil then
        -- select(2, UnitClass) is the locale-independent class token.
        playerClassToken = select(2, UnitClass("player"))
    end
    return playerClassToken
end

-- The slot/level/class rules for the gear list, as a pure test of the
-- C_Item.GetItemInfo fields. Shared by recording and by the prune pass, so
-- the whole recorded list always satisfies the same rules.
local function IsUsableEquippableData(equipSlot, requiredLevel, classID, subclassID)
    if equipSlot == nil or equipSlot == "" or not equipSlotWhitelist[equipSlot] then
        return false
    end
    if requiredLevel ~= nil and requiredLevel > (UnitLevel("player") or 0) then
        return false
    end
    if classID == ITEM_CLASS_ARMOR and subclassID ~= nil then
        if subclassID == ARMOR_SUBCLASS_SHIELD then
            return shieldClasses[GetPlayerClassToken()] == true
        elseif subclassID >= ARMOR_SUBCLASS_CLOTH
            and subclassID <= ARMOR_SUBCLASS_PLATE
            and armorCapByClass[GetPlayerClassToken()] ~= nil then
            return subclassID <= armorCapByClass[GetPlayerClassToken()]
        end
        -- Cosmetic/generic armour (cloaks, shirts, tabards, off-frames) has
        -- no class rule and stays usable.
    end
    return true
end

-- Bag indexes, built once. Every container that could hold gear (backpack,
-- equipped bags, reagent bag, and the keyring when this client defines its
-- Enum.BagIndex member), each validated with GetContainerNumSlots so a
-- missing or empty container is skipped instead of erroring.
-- Feature-detected instead of assumed: bag layouts must never be assumed.
local scanBagIndexes = nil

local function BuildBagIndexList()
    local scan = {}
    for bag = BACKPACK_CONTAINER, NUM_BAG_SLOTS do
        table.insert(scan, bag)
    end
    local bagIndex = Enum ~= nil and Enum.BagIndex or nil
    if bagIndex ~= nil then
        if bagIndex.ReagentBag ~= nil and C_Container.GetContainerNumSlots(bagIndex.ReagentBag) > 0 then
            table.insert(scan, bagIndex.ReagentBag)
        end
        if bagIndex.Keyring ~= nil and C_Container.GetContainerNumSlots(bagIndex.Keyring) > 0 then
            table.insert(scan, bagIndex.Keyring)
        end
    end
    scanBagIndexes = scan
end

local function GetScanBagIndexes()
    if scanBagIndexes == nil then
        BuildBagIndexList()
    end
    return scanBagIndexes
end

-- Items whose client data was not cached at scan time. They are re-checked
-- when ITEM_DATA_LOAD_RESULT fires for them, or on the next scan.
local pendingItemData = {}

-- Imported items waiting on client item data; the definition lives in the
-- import/export section below. Forward-declared because ScanGear drains the
-- queue on every scan.
local CompletePendingImports

-- [itemID] = true for every item currently worn. Refreshed by scans and
-- equipment changes; the banner and the say both read it.
local equippedItemIDs = {}

-- Record one seen item if it is usable, equippable gear. Returns nothing;
-- items whose data is not cached yet are parked in pendingItemData instead.
-- Weapon and jewellery class restrictions are not exposed by GetItemInfo,
-- so those are accepted broadly: a rare false positive in the gear list is
-- preferable to missing a reminder.
local function RecordGearItem(itemID)
    if itemID == nil or itemID <= 0 or configDB == nil then
        return
    end

    local name, link, _, _, requiredLevel, _, _, _, equipSlot, texture,
        _, classID, subclassID = C_Item.GetItemInfo(itemID)
    if name == nil then
        -- Client has not loaded this item's data yet: ask for it and retry
        -- when the load resolves or at the next scan.
        if not pendingItemData[itemID]
            and C_Item.RequestLoadItemDataByID ~= nil then
            pendingItemData[itemID] = true
            C_Item.RequestLoadItemDataByID(itemID)
        end
        return
    end
    pendingItemData[itemID] = nil

    if not IsUsableEquippableData(equipSlot, requiredLevel, classID, subclassID) then
        return
    end

    local entry = configDB.items[itemID]
    if entry == nil then
        entry = { name = name, zones = {}, lastSeen = time() }
        configDB.items[itemID] = entry
    else
        entry.lastSeen = time()
    end
    -- Fill display data once; later sightings keep what is already stored.
    if entry.link == nil then
        entry.link = link
    end
    if entry.icon == nil and texture ~= nil and texture > 0 then
        entry.icon = texture
    end
end

-- Rebuild the equipped-item set from the 19 worn equipment slots.
local function RefreshEquippedSet()
    for itemID in pairs(equippedItemIDs) do
        equippedItemIDs[itemID] = nil
    end
    for slot = (INVSLOT_FIRST_EQUIPPED or 1), (INVSLOT_LAST_EQUIPPED or 19) do
        local itemID = GetInventoryItemID("player", slot)
        if itemID ~= nil and itemID > 0 then
            equippedItemIDs[itemID] = true
        end
    end
end

-- Recorded entries persist across sessions and across rule changes, so the
-- list can hold items the current rules would never admit -- everything
-- recorded while the slot blacklist was silently inert, for a start. Every
-- scan re-validates the whole recorded list with the same rules and drops
-- failures together with their zone assignments. Entries whose data is not
-- cached stay: pruning on unknown data could delete real gear parked in
-- the bank.
local function PruneUnusableGear()
    if configDB == nil or configDB.items == nil then
        return
    end
    for itemID in pairs(configDB.items) do
        local name, _, _, _, requiredLevel, _, _, _, equipSlot, _, _,
            classID, subclassID = C_Item.GetItemInfo(itemID)
        if name ~= nil then
            if not IsUsableEquippableData(equipSlot, requiredLevel, classID,
                subclassID) then
                configDB.items[itemID] = nil
            end
        end
    end
end

-- One full sweep: every worn equipment slot (always gear) and every bag
-- slot, then a prune of recorded entries the current rules no longer admit.
-- Scans stay silent; they only maintain the configuration's item list.
local function ScanGear()
    if configDB == nil then
        return
    end
    for slot = (INVSLOT_FIRST_EQUIPPED or 1), (INVSLOT_LAST_EQUIPPED or 19) do
        local itemID = GetInventoryItemID("player", slot)
        if itemID ~= nil and itemID > 0 then
            RecordGearItem(itemID)
        end
    end
    for _, container in ipairs(GetScanBagIndexes()) do
        local numSlots = C_Container.GetContainerNumSlots(container)
        for slot = 1, numSlots do
            local itemInfo = C_Container.GetContainerItemInfo(container, slot)
            if itemInfo ~= nil and itemInfo.itemID ~= nil then
                RecordGearItem(itemInfo.itemID)
            end
        end
    end
    PruneUnusableGear()
    CompletePendingImports()
    RefreshEquippedSet()
end

-- ---------------------------------------------------------------------------
-- Zone state
-- ---------------------------------------------------------------------------

-- The player's current zone, refreshed by UpdateCurrentZone. mapID comes
-- from the client's best map for the player; the names keep working when the
-- best map is missing or too coarse (a continent while inside a dungeon).
local currentZoneMapID = nil
local currentZoneName = nil
local rawZoneName = nil

-- Synthetic cache ids live far above any real uiMapID: the seed list below
-- (SEED_ZONE_NAMES) owns the range from SYNTHETIC_ZONE_ID_BASE + 1, and
-- runtime-learned names are recorded above the seeded range. Exposed so the
-- options UI can tell seeded synthetic ids from real ones (it hides the
-- meaningless synthetic id from zone tooltips).
local SYNTHETIC_ZONE_ID_BASE = 100000
DressForTheOccasion.SYNTHETIC_ZONE_ID_BASE = SYNTHETIC_ZONE_ID_BASE

-- Names the seed list lacks or got wrong are learned from the client
-- itself, under a synthetic id in the learned range (110001+; the seed
-- list owns 100001-100999 by contract), so one visit teaches the picker
-- the client's real name for good. Two sources share the range: instance
-- names, learned inside the instance from GetRealZoneText (inside an
-- instance GetBestMapForUnit resolves to nothing and GetRealZoneText is
-- the only name available, and this client's names do not always match
-- vanilla expectations), and outdoor subzone names like Booty Bay, learned
-- from GetSubZoneText by LearnOutdoorSubzoneName -- subzones have no uiMap
-- on this client, and GetRealZoneText ignores them (it reports the
-- zone-level area: standing in Booty Bay reports "Stranglethorn Vale").
-- Dedupe is case-insensitive over the whole cache, so a name that matches
-- anything already known -- seed, real map, or earlier learning -- is
-- never recorded twice; an instance's name can therefore never become a
-- subzone entry or the reverse.
local LEARNED_ZONE_ID_BASE = 110000

-- ---------------------------------------------------------------------------
-- Special-case pseudo-zones
-- ---------------------------------------------------------------------------

-- Special cases are fallback assignments that match by condition rather
-- than by place: <Any Outdoor Area> means "remind me everywhere outdoors
-- that has nothing else configured". They live in an item's zones table
-- like any zone, under ids in a reserved range between the real uiMapIDs
-- and the seeded synthetic range, so they can never collide with either.
--
-- The rule that makes them fallbacks: a special fires only where the
-- current location has no specific assignment from ANY item --
-- configuration-based, regardless of equipped state -- so one configured
-- zone covers the location ("wear the trinket in Elwynn" silences the
-- any-outdoor reminder there until you leave). A special never provides
-- coverage itself: specials are fallbacks by nature. Within that gate
-- each entry's applies() decides whether its condition holds right now.
local SPECIAL_ZONE_ID_BASE = 90000

local SPECIAL_ZONE_ANY_OUTDOOR = SPECIAL_ZONE_ID_BASE + 1
local SPECIAL_ZONE_ANY_CITY = SPECIAL_ZONE_ID_BASE + 2
local SPECIAL_ZONE_IN_INSTANCE = SPECIAL_ZONE_ID_BASE + 3
local SPECIAL_ZONE_SWIMMING = SPECIAL_ZONE_ID_BASE + 4
local SPECIAL_ZONE_ANYWHERE = SPECIAL_ZONE_ID_BASE + 5
local SPECIAL_ZONE_MOUNTED = SPECIAL_ZONE_ID_BASE + 6

-- Major cities, matched case-insensitively against the zone-level name
-- keys. The client's exact zone text matters: verify with /dfto debug
-- inside each capital and correct the list if a name differs.
local CITY_ZONE_NAMES = {
    "stormwind city",
    "ironforge",
    "darnassus",
    "orgrimmar",
    "undercity",
    "thunder bluff",
}

-- applies(ctx) tests the special's condition; ctx carries the instance
-- state and the lowered zone-level name keys the matcher already built.
-- Descriptions feed the zone picker's tooltips.
local SPECIAL_ZONE_CASES = {
    [SPECIAL_ZONE_ANY_OUTDOOR] = {
        name = "<Any Outdoor Area>",
        description = "Fires outdoors (anywhere you can ride) when the"
            .. " current zone has no specific assignment.",
        applies = function(ctx)
            return not ctx.inInstance
        end,
    },
    [SPECIAL_ZONE_ANY_CITY] = {
        name = "<Any City>",
        description = "Fires in the major cities when they have no specific"
            .. " assignment.",
        applies = function(ctx)
            if ctx.nameKeys == nil then
                return false
            end
            for _, cityName in ipairs(CITY_ZONE_NAMES) do
                if ctx.nameKeys[cityName] then
                    return true
                end
            end
            return false
        end,
    },
    [SPECIAL_ZONE_IN_INSTANCE] = {
        name = "<In Instance>",
        description = "Fires inside dungeons, raids and battlegrounds when"
            .. " they have no specific assignment.",
        applies = function(ctx)
            return ctx.inInstance
        end,
    },
    [SPECIAL_ZONE_SWIMMING] = {
        name = "<Swimming>",
        description = "Fires while swimming, in or out of instances, when"
            .. " the current zone has no specific assignment.",
        applies = function(_ctx)
            -- Feature-detected: a state query this basic should exist on
            -- any Mainline-family client, but a missing global must mean
            -- "never fires", not a Lua error.
            if IsSwimming == nil then
                return false
            end
            return IsSwimming() == true
        end,
    },
    [SPECIAL_ZONE_ANYWHERE] = {
        name = "<Anywhere>",
        description = "Fires everywhere that has no specific assignment,"
            .. " indoors and out.",
        applies = function(_ctx)
            return true
        end,
    },
    [SPECIAL_ZONE_MOUNTED] = {
        name = "<Mounted>",
        description = "Fires while mounted, in or out of instances, when"
            .. " the current zone has no specific assignment.",
        applies = function(_ctx)
            -- Feature-detected like IsSwimming above: a missing global
            -- must mean "never fires", not a Lua error.
            if IsMounted == nil then
                return false
            end
            return IsMounted() == true
        end,
    },
}

-- Shared with the options file: the zone picker pins the special cases
-- above the alphabetical list and resolves their display names and
-- tooltip descriptions.
DressForTheOccasion.SPECIAL_ZONE_ID_BASE = SPECIAL_ZONE_ID_BASE
DressForTheOccasion.SPECIAL_ZONE_CASES = SPECIAL_ZONE_CASES

-- Case-insensitive special-case lookup by name, the same rule the cache
-- lookup uses. Import resolves special names before the cache so a
-- special can never become a learned cache entry.
local function FindSpecialCaseByName(name)
    if name == nil then
        return nil
    end
    local lowerName = string.lower(name)
    for zoneID, specialCase in pairs(SPECIAL_ZONE_CASES) do
        if string.lower(specialCase.name) == lowerName then
            return zoneID
        end
    end
    return nil
end

-- Which special cases' conditions hold right now, sorted by id. The
-- reminder fallback gates this behind the coverage check; /dfto debug
-- reports it directly. Both callers pass the instance state and the
-- lowered zone-name keys they already computed.
local function GetApplyingSpecialCases(inInstance, nameKeys)
    local applying = {}
    local context = { inInstance = inInstance, nameKeys = nameKeys }
    for zoneID, specialCase in pairs(SPECIAL_ZONE_CASES) do
        if specialCase.applies(context) then
            table.insert(applying, zoneID)
        end
    end
    table.sort(applying)
    return applying
end

-- Whether any item holds any special-case assignment at all: the first
-- thing /dfto debug reports about the fallback layer.
local function HasAnySpecialAssignment()
    if configDB == nil or configDB.items == nil then
        return false
    end
    for _, entry in pairs(configDB.items) do
        for zoneID in pairs(entry.zones or {}) do
            if SPECIAL_ZONE_CASES[zoneID] ~= nil then
                return true
            end
        end
    end
    return false
end

-- Record a zone name the cache has never seen under a fresh learned-range
-- id. Callers dedupe first (case-insensitive, like the reminder matching).
local function CacheNewZoneName(name)
    local nextID = LEARNED_ZONE_ID_BASE + 1
    while configDB.zoneCache[nextID] ~= nil do
        nextID = nextID + 1
    end
    configDB.zoneCache[nextID] = name
    return nextID
end

-- Case-insensitive cache lookup, lowest matching id wins: the same rule the
-- zone picker's dedupe uses, so a lookup finds what the picker would offer.
local function FindZoneIDByName(name)
    if configDB == nil or configDB.zoneCache == nil then
        return nil
    end
    local lowerName = string.lower(name)
    local bestID = nil
    for mapID, cachedName in pairs(configDB.zoneCache) do
        if string.lower(cachedName) == lowerName then
            if bestID == nil or mapID < bestID then
                bestID = mapID
            end
        end
    end
    return bestID
end

-- Case-insensitive cache membership: the same rule the reminder matching
-- and the zone picker's dedupe use. Callers guard configDB.
local function CacheHasZoneName(lowerName)
    for _, cachedName in pairs(configDB.zoneCache) do
        if string.lower(cachedName) == lowerName then
            return true
        end
    end
    return false
end

local function LearnInstanceZoneName(name)
    if configDB == nil or name == nil or name == "" then
        return
    end
    if IsInInstance() ~= true then
        return
    end
    if not CacheHasZoneName(string.lower(name)) then
        CacheNewZoneName(name)
    end
end

-- Learn an outdoor subzone name (the minimap label: Booty Bay, Goldshire)
-- the cache has never seen. Subzones have no uiMap on this client and
-- GetRealZoneText ignores them, so the subzone text is the only handle on
-- them; recording it here is what puts them in the picker and lets the
-- matcher key on it. Gated to the outdoors so interior subzone labels stay
-- out of the cache, and the case-insensitive dedupe keeps any name already
-- known -- in particular the seeded instance names -- from ever becoming a
-- subzone entry.
local function LearnOutdoorSubzoneName(name)
    if configDB == nil or name == nil or name == "" then
        return
    end
    if IsInInstance() == true then
        return
    end
    -- A zone-level name the cache lacks (an enumeration miss) must not
    -- re-enter the cache as a subzone entry.
    if rawZoneName ~= nil and name == rawZoneName then
        return
    end
    if not CacheHasZoneName(string.lower(name)) then
        CacheNewZoneName(name)
    end
end

local function UpdateCurrentZone()
    rawZoneName = GetRealZoneText() or ""
    -- Learn on every re-read: zone events and the re-check timers all come
    -- through here, so a first visit to a subzone records it before the
    -- matching (and the picker) needs it.
    LearnOutdoorSubzoneName(GetSubZoneText())
    local mapID = nil
    if C_Map ~= nil and C_Map.GetBestMapForUnit ~= nil then
        mapID = C_Map.GetBestMapForUnit("player")
    end
    if mapID ~= nil and C_Map.GetMapInfo ~= nil then
        local info = C_Map.GetMapInfo(mapID)
        if info ~= nil and info.name ~= nil and info.name ~= "" then
            currentZoneMapID = mapID
            currentZoneName = info.name
            return
        end
    end
    currentZoneMapID = nil
    currentZoneName = rawZoneName ~= "" and rawZoneName or nil
    -- No best map is the normal state inside an instance, where the raw
    -- zone text is all the client offers: this is where a previously
    -- unknown instance name gets learned.
    LearnInstanceZoneName(rawZoneName)
end

-- The live subzone match key: the lowered minimap subzone name when it can
-- carry a reminder -- outdoors, non-empty, and not also the current
-- zone-level name (the matcher's gate, see the block comment below). Nil
-- when subzone matching is off.
local function GetLiveSubZoneKey()
    if IsInInstance() == true then
        return nil
    end
    local subZoneText = GetSubZoneText() or ""
    if subZoneText == "" then
        return nil
    end
    local lowerSub = string.lower(subZoneText)
    if (currentZoneName ~= nil and string.lower(currentZoneName) == lowerSub)
        or (rawZoneName ~= nil and string.lower(rawZoneName) == lowerSub) then
        return nil
    end
    return lowerSub
end

-- Items configured for the current zone that the character is not wearing.
-- Matches by resolved map ID first, then by zone name against the cached
-- zone list, so a configured zone still matches while the client has no best
-- map for the player or reports a phased variant with a different map ID.
--
-- Outside an instance the zone-name fallback only reaches real uiMap
-- entries. GetRealZoneText reports the zone-level area, and the outdoor
-- territory around an instance entrance carries the instance's own name at
-- that level: standing in Western Plaguelands at Scholomance reports
-- "Scholomance" while the best map is already Western Plaguelands, and
-- letting that name reach the seeded instance entries fired the dungeon's
-- reminder outdoors. Inside an instance GetRealZoneText is the instance's
-- own name and the best map is missing or too coarse, so it is the only
-- usable name and every cache entry is allowed to match.
--
-- Subzones (the minimap label: Booty Bay) are a separate signal,
-- GetSubZoneText. They have no uiMap on this client and GetRealZoneText
-- ignores them -- in Booty Bay it reports "Stranglethorn Vale" -- so a
-- subzone assignment can only match through the subzone text itself. That
-- path runs outdoors only, and only while the subzone name is not also the
-- current zone-level name: the Scholomance entrance area carries the
-- instance's name at zone level, and if its subzone text ever echoed it,
-- this gate keeps the dungeon's reminder from firing outdoors.
--
-- Special-case assignments (the pseudo-zones in SPECIAL_ZONE_CASES) are
-- the fallback layer on top of all this. They never match through the
-- paths above, and they fire only where no item has a specific assignment
-- matching the current location -- configuration-based, regardless of
-- equipped state. Inside an instance GetRealZoneText names the instance,
-- so specific instance assignments cover it; outdoors the same paths as
-- always decide coverage. Returns the missing records -- { itemID, entry }
-- pairs, the id riding beside the entry because the entry itself is keyed by
-- it in configDB.items -- and whether the location is covered (the second
-- value is what /dfto debug reports).
local function GetMissingReminderItems()
    local missing = {}
    if configDB == nil then
        return missing
    end
    if currentZoneMapID == nil
        and (currentZoneName == nil or currentZoneName == "")
        and (rawZoneName == nil or rawZoneName == "") then
        return missing
    end
    local inInstance = IsInInstance() == true

    local nameKeys = {}
    for _, zoneName in ipairs({ currentZoneName, rawZoneName }) do
        if zoneName ~= nil and zoneName ~= "" then
            nameKeys[string.lower(zoneName)] = true
        end
    end

    -- The subzone path is live outdoors only, and never for a name that is
    -- already the current zone-level name (see the block comment above).
    local subZoneKey = GetLiveSubZoneKey()

    -- Whether ANY item has a specific assignment matching the current
    -- location through the paths above -- configuration-based, regardless
    -- of equipped state. This is the special cases' gate: one configured
    -- zone covers the location for every fallback (see the registry).
    local zoneCovered = false

    for itemID, entry in pairs(configDB.items) do
        local assigned = false
        if currentZoneMapID ~= nil and entry.zones[currentZoneMapID] then
            assigned = true
        else
            for mapID in pairs(entry.zones) do
                local cachedName = configDB.zoneCache[mapID]
                if cachedName ~= nil then
                    local lowerName = string.lower(cachedName)
                    if nameKeys[lowerName] then
                        if inInstance or mapID < SYNTHETIC_ZONE_ID_BASE then
                            assigned = true
                            break
                        end
                    elseif subZoneKey ~= nil and lowerName == subZoneKey then
                        assigned = true
                        break
                    end
                end
            end
        end
        if assigned then
            zoneCovered = true
            if not equippedItemIDs[itemID] then
                table.insert(missing, { itemID = itemID, entry = entry })
            end
        end
    end

    -- Special cases, only where nothing is specifically assigned. Each
    -- item joins at most once even when several of its specials apply
    -- here: the break ends the zone scan at the first hit.
    if not zoneCovered then
        local applying = GetApplyingSpecialCases(inInstance, nameKeys)
        if #applying > 0 then
            local applyingByID = {}
            for _, zoneID in ipairs(applying) do
                applyingByID[zoneID] = true
            end
            for itemID, entry in pairs(configDB.items) do
                if not equippedItemIDs[itemID] then
                    for zoneID in pairs(entry.zones) do
                        if applyingByID[zoneID] then
                            table.insert(missing,
                                { itemID = itemID, entry = entry })
                            break
                        end
                    end
                end
            end
        end
    end

    table.sort(missing, function(left, right)
        local leftName = left.entry.name or ""
        local rightName = right.entry.name or ""
        return leftName < rightName
    end)
    return missing, zoneCovered
end

-- ---------------------------------------------------------------------------
-- Configuration import and export
-- ---------------------------------------------------------------------------

-- The export string is a compact text record set behind a "DFTO1:" tag and
-- base64 (unpadded, arithmetic only -- no bit library assumptions):
--
--   DFTO1:<base64(checksum ";" body)>
--
-- The checksum is the body's byte sum mod 65536 as four hex digits, so a
-- truncated or mangled paste fails loudly instead of importing half a
-- config. The body reads "version;zoneCount;zoneRecords...;itemCount;
-- itemRecords...", where a zone record is "id:byteLength:name" --
-- the name is sliced by length and never scanned, because a zone name may
-- contain any character including the separators -- and an item record is
-- "itemID:zoneID,zoneID,...". Only items with at least one assignment are
-- exported: an unassigned entry is not configuration -- any scan that sees
-- the gear re-records it -- so exporting it would be bulk noise in the
-- string and junk in the importer's list. Zone names ride along because
-- learned
-- instance ids (110001+) are assigned per character in visit order: an
-- id-only share could attach a Stratholme assignment to a different dungeon
-- on another character. Item display data (name, link, icon) is not
-- exported; the client refills it on import, the same way a scan sighting
-- does.

local EXPORT_TAG = "DFTO1:"

local B64_ALPHABET =
    "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/"

local B64_LOOKUP = {}
for index = 1, #B64_ALPHABET do
    B64_LOOKUP[B64_ALPHABET:sub(index, index)] = index - 1
end

-- Bit-accumulator base64: bytes stream out through a 6-bit window and back
-- in through an 8-bit one, so no padding characters are needed and the
-- alphabet indexing stays plain arithmetic.
local function EncodeBase64(text)
    local out = {}
    local acc = 0
    local bits = 0
    for i = 1, #text do
        acc = acc * 256 + string.byte(text, i)
        bits = bits + 8
        while bits >= 6 do
            bits = bits - 6
            local group = math.floor(acc / 2 ^ bits)
            out[#out + 1] = B64_ALPHABET:sub(group + 1, group + 1)
            acc = acc % 2 ^ bits
        end
    end
    if bits > 0 then
        -- Fewer than six bits left: shift them up, zero-filled, into one
        -- last character. Decode drops the same low bits, so this
        -- round-trips.
        local group = acc * 2 ^ (6 - bits)
        out[#out + 1] = B64_ALPHABET:sub(group + 1, group + 1)
    end
    return table.concat(out)
end

local function DecodeBase64(text)
    local out = {}
    local acc = 0
    local bits = 0
    for i = 1, #text do
        local digit = B64_LOOKUP[string.sub(text, i, i)]
        if digit == nil then
            return nil
        end
        acc = acc * 64 + digit
        bits = bits + 6
        if bits >= 8 then
            bits = bits - 8
            out[#out + 1] = string.char(math.floor(acc / 2 ^ bits) % 256)
            acc = acc % 2 ^ bits
        end
    end
    -- A whole unserved six-bit group at the end means a length base64 can
    -- not have (1 mod 4): treat it as corruption, not trailing data.
    if bits >= 6 then
        return nil
    end
    return table.concat(out)
end

-- Byte sum mod 65536: cheap and enough to catch the paste truncation and
-- channel mangling that actually happen to shared strings.
local function ChecksumHex(text)
    local sum = 0
    for i = 1, #text do
        sum = sum + string.byte(text, i)
    end
    return string.format("%04x", sum % 65536)
end

-- Serialize the current configuration, or nil before ADDON_LOADED.
local function BuildExportString()
    if configDB == nil or configDB.items == nil then
        return nil
    end

    -- Names for every referenced zone. An empty string marks "id with no
    -- cached name" so the dedupe below still works; the record exports as
    -- a zero-length name and import falls back to the id. Only items with
    -- at least one assignment export: an unassigned entry is not
    -- configuration -- any scan that sees the gear re-records it -- so
    -- exporting it would be bulk noise in the string and junk in the
    -- importer's list.
    local zoneNameByID = {}
    local itemIDs = {}
    for itemID, entry in pairs(configDB.items) do
        local zones = entry.zones or {}
        if next(zones) ~= nil then
            table.insert(itemIDs, itemID)
            for mapID in pairs(zones) do
                if zoneNameByID[mapID] == nil then
                    -- Special cases resolve by their registry name: the
                    -- cache has no entry for them, so the plain lookup
                    -- would export an empty name and the assignment
                    -- would be dropped on import.
                    local specialCase = SPECIAL_ZONE_CASES[mapID]
                    if specialCase ~= nil then
                        zoneNameByID[mapID] = specialCase.name
                    else
                        zoneNameByID[mapID] = configDB.zoneCache[mapID] or ""
                    end
                end
            end
        end
    end
    if #itemIDs == 0 then
        -- Nothing configured: nil rather than a payload that would restore
        -- to an empty config, so the export box can show its empty state.
        return nil
    end
    table.sort(itemIDs)

    local zoneIDs = {}
    for mapID in pairs(zoneNameByID) do
        table.insert(zoneIDs, mapID)
    end
    table.sort(zoneIDs)

    local body = {
        "1",
        tostring(#zoneIDs),
    }
    for _, mapID in ipairs(zoneIDs) do
        local name = zoneNameByID[mapID]
        table.insert(body, mapID .. ":" .. #name .. ":" .. name)
    end
    table.insert(body, tostring(#itemIDs))
    for _, itemID in ipairs(itemIDs) do
        local zoneTexts = {}
        for mapID in pairs(configDB.items[itemID].zones or {}) do
            table.insert(zoneTexts, mapID)
        end
        table.sort(zoneTexts)
        for index, mapID in ipairs(zoneTexts) do
            zoneTexts[index] = tostring(mapID)
        end
        table.insert(body, itemID .. ":" .. table.concat(zoneTexts, ","))
    end
    local text = table.concat(body, ";")
    return EXPORT_TAG .. EncodeBase64(ChecksumHex(text) .. ";" .. text)
end

-- Parse the checksummed body into { zoneNames, itemZones }, or nil on any
-- malformation. zoneNames is [exportedMapID] =
-- name ("" when the exporter had no cached name); itemZones is [itemID] =
-- { exportedMapID, ... }.
local function ParseExportBody(body)
    local pos = 1

    local function nextToken()
        local stop = string.find(body, ";", pos, true)
        local value
        if stop == nil then
            value = string.sub(body, pos)
            pos = #body + 1
        else
            value = string.sub(body, pos, stop - 1)
            pos = stop + 1
        end
        return value
    end

    local function nextCount()
        local value = tonumber(nextToken())
        if value == nil or math.floor(value) ~= value or value < 0
            or value > #body then
            -- The upper bound keeps a corrupt count from looping: every
            -- record needs at least a couple of bytes, so a count larger
            -- than the body can never be satisfiable.
            return nil
        end
        return value
    end

    local version = tonumber(nextToken())
    local zoneCount = nextCount()
    if version ~= 1 or zoneCount == nil then
        return nil
    end

    local zoneNames = {}
    for _ = 1, zoneCount do
        -- The header is read colon-anchored, never ';'-delimited: the name
        -- that follows may itself contain semicolons, and its length prefix
        -- -- not a separator scan -- is what ends it.
        local colon1 = string.find(body, ":", pos, true)
        if colon1 == nil then
            return nil
        end
        local mapID = tonumber(string.sub(body, pos, colon1 - 1))
        local colon2 = string.find(body, ":", colon1 + 1, true)
        if mapID == nil or math.floor(mapID) ~= mapID or mapID <= 0
            or colon2 == nil then
            return nil
        end
        local nameLength = tonumber(string.sub(body, colon1 + 1, colon2 - 1))
        if nameLength == nil or math.floor(nameLength) ~= nameLength
            or nameLength < 0 then
            return nil
        end
        local name = string.sub(body, colon2 + 1,
            colon2 + nameLength)
        if #name ~= nameLength then
            return nil
        end
        pos = colon2 + nameLength + 1
        if pos <= #body then
            if string.sub(body, pos, pos) ~= ";" then
                return nil
            end
            pos = pos + 1
        end
        zoneNames[mapID] = name
    end

    local itemCount = nextCount()
    if itemCount == nil then
        return nil
    end
    local itemZones = {}
    for _ = 1, itemCount do
        local record = nextToken()
        local itemIDText, zoneText = string.match(record, "^(%d+):(.*)$")
        if itemIDText == nil or tonumber(itemIDText) == 0 then
            return nil
        end
        local zones = {}
        if zoneText ~= "" then
            -- Strict comma split: an empty segment (a double comma, a
            -- trailing one) is corruption, not a zero id.
            local zonePos = 1
            while zonePos <= #zoneText do
                local comma = string.find(zoneText, ",", zonePos, true)
                local part
                if comma == nil then
                    part = string.sub(zoneText, zonePos)
                    zonePos = #zoneText + 1
                else
                    part = string.sub(zoneText, zonePos, comma - 1)
                    zonePos = comma + 1
                end
                local zoneID = tonumber(part)
                if zoneID == nil or math.floor(zoneID) ~= zoneID
                    or zoneID <= 0 then
                    return nil
                end
                table.insert(zones, zoneID)
            end
        end
        itemZones[tonumber(itemIDText)] = zones
    end

    return {
        zoneNames = zoneNames,
        itemZones = itemZones,
    }
end

-- Imported items whose client data was not cached yet: [itemID] =
-- { zoneIDs = { localMapID, ... } }. Completed by ITEM_DATA_LOAD_RESULT or
-- by the next scan's drain, with the same admission rules as recording.
local pendingImports = {}

-- Create or merge one imported item entry. Returns "imported", "rejected"
-- (the item fails the gear rules for this character) or "pending" (the
-- client has not loaded the item's data yet).
local function ApplyImportedItem(itemID, localZoneIDs)
    local name, link, _, _, requiredLevel, _, _, _, equipSlot, texture,
        _, classID, subclassID = C_Item.GetItemInfo(itemID)
    if name == nil then
        return "pending"
    end
    if not IsUsableEquippableData(equipSlot, requiredLevel, classID,
        subclassID) then
        return "rejected"
    end
    local entry = configDB.items[itemID]
    if entry == nil then
        entry = { name = name, zones = {}, lastSeen = time() }
        configDB.items[itemID] = entry
    end
    -- Imported zones join what is already assigned (merge semantics);
    -- replace mode wiped the list beforehand, so a fresh entry is the
    -- exact restore. Display data fills in like a scan sighting would.
    for _, mapID in ipairs(localZoneIDs) do
        entry.zones[mapID] = true
    end
    entry.lastSeen = time()
    if entry.link == nil then
        entry.link = link
    end
    if entry.icon == nil and texture ~= nil and texture > 0 then
        entry.icon = texture
    end
    return "imported"
end

-- Drain pending imports whose item data is cached now (the scan path). A
-- late rejection is silent: the import's status line already reported the
-- item as waiting, and scans stay silent.
CompletePendingImports = function()
    if configDB == nil then
        return
    end
    for itemID in pairs(pendingImports) do
        if ApplyImportedItem(itemID, pendingImports[itemID].zoneIDs)
            ~= "pending" then
            pendingImports[itemID] = nil
        end
    end
end

-- One import's item data resolved (the event path).
local function CompletePendingImport(itemID, success)
    local state = pendingImports[itemID]
    if state == nil then
        return
    end
    if not success then
        pendingImports[itemID] = nil
        return
    end
    if ApplyImportedItem(itemID, state.zoneIDs) ~= "pending" then
        pendingImports[itemID] = nil
    end
end

-- Apply an export string. mode is "merge" (union onto the current config)
-- or "replace" (wipe the item list first, then apply). Returns ok and a
-- status line for the import window; nothing is applied on a failure.
local function ImportFromString(text, mode)
    if configDB == nil then
        return false, "The configuration is not loaded yet."
    end
    if mode ~= "merge" and mode ~= "replace" then
        return false, "Unknown import mode."
    end
    if type(text) ~= "string" or string.gsub(text, "%s", "") == "" then
        return false, "Paste an export string first."
    end
    local flat = string.gsub(text, "%s", "")
    if string.sub(flat, 1, #EXPORT_TAG) ~= EXPORT_TAG then
        return false, "Not a DressForTheOccasion export string."
    end
    local payload = DecodeBase64(string.sub(flat, #EXPORT_TAG + 1))
    if payload == nil or #payload < 6 or string.sub(payload, 5, 5) ~= ";" then
        return false, "Not a DressForTheOccasion export string."
    end
    if ChecksumHex(string.sub(payload, 6))
        ~= string.lower(string.sub(payload, 1, 4)) then
        return false, "Checksum mismatch: the string is damaged or incomplete."
    end
    local parsed = ParseExportBody(string.sub(payload, 6))
    if parsed == nil then
        return false, "Not a DressForTheOccasion export string."
    end

    -- Zones resolve first: item upserts need this character's ids, and
    -- resolving may add learned cache entries.
    local resolvedZones = {}
    local zonesDropped = 0
    for exportedID, exportedName in pairs(parsed.zoneNames) do
        local localID = nil
        if exportedName ~= "" then
            -- Special cases resolve to their fixed ids first: they are
            -- constants, not cache entries, and must never become a
            -- learned cache name here.
            localID = FindSpecialCaseByName(exportedName)
            if localID == nil then
                -- A known name wins: learned ids are per character, so
                -- the exported id is only a hint.
                localID = FindZoneIDByName(exportedName)
            end
            if localID == nil then
                localID = CacheNewZoneName(exportedName)
            end
        elseif configDB.zoneCache[exportedID] ~= nil
            or SPECIAL_ZONE_CASES[exportedID] ~= nil then
            -- No name to fall back on: trust the id only when this client
            -- knows it -- a cached zone, or a special-case constant (the
            -- same on every client). An unknown bare id could be another
            -- character's learned id, and trusting it could attach the
            -- assignment to a different zone.
            localID = exportedID
        end
        resolvedZones[exportedID] = localID
        if localID == nil then
            zonesDropped = zonesDropped + 1
        end
    end

    -- Replace is the backup-restore path: wipe the item list before
    -- anything is applied. Merge keeps existing entries.
    if mode == "replace" then
        for itemID in pairs(configDB.items) do
            configDB.items[itemID] = nil
        end
    end

    -- A new import supersedes any still-pending items from an earlier one.
    for itemID in pairs(pendingImports) do
        pendingImports[itemID] = nil
    end

    local importedCount = 0
    local rejectedCount = 0
    local pendingCount = 0
    for itemID, exportedZones in pairs(parsed.itemZones) do
        local localZoneIDs = {}
        for _, exportedZoneID in ipairs(exportedZones) do
            if resolvedZones[exportedZoneID] ~= nil then
                table.insert(localZoneIDs, resolvedZones[exportedZoneID])
            end
        end
        if #localZoneIDs == 0 then
            -- Nothing configurable came through for this item: no payload
            -- zones, or every zone dropped. An entry without assignments
            -- is not configuration, so it is skipped rather than seeded
            -- into the list; an existing entry is left untouched.
            rejectedCount = rejectedCount + 1
        else
            local result = ApplyImportedItem(itemID, localZoneIDs)
            if result == "imported" then
                importedCount = importedCount + 1
            elseif result == "rejected" then
                rejectedCount = rejectedCount + 1
            else
                pendingCount = pendingCount + 1
                pendingImports[itemID] = { zoneIDs = localZoneIDs }
                if C_Item.RequestLoadItemDataByID ~= nil then
                    C_Item.RequestLoadItemDataByID(itemID)
                end
            end
        end
    end

    local function CountText(count, singular, plural)
        if count == 1 then
            return "1 " .. singular
        end
        return count .. " " .. plural
    end

    local parts = {}
    if importedCount + pendingCount == 0 and rejectedCount == 0 then
        parts[1] = "No items in the export."
    else
        local importedText = CountText(importedCount, "item", "items")
        if pendingCount > 0 then
            importedText = importedText .. " ("
                .. CountText(pendingCount, "item", "items")
                .. " waiting for item data)"
        end
        parts[1] = "Imported " .. importedText .. ", skipped "
            .. CountText(rejectedCount, "item", "items") .. "."
    end
    if zonesDropped > 0 then
        parts[2] = CountText(zonesDropped, "unknown zone was",
            "unknown zones were") .. " dropped."
    end

    -- Toggles or assignments may have changed: refresh the reminder state.
    if DressForTheOccasion.EvaluateReminders ~= nil then
        DressForTheOccasion.EvaluateReminders()
    end

    return true, table.concat(parts, " ")
end

-- ---------------------------------------------------------------------------
-- Zone enumeration
-- ---------------------------------------------------------------------------

-- Populate the config's zone cache, merging over what earlier sessions
-- collected (never clearing, so a map that leaves the data keeps working).
-- World zones come from walking the map tree: 947 is the Azeroth world map,
-- 946 the cosmic map that holds it; the visited guard makes the second walk
-- a no-op for anything under the first. Dungeon and raid maps are not
-- reachable that way on this client, so a direct sweep over the uiMapID
-- range collects any that exist, and instances with no uiMap at all come
-- from the seeded name list below.

-- Instances do not exist as uiMaps on this client: C_Map.GetMapInfo knows
-- no Stratholme or Scholomance under any id (probed 1-6000), so classic
-- dungeon and raid names are seeded into the cache directly. Each gets a
-- synthetic key well above any real uiMapID; reminders match these by zone
-- name through GetRealZoneText, since GetBestMapForUnit never resolves
-- inside them. Seed names must be the exact zone text this client reports
-- inside the instance, which is not always the vanilla name: The Stockade
-- is reported as "Stormwind Stockade" (verified in game). Names the list
-- lacks or gets wrong are learned from the client at runtime (see
-- LearnInstanceZoneName). Keys derive from list position: never reorder or
-- renumber existing entries -- append new names at the end or saved
-- assignments break.
local SEED_ZONE_NAMES = {
    "Ragefire Chasm",
    "The Deadmines",
    "Wailing Caverns",
    "Stormwind Stockade",
    "Shadowfang Keep",
    "Blackfathom Deeps",
    "Gnomeregan",
    "Razorfen Kraul",
    "Razorfen Downs",
    "Scarlet Monastery",
    "Uldaman",
    "Zul'Farrak",
    "Maraudon",
    "The Temple of Atal'Hakkar",
    "Blackrock Depths",
    "Blackrock Spire",
    "Dire Maul",
    "Scholomance",
    "Stratholme",
    "Onyxia's Lair",
    "Molten Core",
    "Blackwing Lair",
    "Zul'Gurub",
    "Ruins of Ahn'Qiraj",
    "Temple of Ahn'Qiraj",
    "Naxxramas",
}
local function EnumerateZonesIntoCache()
    if configDB == nil or C_Map == nil or C_Map.GetMapChildrenInfo == nil then
        return
    end
    local cache = configDB.zoneCache
    local UIMAP_TYPE_ZONE = (Enum ~= nil and Enum.UIMapType ~= nil
        and Enum.UIMapType.Zone) or 3
    local UIMAP_TYPE_DUNGEON = (Enum ~= nil and Enum.UIMapType ~= nil
        and Enum.UIMapType.Dungeon) or 4
    local UIMAP_TYPE_MICRO = (Enum ~= nil and Enum.UIMapType ~= nil
        and Enum.UIMapType.Micro) or 5

    local visited = {}
    local function RecordChild(info)
        if info.mapID == nil or info.name == nil or info.name == "" then
            return
        end
        -- Micro (subzone) maps such as Booty Bay are configurable places
        -- too: they are real uiMap entries, so the outdoor name fallback is
        -- allowed to match them when GetRealZoneText reports the subzone.
        if info.mapType == UIMAP_TYPE_ZONE or info.mapType == UIMAP_TYPE_DUNGEON
            or info.mapType == UIMAP_TYPE_MICRO then
            cache[info.mapID] = info.name
        end
    end

    local function Visit(mapID)
        if visited[mapID] then
            return
        end
        visited[mapID] = true
        local ok, children = pcall(C_Map.GetMapChildrenInfo, mapID)
        if not ok or children == nil then
            return
        end
        for _, child in ipairs(children) do
            local childID = child ~= nil and child.mapID or nil
            if childID ~= nil and not visited[childID] then
                RecordChild(child)
                Visit(childID)
                -- Dungeon wings grouped with a map are sometimes not returned
                -- as direct children; pull the whole group in explicitly.
                if C_Map.GetMapGroupID ~= nil and C_Map.GetMapGroupMembersInfo ~= nil then
                    local groupID = C_Map.GetMapGroupID(childID)
                    if groupID ~= nil then
                        local okGroup, members =
                            pcall(C_Map.GetMapGroupMembersInfo, groupID)
                        if okGroup and members ~= nil then
                            for _, member in ipairs(members) do
                                if member.mapID ~= nil
                                    and not visited[member.mapID] then
                                    RecordChild(member)
                                    Visit(member.mapID)
                                end
                            end
                        end
                    end
                end
            end
        end
    end

    Visit(947)
    Visit(946)

    -- Dungeon and raid maps are not exposed as tree children under the 947
    -- and 946 roots on this client (the walk above yields world zones only),
    -- so sweep the uiMapID range directly and record every Dungeon/Raid map
    -- the client knows. Micro (subzone) maps are swept too, as a safety net
    -- for subzones the tree walk does not surface. Instances themselves are
    -- absent from GetMapInfo entirely (see the seed list above); this sweep
    -- only catches anything the client may expose in future updates.
    -- GetMapInfo returns nil for unused IDs, so overshooting the range is
    -- cheap.
    if C_Map.GetMapInfo ~= nil then
        local UIMAP_TYPE_RAID = (Enum ~= nil and Enum.UIMapType ~= nil
            and Enum.UIMapType.Raid) or nil
        for mapID = 1, 5000 do
            local info = C_Map.GetMapInfo(mapID)
            if info ~= nil and info.name ~= nil and info.name ~= ""
                and (info.mapType == UIMAP_TYPE_DUNGEON
                    or info.mapType == UIMAP_TYPE_MICRO
                    or (UIMAP_TYPE_RAID ~= nil
                        and info.mapType == UIMAP_TYPE_RAID)) then
                cache[mapID] = info.name
            end
        end
    end

    -- Seed the instance names. Seed slots are written unconditionally: the
    -- list is the source of truth for its own ids, so correcting a name in
    -- place heals the cache -- and every assignment pointing at that id --
    -- on the next session. A name learned before this ran (a visit to an
    -- unknown instance during the enumeration delay) leaves a duplicate
    -- learned id behind, which is harmless: the picker dedupes by name
    -- keeping the lowest id.
    for index, name in ipairs(SEED_ZONE_NAMES) do
        cache[SYNTHETIC_ZONE_ID_BASE + index] = name
    end
end

local enumeratedThisSession = false

local function ScheduleZoneEnumeration()
    -- Map data is only reliable once the world is up; a small delay avoids
    -- enumerating a half-loaded tree. The cache persists in SavedVariables,
    -- so a session that misses still leaves the previous session's list.
    if enumeratedThisSession then
        return
    end
    enumeratedThisSession = true
    C_Timer.After(3, function()
        EnumerateZonesIntoCache()
        if next(configDB.zoneCache) == nil then
            C_Timer.After(15, function()
                if next(configDB.zoneCache) == nil then
                    EnumerateZonesIntoCache()
                end
            end)
        end
    end)
end

-- ---------------------------------------------------------------------------
-- Reminder banner
-- ---------------------------------------------------------------------------

local bannerFrame = nil
local bannerLines = {}
local bannerGeneration = 0
local bannerSignature = nil
-- The click wiring: bannerWiredID is the itemID a banner click will try to
-- equip -- the first not-yet-attempted item in the missing sequence -- and
-- bannerAttempted holds the itemIDs already tried this banner cycle. Once
-- every firing item has been attempted and some are still missing (two
-- trinkets for one zone: the next equip can only displace the previous one),
-- the wiring stays nil and the banner goes inert; the user finishes manually.
local bannerWiredID = nil
local bannerAttempted = {}
-- What the shown banner covers (every missing item's name joined with
-- "|", capped ones included, no click wiring): the content a dismissal
-- covers.
local bannerContent = nil
-- The content of the last dismissal (X button or auto-hide). The
-- evaluation ticker re-decides the banner every second, so without this
-- marker it would rebuild and re-show the same reminder within a second
-- of either hide. Cleared when nothing is missing, on a loading-screen
-- zone change, and by ShowBanner when the content differs.
local bannerDismissedContent = nil
-- True while the shown banner is the /dfto test sample: the ticker must
-- not hide it, and dismissing it must not silence a later real reminder
-- with the same content.
local bannerIsTest = false
-- The per-occasion display budget, keyed by itemID: how many times the
-- banner has listed this item since the last loading-screen zone change.
-- An exhausted item is dropped from the reminder -- it stays missing (the
-- say and the assignment logic still see it); only the banner goes quiet
-- about it. Session-local: /reload refills every budget.
local bannerDisplayCount = {}
-- The items the currently-shown banner has already spent budget for. A
-- wiring-only rebuild or an item joining an already-shown banner must not
-- spend the same display twice, and a spent item stays visible on the
-- banner showing it instead of vanishing mid-display.
local bannerCountedDisplay = {}

-- Forward-declared: BuildBanner's click handler runs it, but the body needs
-- EvaluateZoneState (defined below) for the not-in-bags path, so it is
-- assigned after that definition.
local AttemptEquipBannerItem

local BANNER_AUTO_HIDE_SECONDS = 15
local BANNER_LINE_HEIGHT = 20
-- How many times one item may be listed in the banner per occasion; a
-- loading-screen zone change refills every item's budget.
local BANNER_MAX_ITEM_DISPLAYS = 2

-- recordDismissal: true when the hide is a user- or timer-driven dismissal
-- (X button, auto-hide) that should cover the content it dismissed; nil or
-- false when the hide is state maintenance (nothing missing, loading-screen
-- zone change) and a later identical reminder must show again.
local function HideBanner(recordDismissal)
    -- Bump the generation so a pending auto-hide no longer matches, and end
    -- the equip cycle: anything shown after this starts its sequence over.
    -- (ShowBanner also resets on a fresh appearance, which covers the
    -- auto-hide path that hides the frame without coming through here.)
    bannerGeneration = bannerGeneration + 1
    bannerSignature = nil
    bannerWiredID = nil
    bannerAttempted = {}
    -- The display is over, so its items may spend budget again on the next
    -- showing (up to the per-occasion cap).
    bannerCountedDisplay = {}
    bannerDismissedContent = recordDismissal == true
        and bannerContent or nil
    if bannerFrame ~= nil then
        bannerFrame:Hide()
    end
end

local function BuildBanner()
    -- Backdrops only exist on frames carrying the BackdropTemplate mixin on
    -- this client family; a plain frame has no SetBackdrop to call.
    local frame = CreateFrame("Frame", "DressForTheOccasionBanner",
        UIParent, "BackdropTemplate")
    frame:SetFrameStrata("FULLSCREEN_DIALOG")
    frame:SetToplevel(true)
    frame:SetClampedToScreen(true)
    -- The banner body takes mouse input: clicking it attempts to equip the
    -- wired item (AttemptEquipBannerItem, assigned below EvaluateZoneState).
    -- The click itself is the hardware event that lets the bag use through,
    -- and the in-combat gate inside the attempt keeps every equip outside
    -- combat lockdown, so nothing protected is ever reached tainted. The
    -- close button keeps its own handler; a click on it never reaches this
    -- script.
    frame:EnableMouse(true)
    frame:SetScript("OnMouseUp", function(_, button)
        if button == "LeftButton" then
            AttemptEquipBannerItem()
        end
    end)
    frame:SetBackdrop({
        bgFile = "Interface\\Tooltips\\UI-Tooltip-Background",
        edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border",
        tile = true, tileSize = 16, edgeSize = 12,
        insets = { left = 2, right = 2, top = 2, bottom = 2 },
    })
    frame:SetBackdropColor(0.18, 0.02, 0.02, 0.88)
    frame:SetBackdropBorderColor(0.85, 0.25, 0.15, 1)
    frame:SetPoint("TOP", UIParent, "TOP", 0, -110)
    frame:SetWidth(320)
    frame:Hide()

    local title = frame:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
    title:SetTextColor(1, 0.85, 0.4)
    title:SetPoint("TOP", frame, "TOP", 0, -8)
    frame.titleText = title

    local closeButton = CreateFrame("Button", nil, frame,
        "UIPanelCloseButton")
    closeButton:SetPoint("TOPRIGHT", frame, "TOPRIGHT", -2, -2)
    closeButton:SetScript("OnClick", function()
        -- Dismissing is a decision: the same reminder stays hidden (the
        -- ticker re-decides every second and would rebuild it otherwise).
        -- The test banner is exempt -- it is synthetic and must not
        -- silence a later real reminder with the same content.
        HideBanner(bannerIsTest ~= true)
    end)

    bannerFrame = frame
end

-- isTest: the /dfto test sample banner. It is exempt from the ticker's
-- hide path (the sample is shown while nothing is actually missing) and
-- sets no dismissal marker.
local function ShowBanner(missingEntries, isTest)
    if bannerFrame == nil then
        BuildBanner()
    end

    -- The reminder situation before the budget filter: this is what a
    -- dismissal covers. The filter only shapes what the banner lists, so
    -- it must not turn a dismissal of the whole situation into a fresh
    -- appearance for the items still under cap.
    local rawNames = {}
    for _, record in ipairs(missingEntries) do
        table.insert(rawNames, record.entry.name or "?")
    end
    local rawContent = table.concat(rawNames, "|")

    -- The per-item display budget: an item listed BANNER_MAX_ITEM_DISPLAYS
    -- times this occasion is dropped from the reminder. The items the shown
    -- banner has already been counted for stay on it -- the cap must not
    -- strip them mid-display -- and the test banner is exempt entirely: it
    -- is synthetic and must not spend real budget.
    if isTest ~= true then
        local visible = {}
        for _, record in ipairs(missingEntries) do
            if record.itemID == nil
                    or (bannerDisplayCount[record.itemID] or 0)
                        < BANNER_MAX_ITEM_DISPLAYS
                    or bannerCountedDisplay[record.itemID] then
                table.insert(visible, record)
            end
        end
        missingEntries = visible
    end
    if #missingEntries == 0 then
        -- Everything missing is capped out and nothing is shown. A banner
        -- still up always grandfathered its own items, so there is nothing
        -- stale to hide here.
        return
    end

    -- The displayed content: what the banner lists after the budget
    -- filter, without the click wiring. A wiring change alone must not
    -- end a dismissal.
    local names = {}
    for _, record in ipairs(missingEntries) do
        table.insert(names, record.entry.name or "?")
    end
    local content = table.concat(names, "|")

    -- A dismissal sticks while the same situation would be shown again:
    -- the ticker re-decides every second and would otherwise resurrect
    -- the dismissed banner within a second of the hide. New content ends
    -- it.
    if not bannerFrame:IsShown()
            and rawContent == bannerDismissedContent then
        return
    end
    bannerDismissedContent = nil

    -- A banner appearing after the frame was hidden starts its equip cycle
    -- over: items attempted in the previous cycle are offered again.
    if not bannerFrame:IsShown() then
        bannerAttempted = {}
    end

    -- Wire the click to the first not-yet-attempted item in the sequence.
    -- Records without an itemID (the /dfto test sample) never wire.
    bannerWiredID = nil
    for _, record in ipairs(missingEntries) do
        if record.itemID ~= nil and not bannerAttempted[record.itemID] then
            bannerWiredID = record.itemID
            break
        end
    end

    -- Skip identical rebuilds so recurring evaluations do not restart the
    -- auto-hide timer (or flicker) while the banner is already up. The wired
    -- id rides in the signature: a wiring change must rebuild even when the
    -- missing names are unchanged. This check must run before the generation
    -- bump: bumping first would leave the running timer invalidated and no
    -- new one scheduled.
    local signature = content .. "#" .. tostring(bannerWiredID)
    if bannerFrame:IsShown() and signature == bannerSignature then
        return
    end

    -- Spend one display per item for this showing: the filter above already
    -- admitted everything still under cap, and bannerCountedDisplay keeps a
    -- rebuild (a wiring advance, an item joining) from spending the same
    -- display twice.
    for _, record in ipairs(missingEntries) do
        if record.itemID ~= nil and not bannerCountedDisplay[record.itemID] then
            bannerCountedDisplay[record.itemID] = true
            bannerDisplayCount[record.itemID] =
                (bannerDisplayCount[record.itemID] or 0) + 1
        end
    end

    bannerGeneration = bannerGeneration + 1
    local generation = bannerGeneration
    bannerSignature = signature
    bannerContent = rawContent
    bannerIsTest = isTest == true

    bannerFrame.titleText:SetText("Dress for the occasion!")

    local width = bannerFrame.titleText:GetStringWidth() + 70
    for index, record in ipairs(missingEntries) do
        local line = bannerLines[index]
        if line == nil then
            line = bannerFrame:CreateFontString(nil, "OVERLAY",
                "GameFontHighlight")
            bannerLines[index] = line
        end
        line:SetPoint("TOP", bannerFrame, "TOP", 0,
            -30 - BANNER_LINE_HEIGHT * (index - 1))
        -- The wired line announces itself -- gold, with a click hint -- so
        -- the user always knows what clicking the banner will equip. Other
        -- lines keep the plain reminder (their colour is restored
        -- explicitly: these FontStrings are reused between displays).
        local entry = record.entry
        if record.itemID ~= nil and record.itemID == bannerWiredID then
            line:SetText("Click to equip: "
                .. (entry.link or entry.name or "an item"))
            line:SetTextColor(1, 0.85, 0.4)
        else
            line:SetText("Equip: " .. (entry.link or entry.name or "an item"))
            line:SetTextColor(1, 1, 1)
        end
        width = math.max(width, line:GetStringWidth() + 70)
        line:Show()
    end
    for index = #missingEntries + 1, #bannerLines do
        bannerLines[index]:Hide()
    end

    bannerFrame:SetWidth(math.max(width, 320))
    bannerFrame:SetHeight(38 + BANNER_LINE_HEIGHT * #missingEntries)
    bannerFrame:Show()

    C_Timer.After(BANNER_AUTO_HIDE_SECONDS, function()
        if generation == bannerGeneration then
            -- The auto-hide is a dismissal like the X button: record the
            -- content it covered so the ticker does not rebuild the same
            -- reminder a second later. The test banner records nothing --
            -- it is synthetic and must not silence a later real reminder
            -- with the same content.
            HideBanner(bannerIsTest ~= true)
        end
    end)
end

-- ---------------------------------------------------------------------------
-- Zone evaluation
-- ---------------------------------------------------------------------------

-- Re-read the current zone and refresh the banner. Runs on every zone
-- change, spawn, and equipment change; cheap enough to always run.
local function EvaluateZoneState()
    UpdateCurrentZone()
    if configDB == nil then
        return
    end
    -- Re-read the worn set together with the zone. The set is otherwise
    -- only rebuilt by scans and equipment events, so every other
    -- evaluation path (ticker, re-checks, zone events) would decide on a
    -- snapshot: one captured while an equip transaction was still settling
    -- would keep the banner up for an item already being worn until some
    -- unrelated bag change happened to refresh it. Nineteen slot reads
    -- per evaluation are cheap.
    RefreshEquippedSet()
    local missing = GetMissingReminderItems()
    if #missing > 0 then
        ShowBanner(missing)
    else
        -- Nothing is missing, so any dismissal marker has resolved: retire
        -- it even while the banner is already hidden, or an unequip after
        -- the resolution would stay silenced. Hide only a visible,
        -- non-test banner -- guarded so the evaluation ticker's repeat
        -- runs do not re-hide an already hidden banner every second, and
        -- so the ticker cannot kill the /dfto test sample.
        bannerDismissedContent = nil
        if bannerFrame ~= nil and bannerFrame:IsShown()
            and not bannerIsTest then
            HideBanner(false)
        end
    end
end

-- The banner click's equip attempt, assigned to the forward declaration up
-- in the banner section. It runs from the banner's OnMouseUp, so it executes
-- on a hardware event -- the condition that lets the ordinary bag use
-- through -- and the combat gate keeps it out of combat lockdown, where
-- equipment changes are protected and an addon call would be blocked with
-- ADDON_ACTION_FORBIDDEN (and would taint). Silent by design: banner logic
-- never talks in chat.
AttemptEquipBannerItem = function()
    if bannerWiredID == nil or InCombatLockdown() then
        return
    end
    if C_Container == nil or C_Container.UseContainerItem == nil then
        return
    end
    for _, container in ipairs(GetScanBagIndexes()) do
        local numSlots = C_Container.GetContainerNumSlots(container)
        for slot = 1, numSlots do
            local itemInfo = C_Container.GetContainerItemInfo(container, slot)
            if itemInfo ~= nil and itemInfo.itemID == bannerWiredID then
                -- The attempt is spent whether the equip lands or not: a
                -- silent refusal must not loop the sequence back onto the
                -- same item. A successful use fires PLAYER_EQUIPMENT_CHANGED,
                -- which re-evaluates and re-wires the banner.
                bannerAttempted[bannerWiredID] = true
                C_Container.UseContainerItem(container, slot)
                return
            end
        end
    end
    -- Not in the player's bags (parked in the bank, or gone): no event will
    -- follow, so re-evaluate now to advance the wiring past this item.
    bannerAttempted[bannerWiredID] = true
    EvaluateZoneState()
end

-- Map data can lag a zone change (best-map resolution settles slightly
-- after ZONE_CHANGED_NEW_AREA), so every evaluation schedules re-checks
-- that confirm or correct the immediate result. The last one is late
-- because instance loading screens can outlast the first two, and inside
-- an instance no ZONE_CHANGED ever fires to correct a stale evaluation:
-- the re-checks are the only chance to get the zone right. The generation
-- counter keeps stale timers from firing after a newer evaluation.
local zoneCheckGeneration = 0

local function ScheduleZoneRecheck()
    zoneCheckGeneration = zoneCheckGeneration + 1
    local generation = zoneCheckGeneration
    C_Timer.After(0.5, function()
        if generation == zoneCheckGeneration then
            EvaluateZoneState()
        end
    end)
    C_Timer.After(1.5, function()
        if generation == zoneCheckGeneration then
            EvaluateZoneState()
        end
    end)
    C_Timer.After(4, function()
        if generation == zoneCheckGeneration then
            EvaluateZoneState()
        end
    end)
end

-- State-based special cases change without any event: mounting up or
-- riding into a lake fires no zone change, so <Mounted> and <Swimming>
-- would never be re-evaluated. A
-- slow ticker re-evaluates through every state change; identical
-- evaluations return early inside ShowBanner, and the nothing-to-show
-- path above only acts on a visible banner, so the repeat is free.
local specialTickerStarted = false

local function StartSpecialCaseTicker()
    if specialTickerStarted or C_Timer.NewTicker == nil then
        return
    end
    specialTickerStarted = true
    C_Timer.NewTicker(1, EvaluateZoneState)
end

-- ---------------------------------------------------------------------------
-- The secret say
-- ---------------------------------------------------------------------------

-- One roll per combat entry; reset when combat ends. Set before any other
-- check so re-entry edge cases can never produce a second line.
local combatSayUsed = false

local function ShowTestBanner()
    -- Refresh first so the missing list reflects right now.
    UpdateCurrentZone()
    -- Prefer real configured reminders so the test reflects reality; fall
    -- back to the classic example so the banner is never empty.
    local missing = GetMissingReminderItems()
    local isSample = #missing == 0
    if isSample then
        -- The sample carries no itemID, so the banner's click wiring stays
        -- off and the test banner never equips anything.
        missing = { { itemID = nil,
            entry = { name = "Argent Dawn Commission" } } }
    end
    -- Only the sample is a test banner: a real reminder shown by /dfto test
    -- behaves exactly like the real one, dismissal and all.
    ShowBanner(missing, isSample)
end

local function PrintHelp()
    print(addonChatTag .. " commands:")
    print("  /dfto - toggle the configuration panel")
    print("  /dfto help - show this command list")
    print("  /dfto debug - show zone and evaluation state")
    print("  /dfto test - show a test reminder banner")
end

-- ---------------------------------------------------------------------------
-- Event frame
-- ---------------------------------------------------------------------------

-- Invisible frame hooking game events. Handlers live in a dispatch table
-- keyed by event name; each concern registers independently, and handlers
-- accumulate per event so DressForTheOccasion_Options.lua can share this
-- frame.
local eventFrame = CreateFrame("Frame")
local eventHandlers = {}

eventFrame:SetScript("OnEvent", function(_, eventName, ...)
    local handlers = eventHandlers[eventName]
    if handlers ~= nil then
        for _, handler in ipairs(handlers) do
            handler(...)
        end
    end
end)

local function RegisterEvent(eventName, handler)
    local handlers = eventHandlers[eventName]
    if handlers == nil then
        handlers = {}
        eventHandlers[eventName] = handlers
        eventFrame:RegisterEvent(eventName)
    end
    table.insert(handlers, handler)
end

-- Exposed so DressForTheOccasion_Options.lua registers onto the same frame.
DressForTheOccasion.RegisterEvent = RegisterEvent

-- SavedVariables are guaranteed loaded when ADDON_LOADED names this addon,
-- and this file's handler runs before the options panel's (file load order),
-- so the config exists before the panel reads it.
RegisterEvent("ADDON_LOADED", function(addonName)
    if addonName == "DressForTheOccasion" then
        InitializeConfig()
        BuildBanner()
    end
end)

RegisterEvent("PLAYER_ENTERING_WORLD", function()
    ScanGear()
    EvaluateZoneState()
    ScheduleZoneRecheck()
    ScheduleZoneEnumeration()
    StartSpecialCaseTicker()
end)

-- Loot and bag changes are the main scan triggers; the scan also re-checks
-- any item whose data was pending.
RegisterEvent("BAG_UPDATE_DELAYED", ScanGear)

-- Levelling can make new gear usable (the required-level gate), so the
-- scan re-runs and previously unusable items enter the list.
RegisterEvent("PLAYER_LEVEL_UP", ScanGear)

-- Equipping or unequipping re-evaluates the banner: putting the item on
-- hides the reminder. The evaluation re-reads the worn set itself; the
-- follow-up covers an equip transaction that settles just after the event,
-- so a paperdoll read taken inside the event cannot leave the banner
-- claiming an item is missing that is already being worn.
RegisterEvent("PLAYER_EQUIPMENT_CHANGED", function()
    EvaluateZoneState()
    C_Timer.After(0.25, function()
        EvaluateZoneState()
    end)
end)

RegisterEvent("ZONE_CHANGED", function()
    EvaluateZoneState()
    ScheduleZoneRecheck()
end)

RegisterEvent("ZONE_CHANGED_INDOORS", function()
    EvaluateZoneState()
    ScheduleZoneRecheck()
end)

-- Loading-screen zone changes: hide any stale banner first (the old zone's
-- reminder must not flash through the transition), then evaluate once the
-- client has settled via the rechecks.
RegisterEvent("ZONE_CHANGED_NEW_AREA", function()
    -- Not a dismissal: the old zone's reminder must not flash through the
    -- transition, but the new zone is a fresh occasion -- an identical
    -- reminder there shows again via the re-checks below.
    HideBanner(false)
    -- A fresh occasion also refills the per-item display budget: the cap
    -- limits how often one item repeats within an occasion, not how many
    -- occasions it may nag about.
    bannerDisplayCount = {}
    ScheduleZoneRecheck()
end)

-- Item data requested by a scan or an import resolved: re-check the scan's
-- pending item, and complete any imported item waiting on the same load.
RegisterEvent("ITEM_DATA_LOAD_RESULT", function(itemID, success)
    if pendingItemData[itemID] then
        if success then
            RecordGearItem(itemID)
        else
            pendingItemData[itemID] = nil
        end
    end
    CompletePendingImport(itemID, success)
end)

-- The secret say: one roll per combat entry, gated by the top-of-file
-- chance (0 disables). Fires only when the current zone has
-- a configured item the character is not wearing, and only from inside a
-- party or raid instance: Forever blocks addon chat sends outside instances
-- without a hardware event, and inside them the send goes through even in
-- combat.
RegisterEvent("PLAYER_REGEN_DISABLED", function()
    if FORGOTTEN_OUTFIT_SAY_CHANCE <= 0 then
        return
    end
    if combatSayUsed then
        return
    end
    -- Forever blocks addon chat sends outside instances without a hardware
    -- event, reporting ADDON_ACTION_BLOCKED against an UNKNOWN() protected
    -- function; inside party/raid instances the send goes through even in
    -- combat (verified on a mid-pull Stockade entry). Zoning out in combat
    -- is the natural way to reach the blocked state: the drop refires
    -- PLAYER_REGEN_ENABLED (re-arming the roll) and combat re-asserting at
    -- zone-in refires this event outside. Skipping here does not consume
    -- the entry, so a later combat inside an instance can still say.
    local _, instanceType = IsInInstance()
    if instanceType ~= "party" and instanceType ~= "raid" then
        return
    end
    combatSayUsed = true
    if configDB == nil then
        return
    end
    local missing = GetMissingReminderItems()
    if #missing == 0 then
        return
    end
    if math.random() >= FORGOTTEN_OUTFIT_SAY_CHANCE then
        return
    end
    local record = missing[math.random(#missing)]
    SendChatMessage("I'm so silly! I forgot to dress for the occasion! "
        .. (currentZoneName or "this place") .. "? Without my "
        .. (record.entry.name or "gear") .. " equipped?", "SAY")
end)

RegisterEvent("PLAYER_REGEN_ENABLED", function()
    combatSayUsed = false
end)

-- ---------------------------------------------------------------------------
-- Slash commands
-- ---------------------------------------------------------------------------

-- /dfto and its subcommands. Never assign the SlashCmdList global itself;
-- reach it through a local. The chat module imports that table into
-- hash_SlashCmdList under secureexecuterange() when it loads, so an addon
-- write to the *variable* taints the whole import: every slash command then
-- dispatches tainted, and protected ones such as /tm (SetRaidTarget) fail
-- with ADDON_ACTION_FORBIDDEN naming this addon. A field write taints only
-- our own entry, which is what Blizzard's own RegisterNewSlashCommand does.
SLASH_DRESSFORTHEOCCASION1 = "/dfto"
local slashCmdList = rawget(_G, "SlashCmdList") or {}
slashCmdList.DRESSFORTHEOCCASION = function(msg)
    local command = string.match(msg or "", "^%s*(%S*)")
    command = string.lower(command or "")
    if command == "help" then
        PrintHelp()
    elseif command == "debug" then
        -- Live snapshot of everything the reminder decision reads, for
        -- troubleshooting zone matching (especially inside instances).
        UpdateCurrentZone()
        local bestMapID = nil
        if C_Map ~= nil and C_Map.GetBestMapForUnit ~= nil then
            bestMapID = C_Map.GetBestMapForUnit("player")
        end
        print(addonChatTag .. " debug:")
        print("  GetRealZoneText: "
            .. (rawZoneName ~= "" and rawZoneName or "<empty>"))
        -- The minimap subzone: the only signal for places like Booty Bay,
        -- which have no uiMap and whose name GetRealZoneText ignores.
        local subZoneText = GetSubZoneText() or ""
        print("  GetSubZoneText: "
            .. (subZoneText ~= "" and subZoneText or "<empty>"))
        if subZoneText ~= "" then
            local subZoneID = FindZoneIDByName(subZoneText)
            print("  subzone in cache: "
                .. (subZoneID ~= nil
                    and (subZoneText .. " (id " .. subZoneID .. ")")
                    or "<not cached yet>"))
        end
        print("  GetBestMapForUnit: "
            .. (bestMapID ~= nil and tostring(bestMapID) or "<none>"))
        -- The reminder matching reads this too: outside an instance the
        -- name fallback skips seeded/learned instance entries, and the
        -- special cases gate on it.
        local inInstance = IsInInstance() == true
        print("  in instance: " .. (inInstance and "yes" or "no"))
        -- One decision pass drives both the reminders list and the
        -- special-case state below.
        local missing, zoneCovered = GetMissingReminderItems()
        local nameKeys = {}
        for _, zoneName in ipairs({ currentZoneName, rawZoneName }) do
            if zoneName ~= nil and zoneName ~= "" then
                nameKeys[string.lower(zoneName)] = true
            end
        end
        -- The special cases' live state: which fallbacks apply here, or
        -- why none does.
        if not HasAnySpecialAssignment() then
            print("  special cases: (none assigned)")
        elseif zoneCovered then
            print("  special cases: suppressed - a specific assignment"
                .. " covers this zone")
        else
            local applyingNames = {}
            for _, zoneID in ipairs(GetApplyingSpecialCases(inInstance,
                nameKeys)) do
                table.insert(applyingNames, SPECIAL_ZONE_CASES[zoneID].name)
            end
            if #applyingNames == 0 then
                print("  special cases: fallback active, but no special"
                    .. " applies here")
            else
                print("  special cases: fallback active - "
                    .. table.concat(applyingNames, ", "))
            end
        end
        print("  evaluating as: " .. (currentZoneName or "<none>")
            .. " (map "
            .. (currentZoneMapID ~= nil and tostring(currentZoneMapID)
                or "none") .. ")")
        local worn = {}
        for id in pairs(equippedItemIDs) do
            table.insert(worn, tostring(id))
        end
        table.sort(worn)
        print("  equipped item ids: "
            .. (next(worn) ~= nil and table.concat(worn, ", ") or "(none)"))
        if #missing == 0 then
            print("  reminders for this zone: (none)")
        else
            -- Split by display budget: a capped item stays missing but the
            -- banner stops listing it until a zone change refills.
            local shown = {}
            local capped = {}
            for _, record in ipairs(missing) do
                if (bannerDisplayCount[record.itemID] or 0)
                        >= BANNER_MAX_ITEM_DISPLAYS then
                    table.insert(capped, record.entry.name or "?")
                else
                    table.insert(shown, record.entry.name or "?")
                end
            end
            print("  reminders for this zone: "
                .. (#shown > 0 and table.concat(shown, ", ")
                    or "(all capped for this occasion)"))
            if #capped > 0 then
                print("  capped this occasion: "
                    .. table.concat(capped, ", ")
                    .. " - the budget refills on a zone change")
            end
        end
    elseif command == "test" then
        ShowTestBanner()
    else
        if DressForTheOccasion.TogglePanel ~= nil then
            DressForTheOccasion.TogglePanel()
        end
    end
end

-- Shared with the options file: the Rescan button calls ScanGear so loot
-- and rescan behave identically, and the panel's import/export window and
-- the reminder path both go through EvaluateReminders.
DressForTheOccasion.ScanGear = ScanGear
DressForTheOccasion.EvaluateReminders = EvaluateZoneState

-- Shared with the options file's import/export window.
DressForTheOccasion.BuildExportString = BuildExportString
DressForTheOccasion.ImportFromString = ImportFromString
