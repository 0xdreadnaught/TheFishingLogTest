-- Placed: which anglers are on the same region and rule set as this character.
--
-- From build 29 the test build talks to the original addon. The original does not say which
-- region and rule set a player is on, and it keeps one pile of records for a whole account,
-- so what it passes on can come from any of them. A board for one region and rule set can
-- only be right if every name on it has been placed there. So:
--
--   * An angler is "placed" once there is a reason to say they are in this character's
--     world. A copy of the test build says so itself (the tag below). Anyone else is placed
--     when this character sees them in the open world, or hears them in guild, say or yell.
--   * A record counts only when its HOLDER is placed, whoever carried it here. Until then
--     it waits (db.unplaced, kept for the account) and goes on the board the moment the
--     holder is placed. Bounty scores from an unplaced angler are not stored; they come
--     round again. The XP list shows placed anglers only.
--   * A whisper or a channel message is NOT taken as proof: whether those cross rule sets
--     on Forever has not been measured. If they turn out not to, they can be added to
--     ROAD_PLACES and everything gets faster.
--
-- The tag: the last field of WHO, HERE, RASK and RACK1 from a test build is
--     !<world>,<build>,<finder channel>,<names that refused us>
-- The original reads the fields it knows and ignores the rest. The "!" lets a test build
-- find the field wherever it ends up, should the original add fields of its own later.
--
-- This rests on two things the game client says but nobody has checked across rule sets:
-- character names are unique in a region, and the open world, guild chat, say and yell do
-- not mix rule sets. If a tagged copy from another world is ever heard on one of those
-- roads, that road stops placing anyone and /tfl clientdiag says which.
local _, MF = ...

local ROAD_PLACES = { GUILD = true, SAY = true, YELL = true }
MF.ROAD_PLACES = ROAD_PLACES
MF.TAGGED_KINDS = { WHO = true, HERE = true, RASK = true, RACK1 = true }

local PLACED_MAX = 20000   -- names remembered per world; the longest unseen go first
local HELD_HOLDERS = 5000  -- anglers with records waiting
local HELD_EACH = 200      -- records waiting per angler

local elsewhere = {}       -- angler key -> the world code they gave, this session
local stats = { tag = 0, seen = 0, road = 0, held = 0, released = 0 }
local sinceCount = 0

-- Saved tables, made on first use. placed is this world's (World.lua swaps it with the
-- rest of a world's data); the other three are the account's.
local function Table(self, name)
    local db = self.db
    if name == "placed" then if type(db.placed) ~= "table" then db.placed = {} end return db.placed end
    if name == "unplaced" then if type(db.unplaced) ~= "table" then db.unplaced = {} end return db.unplaced end
    if name == "crossWorldRoads" then if type(db.crossWorldRoads) ~= "table" then db.crossWorldRoads = {} end return db.crossWorldRoads end
    if type(db.guidRealms) ~= "table" then db.guidRealms = {} end
    return db.guidRealms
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
    if code == "?" or mine == "?" then return true end -- one of us cannot tell: nothing is learned
    if code ~= mine then
        elsewhere[key] = code
        Table(self, "placed")[key] = nil
        -- How did someone from another world reach us? This is the measurement.
        local road = tostring(self.lastRoad or "?")
        local roads = Table(self, "crossWorldRoads")
        roads[road] = (tonumber(roads[road]) or 0) + 1
        return true
    end
    elsewhere[key] = nil
    self:PlaceAngler(sender, "tag")
    if self.NotePeerRefusals then self:NotePeerRefusals(sender, refused, finder) end
    if self.NotePeerChannel then self:NotePeerChannel(sender, finder) end
    return true
end

-- A message came down a road that only reaches this world.
function MF:NoteRoad(sender, road)
    if not self.db or not ROAD_PLACES[road or ""] then return end
    if Table(self, "crossWorldRoads")[road] then return end -- seen to cross: no longer proof
    if (road == "SAY" or road == "YELL") and type(IsInInstance) == "function" and IsInInstance() then return end
    self:PlaceAngler(sender, "road")
end

------------------------------------------------------------------------
-- Seen in the world
------------------------------------------------------------------------
local function See(self, unit)
    if not self.db or type(unit) ~= "string" then return end
    -- Battlegrounds and dungeons can mix worlds; the open world is taken not to.
    if type(IsInInstance) == "function" and IsInInstance() then return end
    -- Decided inside the pcall: in restricted moments the game hands back values an addon
    -- may not branch on, and that raises an error.
    local ok, there = pcall(function()
        if UnitIsPlayer(unit) and UnitIsVisible(unit) and not UnitIsUnit(unit, "player") then return 1 end
        return 0
    end)
    if not ok or there ~= 1 then return end
    local name = self.UnitPlayerName and self:UnitPlayerName(unit)
    if name then self:PlaceAngler(name, "seen") end
end
MF.SeeUnit = See
for event, unit in pairs({ UPDATE_MOUSEOVER_UNIT = "mouseover", PLAYER_TARGET_CHANGED = "target" }) do
    pcall(MF.On, MF, event, function(self) See(self, unit) end)
end
pcall(MF.On, MF, "NAME_PLATE_UNIT_ADDED", function(self, unit) See(self, unit) end)
pcall(MF.On, MF, "GROUP_ROSTER_UPDATE", function(self)
    for i = 1, 4 do See(self, "party" .. i) end
end)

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
    local segments = {}
    for world, segment in pairs(Table(self, "guidRealms")) do segments[#segments + 1] = tostring(world) .. " " .. tostring(segment) end
    table.sort(segments)
    return ("%d anglers placed here (this session: %d by tag, %d seen, %d by guild/say/yell) | waiting: %d records from %d anglers"
        .. " (held %d, released %d this session) | tagged senders from other worlds reached us by: %s | guid realm by world: %s")
        :format(self.Count(Table(self, "placed")), stats.tag, stats.seen, stats.road, waiting, anglers, stats.held, stats.released,
            #roads > 0 and table.concat(roads, ", ") or "none seen", #segments > 0 and table.concat(segments, ", ") or "none yet")
end

MF:On("TFL_LOGIN", function(self)
    -- This character is in its own world: its records count on its alts' boards here.
    if self.me then
        local key = self:AnglerKey(self.me)
        if key ~= "" then Table(self, "placed")[key] = GetServerTime() end
    end
    -- Does the realm part of a character's GUID differ between rule sets? If it does, every
    -- name the game hands us with a GUID could be placed at once. Collected, not used yet.
    local ok, guid = pcall(UnitGUID, "player")
    local segment = ok and type(guid) == "string" and guid:match("^Player%-(%d+)%-")
    if segment and self.worldKey and self.worldKey ~= "?" then Table(self, "guidRealms")[self.worldKey] = segment end
end)

MF:Command("placed", "Other", "/tfl placed [recheck] - who the addon can place on your region and rule set, and what is waiting",
    function(self, args, raw)
        if raw and raw:lower():match("^%s*recheck%s*$") then
            local moved, holders, kept = self:RecheckBoards()
            self:Print(("%d record%s from %d angler%s moved off this world's boards to wait until the addon can place them here.%s")
                :format(moved, moved == 1 and "" or "s", holders, holders == 1 and "" or "s",
                    kept > 0 and (" " .. kept .. " stayed because the waiting list is full.") or ""))
            if self.RefreshJournal then self:RefreshJournal() end
            return
        end
        self:Print(self:PlacedText())
    end)
