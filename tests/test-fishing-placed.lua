-- Placed.lua with the real Comm and Records modules: which anglers count for this region and
-- rule set, records waiting for their holder, and an untouched 1.1.6 on the other end.
-- Run from the repository root:  node tests/lua-parser/node_modules/fengari-node-cli/src/lua-cli.js tests/test-fishing-placed.lua
local F = assert(loadfile("tests/fishing-sync-fixture.lua"))()
local UPSTREAM = "tests/upstream-1.1.6/"
local failures = 0
local wire = {}
InCombatLockdown = function() return false end
C_ChatInfo = {
    RegisterAddonMessagePrefix = function() end,
    SendAddonMessage = function(prefix, msg, road, to) wire[#wire + 1] = { prefix = prefix, msg = msg, road = road, to = to } return 0 end,
}

local function Client(name, code, source)
    F.setTime(100); F.clear(); wire = {}
    local c = F.Client(name or "Local", false)
    assert(loadfile((source or "") .. "Comm.lua"))("TheFishingLogTest", c)
    c.listeners.TFL_INIT[1](c)
    local pump = F.pump()
    assert(loadfile((source or "") .. "Records.lua"))("TheFishingLogTest", c)
    c.gapsSent = 0
    if not source then
        assert(loadfile("Placed.lua"))("TheFishingLogTest", c)
        c.worldCode, c.worldKey = code or "1", "US-PvP"
        c.BuildNumber = function() return "29" end
    end
    return c, pump
end
local function test(name, fn)
    local ok, err = pcall(fn)
    if ok then print("PASS: " .. name) else failures = failures + 1; print("FAIL: " .. name .. ": " .. tostring(err)) end
end
local T = 1800000000
local function fish(c, key) local s = c.db.spots[key] return s and s.fish or {} end
local function entry(key, id, weight, holder) return table.concat({ key, id, weight, holder, T, 0, 1, key, 0, 0, "H" }, ",") end
local function hear(c, who, payload, road) c:Fire("CHAT_MSG_ADDON", c.PREFIX, "LIVE1~1~" .. payload, road or "WHISPER", who) end

test("a record waits until its holder is placed, whoever carried it here", function()
    local c = Client()
    -- our own always counts
    assert(c:MergeRecord("a1", 1, 1001, 5, "Local", T, false) == true and fish(c, "a1")[1001].h == "Local")
    -- a stranger's does not, yet
    assert(c:MergeRecord("a1", 1, 1002, 9, "Stranger", T, false) == nil and fish(c, "a1")[1002] == nil)
    assert(c.db.unplaced.stranger and c.Count(c.db.unplaced.stranger.r) == 1, "the record should be waiting")
    assert(c.recordRefusals["holder not placed in this world yet"] == 1)
    -- heard again, lighter and heavier: one slot, the best
    c:MergeRecord("a1", 1, 1002, 7, "Stranger", T, false); c:MergeRecord("a1", 1, 1002, 11, "Stranger", T, false)
    c:MergeRecord("a2", 1, 1002, 3, "Stranger", T, true)
    assert(c.Count(c.db.unplaced.stranger.r) == 2)
    -- a book whispered by someone we have never heard from: it carries its sender's own record, one of
    -- an angler heard from earlier, and one of an angler we have never heard from
    hear(c, "Earlier Friend", "RTALLY~1:1")
    hear(c, "Carrier", "RBOOK~" .. entry("a3", 1003, 4, "Earlier Friend") .. ";" .. entry("a3", 1004, 6, "Nobody Known") .. ";" .. entry("a3", 1005, 8, "Carrier"))
    assert(fish(c, "a3")[1005] and fish(c, "a3")[1005].h == "Carrier", "whoever is sharing with us right now is here: their own record counts")
    assert(fish(c, "a3")[1003] and fish(c, "a3")[1003].h == "Earlier Friend", "a placed holder's record counts whoever carries it")
    assert(fish(c, "a3")[1004] == nil and c.db.unplaced.nobodyknown, "a record passed on for someone we have not heard from waits")
    -- the stranger sends us anything at all: everything of theirs goes on the board at once
    hear(c, "Stranger", "RTALLY~1:1")
    assert(c:HolderPlaced("Stranger") and c.db.unplaced.stranger == nil)
    assert(fish(c, "a1")[1002].w == 11 and fish(c, "a2")[1002].w == 3 and fish(c, "a2")[1002].s == true, "released records should be on the board")
    assert(c:PlaceAngler("Stranger", "direct") == false, "placing twice is not news")
    assert(c:MergeRecord("a1", 1, 1002, 12, "Stranger", T, false) == true, "and from now on theirs merge straight away")
    assert(c:PlacedText():find("3 anglers placed here (this session: 3 heard from directly, 0 test builds)", 1, true)
        and c:PlacedText():find("waiting: 1 records from 1 anglers", 1, true), c:PlacedText())
end)

test("heard from by any road is placed; a test build that says it is elsewhere is not, and the road is counted", function()
    local c = Client()
    c.handlers.TESTPING = function() end
    for road, who in pairs({ GUILD = "Guildmate", SAY = "Neighbour", YELL = "Loud One", WHISPER = "Whisperer", CHANNEL = "Member", PARTY = "Party Member", RAID = "Raider" }) do
        hear(c, who, "TESTPING~1", road)
        assert(c:HolderPlaced(who), who .. " reached us by " .. road .. " and should be placed")
    end
    hear(c, "Local", "TESTPING~1", "GUILD") -- our own echo
    assert(c.Count(c.db.placed) == 7)
    -- a test build that says it is on another world: not placed, not heard, and taken off the list if it was on it
    hear(c, "Wrong World", "TESTPING~1", "WHISPER")
    assert(c:HolderPlaced("Wrong World"))
    hear(c, "Wrong World", "WHO~1.1.6~!0,29,,", "WHISPER")
    hear(c, "Wrong World", "TESTPING~1", "WHISPER")
    assert(not c:HolderPlaced("Wrong World") and c.db.placed.wrongworld == nil and c.db.crossWorldRoads.WHISPER == 1 and c.otherWorldsHeard == 2)
    assert(c:PlacedText():find("another world that reached us: whisper 1", 1, true), c:PlacedText())
    assert(c:MergeRecord("a1", 1, 1001, 9, "Wrong World", T, false) == nil and fish(c, "a1")[1001] == nil, "their records wait like anyone's we cannot place")
end)

test("half of each round of asks goes to anglers whose records are waiting, fewest tries first", function()
    local c = Client()
    function c:AnglerVersion() end
    function c:MapID() return 1 end
    function c:RequestPools() end
    function c:RequestFrenzyObservations() end
    c.db.settings.channel = true
    c.db.anglerTips = {}
    local known = {}
    for i = 1, 6 do known[i] = { key = "known" .. i, name = "Known " .. i, at = os.time() - i } end
    function c:AnglersSeen() local copy = {} for i, k in ipairs(known) do copy[i] = k end return copy end
    -- three holders with records waiting: Big has two, the others one each
    c:MergeRecord("a1", 1, 1001, 9, "Big Holder", T, false); c:MergeRecord("a2", 1, 1001, 8, "Big Holder", T, false)
    c:MergeRecord("a1", 1, 1002, 7, "Small Holder", T, false); c:MergeRecord("a1", 1, 1003, 6, "Third Holder", T, false)
    local pump = F.pump()
    local function round()
        wire = {}
        local asked = c:AskKnownAnglers()
        F.flush()
        for _ = 1, 12 do F.advance(1); pump() end
        local to = {}
        for _, m in ipairs(wire) do if m.msg:find("~RASK~", 1, true) then to[#to + 1] = m.to end end
        table.sort(to)
        return asked, table.concat(to, ", ")
    end
    local asked, to = round()
    assert(asked == 4 and to == "Big Holder, Known 1, Known 2, Small Holder", "asked " .. asked .. ": " .. to)
    for _, m in ipairs(wire) do assert(m.road == "WHISPER" and m.prefix == "FishingLog") end
    -- the next round, once the original's own fifteen minutes are up: the holder not yet tried, then the others again
    F.advance(901)
    asked, to = round()
    assert(to:find("Third Holder", 1, true) and to:find("Big Holder", 1, true), to)
    -- one of them answers: placed, records on the board, no longer asked for
    hear(c, "Big-Holder", "RACK1~1~1~1~1.1.6")
    assert(c:HolderPlaced("Big Holder") and fish(c, "a1")[1001].w == 9 and fish(c, "a2")[1001].w == 8 and c.db.unplaced.bigholder == nil)
    -- holders who never answer are left alone after three asks in a session
    for _ = 1, 4 do F.advance(901); round() end
    F.advance(901)
    asked, to = round()
    assert(not to:find("Holder", 1, true) and asked == 4, "should be back to the original's own choice: " .. to)
    assert(c:PlacedText():find("waiting holders asked", 1, true))
end)

test("lists built by sight or character ID are emptied once, in every world; boards and waiting records stay", function()
    local c = Client()
    c.db.placedRule = nil
    c.db.placed = { seenonce = 5, seentwice = 6 }
    c.db.worlds = { ["US-Normal"] = { placed = { seenthere = 7 }, spots = { a9 = { fish = {} } } } }
    c.db.guidRealms = { ["US-PvP"] = "6800" }
    c:MergeRecord("a1", 1, 1001, 9, "Seen Once", T, false) -- placed under the old rule: on the board
    c:MergeRecord("a1", 1, 1002, 9, "Never Seen", T, false) -- waiting
    assert(c:ResetPlacedForRule() == true)
    assert(next(c.db.placed) == nil and next(c.db.worlds["US-Normal"].placed) == nil and c.db.worlds["US-Normal"].spots.a9 and c.db.guidRealms == nil)
    assert(fish(c, "a1")[1001].h == "Seen Once" and c.db.unplaced.neverseen, "nothing on a board or waiting is touched")
    assert(not c:HolderPlaced("Seen Once") and c:HolderPlaced("Local"))
    -- once only
    hear(c, "Heard Since", "RTALLY~1:1")
    assert(c:ResetPlacedForRule() == false and c:HolderPlaced("Heard Since"))
end)

test("placed anglers are this world's; what is waiting is the account's", function()
    local c = Client()
    c:PlaceAngler("Here", "direct"); c:MergeRecord("a1", 1, 1001, 9, "Not Yet", T, false)
    assert(type(c.db.placed) == "table" and type(c.db.unplaced) == "table")
    local world = assert(loadfile("World.lua"))
    local w = { On = function() end, Print = function() end }
    world("TheFishingLogTest", w)
    local function has(list, key) for _, k in ipairs(list) do if k == key then return true end end return false end
    assert(has(w.WORLD_KEYS, "placed") and not has(w.ACCOUNT_KEYS, "placed"))
    for _, key in ipairs({ "unplaced", "crossWorldRoads" }) do
        assert(has(w.ACCOUNT_KEYS, key) and not has(w.WORLD_KEYS, key), key)
    end
end)

test("/tfl placed recheck moves unplaced holders' records off the boards and loses nothing", function()
    local c = Client()
    c:PlaceAngler("Old Friend", "direct"); c:PlaceAngler("Seen Once", "direct")
    c:MergeRecord("a1", 1, 1001, 9, "Old Friend", T, false)
    c:MergeRecord("a1", 1, 1002, 7, "Seen Once", T, false)
    c:MergeRecord("a1", 1, 1003, 5, "Local", T, false)
    c.db.placed.oldfriend = nil -- as records from before build 29 are: on the board, holder never placed
    local moved, holders, kept = c:RecheckBoards()
    assert(moved == 2 and holders == 1 and kept == 0, moved .. " moved from " .. holders) -- the all-time and the season entry
    assert(fish(c, "a1")[1001] == nil and fish(c, "a1")[1002] and fish(c, "a1")[1003], "only the unplaced holder's record should leave")
    assert(c.db.spots.a1.season[1001] == nil and c.Count(c.db.unplaced.oldfriend.r) == 1)
    c:PlaceAngler("Old Friend", "direct")
    assert(fish(c, "a1")[1001].w == 9 and c.db.spots.a1.season[1001].w == 9 and c.db.unplaced.oldfriend == nil)
end)

test("the tag rides on WHO, HERE, RASK and RACK1 only, and a long message still splits", function()
    local c, pump = Client()
    c:Whisper("Peer", "RASK", "ACK1", 1, 1, 1, "1.1.6")
    c:Whisper("Peer", "RACK1", 1, 1, 1, "1.1.6")
    c:Whisper("Peer", "RBOOK", entry("a1", 1001, 4, "Local"))
    c:Whisper("Peer", "RTALLY", "1:2")
    for _ = 1, 12 do F.advance(1); pump() end
    local by = {}
    for _, m in ipairs(wire) do by[m.msg:match("^LIVE1~1~([^~]+)")] = m.msg end
    assert(by.RASK == "LIVE1~1~RASK~ACK1~1~1~1~1.1.6~!1,29,,", tostring(by.RASK))
    assert(by.RACK1 == "LIVE1~1~RACK1~1~1~1~1.1.6~!1,29,,", tostring(by.RACK1))
    assert(by.RBOOK and not by.RBOOK:find("!", 1, true) and by.RTALLY == "LIVE1~1~RTALLY~1:2", tostring(by.RTALLY))
    for _, m in ipairs(wire) do assert(m.prefix == "FishingLog" and #m.msg <= 250, m.prefix) end
    -- something that only looks like a tag is the message's own business
    local got
    c.handlers.TESTPING = function(_, _, a, b) got = tostring(a) .. "/" .. tostring(b) end
    hear(c, "Peer", "TESTPING~1~!hello")
    assert(got == "1/!hello", tostring(got))
    hear(c, "Peer", "TESTPING~1~!1,29,,")
    assert(got == "1/nil" and c:HolderPlaced("Peer"), tostring(got))
end)

test("an untouched 1.1.6 on the other end reads everything a test build sends it", function()
    local a, pumpA = Client("Tester")
    a:MergeRecord("a1", 1, 1001, 9, "Tester", T, false)
    a:PlaceAngler("Absent Angler", "direct"); a:MergeRecord("a2", 1, 1002, 7, "Absent Angler", T, false)
    a:MergeRecord("a3", 1, 1003, 5, "Never Placed", T, false) -- waiting: must not be passed on
    a:Whisper("Original", "WHO", "1.1.6")
    a.handlers.RASK(a, "Original", "ACK1", 1, 1, 1, "1.1.6") -- the original asks us for a sync: our book and tally go back
    F.flush()
    for _ = 1, 40 do F.advance(1); pumpA() end
    local sent = wire
    assert(#sent >= 3, "expected a hello, a book and a tally, got " .. #sent)
    local kinds = {}
    for _, m in ipairs(sent) do
        assert(m.prefix == "FishingLog" and m.msg:find("^LIVE1~1~") or m.msg:find("^P~"), "not the original's envelope: " .. m.msg:sub(1, 40))
        local kind = m.msg:match("^LIVE1~1~([^~]+)") if kind then kinds[kind] = (kinds[kind] or 0) + 1 end
    end
    assert(kinds.WHO == 1 and kinds.RACK1 == 1 and (kinds.RBOOK or kinds.RBOOK2) and kinds.RTALLY, "kinds sent: " .. (function() local l = {} for k, n in pairs(kinds) do l[#l + 1] = k .. " " .. n end table.sort(l) return table.concat(l, ", ") end)())

    -- the receiving end: 1.1.6's own Comm and Records, nothing of ours
    local b = Client("Original", nil, UPSTREAM)
    assert(b.WorldTag == nil and b.HolderPlaced == nil and b.PREFIX == "FishingLog")
    local seenWho
    b.handlers.WHO = function(_, sender, version, extra) seenWho = tostring(version) .. "/" .. tostring(extra) end -- 1.1.6's takes (sender, version)
    for _, m in ipairs(sent) do b:Fire("CHAT_MSG_ADDON", m.prefix, m.msg, "WHISPER", "Tester") end
    F.flush()
    assert((b.handlerErrors or 0) == 0, "the original raised an error on our message: " .. tostring(b.lastHandlerError))
    assert(seenWho == "1.1.6/!1,29,,", "the tag should arrive as one extra field after the version: " .. tostring(seenWho))
    assert(fish(b, "a1")[1001] and fish(b, "a1")[1001].h == "Tester", "our own record should be in the original's book")
    assert(fish(b, "a2")[1002] and fish(b, "a2")[1002].h == "Absent Angler", "a placed angler's record should be relayed")
    assert(fish(b, "a3")[1003] == nil, "a record still waiting must not be passed on")
end)

if failures > 0 then error(failures .. " placement check(s) failed") end
print("All placement checks passed")
