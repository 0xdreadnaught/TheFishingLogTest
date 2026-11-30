-- The test build on the original's network: the real Comm module, no game or network access.
-- Run from the repository root:  node tests/lua-parser/node_modules/fengari-node-cli/src/lua-cli.js tests/test-fishing-isolation.lua
local F = assert(loadfile("tests/fishing-sync-fixture.lua"))()
local source = ""
local UPSTREAM_PREFIX, UPSTREAM_CHANNEL = "FishingLog", "TFL" .. "Anglers"
local OLD_TEST_PREFIX = "FishingLog" .. "Test" -- builds 4 to 28
local failures = 0
local wire, registered = {}, {}
InCombatLockdown = function() return false end
C_ChatInfo = {
    RegisterAddonMessagePrefix = function(prefix) registered[#registered + 1] = prefix end,
    SendAddonMessage = function(prefix, msg, road, to) wire[#wire + 1] = { prefix = prefix, msg = msg, road = road, to = to } return 0 end,
}
local function Client()
    F.setTime(100); F.clear(); wire, registered = {}, {}
    local c = F.Client("Local", false)
    assert(loadfile(source .. "Comm.lua"))("TheFishingLogTest", c)
    c.listeners.TFL_INIT[1](c)
    return c, F.pump()
end
local function test(name, fn)
    local ok, err = pcall(fn)
    if ok then print("PASS: " .. name) else failures = failures + 1; print("FAIL: " .. name .. ": " .. tostring(err)) end
end

test("prefix and channel are the original's; the probe prefix is its own", function()
    local c = Client()
    assert(c.PREFIX == UPSTREAM_PREFIX, "prefix " .. tostring(c.PREFIX))
    assert(c.CHANNEL == UPSTREAM_CHANNEL and c.CHANNEL_BASE == UPSTREAM_CHANNEL, "channel " .. tostring(c.CHANNEL))
    assert(c.TEST_PREFIX == OLD_TEST_PREFIX and c.TEST_PREFIX ~= c.PREFIX and #c.TEST_PREFIX <= 16)
    assert(#registered == 1 and registered[1] == c.PREFIX, "registered " .. table.concat(registered, ","))
end)

test("the original's messages are handled; the old test network's are not", function()
    local c = Client()
    local heard = 0
    c.handlers.TESTPING = function() heard = heard + 1 end
    c:Fire("CHAT_MSG_ADDON", UPSTREAM_PREFIX, "LIVE1~1~TESTPING~1", "WHISPER", "Peer")
    assert(heard == 1, "did not handle a message from the original")
    c:Fire("CHAT_MSG_ADDON", OLD_TEST_PREFIX, "LIVE1~1~TESTPING~1", "WHISPER", "Peer")
    c:Fire("CHAT_MSG_ADDON", OLD_TEST_PREFIX, "LIVE2~1~?~TESTPING~1", "WHISPER", "Peer")
    c:Fire("CHAT_MSG_ADDON", UPSTREAM_PREFIX, "LIVE2~1~?~TESTPING~1", "WHISPER", "Peer") -- builds 8 to 28's envelope
    c:Fire("CHAT_MSG_ADDON", UPSTREAM_PREFIX, "LIVE1~2~TESTPING~1", "WHISPER", "Peer") -- another launch date
    assert(heard == 1, "handled a message it should not have: " .. heard)
end)

test("what goes out is the original's envelope, with nothing added to an ordinary message", function()
    local c, pump = Client()
    c:Whisper("Peer", "TESTPING", "1")
    for _ = 1, 5 do F.advance(1); pump() end
    assert(#wire == 1 and wire[1].prefix == UPSTREAM_PREFIX and wire[1].msg == "LIVE1~1~TESTPING~1", wire[1] and wire[1].msg or "nothing sent")
end)

test("everything sent goes out on our prefix only", function()
    local c, pump = Client()
    c:Whisper("Peer", "TESTPING", "1")
    c:SendGuild("TESTPING", "2")
    for _ = 1, 10 do F.advance(1); pump() end
    assert(#wire >= 1, "nothing was sent")
    for _, m in ipairs(wire) do assert(m.prefix == c.PREFIX, "sent on " .. tostring(m.prefix)) end
end)

test("login shows the test-build notice with the build number", function()
    -- Only TestBuild.lua, on a bare stand-in for the addon table.
    local c, said = { listeners = {}, ADDON = "TheFishingLogTest" }, {}
    function c:On(event, fn) self.listeners[event] = self.listeners[event] or {}; table.insert(self.listeners[event], fn) end
    function c:Print(msg) said[#said + 1] = msg end
    local timer, meta = C_Timer, GetAddOnMetadata
    local waited
    C_Timer = { After = function(seconds, fn) waited = seconds; fn() end }
    GetAddOnMetadata = function(addon, field) return addon == "TheFishingLogTest" and field == "X-Build" and "5" or nil end
    local ok, err = pcall(function()
        assert(loadfile(source .. "TestBuild.lua"))("TheFishingLogTest", c)
        assert(#c.listeners.TFL_LOGIN == 1, "no login listener")
        c.listeners.TFL_LOGIN[1](c)
    end)
    C_Timer, GetAddOnMetadata = timer, meta
    assert(ok, err)
    assert(waited and waited > 0, "notice should wait for the login chatter to pass")
    assert(said[1]:find("TEST BUILD 5", 1, true) and said[1]:find("not the main addon", 1, true), said[1])
    -- no world known: the second line says nothing will sync and what to do about it
    assert(#said == 2 and said[2]:find("Couldn't tell", 1, true) and said[2]:find("/tfl clientdiag", 1, true), tostring(said[2]))
    -- world known: the second line names it
    said = {}
    c.worldKey = "US-PvP"; function c:WorldLabel() return "Americas & Oceania, PvP" end
    c:TestBuildNotice()
    assert(#said == 2 and said[2]:find("You are on Americas & Oceania, PvP", 1, true), tostring(said[2]))
end)

test("a newer build heard from another tester is announced once; older, equal and junk are not", function()
    local c, said = { listeners = {}, ADDON = "TheFishingLogTest" }, {}
    function c:On(event, fn) self.listeners[event] = self.listeners[event] or {}; table.insert(self.listeners[event], fn) end
    function c:Print(msg) said[#said + 1] = msg end
    function c:IsMe(name) return name == "Me" end
    function c:AnglerKey(name) return name:lower() end
    function c.BuildNumber() return "12" end
    local timer = C_Timer
    C_Timer = { After = function(_, fn) fn() end }
    local ok, err = pcall(function()
        assert(loadfile(source .. "TestBuild.lua"))("TheFishingLogTest", c)
        assert(c:BuildsHeardText() == "none yet")
        for _, junk in ipairs({ "", "abc", "1.1.4", "-3", "0", "123456", "12x" }) do c:NoteBuild("Peer", junk) end
        c:NoteBuild("Peer", nil); c:NoteBuild("Me", "99")
        assert(#said == 0 and c:BuildsHeardText() == "none yet", "junk or my own build counted: " .. c:BuildsHeardText())
        c:NoteBuild("Old", "10"); c:NoteBuild("Same", "12")
        assert(#said == 0, "an older or equal build is nothing to announce")
        c:NoteBuild("New", "14")
        assert(#said == 1 and said[1]:find("Test build 14 is out; you have 12", 1, true) and said[1]:find("git pull", 1, true), tostring(said[1]))
        c:NoteBuild("Newer", "15"); c:NoteBuild("New", "14")
        assert(#said == 1, "announced more than once in a session")
        assert(c:BuildsHeardText() == "15 x1, 14 x1, 12 x1, 10 x1", c:BuildsHeardText())
    end)
    C_Timer = timer
    assert(ok, err)
end)

test("WHO and HERE are the original's, plus the tag; build, channel and refusals are read from it", function()
    local c, pump = Client()
    local meta = GetAddOnMetadata
    GetAddOnMetadata = function(_, field) return field == "X-Build" and "12" or field == "Version" and "1.1.6" or nil end
    local heard, versions = {}, {}
    local ok, err = pcall(function()
        c.ADDON = "TheFishingLogTest"
        c.census = c.census or { players = {} }
        function c:NoteBuild(sender, build) heard[#heard + 1] = sender .. "=" .. tostring(build) end
        function c:ReplyOnce(_, _, _, fn) fn() end
        function c:MyRank() return 3 end
        function c:MapID() return 1458 end
        function c:MyFaction() return "H" end
        function c:MyGuild() return "" end
        function c:CountingFloor() return "1.1.2" end
        function c:NoteCountingFloor(sender, version, floor) versions[#versions + 1] = sender .. " floor " .. tostring(floor) end
        function c:RankFromWire(rank) return rank end
        function c:NoteAngler() end
        function c:NoteGuild() end
        function c:RankFor() return 1, "Novice", 100 end
        function c:WarnIfOutdated() end
        c.ValidVersion = function(v) return type(v) == "string" and v:match("^%d+%.%d+%.%d+$") ~= nil end
        time = time or os.time
        assert(loadfile(source .. "Census.lua"))("TheFishingLogTest", c)
        local W = assert(loadfile("tests/who-mock.lua"))(F); W.install()
        assert(loadfile(source .. "Placed.lua"))("TheFishingLogTest", c)
        c.worldCode = "1"
        assert(c.BuildNumber() == "12" and c:WorldTag() == "!1,12,,", c:WorldTag())
        -- a whispered WHO from a tester: their build is noted, and our HERE goes back with our tag on the end
        c:Fire("CHAT_MSG_ADDON", c.PREFIX, "LIVE1~1~WHO~1.1.6~!1,14,,", "WHISPER", "Peer")
        assert(heard[1] == "Peer=14" and c:HolderPlaced("Peer"), tostring(heard[1]))
        for _ = 1, 10 do F.advance(1); pump() end
        local here
        for _, m in ipairs(wire) do if m.msg:find("~HERE~", 1, true) then here = m.msg end end
        assert(here == "LIVE1~1~HERE~1.1.6~3~1458~H~1~~0~1.1.2~!1,12,,", "HERE should be the original's fields, then the tag: " .. tostring(here))
        -- the channel a peer says it is in, and the names that refused it, reach the lock code
        local told = {}
        function c:NotePeerChannel(sender, field) told[#told + 1] = sender .. "=" .. tostring(field) end
        function c:NotePeerRefusals(sender, field, theirs) told[#told + 1] = sender .. " refused by " .. tostring(field) .. " now in " .. tostring(theirs) end
        c:Fire("CHAT_MSG_ADDON", c.PREFIX, "LIVE1~1~WHO~1.1.6~!1,24,3,3", "WHISPER", "Asker")
        c:Fire("CHAT_MSG_ADDON", c.PREFIX, "LIVE1~1~HERE~1.1.6~3~1458~H~100~~50~1.1.2~!1,24,xkqzpab,mh33.xkqzpab", "WHISPER", "Teller")
        assert(told[1] == "Asker refused by 3 now in 3" and told[2] == "Asker=3" and told[3] == "Teller refused by mh33.xkqzpab now in xkqzpab"
            and told[4] == "Teller=xkqzpab", table.concat(told, " | "))
        -- someone on another region or rule set: their channel is nothing to us
        c:Fire("CHAT_MSG_ADDON", c.PREFIX, "LIVE1~1~WHO~1.1.6~!0,24,5,1", "WHISPER", "Elsewhere")
        assert(#told == 4 and not c:HolderPlaced("Elsewhere"), table.concat(told, " | "))
        c.NotePeerChannel, c.NotePeerRefusals = nil, nil
        -- the original: no tag, handled as ever, the floor read from where it always was
        versions = {}
        c:Fire("CHAT_MSG_ADDON", c.PREFIX, "LIVE1~1~WHO~1.1.6", "WHISPER", "Original")
        c:Fire("CHAT_MSG_ADDON", c.PREFIX, "LIVE1~1~HERE~1.1.6~3~1458~H~100~~50~1.1.2", "WHISPER", "Original")
        -- a later release of the original that adds a field of its own before our tag
        c:Fire("CHAT_MSG_ADDON", c.PREFIX, "LIVE1~1~HERE~1.1.9~3~1458~H~100~~50~1.1.2~something new~!1,31,,", "WHISPER", "Later")
        assert(versions[1] == "Original floor 1.1.2" and versions[2] == "Later floor 1.1.2", table.concat(versions, " | "))
        assert(heard[#heard] == "Later=31" and not c:HolderPlaced("Original") and c:HolderPlaced("Later"), table.concat(heard, " ")) -- a test build is placed on its word
        W.confirm(c)
        assert(c:HolderPlaced("Original"), "the original, heard from and found by /who")
        assert((c.handlerErrors or 0) == 0, tostring(c.lastHandlerError))
    end)
    GetAddOnMetadata = meta
    assert(ok, err)
end)

test("/tfl channeltest sends exactly one message and reports refused, came back, or silent", function()
    local saved = { CreateFrame, C_ChatInfo, GetChannelName, C_Timer, Enum, GetTime }
    local ok, err = pcall(function()
        local clock, frames, sent, timers = 1000, {}, {}, {}
        GetTime = function() return clock end
        CreateFrame = function()
            local f = { events = {} }
            function f:RegisterEvent(e) self.events[e] = true end
            function f:SetScript(_, fn) self.handler = fn end
            frames[#frames + 1] = f
            return f
        end
        local function deliver(prefix, text, dist, sender)
            for _, f in ipairs(frames) do if f.handler then f.handler(f, "CHAT_MSG_ADDON", prefix, text, dist, sender) end end
        end
        C_Timer = { After = function(_, fn) timers[#timers + 1] = fn end }
        local function finish() local run = timers; timers = {}; for _, fn in ipairs(run) do fn() end end
        Enum = { SendAddonMessageResult = { Success = 0, InvalidChannel = 4 } }
        local joined, answer, echo = 0, 0, false
        GetChannelName = function() return joined end
        C_ChatInfo = { SendAddonMessage = function(prefix, msg, dist, target)
            sent[#sent + 1] = { prefix = prefix, msg = msg, dist = dist, target = target }
            if echo then deliver(prefix, msg, "CHANNEL", "Me") end
            return answer
        end }
        local c, said, commands = { listeners = {}, ADDON = "TheFishingLogTest", PREFIX = "FishingLog", TEST_PREFIX = "FishingLogTest", CHANNEL = "TFLAnglers" }, {}, {}
        function c:On() end
        function c:Print(msg) said[#said + 1] = msg end
        function c:IsMe(name) return name == "Me" end
        function c:Command(name, _, _, fn) commands[name] = fn end
        assert(loadfile(source .. "TestBuild.lua"))("TheFishingLogTest", c)
        assert(commands.channeltest, "command not registered")
        local function try() said = {}; clock = clock + 60; commands.channeltest(c); finish(); return table.concat(said, " | ") end

        local text = try()
        assert(#sent == 0 and text:find("not in the TFLAnglers channel", 1, true), text)
        joined = 6
        answer = 4
        text = try()
        assert(#sent == 1 and sent[1].dist == "CHANNEL" and sent[1].target == 6 and sent[1].prefix == "FishingLogTest", "one send to our channel, on the probe prefix: " .. tostring(sent[1] and sent[1].prefix))
        assert(sent[1].msg:find("^CHTEST~%d+$") and text:find("answered: 4 (InvalidChannel)", 1, true) and text:find("refused it", 1, true), text)
        answer, echo = 0, true
        text = try()
        assert(#sent == 2 and text:find("(Success)", 1, true) and text:find("DO travel over a custom channel", 1, true), text)
        echo = false
        text = try()
        assert(#sent == 3 and text:find("accepted it but nothing came back", 1, true), text)
        -- typed twice in a row: the second is not sent
        said = {}; commands.channeltest(c)
        assert(#sent == 3 and said[1]:find("wait", 1, true), tostring(said[1]))
        -- another player's test heard on the channel is counted; ours and other traffic are not
        deliver("FishingLogTest", "CHTEST~123456", "CHANNEL", "Peer")
        deliver("FishingLogTest", "CHTEST~123456", "CHANNEL", "Me")
        deliver("FishingLogTest", "CHTEST~123456", "WHISPER", "Peer")
        deliver("FishingLog", "CHTEST~123456", "CHANNEL", "Another") -- the same text on the original's prefix is not a probe
        assert(c.channelTestsHeard == 1, tostring(c.channelTestsHeard))
    end)
    CreateFrame, C_ChatInfo, GetChannelName, C_Timer, Enum, GetTime = saved[1], saved[2], saved[3], saved[4], saved[5], saved[6]
    assert(ok, err)
end)

test("/tfl channeltest slots counts how many channels fit and leaves every test channel again", function()
    local names = { "CreateFrame", "C_ChatInfo", "GetChannelName", "C_Timer", "GetTime", "JoinTemporaryChannel", "LeaveChannelByName",
        "GetChannelList", "MAX_WOW_CHAT_CHANNELS", "ChatFrame_AddMessageEventFilter" }
    local saved = {}
    for _, n in ipairs(names) do saved[n] = _G[n] end
    local ok, err = pcall(function()
        local timers, filters = {}, {}
        C_Timer = { After = function(_, fn) timers[#timers + 1] = fn end }
        local function settle() for _ = 1, 200 do if #timers == 0 then return end local fn = table.remove(timers, 1); fn() end error("never settled") end
        GetTime = function() return 1000 end
        CreateFrame = function() return { RegisterEvent = function() end, SetScript = function() end } end
        ChatFrame_AddMessageEventFilter = function(event, fn) filters[event] = fn end
        MAX_WOW_CHAT_CHANNELS = 10
        local slots = { [1] = "General", [2] = "Trade", [6] = "TFLAnglers" } -- number -> name
        local function count() local n = 0 for _ in pairs(slots) do n = n + 1 end return n end
        GetChannelName = function(name) for id, n in pairs(slots) do if n == name then return id end end return 0 end
        GetChannelList = function() local out = {} for id, n in pairs(slots) do out[#out + 1] = id; out[#out + 1] = n; out[#out + 1] = false end return table.unpack(out) end
        JoinTemporaryChannel = function(name) if count() >= 10 then return end for id = 1, 10 do if not slots[id] then slots[id] = name return end end end
        LeaveChannelByName = function(name) for id, n in pairs(slots) do if n == name then slots[id] = nil end end end
        local c, said, commands = { listeners = {}, ADDON = "TheFishingLogTest", PREFIX = "FishingLog", TEST_PREFIX = "FishingLogTest", CHANNEL = "TFLAnglers" }, {}, {}
        function c:On() end
        function c:Print(msg) said[#said + 1] = msg end
        function c:Command(name, _, _, fn) commands[name] = fn end
        assert(loadfile(source .. "TestBuild.lua"))("TheFishingLogTest", c)
        commands.channeltest(c, { "slots" })
        commands.channeltest(c, { "slots" }) -- typed again while running
        settle()
        local text = table.concat(said, " | ")
        assert(text:find("stated limit is 10. You are in 3 now; ours is number 6", 1, true), text)
        assert(text:find("already running", 1, true), text)
        assert(text:find("joined 7 more before the client stopped taking them, so 10 at once", 1, true), text)
        assert(text:find("given the numbers 3 4 5 7 8 9 10", 1, true), text)
        assert(text:find("left 8 of 8 test channels. Ours was number 6 and is now 6", 1, true), text)
        assert(count() == 3, "test channels left behind: " .. count())
        -- the join and leave notices for the test channels are kept out of chat; others are not
        assert(filters.CHAT_MSG_CHANNEL_NOTICE(nil, nil, "YOU_JOINED", "", "", "7. TFLTestProbe4") == true)
        assert(not filters.CHAT_MSG_CHANNEL_NOTICE(nil, nil, "YOU_JOINED", "", "", "2. Trade"))
    end)
    for _, n in ipairs(names) do _G[n] = saved[n] end
    assert(ok, err)
end)

test("/tfl channeltest rate sends 45 messages, counts accepted, throttled and returned, and hears others' runs", function()
    local names = { "CreateFrame", "C_ChatInfo", "GetChannelName", "C_Timer", "GetTime", "Enum" }
    local saved = {}
    for _, n in ipairs(names) do saved[n] = _G[n] end
    local ok, err = pcall(function()
        local timers, frames, sent, clock = {}, {}, {}, 1000
        C_Timer = { After = function(delay, fn) timers[#timers + 1] = { at = delay, fn = fn, order = #timers } end }
        local function settle()
            table.sort(timers, function(a, b) if a.at ~= b.at then return a.at < b.at end return a.order < b.order end)
            local run = timers; timers = {}
            for _, t in ipairs(run) do t.fn() end
        end
        GetTime = function() return clock end
        CreateFrame = function() local f = {} function f:RegisterEvent() end function f:SetScript(_, fn) self.handler = fn end frames[#frames + 1] = f return f end
        local function deliver(text, sender) for _, f in ipairs(frames) do if f.handler then f.handler(f, "CHAT_MSG_ADDON", "FishingLogTest", text, "CHANNEL", sender) end end end
        Enum = { SendAddonMessageResult = { Success = 0, AddonMessageThrottle = 3 } }
        GetChannelName = function() return 6 end
        C_ChatInfo = { SendAddonMessage = function(_, msg, dist, target)
            sent[#sent + 1] = msg
            assert(dist == "CHANNEL" and target == 6)
            local step = tonumber(msg:match("^CHRATE~%d+~(%d)~"))
            if step == 3 and #sent % 2 == 0 then return 3 end -- the fastest step is throttled half the time
            deliver(msg, "Somebody Else") -- our own echo, with a sender name the addon wouldn't recognise as us
            return 0
        end }
        local c, said, commands = { listeners = {}, ADDON = "TheFishingLogTest", PREFIX = "FishingLog", TEST_PREFIX = "FishingLogTest", CHANNEL = "TFLAnglers" }, {}, {}
        function c:On() end
        function c:Print(msg) said[#said + 1] = msg end
        function c:IsMe() return false end
        function c:Command(name, _, _, fn) commands[name] = fn end
        assert(loadfile(source .. "TestBuild.lua"))("TheFishingLogTest", c)
        commands.channeltest(c, { "rate" })
        commands.channeltest(c, { "rate" }) -- again straight away: refused
        settle()
        local text = table.concat(said, " | ")
        assert(#sent == 45, "sent " .. #sent)
        assert(sent[1]:find("^CHRATE~%d+~1~1~45$") and sent[45]:find("^CHRATE~%d+~3~20~45$"), sent[1] .. " .. " .. sent[45])
        assert(text:find("wait a minute between runs", 1, true), text)
        assert(text:find("2 a second: 10 sent, 10 accepted, 0 throttled, 0 refused, 10 came back", 1, true), text)
        assert(text:find("5 a second: 15 sent, 15 accepted, 0 throttled, 0 refused, 15 came back", 1, true), text)
        assert(text:find("10 a second: 20 sent, 10 accepted, 10 throttled, 0 refused, 10 came back", 1, true), text)
        assert(c.rateTestHeard == nil, "our own run was counted as someone else's")
        -- another player's run: 3 of their 45 reach us
        for seq = 1, 3 do deliver("CHRATE~424242~1~" .. seq .. "~45", "Peer") end
        assert(c.rateTestHeard.n == 3 and c.rateTestHeard.total == 45)
        assert(table.concat(c:WorldProbeLines(), "\n"):find("last rate test heard: 3 of 45", 1, true))
    end)
    for _, n in ipairs(names) do _G[n] = saved[n] end
    assert(ok, err)
end)

test("/tfl channeltest join asks for one of our channels and records how the client says it is locked", function()
    local names = { "CreateFrame", "GetChannelName", "C_Timer", "JoinTemporaryChannel", "LeaveChannelByName", "StaticPopup_Visible", "GetChannelList" }
    local saved = {}
    for _, n in ipairs(names) do saved[n] = _G[n] end
    local ok, err = pcall(function()
        local timers, frames, asked, left = {}, {}, {}, {}
        C_Timer = { After = function(_, fn) timers[#timers + 1] = fn end }
        local function settle() for _ = 1, 50 do if #timers == 0 then return end local fn = table.remove(timers, 1); fn() end end
        CreateFrame = function()
            local f = { events = {} }
            function f:RegisterEvent(e) if e == "NO_SUCH_EVENT" then error("unknown event") end self.events[e] = true end
            function f:SetScript(_, fn) self.handler = fn end
            frames[#frames + 1] = f
            return f
        end
        local function fire(event, ...) for _, f in ipairs(frames) do if f.events[event] and f.handler then f.handler(f, event, ...) end end end
        local inside = {}
        GetChannelName = function(name) return inside[name] or 0 end
        GetChannelList = function() return end
        local popup = false
        StaticPopup_Visible = function(which) return which == "CHAT_CHANNEL_PASSWORD" and popup and "StaticPopup1" or nil end
        JoinTemporaryChannel = function(name)
            asked[#asked + 1] = name
            if name == "TFLLockTest" then popup = true; fire("CHANNEL_PASSWORD_REQUEST", name); fire("CHAT_MSG_CHANNEL_NOTICE", "WRONG_PASSWORD", "", "", "TFLLockTest", "", "", 0, 0, "TFLLockTest")
            else inside[name] = 7; fire("CHAT_MSG_CHANNEL_NOTICE", "YOU_JOINED", "", "", "7. " .. name, "", "", 0, 7, name) end
        end
        LeaveChannelByName = function(name) left[#left + 1] = name; inside[name] = nil end
        local c, said, commands = { listeners = {}, ADDON = "TheFishingLogTest", PREFIX = "FishingLog", TEST_PREFIX = "FishingLogTest", CHANNEL = "TFLAnglers" }, {}, {}
        function c:On() end
        function c:Print(msg) said[#said + 1] = msg end
        function c:IsSecret() return false end
        function c:Command(name, _, _, fn) commands[name] = fn end
        assert(loadfile(source .. "TestBuild.lua"))("TheFishingLogTest", c)
        local function try(rest) said = {}; commands.channeltest(c, { "join" }, rest); settle(); return table.concat(said, " | ") end
        -- only our own channel names can be asked for
        for _, bad in ipairs({ "join", "join Trade", "join General", "join TFL Lock", "join TFL-x" }) do
            local n = #asked; assert(try(bad):find("starting with TFL", 1, true) or #asked > n and false, bad)
            assert(#asked == n, "asked to join for: " .. bad)
        end
        local text = try("join TFLLockTest")
        assert(#asked == 1 and text:find("did not get in. Password box on screen: yes", 1, true), text)
        popup = false
        text = try("join TFLOpenTest")
        assert(text:find("got in, as channel 7", 1, true) and text:find("Password box on screen: no", 1, true), text)
        assert(left[1] == "TFLOpenTest", "should leave a channel it got into")
        -- someone else's channel being locked is none of our business
        fire("CHANNEL_PASSWORD_REQUEST", "SomeGuildChannel")
        fire("CHAT_MSG_CHANNEL_NOTICE", "BANNED", "", "", "4. TFLAnglers", "", "", 0, 4, "TFLAnglers")
        local line
        for _, l in ipairs(c:WorldProbeLines()) do if l:find("lock signals", 1, true) then line = l end end
        assert(line == "World lock signals: password-request event exists | seen: PASSWORD_REQUEST event TFLLockTest; WRONG_PASSWORD notice TFLLockTest; BANNED notice TFLAnglers", tostring(line))
    end)
    for _, n in ipairs(names) do _G[n] = saved[n] end
    assert(ok, err)
end)

test("a locked channel: the password box is closed, the next name is used, and it moves back when the lock goes", function()
    local names = { "GetChannelName", "JoinTemporaryChannel", "LeaveChannelByName", "StaticPopup_Visible", "StaticPopup_Hide", "StaticPopup1" }
    local saved = {}
    for _, n in ipairs(names) do saved[n] = _G[n] end
    local ok, err = pcall(function()
        local c = Client()
        c.db.settings.channel = true
        local said = {}
        function c:Print(msg) said[#said + 1] = msg end
        local lockedNames, inside, asked, left, nextID = { TFLAnglers = true, TFLAnglers2 = true }, {}, {}, {}, 5
        -- the game's password box, as the numbered popup frame older clients use
        local dialog = { which = "CHAT_CHANNEL_PASSWORD", shown = false }
        function dialog:IsShown() return self.shown end
        function dialog:Hide() self.shown = false end
        local function show(name) dialog.shown, dialog.data = true, name end
        StaticPopup1 = dialog
        StaticPopup_Visible, StaticPopup_Hide = nil, nil
        GetChannelName = function(name) return inside[name] or 0, name end
        JoinTemporaryChannel = function(name)
            asked[#asked + 1] = name
            if lockedNames[name] then
                -- the server's answer arrives after the call returns, as it does in the game
                C_Timer.After(0, function()
                    show(name)
                    c:Fire("CHANNEL_PASSWORD_REQUEST", name)
                    c:Fire("CHAT_MSG_CHANNEL_NOTICE", "WRONG_PASSWORD", "", "", name, "", "", 0, 0, name)
                end)
            else nextID = nextID + 1; inside[name] = nextID end
        end
        LeaveChannelByName = function(name) left[#left + 1] = name; inside[name] = nil end
        local function settle(seconds)
            for _ = 1, seconds do F.advance(1); F.flush(); for _, fn in ipairs(c.ticks) do fn(c) end end
        end
        assert(c:IsOurChannelName("TFLAnglers") and c:IsOurChannelName("6. TFLAnglers2") and c:IsOurChannelName("tflanglers20"))
        for _, other in ipairs({ "TheFishingLog", "TFLAnglers1", "TFLAnglers21", "TFLAnglersX", "Trade", "TFLAnglers2b" }) do
            assert(not c:IsOurChannelName(other), other .. " is not one of ours")
        end

        c.discoveryJoin = { attempts = 0, last = -math.huge, nextAt = 0, readyAt = 0 }
        c:JoinChannel(true)
        settle(10)
        assert(table.concat(asked, ",") == "TFLAnglers,TFLAnglers2,TFLAnglers3", table.concat(asked, ","))
        assert(c.CHANNEL == "TFLAnglers3" and inside.TFLAnglers3, "should have settled in the first open name")
        assert(c.db.finderChannel == "TFLAnglers3" and c:FinderChannelForWire() == "3", "remembered, and told to others as 3")
        assert(not dialog.shown and c.passwordBoxesClosed == 2 and c.passwordBoxClosedBy == "numbered frame", "a password box was left on screen")
        assert(c.channelLocks == 2 and #said == 1 and said[1]:find("locked the channel", 1, true), "told once: " .. #said)
        assert(c:DiscoveryJoinStatus():find("TFLAnglers3", 1, true), c:DiscoveryJoinStatus())
        -- the chat lines about our other names stay hidden, and so does nothing else
        assert(c:IsDiscoveryChannelNotice("WRONG_PASSWORD", "TFLAnglers", "TFLAnglers") == true)
        assert(c:IsDiscoveryChannelNotice("WRONG_PASSWORD", "Trade", "Trade") == false)

        -- a password box for a channel of the player's own is left alone
        show("MyGuildChannel")
        c:ChannelLocked("TFLAnglers", "WRONG_PASSWORD"); F.flush()
        assert(dialog.shown, "closed a password box that was not ours")
        dialog.shown = false

        -- /tfl channeltest base: the same walk against a stand-in name, leaving the real channel alone
        local timer = C_Timer
        assert(loadfile(source .. "TestBuild.lua"))("TheFishingLogTest", c)
        lockedNames.TFLLockTest = true
        said, asked = {}, {}
        c:ChannelBaseTest("Trade"); assert(#asked == 0 and said[1]:find("starting with TFL", 1, true))
        said = {}
        c:ChannelBaseTest("TFLLockTest")
        settle(15)
        assert(table.concat(asked, ",") == "TFLLockTest,TFLLockTest2" and c.CHANNEL == "TFLLockTest2" and not dialog.shown, table.concat(asked, ",") .. " / " .. c.CHANNEL)
        assert(left[1] == "TFLAnglers3", "leaves the real channel it was in")
        -- (the fixture runs every timer on the next tick, so the 12-second report comes early here; only its shape is checked)
        local report = table.concat(said, " | ")
        assert(report:find("for this session the finder channel is TFLLockTest", 1, true) and report:find("Channel fallback: ended up in TFLLockTest", 1, true)
            and report:find("Box on screen now: no", 1, true), report)
        -- back to the real names for the rest of this test
        LeaveChannelByName("TFLLockTest2"); left = {}
        assert(c.db.finderChannel == "TFLAnglers3", "a stand-in name must not be remembered as the real channel: " .. tostring(c.db.finderChannel))
        c.CHANNEL_BASE, c.CHANNEL, c.channelBaseOverridden = "TFLAnglers", "TFLAnglers3", nil
        inside.TFLAnglers3 = 9
        said = { "told once" }

        -- half an hour on, the first name opens again: ask, get in, leave the later one
        lockedNames.TFLAnglers = nil
        asked = {}
        settle(1900)
        assert(#asked == 1, "one earlier name per half hour, asked: " .. table.concat(asked, ","))
        settle(1900)
        assert(c.CHANNEL == "TFLAnglers" and inside.TFLAnglers, "should have moved back, is in " .. c.CHANNEL)
        settle(6)
        assert(c.db.finderChannel == nil, "back in the usual channel: nothing to remember")
        assert(left[1] == "TFLAnglers3" and not inside.TFLAnglers3, "should leave the name it no longer needs")
        assert(table.concat(asked, ",") == "TFLAnglers2,TFLAnglers", "the one not asked for longest goes first: " .. table.concat(asked, ","))
        assert(#said == 1, "moving back is not announced")
        assert(not dialog.shown)
    end)
    for _, n in ipairs(names) do _G[n] = saved[n] end
    assert(ok, err)
end)

test("when the whole list is locked it makes a spare; if even spares are refused it stops, and no box is left up", function()
    local names = { "GetChannelName", "JoinTemporaryChannel", "StaticPopup_Visible", "StaticPopup_Hide", "StaticPopup1" }
    local saved = {}
    for _, n in ipairs(names) do saved[n] = _G[n] end
    local ok, err = pcall(function()
        local c = Client()
        c.db.settings.channel = true
        function c:Print() end
        -- a client with no numbered frames: only StaticPopup_Visible and StaticPopup_Hide
        local asked, box = 0, nil
        StaticPopup1 = nil
        StaticPopup_Visible = function() if box then return "SomePopup", { which = "CHAT_CHANNEL_PASSWORD", data = box } end end
        StaticPopup_Hide = function(which) if which == "CHAT_CHANNEL_PASSWORD" then box = nil end end
        GetChannelName = function(name) return 0, name end
        JoinTemporaryChannel = function(name)
            asked = asked + 1
            C_Timer.After(0, function() box = name; c:Fire("CHANNEL_PASSWORD_REQUEST", name) end)
        end
        c.discoveryJoin = { attempts = 0, last = -math.huge, nextAt = 0, readyAt = 0 }
        c:JoinChannel(true)
        for _ = 1, 120 do F.advance(1); F.flush(); for _, fn in ipairs(c.ticks) do fn(c) end end
        assert(asked == 22, "asked " .. asked .. " times in two minutes; expected the 20 names once each, then two spares")
        assert(c.CHANNEL:find("^TFLAnglersx[0-9a-z]+%l%l$") and c:IsOurChannelName(c.CHANNEL) and box == nil, c.CHANNEL)
        assert(c.discoveryJoin.error == "every channel name is locked", tostring(c.discoveryJoin.error))
    end)
    for _, n in ipairs(names) do _G[n] = saved[n] end
    assert(ok, err)
end)

test("the password box is closed as it opens, on a client that only has the dialog walker", function()
    local names = { "GetChannelName", "StaticPopup_Visible", "StaticPopup_Hide", "StaticPopup1", "StaticPopup_Show", "StaticPopup_ForEachShownDialog", "hooksecurefunc" }
    local saved = {}
    for _, n in ipairs(names) do saved[n] = _G[n] end
    local ok, err = pcall(function()
        local dialogs = {}
        local function open(name)
            local d = { which = "CHAT_CHANNEL_PASSWORD", data = name, shown = true }
            function d:IsShown() return self.shown end
            function d:Hide() self.shown = false end
            dialogs[#dialogs + 1] = d
            return d
        end
        StaticPopup1, StaticPopup_Visible, StaticPopup_Hide = nil, nil, nil
        StaticPopup_ForEachShownDialog = function(fn) for _, d in ipairs(dialogs) do if d.shown then fn(d) end end end
        local shownFor
        StaticPopup_Show = function(which, text) shownFor = open(text); shownFor.which = which; shownFor.data = nil; return shownFor end -- data is set by the caller, after
        hooksecurefunc = function(name, post) local real = _G[name]; _G[name] = function(...) local r = real(...); post(...); return r end end
        GetChannelName = function(name) return 0, name end
        local c = Client()
        function c:Print() end
        assert(c.passwordBoxHook == true, "the show hook was not installed")
        -- the game opens the box for one of our names: gone before the call returns
        local d = StaticPopup_Show("CHAT_CHANNEL_PASSWORD", "TFLAnglers2")
        assert(not d.shown and c.passwordBoxClosedBy == "dialog walker", "our box survived the hook")
        -- for a channel of the player's own, and for any other popup: untouched
        local mine = StaticPopup_Show("CHAT_CHANNEL_PASSWORD", "MyGuildChannel"); mine.data = "MyGuildChannel"
        local other = StaticPopup_Show("CONFIRM_SOMETHING", "TFLAnglers")
        assert(mine.shown and other.shown, "closed a box that was not ours")
        c:ChannelLocked("TFLAnglers", "PASSWORD_REQUEST")
        assert(mine.shown and other.shown and c.passwordBoxesClosed == 1)
    end)
    for _, n in ipairs(names) do _G[n] = saved[n] end
    assert(ok, err)
end)

-- Spares carry when they were made: "x", seconds since the launch date (1 in the fixture) in base 36, two letters.
local function b36(n)
    local digits, out = "0123456789abcdefghijklmnopqrstuvwxyz", ""
    n = math.floor(n)
    repeat local r = n % 36; out = digits:sub(r + 1, r + 1) .. out; n = math.floor((n - r) / 36) until n < 1
    return out
end
local function SpareMade(secondsAgo, tail) return "x" .. b36(GetServerTime() - 1 - secondsAgo) .. (tail or "aa") end
local SPARE = "^TFLAnglersx[0-9a-z]+%l%l$"
local function Wire(name) return name:sub(#"TFLAnglers" + 1) end

-- A client for the channel tests: some names locked, joins answered a moment later as in the game.
local function ChannelWorld(c, locked)
    local w = { inside = {}, asked = {}, left = {}, locked = locked or {}, nextID = 5, said = {}, whispers = {} }
    c.db.settings.channel = true
    function c:Print(msg) w.said[#w.said + 1] = msg end
    GetChannelName = function(name) return w.inside[name] or 0, name end
    JoinTemporaryChannel = function(name)
        w.asked[#w.asked + 1] = name
        if w.locked[name] or w.locked.all then C_Timer.After(0, function() c:Fire("CHANNEL_PASSWORD_REQUEST", name) end)
        else w.nextID = w.nextID + 1; w.inside[name] = w.nextID end
    end
    LeaveChannelByName = function(name) w.left[#w.left + 1] = name; w.inside[name] = nil end
    local whisper = c.Whisper
    function c:Whisper(to, ...) w.whispers[#w.whispers + 1] = to .. ":" .. table.concat({ ... }, "~"); return whisper(self, to, ...) end
    function w.settle(seconds) for _ = 1, seconds do F.advance(1); F.flush(); for _, fn in ipairs(c.ticks) do fn(c) end end end
    function w.start() c.discoveryJoin = { attempts = 0, last = -math.huge, nextAt = 0, readyAt = 0 }; c:JoinChannel(true); w.settle(4) end
    return w
end
local CHANNEL_GLOBALS = { "GetChannelName", "JoinTemporaryChannel", "LeaveChannelByName", "StaticPopup1", "StaticPopup_Visible", "StaticPopup_Hide" }
local function WithChannelGlobals(fn)
    local saved = {}
    for _, n in ipairs(CHANNEL_GLOBALS) do saved[n] = _G[n] end
    StaticPopup1, StaticPopup_Visible, StaticPopup_Hide = nil, nil, nil
    local ok, err = pcall(fn)
    for _, n in ipairs(CHANNEL_GLOBALS) do _G[n] = saved[n] end
    assert(ok, err)
end

test("a peer's channel: a better one is joined and moved to, a worse or refused one is not", function()
    WithChannelGlobals(function()
        local c = Client()
        local w = ChannelWorld(c, { TFLAnglers = true, TFLAnglers2 = true })
        w.start(); w.settle(6)
        assert(c.CHANNEL == "TFLAnglers3" and c:FinderChannelForWire() == "3")
        w.asked = {}
        -- junk, our own channel, a later list name and a spare are all no reason to move
        -- (a spare from the future is not believed: stamps are checked against the server's clock)
        for _, field in ipairs({ "", "0", "21", "abc", "x", "xABCDEF", "x1a", "xzzzzzzzzzzzz", SpareMade(-600), "3", "7", SpareMade(100) }) do c:NotePeerChannel("Peer", field) end
        c:NotePeerChannel("Local", "1") -- something we said ourselves
        assert(#w.asked == 0, "asked to join for a channel that is no better: " .. table.concat(w.asked, ","))
        -- an earlier list name we were refused a moment ago: not asked again yet
        c:NotePeerChannel("Peer", "2")
        assert(#w.asked == 0, "asked again for a name that just refused us")
        assert(c.peerChannels == 4, "the four well-formed ones (3, 7, a spare, 2) are counted, got " .. tostring(c.peerChannels))

        -- from a spare, with the list locked: a peer in a list name that has opened is worth joining
        local d = Client()
        local locked = {}
        for i = 1, 20 do locked[i == 1 and "TFLAnglers" or ("TFLAnglers" .. i)] = true end
        local w2 = ChannelWorld(d, locked)
        w2.start(); w2.settle(60)
        local spare = d.CHANNEL
        assert(spare:find(SPARE) and w2.inside[spare], spare)
        locked.TFLAnglers5 = nil
        w2.settle(1800) -- past the half hour in which a refused name is left alone
        assert(d.CHANNEL == spare, "the addon's own half-hourly look starts at the top of the list and has not reached 5")
        w2.asked = {}
        d:NotePeerChannel("Peer", "5")
        assert(w2.asked[1] == "TFLAnglers5" and d.CHANNEL == spare, "asks without giving up the channel it has")
        w2.settle(4)
        assert(d.CHANNEL == "TFLAnglers5" and w2.left[#w2.left] == spare and not w2.inside[spare], "should have moved, is in " .. d.CHANNEL)
        w2.settle(6)
        assert(d:FinderChannelForWire() == "5" and d.db.finderChannel == "TFLAnglers5")
    end)
end)

test("suggestions that turn out locked are tried at most three times a session, 30 seconds apart", function()
    WithChannelGlobals(function()
        local c = Client()
        local w = ChannelWorld(c, { TFLAnglers = true, TFLAnglers2 = true, TFLAnglers3 = true, TFLAnglers4 = true, TFLAnglers5 = true })
        w.start(); w.settle(12)
        assert(c.CHANNEL == "TFLAnglers6", c.CHANNEL)
        -- a liar names channels on the list... (all refused moments ago: never asked)
        w.asked = {}
        for n = 1, 5 do c:NotePeerChannel("Liar", tostring(n)); w.settle(31) end
        assert(#w.asked == 0, table.concat(w.asked, ","))
        -- ...we move to a spare, and the liar names locked spares older than ours
        w.locked.TFLAnglers6 = true
        for i = 7, 20 do w.locked["TFLAnglers" .. i] = true end
        w.inside.TFLAnglers6 = nil -- a ban puts you out
        c:ChannelLocked("TFLAnglers6", "BANNED"); w.settle(60)
        assert(c.CHANNEL:find(SPARE) and w.inside[c.CHANNEL], "should be in a spare of its own: " .. c.CHANNEL)
        w.locked.all = true
        w.asked = {}
        c:NotePeerChannel("Liar", SpareMade(9000, "aa")); c:NotePeerChannel("Liar", SpareMade(9000, "ab"))
        assert(#w.asked == 1, "two asks inside 30 seconds")
        for _, tail in ipairs({ "ab", "ac", "ad", "ae", "af" }) do w.settle(31); c:NotePeerChannel("Liar", SpareMade(9000, tail)) end
        assert(#w.asked == 3, "expected three tries in all, got " .. #w.asked .. ": " .. table.concat(w.asked, ","))
        assert(w.inside[c.CHANNEL], "and it kept the channel it had")
    end)
end)

test("the whole list locked: a spare is made, remembered for next login, and anglers met are asked where everyone is", function()
    WithChannelGlobals(function()
        local c = Client()
        local locked = {}
        for i = 1, 20 do locked[i == 1 and "TFLAnglers" or ("TFLAnglers" .. i)] = true end
        local w = ChannelWorld(c, locked)
        c.db.anglersSeen = { a = { name = "Old Friend", at = 10 }, b = { name = "New Friend", at = 30 }, c = { name = "Mid Friend", at = 20 }, d = { name = "Ancient", at = 1 } }
        c:Fire("TFL_LOGIN")
        w.start(); w.settle(60)
        assert(#w.asked == 21, "20 list names and one spare, asked " .. #w.asked)
        local spare = c.CHANNEL
        assert(spare:find(SPARE) and w.inside[spare], spare)
        assert(c.db.finderChannel == spare and c:FinderChannelForWire() == Wire(spare))
        -- its name says when it was made, by the server's clock
        local made = tonumber(Wire(spare):sub(2, -3), 36) + 1
        assert(math.abs(GetServerTime() - made) < 120, "made " .. made .. ", server time " .. GetServerTime())
        assert(#w.said == 1, "the lock is mentioned once: " .. #w.said)
        -- on a spare of its own making it asks the anglers it meets, once each, not faster than one in 10 seconds
        w.whispers = {}
        c:MetPeer("Stranger"); c:MetPeer("Stranger"); c:MetPeer("Second")
        assert(#w.whispers == 1 and w.whispers[1] == "Stranger:WHO~1.1.4", table.concat(w.whispers, " | ")) -- (the tag, added as it is sent, says where we are)
        -- two minutes in, the three anglers heard from most recently are asked too
        w.settle(60)
        local who = table.concat(w.whispers, " | ")
        assert(who:find("New Friend:WHO", 1, true) and who:find("Mid Friend:WHO", 1, true) and who:find("Old Friend:WHO", 1, true) and not who:find("Ancient", 1, true), who)
        -- nobody answers: suggest a city, once
        w.settle(120)
        assert(#w.said == 2 and w.said[2]:find("major city", 1, true), tostring(w.said[2]))
        w.settle(600); assert(#w.said == 2)
        -- an angler in a spare made after ours should come to us; one in an older spare we join
        local asks = #w.asked
        c:NotePeerChannel("Newer", SpareMade(0, "zz")); w.settle(31)
        assert(#w.asked == asks and c.CHANNEL == spare, "moved to a newer spare")
        local older = "TFLAnglers" .. SpareMade(50000)
        c:NotePeerChannel("City Angler", Wire(older))
        w.settle(4)
        assert(c.CHANNEL == older and w.left[#w.left] == spare, c.CHANNEL)
        w.settle(6)
        assert(c.db.finderChannel == older)

        -- next login: the remembered name is tried first, with no walk through the locked list
        local d = Client()
        d.db.finderChannel = older
        local w2 = ChannelWorld(d, locked)
        d:Fire("TFL_LOGIN")
        w2.start()
        assert(w2.asked[1] == older and d.CHANNEL == w2.asked[1] and w2.inside[d.CHANNEL], table.concat(w2.asked, ","))
        w2.settle(120)
        assert(table.concat(w2.asked, ",") == older .. ",TFLAnglers", "then one look at the top of the list, not a walk: " .. table.concat(w2.asked, ","))
        -- and a remembered name that is somebody else's, or junk, is ignored
        for _, bad in ipairs({ "Trade", "TFLAnglers21", "TFLAnglersx1", "TFLAnglersx-1aa", 7 }) do
            local e = Client(); e.db.finderChannel = bad; e:Fire("TFL_LOGIN")
            assert(e.CHANNEL == "TFLAnglers", tostring(bad) .. " -> " .. e.CHANNEL)
        end
    end)
end)

test("locked behind us: a newcomer says our channel refused them; we go where they are and tell the rest", function()
    WithChannelGlobals(function()
        local function moves() local out = {} for _, m in ipairs(wire) do if m.msg:find("~MOVE~", 1, true) then out[#out + 1] = m end end return out end
        -- what a newcomer sends: the list names that refused it, as one number
        local n = Client()
        local wn = ChannelWorld(n, { TFLAnglers = true, TFLAnglers2 = true })
        assert(n:RefusedChannelsForWire() == "")
        wn.start(); wn.settle(6)
        assert(n.CHANNEL == "TFLAnglers3" and n:RefusedChannelsForWire() == "3", n:RefusedChannelsForWire())
        -- half an hour on: the second name's refusal has lapsed; the first was looked at again and still refuses
        wn.settle(1800); assert(n:RefusedChannelsForWire() == "1", "only refusals from the last half hour are passed on: " .. n:RefusedChannelsForWire())

        -- an old hand, in the usual channel since before somebody locked it
        local c = Client()
        local w = ChannelWorld(c, {})
        w.start(); w.settle(6)
        assert(c.CHANNEL == "TFLAnglers" and w.inside.TFLAnglers)
        local oldID = w.inside.TFLAnglers
        w.locked.TFLAnglers = true
        w.asked = {}
        -- claims about other names, and junk, are nothing to act on
        for _, field in ipairs({ "", "2", "a", "mh34x", "ZZ", "3.xabc!", ".", "zzzzz" }) do c:NotePeerRefusals("Stranger", field, "3") end
        c:NotePeerRefusals("Local", "1", "2") -- our own words
        assert(#w.asked == 0 and c.CHANNEL == "TFLAnglers", "moved on a claim that does not name our channel: " .. table.concat(w.asked, ","))
        -- one player's word is enough: join where they are, say so in the old channel, then leave it
        c:NotePeerRefusals("Stranger", "1", "2")
        assert(w.asked[1] == "TFLAnglers2" and c.CHANNEL == "TFLAnglers" and #moves() == 0, "joins before leaving or announcing")
        w.settle(4)
        assert(c.CHANNEL == "TFLAnglers2" and w.left[1] == "TFLAnglers" and c.movedOnOthersWord == 1, c.CHANNEL)
        local said = moves()
        assert(#said == 1 and said[1].road == "CHANNEL" and said[1].to == oldID and said[1].msg == "LIVE1~1~MOVE~1~2" and said[1].prefix == c.PREFIX,
            "one MOVE, in the channel being left: " .. (said[1] and (said[1].msg .. " on " .. tostring(said[1].road) .. " " .. tostring(said[1].to)) or "none"))
        assert(c:RefusedChannelsForWire() == "", "it was told, not refused: it passes no refusal on")
        -- the people still inside the old one advertise it, and it is the older name: not for half an hour
        w.asked = {}
        c:NotePeerChannel("Insider", "1"); w.settle(60)
        assert(#w.asked == 0 and c.CHANNEL == "TFLAnglers2", "went straight back: " .. table.concat(w.asked, ","))
        -- and nobody can chase it onwards inside that half hour either
        c:NotePeerRefusals("Stranger", "2", "5"); c:Fire("CHAT_MSG_ADDON", c.PREFIX, "LIVE1~1~MOVE~2~5", "CHANNEL", "Chaser"); w.settle(4)
        assert(#w.asked == 0 and c.CHANNEL == "TFLAnglers2", "moved twice in half an hour")
        -- half an hour on it looks at the old one itself, is refused, and from then on says so
        w.settle(1800)
        assert(w.asked[1] == "TFLAnglers" and c.CHANNEL == "TFLAnglers2" and c:RefusedChannelsForWire() == "1", table.concat(w.asked, ",") .. " / " .. c:RefusedChannelsForWire())

        -- someone still inside hears the MOVE on the channel: follows, and does not repeat it
        local e = Client()
        local we = ChannelWorld(e, {})
        we.start(); we.settle(6)
        e:Fire("CHAT_MSG_ADDON", e.PREFIX, "LIVE1~1~MOVE~5~6", "CHANNEL", "Mover") -- about a channel we are not in
        e:Fire("CHAT_MSG_ADDON", e.PREFIX, "LIVE2~1~EU~MOVE~1~2", "CHANNEL", "Mover") -- another world's
        e:Fire("CHAT_MSG_ADDON", e.PREFIX, "LIVE1~1~MOVE~1~junk", "CHANNEL", "Mover")
        we.settle(4)
        assert(e.CHANNEL == "TFLAnglers" and #we.asked == 1, "moved on a MOVE that is not ours to act on")
        e:Fire("CHAT_MSG_ADDON", e.PREFIX, "LIVE1~1~MOVE~1~2", "CHANNEL", "Mover")
        we.settle(4)
        assert(e.CHANNEL == "TFLAnglers2" and e.movesHeard == 1 and #moves() == 0, "should follow quietly: in " .. e.CHANNEL .. ", announced " .. #moves())

        -- told by whisper instead: it is the one who tells the channel
        local g = Client()
        local wg = ChannelWorld(g, {})
        wg.start(); wg.settle(6)
        g:Fire("CHAT_MSG_ADDON", g.PREFIX, "LIVE1~1~MOVE~1~4", "WHISPER", "Friend"); wg.settle(4)
        assert(g.CHANNEL == "TFLAnglers4" and #moves() == 1 and moves()[1].msg == "LIVE1~1~MOVE~1~4", g.CHANNEL)
        -- if they say where they were refused but not where they are, the next list name is used
        local p = Client()
        local wp = ChannelWorld(p, {})
        wp.start(); wp.settle(6)
        p:NotePeerRefusals("Friend", "1", ""); wp.settle(4)
        assert(p.CHANNEL == "TFLAnglers2", p.CHANNEL)
        -- a lie costs half an hour: the old channel is open, so the next look moves it back
        wp.settle(1830)
        assert(p.CHANNEL == "TFLAnglers", "should be back in the usual channel, is in " .. p.CHANNEL)

        -- on a spare: named by its wire form, and the place to go may be newer than ours
        local sp = Client()
        local locked = {}
        for i = 1, 20 do locked[i == 1 and "TFLAnglers" or ("TFLAnglers" .. i)] = true end
        local ws = ChannelWorld(sp, locked)
        ws.start(); ws.settle(60)
        local spare = sp.CHANNEL
        assert(spare:find(SPARE) and sp:RefusedChannelsForWire() == "mh33", sp:RefusedChannelsForWire())
        sp:NotePeerRefusals("Stranger", "mh33." .. SpareMade(7, "qq"), SpareMade(0, "zz")); ws.settle(4)
        assert(sp.CHANNEL == spare, "another spare's refusal is not ours")
        local newer = SpareMade(0, "zy")
        sp:NotePeerRefusals("Stranger", "mh33." .. Wire(spare), newer); ws.settle(4)
        assert(sp.CHANNEL == "TFLAnglers" .. newer and not ws.inside[spare], sp.CHANNEL)
        assert(moves()[1] and moves()[1].msg == "LIVE1~1~MOVE~" .. Wire(spare) .. "~" .. newer, moves()[1] and moves()[1].msg or "no MOVE")
    end)
end)

test("1.1.6's road test on a named channel is the original's, old channels are left, and the channel code follows a move", function()
    WithChannelGlobals(function()
        local c = Client()
        local w = ChannelWorld(c, { TFLAnglers = true })
        w.start(); w.settle(6)
        assert(c.CHANNEL == "TFLAnglers2" and c:InDiscoveryChannel(), c.CHANNEL)
        local before = #wire
        local id = c:PingNamedChannel("TFLAnglers2", "PING", "1234")
        local sent = wire[#wire]
        assert(id == w.inside.TFLAnglers2 and #wire == before + 1, "nothing was sent")
        assert(sent.prefix == c.PREFIX and sent.road == "CHANNEL" and sent.msg == "LIVE1~1~PING~1234", sent.msg)
        assert(c:PingNamedChannel("TFLAnglers", "PING", "1") == nil and c:PingNamedChannel("TheFishingLog", "PING", "1") == nil)
        -- at login the original's earlier channel is left, and so is the test build's own from builds 4 to 28
        local old = "TheFishingLog" .. "Test"
        assert(#c.OLD_CHANNELS == 2 and c.OLD_CHANNELS[1] == "TheFishingLog" and c.OLD_CHANNELS[2] == old, table.concat(c.OLD_CHANNELS, ","))
        w.inside[old] = 9
        assert(c:LeaveOldChannels() == 1 and w.left[#w.left] == old and w.inside.TFLAnglers2, "left " .. tostring(w.left[#w.left]))
        -- the server's word that we are in a channel must not outlive a move to another name
        c.discoveryJoin.serverIn = GetTime()
        w.locked.TFLAnglers2 = true
        c:ChannelLocked("TFLAnglers2", "WRONG_PASSWORD")
        assert(c.CHANNEL == "TFLAnglers3" and c.discoveryJoin.serverIn == nil, "a stale 'server says you are in' would block the next join for ten minutes")
    end)
end)

test("a copy that is in the usual channel asks nobody and suggests nothing", function()
    WithChannelGlobals(function()
        local c = Client()
        local w = ChannelWorld(c, {})
        c.db.anglersSeen = { a = { name = "Friend", at = 10 } }
        c:Fire("TFL_LOGIN")
        w.start(); w.settle(8)
        assert(c.CHANNEL == "TFLAnglers" and c:FinderChannelForWire() == "1")
        w.whispers = {}
        c:MetPeer("Stranger"); w.settle(400)
        assert(#w.whispers == 0 and #w.said == 0 and #w.asked == 1, #w.whispers .. " whispers, " .. #w.said .. " lines")
        -- with the channel setting off, nothing is said about channels at all
        c.db.settings.channel = false
        assert(c:FinderChannelForWire() == "")
    end)
end)

test("world probe reports what the client says and survives a client that says nothing", function()
    local c = { listeners = {}, ADDON = "TheFishingLogTest", cdb = { realm = "Kept" } }
    function c:On(event, fn) self.listeners[event] = self.listeners[event] or {}; table.insert(self.listeners[event], fn) end
    function c:Print() end
    function c:IsSecret() return false end
    assert(loadfile(source .. "TestBuild.lua"))("TheFishingLogTest", c)
    local function text() return table.concat(c:WorldProbeLines(), "\n") end

    -- nothing defined: every line is still produced, none is a Lua error
    local bare = text()
    assert(bare:find("World region: absent | name absent", 1, true), bare)
    assert(bare:find('kept "Kept"', 1, true), bare)
    assert(not bare:find("attempt to", 1, true), bare)

    GetCurrentRegion = function() return 1 end
    GetCurrentRegionName = function() return "US" end
    GetNormalizedRealmName = function() return "" end
    UnitFullName = function() return "First Last", "Realm7" end
    UnitGUID = function() return "Player-91-0ABCDEF0" end
    Enum = { GameRule = { HardcoreRuleset = 1, PvpRuleset = 2 } }
    C_GameRules = { IsGameRuleActive = function(id) return id == 2 end, GetGameRuleAsFloat = function(id) return id * 10 end,
        GetForeverExperiencePreset = function() return 3 end, GetNumDisplayedGameModes = function() return 1 end,
        GetDisplayedGameModeRecordIDAtIndex = function(i) return 40 + i end,
        GetGameModeDisplayInfoByRecordID = function(id) return { name = "Mode" .. id } end }
    GetChannelName = function(name) return name == 1 and 1 or 7 end
    C_ChatInfo = { IsChannelRegionalForChannelID = function(id) return id == 1 end }
    C_FakeThing = { GetRealmFlavor = function() end, Unrelated = function() end }
    local full = text()
    GetCurrentRegion, GetCurrentRegionName, GetNormalizedRealmName, UnitFullName, UnitGUID, Enum, C_GameRules, C_FakeThing =
        nil, nil, nil, nil, nil, nil, nil, nil
    GetChannelName, C_ChatInfo = nil, nil
    assert(full:find('World region: 1 | name "US"', 1, true), full)
    assert(full:find('normalized ""', 1, true), full)
    assert(full:find('World guid realm: "91"', 1, true), full)
    assert(full:find("World active game rules: 1 of 2: PvpRuleset", 1, true), full)
    assert(full:find("World C_FakeThing: GetRealmFlavor", 1, true), full)
    assert(full:find("World C_GameRules.GetForeverExperiencePreset: 3", 1, true), full)
    assert(full:find("World game mode 1: record 41 | info {name=Mode41}", 1, true), full)
    assert(full:find("World active rule values: PvpRuleset=20", 1, true), full)
    assert(full:find("World all game rules: HardcoreRuleset PvpRuleset", 1, true), full)
    assert(full:find("World channel finder: id 7 | ruleset absent | regional false", 1, true), full)
    assert(full:find("World channel 1: id 1 | ruleset absent | regional true", 1, true), full)
    assert(not full:find("First", 1, true) and not full:find("Last", 1, true) and not full:find("Realm7", 1, true)
        and not full:find("0ABCDEF0", 1, true), "probe must not print any part of the character name or the full GUID")
end)

if failures > 0 then error(failures .. " isolation check(s) failed") end
print("All isolation checks passed")
