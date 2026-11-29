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

MF.PREFIX = "FishingLog"
-- The channel anglers meet in: its member list is how The Fishing Log finds
-- anglers outside your guild. 1.1.6 moved here from TheFishingLog, which the
-- server had come to refuse some players outright (NOT_ALLOWED_IN_CHANNEL on
-- every join, and no member list), while a fresh channel lists its members.
MF.CHANNEL = "TFLAnglers"
-- Channels of earlier versions, left once at login so they don't hold one of
-- your ten channel slots.
MF.OLD_CHANNELS = { "TheFishingLog" }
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
    if kind == "GMATCH1" then
        local _, _, inner = strsplit(SEP, msg, 4)
        kind = inner -- private match controls keep the same queue priority
    end
    priority = MATCH_CONTROL[kind] and 2 or ((priority or kind == "CATCH" or kind == "SCORE" or kind == "RACK1") and 1 or 0)
    -- Keep arrival order within each class. Match controls precede live
    -- catches, which precede bulk sync, without bypassing the token bucket.
    local function Insert(item)
        item.priority = priority
        local at = #queue + 1
        for i, queued in ipairs(queue) do
            if (queued.priority or 0) < priority then at = i break end
        end
        table.insert(queue, at, item)
    end
    if GetServerTime()>=MF.FRESH_START then msg=strjoin(SEP,"LIVE1",MF.FRESH_START,msg) end
    if #msg <= MAX_LEN then
        local item = { dist = dist, target = target, msg = msg, at = GetTime(), kind = kind }
        Insert(item)
        return
    end
    chunkID = chunkID % 9999 + 1
    local n = math.ceil(#msg / CHUNK_LEN)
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
    if JoinedID(self) then return "Discovery channel joined." end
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
    if not OurNotice(self, prefixed, base) then return false end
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

local partial = {}   -- sender#id -> { n, got, parts, at }
local finished = {}  -- sender#id -> GetTime(), so channel+group copies run once

local function Dispatch(self, sender, text)
    local envelope,epoch,body=strsplit(SEP,text,3)
    if GetServerTime()>=self.FRESH_START then
        if envelope~="LIVE1" or tonumber(epoch)~=self.FRESH_START or not body then return end
        text=body
    elseif envelope=="LIVE1" then return end
    self:NoteSeen(sender)
    local fields = { strsplit(SEP, text) }
    local kind = table.remove(fields, 1)
    -- Handlers take fields, not plumbing; the road a message came down is
    -- only of interest to the road test, which reads it here.
    local handler = handlers[kind]
    self:Debug("recv " .. self:ShortName(sender) .. ": " .. text:sub(1, 120))
    if handler then
        -- What arrives was written by another client, which may be older,
        -- newer or simply broken. A message it got wrong is dropped and
        -- counted for /tfl diag, rather than raising a Lua error on ours.
        local ok, err = pcall(handler, self, sender, unpack(fields))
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
        buf = { n = n, got = 0, parts = {}, at = GetTime(), lastAt = GetTime() }
        partial[key] = buf
    end
    if not buf.parts[i] then
        buf.parts[i] = part or ""
        buf.got = buf.got + 1
        buf.lastAt = GetTime() -- only a new part keeps it alive, not a repeat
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
        end
    end
    for topic, at in pairs(answered) do
        if at < cutoff then answered[topic] = nil end
    end
end)
