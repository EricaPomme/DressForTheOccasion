-- DressForTheOccasion configuration panel: a self-contained options frame
-- bound to the per-character SavedVariables config DressForTheOccasionDB.
--
-- WHY NOT THE INTERFACE OPTIONS PANEL: registering settings through the
-- game's Settings API writes addon-owned entries into Blizzard's shared
-- settings registry, and the action bar's secure click handler reads that
-- registry (Settings.GetValue "lockActionBars") on every bar click. On
-- Forever that read taints the click, and a tainted secure click cannot call
-- UseAction during combat lockdown, so every bar click in combat fails with
-- ADDON_ACTION_FORBIDDEN blaming the addon. Nothing in this file touches the
-- Settings registry (or any other protected state), so clicks stay clean.
--
-- The panel is opened with /dfto. Every control reads and writes
-- DressForTheOccasionDB directly, so the reminder logic reacts to changes
-- immediately; nothing here needs to notify it. The panel is built on
-- ADDON_LOADED, after DressForTheOccasion.lua has initialized the config
-- (its handler runs first because its file loads first).
--
-- Layout: a filter box and buttons on top, then a scroll list of gear items
-- sorted alphabetically. Each item row is a disclosure header (chevron,
-- icon, name, assigned-zone count); expanding it lists the item's assigned
-- zones alphabetically, each with an X remove button, followed by an
-- "Add zone..." button. The button opens a separate zone picker frame -- a
-- filter box plus the full alphabetical zone list, one row per zone. A row
-- click selects the zone and the Add zone button assigns it; zones already
-- assigned to the item are dimmed and unselectable. The picker is a separate
-- frame rather than an inline list because a scroll frame nested inside the
-- panel's scroll frame would fight over the mouse wheel.

-- === Configuration ==========================================================
-- CONFIG_UI_ALPHA: the opacity of the configuration windows (the panel and
-- the zone picker), 0 to 1. 1 is fully opaque -- no transparency unless you
-- tune it down here. Frame alpha multiplies down the child hierarchy, so one
-- value fades the whole window (backdrop, text, controls) uniformly. Faded
-- windows stay fully interactive: alpha is visual only.
local CONFIG_UI_ALPHA = 1.0
-- CONFIG_UI_BACKDROP_COLOR: the opaque interior shade of the config windows
-- (RGB, 0 to 1). UI-DialogBox-Background carries baked-in alpha, so the old
-- interiors composited over the world behind each window and read
-- differently depending on the scene; a solid fill renders identically
-- everywhere. The DialogBox border art stays.
local CONFIG_UI_BACKDROP_COLOR = { 0.10, 0.11, 0.14 }
-- CONFIG_UI_FOCUS_RING_COLOR: the outline drawn around the text field that
-- currently has input focus (both filter boxes and both import/export text
-- areas), RGB, 0 to 1. The engine caret is a thin blink that hides entirely
-- while text is selected, so the ring is the always-visible "typing goes
-- here" marker.
local CONFIG_UI_FOCUS_RING_COLOR = { 1, 0.82, 0.25 }
-- ============================================================================

-- Panel state, assigned by BuildPanel on ADDON_LOADED.
local panelFrame = nil
local listContent = nil
local filterBox = nil
local emptyHint = nil

-- Forward declarations: row OnClick handlers relayout the list, the
-- add-zone row opens the picker, and the header's Import / Export button
-- opens the transfer window; all three implementations come later.
local RelayoutList
local OpenZonePicker
local OpenImportExport

-- One row per item, created on demand and re-bucketed by RelayoutList.
local itemRows = {}

-- One row per assigned zone, pooled per item: [itemID] = { [mapID] = row }.
local zoneRows = {}

-- One "Add zone..." row per item.
local addZoneRows = {}

-- Which item rows are currently expanded: [itemID] = true. Deliberately
-- session-local rather than a SavedVariables field: the panel always opens
-- fully collapsed and a replace import collapses everything, so there is no
-- expand state worth carrying across sessions.
local expandedItems = {}

-- The zone picker frame and its state, assigned by BuildZonePicker.
local pickerFrame = nil
local pickerTitle = nil
local pickerFilterBox = nil
local pickerAddButton = nil
local pickerScrollContent = nil
local pickerEmptyHint = nil
local pickerRows = {}
local pickerItemID = nil
local pickerSelectedMapID = nil

local ROW_HEIGHT = 22
local ZONE_ROW_HEIGHT = 20
local ADD_ROW_HEIGHT = 26

-- Item IDs whose item data has already been requested from the client, so a
-- relayout does not re-request every row.
local requestedItemData = {}

-- Item data requests only make sense once the player is in the world; the
-- panel is built during ADDON_LOADED, while the client is still loading.
local isInWorld = false

-- ---------------------------------------------------------------------------
-- Shared helpers
-- ---------------------------------------------------------------------------

-- Attach a tooltip to a frame: linesFn returns the lines at hover time, so
-- tooltips reflect the config on every hover. The optional titleFn names
-- the row or control being hovered; without it the tooltip is body-only.
-- titleFn may also return an RGB tint for the title (item rows tint
-- themselves with the item's rarity colour); without one the title is white.
local function AddTooltipHandler(frame, linesFn, titleFn)
    frame:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
        local title, titleR, titleG, titleB
        if titleFn ~= nil then
            title, titleR, titleG, titleB = titleFn()
        end
        if title ~= nil and title ~= "" then
            if titleR ~= nil then
                GameTooltip:SetText(title, titleR, titleG, titleB)
            else
                GameTooltip:SetText(title, 1, 1, 1)
            end
        end
        for _, line in ipairs(linesFn()) do
            GameTooltip:AddLine(line, 1, 1, 1, true)
        end
        GameTooltip:Show()
    end)
    frame:SetScript("OnLeave", function()
        GameTooltip:Hide()
    end)
end

-- A focus ring for a text field: a thin bright outline drawn over the
-- field's frame (the edit box itself, or the scroll frame carrying a
-- multi-line box) while the box holds input focus. The engine caret hides
-- while text is selected and is easy to miss in the dark recessed fields,
-- so the ring is the visible "typing goes here" marker. onFocusGained
-- (optional) runs after the ring shows, for boxes with extra focus
-- behaviour such as the export box's select-all.
local function AddFocusRing(box, host, onFocusGained)
    -- Backdrops only exist on frames carrying the BackdropTemplate mixin on
    -- this client family; a plain frame has no SetBackdrop to call. No
    -- bgFile: the ring is an edge-only backdrop, a hollow outline.
    local ring = CreateFrame("Frame", nil, host, "BackdropTemplate")
    ring:SetAllPoints(host)
    -- Above the field's own content (scroll child, scrollbar, text); a 1-2px
    -- line only overlays the outer edge of the border art either way.
    ring:SetFrameLevel(host:GetFrameLevel() + 10)
    ring:SetBackdrop({
        edgeFile = "Interface\\Buttons\\WHITE8X8",
        edgeSize = 2,
        insets = { left = 0, right = 0, top = 0, bottom = 0 },
    })
    ring:SetBackdropBorderColor(unpack(CONFIG_UI_FOCUS_RING_COLOR))
    -- The ring overlays the input field: it must never eat clicks meant for
    -- the box (frames receive no mouse by default; keep it that way).
    ring:EnableMouse(false)
    ring:Hide()
    box:SetScript("OnEditFocusGained", function(self)
        ring:Show()
        if onFocusGained ~= nil then
            onFocusGained(self)
        end
    end)
    box:SetScript("OnEditFocusLost", function()
        ring:Hide()
    end)
end

local function GetItemEntry(itemID)
    local config = DressForTheOccasionDB
    if config ~= nil and config.items ~= nil then
        return config.items[itemID]
    end
    return nil
end

-- Plain display name for a row: the client-reported name once scanned, and a
-- bare fallback otherwise. Used for sorting and for the filter box.
local function GetItemPlainName(itemID)
    local entry = GetItemEntry(itemID)
    if entry ~= nil and entry.name ~= nil then
        return entry.name
    end
    return "Item " .. itemID
end

-- The colour for a numeric quality: C_Item.GetItemQualityColor is the
-- current API -- the bare GetItemQualityColor global was deprecated in
-- 10.2.6 and its fallback removed in 12.1.5, so it is nil on this client.
-- The global is kept as the older-families fallback. Trimmed to RGB either
-- way: both also return the colour's hex escape, which would leak into
-- multi-return callers.
local function GetQualityColorRGB(quality)
    if C_Item ~= nil and C_Item.GetItemQualityColor ~= nil then
        local r, g, b = C_Item.GetItemQualityColor(quality)
        return r, g, b
    end
    if GetItemQualityColor ~= nil then
        local r, g, b = GetItemQualityColor(quality)
        return r, g, b
    end
    return nil
end

-- The item's rarity colour as RGB (0 to 1), or nil when unknown. Primary
-- source is the quality C_Item.GetItemInfo reports for the item's data, fed
-- through GetQualityColorRGB, so the tint always matches the client's own
-- rarity palette (Carrot on a Stick = uncommon = green). For items whose
-- client data is not cached yet -- banked gear, a fresh /reload -- the
-- stored link carries the quality in its leading colour escape, either the
-- named form this client family writes (|cnIQ<quality>:) or the raw
-- |cAARRGGBB of older ones, so the tint shows immediately instead of
-- waiting for the data load. Callers keep the plain highlight colour when
-- this returns nil.
local function GetItemQualityColorRGB(itemID)
    if C_Item ~= nil and C_Item.GetItemInfo ~= nil then
        local _, _, quality = C_Item.GetItemInfo(itemID)
        if quality ~= nil then
            local r, g, b = GetQualityColorRGB(quality)
            if r ~= nil then
                return r, g, b
            end
        end
    end
    local entry = GetItemEntry(itemID)
    local link = entry ~= nil and entry.link or nil
    if link ~= nil then
        -- This client family names the quality in the escape; the quality
        -- feeds the same API lookup as the live path above.
        local namedQuality = string.match(link, "^|cnIQ(%d+):")
        if namedQuality ~= nil then
            local r, g, b = GetQualityColorRGB(tonumber(namedQuality))
            if r ~= nil then
                return r, g, b
            end
        end
        -- Older families bake the RGB into the escape; the first two hex
        -- digits are the alpha byte, always ff.
        local hex = string.match(link, "^|c%x%x(%x%x%x%x%x%x)")
        if hex ~= nil then
            return tonumber(string.sub(hex, 1, 2), 16) / 255,
                tonumber(string.sub(hex, 3, 4), 16) / 255,
                tonumber(string.sub(hex, 5, 6), 16) / 255
        end
    end
    return nil
end

local function GetZoneDisplayName(mapID)
    -- Special cases resolve by their registry name: they are not cache
    -- entries, so the cache lookup below would fall through to the bare
    -- "Zone <id>" placeholder.
    local specialCases = DressForTheOccasion.SPECIAL_ZONE_CASES
    local specialCase = specialCases ~= nil and specialCases[mapID] or nil
    if specialCase ~= nil then
        return specialCase.name
    end
    local config = DressForTheOccasionDB
    local name = nil
    if config ~= nil and config.zoneCache ~= nil then
        name = config.zoneCache[mapID]
    end
    if name ~= nil then
        return name
    end
    return "Zone " .. mapID
end

local function GetItemZoneCount(itemID)
    local entry = GetItemEntry(itemID)
    if entry == nil or entry.zones == nil then
        return 0
    end
    local count = 0
    for _ in pairs(entry.zones) do
        count = count + 1
    end
    return count
end

-- Assigned zone map IDs for one item, sorted alphabetically by cached name.
local function GetSortedZonesForItem(itemID)
    local entry = GetItemEntry(itemID)
    local mapIDs = {}
    if entry == nil or entry.zones == nil then
        return mapIDs
    end
    for mapID in pairs(entry.zones) do
        table.insert(mapIDs, mapID)
    end
    table.sort(mapIDs, function(left, right)
        local leftName = GetZoneDisplayName(left)
        local rightName = GetZoneDisplayName(right)
        if leftName == rightName then
            return left < right
        end
        return leftName < rightName
    end)
    return mapIDs
end

-- All cached zones as an alphabetically sorted list, deduplicated by name
-- (phased duplicates keep the lowest map ID, matching the world map's rule).
local function GetSortedZoneList()
    local config = DressForTheOccasionDB
    local cache = config ~= nil and config.zoneCache or nil
    local zones = {}
    if cache == nil then
        return zones
    end
    local lowestByName = {}
    for mapID, name in pairs(cache) do
        local existing = lowestByName[name]
        if existing == nil or mapID < existing then
            lowestByName[name] = mapID
        end
    end
    for name, mapID in pairs(lowestByName) do
        table.insert(zones, { mapID = mapID, name = name })
    end
    table.sort(zones, function(left, right)
        if left.name == right.name then
            return left.mapID < right.mapID
        end
        return left.name < right.name
    end)
    return zones
end

local function GetSortedItemIDs()
    local config = DressForTheOccasionDB
    local itemIDs = {}
    if config == nil or config.items == nil then
        return itemIDs
    end
    for itemID in pairs(config.items) do
        table.insert(itemIDs, itemID)
    end
    table.sort(itemIDs, function(left, right)
        local leftName = GetItemPlainName(left)
        local rightName = GetItemPlainName(right)
        if leftName == rightName then
            return left < right
        end
        return leftName < rightName
    end)
    return itemIDs
end

-- Does one item match the filter box: substring match on the plain name or
-- the raw ID, case-insensitive.
local function MatchesFilter(itemID, filter)
    if filter == nil or filter == "" then
        return true
    end
    local name = string.lower(GetItemPlainName(itemID))
    local idText = string.lower(tostring(itemID))
    return string.find(name, filter, 1, true) ~= nil
        or string.find(idText, filter, 1, true) ~= nil
end

-- Expansion is transient panel state, backed by the session-local
-- expandedItems table: it is never written to the config.
local function IsItemExpanded(itemID)
    return expandedItems[itemID] == true
end

local function SetItemExpanded(itemID, expanded)
    -- nil (absent key) means collapsed.
    expandedItems[itemID] = expanded == true and true or nil
end

-- Collapse every row: runs when the panel opens and after a replace import,
-- so the list always starts from a clean slate.
local function CollapseAllItems()
    for itemID in pairs(expandedItems) do
        expandedItems[itemID] = nil
    end
end

-- Ask the client for an unseen item's data (icon); the row shows the icon on
-- a later relayout once the load resolves. Each ID is requested at most once
-- per session.
local function RequestItemData(itemID)
    if not isInWorld or requestedItemData[itemID]
        or C_Item == nil or C_Item.RequestLoadItemDataByID == nil then
        return
    end
    requestedItemData[itemID] = true
    C_Item.RequestLoadItemDataByID(itemID)
end

-- ---------------------------------------------------------------------------
-- Item list rows
-- ---------------------------------------------------------------------------

-- One row per item: chevron, icon, name with an assigned-zone count badge.
-- The whole row is a button that toggles the item's expansion.
local function EnsureItemRow(itemID)
    if itemRows[itemID] ~= nil then
        return itemRows[itemID]
    end

    local row = CreateFrame("Button", nil, listContent)
    row:SetHeight(ROW_HEIGHT)

    local chevron = row:CreateTexture(nil, "ARTWORK")
    chevron:SetSize(14, 14)
    chevron:SetAtlas("bag-arrow")
    chevron:SetPoint("LEFT", row, "LEFT", 4, 0)
    row.chevron = chevron

    local icon = row:CreateTexture(nil, "ARTWORK")
    icon:SetSize(16, 16)
    icon:SetPoint("LEFT", chevron, "RIGHT", 4, 0)
    row.icon = icon

    local name = row:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
    name:SetJustifyH("LEFT")
    name:SetPoint("LEFT", icon, "RIGHT", 6, 0)
    name:SetPoint("RIGHT", row, "RIGHT", -4, 0)
    row.nameText = name

    row:SetScript("OnClick", function()
        SetItemExpanded(itemID, not IsItemExpanded(itemID))
        RelayoutList()
    end)
    AddTooltipHandler(row, function()
        local lines = { "Item ID: " .. itemID }
        local count = GetItemZoneCount(itemID)
        if count == 0 then
            table.insert(lines, "No zones assigned yet.")
        else
            local zoneNames = {}
            for _, mapID in ipairs(GetSortedZonesForItem(itemID)) do
                table.insert(zoneNames, GetZoneDisplayName(mapID))
            end
            table.insert(lines, "Zones: " .. table.concat(zoneNames, ", "))
        end
        table.insert(lines, "Click to expand or collapse.")
        return lines
    end, function()
        -- The extra RGB return tints the tooltip title with the item's
        -- rarity colour; a nil tint falls back to the plain white title.
        return GetItemPlainName(itemID), GetItemQualityColorRGB(itemID)
    end)

    itemRows[itemID] = row
    return row
end

-- One row per assigned zone: the zone's name and an X remove button.
local function EnsureZoneRow(itemID, mapID)
    if zoneRows[itemID] == nil then
        zoneRows[itemID] = {}
    end
    if zoneRows[itemID][mapID] ~= nil then
        return zoneRows[itemID][mapID]
    end

    local row = CreateFrame("Frame", nil, listContent)
    row:SetHeight(ZONE_ROW_HEIGHT)

    local name = row:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    name:SetJustifyH("LEFT")
    name:SetPoint("LEFT", row, "LEFT", 34, 0)
    name:SetPoint("RIGHT", row, "RIGHT", -26, 0)
    row.nameText = name

    local removeButton = CreateFrame("Button", nil, row)
    removeButton:SetSize(16, 16)
    removeButton:SetPoint("RIGHT", row, "RIGHT", -6, 0)
    removeButton:SetNormalFontObject("GameFontHighlightSmall")
    removeButton:SetText("X")
    removeButton:SetScript("OnClick", function()
        local entry = GetItemEntry(itemID)
        if entry ~= nil then
            entry.zones[mapID] = nil
        end
        RelayoutList()
    end)
    AddTooltipHandler(removeButton, function()
        return { "Remove this zone assignment from "
            .. GetItemPlainName(itemID) .. "." }
    end, function()
        return GetZoneDisplayName(mapID)
    end)

    zoneRows[itemID][mapID] = row
    return row
end

-- One row per item with the button that opens the zone picker.
local function EnsureAddZoneRow(itemID)
    if addZoneRows[itemID] ~= nil then
        return addZoneRows[itemID]
    end

    local row = CreateFrame("Frame", nil, listContent)
    row:SetHeight(ADD_ROW_HEIGHT)

    local button = CreateFrame("Button", nil, row, "UIPanelButtonTemplate")
    button:SetSize(110, 18)
    button:SetPoint("LEFT", row, "LEFT", 34, 0)
    button:SetText("Add zone...")
    button:SetScript("OnClick", function()
        OpenZonePicker(itemID)
    end)
    AddTooltipHandler(button, function()
        return { "Pick a zone from the full zone list; "
            .. GetItemPlainName(itemID) .. " will be reminded there." }
    end, function()
        return GetItemPlainName(itemID)
    end)

    addZoneRows[itemID] = row
    return row
end

-- Create rows for everything the current config can show. Called on panel
-- show, so gear scanned while the panel was closed appears on the next open.
local function EnsureRowsForCurrentState()
    for _, itemID in ipairs(GetSortedItemIDs()) do
        EnsureItemRow(itemID)
    end
end

local function GetFilterText()
    if filterBox == nil then
        return ""
    end
    local text = filterBox:GetText() or ""
    return string.lower(string.gsub(text, "^%s+", ""))
end

-- Position every row from the top: item rows in alphabetical order, and
-- under each expanded item its assigned zones alphabetically plus the
-- add-zone row. Rows that do not show are hidden. Runs on every state
-- change (expand, assign, remove, filter); at addon scale a full pass is
-- trivial.
function RelayoutList()
    if panelFrame == nil or not panelFrame:IsShown() then
        return
    end

    local filter = GetFilterText()
    local filterActive = filter ~= ""
    local width = listContent:GetWidth() or 550
    local y = 0
    local visibleRows = 0

    local function Place(row, visible, height)
        if not visible then
            row:Hide()
            return false
        end
        row:ClearAllPoints()
        row:SetPoint("TOPLEFT", listContent, "TOPLEFT", 0, -y)
        row:SetWidth(width)
        row:Show()
        y = y + height
        visibleRows = visibleRows + 1
        return true
    end

    local function ApplyIcon(row, itemID)
        local iconFileID = nil
        if C_Item ~= nil and C_Item.GetItemIconByID ~= nil then
            iconFileID = C_Item.GetItemIconByID(itemID)
        end
        if iconFileID ~= nil and iconFileID > 0 then
            row.icon:SetTexture(iconFileID)
            row.icon:Show()
        else
            row.icon:Hide()
            RequestItemData(itemID)
        end
    end

    for _, itemID in ipairs(GetSortedItemIDs()) do
        local row = EnsureItemRow(itemID)
        local count = GetItemZoneCount(itemID)
        local badge = count > 0 and (" (" .. count .. ")") or ""
        row.nameText:SetText(GetItemPlainName(itemID) .. badge)
        -- Rarity tint over the whole line (name and count badge alike). When
        -- the quality is unknown yet the font object's own white stays, the
        -- same look as before this tint existed.
        local qualityR, qualityG, qualityB = GetItemQualityColorRGB(itemID)
        if qualityR ~= nil then
            row.nameText:SetTextColor(qualityR, qualityG, qualityB)
        else
            row.nameText:SetTextColor(1, 1, 1)
        end
        ApplyIcon(row, itemID)
        local expanded = IsItemExpanded(itemID)
        row.chevron:SetRotation(expanded and math.pi / 2 or -math.pi)

        local placed = Place(row, MatchesFilter(itemID, filter), ROW_HEIGHT)
        local assignedZones = {}
        if placed and expanded then
            for _, mapID in ipairs(GetSortedZonesForItem(itemID)) do
                assignedZones[mapID] = true
                local zoneRow = EnsureZoneRow(itemID, mapID)
                zoneRow.nameText:SetText(GetZoneDisplayName(mapID))
                Place(zoneRow, true, ZONE_ROW_HEIGHT)
            end
            Place(EnsureAddZoneRow(itemID), true, ADD_ROW_HEIGHT)
        end
        -- Zone and add-zone rows keep their old position once they drop out
        -- of the layout (assignment removed, item collapsed or filtered
        -- away); hide them here so this pass stays the single source of
        -- truth for what is on screen.
        for mapID, zoneRow in pairs(zoneRows[itemID] or {}) do
            if not assignedZones[mapID] then
                zoneRow:Hide()
            end
        end
        if not (placed and expanded) then
            local addRow = addZoneRows[itemID]
            if addRow ~= nil then
                addRow:Hide()
            end
        end
    end

    -- Items pruned from the config (the scan drops entries the current
    -- rules no longer admit) must not leave ghost rows behind: hide their
    -- pooled frames so the layout stays the single source of truth.
    for itemID, row in pairs(itemRows) do
        if GetItemEntry(itemID) == nil then
            row:Hide()
            for _, zoneRow in pairs(zoneRows[itemID] or {}) do
                zoneRow:Hide()
            end
            local addRow = addZoneRows[itemID]
            if addRow ~= nil then
                addRow:Hide()
            end
        end
    end

    -- Empty states: nothing scanned yet, or a filter that matches nothing.
    if visibleRows == 0 then
        if filterActive then
            emptyHint:SetText("No items match the filter.")
        else
            emptyHint:SetText("No usable gear seen yet - loot or equip"
                .. " something and it will appear here.")
        end
        emptyHint:SetPoint("TOPLEFT", listContent, "TOPLEFT", 4, -2)
        emptyHint:Show()
        listContent:SetHeight(24)
    else
        emptyHint:Hide()
        -- Keep the scroll extent honest even when nothing shows.
        listContent:SetHeight(math.max(y, 1))
    end
end

-- ---------------------------------------------------------------------------
-- Header controls
-- ---------------------------------------------------------------------------

-- The static parts above the list: a filter box and a manual rescan
-- button, plus the import/export opener.
local function BuildHeaderControls(frame)
    local primer = frame:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
    primer:SetPoint("TOPLEFT", frame, "TOPLEFT", 14, -34)
    primer:SetJustifyH("LEFT")
    primer:SetText("Expand an item to assign the zones it should be worn in.")

    local filterLabel = frame:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    filterLabel:SetPoint("TOPLEFT", frame, "TOPLEFT", 14, -56)
    filterLabel:SetText("Filter:")

    -- Backdrops only exist on frames carrying the BackdropTemplate mixin on
    -- this client family; a plain frame has no SetBackdrop to call.
    filterBox = CreateFrame("EditBox", nil, frame, "BackdropTemplate")
    filterBox:SetSize(200, 26)
    filterBox:SetPoint("LEFT", filterLabel, "RIGHT", 6, 0)
    -- A bare EditBox has no font object on this client family: typed text
    -- renders as nothing while the hint FontString (own font) still shows.
    filterBox:SetFontObject("ChatFontNormal")
    filterBox:SetAutoFocus(false)
    filterBox:SetMaxLetters(40)
    -- Text insets keep typed text off the box's border art: an inset-less
    -- edit box draws text at the very edge, overlapping the 12px border.
    filterBox:SetTextInsets(10, 8, 5, 5)
    filterBox:SetBackdrop({
        bgFile = "Interface\\Tooltips\\UI-Tooltip-Background",
        edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border",
        tile = true, tileSize = 16, edgeSize = 12,
        insets = { left = 2, right = 2, top = 2, bottom = 2 },
    })
    filterBox:SetBackdropColor(0, 0, 0, 0.9)
    local filterHint = filterBox:CreateFontString(nil, "OVERLAY",
        "GameFontDisable")
    filterHint:SetPoint("LEFT", filterBox, "LEFT", 10, 0)
    filterHint:SetText("item name or ID")
    filterBox:SetScript("OnTextChanged", function(self)
        local text = self:GetText() or ""
        filterHint:SetShown(text == "")
        RelayoutList()
    end)
    filterBox:SetScript("OnEscapePressed", function(self)
        self:ClearFocus()
    end)
    AddFocusRing(filterBox, filterBox)

    local rescanButton = CreateFrame("Button", nil, frame,
        "UIPanelButtonTemplate")
    rescanButton:SetSize(80, 20)
    rescanButton:SetText("Rescan")
    rescanButton:SetPoint("TOPRIGHT", frame, "TOPRIGHT", -16, -54)
    rescanButton:SetScript("OnClick", function()
        if DressForTheOccasion.ScanGear ~= nil then
            DressForTheOccasion.ScanGear()
        end
        EnsureRowsForCurrentState()
        RelayoutList()
    end)
    AddTooltipHandler(rescanButton, function()
        return { "Scan your bags and worn equipment now; new usable gear"
            .. " joins the list." }
    end, function()
        return "Rescan"
    end)

    local importExportButton = CreateFrame("Button", nil, frame,
        "UIPanelButtonTemplate")
    importExportButton:SetSize(110, 20)
    importExportButton:SetText("Import / Export")
    importExportButton:SetPoint("RIGHT", rescanButton, "LEFT", -8, 0)
    importExportButton:SetScript("OnClick", function()
        OpenImportExport()
    end)
    AddTooltipHandler(importExportButton, function()
        return { "Back up this configuration as a shareable string, or"
            .. " import one: items and their zone assignments." }
    end, function()
        return "Import / Export"
    end)
end

-- ---------------------------------------------------------------------------
-- Zone picker
-- ---------------------------------------------------------------------------

local UpdatePickerAddButton
local RebuildPickerRows

local function UpdatePickerHighlights()
    for mapID, row in pairs(pickerRows) do
        row.selTexture:SetShown(mapID == pickerSelectedMapID)
    end
end

local function EnsurePickerRow(mapID)
    if pickerRows[mapID] ~= nil then
        return pickerRows[mapID]
    end

    local row = CreateFrame("Button", nil, pickerScrollContent)
    row:SetHeight(ZONE_ROW_HEIGHT)

    local selection = row:CreateTexture(nil, "BACKGROUND")
    selection:SetColorTexture(0.95, 0.8, 0.3, 0.28)
    selection:SetAllPoints()
    row.selTexture = selection

    local name = row:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
    name:SetJustifyH("LEFT")
    name:SetPoint("LEFT", row, "LEFT", 6, 0)
    name:SetPoint("RIGHT", row, "RIGHT", -6, 0)
    row.nameText = name

    row:SetScript("OnClick", function()
        local entry = GetItemEntry(pickerItemID)
        if entry ~= nil and entry.zones[mapID] then
            return
        end
        pickerSelectedMapID = mapID
        UpdatePickerHighlights()
        UpdatePickerAddButton()
    end)
    AddTooltipHandler(row, function()
        local lines = {}
        local specialCases = DressForTheOccasion.SPECIAL_ZONE_CASES
        local specialCase = specialCases ~= nil and specialCases[mapID] or nil
        if specialCase ~= nil then
            table.insert(lines, specialCase.description)
        end
        -- Seeded synthetic ids and the special-case ids carry no meaning
        -- for a player; only real uiMapIDs are worth showing.
        local syntheticBase = DressForTheOccasion.SYNTHETIC_ZONE_ID_BASE
        local specialBase = DressForTheOccasion.SPECIAL_ZONE_ID_BASE
        if specialCase == nil
            and mapID < (specialBase or syntheticBase or math.huge) then
            table.insert(lines, "Zone ID: " .. mapID)
        end
        local entry = GetItemEntry(pickerItemID)
        if entry ~= nil and entry.zones[mapID] then
            table.insert(lines, "Already assigned to this item.")
        else
            table.insert(lines, "Click to select, then press Add zone.")
        end
        return lines
    end, function()
        return GetZoneDisplayName(mapID)
    end)

    pickerRows[mapID] = row
    return row
end

-- Position every picker row: the special-case options pinned above the
-- full alphabetical zone list, all narrowed by the picker's filter box,
-- with already-assigned rows dimmed.
function RebuildPickerRows()
    if pickerFrame == nil or not pickerFrame:IsShown() then
        return
    end

    local filterText = pickerFilterBox:GetText() or ""
    local filter = string.lower(string.gsub(filterText, "^%s+", ""))
    local zones = GetSortedZoneList()
    local width = pickerScrollContent:GetWidth() or 290
    local y = 0
    local rowCount = 0

    local function PlaceRow(mapID, name)
        local matches = filter == ""
            or string.find(string.lower(name), filter, 1, true) ~= nil
            or string.find(tostring(mapID), filter, 1, true) ~= nil
        if not matches then
            local row = pickerRows[mapID]
            if row ~= nil then
                row:Hide()
            end
            return
        end
        local row = EnsurePickerRow(mapID)
        row:ClearAllPoints()
        row:SetPoint("TOPLEFT", pickerScrollContent, "TOPLEFT", 0, -y)
        row:SetWidth(width)
        row.nameText:SetText(name)
        local entry = GetItemEntry(pickerItemID)
        local assigned = entry ~= nil and entry.zones[mapID] == true
        row.nameText
            :SetFontObject(assigned and "GameFontDisable"
                or "GameFontHighlight")
        row.selTexture:SetShown(mapID == pickerSelectedMapID)
        row:Show()
        y = y + ZONE_ROW_HEIGHT
        rowCount = rowCount + 1
    end

    -- The special cases pin above the alphabetical list: they are
    -- conditions rather than places, and the top slot is where the odd
    -- one out belongs. They filter like any row.
    local specialCases = DressForTheOccasion.SPECIAL_ZONE_CASES
    if specialCases ~= nil then
        local specialIDs = {}
        for zoneID in pairs(specialCases) do
            table.insert(specialIDs, zoneID)
        end
        table.sort(specialIDs)
        for _, zoneID in ipairs(specialIDs) do
            PlaceRow(zoneID, specialCases[zoneID].name)
        end
    end

    for _, zone in ipairs(zones) do
        PlaceRow(zone.mapID, zone.name)
    end

    if rowCount == 0 then
        -- Nothing matched. With an empty filter that means the cache is
        -- still empty (the pinned special cases would have shown
        -- otherwise); with a filter it is a filter miss.
        if filter == "" then
            pickerEmptyHint
                :SetText("No zones cached yet - try again in a few seconds.")
        else
            pickerEmptyHint:SetText("No zones match the filter.")
        end
        pickerEmptyHint:SetPoint("TOPLEFT", pickerScrollContent, "TOPLEFT",
            6, -2)
        pickerEmptyHint:Show()
        pickerScrollContent:SetHeight(24)
    else
        pickerEmptyHint:Hide()
        pickerScrollContent:SetHeight(math.max(y, 1))
    end
end

function UpdatePickerAddButton()
    if pickerAddButton == nil then
        return
    end
    if pickerSelectedMapID == nil then
        pickerAddButton:Disable()
    else
        pickerAddButton:Enable()
    end
end

local function BuildZonePicker()
    -- Backdrops only exist on frames carrying the BackdropTemplate mixin on
    -- this client family; a plain frame has no SetBackdrop to call.
    local frame = CreateFrame("Frame", "DressForTheOccasionZonePicker",
        UIParent, "BackdropTemplate")
    frame:SetSize(360, 440)
    frame:SetPoint("CENTER")
    -- Solid opaque interior (see CONFIG_UI_BACKDROP_COLOR): the old
    -- DialogBox background texture carries baked-in alpha.
    frame:SetBackdrop({
        bgFile = "Interface\\Buttons\\WHITE8X8",
        edgeFile = "Interface\\DialogFrame\\UI-DialogBox-Border",
        edgeSize = 32,
        insets = { left = 8, right = 8, top = 8, bottom = 8 },
    })
    frame:SetBackdropColor(unpack(CONFIG_UI_BACKDROP_COLOR))
    frame:SetAlpha(CONFIG_UI_ALPHA)
    -- Above the panel so the picker floats over it while open.
    frame:SetFrameStrata("FULLSCREEN_DIALOG")
    frame:SetToplevel(true)
    frame:SetClampedToScreen(true)
    frame:EnableMouse(true)
    -- Escape closes the picker, like any Blizzard dialog.
    tinsert(UISpecialFrames, "DressForTheOccasionZonePicker")

    local title = frame:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    title:SetPoint("TOP", frame, "TOP", 0, -16)
    title:SetJustifyH("CENTER")
    pickerTitle = title

    local closeButton = CreateFrame("Button", nil, frame,
        "UIPanelCloseButton")
    closeButton:SetPoint("TOPRIGHT", frame, "TOPRIGHT", -6, -6)

    local filterLabel = frame:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    filterLabel:SetPoint("TOPLEFT", frame, "TOPLEFT", 16, -38)
    filterLabel:SetText("Filter:")

    pickerFilterBox = CreateFrame("EditBox", nil, frame, "BackdropTemplate")
    pickerFilterBox:SetSize(200, 26)
    pickerFilterBox:SetPoint("LEFT", filterLabel, "RIGHT", 6, 0)
    -- Same bare-EditBox font rule as the panel filter box.
    pickerFilterBox:SetFontObject("ChatFontNormal")
    pickerFilterBox:SetAutoFocus(false)
    pickerFilterBox:SetMaxLetters(40)
    -- Text insets keep typed text off the box's border art: an inset-less
    -- edit box draws text at the very edge, overlapping the 12px border.
    pickerFilterBox:SetTextInsets(10, 8, 5, 5)
    pickerFilterBox:SetBackdrop({
        bgFile = "Interface\\Tooltips\\UI-Tooltip-Background",
        edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border",
        tile = true, tileSize = 16, edgeSize = 12,
        insets = { left = 2, right = 2, top = 2, bottom = 2 },
    })
    pickerFilterBox:SetBackdropColor(0, 0, 0, 0.9)
    local filterHint = pickerFilterBox:CreateFontString(nil, "OVERLAY",
        "GameFontDisable")
    filterHint:SetPoint("LEFT", pickerFilterBox, "LEFT", 10, 0)
    filterHint:SetText("zone name or ID")
    pickerFilterBox:SetScript("OnTextChanged", function(self)
        local text = self:GetText() or ""
        filterHint:SetShown(text == "")
        RebuildPickerRows()
    end)
    pickerFilterBox:SetScript("OnEscapePressed", function(self)
        self:ClearFocus()
    end)
    AddFocusRing(pickerFilterBox, pickerFilterBox)

    local scroll = CreateFrame("ScrollFrame", nil, frame,
        "UIPanelScrollFrameTemplate")
    scroll:SetPoint("TOPLEFT", frame, "TOPLEFT", 16, -66)
    -- The scrollbar draws inside the scroll frame's right edge, so the right
    -- inset must sit past the dialog border art (a 32px edge reaches 24px
    -- inside), same as the panel's list; at -16 the scrollbar straddles the
    -- frame's border.
    scroll:SetPoint("BOTTOMRIGHT", frame, "BOTTOMRIGHT", -34, 44)

    -- 20px narrower than the scroll frame so rows clear the scrollbar lane,
    -- mirroring the panel's list (550 content in a 570 frame).
    pickerScrollContent = CreateFrame("Frame", nil, scroll)
    pickerScrollContent:SetSize(290, 1)
    scroll:SetScrollChild(pickerScrollContent)

    pickerEmptyHint = pickerScrollContent:CreateFontString(nil, "OVERLAY",
        "GameFontDisable")
    pickerEmptyHint:SetJustifyH("LEFT")

    local addButton = CreateFrame("Button", nil, frame,
        "UIPanelButtonTemplate")
    addButton:SetSize(110, 22)
    addButton:SetText("Add zone")
    addButton:SetPoint("BOTTOMLEFT", frame, "BOTTOMLEFT", 16, 14)
    addButton:SetScript("OnClick", function()
        if pickerItemID == nil or pickerSelectedMapID == nil then
            return
        end
        local entry = GetItemEntry(pickerItemID)
        if entry ~= nil then
            entry.zones[pickerSelectedMapID] = true
        end
        pickerItemID = nil
        pickerSelectedMapID = nil
        frame:Hide()
        RelayoutList()
    end)
    AddTooltipHandler(addButton, function()
        if pickerSelectedMapID == nil then
            return { "Select a zone from the list first." }
        end
        return { "Assign " .. GetZoneDisplayName(pickerSelectedMapID)
            .. " to " .. GetItemPlainName(pickerItemID) .. "." }
    end, function()
        return "Add zone"
    end)
    pickerAddButton = addButton

    pickerFrame = frame
end

-- Open the picker for one item. Retargeting is fine: the picker is a
-- singleton and re-prepares itself for the new target each time.
function OpenZonePicker(itemID)
    if pickerFrame == nil then
        BuildZonePicker()
    end
    pickerItemID = itemID
    pickerSelectedMapID = nil
    pickerTitle:SetText("Add a zone for " .. GetItemPlainName(itemID))
    pickerFilterBox:SetText("")
    UpdatePickerAddButton()
    pickerFrame:Show()
    RebuildPickerRows()
end

-- ---------------------------------------------------------------------------
-- Import / export window
-- ---------------------------------------------------------------------------

local importExportFrame = nil
local exportBox = nil
local exportScroll = nil
local importBox = nil
local importScroll = nil
local importExportStatus = nil

-- Rendered line pitch for the multi-line boxes' font; the edit boxes grow
-- with their content so the scroll frames scroll instead of clipping.
local MULTILINE_LINE_HEIGHT = 16

-- Fallback line count for clients without EditBox:GetNumLines: hard
-- newlines plus a worst-case wrap estimate at a deliberately low 60
-- characters per line, so the box errs on the tall side.
local function CountEditBoxLines(box, text)
    if box.GetNumLines ~= nil then
        return box:GetNumLines()
    end
    local lines = 1
    for _ in string.gmatch(text or "", "\n") do
        lines = lines + 1
    end
    for run in string.gmatch(text or "", "[^\n]+") do
        lines = lines + math.floor(#run / 60)
    end
    return lines
end

local function RefreshMultilineHeight(box, scroll)
    local lines = CountEditBoxLines(box, box:GetText())
    box:SetHeight(math.max(lines * MULTILINE_LINE_HEIGHT + 8, 40))
    scroll:UpdateScrollChildRect()
end

local function SetImportExportStatus(text, succeeded)
    importExportStatus:SetText(text)
    if succeeded then
        importExportStatus:SetTextColor(0.65, 1, 0.65)
    else
        importExportStatus:SetTextColor(1, 0.45, 0.45)
    end
end

-- One recessed multi-line text area: a scroll frame carrying the backdrop
-- (a backdrop on the edit box itself would scroll away with the text) and
-- a bare edit box inside it. hint shows as ghost text while the box is
-- empty; onFocusGained (optional) runs when the box takes input focus.
local function MakeMultilineBox(scroll, width, hint, onFocusGained)
    local box = CreateFrame("EditBox", nil, scroll)
    box:SetMultiLine(true)
    -- A bare EditBox has no font object on this client family: typed text
    -- renders as nothing. GameFontHighlightSmall keeps long strings dense.
    box:SetFontObject("GameFontHighlightSmall")
    box:SetAutoFocus(false)
    -- Insets keep the text off the scroll frame's border art.
    box:SetTextInsets(8, 8, 6, 6)
    -- 20px narrower than the scroll frame so text clears the scrollbar
    -- lane, mirroring the panel's list.
    box:SetWidth(width)
    box:SetHeight(40)
    if hint ~= nil then
        local hintLabel = box:CreateFontString(nil, "OVERLAY",
            "GameFontDisable")
        hintLabel:SetPoint("TOPLEFT", box, "TOPLEFT", 8, -6)
        hintLabel:SetJustifyH("LEFT")
        hintLabel:SetText(hint)
        box.hintLabel = hintLabel
    end
    box:SetScript("OnTextChanged", function(self)
        if self.hintLabel ~= nil then
            self.hintLabel:SetShown(self:GetText() == "")
        end
        RefreshMultilineHeight(self, scroll)
    end)
    box:SetScript("OnEscapePressed", function(self)
        self:ClearFocus()
    end)
    -- The focus ring marks which field receives typing (see AddFocusRing).
    -- Clicking anywhere in the recessed field -- not just the edit box
    -- itself, which is shorter than the field while its text is short --
    -- focuses the box. HasFocus-guarded so a click inside an already
    -- focused box just places the caret instead of re-firing the focus
    -- gained script (which re-runs the export box's select-all).
    AddFocusRing(box, scroll, onFocusGained)
    scroll:SetScript("OnMouseDown", function()
        if not box:HasFocus() then
            box:SetFocus()
        end
    end)
    scroll:SetScrollChild(box)
    return box
end

local function BuildImportExportWindow()
    -- Backdrops only exist on frames carrying the BackdropTemplate mixin on
    -- this client family; a plain frame has no SetBackdrop to call.
    local frame = CreateFrame("Frame", "DressForTheOccasionImportExport",
        UIParent, "BackdropTemplate")
    frame:SetSize(500, 426)
    frame:SetPoint("CENTER")
    -- Solid opaque interior (see CONFIG_UI_BACKDROP_COLOR), like the panel
    -- and the picker.
    frame:SetBackdrop({
        bgFile = "Interface\\Buttons\\WHITE8X8",
        edgeFile = "Interface\\DialogFrame\\UI-DialogBox-Border",
        edgeSize = 32,
        insets = { left = 8, right = 8, top = 8, bottom = 8 },
    })
    frame:SetBackdropColor(unpack(CONFIG_UI_BACKDROP_COLOR))
    frame:SetAlpha(CONFIG_UI_ALPHA)
    -- Above the panel so the window floats over it while open.
    frame:SetFrameStrata("FULLSCREEN_DIALOG")
    frame:SetToplevel(true)
    frame:SetClampedToScreen(true)
    frame:EnableMouse(true)
    -- Escape closes the window, like any Blizzard dialog.
    tinsert(UISpecialFrames, "DressForTheOccasionImportExport")

    local title = frame:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    title:SetPoint("TOP", frame, "TOP", 0, -16)
    title:SetJustifyH("CENTER")
    title:SetText("Import / Export")

    local closeButton = CreateFrame("Button", nil, frame,
        "UIPanelCloseButton")
    closeButton:SetPoint("TOPRIGHT", frame, "TOPRIGHT", -6, -6)

    local exportLabel = frame:CreateFontString(nil, "OVERLAY",
        "GameFontNormal")
    exportLabel:SetPoint("TOPLEFT", frame, "TOPLEFT", 16, -38)
    exportLabel:SetText("Export:")

    exportScroll = CreateFrame("ScrollFrame", nil, frame,
        "UIPanelScrollFrameTemplate, BackdropTemplate")
    exportScroll:SetPoint("TOPLEFT", frame, "TOPLEFT", 16, -56)
    exportScroll:SetPoint("RIGHT", frame, "RIGHT", -34, 0)
    exportScroll:SetHeight(120)
    -- The scrollbar draws inside the scroll frame's right edge, so the
    -- right inset sits past the dialog border art, same as the other lists.
    exportScroll:SetBackdrop({
        bgFile = "Interface\\Tooltips\\UI-Tooltip-Background",
        edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border",
        tile = true, tileSize = 16, edgeSize = 12,
        insets = { left = 2, right = 2, top = 2, bottom = 2 },
    })
    exportScroll:SetBackdropColor(0, 0, 0, 0.9)
    -- Selecting the whole string on focus is the copy flow: WoW addons
    -- have no clipboard-write API, so Ctrl+C in a focused edit box is the
    -- copy.
    exportBox = MakeMultilineBox(exportScroll, 430,
        "nothing configured yet!", function(self)
            self:HighlightText()
        end)

    local importLabel = frame:CreateFontString(nil, "OVERLAY",
        "GameFontNormal")
    importLabel:SetPoint("TOPLEFT", exportScroll, "BOTTOMLEFT", 0, -12)
    importLabel:SetText("Import:")

    importScroll = CreateFrame("ScrollFrame", nil, frame,
        "UIPanelScrollFrameTemplate, BackdropTemplate")
    importScroll:SetPoint("TOPLEFT", importLabel, "BOTTOMLEFT", 0, -8)
    importScroll:SetPoint("RIGHT", frame, "RIGHT", -34, 0)
    importScroll:SetHeight(120)
    importScroll:SetBackdrop({
        bgFile = "Interface\\Tooltips\\UI-Tooltip-Background",
        edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border",
        tile = true, tileSize = 16, edgeSize = 12,
        insets = { left = 2, right = 2, top = 2, bottom = 2 },
    })
    importScroll:SetBackdropColor(0, 0, 0, 0.9)
    importBox = MakeMultilineBox(importScroll, 430,
        "paste an export string here")

    local function RunImport(mode)
        local text = importBox:GetText() or ""
        if string.gsub(text, "%s", "") == "" then
            SetImportExportStatus("Paste an export string first.", false)
            return
        end
        if DressForTheOccasion.ImportFromString == nil then
            SetImportExportStatus("Import is not available.", false)
            return
        end
        local ok, message = DressForTheOccasion.ImportFromString(text, mode)
        SetImportExportStatus(message
            or (ok and "Imported." or "Import failed."), ok)
        if ok then
            -- The export only carries assigned items, so a restore would
            -- otherwise leave the list without the character's unassigned
            -- gear until the next scan trigger: rescan right away, exactly
            -- like the Rescan button does.
            if DressForTheOccasion.ScanGear ~= nil then
                DressForTheOccasion.ScanGear()
            end
            -- A restore starts from a clean slate: collapse every row so
            -- the rebuilt list reads as fresh.
            if mode == "replace" then
                CollapseAllItems()
            end
            EnsureRowsForCurrentState()
            RelayoutList()
        end
    end

    local mergeButton = CreateFrame("Button", nil, frame,
        "UIPanelButtonTemplate")
    mergeButton:SetSize(110, 22)
    mergeButton:SetText("Merge import")
    mergeButton:SetPoint("BOTTOMLEFT", frame, "BOTTOMLEFT", 16, 14)
    mergeButton:SetScript("OnClick", function()
        RunImport("merge")
    end)
    AddTooltipHandler(mergeButton, function()
        return { "Add the imported items and zones on top of what is"
            .. " already configured: existing assignments stay." }
    end, function()
        return "Merge import"
    end)

    local replaceButton = CreateFrame("Button", nil, frame,
        "UIPanelButtonTemplate")
    replaceButton:SetSize(110, 22)
    replaceButton:SetText("Replace import")
    replaceButton:SetPoint("LEFT", mergeButton, "RIGHT", 8, 0)
    replaceButton:SetScript("OnClick", function()
        RunImport("replace")
    end)
    AddTooltipHandler(replaceButton, function()
        return { "Wipe the configured item list first, then apply the"
            .. " import exactly: the backup-restore path." }
    end, function()
        return "Replace import"
    end)

    importExportStatus = frame:CreateFontString(nil, "OVERLAY",
        "GameFontHighlight")
    importExportStatus:SetPoint("LEFT", replaceButton, "RIGHT", 12, 0)
    importExportStatus:SetPoint("RIGHT", frame, "RIGHT", -16, 0)
    importExportStatus:SetJustifyH("LEFT")
    importExportStatus:SetJustifyV("MIDDLE")
    importExportStatus:SetText("")

    importExportFrame = frame
end

-- Assigned to the forward-declared local (see the top of the file): the
-- header button's closure captures that local, not this definition site.
function OpenImportExport()
    if importExportFrame == nil then
        BuildImportExportWindow()
    end
    local exportText = nil
    if DressForTheOccasion.BuildExportString ~= nil then
        exportText = DressForTheOccasion.BuildExportString()
    end
    exportBox:SetText(exportText or "")
    RefreshMultilineHeight(exportBox, exportScroll)
    importExportFrame:Show()
    importExportFrame:Raise()
    -- Focus and pre-select: one Ctrl+C copies the whole string.
    exportBox:SetFocus()
    exportBox:HighlightText()
    SetImportExportStatus("", true)
end

-- ---------------------------------------------------------------------------
-- Panel frame
-- ---------------------------------------------------------------------------

local function BuildPanel()
    -- Backdrops only exist on frames carrying the BackdropTemplate mixin on
    -- this client family; a plain frame has no SetBackdrop to call.
    local frame = CreateFrame("Frame", "DressForTheOccasionPanel", UIParent,
        "BackdropTemplate")
    frame:SetSize(620, 520)
    frame:SetPoint("CENTER")
    -- Solid opaque interior (see CONFIG_UI_BACKDROP_COLOR): the old
    -- DialogBox background texture carries baked-in alpha.
    frame:SetBackdrop({
        bgFile = "Interface\\Buttons\\WHITE8X8",
        edgeFile = "Interface\\DialogFrame\\UI-DialogBox-Border",
        edgeSize = 32,
        insets = { left = 8, right = 8, top = 8, bottom = 8 },
    })
    frame:SetBackdropColor(unpack(CONFIG_UI_BACKDROP_COLOR))
    frame:SetAlpha(CONFIG_UI_ALPHA)
    frame:SetFrameStrata("HIGH")
    frame:SetToplevel(true)
    frame:SetClampedToScreen(true)
    frame:EnableMouse(true)
    frame:SetMovable(true)
    frame:RegisterForDrag("LeftButton")
    frame:SetScript("OnDragStart", frame.StartMoving)
    frame:SetScript("OnDragStop", frame.StopMovingOrSizing)
    frame:SetScript("OnShow", function()
        EnsureRowsForCurrentState()
        RelayoutList()
    end)
    -- Escape closes the panel, like any Blizzard dialog.
    tinsert(UISpecialFrames, "DressForTheOccasionPanel")

    local title = frame:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
    title:SetPoint("TOP", frame, "TOP", 0, -14)
    title:SetText("DressForTheOccasion")

    local closeButton = CreateFrame("Button", nil, frame,
        "UIPanelCloseButton")
    closeButton:SetPoint("TOPRIGHT", frame, "TOPRIGHT", -6, -6)

    BuildHeaderControls(frame)

    local scroll = CreateFrame("ScrollFrame", nil, frame,
        "UIPanelScrollFrameTemplate")
    scroll:SetPoint("TOPLEFT", frame, "TOPLEFT", 16, -88)
    scroll:SetPoint("BOTTOMRIGHT", frame, "BOTTOMRIGHT", -34, 14)

    listContent = CreateFrame("Frame", nil, scroll)
    listContent:SetSize(550, 1)
    scroll:SetScrollChild(listContent)

    emptyHint = listContent:CreateFontString(nil, "OVERLAY", "GameFontDisable")
    emptyHint:SetJustifyH("LEFT")

    panelFrame = frame

    EnsureRowsForCurrentState()
end

-- Open/close entry shared with /dfto. The frame toggles instead of only
-- opening so one command serves both.
local function TogglePanel()
    if panelFrame == nil then
        return
    end
    if panelFrame:IsShown() then
        panelFrame:Hide()
    else
        -- A fresh open always starts fully collapsed: expansion is
        -- transient browsing state, never carried between opens. The
        -- relayout applies it, since the row frames kept their previous
        -- open layout while the panel was hidden.
        CollapseAllItems()
        panelFrame:Show()
        RelayoutList()
    end
end

-- SavedVariables are guaranteed loaded when ADDON_LOADED names this addon,
-- and this file's handler runs after DressForTheOccasion.lua's (file load
-- order), so the config exists before the panel reads it.
if DressForTheOccasion ~= nil and DressForTheOccasion.RegisterEvent ~= nil then
    DressForTheOccasion.RegisterEvent("ADDON_LOADED", function(addonName)
        if addonName == "DressForTheOccasion" then
            BuildPanel()
        end
    end)
    -- Item data cannot be requested while the client is still loading, so
    -- the icon cache warm-up waits for the world to be entered.
    DressForTheOccasion.RegisterEvent("PLAYER_LOGIN", function()
        isInWorld = true
        local config = DressForTheOccasionDB
        if config ~= nil and config.items ~= nil then
            for itemID in pairs(config.items) do
                RequestItemData(itemID)
            end
        end
    end)
end

DressForTheOccasion.TogglePanel = TogglePanel
