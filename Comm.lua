-- Comm: hidden addon messages over the TFLAnglers channel and your group.
--
-- Messages are fields joined by "~", the first field being the type. Anything
-- over the 255-byte limit is split into "P" parts and reassembled on arrival.
-- Everything goes through a queue so we stay under the server's rate limit.
--
--   Matches:  HOST2 JOIN LEAVE CANCEL CATCH SCORE       (Match.lua)
--   Records:  REC2 RREQ2 RSYNC2 RMINE RALL RBOOK RASK   (Records.lua)
--   Bounty:   BNTY2 BREQ2                               (Conditions.lua)
--
-- BOUNTY and BREQ were retired rather than kept: a 0.9.x client picks
-- its bounty from a different pool, so its weight is for a different
-- fish and scoring it here would be entering it in a contest it never
-- took part in. Those clients are simply absent from the standings
-- until they update, which is honest where accepting them would not be.
--   Census:   WHO HERE                                  (Census.lua)
--   Tooltips: INFOQ INFO (whispers)                     (Tooltip.lua)
--   Invites:  INV INVNO (whispers)                      (Match.lua)
--   Events:   NPOST NSIGN NCANCEL NREQ NRESULT          (Noticeboard.lua)
--   Roads:    PING PONG (the road test)                 (Report.lua)
--   Curve:    SKREQ SKUP (where skill comes up)         (Guide.lua)
local _, MF = ...

-- Test build 29 on: the original's prefix and channel. This copy talks to the original
-- addon, in the original's formats. What it adds rides where the original does not look:
-- a marked last field on a few messages (Placed.lua) and one message type of its own (MOVE).
-- Builds 4 to 28 used "FishingLogTest" and "TheFishingLogTest" and heard only each other.
MF.PREFIX = "FishingLog"
MF.TEST_PREFIX = "FishingLogTest" -- the /tfl channeltest probes only (TestBuild.lua): the original never registers it
-- The channel anglers meet in: its member list is how The Fishing Log finds
-- anglers outside your guild. 1.1.6 moved here from TheFishingLog, which the
-- server had come to refuse some players outright (NOT_ALLOWED_IN_CHANNEL on
-- every join, and no member list), while a fresh channel lists its members.
MF.CHANNEL = "TFLAnglers"
MF.CHANNEL_BASE = MF.CHANNEL -- MF.CHANNEL moves to CHANNEL_BASE .. 2, 3, ... while a name is locked (see "A locked channel")
-- Channels of earlier versions, left once at login so they don't hold one of
-- your channel slots. The second is the test build's own from builds 4 to 28.
MF.OLD_CHANNELS = { "TheFishingLog", "TheFishingLogTest" }
-- Forever rejects addon sends over custom channels.
MF.CUSTOM_CHANNEL_SUPPORTED = false
local SEP = "~"
local MAX_LEN = 250
local CHUNK_LEN = 220
local CHANNEL_JOIN_DELAY = 30 -- let the client's saved/default channels restore first
local CACHE_LIFETIME = 120   -- seconds to remember reassembly state
-- A long message is given up when no new part has come for five minutes, not
-- two minutes after its first: a book whispered by an angler whose queue is
-- busy with their group can take longer than that and still be arriving (one
-- was seen stalled at 10 of 23 parts for two whole minutes).
-- (The idea is from a test build of The Fishing Log by another player.)
local TRANSFER_IDLE = 300     -- seconds with no new part before a long message is given up
local MAX_TRANSFER_AGE = 1800 -- and never kept longer than this, whatever comes
local MAX_PARTS = 1024      -- allow large map syncs, reject unbounded chunk counts
local MAX_PARTIAL = 64      -- bound incomplete messages during a busy sync
local PRUNE_EVERY = 60

local handlers = {}
MF.handlers = handlers

------------------------------------------------------------------------
-- Outgoing queue (token bucket: short bursts, then ~1 message a second)
------------------------------------------------------------------------

local queue = {}
local tokens, MAX_TOKENS, REFILL_PER_SEC = 6, 6, 1.2
local lastRefill = GetTime()
local chunkID = 0
local whispered = {} -- name -> actual send time, not queue time
-- The last whisper to each two-word name on our realm, kept for a few
-- seconds so a "No player named" can be answered by trying the other form.
local lastWhisper = {}
local function WhisperKey(name)
    return (MF:SplitName(name)):gsub("[%s%-]", ""):lower()
end

local function Pump()
    local now = GetTime()
    tokens = math.min(MAX_TOKENS, tokens + (now - lastRefill) * REFILL_PER_SEC)
    lastRefill = now
    while tokens >= 1 and #queue > 0 do
        local item = table.remove(queue, 1)
        -- Channel numbers are mutable, including while bulk sync is queued.
        -- Never trust the numeric destination captured by Enqueue.
        local target = item.target
        -- The road test's ping goes on the channel even while the channel road
        -- is off: it is how we find out whether that road works again.
        if item.dist == "CHANNEL" then target = MF:ChannelID(item.kind == "PING") end
        if item.dist ~= "CHANNEL" or target then
            if item.dist == "WHISPER" then
                whispered[WhisperKey(target)] = now
                MF.whispersSent = (MF.whispersSent or 0) + 1
            end
            local result = C_ChatInfo.SendAddonMessage(MF.PREFIX, item.msg, item.dist, target)
            -- Kept per whisper target for /tfl hooks: whether a two-word
            -- name is one the server will deliver to is only visible here.
            if item.dist == "WHISPER" then
                MF.whisperResults = MF.whisperResults or {}
                MF.whisperResults[target] = { result = tostring(result), at = now }
            end
            if result == false or (type(result) == "number" and result ~= 0) then
                MF.sendRefusals = (MF.sendRefusals or 0) + 1
                MF.lastSendRefusal = item.dist .. " " .. tostring(result)
            end
            local throttled = Enum.SendAddonMessageResult
                and result == Enum.SendAddonMessageResult.AddonMessageThrottle
            if throttled then
                table.insert(queue, 1, item)
                tokens = 0
                return
            end
            local transfer = item.transfer
            if transfer then
                local name = item.dist == "WHISPER" and target or item.dist
                MF:SyncPacketStarted(name, item.dist, "out", transfer.kind)
                if result == false or (type(result) == "number" and result ~= 0) then transfer.failed = true end
                transfer.remaining = transfer.remaining - 1
                if transfer.remaining == 0 then MF:SyncSendFinished(transfer) end
            end
            tokens = tokens - 1
        end
    end
end

-- PING and PONG (the road test) jump the queue too: a test that waits behind a
-- book sync times out and says nothing arrived when nothing was sent yet.
-- So does a fishing permit: someone is sat looking at "Asking..." for it.
local MATCH_CONTROL = { INV = true, INVNO = true, HOST2 = true, JOIN = true, LEAVE = true, CANCEL = true,
    PING = true, PONG = true, PERMITQ = true, PERMIT1 = true, PERMITNO = true }

local function Enqueue(dist, target, msg, priority)
    local kind = msg:match("^([^~]+)")
    local transfer
    if MF.IsSyncKind and MF:IsSyncKind(kind) then
        local fields = { strsplit(SEP, msg) }; table.remove(fields, 1)
        transfer = { kind=kind,fields=fields,dist=dist,target=target,remaining=1 }
    end
    if kind == "GMATCH1" then
        local _, _, inner = strsplit(SEP, msg, 4)
        kind = inner -- private match controls keep the same queue priority
    end
    priority = MATCH_CONTROL[kind] and 2 or ((priority or kind == "CATCH" or kind == "SCORE" or kind == "RACK1") and 1 or 0)
    -- Keep arrival order within each class. Match controls precede live
    -- catches, which precede bulk sync, without bypassing the token bucket.
    local function Insert(item)
        item.priority = priority
        item.transfer = transfer
        local at = #queue + 1
        for i, queued in ipairs(queue) do
            if (queued.priority or 0) < priority then at = i break end
        end
        table.insert(queue, at, item)
    end
    -- (test build) region, rule set and build ride as a marked last field on a few messages;
    -- the original ignores a field it has no name for (Placed.lua).
    if MF.TAGGED_KINDS and MF.TAGGED_KINDS[msg:match("^([^~]+)")] and MF.WorldTag then msg = msg .. SEP .. MF:WorldTag() end
    if GetServerTime()>=MF.FRESH_START then msg=strjoin(SEP,"LIVE1",MF.FRESH_START,msg) end
    if #msg <= MAX_LEN then
        local item = { dist = dist, target = target, msg = msg, at = GetTime(), kind = kind }
        Insert(item)
        return
    end
    chunkID = chunkID % 9999 + 1
    local n = math.ceil(#msg / CHUNK_LEN)
    if transfer then transfer.remaining = n end
    for i = 1, n do
        local part = msg:sub((i - 1) * CHUNK_LEN + 1, i * CHUNK_LEN)
        Insert({ dist = dist, target = target, at = GetTime(), kind = kind,
            msg = strjoin(SEP, "P", chunkID, i, n, part) })
    end
end

-- How far behind the send queue is, for /tfl diag: how many messages wait,
-- and how long the oldest has waited. At about one a second, a long queue
-- is minutes before an answer to anyone leaves.
function MF:SendQueueState()
    local oldest
    for _, item in ipairs(queue) do
        if item.at and (not oldest or item.at < oldest) then oldest = item.at end
    end
    return #queue, oldest and math.floor(GetTime() - oldest) or 0
end
-- Bulk answers (a record book, pool pages, frenzy sightings) wait their
-- turn behind everything already queued, at about one message a second.
-- Past this many waiting, a new one would be minutes old before it left, so
-- it's skipped and the angler gets it the next time they ask.
local BUSY_AT = 150
function MF:SendQueueBusy() return #queue > BUSY_AT end
-- What fills the queue, most first: "GUILD BOOK1 212" and so on.
function MF:SendQueueKinds(limit)
    local counts = {}
    for _, item in ipairs(queue) do
        local key = item.dist .. " " .. tostring(item.kind or "?")
        counts[key] = (counts[key] or 0) + 1
    end
    local out = {}
    for key, n in pairs(counts) do out[#out + 1] = { key = key, n = n } end
    table.sort(out, function(a, b) return a.n > b.n or (a.n == b.n and a.key < b.key) end)
    local lines = {}
    for i = 1, math.min(limit or 5, #out) do lines[i] = out[i].key .. " " .. out[i].n end
    return lines
end

-- A reward sync window must not elapse while its requests are still
-- waiting behind bulk traffic in this queue.
function MF:BountySyncPending()
    for _, item in ipairs(queue) do
        local kind = item.msg:match("^([^~]+)")
        if kind=="LIVE1" then local _,_,body=strsplit(SEP,item.msg,3) kind=body and body:match("^([^~]+)") end
        if kind == "BREQ2" or kind == "BREQ4" or kind == "QBASK1" then return true end
    end
    return false
end

MF:On("TFL_INIT", function(self)
    C_ChatInfo.RegisterAddonMessagePrefix(self.PREFIX)
    C_Timer.NewTicker(0.25, Pump)
end)

------------------------------------------------------------------------
-- Channel
------------------------------------------------------------------------

-- Our channel's number as the channel list has it. After a /reload the
-- game can list "6. TheFishingLog" while looking it up by name gives 0.
function MF:ChannelNumberFromList()
    if type(GetChannelList) ~= "function" then return end
    local values = { GetChannelList() }
    for i = 1, #values, 3 do
        local id, name = values[i], values[i + 1]
        if type(id) == "number" and id > 0 and type(name) == "string"
            and name:lower() == self.CHANNEL:lower() then return id end
    end
end

-- What each lookup of our channel says, for when the road test can't find it.
function MF:ChannelLookups()
    local id, name = GetChannelName(self.CHANNEL)
    local byNumber = "-"
    if type(id) == "number" and id > 0 then
        local a, b = GetChannelName(id)
        byNumber = ("%s \"%s\""):format(tostring(a), tostring(b))
    end
    return ("by name %s \"%s\", by number %s, in the list %s, setting %s"):format(tostring(id), tostring(name),
        byNumber, tostring(self:ChannelNumberFromList() or "none"), tostring(self.db.settings.channel))
end

function MF:ChannelID(evenIfOff)
    if not (self.CUSTOM_CHANNEL_SUPPORTED or evenIfOff) or not self.db.settings.channel then return nil end
    local id, name = GetChannelName(self.CHANNEL)
    -- The road test goes by the name and the list. Looking the number up
    -- again, as below, has been seen to fail on Forever with both agreeing.
    if evenIfOff and not self.CUSTOM_CHANNEL_SUPPORTED then
        local listed = self:ChannelNumberFromList()
        if type(id) == "number" and id > 0 and type(name) == "string"
            and name:lower() == self.CHANNEL:lower() and (listed == nil or listed == id) then return id end
        return listed
    end
    if type(id) ~= "number" or id <= 0 or type(name) ~= "string"
        or name:lower() ~= self.CHANNEL:lower() then return end
    local actualID, actualName = GetChannelName(id)
    if actualID == id and type(actualName) == "string"
        and actualName:lower() == self.CHANNEL:lower() then return id end
end

local function DiscoveryState(self)
    if not self.discoveryJoin then self.discoveryJoin={attempts=0,last=-math.huge,nextAt=0,readyAt=0} end
    return self.discoveryJoin
end
local function JoinedID(self)
    local id=GetChannelName(self.CHANNEL)
    return type(id)=="number" and id>0 and id or nil
end
-- What happened to the channel this session, newest last, for /tfl diag: each
-- join we asked for, each answer the server sent, and the channel number the
-- game gave at that moment. On Forever the server can have you in the channel
-- while the game still says number 0, and this is how that shows.
local channelLog={}
local function NoteChannel(self,what)
    local id=GetChannelName(self.CHANNEL)
    channelLog[#channelLog+1]={at=GetTime(),what=what,id=type(id)=="number" and id or 0}
    if #channelLog>12 then table.remove(channelLog,1) end
end
function MF:ChannelLog(reset)
    if reset then channelLog={} end -- for the tests
    return channelLog
end
-- In the channel, by the game's number or by the server's word: on Forever the
-- server can have you in while the game gives number 0 (joining a channel the
-- server already has you in, as after a /reload, gets "left" then "joined"
-- back and the game ends on the "left"). The roster scan asks by name, so the
-- server's word is enough for it.
function MF:InDiscoveryChannel()
    if JoinedID(self) then return true end
    local state=self.discoveryJoin
    return state~=nil and state.serverIn~=nil
end
local function DiscoveryConnected(self,state)
    local remove=ChatFrame_RemoveChannel or (ChatFrameUtil and ChatFrameUtil.RemoveChannel)
    if remove and DEFAULT_CHAT_FRAME then pcall(remove,DEFAULT_CHAT_FRAME,self.CHANNEL) end
    if state.joined then return end
    state.joined=true state.error=nil state.attempts=0 state.nextAt=0
    if self.RememberChannel then self:RememberChannel() end
    if not self.CUSTOM_CHANNEL_SUPPORTED then self:Fire("TFL_ROSTER_SYNC")
    else self:Fire("TFL_SYNC") end
end
-- The channels you're in, as "1. General" and so on, and how many. Only
-- used to explain a join that didn't happen: the game is asked to join
-- whatever we count, because a miscount here once stopped the join from
-- ever being tried.
local function ChannelSlots()
    if type(GetChannelList)~="function" then return end
    local values={GetChannelList()}
    local names={}
    for i=1,#values,3 do
        local id,name=values[i],values[i+1]
        if type(id)=="number" and id>0 then names[#names+1]=("%d. %s"):format(id,tostring(name or "?")) end
    end
    return #names,names
end
MF.ChannelSlots=function() return ChannelSlots() end
function MF:DiscoveryJoinStatus()
    if not self.db.settings.channel then return "Automatic discovery is disabled in Options > Data." end
    if JoinedID(self) then
        return self.CHANNEL == self.CHANNEL_BASE and "Discovery channel joined."
            or ("Discovery channel joined: " .. self.CHANNEL .. " (the usual one is locked).")
    end
    local state=DiscoveryState(self)
    local now=GetTime()
    if now<state.readyAt then return ("Discovery channel join starts in %d seconds."):format(math.ceil(state.readyAt-now)) end
    local delay=math.max(0,math.ceil((state.nextAt or now)-now))
    return ("Discovery channel not joined: %s. %d attempt(s); automatic retry in %ds. /tfl sync retries too.")
        :format(state.error or "join has not completed",state.attempts,delay)
end
-- GetChannelList's third value for our channel: the server has put it aside.
function MF:ChannelSetAside()
    if type(GetChannelList)~="function" then return false end
    local values={pcall(GetChannelList)}
    if not values[1] then return false end
    for i=2,#values,3 do
        local name,disabled=values[i+1],values[i+2]
        if type(name)=="string" and not (issecretvalue and (issecretvalue(name) or issecretvalue(disabled)))
            and name:lower()==self.CHANNEL:lower() then
            return disabled==true
        end
    end
    return false
end
function MF:JoinChannel(manual)
    if not self.db or not self.db.settings.channel then return false end
    local state,now=DiscoveryState(self),GetTime()
    if JoinedID(self) then DiscoveryConnected(self,state) return true end
    state.joined=false
    -- The server told us we're in, though the game still says number 0. Asking
    -- again can't help, and a join the server takes for a repeat may take you
    -- out instead, so we wait for it to say we've left, or ten minutes.
    if state.serverIn and now-state.serverIn<600 then
        state.error="the server says you're in it, but the game still gives it number 0"
        return false
    end
    -- The server can set the channel aside: the game still lists it, but
    -- joining is "not allowed" and leaving a "wrong channel name". Asking
    -- again only fills the history, so we wait until it isn't.
    local okAside,aside=pcall(self.ChannelSetAside,self)
    if okAside and aside then
        if state.error~="set aside" then NoteChannel(self,"set aside by the server") end
        state.error="set aside"
        return false
    end
    -- Explicit retries can bypass backoff, but never issue joins faster than 15s.
    if now-state.last<15 or (not manual and (now<state.readyAt or now<state.nextAt)) then return false end
    state.last=now state.attempts=state.attempts+1
    state.nextAt=now+(state.attempts==1 and 15 or 60)
    if type(JoinTemporaryChannel)~="function" then state.error="channel join API unavailable"
    else
        local ok=pcall(JoinTemporaryChannel,self.CHANNEL)
        state.error=ok and "the client has not confirmed membership" or "the client rejected the join request"
        NoteChannel(self,ok and "join asked" or "join refused by the game")
    end
    -- The answer can take a few seconds, so it's looked for twice before
    -- anything is said.
    local function Check(final)
        if self.discoveryJoin~=state or not self.db.settings.channel then return end
        if JoinedID(self) then DiscoveryConnected(self,state) return end
        if not final then return end
        local count,names=ChannelSlots()
        if count and count>=10 then
            state.error=("all ten channel slots look taken (%s); leave one you don't use with /leave <number>")
                :format(table.concat(names,", "))
        end
        if state.attempts>=3 and not state.serverIn and GetTime()-(state.warningAt or -math.huge)>=1800 then
            state.warningAt=GetTime()
            self:Print(self:DiscoveryJoinStatus())
        end
    end
    C_Timer.After(2,function() Check(false) end)
    C_Timer.After(10,function() Check(true) end)
    return false
end
function MF:EnsureDiscoveryChannel()
    if not self.db or not self.db.settings.channel or not self.discoveryJoin then return end
    local state=DiscoveryState(self)
    if GetTime()<state.readyAt then return end
    if JoinedID(self) then
        -- No need to remove chat output on every health check.
        if not state.joined then DiscoveryConnected(self,state) end
    else
        if state.joined then
            state.joined=false state.last=-math.huge state.nextAt=GetTime()
            state.error="membership was lost"
        end
        self:JoinChannel()
    end
end
function MF:LeaveChannel()
    self.discoveryJoin=nil
    if JoinedID(self) then LeaveChannelByName(self.CHANNEL) NoteChannel(self,"left (discovery turned off)") end
end
-- Whether the game lists us in a channel, by name.
local function Listed(name)
    local id=GetChannelName(name)
    if type(id)=="number" and not (issecretvalue and issecretvalue(id)) and id>0 then return true end
    if type(GetChannelList)~="function" then return false end
    local values={pcall(GetChannelList)}
    if not values[1] then return false end
    for i=3,#values,3 do
        local n=values[i]
        if type(n)=="string" and not (issecretvalue and issecretvalue(n)) and n:lower()==name:lower() then return true end
    end
    return false
end
function MF:LeaveOldChannels()
    if not self.db then return 0 end
    local left=0
    for _,name in ipairs(self.OLD_CHANNELS or {}) do
        if name:lower()~=self.CHANNEL:lower() and Listed(name) and type(LeaveChannelByName)=="function" then
            pcall(LeaveChannelByName,name)
            NoteChannel(self,"left the old "..name.." channel")
            left=left+1
        end
    end
    return left
end
MF:On("TFL_LOGIN",function(self)
    -- After the game has restored your channels, and before we join ours.
    C_Timer.After(CHANNEL_JOIN_DELAY-5,function() self:LeaveOldChannels() end)
    self.discoveryJoin={attempts=0,last=-math.huge,nextAt=GetTime()+CHANNEL_JOIN_DELAY,readyAt=GetTime()+CHANNEL_JOIN_DELAY}
    local state=self.discoveryJoin
    C_Timer.After(CHANNEL_JOIN_DELAY,function()
        if self.discoveryJoin==state then self:JoinChannel(true) end
    end)
end)
local discoveryCheckAt=0
MF:OnTick(function(self)
    if GetTime()<discoveryCheckAt then return end
    discoveryCheckAt=GetTime()+5
    self:EnsureDiscoveryChannel()
end)

------------------------------------------------------------------------
-- Test build: a locked channel
--
-- Whoever has been in a custom channel longest owns it, and an owner can put a password on
-- it or ban people. A join is then refused, and the game puts a password box on the
-- player's screen each time the addon retries. Seen in game on 1.60.1: the client fires
-- CHANNEL_PASSWORD_REQUEST with the channel's name, then a WRONG_PASSWORD channel notice.
--
-- So: close the box, stop asking for that name, and use the next one: TFLAnglers2,
-- then 3, up to FALLBACKS. Every copy walks the same list, so everyone ends up in the lowest
-- name that is open. Record sync by whisper, guild and group does not depend on any of this.
--
-- That list is in the source, so somebody can lock all of it. A longer list does not help:
-- each locked name costs every player two seconds and the password box's sound. What they
-- cannot lock ahead of time is a name that did not exist. So:
--   * When the whole list is locked, a copy makes a spare. Its name carries when it was
--     made: the base name, "x", the seconds since the addon's launch date in base 36 by the
--     SERVER's clock (never the player's), and two random letters.
--   * WHO and HERE end with the channel the sender is in ("3", or a spare's "x..." part)
--     and with the names that refused the sender in the last half hour.
--   * Two open channels meeting: the older one wins. An earlier list name beats a later
--     one, any list name beats a spare, and of two spares the one made first. A copy that
--     hears of an older channel asks to join it and moves once it is in.
--   * A channel locked behind its members: they cannot tell, because nothing refuses them.
--     When anyone says ours refused them, we join the channel they are in, announce the move
--     once in the old channel (MOVE, sent on the channel itself, so everyone still inside
--     hears it) and leave. The old name is then left alone for RECHECK seconds; after that
--     we look for ourselves and move back if it lets us in. One such move per RECHECK.
--     One player's word is enough, by the user's decision: a false one costs a silent move.
--     Only what the game actually refused is passed on, never hearsay.
--   * The name a character ended up in is saved for its world and tried first next login.
--   * A copy with no channel, or on a spare, whispers WHO to anglers it meets (tooltips and
--     nameplates find them: Tooltip.lua) and to the three it heard from most recently.
--     If nobody answers it suggests a major city, where there are players to meet.
-- From a later name, one earlier name is asked for again every RECHECK seconds (the one not
-- asked for longest), and we move back when it opens.
-- Waiting times are measured on the local clock; anything compared between players uses
-- GetServerTime().
------------------------------------------------------------------------
local FALLBACKS = 20
local RECHECK = 1800
local lockedAt = {} -- name, lower case -> GetTime() it last refused us (or we last asked)
local lockTold = false

local function ChannelName(index) return index == 1 and MF.CHANNEL_BASE or (MF.CHANNEL_BASE .. index) end
local function ChannelIndex(name)
    if type(name) ~= "string" then return nil end
    name = name:gsub("^%d+%.%s*", ""):lower()
    local base = MF.CHANNEL_BASE:lower()
    if name == base then return 1 end
    if name:sub(1, #base) ~= base then return nil end
    local n = tonumber(name:sub(#base + 1):match("^(%d%d?)$"))
    return n and n >= 2 and n <= FALLBACKS and n or nil
end
-- A spare: the base name, "x", when it was made (seconds since FRESH_START by the server's
-- clock, base 36) and two random letters. The part after the base name is what goes on the wire.
local DIGITS36 = "0123456789abcdefghijklmnopqrstuvwxyz"
local function Base36(n)
    n = math.floor(n)
    local out = ""
    repeat
        local digit = n % 36
        out = DIGITS36:sub(digit + 1, digit + 1) .. out
        n = (n - digit) / 36
    until n < 1
    return out
end
local function SpareParts(suffix) -- "x" .. age .. two letters -> seconds since FRESH_START
    if type(suffix) ~= "string" or #suffix < 4 or #suffix > 10 then return nil end
    local age = suffix:match("^x([0-9a-z]+)%l%l$")
    return age and tonumber(age, 36) or nil
end
local function SpareSuffix(name)
    if type(name) ~= "string" then return nil end
    name = name:gsub("^%d+%.%s*", ""):lower()
    local base = MF.CHANNEL_BASE:lower()
    if name:sub(1, #base) ~= base then return nil end
    local suffix = name:sub(#base + 1)
    return SpareParts(suffix) and suffix or nil
end
-- When a spare says it was made, as server time. Nil for a list name.
local function MadeAt(name)
    local age = SpareParts(SpareSuffix(name))
    return age and age + (tonumber(MF.FRESH_START) or 0) or nil
end
-- The name as we write it, for any spelling of one of our names; nil for anyone else's.
local function Canonical(name)
    local index = ChannelIndex(name)
    if index then return ChannelName(index) end
    local suffix = SpareSuffix(name)
    return suffix and (MF.CHANNEL_BASE .. suffix) or nil
end
function MF:IsOurChannelName(name) return Canonical(name) ~= nil end
local function NewSpare()
    local age = math.max(0, GetServerTime() - (tonumber(MF.FRESH_START) or 0))
    return MF.CHANNEL_BASE .. "x" .. Base36(age) .. string.char(96 + math.random(1, 26), 96 + math.random(1, 26))
end
-- Is channel a the better place to be than channel b? (Both ours.) The older one is.
local function Better(a, b)
    local ia, ib = ChannelIndex(a), ChannelIndex(b)
    if ia and ib then return ia < ib end
    if ia or ib then return ia ~= nil end
    local ma, mb = MadeAt(a) or math.huge, MadeAt(b) or math.huge
    if ma ~= mb then return ma < mb end
    return a:lower() < b:lower()
end
local function Joined(name)
    local id = GetChannelName(name)
    return type(id) == "number" and id > 0
end
-- The first list name that has not refused us lately; nil when they all have.
local function NextOpenName(now)
    for i = 1, FALLBACKS do
        local name = ChannelName(i)
        local at = lockedAt[name:lower()]
        if not at or now - at >= RECHECK then return name end
    end
end

-- The game's "enter the password for <channel>" box. Seen in game: it does appear when the
-- addon's own join is refused, and it stays until the player answers it. Three ways to find
-- it, because the popup code differs between clients: the numbered popup frames, the
-- "each shown dialog" walker, and StaticPopup_Visible. A box asking about a channel that is
-- not one of ours is the player's own and is left alone.
local POPUP = "CHAT_CHANNEL_PASSWORD"
local function Ours(dialog)
    local data = type(dialog) == "table" and dialog.data or nil
    return type(data) ~= "string" or Canonical(data) ~= nil
end
local function CloseDialog(dialog, how)
    if type(dialog) ~= "table" or dialog.which ~= POPUP or not Ours(dialog) then return false end
    if type(dialog.IsShown) == "function" and not dialog:IsShown() then return false end
    if not pcall(dialog.Hide, dialog) then return false end
    MF.passwordBoxesClosed = (MF.passwordBoxesClosed or 0) + 1
    MF.passwordBoxClosedBy = how
    return true
end
local function HidePasswordBox()
    local closed = false
    for i = 1, 8 do
        if CloseDialog(_G["StaticPopup" .. i], "numbered frame") then closed = true end
    end
    if type(StaticPopup_ForEachShownDialog) == "function" then
        pcall(StaticPopup_ForEachShownDialog, function(dialog)
            if CloseDialog(dialog, "dialog walker") then closed = true end
        end)
    end
    if type(StaticPopup_Visible) == "function" then
        local ok, a, b = pcall(StaticPopup_Visible, POPUP)
        MF.passwordBoxSeenAs = ok and (type(a) .. "," .. type(b)) or "error"
        local dialog = ok and (type(b) == "table" and b or type(a) == "table" and a or (type(a) == "string" and _G[a])) or nil
        if type(dialog) == "table" and Ours(dialog) then
            if CloseDialog(dialog, "StaticPopup_Visible") then closed = true
            elseif type(StaticPopup_Hide) == "function" and (type(dialog.IsShown) ~= "function" or dialog:IsShown()) then
                pcall(StaticPopup_Hide, POPUP)
                MF.passwordBoxesClosed = (MF.passwordBoxesClosed or 0) + 1
                MF.passwordBoxClosedBy = "StaticPopup_Hide"
                closed = true
            end
        end
    end
    return closed
end
-- Close it the moment the game opens it, before a frame is drawn, when it is asking about one
-- of our names. hooksecurefunc runs after the game's own function and does not alter it.
local expectingBox = -math.huge
if type(hooksecurefunc) == "function" and type(StaticPopup_Show) == "function" and not MF.inert then
    MF.passwordBoxHook = pcall(hooksecurefunc, "StaticPopup_Show", function(which, channel)
        if which ~= POPUP then return end
        if Canonical(channel) or GetTime() - expectingBox < 2 then HidePasswordBox() end
    end)
end

local candidate          -- a better channel we have asked to join and not heard back about
local refusedAt = {}     -- name, lower case -> GetTime() the game last refused us (lockedAt also holds names merely asked for)
local condemned = {}     -- name, lower case -> GetTime() others told us it turns newcomers away
local function Condemned(name)
    local at = condemned[name:lower()]
    return at ~= nil and GetTime() - at < RECHECK
end
local suggested = {}     -- name, lower case -> true: a peer told us of it and we asked
local peerRefused = 0    -- how many of those refused us; after three we stop taking suggestions
local sparesMade = 0

function MF:ChannelLocked(name, why)
    name = Canonical(name)
    if not name then return end
    -- The game's own handler for the same event may run after ours, or a little later.
    expectingBox = GetTime()
    HidePasswordBox()
    if C_Timer and C_Timer.After then
        for _, delay in ipairs({ 0, 0.2, 1 }) do C_Timer.After(delay, HidePasswordBox) end
    end
    local key, now = name:lower(), GetTime()
    local fresh = not lockedAt[key] or now - lockedAt[key] > 5 -- the event and the notice arrive as a pair
    lockedAt[key], refusedAt[key] = now, now
    if candidate and candidate:lower() == key then candidate = nil end
    if suggested[key] then suggested[key] = nil peerRefused = peerRefused + 1 end
    if not fresh then return end
    self.channelLocks = (self.channelLocks or 0) + 1
    self.lastChannelLock = name .. " " .. tostring(why)
    if key ~= tostring(self.CHANNEL):lower() then return end -- not the one we are settling in: nothing to move
    local state = self.discoveryJoin
    local nextName = NextOpenName(now)
    if not nextName then
        -- The whole list is locked. A name made up on the spot cannot have been.
        if sparesMade >= 2 then
            if state then state.error = "every channel name is locked" state.nextAt = now + RECHECK end
            return
        end
        sparesMade = sparesMade + 1
        nextName = NewSpare()
    end
    self.CHANNEL = nextName
    if state then state.serverIn = nil end -- (1.1.6) the server's word was about the name we are leaving
    if not lockTold then
        lockTold = true
        self:Print("Someone has locked the channel this addon uses to find other anglers. Using another one. "
            .. "Syncing with people you already know is not affected.")
    end
    if state then
        state.joined, state.attempts, state.last, state.nextAt = false, 0, -math.huge, 0
        state.error = "moved to " .. self.CHANNEL .. " (the one before is locked)"
        C_Timer.After(2, function()
            if self.discoveryJoin == state then self:JoinChannel(true) end
        end)
    end
end
-- pcall: asking a client for an event it does not have raises an error.
pcall(MF.On, MF, "CHANNEL_PASSWORD_REQUEST", function(self, name) self:ChannelLocked(name, "PASSWORD_REQUEST") end)
pcall(MF.On, MF, "CHAT_MSG_CHANNEL_NOTICE", function(self, notice, _, _, prefixed, _, _, _, _, base)
    if notice == "WRONG_PASSWORD" or notice == "BANNED" then
        self:ChannelLocked(type(base) == "string" and base ~= "" and base or prefixed, notice)
    end
end)

-- We are in `name`, and it is a better place than MF.CHANNEL: make it ours.
local function Settle(self, name)
    local old = self.CHANNEL
    self.CHANNEL, lockedAt[name:lower()], suggested[name:lower()] = name, nil, nil
    if candidate == name then candidate = nil end
    if old:lower() ~= name:lower() and Joined(old) then
        if Condemned(old) and self.AnnounceMove then self:AnnounceMove(old, name) end
        if type(LeaveChannelByName) == "function" then pcall(LeaveChannelByName, old) end
    end
    local state = self.discoveryJoin
    if state then state.joined, state.error, state.serverIn = false, nil, nil end -- so the next health check announces the channel and scans it
end
local function ShouldSettle(self, name)
    return name:lower() ~= self.CHANNEL:lower() and Joined(name)
        and (not Joined(self.CHANNEL) or Better(name, self.CHANNEL) or Condemned(self.CHANNEL))
end
-- Ask to join a channel without giving up the one we have. MF.CHANNEL only changes once we
-- are in. Whatever the answer, the name is not asked for again for RECHECK seconds.
local function Ask(self, name, now)
    lockedAt[name:lower()] = now
    candidate = name
    if type(JoinTemporaryChannel) == "function" then pcall(JoinTemporaryChannel, name) end
    if C_Timer and C_Timer.After then
        C_Timer.After(3, function() if self.discoveryJoin and ShouldSettle(self, name) then Settle(self, name) end end)
    end
end

-- What goes on the end of WHO and HERE: "3" for the third list name, "xkqzpab" for a spare,
-- "" when we are in none.
function MF:FinderChannelForWire()
    local name = self.CHANNEL
    if not self.db or not self.db.settings.channel or not Joined(name) then return "" end
    local index = ChannelIndex(name)
    return index and tostring(index) or SpareSuffix(name) or ""
end
local function FromWire(field)
    if type(field) ~= "string" then return nil end
    local n = field:match("^%d%d?$") and tonumber(field)
    if n and n >= 1 and n <= FALLBACKS then return ChannelName(n) end
    -- A spare, unless it claims to have been made in the future (two minutes' grace for clocks).
    local age = SpareParts(field)
    if age and age + (tonumber(MF.FRESH_START) or 0) <= GetServerTime() + 120 then return MF.CHANNEL_BASE .. field end
end
local helpAsked = {} -- angler key -> true: told us their channel, or we have asked them
local suggestedAt = -math.huge
function MF:NotePeerChannel(sender, field)
    local name = FromWire(field)
    if not name or type(sender) ~= "string" or (self.IsMe and self:IsMe(sender)) then return end
    helpAsked[self:AnglerKey(sender)] = true
    self.peerChannels = (self.peerChannels or 0) + 1
    self.lastPeerChannel = name
    if not self.db or not self.db.settings.channel or not self.discoveryJoin then return end
    if name:lower() == self.CHANNEL:lower() then return end
    if Joined(self.CHANNEL) and not Better(name, self.CHANNEL) and not Condemned(self.CHANNEL) then return end -- they should come to us; they will hear ours
    local now = GetTime()
    local at = lockedAt[name:lower()]
    if (at and now - at < RECHECK) or peerRefused >= 3 or now - suggestedAt < 30 then return end
    suggestedAt = now
    suggested[name:lower()] = true
    Ask(self, name, now)
end

-- Which of our names refused us in the last half hour, for the end of WHO and HERE: the
-- list names as one base-36 number (bit 0 is the first name), then "." and a spare's wire
-- form if one did. "" when none. "3" = the first two; "mh33.xtp6x2kqz" = all 20 and a spare.
function MF:RefusedChannelsForWire()
    if not self.db or not self.db.settings.channel then return "" end
    local now, mask, spare, spareAt = GetTime(), 0, nil, nil
    for i = 1, FALLBACKS do
        local at = refusedAt[ChannelName(i):lower()]
        if at and now - at < RECHECK then mask = mask + 2 ^ (i - 1) end
    end
    for key, at in pairs(refusedAt) do
        local suffix = now - at < RECHECK and (not spareAt or at > spareAt) and SpareSuffix(key)
        if suffix then spare, spareAt = suffix, at end
    end
    return (mask > 0 and Base36(mask) or "") .. (spare and ("." .. spare) or "")
end

-- Our channel turns newcomers away, somebody says. Join `to` (or the next list name), and
-- leave ours once we are in. At most once per RECHECK.
local movedOnWordAt = -math.huge
local moveHeardAt = {} -- old name, lower case -> GetTime() a MOVE for it was last heard on the channel itself
local function LeaveFor(self, to)
    local now, current = GetTime(), self.CHANNEL
    if now - movedOnWordAt < RECHECK then return false end
    local at = to and lockedAt[to:lower()]
    if to and (to:lower() == current:lower() or (at and now - at < RECHECK)) then to = nil end
    lockedAt[current:lower()] = now -- (before choosing: the next list name must not be the one we are leaving)
    to = to or NextOpenName(now)
    if not to then return false end
    movedOnWordAt = now
    condemned[current:lower()] = now
    self.movedOnOthersWord = (self.movedOnOthersWord or 0) + 1
    Ask(self, to, now)
    return true
end

-- A peer says which names refused it. If ours is among them we cannot tell from inside.
function MF:NotePeerRefusals(sender, field, theirs)
    if type(field) ~= "string" or field == "" or #field > 16 or type(sender) ~= "string" then return end
    if (self.IsMe and self:IsMe(sender)) or not self.db or not self.db.settings.channel or not self.discoveryJoin then return end
    local current = self.CHANNEL
    if not Joined(current) then return end
    local maskText, spare = field:match("^([0-9a-z]*)%.(x[0-9a-z]+)$")
    if not maskText then maskText = field:match("^[0-9a-z]+$") end
    if not maskText or #maskText > 4 then return end
    local mask = tonumber(maskText, 36) or 0
    local index = ChannelIndex(current)
    local named
    if index then named = math.floor(mask / 2 ^ (index - 1)) % 2 == 1
    else named = spare ~= nil and SpareSuffix(current) == spare end
    if named then LeaveFor(self, FromWire(theirs)) end
end

-- "Everyone out": said once in the channel being left, by a copy that has just got into the
-- new one, so the people still inside do not each have to be told by whisper.
local function WireName(name)
    local index = ChannelIndex(name)
    return index and tostring(index) or SpareSuffix(name)
end
function MF:AnnounceMove(old, new)
    local heard = moveHeardAt[old:lower()]
    if heard and GetTime() - heard < 60 then return false end -- they have been told
    local id = GetChannelName(old)
    local from, to = WireName(old), WireName(new)
    local send = C_ChatInfo and C_ChatInfo.SendAddonMessage
    if type(id) ~= "number" or id <= 0 or not from or not to or type(send) ~= "function" then return false end
    -- Straight to the client: the queue's channel road is switched off (CUSTOM_CHANNEL_SUPPORTED).
    local msg = strjoin(SEP, "LIVE1", self.FRESH_START, "MOVE", from, to)
    self.movesAnnounced = (self.movesAnnounced or 0) + 1
    return (pcall(send, self.PREFIX, msg, "CHANNEL", id))
end
function MF.handlers.MOVE(self, sender, from, to)
    local old, new = FromWire(from), FromWire(to)
    if not old or not new or not self.db or not self.db.settings.channel or not self.discoveryJoin then return end
    if self.lastRoad == "CHANNEL" then moveHeardAt[old:lower()] = GetTime() end
    if old:lower() ~= self.CHANNEL:lower() or not Joined(old) then return end
    self.movesHeard = (self.movesHeard or 0) + 1
    LeaveFor(self, new)
end

-- Saved for this world (World.lua keeps it with the world's other data), tried first next login.
function MF:RememberChannel()
    if not self.db or self.channelBaseOverridden then return end
    local name = Canonical(self.CHANNEL)
    self.db.finderChannel = name and name ~= self.CHANNEL_BASE and name or nil
end
local loginAt
MF:On("TFL_LOGIN", function(self)
    loginAt = GetTime()
    local saved = self.db and self.db.finderChannel
    saved = type(saved) == "string" and Canonical(saved) or nil
    if saved then self.CHANNEL = saved end -- if it refuses us now, the walk starts from the top of the list
end)

-- No channel, or one of our own making: ask the anglers we meet where everyone is.
local function Stranded(self)
    return self.db and self.db.settings.channel and self.discoveryJoin
        and (not Joined(self.CHANNEL) or SpareSuffix(self.CHANNEL) ~= nil) and true or false
end
local function AskWhere(self, name)
    self:Whisper(name, "WHO", self.Version and self.Version() or "?") -- the tag (Placed.lua) carries our channel
end
local metAt, metCount = -math.huge, 0
function MF:MetPeer(sender)
    if type(sender) ~= "string" or not Stranded(self) then return end
    local key, now = self:AnglerKey(sender), GetTime()
    if key == "" or helpAsked[key] or now - metAt < 10 or metCount >= 20 then return end
    helpAsked[key], metAt, metCount = true, now, metCount + 1
    AskWhere(self, sender)
end

local lowerCheckAt, recheckAt = 0, -math.huge
local askedSeen, cityTold = false, false
MF:OnTick(function(self)
    local now = GetTime()
    if now < lowerCheckAt then return end
    lowerCheckAt = now + 30
    if not self.db or not self.db.settings.channel or not self.discoveryJoin then return end
    -- An earlier ask went through, or we are sitting in a list name better than ours.
    if candidate and ShouldSettle(self, candidate) then return Settle(self, candidate) end
    local index = ChannelIndex(self.CHANNEL)
    local below = index and index - 1 or FALLBACKS -- list names better than where we are
    for i = 1, below do
        local name = ChannelName(i)
        if ShouldSettle(self, name) then return Settle(self, name) end
    end
    if loginAt and Stranded(self) then
        local since = now - loginAt
        if not askedSeen and since >= 105 then
            askedSeen = true
            local list = {}
            for _, a in pairs(self.db.anglersSeen or {}) do
                if type(a) == "table" and type(a.name) == "string" and tonumber(a.at) then list[#list + 1] = a end
            end
            table.sort(list, function(x, y) return x.at > y.at end)
            for i = 1, math.min(3, #list) do
                helpAsked[self:AnglerKey(list[i].name)] = true
                AskWhere(self, list[i].name)
            end
        end
        if not cityTold and since >= 210 and (self.peerChannels or 0) == 0 then
            cityTold = true
            self:Print("Still looking for other anglers: the usual channel is locked and nobody you know has answered. "
                .. "Head to a major city. The addon picks up anglers near you there and joins them.")
        end
    end
    -- In a later name: ask for one earlier name again, the one not asked for longest.
    if below < 1 or not Joined(self.CHANNEL) or now - recheckAt < RECHECK then return end
    local pick, pickAt
    for i = 1, below do
        local name = ChannelName(i)
        local at = lockedAt[name:lower()] or -math.huge
        if now - at >= RECHECK and (not pickAt or at < pickAt) then pick, pickAt = name, at end
    end
    if pick then
        recheckAt = now
        Ask(self, pick, now)
    end
end)

------------------------------------------------------------------------
-- Sending
------------------------------------------------------------------------

local function GroupDist()
    if IsInRaid() then return "RAID" end
    if IsInGroup() then return "PARTY" end
end

-- Live catch reports must not expire behind a large record-book sync.
-- They still consume the same token bucket and server throttle budget.
function MF:SendNearby(...)
    local msg = strjoin(SEP, ...)
    local id, group, roads = self:ChannelID(), GroupDist(), 0
    if id then Enqueue("CHANNEL", id, msg, true) roads = roads + 1 end
    if IsInGuild() then Enqueue("GUILD", nil, msg, true) roads = roads + 1 end
    if group then Enqueue(group, nil, msg, true) roads = roads + 1 end
    if not id and not self.CUSTOM_CHANNEL_SUPPORTED then
        local map = select(8, ...)
        for _, peer in ipairs(self:NearbyWhisperPeers(map)) do
            Enqueue("WHISPER", peer, msg, true)
            roads = roads + 1
        end
    end
    return roads
end

-- Whispering someone who has just logged out, or whose name we got in a
-- shape the server won't take, puts an error in the chat window that the
-- player never asked for. We swallow that line if it names someone we
-- whispered a moment ago - it's our doing, not theirs.
local NOT_FOUND_WINDOW = 10
local lastError, lastErrorAt = nil, -math.huge

-- A two-word name refused in one form is tried once in the other. Which form
-- we keep using is only decided by an answer (ConfirmWhisperForm): the
-- server has dropped whispers without a word before, so silence after a
-- send proves nothing.
function MF:RetryWhisperForm(key)
    local w = lastWhisper[key]
    if not w then return end
    if w.retried then w.failed = true return end
    local plain, realm = self:SplitName(w.to)
    local alt = plain
    if not realm then
        -- Their own realm if we were told it, else ours.
        local _, theirs = self:SplitName(w.full or "")
        local r = theirs or self:RealmName()
        if r == "" then return end
        alt = plain .. "-" .. r
    end
    lastWhisper[key] = { msg = w.msg, to = alt, full = w.full, at = GetTime(), retried = true }
    Enqueue("WHISPER", alt, w.msg)
end

-- A whisper back from someone we just whispered: the form we used reached
-- them, so it's the one to use from now on.
function MF:ConfirmWhisperForm(sender)
    local key = WhisperKey(sender)
    local w = lastWhisper[key]
    if not w or GetTime() - w.at > 60 or w.failed or not self.db then return end
    self.db.whisperRealm = select(2, self:SplitName(w.to)) ~= nil
    lastWhisper[key] = nil
end

function MF:IsAddonWhisperError(text)
    if type(text) ~= "string" then return false end
    local template = ERR_CHAT_PLAYER_NOT_FOUND_S or "No player named '%s' is currently playing."
    local pattern = "^" .. template:gsub("([%(%)%.%%%+%-%*%?%[%]%^%$])", "%%%1")
        :gsub("%%%%s", "(.-)") .. "$"
    local missing = text:match(pattern)
    if not missing then return false end
    local key = WhisperKey(missing)
    local now = GetTime()
    for name, at in pairs(whispered) do
        if now - at > NOT_FOUND_WINDOW then
            whispered[name] = nil
        end
    end
    if whispered[key] == nil then return false end
    -- The game asks this once for every chat window showing the error, so
    -- one error must only be counted and acted on once.
    if lastError == text and now - lastErrorAt < 1 then return true end
    lastError, lastErrorAt = text, now
    -- Hidden from chat, but counted: a whisper the server couldn't deliver
    -- is the first thing to rule out when nobody answers.
    MF.whispersNotFound = (MF.whispersNotFound or 0) + 1
    MF.lastNotFound = missing
    MF:RetryWhisperForm(key)
    return true
end

-- The channel's own notices. The channel is taken out of the chat window once the join is
-- confirmed, but on Forever the server often turns the first join down at login
-- (NOT_ALLOWED_IN_CHANNEL, INVALID_NAME) and those answers arrive while the window still
-- lists it: "[10. TheFishingLog] That operation is not permitted in this channel." A later
-- try goes through, so the answer is kept for /tfl diag instead of shown. YOU_LEFT is let
-- through: the chat window needs it to forget the channel, and leaving is yours to see.
local function OurNotice(self, prefixed, base)
    local ok, ours = pcall(function()
        local name = type(base) == "string" and base ~= "" and base
            or (type(prefixed) == "string" and prefixed:gsub("^%d+%.%s*", "")) or ""
        return name:lower() == tostring(self.CHANNEL):lower()
    end)
    return ok and ours
end

-- Every answer the server sends about the channel, whether or not a chat
-- window shows it: kept for /tfl diag, and joined or left is what we go by
-- when the game's channel number says otherwise.
MF:On("CHAT_MSG_CHANNEL_NOTICE", function(self, notice, _, _, prefixed, _, _, _, _, base)
    if type(notice) ~= "string" or not OurNotice(self, prefixed, base) then return end
    local state = self.discoveryJoin
    NoteChannel(self, "server: " .. notice)
    if not state then return end
    if notice == "YOU_JOINED" or notice == "YOU_CHANGED" then
        local was = state.serverIn
        state.serverIn = GetTime()
        -- The game's own join confirmation starts the search for who's in the
        -- channel; when the game says 0 that never comes, so the server's word does.
        if not was then
            C_Timer.After(3, function()
                if self.discoveryJoin == state and state.serverIn and not JoinedID(self) then
                    self:Fire("TFL_ROSTER_SYNC")
                end
            end)
        end
    elseif notice == "YOU_LEFT" then
        state.serverIn = nil
    end
end)

function MF:IsDiscoveryChannelNotice(notice, prefixed, base)
    if notice == "YOU_LEFT" then return false end
    local name = type(base) == "string" and base ~= "" and base
        or (type(prefixed) == "string" and prefixed:gsub("^%d+%.%s*", "")) or ""
    if not self:IsOurChannelName(name) then return false end
    if notice == "WRONG_PASSWORD" or notice == "BANNED" then self:ChannelLocked(name, notice) end
    if name:lower() ~= tostring(self.CHANNEL):lower() then return true end -- one of our other names: hidden, nothing to record
    if notice ~= "YOU_JOINED" and notice ~= "YOU_CHANGED" then
        local state = self.discoveryJoin
        if state and not JoinedID(self) then state.error = "the server answered " .. tostring(notice) end
        MF.lastChannelNotice = tostring(notice)
    end
    return true
end

MF:On("TFL_INIT", function()
    if ChatFrame_AddMessageEventFilter then
        ChatFrame_AddMessageEventFilter("CHAT_MSG_SYSTEM", function(_, _, text)
            return MF:IsAddonWhisperError(text)
        end)
        local function Notice(_, _, notice, _, _, prefixed, _, _, _, _, base)
            return MF:IsDiscoveryChannelNotice(notice, prefixed, base)
        end
        ChatFrame_AddMessageEventFilter("CHAT_MSG_CHANNEL_NOTICE", Notice)
        ChatFrame_AddMessageEventFilter("CHAT_MSG_CHANNEL_NOTICE_USER", Notice)
    end
end)

-- Match traffic: the channel AND your group. Receivers drop duplicates.
function MF:Send(...)
    local msg = strjoin(SEP, ...)
    local id, group = self:ChannelID(), GroupDist()
    if id then Enqueue("CHANNEL", id, msg) end
    if group then Enqueue(group, nil, msg) end
    self:Debug("send " .. msg:sub(1, 120) .. ((id or group) and "" or " (nowhere to send!)"))
end

-- Guild chat only (guild-only noticeboard events).
function MF:SendGuild(...)
    local msg = strjoin(SEP, ...)
    Enqueue("GUILD", nil, msg)
    self:Debug("send(guild) " .. msg:sub(1, 120))
end

-- One player only (tooltip lookups). Works without the channel.
function MF:Whisper(target, ...)
    local msg = strjoin(SEP, ...)
    local to = self:WhisperName(target)
    if not to or to == "" then return end
    if to:find(" ", 1, true) then
        lastWhisper[WhisperKey(to)] = { msg = msg, to = to, full = target, at = GetTime() }
    end
    Enqueue("WHISPER", to, msg)
    self:Debug("whisper " .. self:ShortName(target) .. ": " .. msg:sub(1, 120))
end

-- Realm-wide traffic (records, bounty, backups): the channel, else your group.
function MF:SendChannel(...)
    local msg = strjoin(SEP, ...)
    local id, group = self:ChannelID(), GroupDist()
    if id then
        Enqueue("CHANNEL", id, msg)
    elseif group then
        Enqueue(group, nil, msg)
    end
    self:Debug("send(ch) " .. msg:sub(1, 120))
end

-- Records and the census go to your guild as well as the channel. Forever's
-- Updated and Classic experiences don't appear to share one, so guildmates
-- on the other side of that line would never see each other's records.
-- Handlers ignore what they already have, so the second copy costs nothing.
function MF:SendWide(...)
    self:SendChannel(...) -- the channel, or the group when there's no channel
    local msg = strjoin(SEP, ...)
    if IsInGuild() then Enqueue("GUILD", nil, msg) end
    -- And the group as well, not only as a fallback: a channel that's joined
    -- but silent would otherwise leave two anglers in the same party unable
    -- to hear each other.
    local group = GroupDist()
    if group and self:ChannelID() then Enqueue(group, nil, msg) end
end

-- One message, straight to the client, on a channel named by the player:
-- the road test's way to try a channel other than ours. Returns the channel
-- number and what the game answered, or nil when we're not in it.
function MF:PingNamedChannel(channel, ...)
    local id = GetChannelName(channel)
    if type(id) ~= "number" or id <= 0 then
        id = nil
        if type(GetChannelList) == "function" then
            local values = { GetChannelList() }
            for i = 1, #values, 3 do
                if type(values[i]) == "number" and values[i] > 0 and type(values[i + 1]) == "string"
                    and values[i + 1]:lower() == channel:lower() then id = values[i] end
            end
        end
        if not id then return nil end
    end
    local msg = strjoin(SEP, ...)
    if GetServerTime() >= self.FRESH_START then msg = strjoin(SEP, "LIVE1", self.FRESH_START, msg) end
    local ok, result = pcall(C_ChatInfo.SendAddonMessage, self.PREFIX, msg, "CHANNEL", id)
    return id, ok and result or ("an error: " .. tostring(result))
end

-- Send down one named road, for the road test. Returns false if that road
-- isn't available to us at all (no channel, not in a group, no guild).
function MF:SendVia(road, ...)
    local msg = strjoin(SEP, ...)
    if road == "CHANNEL" then
        local id = self:ChannelID(true)
        if not id then return false end
        Enqueue("CHANNEL", id, msg)
    elseif road == "GUILD" then
        if not IsInGuild() then return false end
        Enqueue("GUILD", nil, msg)
    elseif road == "PARTY" or road == "RAID" then
        if GroupDist() ~= road then return false end
        Enqueue(road, nil, msg)
    else
        Enqueue(road, nil, msg)
    end
    return true
end

------------------------------------------------------------------------
-- Replying to requests
--
-- A request on the channel reaches everyone, so replies are staggered by a
-- random delay to avoid a burst. ReplyOnce is for requests only one player
-- needs to answer: whoever's timer fires first answers, and everyone who
-- sees that answer (MarkAnswered) stays quiet.
------------------------------------------------------------------------

local answered = {} -- topic -> GetTime() it was last answered

function MF:ReplySoon(minDelay, spread, send)
    local generation=self.dataGeneration
    C_Timer.After(minDelay + math.random() * spread,function()
        if generation==self.dataGeneration then send() end
    end)
end

function MF:MarkAnswered(topic)
    answered[topic] = GetTime()
end

function MF:ReplyOnce(topic, minDelay, spread, send)
    local asked = GetTime()
    self:ReplySoon(minDelay, spread, function()
        if (answered[topic] or 0) >= asked then return end -- someone beat us to it
        answered[topic] = GetTime()
        send()
    end)
end

------------------------------------------------------------------------
-- Receiving
------------------------------------------------------------------------

local partial = {}   -- sender#id -> { n, got, parts, at, lastAt }
local finished = {}  -- sender#id -> GetTime(), so channel+group copies run once

function MF:CommunicationStatus()
    return ("%d packets queued; %d transfers receiving; %d completed; %d expired; %d dropped from other worlds"):format(
        #queue, self.Count(partial), self.transfersDone or 0, self.transfersLost or 0, self.otherWorldsHeard or 0)
end

function MF:SyncTransfersPending()
    for _, item in ipairs(queue) do if item.transfer then return true end end
    -- An out-of-order first chunk can arrive later; do not close an active
    -- report while an unidentified FishingLog transfer is still arriving.
    for _, buf in pairs(partial) do if buf.syncKind or not buf.kindKnown then return true end end
    return false
end

local function Dispatch(self, sender, text)
    local envelope,epoch,body=strsplit(SEP,text,3)
    if GetServerTime()>=self.FRESH_START then
        if envelope~="LIVE1" or tonumber(epoch)~=self.FRESH_START or not body then return end
        text=body
    elseif envelope=="LIVE1" then return end
    local fields = { strsplit(SEP, text) }
    local kind = table.remove(fields, 1)
    -- (test build, Placed.lua) A copy of the test build ends some messages with a marked
    -- field saying which region and rule set it is on. It is taken off before the message's
    -- own handler sees the fields. Someone who says they are on another one is not ours to
    -- hear: dropped and counted for /tfl diag.
    local last = fields[#fields]
    if type(last) == "string" and last:sub(1, 1) == "!" and self.NoteWorldTag and self:NoteWorldTag(sender, last) then
        fields[#fields] = nil
    end
    if self.SenderElsewhere and self:SenderElsewhere(sender) then
        self.otherWorldsHeard = (self.otherWorldsHeard or 0) + 1
        return
    end
    if self.NoteSender then self:NoteSender(sender) end -- (test build) whoever is sharing with us right now is in our world
    self:NoteSeen(sender)
    -- Handlers take fields, not plumbing; the road a message came down is
    -- only of interest to the road test, which reads it here.
    local handler = handlers[kind]
    self:Debug("recv " .. self:ShortName(sender) .. ": " .. text:sub(1, 120))
    if handler then
        -- What arrives was written by another client, which may be older,
        -- newer or simply broken. A message it got wrong is dropped and
        -- counted for /tfl diag, rather than raising a Lua error on ours.
        local context = self.SyncMessageBegin and self:SyncMessageBegin(sender, self.lastRoad, kind, fields)
        local previous = self.syncReceiveContext
        self.syncReceiveContext = context
        local ok, err = pcall(handler, self, sender, unpack(fields))
        self.syncReceiveContext = previous
        if context then self:SyncMessageEnd(context, ok) end
        if not ok then
            self.handlerErrors = (self.handlerErrors or 0) + 1
            self.lastHandlerError = tostring(kind) .. ": " .. tostring(err):sub(1, 160)
            if self.db and self.db.debug and self.ReportError then self.ReportError(err) end
        end
    end
end

local function Reassemble(self, sender, rest)
    local id, i, n, part = strsplit(SEP, rest or "", 4)
    local key = sender .. "#" .. tostring(id)
    i, n = tonumber(i), tonumber(n)
    if not id or not id:match("^%d+$") or #id>4 or not i or not n
        or i~=math.floor(i) or n~=math.floor(n) or n<1 or n>MAX_PARTS
        or i<1 or i>n or type(part)~="string" or #part>CHUNK_LEN or finished[key] then return end
    local buf = partial[key]
    if buf and buf.n~=n then return end
    if not buf then
        if self.Count(partial)>=MAX_PARTIAL then
            MF.transfersRefused = (MF.transfersRefused or 0) + 1
            return
        end
        buf = { n = n, got = 0, parts = {}, at = GetTime(), lastAt = GetTime(), sender=sender, road=self.lastRoad }
        partial[key] = buf
    end
    if not buf.parts[i] then
        buf.parts[i] = part or ""
        buf.got = buf.got + 1
        -- Refresh only on progress. Duplicate fragments must not keep an
        -- abandoned transfer alive. A throttled map sync can exceed 120s.
        buf.lastAt = GetTime()
        if i == 1 and self.IsSyncKind then
            local first, epoch, body = strsplit(SEP, part, 3)
            buf.kindKnown = true
            if GetServerTime() >= self.FRESH_START then
                first = first == "LIVE1" and tonumber(epoch) == self.FRESH_START and body and body:match("^([^~]+)")
            elseif first == "LIVE1" then first = nil end
            if first and self:IsSyncKind(first) then buf.syncKind, buf.sender, buf.road = first, sender, self.lastRoad end
        end
        if buf.syncKind then self:SyncPacketStarted(sender, self.lastRoad, "in", buf.syncKind) end
    end
    if buf.got == buf.n then
        partial[key] = nil
        finished[key] = GetTime()
        MF.transfersDone = (MF.transfersDone or 0) + 1
        Dispatch(self, sender, table.concat(buf.parts))
    end
end

-- What arrives, and by which road. When two anglers can't see each other's
-- records this is the question that settles it: a channel that's joined but
-- silent looks exactly like one that works.
MF.heard = {}

MF:On("CHAT_MSG_ADDON", function(self, prefix, text, dist, sender)
    if prefix ~= self.PREFIX or not self.me then return end
    if type(text)~="string" or #text>MAX_LEN or type(sender)~="string" or sender=="" then return end
    self.heard[dist or "?"] = (self.heard[dist or "?"] or 0) + 1
    self.lastRoad = dist
    -- Some chat types deliver the name without the realm.
    sender = self:FullName(sender)
    if self:IsMe(sender) then return end
    if dist == "WHISPER" then self:ConfirmWhisperForm(sender) end
    -- Whatever they were telling us, we now know they're out there.

    local kind, rest = strsplit(SEP, text, 2)
    if kind == "P" then
        Reassemble(self, sender, rest)
    else
        Dispatch(self, sender, text)
    end
end)

-- For /tfl diag: long messages put together, given up, and turned away.
function MF:TransferCounts()
    return self.transfersDone or 0, self.transfersLost or 0, self.transfersRefused or 0, self.Count(partial)
end

function MF:ResetCommunicationState()
    queue,whispered,answered,partial,finished={},{},{},{},{}
    self.heard={}
    self.transfersDone, self.transfersLost, self.transfersRefused = 0, 0, 0
    if self.ResetSyncActivity then self:ResetSyncActivity() end
end

-- Forget reassembly state that's old enough not to matter: finished
-- messages can't arrive again, and half-received ones lost a part.
local sincePrune = 0
MF:OnTick(function()
    sincePrune = sincePrune + 1
    if sincePrune < PRUNE_EVERY then return end
    sincePrune = 0
    local cutoff = GetTime() - CACHE_LIFETIME
    for key, at in pairs(finished) do
        if at < cutoff then finished[key] = nil end
    end
    for key, buf in pairs(partial) do
        if (buf.lastAt or buf.at) < GetTime() - TRANSFER_IDLE or GetTime() - buf.at > MAX_TRANSFER_AGE then
            partial[key] = nil
            MF.transfersLost = (MF.transfersLost or 0) + 1
            MF.lastTransferLost = { from = key:match("^(.-)#"), got = buf.got, n = buf.n, at = GetTime() }
            if buf.syncKind then MF:SyncTransferFailed(buf.sender, buf.road, buf.syncKind)
            elseif not buf.kindKnown and MF.SyncUnknownTransferFailed then MF:SyncUnknownTransferFailed(buf.sender) end
        end
    end
    for topic, at in pairs(answered) do
        if at < cutoff then answered[topic] = nil end
    end
end)
