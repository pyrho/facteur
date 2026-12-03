-- Logic/Disenchant.lua
-- What disenchanting an item is worth, taken from Disenchant Buddy itself
-- (BreakBB, v2.9.0, installed on this client as DisenchantBuddy_Forever.toc).
--
-- WHY THERE IS NO DIRECT API CALL. Disenchant Buddy keeps every result table
-- in its own PRIVATE namespace (`local DisenchantBuddy = select(2, ...)` in
-- all 12 of its files) and publishes no global: nothing is reachable from
-- another addon. Its SavedVariables (DisenchantBuddy_Profile) hold display
-- settings only -- on this install the file is literally an empty table. So
-- there is no table to read and NOTHING HERE EVER WRITES to the addon.
--
-- What it does instead is ask the addon the way a player does: with a game
-- tooltip. Disenchant Buddy hooks item tooltips (TooltipDataProcessor post
-- call -- `OnTooltipSetItem` does not exist on 16001, so it takes that branch,
-- DisenchantBuddy/DisenchantBuddy.lua:58-64) and appends its lines to EVERY
-- GameTooltip, including the hidden one built here from the client's own
-- GameTooltipTemplate. `GameTooltip:SetItemByID` is a shipped Blizzard call
-- (Blizzard_MountCollection.lua:510 and six more in the 16001 UI source), and
-- we read back the fontstrings those lines landed in.
--
-- Its line format (enUS, GetCoinTextureString), left/right of one double line:
--   left : "  |T<dust texture>:0|t |cff1eff00Greater Magic Essence|r"
--   right: "75% (1-2) x |TInterface\MoneyFrame\UI-GoldIcon:0:0:2:0|t 12"
-- The percentage and the coin ICONS are locale independent, so both the
-- probability and the unit price parse on any client; the material NAME is
-- never parsed.
--
-- Answers are cached per (quality, classID, item level) because Disenchant
-- Buddy's own tables are keyed on exactly those three: one probe answers every
-- item in the same bracket.
--
-- Everything degrades to nil:
--   * Disenchant Buddy not loaded -> the module is off (its own load-time
--     global is the probe; no API call, no ns.Call counter moves).
--   * Its modifier-key setting is on -> the addon stays silent for a plain
--     tooltip, so the module reports that instead of guessing.
--   * No Auctionator price (the addon prints the coin only with one) -> no
--     value, no route.

local _, ns = ...

local DE = {}

local MAX_PENDING = 12    -- items queued per scan pass
local MAX_TRIES = 4       -- settle reads: the addon fetches each material async
local CATCH_UP = 0.05     -- first re-read delay, in seconds

-- "quality:classID:iLvl" -> copper for ONE unit, or false once asked and empty.
local cache = {}
local queue = {}          -- { { key = ..., itemID = ... }, ... }
local queued = {}         -- key -> true while it sits in queue
local inflight            -- the key the tooltip currently holds
local tries = 0
local probe               -- the hidden GameTooltip
local probeBroken = false -- the client refused to give us a tooltip
local refreshed = false   -- one redraw per batch, never a loop

local Pump, Finish         -- forwards: they call each other

--- Is Disenchant Buddy loaded? Its first file sets this global on load
--- (DisenchantBuddy/DisenchantBuddy.lua:4) and nothing else on the client does.
function DE.Enabled()
    return rawget(_G, "DisenchantBuddy_Profile") ~= nil
end

--- The addon's own gate: with a modifier set it only answers a modified
--- tooltip (DisenchantBuddy.lua:29-33), which a hidden frame cannot fake.
function DE.Modifier()
    local profile = rawget(_G, "DisenchantBuddy_Profile")
    if type(profile) ~= "table" then return nil end
    local modifier = profile.Modifier
    if type(modifier) == "string" and modifier ~= "" and modifier ~= "OFF" then
        return modifier
    end
    return nil
end

--- Copper in a GetCoinTextureString result ("|T...UI-GoldIcon...|t 12"), or in
--- the plain "12g 30s 45c" form some clients print. nil when there is no coin.
local function Coins(text)
    text = tostring(text or "")
    local copper, found = 0, false
    for path, amount in text:gmatch("|T([^:|]+)[^|]*|t%s*(%d+)") do
        local n = tonumber(amount) or 0
        if path:find("GoldIcon", 1, true) then
            copper, found = copper + n * 10000, true
        elseif path:find("SilverIcon", 1, true) then
            copper, found = copper + n * 100, true
        elseif path:find("CopperIcon", 1, true) then
            copper, found = copper + n, true
        end
    end
    if found then return copper end
    local g, s, c = text:match("(%d+)%s*g%s*(%d+)%s*s%s*(%d+)%s*c")
    if g then return tonumber(g) * 10000 + tonumber(s) * 100 + tonumber(c) end
    g, s = text:match("(%d+)%s*g%s*(%d+)%s*s")
    if g then return tonumber(g) * 10000 + tonumber(s) * 100 end
    g = text:match("(%d+)%s*g%s*$")
    if g then return tonumber(g) * 10000 end
    return nil
end

--- Copper for ONE item, from the lines Disenchant Buddy added to a tooltip:
--- { { left = ..., right = ... }, ... }. nil when it added no priced result
--- (not disenchantable, no price data, addon not hooked).
function DE.Parse(lines)
    if type(lines) ~= "table" then return nil end
    local total, used = 0, 0
    for _, line in ipairs(lines) do
        local right = type(line) == "table" and tostring(line.right or "") or ""
        local probability = tonumber(right:match("(%d+)%%"))
        if probability then
            local low, high = right:match("%((%d+)%s*%-%s*(%d+)%)")
            low, high = tonumber(low), tonumber(high)
            if not low then
                low = tonumber(right:match("%((%d+)%)"))
                high = low
            end
            local unit = Coins(right)
            -- The addon's own averageValue: chance x average quantity x price.
            if low and unit and unit > 0 then
                total = total + unit * probability / 100 * ((low + high) / 2)
                used = used + 1
            end
        end
    end
    if used == 0 then return nil end
    return math.floor(total + 0.5), used
end

--- The cache key Disenchant Buddy's tables are keyed on, or nil when this item
--- has no disenchant bracket at all (only green/blue/epic weapons and armour).
local function Key(entry)
    local quality = tonumber(entry.quality)
    local classID = tonumber(entry.classID)
    local iLvl = tonumber(entry.iLvl)
    if not (quality and classID and iLvl) or iLvl <= 0 then return nil end
    if quality < 2 or quality > 4 then return nil end
    if classID ~= 2 and classID ~= 4 then return nil end
    return quality .. ":" .. classID .. ":" .. iLvl
end

--- The hidden tooltip, built once. nil (and remembered) when the client will
--- not give us one, so a headless client costs nothing.
local function Tooltip()
    if probe or probeBroken then return probe end
    local ok, frame = pcall(CreateFrame, "GameTooltip", "FacteurDEProbe", nil,
        "GameTooltipTemplate")
    if not ok or type(frame) ~= "table" or type(frame.SetItemByID) ~= "function" then
        probeBroken = true
        return nil
    end
    probe = frame
    pcall(frame.SetOwner, frame, UIParent, "ANCHOR_NONE")
    pcall(frame.Hide, frame)
    return probe
end

--- The tooltip's lines as { left, right } text pairs.
local function ReadLines(frame)
    local name = (type(frame.GetName) == "function" and frame:GetName())
        or "FacteurDEProbe"
    local count = 0
    if type(frame.NumLines) == "function" then
        local ok, lines = pcall(frame.NumLines, frame)
        if ok then count = tonumber(lines) or 0 end
    end
    local out = {}
    for i = 1, count do
        local left = _G[name .. "TextLeft" .. i]
        if type(left) == "table" and type(left.GetText) == "function" then
            local right = _G[name .. "TextRight" .. i]
            local rightText = ""
            if type(right) == "table" and type(right.GetText) == "function" then
                local ok, text = pcall(right.GetText, right)
                if ok and type(text) == "string" then rightText = text end
            end
            local ok, text = pcall(left.GetText, left)
            out[#out + 1] = { left = ok and tostring(text or "") or "", right = rightText }
        end
    end
    return out
end

--- Record one answer and move the queue along.
function Finish(key, value)
    cache[key] = value or false
    inflight = nil
    tries = 0
    if value and not refreshed then
        -- The verdicts that were waiting on this bracket are final now: one
        -- redraw. _G.Main.Refresh only draws a window that is up.
        refreshed = true
        local main = ns.Main
        if type(main) == "table" and type(main.Refresh) == "function" then
            pcall(main.Refresh, main)
        end
    end
    if #queue > 0 then
        Pump()
    end
end

--- Read what the addon added; ask again while it is still fetching.
local function Settle(key)
    local frame = probe
    if not frame then return Finish(key, nil) end
    local ok, value = pcall(function() return DE.Parse(ReadLines(frame)) end)
    if ok and value then return Finish(key, value) end
    tries = tries + 1
    if tries >= MAX_TRIES then return Finish(key, nil) end
    local timer = rawget(_G, "C_Timer")
    if type(timer) == "table" and type(timer.After) == "function" then
        timer.After(CATCH_UP, function() Settle(key) end)
    else
        Finish(key, nil)
    end
end

--- Take the next queued bracket, one per frame so a full bag never hitches.
function Pump()
    if inflight then return end
    local job = table.remove(queue, 1)
    if not job then return end
    queued[job.key] = nil
    local frame = Tooltip()
    if not frame then return end
    inflight = job.key
    tries = 0
    local ok = pcall(frame.SetItemByID, frame, job.itemID)
    if not ok then return Finish(job.key, nil) end
    local timer = rawget(_G, "C_Timer")
    if type(timer) == "table" and type(timer.After) == "function" then
        timer.After(0, function() Settle(job.key) end)
    else
        Settle(job.key)          -- no timers (a headless client): read now
    end
end

--- Copper for the WHOLE stack when Disenchant Buddy has an answer for this
--- item's bracket, else nil. Asking for an unseen bracket queues one probe and
--- answers nil this pass; the redraw after the probe lands judges again.
function DE.Value(entry)
    if type(entry) ~= "table" or not DE.Enabled() or DE.Modifier() then return nil end
    local key = Key(entry)
    if not key then return nil end
    local known = cache[key]
    if known == nil then
        if probeBroken or queued[key] or inflight == key then return nil end
        if #queue >= MAX_PENDING then return nil end
        if not inflight and #queue == 0 then refreshed = false end  -- new batch
        queued[key] = true
        queue[#queue + 1] = { key = key, itemID = entry.itemID }
        Pump()
        return nil
    end
    if known == false then return nil end
    return math.floor(known * (tonumber(entry.count) or 1) + 0.5)
end

--------------------------------------------------------------------------------
-- QM-092: Auctionator's own estimate -- the PRIMARY answer.
--
-- Auctionator ships Source_Classic/Enchant on this client (Auctionator.toc:44,
-- game type `camelot`) and publishes exactly the call wanted here:
--
--   Auctionator.Enchant.GetDisenchantAuctionPrice(itemLink, itemInfo)
--     Source_Classic/Enchant/Main.lua:106
--
-- It sums `chance * count * unitPrice` over the bracket's (chance, count,
-- material) triplets and returns `math.floor(sum / 100)` (`:74`). The chance
-- column is PERCENT -- a classic row reads `18.75, 2, 11083`, not `0.1875` --
-- and Auctionator.Database:GetPrice answers COPPER, so the /100 is exactly the
-- percent scaling coming back out: the answer is COPPER and NOTHING is scaled
-- here. It is per ONE item (Source/Tooltips/Main.lua:70 multiplies by the
-- stack), so a stack is multiplied by its count.
--
-- Degrades to nil -- on to the tooltip probe -- when Auctionator is absent, the
-- flavor's Enchant source is not loaded, the client has not cached the item, no
-- probability bracket matches, or the addon throws.
--------------------------------------------------------------------------------

--- The 18 returns of C_Item.GetItemInfo, positions preserved, or nil when the
--- client has not cached the item (Auctionator reads [3] quality, [12] classID).
local function ItemInfo(itemID)
    local info = { ns.Call({ "C_Item.GetItemInfo" }, itemID) }
    if type(info[12]) ~= "number" or type(info[3]) ~= "number" then return nil end
    return info
end

--- Copper for the WHOLE stack from Auctionator, or nil. Read-only: it calls
--- Auctionator's published entry point and never touches its tables.
function DE.AuctionatorValue(entry)
    if type(entry) ~= "table" then return nil end
    local atr = rawget(_G, "Auctionator")
    if type(atr) ~= "table" then return nil end
    local enchant = rawget(atr, "Enchant")
    if type(enchant) ~= "table" then return nil end
    local ask = rawget(enchant, "GetDisenchantAuctionPrice")
    if type(ask) ~= "function" then return nil end
    local id = tonumber(entry.itemID)
    if not id then return nil end
    local info = ItemInfo(id)
    if not info then return nil end
    local link = type(info[2]) == "string" and info[2] or entry.link
    if type(link) ~= "string" then return nil end
    local ok, one = pcall(ask, link, info)
    if not ok then return nil end
    one = tonumber(one)
    if not one or one <= 0 then return nil end
    return math.floor(one * (tonumber(entry.count) or 1) + 0.5)
end

--- One line for /fac debug: "off", "off, modifier set ...", "on, n bracket(s)".
function DE.Status()
    if not DE.Enabled() then return "off" end
    local modifier = DE.Modifier()
    if modifier then return "off, Disenchant Buddy needs " .. tostring(modifier) end
    if probeBroken then return "off, no tooltip" end
    local known = 0
    for _ in pairs(cache) do known = known + 1 end
    if known == 0 then return "on, no answer yet" end
    return ("on, %d bracket(s)"):format(known)
end

--- Forget every answer: the addon just loaded, the player entered the world
--- (its tooltip hook is registered at PLAYER_ENTERING_WORLD), or a test set up
--- its own world.
function DE.Reset()
    cache, queue, queued = {}, {}, {}
    inflight, tries, probeBroken, refreshed = nil, 0, false, false
end

--- Prime one bracket from the outside. This is how the harness feeds the Judge
--- (and how an in-game paste is reproduced); the parser itself is DE.Parse.
function DE.Ingest(quality, classID, iLvl, copper)
    local key = ("%d:%d:%d"):format(tonumber(quality) or 0, tonumber(classID) or 0,
        tonumber(iLvl) or 0)
    cache[key] = tonumber(copper) or false
    return cache[key]
end

ns.DE = DE

-- The addon loads after Facteur (alphabetical), and registers its
-- tooltip hook at PLAYER_ENTERING_WORLD: drop any answer taken before that.
local watcher = CreateFrame("Frame")
watcher:RegisterEvent("ADDON_LOADED")
watcher:RegisterEvent("PLAYER_ENTERING_WORLD")
watcher:SetScript("OnEvent", function(_, event, addon)
    if event == "ADDON_LOADED" and addon ~= "DisenchantBuddy" then return end
    DE.Reset()
end)
