-- Tacklebox (1.1.5): your fishing outfit as a character sheet, like the game's own.
--   left    your character (drag to turn) with every equipment slot around it, each with its
--           item quality on the edge. Two tabs over it: Wearing now, and Fishing outfit, which
--           dresses the model in your saved fishing pieces and lights each one by where it is:
--           gold when it's on, blue in your bags, red when it's gone. You build the outfit right
--           here: drag a piece from your bags onto a slot (or click the slot holding it), and
--           right-click a slot to leave it out. No need to wear it first.
--   right   three cards. Fishing skill: the number and one bar of what makes it up. Lure: the
--           time left on your pole, and each lure you carry as a row you click to put it on.
--           Fishing outfit: where you stand and the one button that fits (change into it, or
--           back), its pieces' fishing bonus, Use what I'm wearing, and Forget my everyday gear for
--           when a piece of it is gone and Change back can't finish.
-- The Wardrobe window still exists for /tfl outfit; this page is the same outfit, the same saves.
-- The Fishing Log's own line view (TackleboxLines) still builds underneath for its tests.
local _, TFL = ...
local ns = TFL.Rework
local W = ns.W
local J = ns.Journal

local MF
local P = {}
ns.TacklePage = P

local GOLD = "|cffffd100"
local MUTED = "|cff8f8f8f"
local GREEN = "|cff3ee63e"
local RED = "|cffff5a5a"
local BLUE = "|cff4da6ff"

local SLOT = 36       -- a slot's size
local STEP = 41       -- from one slot to the next
local DOLL_W = 352    -- the character panel's width
local GAP = 8         -- between the cards
local LURE_ROWS = 3

-- The character window's order: down the left, down the right, and the hands along the bottom
local LEFT = { 1, 2, 3, 15, 5, 4, 19, 9 }
local RIGHT = { 10, 6, 7, 8, 11, 12, 13, 14 }
local BOTTOM = { 16, 17, 18 }
local NAMES = { [1] = "Head", [2] = "Neck", [3] = "Shoulders", [4] = "Shirt", [5] = "Chest", [6] = "Waist",
    [7] = "Legs", [8] = "Feet", [9] = "Wrists", [10] = "Hands", [11] = "Finger", [12] = "Finger",
    [13] = "Trinket", [14] = "Trinket", [15] = "Back", [16] = "Main hand", [17] = "Off hand",
    [18] = "Ranged", [19] = "Tabard" }
local EMPTY = { [1] = "Head", [2] = "Neck", [3] = "Shoulder", [4] = "Shirt", [5] = "Chest", [6] = "Waist",
    [7] = "Legs", [8] = "Feet", [9] = "Wrists", [10] = "Hands", [11] = "Finger", [12] = "Finger",
    [13] = "Trinket", [14] = "Trinket", [15] = "Chest", [16] = "MainHand", [17] = "SecondaryHand",
    [18] = "Ranged", [19] = "Tabard" }

-- Where an outfit piece is: gold on you, blue in your bags, red gone. Not green: the character
-- window's green is an uncommon item's edge.
local LIT = {
    Equipped = { 1, 0.78, 0.1 },
    ["In bags"] = { 0.3, 0.65, 1 },
    Locked = { 0.3, 0.65, 1 },
    ["Not in bags"] = { 1, 0.25, 0.25 },
}

-- The parts of your skill on its bar
local PARTS = {
    { key = "base", label = "Skill", color = { 0.75, 0.6, 0.25 } },
    { key = "lure", label = "Lure", color = { 0.25, 0.6, 1 } },
    { key = "gear", label = "Gear", color = { 0.3, 0.85, 0.3 } },
    { key = "buffs", label = "Food", color = { 1, 0.55, 0.15 } },
}

-- Can this slot go in the fishing outfit? (Shirt and tabard are on the sheet to look right.)
local function Outfittable(slot)
    for _, e in ipairs(MF:FishingOutfitSlots()) do if e[1] == slot then return true end end
    return false
end

local function ItemName(link)
    return type(link) == "string" and (link:match("|h%[(.-)%]|h") or link) or "?"
end

-- ---------------------------------------------------------------------------
-- The character: a model you can turn, dressed as you are or in the outfit
-- ---------------------------------------------------------------------------
local function Model(parent)
    local ok, m = pcall(CreateFrame, "DressUpModel", nil, parent)
    if not ok or not m then m = CreateFrame("PlayerModel", nil, parent) end
    m.facing = 0
    m:EnableMouse(true)
    m:SetScript("OnMouseDown", function(self, button)
        if button == "LeftButton" then self.dragX = GetCursorPosition() end
    end)
    m:SetScript("OnMouseUp", function(self) self.dragX = nil end)
    m:SetScript("OnUpdate", function(self)
        if not self.dragX then return end
        local x = GetCursorPosition()
        self.facing = self.facing + (x - self.dragX) * 0.012
        self.dragX = x
        if self.SetFacing then pcall(self.SetFacing, self, self.facing) end
    end)
    W:Tip(m, "Your character", "Drag to turn.")
    -- outfit: { [slot] = link or false } laid over what you're wearing. Only the pieces that
    -- differ from what's on you are tried on, and only once the model has loaded you (it loads
    -- a moment after it's asked; pieces tried on before that come out wrong). Nothing is taken
    -- off: an empty slot in the outfit just leaves what's there.
    local function ID(link) return type(link) == "string" and tonumber(link:match("item:(%d+)")) or nil end
    function m:Dress(outfit)
        if self.SetUnit then pcall(self.SetUnit, self, "player") end
        if self.SetFacing then pcall(self.SetFacing, self, self.facing) end
        self.wanted = outfit
        if not outfit then return end
        local model = self
        local function TryOn()
            if model.wanted ~= outfit or not model.TryOn then return end
            for slot, link in pairs(outfit) do
                if link and ID(link) ~= ID(GetInventoryItemLink("player", slot)) then
                    pcall(model.TryOn, model, link)
                end
            end
        end
        if C_Timer then C_Timer.After(0.2, TryOn) else TryOn() end
    end
    return m
end

local function Slot(parent, slot)
    local b = CreateFrame("Button", nil, parent)
    b:SetSize(SLOT, SLOT)
    b.slot = slot
    b.glow = b:CreateTexture(nil, "BACKGROUND")
    b.glow:SetPoint("TOPLEFT", -5, 5)
    b.glow:SetPoint("BOTTOMRIGHT", 5, -5)
    b.glow:SetColorTexture(1, 1, 1, 1)
    b.glow:Hide()
    b.edge = b:CreateTexture(nil, "BORDER")
    b.edge:SetPoint("TOPLEFT", -2, 2)
    b.edge:SetPoint("BOTTOMRIGHT", 2, -2)
    b.edge:SetColorTexture(0, 0, 0, 1)
    b.icon = b:CreateTexture(nil, "ARTWORK")
    b.icon:SetAllPoints()
    b.icon:SetTexCoord(0.06, 0.94, 0.06, 0.94)
    b:SetHighlightTexture("Interface\\Buttons\\ButtonHilight-Square", "ADD")
    b:RegisterForClicks("LeftButtonUp", "RightButtonUp")
    -- Drop a piece from your bags on it (or click it holding one): that's the outfit's piece
    b:SetScript("OnReceiveDrag", function(self) P:DropOn(self.slot) end)
    b:SetScript("OnClick", function(self, button)
        if GetCursorInfo and GetCursorInfo() == "item" then P:DropOn(self.slot) return end
        if IsShiftKeyDown() and self.link then
            if ChatEdit_InsertLink then ChatEdit_InsertLink(self.link) end
            return
        end
        if button == "RightButton" then P:LeaveOut(self.slot) end
    end)
    b:SetScript("OnEnter", function(self) P:SlotTip(self) end)
    b:SetScript("OnLeave", function(self) W:HideTip(self) end)
    return b
end

-- A small tab over the model
local function Tab(parent, text, onClick)
    local t = CreateFrame("Button", nil, parent)
    t:SetSize(130, 22)
    t.bg = t:CreateTexture(nil, "BACKGROUND")
    t.bg:SetAllPoints()
    t.text = W:Label(t, "GameFontNormalSmall", text)
    t.text:SetPoint("CENTER")
    t.line = t:CreateTexture(nil, "ARTWORK")
    t.line:SetPoint("BOTTOMLEFT", 6, 0)
    t.line:SetPoint("BOTTOMRIGHT", -6, 0)
    t.line:SetHeight(2)
    t.line:SetColorTexture(1, 0.82, 0, 1)
    t:SetHighlightTexture("Interface\\Buttons\\ButtonHilight-Square", "ADD")
    t:SetScript("OnClick", function() W:Sound("tab") onClick() end)
    function t:SetOn(on)
        self.bg:SetColorTexture(on and 0.2 or 0.05, on and 0.18 or 0.06, on and 0.1 or 0.1, 0.9)
        self.line:SetShown(on)
        self.text:SetTextColor(on and 1 or 0.7, on and 0.82 or 0.7, on and 0 or 0.7)
    end
    return t
end

-- A card on the right: a panel with a gold title, laid out at fixed places on the page (the
-- lure rows in it are secure buttons, which mustn't hang off text anywhere above them)
local function Card(parent, title)
    local c = W:Panel(parent, 0.85)
    c.title = W:Label(c, "GameFontNormal", title)
    c.title:SetPoint("TOPLEFT", 12, -10)
    c.right = W:Label(c, "GameFontHighlightSmall")
    c.right:SetPoint("TOPRIGHT", -12, -11)
    return c
end

-- A lure you carry, as a row: click it to put it on (a secure button, like the board's lure)
local function LureRow(parent)
    local b = CreateFrame("Button", nil, parent, "SecureActionButtonTemplate")
    b:SetHeight(32)
    b:RegisterForClicks("AnyUp", "AnyDown")
    b.icon = b:CreateTexture(nil, "ARTWORK")
    b.icon:SetSize(28, 28)
    b.icon:SetPoint("LEFT", 2, 0)
    b.icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
    b.name = W:Label(b, "GameFontHighlight")
    b.name:SetPoint("TOPLEFT", b.icon, "TOPRIGHT", 8, -1)
    b.what = W:Label(b, "GameFontDisableSmall")
    b.what:SetPoint("BOTTOMLEFT", b.icon, "BOTTOMRIGHT", 8, 1)
    b.go = W:Label(b, "GameFontNormalSmall", "Click to put it on")
    b.go:SetPoint("RIGHT", -8, 0)
    b.count = W:Label(b, "GameFontHighlight")
    b.count:SetPoint("RIGHT", b.go, "LEFT", -14, 0)
    local hl = b:CreateTexture(nil, "HIGHLIGHT")
    hl:SetAllPoints()
    hl:SetColorTexture(1, 0.82, 0, 0.1)
    b:SetScript("OnEnter", function(self)
        local l = self.lure
        if not l then return end
        GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
        if GameTooltip.SetItemByID then GameTooltip:SetItemByID(l.id) else GameTooltip:SetText(MF:FishName(l.id)) end
        if l.ready == false then GameTooltip:AddLine(l.reason or "Not ready", 1, 0.3, 0.3) end
        GameTooltip:Show()
    end)
    b:SetScript("OnLeave", function(self) W:HideTip(self) end)
    return b
end

-- ---------------------------------------------------------------------------
-- Build
-- ---------------------------------------------------------------------------
-- Built in one go, or not at all: a half-built page would fail on every redraw
function P:Build(frame)
    local ok, err = xpcall(function() self:BuildParts(frame) end,
        function(e) return tostring(e) .. " | " .. (debugstack and debugstack(2, 6, 0) or "") end)
    if ok then
        self.frame = frame
    else
        self.failed = err
        MF:Print("The Tacklebox couldn't draw. Please send this to the Discord: " .. err)
        if geterrorhandler then geterrorhandler()(err) end
    end
end

function P:BuildParts(frame)
    self.preview = "wearing"

    -- Left: the character sheet
    local doll = W:Panel(frame, 0.9)
    doll:SetPoint("TOPLEFT", 0, -2)
    doll:SetPoint("BOTTOMLEFT", 0, 2)
    doll:SetWidth(DOLL_W)
    self.doll = doll
    self.tabWearing = Tab(doll, "Wearing now", function() P.preview = "wearing" P:Refresh() end)
    self.tabWearing:SetPoint("TOPRIGHT", doll, "TOP", -2, -10)
    self.tabOutfit = Tab(doll, "Fishing outfit", function() P.preview = "outfit" P:Refresh() end)
    self.tabOutfit:SetPoint("TOPLEFT", doll, "TOP", 2, -10)

    self.slots = {}
    for i, slot in ipairs(LEFT) do
        local b = Slot(doll, slot)
        b:SetPoint("TOPLEFT", 12, -44 - (i - 1) * STEP)
        self.slots[#self.slots + 1] = b
    end
    for i, slot in ipairs(RIGHT) do
        local b = Slot(doll, slot)
        b:SetPoint("TOPRIGHT", -12, -44 - (i - 1) * STEP)
        self.slots[#self.slots + 1] = b
    end
    for i, slot in ipairs(BOTTOM) do
        local b = Slot(doll, slot)
        b:SetPoint("BOTTOM", (i - 2) * (STEP + 6), 12)
        self.slots[#self.slots + 1] = b
    end

    self.model = Model(doll)
    self.model:SetPoint("TOPLEFT", 12 + SLOT + 10, -40)
    self.model:SetPoint("BOTTOMRIGHT", -(12 + SLOT + 10), 12 + SLOT + 26)

    self.hint = W:Label(doll, "GameFontHighlightSmall")
    self.hint:SetPoint("BOTTOM", doll, "BOTTOM", 0, 12 + SLOT + 10)
    self.hint:SetWidth(DOLL_W - 24)

    -- Right: three cards, at fixed places
    local side = CreateFrame("Frame", nil, frame)
    side:SetPoint("TOPLEFT", doll, "TOPRIGHT", 12, 0)
    side:SetPoint("BOTTOMRIGHT", -4, 2)
    self.side = side

    -- 1. Fishing skill
    local sc = Card(side, "Fishing skill")
    sc:SetPoint("TOPLEFT", 0, 0)
    sc:SetPoint("TOPRIGHT", 0, 0)
    sc:SetHeight(104)
    self.skillCard = sc
    self.skill = W:Label(sc, "GameFontNormalHuge")
    self.skill:SetPoint("TOPLEFT", 12, -30)
    self.skillSub = W:Label(sc, "GameFontHighlightSmall")
    self.skillSub:SetPoint("BOTTOMLEFT", self.skill, "BOTTOMRIGHT", 10, 3)
    local bar = CreateFrame("Frame", nil, sc, "BackdropTemplate")
    bar:SetPoint("TOPLEFT", 12, -62)
    bar:SetPoint("TOPRIGHT", -12, -62)
    bar:SetHeight(14)
    bar:SetBackdrop({ bgFile = "Interface\\Buttons\\WHITE8X8", edgeFile = "Interface\\Buttons\\WHITE8X8", edgeSize = 1 })
    bar:SetBackdropColor(0, 0, 0, 0.6)
    bar:SetBackdropBorderColor(0.5, 0.45, 0.3, 0.9)
    bar.parts = {}
    for i, part in ipairs(PARTS) do
        local t = bar:CreateTexture(nil, "ARTWORK")
        t:SetTexture("Interface\\TargetingFrame\\UI-StatusBar")
        t:SetVertexColor(part.color[1], part.color[2], part.color[3])
        t:SetHeight(12)
        t:Hide()
        bar.parts[i] = t
    end
    self.skillBar = bar
    self.legend = W:Label(sc, "GameFontHighlightSmall")
    self.legend:SetPoint("TOPLEFT", 12, -82)
    self.permit = W:Button(sc, "Your fishing permit", 150, 22, function() MF:ShowMyPermit() end,
        "Your fishing permit", "Your rank, skill, catches and outfit on one card, to link in chat. Other anglers can right-click you to view it.")
    self.permit:SetPoint("TOPRIGHT", -10, -6)

    -- 2. Lure
    local lc = Card(side, "Lure")
    lc:SetPoint("TOPLEFT", sc, "BOTTOMLEFT", 0, -GAP)
    lc:SetPoint("TOPRIGHT", sc, "BOTTOMRIGHT", 0, -GAP)
    lc:SetHeight(64 + LURE_ROWS * 34 + 22)
    self.lureCard = lc
    self.lureBar = W:Bar(lc, 100, 16, 0.15, 0.55, 0.95)
    self.lureBar:SetPoint("TOPLEFT", 12, -30)
    self.lureBar:SetPoint("TOPRIGHT", -12, -30)
    self.lureRows = {}
    for i = 1, LURE_ROWS do
        local r = LureRow(lc)
        r:SetPoint("TOPLEFT", lc, "TOPLEFT", 10, -54 - (i - 1) * 34)
        r:SetPoint("TOPRIGHT", lc, "TOPRIGHT", -10, -54 - (i - 1) * 34)
        r:Hide()
        self.lureRows[i] = r
    end
    self.noLures = W:Label(lc, "GameFontDisableSmall", "No lures in your bags. Fishing supply vendors sell them.")
    self.noLures:SetPoint("TOPLEFT", 14, -60)
    self.food = W:Label(lc, "GameFontHighlightSmall")
    self.food:SetPoint("BOTTOMLEFT", 14, 10)
    self.food:SetPoint("BOTTOMRIGHT", -14, 10)
    self.food:SetJustifyH("LEFT")

    -- 3. Fishing outfit
    local oc = Card(side, "Fishing outfit")
    oc:SetPoint("TOPLEFT", lc, "BOTTOMLEFT", 0, -GAP)
    oc:SetPoint("BOTTOMRIGHT", side, "BOTTOMRIGHT", 0, 0)
    self.outfitCard = oc
    self.where = W:Label(oc, "GameFontNormalLarge")
    self.where:SetPoint("TOPLEFT", 12, -32)
    self.whereSub = W:Label(oc, "GameFontHighlightSmall")
    self.whereSub:SetPoint("TOPLEFT", 12, -54)
    self.whereSub:SetPoint("RIGHT", oc, "RIGHT", -190, 0)
    self.whereSub:SetJustifyH("LEFT")
    self.whereSub:SetWordWrap(true)
    self.primary = W:Button(oc, "", 170, 30, function() P:Primary() end)
    self.primary:SetPoint("TOPRIGHT", -12, -32)
    self.pieces = W:Label(oc, "GameFontHighlightSmall")
    self.pieces:SetPoint("TOPLEFT", 12, -92)
    self.pieces:SetPoint("RIGHT", oc, "RIGHT", -12, 0)
    self.pieces:SetJustifyH("LEFT")
    self.pieces:SetWordWrap(true)
    self.saveLink = W:Button(oc, "Use what I'm wearing", 170, 22, function() P:Save() end,
        "Use what I'm wearing", "Fills the outfit's slots with what's on you now. Handy if you've just put your fishing gear on.")
    self.saveLink:SetPoint("BOTTOMLEFT", 12, 12)
    self.forget = W:Button(oc, "Forget my everyday gear", 190, 22, function() MF:ForgetEverydayGear() P:Refresh() end,
        "Forget my everyday gear", "For when a piece of it is gone (sold, banked) and Change back can't finish. What you wear the next time you change is what you'll come back to.")
    self.forget:SetPoint("LEFT", self.saveLink, "RIGHT", 8, 0)
    self.note = W:Label(oc, "GameFontDisableSmall")
    self.note:SetPoint("BOTTOMLEFT", self.saveLink, "TOPLEFT", 0, 8)
    self.note:SetPoint("RIGHT", oc, "RIGHT", -12, 0)
    self.note:SetJustifyH("LEFT")
    self.note:SetWordWrap(true)
end

-- ---------------------------------------------------------------------------
-- Actions
-- ---------------------------------------------------------------------------
function P:Save()
    MF:SaveFishingOutfit()
    self:Refresh()
end

-- A piece dropped on a slot (or a click holding one) becomes the outfit's piece there
function P:DropOn(slot)
    if not GetCursorInfo then return end
    local kind, id, link = GetCursorInfo()
    if kind ~= "item" then return end
    if type(link) ~= "string" and id and GetItemInfo then link = select(2, GetItemInfo(id)) end
    if MF:SetOutfitPiece(slot, link) then
        if ClearCursor then ClearCursor() end
        W:Sound("click")
        self.preview = "outfit"
    end
    self:Refresh()
end

-- Right-click: the outfit leaves this slot alone
function P:LeaveOut(slot)
    local state = MF:FishingOutfitState()
    if not (Outfittable(slot) and state.selected[slot]) then return end
    if MF:ClearOutfitPiece(slot) then W:Sound("click") end
    self:Refresh()
end

-- The one button that fits where you stand
function P:Primary()
    local what = self.primaryAction
    if what == "save" then self:Save()
    elseif what == "on" then MF:ApplyFishingOutfit(false)
    elseif what == "back" then MF:ApplyFishingOutfit(true) end
    self:Refresh()
end


function P:SlotTip(b)
    GameTooltip:SetOwner(b, "ANCHOR_RIGHT")
    if b.link then GameTooltip:SetHyperlink(b.link) else GameTooltip:SetText(NAMES[b.slot] or "Slot", 1, 0.82, 0) end
    local state = MF:FishingOutfitState()
    if Outfittable(b.slot) and state.selected[b.slot] then
        GameTooltip:AddLine(" ")
        local want = state.items[b.slot]
        if want and want.link then
            GameTooltip:AddLine("Fishing outfit: " .. ItemName(want.link) .. "  (" .. MF:OutfitItemStatus(b.slot) .. ")", 1, 0.82, 0, true)
        else
            GameTooltip:AddLine("In the fishing outfit; nothing saved here yet.", 1, 0.82, 0, true)
        end
    end
    GameTooltip:AddLine(" ")
    if not Outfittable(b.slot) then
        GameTooltip:AddLine("Not part of a fishing outfit.", 0.6, 0.6, 0.6)
    else
        GameTooltip:AddLine("Drop a piece from your bags here to make it your fishing " .. (NAMES[b.slot] or "piece"):lower() .. ".", 0.3, 1, 0.3, true)
        if state.selected[b.slot] then GameTooltip:AddLine("Right-click to leave this slot out of the outfit.", 0.6, 0.6, 0.6, true) end
    end
    GameTooltip:Show()
end

-- ---------------------------------------------------------------------------
-- Refresh
-- ---------------------------------------------------------------------------
local function OutfitOver(state)
    local over = {}
    for _, e in ipairs(MF:FishingOutfitSlots()) do
        local slot = e[1]
        if state.selected[slot] and state.items[slot] ~= nil then
            over[slot] = state.items[slot] and state.items[slot].link or false
        end
    end
    return over
end

local function FillSlot(self, b, state)
    local slot = b.slot
    local inOutfit = Outfittable(slot) and state.selected[slot]
    local link = GetInventoryItemLink("player", slot)
    local tex = link and GetInventoryItemTexture("player", slot)
    local quality = link and GetInventoryItemQuality and GetInventoryItemQuality("player", slot)
    -- The outfit tab shows the outfit's pieces where it has them
    if self.preview == "outfit" and inOutfit and state.items[slot] ~= nil then
        local want = state.items[slot]
        link = want and want.link or nil
        tex = link and C_Item.GetItemIconByID and C_Item.GetItemIconByID(link) or nil
        quality = link and C_Item.GetItemQualityByID and C_Item.GetItemQualityByID(link) or nil
    end
    b.link = link
    b.icon:SetTexture(tex or ("Interface\\PaperDoll\\UI-PaperDoll-Slot-" .. (EMPTY[slot] or "Chest")))
    local q = quality and ITEM_QUALITY_COLORS and ITEM_QUALITY_COLORS[quality]
    if q and quality > 1 then b.edge:SetColorTexture(q.r, q.g, q.b, 1) else b.edge:SetColorTexture(0, 0, 0, 1) end
    -- Dim what the outfit leaves alone, on its tab
    local dim = self.preview == "outfit" and not inOutfit
    b.icon:SetDesaturated(dim and true or false)
    b.icon:SetAlpha(dim and 0.45 or (link and 1 or 0.6))
    if self.preview == "outfit" and inOutfit then
        local status = state.items[slot] and MF:OutfitItemStatus(slot) or "Not saved"
        local c = LIT[status] or { 0.55, 0.55, 0.55 }
        b.glow:SetColorTexture(c[1], c[2], c[3], 0.95)
        b.glow:Show()
    else
        b.glow:Hide()
    end
end

function P:RefreshSkill()
    local rank, cap, bonus, parts = MF:FishingSkill()
    if not rank then
        self.skill:SetText("?")
        self.skillSub:SetText(MUTED .. "shows once the game has sent it|r")
        self.legend:SetText("")
        for _, t in ipairs(self.skillBar.parts) do t:Hide() end
        return
    end
    parts = parts or {}
    local total = rank + (bonus or 0)
    self.skill:SetText(tostring(total))
    self.skillSub:SetText(("effective   %s(skill %d of %d)|r"):format(MUTED, rank, cap or rank))
    local values = { base = rank, lure = parts.lure or 0, gear = parts.gear or 0, buffs = parts.buffs or 0 }
    -- With no lure on the pole, a "lure" share is the pole's own bonus, which the skill line
    -- can report the same way: it's gear
    if not (MF:HasFishingPole() and MF:LureTimeLeft()) then
        values.gear, values.lure = values.gear + values.lure, 0
    end
    local width = (self.skillBar:GetWidth() or 0) - 2
    if width <= 0 then width = 300 end
    local x, legend = 1, {}
    for i, part in ipairs(PARTS) do
        local t, v = self.skillBar.parts[i], values[part.key]
        local w = total > 0 and math.floor(width * v / total + 0.5) or 0
        if v > 0 and w > 0 then
            t:ClearAllPoints()
            t:SetPoint("LEFT", self.skillBar, "LEFT", x, 0)
            t:SetWidth(w)
            t:Show()
            x = x + w
        else
            t:Hide()
        end
        local hex = ("|cff%02x%02x%02x"):format(part.color[1] * 255, part.color[2] * 255, part.color[3] * 255)
        legend[#legend + 1] = ("%s%s|r %s"):format(hex, part.label, i == 1 and tostring(v) or ("+" .. v))
    end
    self.legend:SetText(table.concat(legend, "     "))
end

function P:RefreshLure()
    local pole = MF:HasFishingPole()
    local left = pole and MF:LureTimeLeft()
    if left then
        self.lureBar:SetColor(0.15, 0.55, 0.95)
        self.lureBar:Set(left, math.max(600, left), ("On your pole: %s left"):format(MF:FormatClock(left)))
        self.lureCard.right:SetText(GREEN .. "Lure on|r")
    else
        self.lureBar:SetColor(0.4, 0.4, 0.4)
        self.lureBar:Set(0, 1, pole and "No lure on your pole" or "Your pole isn't in your hands")
        self.lureCard.right:SetText(MUTED .. (pole and "No lure" or "No pole") .. "|r")
    end

    local list = {}
    for _, l in ipairs(MF:TackleboxLures()) do list[#list + 1] = l end
    local hat = MF.FISHING_HAT
    local worn = tonumber((GetInventoryItemLink("player", 1) or ""):match("item:(%d+)")) == hat.id
    if worn then
        local ready, why = MF:FishingHatStatus()
        table.insert(list, 1, { id = hat.id, bonus = hat.bonus, seconds = hat.seconds, ready = ready, reason = why, hat = true })
    end
    local combat = InCombatLockdown()
    for i, r in ipairs(self.lureRows) do
        local l = list[i]
        r.lure = l
        if l then
            r.icon:SetTexture(MF:FishIcon(l.id))
            r.icon:SetDesaturated(l.ready == false)
            r.name:SetText(MF:FishName(l.id) or "?")
            r.what:SetText(("+%d fishing for %s"):format(l.bonus or 0, MF:FormatClock(l.seconds or 600)))
            r.count:SetText(l.hat and "" or ("x" .. tostring(l.count or 0)))
            if l.ready == false then
                r.go:SetText(RED .. (l.reason or "Not ready") .. "|r")
            elseif not pole then
                r.go:SetText(MUTED .. "Pole first|r")
            else
                r.go:SetText(l.hat and "Click to use" or "Click to put it on")
            end
            if not combat then
                r:SetAttribute("type", "macro")
                r:SetAttribute("macrotext", l.hat and "/use 1\n/use 16" or ("/use item:%d\n/use 16"):format(l.id))
                r:Show()
            end
        elseif not combat then
            r:SetAttribute("type", nil)
            r:Hide()
        end
    end
    self.noLures:SetShown(#list == 0)

    local counts = MF:CarriedFishingItems()
    local food = {}
    for _, s in ipairs(MF.FISHING_SUPPLIES or {}) do
        if (counts[s.id] or 0) > 0 then
            food[#food + 1] = ("|T%s:14:14|t %s x%d %s(+%d)|r"):format(MF:FishIcon(s.id) or "", MF:FishName(s.id) or "?",
                counts[s.id], MUTED, s.bonus or 0)
        end
    end
    self.food:SetText(#food > 0 and ("Food:  " .. table.concat(food, "    ")) or "")
end

function P:RefreshOutfit(state)
    local n, on, bags, gone, missing = 0, 0, 0, 0, {}
    local bonus, bonusBits = 0, {}
    for _, e in ipairs(MF:FishingOutfitSlots()) do
        local slot = e[1]
        local want = state.items[slot]
        if state.selected[slot] and want then
            n = n + 1
            local status = MF:OutfitItemStatus(slot)
            if status == "Equipped" then on = on + 1
            elseif status == "In bags" or status == "Locked" then bags = bags + 1
            else gone = gone + 1 missing[#missing + 1] = ItemName(want.link) end
            local b = MF.ItemFishingBonus and MF:ItemFishingBonus(want.link) or 0
            if b > 0 then
                bonus = bonus + b
                bonusBits[#bonusBits + 1] = ("%s +%d"):format(ItemName(want.link), b)
            end
        end
    end
    local busy = MF.outfitChanging or InCombatLockdown()
    local action, label, where, sub
    if n == 0 then
        where = "Set up your fishing outfit"
        sub = "Drag your fishing gear from your bags onto your character: pole, hat, gloves, boots. Then one click changes you into it, and back."
    elseif state.previous then
        where = GOLD .. "You're in your fishing outfit|r"
        sub = "Your everyday gear is remembered, ready to change back into."
        action, label = "back", "Change back"
    elseif on == n then
        where = GOLD .. "You're dressed for fishing|r"
        sub = "Every piece of your outfit is on."
    else
        where = "You're in your everyday gear"
        sub = gone > 0 and (RED .. "Missing: " .. table.concat(missing, ", ") .. "|r")
            or "Your fishing pieces are in your bags."
        action, label = "on", "Change into fishing gear"
    end
    self.where:SetText(where)
    self.whereSub:SetText(sub)
    self.primaryAction = action
    self.primary:SetShown(action ~= nil)
    if action then
        self.primary:SetText(label)
        self.primary:SetEnabled(not busy)
    end

    if n > 0 then
        local line = ("%s%d|r %s:  %s%d on|r   %s%d in bags|r%s"):format(GOLD, n, n == 1 and "piece" or "pieces",
            GOLD, on, BLUE, bags, gone > 0 and ("   " .. RED .. gone .. " missing|r") or "")
        if bonus > 0 then
            line = line .. "\n" .. GREEN .. ("+%d fishing from the outfit|r  %s(%s)|r"):format(bonus, MUTED, table.concat(bonusBits, ", "))
        end
        self.pieces:SetText(line)
    else
        self.pieces:SetText("")
    end

    self.saveLink:SetEnabled(not busy and not state.previous)
    self.forget:SetShown(state.previous ~= nil)
    self.forget:SetEnabled(not busy)
    do
        -- The Wardrobe's own words name its Restore button; here it's Change back
        self.note:SetText(((state.message or ""):gsub("Click Restore", "Change back"):gsub("Restore", "Change back")))
    end
    self.count = n
end

-- What's on you and in the outfit, so the model is only re-dressed when it changes (it keeps its turn)
local function DressKey(self, state)
    local t = { self.preview }
    for s = 1, 19 do t[#t + 1] = GetInventoryItemLink("player", s) or "-" end
    if self.preview == "outfit" then
        local over = OutfitOver(state)
        for _, e in ipairs(MF:FishingOutfitSlots()) do
            if over[e[1]] ~= nil then t[#t + 1] = e[1] .. "=" .. tostring(over[e[1]]) end
        end
    end
    return table.concat(t, "\1")
end

function P:Refresh()
    if not self.frame then return end -- never built, or the build failed (said once, in chat)
    local state = MF:FishingOutfitState()

    self.tabWearing:SetOn(self.preview == "wearing")
    self.tabOutfit:SetOn(self.preview == "outfit")
    local key = DressKey(self, state)
    if key ~= self.dressKey then
        self.dressKey = key
        self.model:Dress(self.preview == "outfit" and OutfitOver(state) or nil)
    end
    for _, b in ipairs(self.slots) do FillSlot(self, b, state) end
    if self.preview == "outfit" then
        self.hint:SetText("|cffffc61aon you|r   " .. BLUE .. "in your bags|r   |cffff4040missing|r   " .. MUTED .. "right-click: leave out|r")
    else
        self.hint:SetText(MUTED .. "Drag gear from your bags onto a slot to build your outfit|r")
    end

    self:RefreshSkill()
    self:RefreshLure()
    self:RefreshOutfit(state)
end

-- Gear and bags change while you look at it
for _, event in ipairs({ "PLAYER_EQUIPMENT_CHANGED", "BAG_UPDATE_DELAYED", "PLAYER_REGEN_ENABLED",
    "PLAYER_REGEN_DISABLED", "GET_ITEM_INFO_RECEIVED" }) do
    TFL:On(event, function()
        if P.frame and P.frame:IsVisible() then P:Refresh() end
    end)
end
TFL:OnUnit("UNIT_INVENTORY_CHANGED", "player", function()
    if P.frame and P.frame:IsVisible() then P:Refresh() end
end)

J:AddPage({
    key = "tackle",
    match = function(state)
        return not state.recap and state.tab == "journal" and state.view == "tools"
            and (state.MF.anglingToolsView or "waters") == "tackle"
    end,
    build = function(frame, tfl) MF = tfl P:Build(frame) end,
    refresh = function() P:Refresh() end,
    subheading = function() return "Tacklebox" end,
    count = function()
        local n = P.count or 0
        return n == 0 and "" or (n == 1 and "1 piece in your outfit" or (n .. " pieces in your outfit"))
    end,
})
