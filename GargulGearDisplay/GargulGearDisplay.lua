local addonName = ...

---------------------------------------------------------------------------
-- Addon core
---------------------------------------------------------------------------
GargulGearDisplay = GargulGearDisplay or {}
local GGD = GargulGearDisplay
local GL -- set during init

-- Equipment slot mapping from itemEquipLoc to inventory slot IDs
local EQUIP_LOC_TO_SLOTS = {
    INVTYPE_HEAD           = { 1 },
    INVTYPE_NECK           = { 2 },
    INVTYPE_SHOULDER       = { 3 },
    INVTYPE_BODY           = { 4 },
    INVTYPE_CHEST          = { 5 },
    INVTYPE_ROBE           = { 5 },
    INVTYPE_WAIST          = { 6 },
    INVTYPE_LEGS           = { 7 },
    INVTYPE_FEET           = { 8 },
    INVTYPE_WRIST          = { 9 },
    INVTYPE_HAND           = { 10 },
    INVTYPE_FINGER         = { 11, 12 },
    INVTYPE_TRINKET        = { 13, 14 },
    INVTYPE_CLOAK          = { 15 },
    INVTYPE_WEAPON         = { 16, 17 },
    INVTYPE_SHIELD         = { 17 },
    INVTYPE_2HWEAPON       = { 16 },
    INVTYPE_WEAPONMAINHAND = { 16 },
    INVTYPE_WEAPONOFFHAND  = { 17 },
    INVTYPE_HOLDABLE       = { 17 },
    INVTYPE_RANGED         = { 18 },
    INVTYPE_THROWN         = { 18 },
    INVTYPE_RANGEDRIGHT    = { 18 },
    INVTYPE_RELIC          = { 18 },
}

-- Slot ID to readable name
local SLOT_NAMES = {
    [1]  = "Head",
    [2]  = "Neck",
    [3]  = "Shoulder",
    [4]  = "Shirt",
    [5]  = "Chest",
    [6]  = "Waist",
    [7]  = "Legs",
    [8]  = "Feet",
    [9]  = "Wrist",
    [10] = "Hands",
    [11] = "Finger 1",
    [12] = "Finger 2",
    [13] = "Trinket 1",
    [14] = "Trinket 2",
    [15] = "Back",
    [16] = "Main Hand",
    [17] = "Off Hand",
    [18] = "Ranged",
}

-- State
GGD.currentSlots = nil
GGD.inspectQueue = {}
GGD.inspecting = nil
GGD.inspectTimer = nil
GGD.playerGear = {}
GGD.rows = {}
GGD.active = false
GGD.debug = false

---------------------------------------------------------------------------
-- Debug helper
---------------------------------------------------------------------------
local function dbg(msg)
    if GGD.debug then
        DEFAULT_CHAT_FRAME:AddMessage("|cff00ccff[GGD]|r " .. tostring(msg))
    end
end

---------------------------------------------------------------------------
-- Initialization - wait for Gargul to fully bootstrap
---------------------------------------------------------------------------
local initFrame = CreateFrame("Frame")
initFrame:RegisterEvent("ADDON_LOADED")
initFrame:SetScript("OnEvent", function(self, event, loadedAddon)
    if event == "ADDON_LOADED" and loadedAddon == addonName then
        self:UnregisterEvent("ADDON_LOADED")

        GL = _G.Gargul
        if not GL then
            dbg("ERROR: Gargul global not found!")
            return
        end

        -- Gargul might not have fully initialized yet (its _init runs on its own ADDON_LOADED).
        -- Since we depend on Gargul, our ADDON_LOADED fires after Gargul's files are loaded,
        -- but Gargul's bootstrap runs on Gargul's ADDON_LOADED which fires before ours.
        -- Still, let's be safe and wait if needed.
        if not GL._initialized then
            dbg("Gargul not yet initialized, waiting...")
            local waitFrame = CreateFrame("Frame")
            local elapsed = 0
            waitFrame:SetScript("OnUpdate", function(wf, dt)
                elapsed = elapsed + dt
                if GL._initialized then
                    wf:SetScript("OnUpdate", nil)
                    dbg("Gargul now initialized, starting GGD")
                    GGD:Init()
                elseif elapsed > 10 then
                    wf:SetScript("OnUpdate", nil)
                    dbg("ERROR: Timed out waiting for Gargul to initialize")
                end
            end)
        else
            dbg("Gargul is initialized, starting GGD")
            GGD:Init()
        end
    end
end)

---------------------------------------------------------------------------
-- Initialization
---------------------------------------------------------------------------
function GGD:Init()
    self:CreateDisplay()

    -- Register for Gargul custom events
    local ok

    ok = GL.Events:register("GargulGearDisplayRollStarted", "GL.ROLLOFF_STARTED", function()
        dbg("Event: GL.ROLLOFF_STARTED")
        local success, errmsg = pcall(GGD.OnRollStarted, GGD)
        if not success then dbg("ERROR in OnRollStarted: " .. tostring(errmsg)) end
    end)
    dbg("Registered ROLLOFF_STARTED: " .. tostring(ok))

    ok = GL.Events:register("GargulGearDisplayRollAccepted", "GL.ROLLOFF_ROLL_ACCEPTED", function()
        dbg("Event: GL.ROLLOFF_ROLL_ACCEPTED")
        local success, errmsg = pcall(GGD.OnRollAccepted, GGD)
        if not success then dbg("ERROR in OnRollAccepted: " .. tostring(errmsg)) end
    end)
    dbg("Registered ROLLOFF_ROLL_ACCEPTED: " .. tostring(ok))

    ok = GL.Events:register("GargulGearDisplayRollStopped", "GL.ROLLOFF_STOPPED", function()
        dbg("Event: GL.ROLLOFF_STOPPED")
        GGD:OnRollStopped()
    end)
    dbg("Registered ROLLOFF_STOPPED: " .. tostring(ok))

    -- Register for WoW inspect event
    self.inspectFrame = CreateFrame("Frame")
    self.inspectFrame:RegisterEvent("INSPECT_READY")
    self.inspectFrame:SetScript("OnEvent", function(_, event, guid)
        if event == "INSPECT_READY" then
            GGD:OnInspectReady(guid)
        end
    end)

    dbg("GargulGearDisplay initialized")
end

---------------------------------------------------------------------------
-- Equipment slot detection
---------------------------------------------------------------------------
function GGD:GetSlotsForItem(itemLink)
    if not itemLink then return nil end

    local _, _, _, itemEquipLoc = GetItemInfoInstant(itemLink)
    dbg("GetSlotsForItem: equipLoc=" .. tostring(itemEquipLoc) .. " for " .. tostring(itemLink))
    if not itemEquipLoc or itemEquipLoc == "" then return nil end

    return EQUIP_LOC_TO_SLOTS[itemEquipLoc]
end

---------------------------------------------------------------------------
-- Inspect system
---------------------------------------------------------------------------
function GGD:QueueInspect(playerName)
    if self.playerGear[playerName] then return end

    for _, name in ipairs(self.inspectQueue) do
        if name == playerName then return end
    end

    if self.inspecting == playerName then return end

    dbg("Queueing inspect for: " .. tostring(playerName))
    table.insert(self.inspectQueue, playerName)
    self:ProcessInspectQueue()
end

function GGD:ProcessInspectQueue()
    if self.inspecting then return end
    if #self.inspectQueue == 0 then return end

    local playerName = table.remove(self.inspectQueue, 1)
    local unit = self:GetUnitIDForPlayer(playerName)

    if not unit then
        dbg("No unit found for: " .. tostring(playerName) .. " (out of range or not in group)")
        self:SetPlayerGearUnavailable(playerName)
        self:ProcessInspectQueue()
        return
    end

    -- For "player" unit (ourselves), read gear directly without inspect
    if unit == "player" then
        dbg("Reading own gear for: " .. tostring(playerName))
        self.playerGear[playerName] = {}
        if self.currentSlots then
            for _, slotID in ipairs(self.currentSlots) do
                self.playerGear[playerName][slotID] = GetInventoryItemLink("player", slotID)
            end
        end
        self:RefreshDisplay()
        self:ProcessInspectQueue()
        return
    end

    if not CanInspect(unit) then
        dbg("Cannot inspect: " .. tostring(playerName) .. " (unit=" .. unit .. ")")
        self:SetPlayerGearUnavailable(playerName)
        self:ProcessInspectQueue()
        return
    end

    self.inspecting = playerName
    self.inspectUnit = unit
    dbg("Inspecting: " .. tostring(playerName) .. " (unit=" .. unit .. ")")
    NotifyInspect(unit)

    -- Timeout after 3 seconds
    if self.inspectTimer then
        self.inspectTimer:Cancel()
    end
    self.inspectTimer = C_Timer.NewTimer(3, function()
        if GGD.inspecting == playerName then
            dbg("Inspect timeout for: " .. tostring(playerName))
            GGD:SetPlayerGearUnavailable(playerName)
            GGD.inspecting = nil
            GGD.inspectUnit = nil
            GGD:ProcessInspectQueue()
        end
    end)
end

function GGD:OnInspectReady(guid)
    if not self.inspecting then return end
    if not self.active then return end

    local unit = self.inspectUnit
    if not unit then
        self:SetPlayerGearUnavailable(self.inspecting)
        self.inspecting = nil
        self.inspectUnit = nil
        self:ProcessInspectQueue()
        return
    end

    -- Verify the GUID matches
    local unitGUID = UnitGUID(unit)
    if unitGUID ~= guid then
        dbg("GUID mismatch: expected " .. tostring(unitGUID) .. " got " .. tostring(guid))
        return
    end

    local playerName = self.inspecting
    dbg("Inspect ready for: " .. tostring(playerName))
    self.playerGear[playerName] = {}

    if self.currentSlots then
        for _, slotID in ipairs(self.currentSlots) do
            local itemLink = GetInventoryItemLink(unit, slotID)
            self.playerGear[playerName][slotID] = itemLink
            dbg("  Slot " .. slotID .. ": " .. tostring(itemLink or "empty"))
        end
    end

    if self.inspectTimer then
        self.inspectTimer:Cancel()
    end

    ClearInspectPlayer()
    self.inspecting = nil
    self.inspectUnit = nil
    self:RefreshDisplay()
    self:ProcessInspectQueue()
end

function GGD:SetPlayerGearUnavailable(playerName)
    self.playerGear[playerName] = { unavailable = true }
    self:RefreshDisplay()
end

function GGD:GetUnitIDForPlayer(playerName)
    -- Strip realm for comparison since UnitName() returns name without realm on same server
    local shortName = playerName
    local dashPos = string.find(playerName, "-")
    if dashPos then
        shortName = string.sub(playerName, 1, dashPos - 1)
    end
    local lowerShort = string.lower(shortName)
    local lowerFull = string.lower(playerName)

    -- Check if it's ourselves first
    local myName = UnitName("player")
    if myName and (string.lower(myName) == lowerShort or string.lower(myName) == lowerFull) then
        return "player"
    end

    local numGroupMembers = GetNumGroupMembers()
    if IsInRaid() then
        for i = 1, numGroupMembers do
            local unit = "raid" .. i
            local name, realm = UnitName(unit)
            if name then
                local lowerName = string.lower(name)
                local fullUnitName = realm and realm ~= "" and (name .. "-" .. realm) or name
                if lowerName == lowerShort or string.lower(fullUnitName) == lowerFull then
                    if UnitIsVisible(unit) and UnitIsConnected(unit) then
                        return unit
                    end
                    dbg("Found " .. playerName .. " as " .. unit .. " but not visible/connected")
                    return nil
                end
            end
        end
    else
        for i = 1, numGroupMembers - 1 do
            local unit = "party" .. i
            local name, realm = UnitName(unit)
            if name then
                local lowerName = string.lower(name)
                local fullUnitName = realm and realm ~= "" and (name .. "-" .. realm) or name
                if lowerName == lowerShort or string.lower(fullUnitName) == lowerFull then
                    if UnitIsVisible(unit) and UnitIsConnected(unit) then
                        return unit
                    end
                    dbg("Found " .. playerName .. " as " .. unit .. " but not visible/connected")
                    return nil
                end
            end
        end
    end

    dbg("GetUnitIDForPlayer: '" .. playerName .. "' not found in group (checked " .. numGroupMembers .. " members)")
    return nil
end

---------------------------------------------------------------------------
-- Roll event handlers
---------------------------------------------------------------------------
function GGD:OnRollStarted()
    local rollOff = GL.RollOff.CurrentRollOff
    if not rollOff then
        dbg("OnRollStarted: no CurrentRollOff")
        return
    end
    if not rollOff.itemLink then
        dbg("OnRollStarted: no itemLink")
        return
    end

    dbg("OnRollStarted: item=" .. tostring(rollOff.itemLink))

    local slots = self:GetSlotsForItem(rollOff.itemLink)
    if not slots then
        dbg("OnRollStarted: could not determine equipment slot")
        return
    end

    dbg("OnRollStarted: tracking slots: " .. table.concat(slots, ", "))

    self.currentSlots = slots
    self.playerGear = {}
    self.inspectQueue = {}
    self.inspecting = nil
    self.inspectUnit = nil
    self.active = true

    self:RefreshDisplay()
    self:AnchorToMasterLooterUI()
    self.displayFrame:Show()

    -- Queue inspection for any existing rollers
    for _, Roll in pairs(rollOff.Rolls) do
        self:QueueInspect(Roll.player)
    end
end

function GGD:OnRollAccepted()
    local rollOff = GL.RollOff.CurrentRollOff
    if not rollOff then return end

    dbg("OnRollAccepted: " .. tostring(#rollOff.Rolls) .. " total rolls, active=" .. tostring(self.active))

    -- Activate if we missed the ROLLOFF_STARTED event
    if not self.active then
        if rollOff.itemLink then
            local slots = self:GetSlotsForItem(rollOff.itemLink)
            if slots then
                dbg("OnRollAccepted: late activation")
                self.currentSlots = slots
                self.active = true
                self:AnchorToMasterLooterUI()
                self.displayFrame:Show()
            end
        end
    end

    if not self.active or not self.currentSlots then return end

    -- Queue inspection for any rollers we haven't processed yet
    for _, Roll in pairs(rollOff.Rolls) do
        if not self.playerGear[Roll.player] then
            self:QueueInspect(Roll.player)
        end
    end

    self:RefreshDisplay()
end

function GGD:OnRollStopped()
    dbg("OnRollStopped")
    -- Keep the display visible so the ML can see gear while awarding
end

---------------------------------------------------------------------------
-- Display UI
---------------------------------------------------------------------------
local ROW_HEIGHT = 22
local ICON_SIZE = 18
local MAX_VISIBLE_ROWS = 8
local FRAME_WIDTH = 300
local NAME_WIDTH = 85
local HEADER_HEIGHT = 16

function GGD:CreateDisplay()
    local f = CreateFrame("Frame", "GargulGearDisplayFrame", UIParent, "BackdropTemplate")
    f:SetSize(FRAME_WIDTH, 40)
    f:SetBackdrop({
        bgFile = "Interface/Tooltips/UI-Tooltip-Background",
        edgeFile = "Interface/Tooltips/UI-Tooltip-Border",
        tile = true,
        tileSize = 16,
        edgeSize = 16,
        insets = { left = 4, right = 4, top = 4, bottom = 4 },
    })
    f:SetBackdropColor(0.1, 0.1, 0.1, 0.9)
    f:SetBackdropBorderColor(0.4, 0.4, 0.4, 1)
    f:SetMovable(true)
    f:EnableMouse(true)
    f:SetClampedToScreen(true)
    f:Hide()

    -- Close button (created first so titleBar can reference it)
    local closeBtn = CreateFrame("Button", nil, f, "UIPanelCloseButton")
    closeBtn:SetSize(20, 20)
    closeBtn:SetPoint("TOPRIGHT", f, "TOPRIGHT", -2, -2)
    closeBtn:SetScript("OnClick", function()
        f:Hide()
        GGD.active = false
    end)

    -- Title bar for dragging (stops before close button)
    local titleBar = CreateFrame("Frame", nil, f)
    titleBar:SetHeight(20)
    titleBar:SetPoint("TOPLEFT", f, "TOPLEFT", 4, -4)
    titleBar:SetPoint("TOPRIGHT", closeBtn, "TOPLEFT", -2, 0)
    titleBar:EnableMouse(true)
    titleBar:RegisterForDrag("LeftButton")
    titleBar:SetScript("OnDragStart", function() f:StartMoving() end)
    titleBar:SetScript("OnDragStop", function() f:StopMovingOrSizing() end)

    local titleText = titleBar:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    titleText:SetPoint("LEFT", titleBar, "LEFT", 2, 0)
    titleText:SetText("Roller Gear")
    titleText:SetTextColor(1, 0.82, 0, 1)
    self.titleText = titleText

    -- Column header row (shown for dual-slot items like rings/trinkets)
    local headerRow = CreateFrame("Frame", nil, f)
    headerRow:SetHeight(HEADER_HEIGHT)
    headerRow:SetPoint("TOPLEFT", f, "TOPLEFT", 8, -24)
    headerRow:SetPoint("TOPRIGHT", f, "TOPRIGHT", -28, -24)
    headerRow:Hide()

    local slotAreaWidth = FRAME_WIDTH - NAME_WIDTH - 20
    local headerPlayerLabel = headerRow:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    headerPlayerLabel:SetPoint("LEFT", headerRow, "LEFT", 2, 0)
    headerPlayerLabel:SetText("Player")
    headerPlayerLabel:SetTextColor(0.6, 0.6, 0.6)

    local headerSlot1Label = headerRow:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    headerSlot1Label:SetPoint("LEFT", headerRow, "LEFT", NAME_WIDTH, 0)
    headerSlot1Label:SetTextColor(0.6, 0.6, 0.6)
    self.headerSlot1Label = headerSlot1Label

    local headerSlot2Label = headerRow:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    headerSlot2Label:SetPoint("LEFT", headerRow, "LEFT", NAME_WIDTH + slotAreaWidth / 2 + 2, 0)
    headerSlot2Label:SetTextColor(0.6, 0.6, 0.6)
    self.headerSlot2Label = headerSlot2Label

    -- Separator line under header
    local headerSep = headerRow:CreateTexture(nil, "ARTWORK")
    headerSep:SetHeight(1)
    headerSep:SetPoint("BOTTOMLEFT", headerRow, "BOTTOMLEFT", 0, 0)
    headerSep:SetPoint("BOTTOMRIGHT", headerRow, "BOTTOMRIGHT", 0, 0)
    headerSep:SetColorTexture(0.4, 0.4, 0.4, 0.6)

    self.headerRow = headerRow

    -- Scroll frame for rows
    local scrollFrame = CreateFrame("ScrollFrame", nil, f, "UIPanelScrollFrameTemplate")
    scrollFrame:SetPoint("TOPLEFT", f, "TOPLEFT", 8, -24)
    scrollFrame:SetPoint("BOTTOMRIGHT", f, "BOTTOMRIGHT", -28, 8)

    local content = CreateFrame("Frame", nil, scrollFrame)
    content:SetSize(FRAME_WIDTH - 36, 1)
    scrollFrame:SetScrollChild(content)

    self.displayFrame = f
    self.scrollFrame = scrollFrame
    self.contentFrame = content
end

function GGD:AnchorToMasterLooterUI()
    local Window = GL.Interface:get(GL.MasterLooterUI, "Window")
    if not Window then
        dbg("AnchorToMasterLooterUI: Window not found, using free position")
        if not self.displayFrame:GetPoint() then
            self.displayFrame:SetPoint("CENTER")
        end
        return
    end

    local windowFrame = Window.frame
    if windowFrame then
        self.displayFrame:ClearAllPoints()
        self.displayFrame:SetPoint("TOPLEFT", windowFrame, "TOPRIGHT", 2, 0)

        -- Hook into the window's OnHide so we close when Gargul's window closes
        if not self.hookedWindowHide then
            windowFrame:HookScript("OnHide", function()
                GGD.displayFrame:Hide()
                GGD.active = false
            end)
            self.hookedWindowHide = true
        end
    end
end

function GGD:RefreshDisplay()
    if not self.active then return end

    local rollOff = GL.RollOff.CurrentRollOff
    if not rollOff then return end

    -- Clear existing rows
    for _, row in ipairs(self.rows) do
        row:Hide()
    end

    -- Build a list of unique rollers in order
    local rollers = {}
    local seen = {}
    for _, Roll in pairs(rollOff.Rolls) do
        if not seen[Roll.player] then
            seen[Roll.player] = true
            table.insert(rollers, {
                name = Roll.player,
                class = Roll.class,
            })
        end
    end

    local numRows = #rollers
    dbg("RefreshDisplay: " .. numRows .. " unique rollers")

    -- Determine if we're showing a dual-slot header
    local isDualSlot = self.currentSlots and #self.currentSlots > 1
    local headerOffset = 0

    if isDualSlot then
        self.headerSlot1Label:SetText(SLOT_NAMES[self.currentSlots[1]] or "Slot 1")
        self.headerSlot2Label:SetText(SLOT_NAMES[self.currentSlots[2]] or "Slot 2")
        self.headerRow:Show()
        self.titleText:SetText("Roller Gear")
        headerOffset = HEADER_HEIGHT
    else
        self.headerRow:Hide()
        if self.currentSlots and #self.currentSlots > 0 then
            self.titleText:SetText("Roller Gear - " .. (SLOT_NAMES[self.currentSlots[1]] or ""))
        else
            self.titleText:SetText("Roller Gear")
        end
    end

    -- Adjust scroll frame top to account for header
    self.scrollFrame:SetPoint("TOPLEFT", self.displayFrame, "TOPLEFT", 8, -24 - headerOffset)

    local contentHeight = math.max(numRows * ROW_HEIGHT, 1)
    self.contentFrame:SetHeight(contentHeight)

    local visibleRows = math.min(numRows, MAX_VISIBLE_ROWS)
    local frameHeight = math.max(visibleRows * ROW_HEIGHT + 34 + headerOffset, 54)
    self.displayFrame:SetHeight(frameHeight)

    for i, roller in ipairs(rollers) do
        local row = self:GetOrCreateRow(i)
        self:PopulateRow(row, i, roller)
        row:Show()
    end
end

function GGD:GetOrCreateRow(index)
    if self.rows[index] then
        return self.rows[index]
    end

    local row = CreateFrame("Frame", nil, self.contentFrame)
    row:SetHeight(ROW_HEIGHT)
    row:SetPoint("TOPLEFT", self.contentFrame, "TOPLEFT", 0, -(index - 1) * ROW_HEIGHT)
    row:SetPoint("TOPRIGHT", self.contentFrame, "TOPRIGHT", 0, -(index - 1) * ROW_HEIGHT)

    -- Alternating row background
    local bg = row:CreateTexture(nil, "BACKGROUND")
    bg:SetAllPoints()
    if index % 2 == 0 then
        bg:SetColorTexture(1, 1, 1, 0.05)
    else
        bg:SetColorTexture(0, 0, 0, 0)
    end
    row.bg = bg

    -- Player name
    local nameText = row:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    nameText:SetPoint("LEFT", row, "LEFT", 4, 0)
    nameText:SetWidth(NAME_WIDTH)
    nameText:SetJustifyH("LEFT")
    nameText:SetWordWrap(false)
    row.nameText = nameText

    -- Gear icons (support up to 2 slots for rings/trinkets/weapons)
    row.gearSlots = {}
    local slotAreaWidth = FRAME_WIDTH - NAME_WIDTH - 20

    for s = 1, 2 do
        local iconFrame = CreateFrame("Button", nil, row)
        iconFrame:SetSize(ICON_SIZE, ICON_SIZE)
        iconFrame:SetPoint("LEFT", row, "LEFT", NAME_WIDTH + (s - 1) * (slotAreaWidth / 2 + 2), 0)

        local icon = iconFrame:CreateTexture(nil, "ARTWORK")
        icon:SetAllPoints()
        icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
        iconFrame.icon = icon

        local linkText = iconFrame:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        linkText:SetPoint("LEFT", iconFrame, "RIGHT", 3, 0)
        linkText:SetWidth(slotAreaWidth / 2 - ICON_SIZE - 10)
        linkText:SetJustifyH("LEFT")
        linkText:SetWordWrap(false)
        iconFrame.linkText = linkText

        iconFrame:SetScript("OnEnter", function(self)
            if self.itemLink then
                GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
                GameTooltip:SetHyperlink(self.itemLink)
                GameTooltip:Show()
            end
        end)
        iconFrame:SetScript("OnLeave", function()
            GameTooltip:Hide()
        end)

        iconFrame:Hide()
        row.gearSlots[s] = iconFrame
    end

    -- Status text
    local statusText = row:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
    statusText:SetPoint("LEFT", row, "LEFT", NAME_WIDTH + 4, 0)
    statusText:SetJustifyH("LEFT")
    row.statusText = statusText

    self.rows[index] = row
    return row
end

function GGD:PopulateRow(row, index, roller)
    -- Set player name with class color
    local displayName = roller.name
    -- Strip realm for display
    local dashPos = string.find(displayName, "-")
    if dashPos then
        displayName = string.sub(displayName, 1, dashPos - 1)
    end

    local classColor = roller.class and RAID_CLASS_COLORS[roller.class]
    if classColor then
        row.nameText:SetTextColor(classColor.r, classColor.g, classColor.b)
    else
        row.nameText:SetTextColor(1, 1, 1)
    end
    row.nameText:SetText(displayName)

    -- Hide all gear slots initially
    for _, slot in ipairs(row.gearSlots) do
        slot:Hide()
        slot.itemLink = nil
        slot.icon:SetTexture(nil)
        slot.linkText:SetText("")
    end
    row.statusText:SetText("")

    local gearData = self.playerGear[roller.name]

    if not gearData then
        row.statusText:SetText("Inspecting...")
        row.statusText:SetTextColor(0.7, 0.7, 0.7)
        return
    end

    if gearData.unavailable then
        row.statusText:SetText("Out of range")
        row.statusText:SetTextColor(0.5, 0.5, 0.5)
        return
    end

    if not self.currentSlots then return end

    local numSlots = math.min(#self.currentSlots, 2)

    for slotIndex = 1, numSlots do
        local slotID = self.currentSlots[slotIndex]
        local itemLink = gearData[slotID]
        local slotFrame = row.gearSlots[slotIndex]

        if itemLink then
            local _, _, _, _, icon = GetItemInfoInstant(itemLink)
            slotFrame.icon:SetTexture(icon)
            slotFrame.itemLink = itemLink

            local itemName = GetItemInfo(itemLink)
            slotFrame.linkText:SetText(itemName or "")
            slotFrame:Show()
        else
            slotFrame.icon:SetTexture(134400) -- INV_Misc_QuestionMark
            slotFrame.itemLink = nil
            slotFrame.linkText:SetText("|cff555555Empty|r")
            slotFrame:Show()
        end
    end
end
