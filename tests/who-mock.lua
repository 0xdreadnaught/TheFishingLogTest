-- A stand-in for the game's /who, for the tests that load Placed.lua.
--   local W = assert(loadfile("tests/who-mock.lua"))(F)
--   W.install()            before each client is made (fresh functions, so hooks do not pile up)
--   W.client = c           whose WHO_LIST_UPDATE the answers go to
--   W.away[key] = true     this angler is not on our rule set (or not online): /who lists
--                          only a near namesake
--   W.confirm(c)           presses "the mouse" every seven seconds until nothing is left to check
-- An answer is delivered by W.deliver(), after the call that asked has returned, as the game does.
local F = ...
local W = { away = {}, log = {}, form = "exact", hardware = true, answers = {}, toUi = false, routes = {} }

local function key(name) return (name:lower():gsub("[%s%-]", "")) end

-- What the server makes of a query: the name asked for, if it is written the way this server reads.
local function asked(query)
    local exact = query:match("^x%-(.+)$")
    if exact then return W.form == "exact" and (exact:gsub("%-", " ")) or nil end
    local named = query:match('^n%-"(.+)"$')
    if named then return W.form == "name" and named or nil end
    return W.form == "plain" and query or nil
end

function W.install()
    W.away, W.log, W.answers, W.toUi, W.routes, W.form, W.hardware, W.results = {}, {}, {}, false, {}, "exact", true, {}
    W.shownInChat = 0
    WHO_TAG_EXACT, WHO_TAG_NAME = "x-", "n-"
    hooksecurefunc = function(t, k, fn)
        local orig = t[k]
        t[k] = function(...) orig(...) fn(...) end
    end
    C_FriendList = {
        SetWhoToUi = function(v) W.toUi = v; W.routes[#W.routes + 1] = v end,
        GetWhoToUi = function() return W.toUi end,
        GetNumWhoResults = function() return #W.results, #W.results end,
        GetWhoInfo = function(i) return W.results[i] end,
        SendWho = function(query)
            W.log[#W.log + 1] = query
            if not W.hardware then return end -- the game drops a /who that no key press is behind
            local name = asked(query)
            local results = {}
            if name then
                results[#results + 1] = { fullName = name .. "son", area = "Elsewhere" } -- a name that only starts the same
                if not W.away[key(name)] then results[#results + 1] = { fullName = name, area = "Here" } end
            end
            local route = W.toUi
            W.answers[#W.answers + 1] = function()
                W.results = results
                if not route then W.shownInChat = W.shownInChat + 1 end
                if route and W.client then W.client:Fire("WHO_LIST_UPDATE") end
            end
        end,
    }
end

function W.deliver()
    local answers = W.answers
    W.answers = {}
    for _, fn in ipairs(answers) do fn() end
    return #answers
end

function W.confirm(c, source)
    W.client = c
    for _ = 1, 60 do
        F.advance(7)
        if not c:WhoPulse(source or "click") then break end
        W.deliver()
    end
end

return W
