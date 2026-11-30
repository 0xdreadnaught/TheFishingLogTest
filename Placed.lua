-- Placed: which anglers are on the same region and rule set as this character.
--
-- From build 29 the test build talks to the original addon. The original does not say which
-- region and rule set a player is on, and it keeps one pile of records for a whole account,
-- so what it passes on can come from any of them. A board for one region and rule set can
-- only be right if every name on it has been placed there. The one thing that can be told
-- about a player running the original is this: an angler who is sharing with us right now,
-- and whom /who can find from this character, is in our world. So:
--
--   * An angler we hear from directly (an addon message, by any road) is put down to be
--     checked. An exact-name /who from this character that comes back with them places
--     them. One that does not leaves them unplaced; they are checked again if they are
--     still talking to us half an hour later. (The /who section below says what was seen
--     in game and how the checks are sent.)
--   * A record counts when its HOLDER is placed, whoever carried it here. A record passed
--     on for somebody else waits (db.unplaced, kept for the account) and goes on the board
--     the moment its holder is placed. Bounty scores from an unplaced angler are not
--     stored; they come round again. The XP list shows placed anglers only.
--   * Half of the anglers the original's own code asks for a sync each round (Records.lua,
--     AskKnownAnglers) are the ones whose records are waiting: the same number of whispers
--     as the original sends, some of them pointed at the people we need to hear from.
--   * A copy of the test build also says where it is (the tag below), and one that says it
--     is here is placed on its word. One that says it is somewhere else is not placed, is
--     not heard, and the road it reached us by is counted.
--
-- The tag: the last field of WHO, HERE, RASK and RACK1 from a test build is
--     !<world>,<build>,<finder channel>,<names that refused us>
-- The original reads the fields it knows and ignores the rest. The "!" lets a test build
-- find the field wherever it ends up, should the original add fields of its own later.
--
-- What was tried and dropped: placing players by sight (about one bystander in 77 held a
-- record, and it stored every name walked past), by the number in a character's GUID (it
-- is not the rule set: one character in a city saw nine different numbers around it), and
-- on being heard from alone (builds 31 and 32: nobody has shown that a whisper cannot
-- arrive from another rule set).
local ADDON, MF = ...

MF.TAGGED_KINDS = { WHO = true, HERE = true, RASK = true, RACK1 = true }

local PLACED_MAX = 20000   -- names remembered per world; the longest unheard go first
local HELD_HOLDERS = 5000  -- anglers with records waiting
local HELD_EACH = 200      -- records waiting per angler

local elsewhere = {}       -- angler key -> the world code they gave, this session
local askedAt = {}         -- angler key -> times a waiting holder has been asked this session
local stats = { tag = 0, who = 0, heard = 0, held = 0, released = 0, asked = 0 }
local toCheck = {}         -- angler key -> { name, heard = GetTime() }: heard from, waiting for a /who
local absent = {}          -- angler key -> GetTime() of the /who that did not find them
local sinceCount = 0

-- Saved tables, made on first use. placed is this world's (World.lua swaps it with the
-- rest of a world's data); the other two are the account's.
local function Table(self, name)
    local db = self.db
    if name == "placed" then if type(db.placed) ~= "table" then db.placed = {} end return db.placed end
    if name == "unplaced" then if type(db.unplaced) ~= "table" then db.unplaced = {} end return db.unplaced end
    if type(db.crossWorldRoads) ~= "table" then db.crossWorldRoads = {} end
    return db.crossWorldRoads
end

local function Prune(placed)
    local list = {}
    for key, at in pairs(placed) do list[#list + 1] = { key = key, at = tonumber(at) or 0 } end
    if #list <= PLACED_MAX then return end
    table.sort(list, function(a, b) return a.at < b.at end)
    for i = 1, #list - math.floor(PLACED_MAX * 0.9) do placed[list[i].key] = nil end
end

-- This angler is in the world this character is in. True when that is news.
function MF:PlaceAngler(name, how)
    if not self.db or type(name) ~= "string" then return false end
    local key = self:AnglerKey(name)
    if key == "" or elsewhere[key] then return false end
    local placed = Table(self, "placed")
    local new = placed[key] == nil
    placed[key] = GetServerTime()
    if not new then return false end
    stats[how] = (stats[how] or 0) + 1
    sinceCount = sinceCount + 1
    if sinceCount >= 500 then sinceCount = 0 Prune(placed) end
    self:ReleaseHeld(key)
    return true
end

function MF:HolderPlaced(name)
    if not self.db or type(name) ~= "string" then return false end
    if self:IsMe(name) then return true end
    local key = self:AnglerKey(name)
    return key ~= "" and not elsewhere[key] and Table(self, "placed")[key] ~= nil
end

function MF:SenderElsewhere(sender)
    return type(sender) == "string" and elsewhere[self:AnglerKey(sender)] ~= nil
end

-- An addon message has just arrived from this angler (Comm.lua, Dispatch). That makes them
-- worth a /who; it does not place them.
local WHO_AGAIN = 1800 -- an angler /who did not find is not looked for again for this long
function MF:NoteSender(sender)
    if not self.db or type(sender) ~= "string" or self:IsMe(sender) then return end
    local key = self:AnglerKey(sender)
    if key == "" or elsewhere[key] then return end
    local placed = Table(self, "placed")
    if placed[key] then placed[key] = GetServerTime() return end
    local now = GetTime()
    if absent[key] and now - absent[key] < WHO_AGAIN then return end
    if not toCheck[key] then stats.heard = stats.heard + 1 end
    toCheck[key] = { name = sender, heard = now }
end

------------------------------------------------------------------------
-- The tag
------------------------------------------------------------------------
function MF:WorldTag()
    return "!" .. tostring(self.worldCode or "?") .. "," .. (self.BuildNumber and self.BuildNumber() or "") .. ","
        .. (self.FinderChannelForWire and self:FinderChannelForWire() or "") .. ","
        .. (self.RefusedChannelsForWire and self:RefusedChannelsForWire() or "")
end

-- True when the field is a tag (and so not for the message's own handler).
function MF:NoteWorldTag(sender, field)
    if type(field) ~= "string" or #field > 48 then return false end
    local code, build, finder, refused = field:match("^!([0-9a-z?]),(%d*),([0-9a-z]*),([0-9a-z%.]*)$")
    if not code then return false end
    if not self.db or type(sender) ~= "string" or self:IsMe(sender) then return true end
    local key, mine = self:AnglerKey(sender), self.worldCode or "?"
    if key == "" then return true end
    if self.NoteBuild then self:NoteBuild(sender, build) end
    if code == "?" or mine == "?" then return true end -- one of us cannot tell: the tag says nothing
    if code ~= mine then
        elsewhere[key] = code
        toCheck[key] = nil
        Table(self, "placed")[key] = nil
        -- Someone from another world reached us. The rule this file rests on says that
        -- cannot happen, so which road it came by is kept for /tfl placed.
        local road = tostring(self.lastRoad or "?")
        local roads = Table(self, "crossWorldRoads")
        roads[road] = (tonumber(roads[road]) or 0) + 1
        return true
    end
    elsewhere[key] = nil
    toCheck[key] = nil
    self:PlaceAngler(sender, "tag")
    if self.NotePeerRefusals then self:NotePeerRefusals(sender, refused, finder) end
    if self.NotePeerChannel then self:NotePeerChannel(sender, finder) end
    return true
end

------------------------------------------------------------------------
-- Records waiting for their holder to be placed
------------------------------------------------------------------------
local function Better(old, w, t) return not old or w > old.w or (w == old.w and t < old.t) end

-- True when the record is now waiting (or a better one of the same kind already was).
function MF:HoldRecord(key, mapID, itemID, w, holder, t, spec)
    if not self.db then return false end
    local held = Table(self, "unplaced")
    local hk = self:AnglerKey(holder)
    if hk == "" then return false end
    local e = held[hk]
    if not e then
        if self.Count(held) >= HELD_HOLDERS then
            local oldest, oldestAt
            for k, v in pairs(held) do
                if not oldestAt or (v.at or 0) < oldestAt then oldest, oldestAt = k, v.at or 0 end
            end
            if oldest then held[oldest] = nil end
        end
        e = { n = holder, r = {} }
        held[hk] = e
    end
    e.at = GetServerTime()
    if #holder > #(e.n or "") then e.n = holder end
    -- The best of each fish at each water, per season: that is all a board can use.
    local slot = key .. "#" .. itemID .. "#" .. tostring(self.SeasonID and self:SeasonID(t) or "")
    local old = e.r[slot]
    if old and not Better(old, w, t) then return true end
    if not old and self.Count(e.r) >= HELD_EACH then return false end
    e.r[slot] = { k = key, i = itemID, w = w, t = t, m = mapID or 0, s = spec and 1 or nil }
    if not old then stats.held = stats.held + 1 end
    return true
end

function MF:ReleaseHeld(holderKey)
    local held = self.db and self.db.unplaced
    local e = type(held) == "table" and held[holderKey]
    if not e then return 0 end
    held[holderKey] = nil
    local n = 0
    for _, r in pairs(e.r or {}) do
        local all, season = self:MergeRecord(r.k, r.m ~= 0 and r.m or nil, r.i, r.w, e.n, r.t, r.s == 1)
        if all or season then n = n + 1 end
    end
    stats.released = stats.released + n
    return n
end

-- Who to ask when the original next whispers anglers for a sync: the holders whose records
-- are waiting, fewest tries first, then the most records. Records.lua gives them half of
-- each round. A holder who has not answered three asks this session is left alone.
local ASK_TRIES = 3
function MF:WaitingHoldersToAsk()
    local out = {}
    if not self.db or type(self.db.unplaced) ~= "table" then return out end
    for key, e in pairs(self.db.unplaced) do
        local tries = askedAt[key] or 0
        if type(e) == "table" and type(e.n) == "string" and not elsewhere[key] and tries < ASK_TRIES then
            out[#out + 1] = { key = key, name = self:ShortName(e.n), tries = tries, records = self.Count(e.r or {}) }
        end
    end
    table.sort(out, function(x, y)
        if x.tries ~= y.tries then return x.tries < y.tries end
        if x.records ~= y.records then return x.records > y.records end
        return x.key < y.key
    end)
    return out
end
function MF:NoteHolderAsked(key)
    askedAt[key] = (askedAt[key] or 0) + 1
    stats.asked = stats.asked + 1
end

-- Records already on this world's boards whose holder has not been placed go to the waiting
-- list. Nothing is deleted: each comes back when its holder is placed. /tfl placed recheck
function MF:RecheckBoards()
    local moved, kept, holders = 0, 0, {}
    for key, s in pairs(self.db.spots or {}) do
        local mapID = self.SpotRecordMap and self:SpotRecordMap(key) or nil
        for _, fish in ipairs({ s.fish or {}, s.season or {} }) do
            for id, rec in pairs(fish) do
                if type(rec) == "table" and type(rec.h) == "string" and type(rec.w) == "number"
                    and type(rec.t) == "number" and not self:HolderPlaced(rec.h) then
                    if self:HoldRecord(key, mapID, id, rec.w, rec.h, rec.t, rec.s) then
                        fish[id] = nil
                        moved = moved + 1
                        holders[self:AnglerKey(rec.h)] = true
                    else
                        kept = kept + 1
                    end
                end
            end
        end
    end
    return moved, self.Count(holders), kept
end

------------------------------------------------------------------------
-- /who: is an angler we have heard from on this rule set?
------------------------------------------------------------------------
-- Seen in game, once (2026-11-29): /who for a player's name found her from a character on
-- her rule set, and from a character on another rule set it listed other people with
-- names like hers and not her. So a /who that comes back with the angler is the proof.
--
-- The game only lets a /who go out while the player is pressing a key or a mouse button,
-- and about one in five seconds, so a check rides on the player's own input: a click on
-- the world, a press of the cast key, or typing /tfl placed. Nothing is sent from a timer.
-- The answer is read from the event and kept out of the chat window and the Who panel;
-- a /who the player sends themselves always wins and ours steps aside.
--
-- The first check of a session is for this character, which is certainly here: it shows
-- which way of writing a name /who answers to. If none finds us, nobody is checked.
local WHO_EVENT = "WHO_LIST_UPDATE"
local WHO_GAP, WHO_TIMEOUT, WHO_BACKOFF = 6, 8, 60
local who = { sent = 0, answered = 0, absent = 0, silent = 0, by = {} }
local whoPending, whoReadyAt, whoForm, whoTry, whoBroken, whoSilentRun = nil, 0, nil, 1, false, 0
local whoSending, whoRouting, whoRouteSeen = false, false, nil
local badSource = {}

local function Secret(v) return type(issecretvalue) == "function" and issecretvalue(v) end
local function Spaced(self, name) return (tostring(self:ShortName(name)):gsub("%-", " ")) end
-- The ways of asking for one name, tried in this order on ourselves.
local FORMS = {
    { "exact", function(spaced)
        if type(WHO_TAG_EXACT) ~= "string" or Secret(WHO_TAG_EXACT) then return end
        local link
        if C_NameUtil and C_NameUtil.ReplaceSurnameSeparatorWithLinkSeparator then
            local ok, made = pcall(C_NameUtil.ReplaceSurnameSeparatorWithLinkSeparator, spaced)
            if ok and type(made) == "string" and not Secret(made) and made ~= "" then link = made end
        end
        return WHO_TAG_EXACT .. (link or (spaced:gsub(" ", "-")))
    end },
    { "name", function(spaced) return (type(WHO_TAG_NAME) == "string" and not Secret(WHO_TAG_NAME) and WHO_TAG_NAME or "n-") .. '"' .. spaced .. '"' end },
    { "plain", function(spaced) return spaced end },
}

local function WhoShown()
    local function Up(f)
        if not f or type(f.IsVisible) ~= "function" then return false end
        local ok, up = pcall(f.IsVisible, f)
        return ok and up == true
    end
    return Up(LFGWhoListFrame) or Up(WhoFrame)
end
local function Route(toUI)
    whoRouting = true
    local ok = pcall(C_FriendList.SetWhoToUi, toUI)
    whoRouting = false
    return ok
end
local function RouteNow()
    if C_FriendList.GetWhoToUi then
        local ok, route = pcall(C_FriendList.GetWhoToUi)
        if ok and type(route) == "boolean" then return route end
    end
    if whoRouteSeen ~= nil then return whoRouteSeen end
    return WhoShown()
end
-- The game's own panels would open on our answer: they stop listening until it is in.
local function Mute(op, frame)
    if not frame or type(frame.IsEventRegistered) ~= "function" then return true end
    local ok, on = pcall(frame.IsEventRegistered, frame, WHO_EVENT)
    if not ok then return false end
    if not on then return true end
    op.muted[#op.muted + 1] = frame
    if not pcall(frame.UnregisterEvent, frame, WHO_EVENT) then return false end
    local ok2, still = pcall(frame.IsEventRegistered, frame, WHO_EVENT)
    return ok2 and not still
end
local function Restore(op)
    if op.restored then return end
    op.restored = true
    if op.routeChanged then Route(WhoShown() or op.route) end
    for _, frame in ipairs(op.muted) do pcall(frame.RegisterEvent, frame, WHO_EVENT) end
end
-- later: after the game has finished handing this answer round, so its panels never see it
local function Finish(op, later)
    if whoPending == op then whoPending = nil end
    if later then C_Timer.After(0, function() Restore(op) end) else Restore(op) end
end
local function Silent()
    local op = whoPending
    if not op then return end
    Finish(op, false)
    who.silent = who.silent + 1
    whoSilentRun = whoSilentRun + 1
    if whoSilentRun >= 3 then whoReadyAt = GetTime() + WHO_BACKOFF end
end

local function NextToCheck(self)
    if not whoForm then return { key = self:AnglerKey(self.me), name = self.me, own = true } end
    local best
    for key, e in pairs(toCheck) do
        if not best or e.heard > best.heard or (e.heard == best.heard and key < best.key) then best = { key = key, name = e.name, heard = e.heard } end
    end
    return best
end

-- Called while the player is pressing something. True when a /who went out.
function MF:WhoPulse(source)
    if not self.db or not self.me or badSource[source] then return false end
    local now = GetTime()
    if whoPending then
        if now < whoPending.deadline then return false end
        Silent()
    end
    if whoBroken or now < whoReadyAt then return false end
    local fl = C_FriendList
    if not (fl and fl.SendWho and fl.SetWhoToUi and fl.GetNumWhoResults and fl.GetWhoInfo) then return false end
    if (InCombatLockdown and InCombatLockdown()) or WhoShown() then return false end
    local e = NextToCheck(self)
    if not e then return false end
    local form = FORMS[whoForm or whoTry]
    local query = form and form[2](Spaced(self, e.name))
    if not query then
        -- this client cannot write a name that way: on to the next
        if e.own then whoTry = whoTry + 1 if whoTry > #FORMS then whoBroken = true end end
        return false
    end
    local op = { key = e.key, name = e.name, own = e.own, source = source, form = whoForm or whoTry, muted = {},
        deadline = now + WHO_TIMEOUT, route = RouteNow() }
    if not (Mute(op, LFGWhoListFrame) and Mute(op, FriendsFrame) and Mute(op, WhoFrame)) then Restore(op) return false end
    op.routeChanged = not op.route
    if not Route(true) then Restore(op) return false end
    whoPending, whoReadyAt = op, now + WHO_GAP
    whoSending = true
    local origin = Enum and Enum.SocialWhoOrigin and Enum.SocialWhoOrigin.Social
    local ok
    if origin ~= nil then ok = pcall(fl.SendWho, query, origin) else ok = pcall(fl.SendWho, query) end
    whoSending = false
    if not ok or whoPending ~= op then
        Finish(op, false)
        return false
    end
    who.sent = who.sent + 1
    C_Timer.After(WHO_TIMEOUT, function() if whoPending == op and GetTime() >= op.deadline then Silent() end end)
    return true
end

MF:On(WHO_EVENT, function(self)
    local op = whoPending
    if not op then return end
    local found = false
    pcall(function()
        local n = C_FriendList.GetNumWhoResults()
        if type(n) ~= "number" or Secret(n) then return end
        for i = 1, n do
            local info = C_FriendList.GetWhoInfo(i)
            local name = type(info) == "table" and info.fullName or info
            -- the whole name, letter for letter: /who also lists names that only start the same
            if type(name) == "string" and not Secret(name) and self:AnglerKey(name) == op.key then found = true break end
        end
    end)
    Finish(op, true)
    who.answered = who.answered + 1
    who.by[op.source] = (who.by[op.source] or 0) + 1
    whoSilentRun = 0
    if op.own then
        if found then whoForm = op.form
        else whoTry = whoTry + 1 if whoTry > #FORMS then whoBroken = true end end
        return
    end
    toCheck[op.key] = nil
    if found then
        absent[op.key] = nil
        self:PlaceAngler(op.name, "who")
    else
        who.absent = who.absent + 1
        absent[op.key] = GetTime()
    end
end)

-- The game says it stopped us: that way of sending is not tried again this session.
local function Blocked(self, owner, action)
    if owner ~= ADDON or type(action) ~= "string" then return end
    if not (action:find("SendWho", 1, true) or action:find("SetWhoToUi", 1, true)) then return end
    local op = whoPending
    if op then
        badSource[op.source] = true
        Finish(op, false)
    end
end
MF:On("ADDON_ACTION_BLOCKED", Blocked)
MF:On("ADDON_ACTION_FORBIDDEN", Blocked)

if type(hooksecurefunc) == "function" and C_FriendList and C_FriendList.SendWho and C_FriendList.SetWhoToUi then
    -- The player's own /who (or another addon's): ours steps aside so they get their answer.
    hooksecurefunc(C_FriendList, "SendWho", function()
        if whoSending then return end
        whoReadyAt = GetTime() + WHO_GAP
        if whoPending then Finish(whoPending, false) end
    end)
    hooksecurefunc(C_FriendList, "SetWhoToUi", function(toUI)
        if type(toUI) == "boolean" and not Secret(toUI) then whoRouteSeen = toUI end
        if whoPending and not whoRouting then
            whoPending.routeChanged = false
            Finish(whoPending, false)
        end
    end)
end

-- Where the player's input reaches us: clicks on the world, and the cast key's buttons.
local hooked = {}
function MF:HookWhoInput()
    local function Hook(frame, script, source)
        if not frame or hooked[frame] or type(frame.HookScript) ~= "function" then return end
        hooked[frame] = pcall(frame.HookScript, frame, script, function() pcall(MF.WhoPulse, MF, source) end)
    end
    Hook(WorldFrame, "OnMouseDown", "click")
    Hook(self.castBindButton, "PostClick", "cast")
    Hook(_G.TheFishingLogCastGuard, "PostClick", "cast")
end

function MF:WhoText()
    local by = {}
    for source, n in pairs(who.by) do by[#by + 1] = source .. " " .. n end
    table.sort(by)
    local state = whoBroken and "could not find this character: nobody can be checked"
        or (whoForm and ("names asked as: " .. FORMS[whoForm][1]) or "not yet tried on this character")
    return ("%d heard from and waiting for a /who | /who this session: %d sent, %d answered (%s), %d found here, %d not found, %d no answer | %s")
        :format(MF.Count(toCheck), who.sent, who.answered, #by > 0 and table.concat(by, ", ") or "none", stats.who, who.absent, who.silent, state)
end

------------------------------------------------------------------------
-- Telling the player and the tester
------------------------------------------------------------------------
function MF:PlacedText()
    if not self.db then return "no saved data yet" end
    local waiting, anglers = 0, 0
    for _, e in pairs(Table(self, "unplaced")) do
        anglers = anglers + 1
        waiting = waiting + self.Count(e.r or {})
    end
    local roads, crossed = {}, Table(self, "crossWorldRoads")
    for road, n in pairs(crossed) do roads[#roads + 1] = tostring(road):lower() .. " " .. tostring(n) end
    table.sort(roads)
    return ("%d anglers placed here (this session: %d found by /who, %d test builds) | %s | waiting: %d records from %d anglers"
        .. " (this session: %d held, %d released, %d waiting holders asked) | test builds on another world that reached us: %s")
        :format(self.Count(Table(self, "placed")), stats.who, stats.tag, self:WhoText(), waiting, anglers, stats.held, stats.released, stats.asked,
            #roads > 0 and table.concat(roads, ", ") or "none")
end

-- Builds 29 to 32 placed anglers by sight, by character ID, and on being heard from alone.
-- Lists made that way are emptied once, in every world, so that everyone on them has been
-- found by /who or said where they are.
-- No record is lost: anything on a board stays there (/tfl placed recheck is the player's
-- choice), and anything waiting keeps waiting.
local RULE = 3
function MF:ResetPlacedForRule()
    local db = self.db
    if not db or db.placedRule == RULE then return false end
    db.placedRule = RULE
    local had = type(db.placed) == "table" and next(db.placed) ~= nil
    db.placed = {}
    for _, parked in pairs(type(db.worlds) == "table" and db.worlds or {}) do
        if type(parked) == "table" and type(parked.placed) == "table" then
            had = had or next(parked.placed) ~= nil
            parked.placed = {}
        end
    end
    db.guidRealms = nil -- build 30's measurement
    return had
end

MF:On("TFL_LOGIN", function(self)
    self:ResetPlacedForRule()
    self:HookWhoInput()
    if C_Timer and C_Timer.After then C_Timer.After(15, function() MF:HookWhoInput() end) end -- the cast buttons are made after login
    -- This character is in its own world: its records count on its alts' boards here.
    if self.me then
        local key = self:AnglerKey(self.me)
        if key ~= "" then Table(self, "placed")[key] = GetServerTime() end
    end
end)

MF:Command("placed", "Other", "/tfl placed [recheck] - who the addon can place on your region and rule set, and what is waiting (also sends one /who check)",
    function(self, args, raw)
        if raw and raw:lower():match("^%s*recheck%s*$") then
            local moved, holders, kept = self:RecheckBoards()
            self:Print(("%d record%s from %d angler%s moved off this world's boards to wait until the addon hears from them.%s")
                :format(moved, moved == 1 and "" or "s", holders, holders == 1 and "" or "s",
                    kept > 0 and (" " .. kept .. " stayed because the waiting list is full.") or ""))
            if self.RefreshJournal then self:RefreshJournal() end
            return
        end
        -- typing this is a key press: one check goes out with it, and the line shows where things stand
        self:HookWhoInput()
        local sent = self:WhoPulse("command")
        self:Print(self:PlacedText() .. (sent and " | a /who has just gone out; type this again in a few seconds" or ""))
    end)
