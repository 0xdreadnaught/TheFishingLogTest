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
-- What this character can see.
local units, inInstance = {}, false
UnitIsPlayer = function(u) return units[u] ~= nil end
UnitIsVisible = function(u) return units[u] ~= nil and units[u].visible ~= false end
UnitIsUnit = function(a, b) return a == b end
-- Character IDs: "Player-<number for the rule set>-<hex>". Ours is 6800.
UnitGUID = function(u) if u == "player" then return "Player-6800-0000AAAA" end return units[u] and units[u].guid end
IsInInstance = function() return inInstance end

local function Client(name, code, source)
    F.setTime(100); F.clear(); wire, units, inInstance = {}, {}, false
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
        function c:UnitPlayerName(unit) return units[unit] and units[unit].name end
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
    -- a book from someone the addon cannot place, carrying a placed angler's record and an unplaced one's
    c:PlaceAngler("Guildmate", "road")
    hear(c, "Carrier", "RBOOK~" .. entry("a3", 1003, 4, "Guildmate") .. ";" .. entry("a3", 1004, 6, "Nobody Known") .. ";" .. entry("a3", 1005, 8, "Carrier"))
    assert(fish(c, "a3")[1003] and fish(c, "a3")[1003].h == "Guildmate", "a placed holder's record counts whoever carries it")
    assert(fish(c, "a3")[1004] == nil and fish(c, "a3")[1005] == nil, "a whisper is not proof, even for the carrier's own record")
    assert(c.db.unplaced.nobodyknown and c.db.unplaced.carrier)
    -- the stranger is seen in the world: everything of theirs goes on the board at once
    assert(c:PlaceAngler("Stranger", "seen") == true and c.db.unplaced.stranger == nil)
    assert(fish(c, "a1")[1002].w == 11 and fish(c, "a2")[1002].w == 3 and fish(c, "a2")[1002].s == true, "released records should be on the board")
    assert(c:PlaceAngler("Stranger", "seen") == false, "placing twice is not news")
    assert(c:MergeRecord("a1", 1, 1002, 12, "Stranger", T, false) == true, "and from now on theirs merge straight away")
    assert(c:PlacedText():find("2 anglers placed here", 1, true) and c:PlacedText():find("waiting: 2 records from 2 anglers", 1, true), c:PlacedText())
end)

test("placed by sight in the open world, by guild, say and yell; not by whisper, channel or group", function()
    local c = Client()
    c.handlers.TESTPING = function() end
    units.mouseover = { name = "Walker" }
    c:Fire("UPDATE_MOUSEOVER_UNIT")
    units.target = { name = "Far Friend", visible = false } -- a party frame clicked from across the world
    c:Fire("PLAYER_TARGET_CHANGED")
    units.nameplate3 = { name = "Passer By" }
    c:Fire("NAME_PLATE_UNIT_ADDED", "nameplate3")
    units.player = { name = "Local" }
    c:Fire("NAME_PLATE_UNIT_ADDED", "player")
    assert(c:HolderPlaced("Walker") and c:HolderPlaced("Passer By") and not c:HolderPlaced("Far Friend"))
    -- a battleground can mix worlds
    inInstance = true
    units.nameplate4 = { name = "Opponent" }
    c:Fire("NAME_PLATE_UNIT_ADDED", "nameplate4")
    hear(c, "Shouter", "TESTPING~1", "YELL")
    assert(not c:HolderPlaced("Opponent") and not c:HolderPlaced("Shouter"))
    inInstance = false
    for road, who in pairs({ GUILD = "Guildmate", SAY = "Neighbour", YELL = "Loud One", WHISPER = "Whisperer", CHANNEL = "Member", PARTY = "Party Member", RAID = "Raider" }) do
        hear(c, who, "TESTPING~1", road)
    end
    assert(c:HolderPlaced("Guildmate") and c:HolderPlaced("Neighbour") and c:HolderPlaced("Loud One"))
    assert(not c:HolderPlaced("Whisperer") and not c:HolderPlaced("Member") and not c:HolderPlaced("Party Member") and not c:HolderPlaced("Raider"))
    -- a test build from another world heard in guild chat: guild chat stops being proof
    hear(c, "Wrong World", "WHO~1.1.6~!0,29,,", "GUILD")
    hear(c, "Later Guildmate", "TESTPING~1", "GUILD")
    assert(c.db.crossWorldRoads.GUILD == 1 and not c:HolderPlaced("Later Guildmate") and not c:HolderPlaced("Wrong World"))
    assert(c:PlacedEvidenceText():find("reached us by: guild 1", 1, true), c:PlacedEvidenceText())
end)

test("character IDs: the same number as ours places a player, in an instance too and from the channel's member list", function()
    local c = Client()
    -- in a battleground only the ID counts
    inInstance = true
    units.nameplate1 = { name = "Same Realm", guid = "Player-6800-0000BBBB" }
    units.nameplate2 = { name = "Other Realm", guid = "Player-6933-0000CCCC" }
    units.nameplate3 = { name = "No Id" }
    for i = 1, 3 do c:Fire("NAME_PLATE_UNIT_ADDED", "nameplate" .. i) end
    assert(c:HolderPlaced("Same Realm") and not c:HolderPlaced("Other Realm") and not c:HolderPlaced("No Id"))
    -- in the open world everyone seen is placed, and what their IDs say is counted
    inInstance = false
    units.mouseover = { name = "Walker", guid = "Player-6800-0000DDDD" }; c:Fire("UPDATE_MOUSEOVER_UNIT")
    units.mouseover = { name = "Odd One", guid = "Player-6933-0000EEEE" }; c:Fire("UPDATE_MOUSEOVER_UNIT")
    units.mouseover = { name = "Odd One", guid = "Player-6933-0000EEEE" }; c:Fire("UPDATE_MOUSEOVER_UNIT") -- counted once
    assert(c:HolderPlaced("Walker") and c:HolderPlaced("Odd One"))
    assert(c:PlacedEvidenceText():find("seen in the open world: 1 ours, 1 another number (6933 x1), 0 no ID", 1, true), c:PlacedEvidenceText())

    -- the member list, read by 1.1.6's own code: the same call hands over the GUID
    local members = {
        { "Listed Here", "Player-6800-00001111" }, { "Listed-Hyphen", "Player-6800-00002222" },
        { "Listed Elsewhere", "Player-6933-00003333" }, { "Listed Bare" }, { "Local", "Player-6800-0000AAAA" },
    }
    local saved = { GetChannelName, GetChannelDisplayInfo, GetNumDisplayChannels, SetSelectedDisplayChannel, C_ChatInfo.GetChannelRosterInfo }
    GetChannelName = function() return 6, "TFLAnglers" end
    GetNumDisplayChannels = function() return 2 end
    GetChannelDisplayInfo = function(i)
        if i == 1 then return "General", false, false, 1, 40, true, "CHANNEL_CATEGORY_WORLD" end
        return "TFLAnglers", false, false, 6, #members, true, "CHANNEL_CATEGORY_CUSTOM"
    end
    local selected = {}
    SetSelectedDisplayChannel = function(i) selected[#selected + 1] = i end
    C_ChatInfo.GetChannelRosterInfo = function(index, k)
        local m = index == 2 and members[k]
        if m then return m[1], false, false, m[2] end
    end
    local ok, err = pcall(function()
        c.db.settings.channel = true
        c.discoveryJoin = { serverIn = GetTime() }
        function c:AnglerVersion() end -- Census.lua's, for the round's choice of whom to ask
        local sent = #wire
        assert(c.MemberListRound(c) == true and selected[1] == 1 and selected[2] == 2, "the round should have asked the game for the list")
        F.flush() -- the look a few seconds later
        assert(c:HolderPlaced("Listed Here") and c:HolderPlaced("Listed Hyphen"), "members with our number should be placed")
        assert(not c:HolderPlaced("Listed Elsewhere") and not c:HolderPlaced("Listed Bare"), "another number, or none, places nobody")
        assert(c:PlacedEvidenceText():find("IDs in the channel list: 2 ours, 1 another number (6933 x1), 1 no ID", 1, true), c:PlacedEvidenceText())
        assert(c:PlacedText():find("2 from the channel list", 1, true), c:PlacedText())
        assert(#wire == sent, "reading the list sends nothing")
    end)
    GetChannelName, GetChannelDisplayInfo, GetNumDisplayChannels, SetSelectedDisplayChannel, C_ChatInfo.GetChannelRosterInfo = saved[1], saved[2], saved[3], saved[4], saved[5]
    assert(ok, err)
    -- a GUID the game will not let an addon read, or junk, is no ID
    c:NoteMemberGUID("Strange", 12345); c:NoteMemberGUID("Stranger Still", "Creature-0-1-2-3")
    assert(not c:HolderPlaced("Strange") and not c:HolderPlaced("Stranger Still"))
end)

test("placed anglers are this world's; what is waiting is the account's", function()
    local c = Client()
    c:PlaceAngler("Here", "seen"); c:MergeRecord("a1", 1, 1001, 9, "Not Yet", T, false)
    assert(type(c.db.placed) == "table" and type(c.db.unplaced) == "table")
    local world = assert(loadfile("World.lua"))
    local w = { On = function() end, Print = function() end }
    world("TheFishingLogTest", w)
    local function has(list, key) for _, k in ipairs(list) do if k == key then return true end end return false end
    assert(has(w.WORLD_KEYS, "placed") and not has(w.ACCOUNT_KEYS, "placed"))
    for _, key in ipairs({ "unplaced", "crossWorldRoads", "guidRealms" }) do
        assert(has(w.ACCOUNT_KEYS, key) and not has(w.WORLD_KEYS, key), key)
    end
end)

test("/tfl placed recheck moves unplaced holders' records off the boards and loses nothing", function()
    local c = Client()
    c:PlaceAngler("Old Friend", "seen"); c:PlaceAngler("Seen Once", "seen")
    c:MergeRecord("a1", 1, 1001, 9, "Old Friend", T, false)
    c:MergeRecord("a1", 1, 1002, 7, "Seen Once", T, false)
    c:MergeRecord("a1", 1, 1003, 5, "Local", T, false)
    c.db.placed.oldfriend = nil -- as records from before build 29 are: on the board, holder never placed
    local moved, holders, kept = c:RecheckBoards()
    assert(moved == 2 and holders == 1 and kept == 0, moved .. " moved from " .. holders) -- the all-time and the season entry
    assert(fish(c, "a1")[1001] == nil and fish(c, "a1")[1002] and fish(c, "a1")[1003], "only the unplaced holder's record should leave")
    assert(c.db.spots.a1.season[1001] == nil and c.Count(c.db.unplaced.oldfriend.r) == 1)
    c:PlaceAngler("Old Friend", "seen")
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
    a:PlaceAngler("Absent Angler", "seen"); a:MergeRecord("a2", 1, 1002, 7, "Absent Angler", T, false)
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
