-- Fishing Permit (1.1.5): an angler's licence. Who they are (rank, XP, guild), their fishing
-- skill, what they've caught (fish, species, specimens, heaviest catch) and their fishing outfit,
-- piece by piece with what each adds to their fishing.
--
-- Two ways to see one:
--   linked in chat  /tfl permit link (or the permit's own button) puts a token in your chat box.
--                   It goes as plain text, like a shared fish card, so the server never refuses
--                   it; other anglers' Fishing Log turns it into [Fishing Permit: Name], which
--                   opens the permit. A snapshot: what was true when it was posted. Only the
--                   angler it belongs to can post it (the sender has to match).
--   inspected       right-click a player and View Fishing Permit, or /tfl permit Name. A whisper
--                   asks their Fishing Log (PERMITQ); it answers with the permit (PERMIT1), or
--                   says no (PERMITNO) if they've turned that off. Only an answer we asked for
--                   is shown.
local _, MF = ...

local PREFIX = "TFLpermit1"
local MAX_ITEMS = 19
-- An answer is a few parts long, and an angler whose Fishing Log is busy
-- (a group, a sync) can take a minute to send it: 1.1.5 answered behind
-- everything else it had queued, and six seconds' wait called that "not on
-- 1.1.5". So after a few seconds we say we're still waiting, and the permit
-- opens whenever it comes within the minute and a half.
local ASK_SECONDS = 8        -- when to say we're still waiting
local ANSWER_WINDOW = 90     -- how long an answer we asked for is taken
local REPLY_COOLDOWN = 10    -- one answer per asker this often
local panel

-- ---------------------------------------------------------------------------
-- Packing (as shared cards do: printable, no : ] | ~ in a field)
-- ---------------------------------------------------------------------------
local function Text(s, limit)
    s = tostring(s or ""):gsub("|H.-|h(.-)|h", "%1"):gsub("|c%x%x%x%x%x%x%x%x", "")
        :gsub("|r", ""):gsub("|T.-|t", ""):gsub("[|%c%[%]:~]", "")
    local out = ""
    for char in s:gmatch("[%z\1-\127\194-\244][\128-\191]*") do
        if #out + #char > limit then break end
        out = out .. char
    end
    return out
end
local function Hex(s) return (s:gsub(".", function(c) return ("%02x"):format(c:byte()) end)) end
local function Unhex(s, limit)
    if type(s) ~= "string" or #s > limit * 2 or #s % 2 ~= 0 or s:find("[^%da-f]") then return nil end
    local value = s:gsub("..", function(c) return string.char(tonumber(c, 16)) end)
    if Text(value, limit) ~= value then return nil end
    return value
end
local function Int(s, max)
    if type(s) ~= "string" or s == "" or #s > 8 or s:find("[^%da-z]") then return nil end
    local n = tonumber(s, 36)
    if not n or n ~= n or n < 0 or n > max or n ~= math.floor(n) then return nil end
    return n
end
local function Pack(n) return MF:Pack36(math.max(0, math.floor((tonumber(n) or 0) + 0.5))) end

local function ItemID(link) return type(link) == "string" and tonumber(link:match("item:(%d+)")) or nil end

-- ---------------------------------------------------------------------------
-- Your permit, as it stands
-- ---------------------------------------------------------------------------
function MF:PermitSnapshot()
    local p = self.cdb and self.cdb.profile
    if not p or not self.me then return nil end
    local s = { owner = self:FullName(self.me), xp = p.xp or 0, at = GetServerTime(), items = {} }
    local rank, cap, bonus = self:FishingSkill()
    s.skill, s.cap, s.bonus = rank or 0, cap or rank or 0, bonus or 0
    s.caught, s.species, s.specimens, s.bestW = 0, 0, 0, 0
    for id, j in pairs(p.journal or {}) do
        s.caught = s.caught + (j.c or 0)
        if self.FISH[id] then s.species = s.species + 1 end
        if (j.s or 0) > 0 then s.specimens = s.specimens + 1 end
        if (j.b or 0) > s.bestW then s.bestID, s.bestW, s.bestSpec = id, j.b, (j.s or 0) > 0 and j.s >= j.b end
    end
    if s.bestSpec then s.bestW = math.max(s.bestW, 0) end
    -- The fishing outfit: each saved piece in a slot the outfit changes
    if self.FishingOutfitState then
        local state = self:FishingOutfitState()
        for _, e in ipairs(self:FishingOutfitSlots()) do
            local slot = e[1]
            local want = state.selected[slot] and state.items[slot]
            local id = want and ItemID(want.link)
            if id and #s.items < MAX_ITEMS then
                s.items[#s.items + 1] = { id = id, slot = slot,
                    bonus = self.ItemFishingBonus and self:ItemFishingBonus(want.link) or 0 }
            end
        end
    end
    local guild = GetGuildInfo and GetGuildInfo("player")
    s.guild = type(guild) == "string" and Text(guild, 32) or nil
    return s
end

-- The fields both roads carry: owner:xp:skill:cap:bonus:caught:species:specimens:best:bestW:at:items
function MF:PermitPayload(s, roomFor)
    if not s or not s.owner or #s.owner > 64 then return nil end
    local function Fields(items)
        local list = {}
        for i = 1, items do
            local it = s.items[i]
            list[#list + 1] = Pack(it.id) .. "." .. Pack(it.slot) .. "." .. Pack(it.bonus)
        end
        return table.concat({ PREFIX, Hex(Text(s.owner, 64)), Pack(s.xp), Pack(s.skill), Pack(s.cap), Pack(s.bonus),
            Pack(s.caught), Pack(s.species), Pack(s.specimens), Pack(s.bestID or 0),
            Pack((s.bestW or 0) * 100) .. (s.bestSpec and "s" or ""), Pack(s.at), table.concat(list, ",") }, ":")
    end
    -- A chat line has room for so much: pieces with a fishing bonus first, then the rest
    table.sort(s.items, function(a, b)
        if (a.bonus > 0) ~= (b.bonus > 0) then return a.bonus > 0 end
        return a.slot < b.slot
    end)
    for n = #s.items, 0, -1 do
        local payload = Fields(n)
        if #payload <= (roomFor or 240) then return payload end
    end
end

function MF:PermitToken(s)
    local payload = self:PermitPayload(s or self:PermitSnapshot(), 238)
    return payload and ("[" .. payload .. "]") or nil
end

function MF:ParsePermit(payload)
    if type(payload) ~= "string" or #payload > 600 then return nil, "too long" end
    local f = { strsplit(":", payload) }
    if f[1] ~= PREFIX or #f ~= 13 then return nil, ("%s, %d fields"):format(tostring(f[1]), #f) end
    local owner = Unhex(f[2], 64)
    if not owner or owner == "" then return nil, "no owner" end
    local s = { owner = owner, items = {} }
    s.xp = Int(f[3], 1000000000)
    s.skill, s.cap, s.bonus = Int(f[4], 1000), Int(f[5], 1000), Int(f[6], 1000)
    s.caught, s.species, s.specimens = Int(f[7], 100000000), Int(f[8], 1000), Int(f[9], 1000)
    s.bestID = Int(f[10], 10000000)
    -- The heaviest catch's weight in base 36, with "s" after it for a specimen. But "s" is a
    -- base-36 digit too, so "28ds" (a 29.65 lb specimen) read whole is 1067.68 lb and no
    -- specimen. Read whole only if the fish can weigh that; otherwise the "s" is the mark.
    local raw = (f[11] or ""):match("^[%da-z]+$")
    local w, spec = raw, ""
    if raw and #raw > 1 and raw:sub(-1) == "s" then
        local whole = Int(raw, 100000000)
        local max = s.bestID and s.bestID > 0 and self:MaxWeight(s.bestID)
        if not whole or not max or whole / 100 > max then w, spec = raw:sub(1, -2), "s" end
    end
    s.bestW, s.bestSpec = (Int(w, 100000000) or -1) / 100, spec == "s"
    s.at = Int(f[12], 2147483647)
    for _, k in ipairs({ "xp", "skill", "cap", "bonus", "caught", "species", "specimens", "bestID", "at" }) do
        if not s[k] then return nil, k .. " unreadable" end
    end
    if s.bestW < 0 then return nil, "heaviest weight unreadable" end
    if s.at < 1 or s.at > GetServerTime() + 300 then return nil, ("dated %ds from the server's time"):format(s.at - GetServerTime()) end
    if s.specimens > s.species + 100 then return nil, "specimens past species" end
    if s.bestID == 0 then s.bestID, s.bestW = nil, 0
    elseif not (self.FISH[s.bestID] or self.TROPHY[s.bestID]) then return nil, "heaviest catch " .. s.bestID .. " isn't a fish we know" end
    if f[13] ~= "" then
        for item in f[13]:gmatch("[^,]+") do
            local id, slot, bonus = item:match("^([%da-z]+)%.([%da-z]+)%.([%da-z]+)$")
            id, slot, bonus = Int(id, 10000000), Int(slot, 19), Int(bonus, 200)
            if not (id and slot and bonus) or #s.items >= MAX_ITEMS then return nil, "outfit unreadable" end
            s.items[#s.items + 1] = { id = id, slot = slot, bonus = bonus }
        end
    end
    return s
end

-- ---------------------------------------------------------------------------
-- In chat: a token becomes [Fishing Permit: Name] for anyone with The Fishing Log
-- ---------------------------------------------------------------------------
function MF:PermitLink(payload)
    local s = self:ParsePermit(payload)
    if not s then return nil end
    return "|cffe6c066|Haddon:TheFishingLog:" .. payload .. "|h[Fishing Permit: " .. Text(self:ShortName(s.owner), 48) .. "]|h|r"
end

function MF:FilterPermit(event, message, sender)
    if self:IsSecret(message) or self:IsSecret(sender) then return message end
    if type(message) ~= "string" or #message > 1000 or not message:find("[" .. PREFIX, 1, true) then return message end
    return (message:gsub("%[(" .. PREFIX .. ":[^%]]+)%]", function(payload)
        local s = self:ParsePermit(payload)
        if not s then return nil end
        local author = event == "CHAT_MSG_WHISPER_INFORM" and self.me or sender
        -- Only the angler it belongs to can post their permit
        if not author or self:AnglerKey(self:FullName(author)) ~= self:AnglerKey(self:FullName(s.owner)) then return nil end
        return self:PermitLink(payload)
    end))
end

function MF:OpenPermitLink(link)
    if type(link) ~= "string" or #link > 400 then return false end
    local payload = link:match("^addon:TheFishingLog:(" .. PREFIX .. ":.*)$")
    local s = payload and self:ParsePermit(payload)
    if not s then return false end
    self:ShowPermit(s, "linked")
    return true
end

-- Your permit into the chat box you're typing in (or a new one), ready to send
function MF:LinkPermit()
    local token = self:PermitToken()
    if not token then self:Print("Your permit can't be linked yet.") return false end
    local util = ChatFrameUtil
    local active = (type(ChatEdit_GetActiveWindow) == "function" and ChatEdit_GetActiveWindow())
        or (util and type(util.GetActiveWindow) == "function" and util.GetActiveWindow())
    if active and type(active.Insert) == "function" then active:Insert(token) return true end
    local open = type(ChatFrame_OpenChat) == "function" and ChatFrame_OpenChat or (util and util.OpenChat)
    if type(open) ~= "function" then self:Print("Chat is unavailable. Try again outside a loading screen.") return false end
    open(token)
    return true
end

-- ---------------------------------------------------------------------------
-- Inspect: ask an angler's Fishing Log for their permit
-- ---------------------------------------------------------------------------
local asked, replied = {}, {}
-- The last ask and what came of it, for /tfl diag: a permit that doesn't open
-- otherwise says only "no answer", whatever went wrong.
MF.permitTrace = nil
local function Trace(self, what)
    local t = self.permitTrace
    if not t then return end
    t.heard[#t.heard + 1] = ("%ds: %s"):format(math.floor(GetTime() - t.at), what)
    if #t.heard > 6 then table.remove(t.heard, 1) end
end

function MF:RequestPermit(name)
    name = strtrim(tostring(name or ""))
    if name == "" or name:find("[/|%c%[%]:~]") or #name > 64 then
        self:Print("Whose permit? Type /tfl permit and their name.") return false
    end
    local full = self:FullName(name)
    if self:IsMe(full) then self:ShowPermit(self:PermitSnapshot(), "mine") return true end
    asked[self:AnglerKey(full)] = GetTime()
    self.permitTrace = { to = full, whisperTo = self:WhisperName(full), at = GetTime(), heard = {} }
    self:Whisper(full, "PERMITQ")
    self:Print(("Asking %s for their fishing permit..."):format(self:ShortName(full)))
    local key = self:AnglerKey(full)
    if C_Timer then
        local at = asked[key]
        C_Timer.After(ASK_SECONDS, function()
            if asked[key] == at then
                self:Print(("No answer from %s yet; their permit opens here if it comes in the next minute or so."):format(self:ShortName(full)))
            end
        end)
        C_Timer.After(ANSWER_WINDOW, function()
            if asked[key] == at then
                asked[key] = nil
                self:Print(("No permit from %s. They may be offline, or not have The Fishing Log 1.1.5 yet."):format(self:ShortName(full)))
            end
        end)
    end
    return true
end

-- Who asked us for our permit, and what we did, for /tfl diag.
MF.permitAsksHeard = {}
local function NoteAsk(self, sender, what)
    local list = self.permitAsksHeard
    list[#list + 1] = { from = sender, at = GetTime(), what = what }
    if #list > 4 then table.remove(list, 1) end
end

function MF.handlers.PERMITQ(self, sender)
    if GetTime() - (replied[sender] or -math.huge) < REPLY_COOLDOWN then return NoteAsk(self, sender, "asked again too soon") end
    replied[sender] = GetTime()
    if self.db and self.db.settings.permitShare == false then
        self:Whisper(sender, "PERMITNO")
        return NoteAsk(self, sender, "told it's private")
    end
    local s = self:PermitSnapshot()
    local payload = s and self:PermitPayload(s, 600)
    if payload then
        self:Whisper(sender, "PERMIT1", payload, Hex(s.guild or ""))
        NoteAsk(self, sender, ("answered (%d characters, to %s)"):format(#payload, tostring(self:WhisperName(sender))))
    else
        NoteAsk(self, sender, "couldn't make a permit to send")
    end
end

function MF.handlers.PERMIT1(self, sender, payload, guild)
    local key = self:AnglerKey(sender)
    if not asked[key] or GetTime() - asked[key] > ANSWER_WINDOW then
        Trace(self, ("a permit from %s we didn't ask for (or too late)"):format(tostring(sender)))
        return
    end -- only an answer we asked for
    local s, why = self:ParsePermit(payload)
    if not s then Trace(self, ("%s's permit unreadable: %s"):format(tostring(sender), tostring(why))) return end
    if self:AnglerKey(self:FullName(s.owner)) ~= key then
        Trace(self, ("%s sent a permit for %s"):format(tostring(sender), tostring(s.owner)))
        return
    end
    Trace(self, ("%s's permit opened"):format(tostring(sender)))
    asked[key] = nil
    s.guild = Unhex(guild or "", 32)
    if s.guild == "" then s.guild = nil end
    self:ShowPermit(s, "inspected")
end

function MF.handlers.PERMITNO(self, sender)
    Trace(self, ("%s keeps their permit private"):format(tostring(sender)))
    local key = self:AnglerKey(sender)
    if not asked[key] then return end
    asked[key] = nil
    self:Print(("%s keeps their fishing permit private."):format(self:ShortName(sender)))
end

-- ---------------------------------------------------------------------------
-- The permit window
-- ---------------------------------------------------------------------------
local SLOT_NAMES = { [1] = "Head", [2] = "Neck", [3] = "Shoulders", [5] = "Chest", [6] = "Waist", [7] = "Legs",
    [8] = "Feet", [9] = "Wrists", [10] = "Hands", [11] = "Finger", [12] = "Finger", [13] = "Trinket",
    [14] = "Trinket", [15] = "Back", [16] = "Fishing pole", [17] = "Off hand", [18] = "Ranged" }

-- A permit number, the same for an angler every time (for the look of it)
local function Number(owner)
    local h = 5381
    for i = 1, #owner do h = (h * 33 + owner:byte(i)) % 1000000 end
    return ("%06d"):format(h)
end

-- 7279 -> "7,279"
local function Big(n)
    n = math.floor(tonumber(n) or 0)
    local game = type(BreakUpLargeNumbers) == "function" and BreakUpLargeNumbers(n)
    if type(game) == "string" then return game end
    local s = tostring(n)
    while true do
        local k
        s, k = s:gsub("^(-?%d+)(%d%d%d)", "%1,%2")
        if k == 0 then return s end
    end
end

-- The rework's furniture where it's loaded (it always is in a release), plain frames if not
local function Kit() return MF.Rework and MF.Rework.W end

local W_PAD, W_INNER = 22, 356 -- the panel is W_INNER + 2 * W_PAD wide

local function Plate(parent)
    local W = Kit()
    if W and W.Card then return W:Card(parent) end
    local c = CreateFrame("Frame", nil, parent, "BackdropTemplate")
    c:SetBackdrop({ bgFile = "Interface\\Buttons\\WHITE8X8", edgeFile = "Interface\\Buttons\\WHITE8X8", edgeSize = 1 })
    c:SetBackdropColor(0.03, 0.04, 0.08, 0.72)
    c:SetBackdropBorderColor(0.5, 0.42, 0.25, 0.9)
    return c
end

-- A stat tile: a small gold label, a big number, and a grey note beside it
local function Tile(parent, label, x, y, w)
    local t = Plate(parent)
    t:SetSize(w, 50)
    t:SetPoint("TOPLEFT", x, y)
    t.label = MF:CreateText(t, "GameFontNormalSmall", "TOPLEFT", 10, -8)
    t.label:SetText(label)
    t.value = MF:CreateText(t, "GameFontHighlightLarge", "BOTTOMLEFT", 10, 9)
    t.note = MF:CreateText(t, "GameFontDisableSmall", "BOTTOMRIGHT", -10, 11)
    t.note:SetJustifyH("RIGHT")
    return t
end

local function Bar(parent, w, h, r, g, b)
    local W = Kit()
    if W and W.Bar then return W:Bar(parent, w, h, r, g, b) end
    local f = CreateFrame("StatusBar", nil, parent)
    f:SetSize(w, h)
    f:SetStatusBarTexture("Interface\\TargetingFrame\\UI-StatusBar")
    f:SetStatusBarColor(r, g, b)
    f.text = f:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    f.text:SetPoint("CENTER")
    function f:Set(v, max, text)
        max = (max and max > 0) and max or 1
        f:SetMinMaxValues(0, max)
        f:SetValue(math.min(v or 0, max))
        f.text:SetText(text or "")
    end
    return f
end

local ICON, GAP, PER_ROW = 34, 6, 9
local GEAR_TOP = 334

local function Build()
    local W = Kit()
    local p = MF:CreatePanel("TheFishingLogPermit", W_INNER + 2 * W_PAD, 480,
        { title = "Fishing Permit", close = true, movable = true, escCloses = true, strata = "DIALOG" })
    p:SetPoint("CENTER", 220, 0)

    -- Who: the seal, name and guild, rank on its way to the next
    if W and W.RoundIcon then
        p.seal = W:RoundIcon(p, 68, "Interface\\Icons\\Trade_Fishing")
    else
        p.seal = CreateFrame("Frame", nil, p)
        p.seal:SetSize(68, 68)
        local t = p.seal:CreateTexture(nil, "ARTWORK")
        t:SetAllPoints()
        t:SetTexture("Interface\\Icons\\Trade_Fishing")
    end
    p.seal:SetPoint("TOPLEFT", W_PAD - 4, -40)
    p.name = MF:CreateText(p, "GameFontNormalLarge", "TOPLEFT", W_PAD + 76, -48)
    p.guild = MF:CreateText(p, "GameFontHighlightSmall", "TOPLEFT", W_PAD + 76, -68)
    p.guild:SetTextColor(0.55, 0.85, 0.45)
    p.number = MF:CreateText(p, "GameFontDisableSmall", "TOPRIGHT", -W_PAD - 22, -18)
    p.number:SetJustifyH("RIGHT")
    p.rank = MF:CreateText(p, "GameFontNormal", "TOPLEFT", W_PAD + 76, -84)
    p.xp = Bar(p, W_INNER - 76, 14, 0.55, 0.2, 0.75)
    p.xp:SetPoint("TOPLEFT", W_PAD + 74, -100)

    -- What: four tiles, two by two
    local half = (W_INNER - 8) / 2
    p.skillTile = Tile(p, "Fishing skill", W_PAD, -128, half)
    p.caughtTile = Tile(p, "Fish caught", W_PAD + half + 8, -128, half)
    p.speciesTile = Tile(p, "Species", W_PAD, -184, half)
    p.specimensTile = Tile(p, "Specimens", W_PAD + half + 8, -184, half)
    p.speciesBar = Bar(p.speciesTile, 62, 8, 0.85, 0.66, 0.2)
    p.speciesBar:SetPoint("BOTTOMRIGHT", -10, 12)
    -- Kept under their old names, which the rest of the addon and its tests read
    p.skill, p.caught, p.species, p.specimens = p.skillTile.value, p.caughtTile.value, p.speciesTile.value, p.specimensTile.value

    -- The heaviest fish, given a card of its own
    p.bestCard = Plate(p)
    p.bestCard:SetSize(W_INNER, 58)
    p.bestCard:SetPoint("TOPLEFT", W_PAD, -240)
    local bestLabel = MF:CreateText(p.bestCard, "GameFontNormalSmall", "TOPLEFT", 62, -10)
    bestLabel:SetText("Heaviest catch")
    if W and W.FramedIcon then
        p.bestFrame = W:FramedIcon(p.bestCard, 38)
        p.bestIcon = p.bestFrame.icon
    else
        p.bestFrame = CreateFrame("Frame", nil, p.bestCard)
        p.bestFrame:SetSize(38, 38)
        p.bestIcon = p.bestFrame:CreateTexture(nil, "ARTWORK")
        p.bestIcon:SetAllPoints()
    end
    p.bestFrame:SetPoint("LEFT", 12, 0)
    p.bestName = MF:CreateText(p.bestCard, "GameFontHighlight", "BOTTOMLEFT", 62, 11)
    p.best = MF:CreateText(p.bestCard, "GameFontHighlightLarge", "TOPRIGHT", -12, -12)
    p.best:SetJustifyH("RIGHT")
    p.bestTag = MF:CreateText(p.bestCard, "GameFontNormalSmall", "BOTTOMRIGHT", -12, 11)
    p.bestTag:SetTextColor(1, 0.5, 0)

    -- The outfit: one even grid, each piece edged in its quality, its fishing bonus on it
    if W and W.Header then
        p.gearLabel = W:Header(p, "Fishing outfit", W_INNER)
        p.gearLabel:SetPoint("TOPLEFT", W_PAD + 2, -312)
    else
        p.gearLabel = MF:CreateText(p, "GameFontNormal", "TOPLEFT", W_PAD, -312)
        p.gearLabel:SetText("Fishing outfit")
    end
    p.gearBonus = MF:CreateText(p, "GameFontHighlightSmall", "TOPRIGHT", -W_PAD, -313)
    p.gearBonus:SetJustifyH("RIGHT")
    p.items = {}
    local across = PER_ROW * ICON + (PER_ROW - 1) * GAP
    local left = W_PAD + math.floor((W_INNER - across) / 2)
    for i = 1, MAX_ITEMS do
        local b = CreateFrame("Button", nil, p, "BackdropTemplate")
        b:SetSize(ICON, ICON)
        local col, row = (i - 1) % PER_ROW, math.floor((i - 1) / PER_ROW)
        b:SetPoint("TOPLEFT", left + col * (ICON + GAP), -GEAR_TOP - row * (ICON + GAP))
        b:SetBackdrop({ bgFile = "Interface\\Buttons\\WHITE8X8", edgeFile = "Interface\\Buttons\\WHITE8X8", edgeSize = 1 })
        b:SetBackdropColor(0, 0, 0, 1)
        b.icon = b:CreateTexture(nil, "ARTWORK")
        b.icon:SetPoint("TOPLEFT", 2, -2)
        b.icon:SetPoint("BOTTOMRIGHT", -2, 2)
        b.icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
        b.plus = b:CreateFontString(nil, "OVERLAY", "NumberFontNormal")
        b.plus:SetPoint("BOTTOMRIGHT", -1, 2)
        b:SetHighlightTexture("Interface\\Buttons\\ButtonHilight-Square", "ADD")
        b:SetScript("OnEnter", function(self)
            if not self.item then return end
            GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
            if GameTooltip.SetItemByID then GameTooltip:SetItemByID(self.item.id) end
            GameTooltip:AddLine(" ")
            GameTooltip:AddLine((SLOT_NAMES[self.item.slot] or "Gear") .. (self.item.bonus > 0
                and ("  |cff3ee63e+" .. self.item.bonus .. " fishing|r") or ""), 1, 0.82, 0)
            GameTooltip:Show()
        end)
        b:SetScript("OnLeave", function() GameTooltip:Hide() end)
        b:Hide()
        p.items[i] = b
    end
    p.noGear = MF:CreateText(p, "GameFontDisableSmall", "TOPLEFT", W_PAD, -GEAR_TOP - 4)
    p.noGear:SetText("No fishing outfit on this permit.")

    p.issued = MF:CreateText(p, "GameFontDisableSmall", "TOPLEFT", W_PAD, -GEAR_TOP - 50)
    p.issued:SetWidth(W_INNER)
    p.issued:SetJustifyH("LEFT")
    p.link = MF:CreateButton(p, "Link in chat", 150, function() MF:LinkPermit() end)
    p.link:SetPoint("BOTTOMLEFT", W_PAD, 18)
    p.tackle = MF:CreateButton(p, "Tacklebox", 120, function() p:Hide() MF:OpenAnglingTools("tackle") end)
    p.tackle:SetPoint("BOTTOMRIGHT", -W_PAD, 18)
    return p
end

-- A piece's edge in its quality's colour, bronze while the game hasn't said
local function QualityEdge(b, id)
    local q = C_Item and C_Item.GetItemQualityByID and C_Item.GetItemQualityByID(id)
    local c = q and ITEM_QUALITY_COLORS and ITEM_QUALITY_COLORS[q]
    if c then b:SetBackdropBorderColor(c.r, c.g, c.b, 1) else b:SetBackdropBorderColor(0.5, 0.42, 0.25, 1) end
end

-- how: "mine", "linked" (a snapshot from chat) or "inspected" (just asked for)
function MF:ShowPermit(s, how)
    if not s then return end
    panel = panel or Build()
    self.permitPanel = panel
    panel.shown = s
    local rankIdx, _, nextXP = self:RankFor(s.xp or 0)
    local ladder = self:Ladder()
    local floor = ladder[rankIdx] and ladder[rankIdx].xp or 0
    panel.name:SetText(self:ShortName(s.owner))
    panel.guild:SetText(s.guild and ("<" .. s.guild .. ">") or "")
    panel.number:SetText("Permit No. " .. Number(self:AnglerKey(s.owner)))
    panel.rank:SetText(self:RankName(rankIdx))
    if nextXP then
        panel.xp:Set((s.xp or 0) - floor, nextXP - floor, ("%s / %s XP"):format(Big(s.xp), Big(nextXP)))
    else
        panel.xp:Set(1, 1, ("%s XP, top rank"):format(Big(s.xp)))
    end

    panel.skill:SetText(tostring(s.skill + (s.bonus or 0)))
    panel.skillTile.note:SetText(s.bonus > 0 and ("%d |cff3ee63e+%d|r"):format(s.skill, s.bonus) or "")
    panel.caught:SetText(Big(s.caught))
    local all = self.Count(self.FISH)
    panel.species:SetText(("%d |cff8f8f8fof %d|r"):format(s.species, all))
    panel.speciesBar:Set(s.species, all, "")
    panel.specimens:SetText(Big(s.specimens))

    if s.bestID then
        panel.bestIcon:SetTexture(self:FishIcon(s.bestID))
        panel.bestFrame:Show()
        panel.bestName:SetText(self:FishName(s.bestID) or "?")
        panel.best:SetText(self:Weight(s.bestW))
        panel.bestTag:SetText(s.bestSpec and "Specimen" or "")
    else
        panel.bestFrame:Hide()
        panel.bestName:SetText("|cff8f8f8fNone yet|r")
        panel.best:SetText("")
        panel.bestTag:SetText("")
    end

    table.sort(s.items, function(a, b) return a.slot < b.slot end)
    local total = 0
    for i, b in ipairs(panel.items) do
        local it = s.items[i]
        b.item = it
        if it then
            local icon = C_Item and C_Item.GetItemIconByID and C_Item.GetItemIconByID(it.id)
            b.icon:SetTexture(icon or "Interface\\Icons\\INV_Misc_QuestionMark")
            b.plus:SetText(it.bonus > 0 and ("|cff3ee63e+" .. it.bonus .. "|r") or "")
            QualityEdge(b, it.id)
            total = total + it.bonus
            b:Show()
        else
            b:Hide()
        end
    end
    panel.noGear:SetShown(#s.items == 0)
    panel.gearBonus:SetText(total > 0 and ("|cff3ee63e+%d fishing|r"):format(total) or "")

    local when = date and date("%d %b %Y, %H:%M", s.at) or ""
    panel.issued:SetText(how == "linked" and ("A snapshot from chat, issued " .. when .. ".")
        or how == "inspected" and ("Shown just now by their Fishing Log.")
        or "Your permit. Link it in chat, or anyone with The Fishing Log can right-click you and View Fishing Permit.")
    local mine = how == "mine"
    panel.link:SetShown(mine)
    panel.tackle:SetShown(mine)

    -- As tall as what's on it: the outfit's rows, then the note, then the buttons if they show
    local rows = math.max(1, math.ceil(#s.items / PER_ROW))
    local gearBottom = GEAR_TOP + rows * ICON + (rows - 1) * GAP
    local textHeight = math.max(12, panel.issued:GetStringHeight() or 12)
    panel.issued:ClearAllPoints()
    panel.issued:SetPoint("TOPLEFT", W_PAD, -(gearBottom + 14))
    panel:SetHeight(gearBottom + 14 + textHeight + (mine and 50 or 22))
    panel:Show()
end

function MF:ShowMyPermit() self:ShowPermit(self:PermitSnapshot(), "mine") end

-- ---------------------------------------------------------------------------
-- Ways in: /tfl permit, chat links, and right-clicking a player
-- ---------------------------------------------------------------------------
MF:Command("permit", "Other", "/tfl permit [name|link] - your fishing permit, someone else's, or link yours in chat",
    function(self, args, raw)
        raw = strtrim(tostring(raw or ""))
        if raw == "" then self:ShowMyPermit()
        elseif raw:lower() == "link" then self:LinkPermit()
        else self:RequestPermit(raw) end
    end)

local registered = false
MF:On("TFL_LOGIN", function(self)
    if registered then return end
    registered = true
    if type(ChatFrame_AddMessageEventFilter) == "function" then
        for _, event in ipairs({ "CHAT_MSG_GUILD", "CHAT_MSG_OFFICER", "CHAT_MSG_WHISPER", "CHAT_MSG_WHISPER_INFORM",
            "CHAT_MSG_PARTY", "CHAT_MSG_PARTY_LEADER", "CHAT_MSG_RAID", "CHAT_MSG_RAID_LEADER",
            "CHAT_MSG_CHANNEL", "CHAT_MSG_SAY", "CHAT_MSG_YELL" }) do
            ChatFrame_AddMessageEventFilter(event, function(_, kind, message, sender, ...)
                return false, self:FilterPermit(kind, message, sender), sender, ...
            end)
        end
    end
    if EventRegistry and type(EventRegistry.RegisterCallback) == "function" then
        EventRegistry:RegisterCallback("SetItemRef", function(_, link) self:OpenPermitLink(link) end, "TFLPermit")
    elseif type(hooksecurefunc) == "function" and type(SetItemRef) == "function" then
        hooksecurefunc("SetItemRef", function(link) self:OpenPermitLink(link) end)
    end
    -- Right-click a player: View Fishing Permit (the game's own menus, where it has them)
    if Menu and type(Menu.ModifyMenu) == "function" then
        for _, tag in ipairs({ "MENU_UNIT_PLAYER", "MENU_UNIT_TARGET", "MENU_UNIT_FRIEND", "MENU_UNIT_PARTY",
            "MENU_UNIT_RAID_PLAYER", "MENU_UNIT_FOCUS" }) do
            pcall(Menu.ModifyMenu, tag, function(_, root, context)
                local name = context and context.name
                if not name or (context.unit and UnitIsPlayer and not UnitIsPlayer(context.unit)) then return end
                local full = context.server and context.server ~= "" and (name .. "-" .. context.server) or name
                -- On Forever a unit's short name can leave the surname off (a party frame's
                -- menu gave "Thia" for Thia Typhus), and a whisper to half a name reaches
                -- nobody: the ask timed out as "not on 1.1.5". The unit's full name is whole.
                if context.unit and MF.UnitPlayerName then full = MF:UnitPlayerName(context.unit) or full end
                root:CreateDivider()
                root:CreateButton("View Fishing Permit", function() MF:RequestPermit(full) end)
            end)
        end
    end
end)
