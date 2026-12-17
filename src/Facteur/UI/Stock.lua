-- UI/Stock.lua
-- QM-177: the STOCK page -- "how many of each floored item does THIS toon
-- keep, and is now a good moment to buy the rest?"
--
-- A PAGE of the one /fac window (UI/Tabs.lua builds it, like SETTINGS and
-- ORDERS), never a window of its own. It answers two questions with data that
-- already exists:
--
--   1. per toon, one row per FLOORED item: what he holds NOW, his floor, the
--      shortfall, and Midas's timing chip ("stock up" / "wait" / "normal" /
--      "no data");
--   2. on the BANK ALT, the account's BUY need at the bottom: the units short
--      and what they cost at today's prices -- read from Logic/Buy.lua's own
--      list (B.List), the same query the shortfall BUY draws. No second
--      arithmetic.
--
-- STOCKS is PER-CHARACTER stock: one row per item the selected toon keeps a
-- floor of HIS OWN, `ns.db.stock[toonKey][itemKey].hold` (Logic/Orders.lua,
-- O.Key/ToonStore/O.SetHold). The account-wide "Everyone needs" floor
-- (`ns.db.minPerToon`, Judge:Minimum/SetMinimum) is NOT this page's model: it
-- never creates a row here and it never brings a removed row back, so a floor
-- set for "everyone" cannot put a column of phantom rows on a character who
-- keeps no stock of his own. That setting keeps its own home in SETTINGS and
-- its own consumers (Judge, Buy); this page neither reads nor writes it.
--
-- Two O.* readers are deliberately NOT used here: `O.Hold`'s everyone-floor
-- fallback, and its "*" row -- "*" is a MIGRATION SEED (O.Migrate copies
-- minPerToon into it once, and it goes stale the moment SETTINGS edits the
-- live number). The page reads the toon's OWN book and nothing else.
--
-- The timing chip is MIDAS's opinion, from ONE `MidasAPI.GetMarketInfo` call
-- (Midas/API.lua's public API v1 answers { fair, current, ... } together). It is
-- nil-first: no global, IsReady() false, a throw, a string or a 0 all mean "no
-- data" -- and there is NO Auctionator fallback, because another source's price
-- wearing Midas's badge would be a different claim.
--
-- Facteur computes; the player clicks. This file has no transaction call of any
-- kind: no BuyItem, no PostItem, no mail.
--
-- Physical-pixel text (Skin.TextPx), the live skin's palette and the QM-078
-- padding rule (the inset is a POSITION on both edges, not only a width) are the
-- same primitives UI/Orders.lua and UI/Vendor.lua use.
--
-- QM-188: a row answers a MOUSE-OVER with the rest of its story -- the full
-- timing sentence (the chip's label, the two Midas numbers it read and the
-- 0.8/1.2 rule behind them) and one line per character: what he holds of that
-- item, his OWN floor, and (from Judge's own pass, never re-derived here) what
-- he still needs of the everyone-floor. Hover, not a second line inside the
-- row: the pool is 8 rows on a 490-tall page and a third row line does not fit
-- without dropping a row or growing the page, both of which are pinned. The
-- composer is pure (UI.RowTipLines) and the row's OnClick editor path is
-- untouched -- a Button carries both scripts.

local _, ns = ...

local UI = {}
ns.StockUI = UI

-- QM-177: the chip's thresholds. NAMED CONSTANTS, not settings (the card's
-- rule): a price below 0.8 x fair is "stock up", a price above 1.2 x fair is
-- "wait", anything between is "normal". Grow a setting when the player asks for
-- one; until then one number, one place.
UI.DISCOUNT = 0.8
UI.PREMIUM = 1.2

-- Rows on screen at once; the wheel moves the window over a longer list.
local POOL = 8
local ADD_ROWS = 4            -- result rows in the + ITEM popup
local PAD = 12
local ROW_H = 38
local ROW_GAP = 2
local HEAD_TOP = 8
local LINE1 = -4
local LINE2 = -20

-- QM-149's rule, one page over: ONE anchor column table, read by the header AND
-- the rows, so a label cannot drift off the values under it. `x` is derived
-- from the running cursor except the last column, which hangs off the table's
-- RIGHT edge.
--
-- QM-197: TABLE_W is no longer a load-time 594 -- the window resizes, so the
-- table width comes from the PAGE's live width through PlaceColumns(), and the
-- column x values are recomputed from it on every layout (build, resize, scale
-- change). A header that kept the old x while its rows moved is exactly the
-- zig-zag QM-149 forbids.
local TABLE_W = 618 - PAD * 2
local COLUMNS = {
    { key = "name",  head = "ITEM",   w = 250 },
    { key = "have",  head = "HAVE",   w = 70 },
    { key = "floor", head = "RESTOCK", w = 70 },
    { key = "short", head = "SHORT",  w = 56 },
    { key = "chip",  head = "TIMING", w = 124, right = true },
}
local function PlaceColumns(width)
    TABLE_W = math.max(240, tonumber(width) or TABLE_W)
    local cursor = 0
    for _, c in ipairs(COLUMNS) do
        if c.right then
            c.x = TABLE_W - c.w
        else
            c.x = cursor
            cursor = cursor + c.w + 6
        end
    end
    return TABLE_W
end
PlaceColumns(TABLE_W)

local WHITE8X8 = "Interface\\Buttons\\WHITE8X8"
local DOT = "\194\183"             -- U+00B7 middle dot, written as an escape

-- The skin's tokens with literals only as a fallback, so the page still builds
-- (and still reads) without UI/Skin.lua -- the tabs suite builds every page with
-- ns.Skin = nil.
local C = {
    panel     = { 0.051, 0.059, 0.075, 1.00 },
    panelAlt  = { 0.078, 0.090, 0.114, 1.00 },
    bg        = { 0.039, 0.043, 0.055, 1.00 },
    text      = { 0.957, 0.961, 0.969, 1.00 },
    textDim   = { 0.569, 0.584, 0.620, 1.00 },
    textMuted = { 0.400, 0.420, 0.470, 1.00 },
    accent    = { 0.345, 0.651, 1.000, 0.90 },
    warn      = { 0.940, 0.720, 0.250, 1.00 },
    divider   = { 1.000, 1.000, 1.000, 0.08 },
    hover     = { 1.000, 1.000, 1.000, 0.07 },
}
if type(ns.Skin) == "table" and type(ns.Skin.T) == "table" then
    for k, v in pairs(ns.Skin.T) do C[k] = v end
end
local function Ink(name) return ns.Ink(name) end

-- Everything kept between calls lives in one table: chunk locals are upvalues for
-- every function here and Lua 5.1 allows 60 per function.
local S = {
    frame = nil, rows = {}, pool = {}, toons = {}, selected = nil, index = 1,
    offset = 0, draws = 0, edits = 0, adds = 0, built = 0, rowsTop = 82,
    edit = nil, add = nil, buttons = {}, heads = {}, errors = {},
}

-- ------------------------------------------------------------------ helpers

--- Physical-pixel text: the size is stated in DEVICE pixels and divided by the
--- live uiScale, so 0.5 / 0.64 / 0.75 / 1.0 rasterise the same string.
local function Px(fs, which)
    local skin = ns.Skin
    if fs and type(skin) == "table" and type(skin.TextPx) == "function" then
        local px = type(skin.PX) == "table" and skin.PX[which]
        if px then skin.TextPx(fs, px) end
    end
    return fs
end

--- A fontstring WITH a template (a fontless string raises on SetText inside a
--- build on this client -- the half-built-window failure), sized in device px.
local function FS(parent, template, which, text)
    local fs = ns.FontString(parent, nil, "OVERLAY", template or "GameFontNormalSmall")
    if fs and text then fs:SetText(text) end
    if fs then Px(fs, which or "meta") end
    return fs
end

--- A flat WHITE8X8 rectangle. The 4th CreateTexture argument is a draw sublevel,
--- hard-capped to [-8, 7] on Forever: clamp it (an over-cap call aborts the
--- whole Build with no BugSack line).
local function Solid(parent, layer, sub, col, alpha)
    local t = parent:CreateTexture(nil, layer or "BACKGROUND", nil,
        math.max(-8, math.min(7, sub or 0)))
    t:SetTexture(WHITE8X8)
    ns.PaintTex(t, col, alpha)
    return t
end

--- A number the client or a neighbour gave us, or nil. A secret number throws on
--- arithmetic, so it is refused here (Logic/Buy.lua's Num, same direction).
local function Num(v)
    if type(v) ~= "number" then return nil end
    local fn = rawget(_G, "issecretvalue")
    if type(fn) == "function" then
        local ok, secret = pcall(fn, v)
        if ok and secret then return nil end
    end
    return v
end

--- copper -> "2s 45c" through the addon's ONE money voice.
local function Money(copper)
    local prices = ns.Prices
    if type(prices) == "table" and type(prices.Money) == "function" then
        return prices.Money(copper)
    end
    return tostring(math.floor(tonumber(copper) or 0)) .. "c"
end

local function ItemName(id)
    local name = ns.Call({ "C_Item.GetItemInfo", "GetItemInfo" }, id)
    if type(name) == "string" and name ~= "" then return name end
    name = ns.Call({ "C_Item.GetItemNameByID" }, id)
    if type(name) == "string" and name ~= "" then return name end
    return "item " .. tostring(math.floor(tonumber(id) or 0))
end

local function Orders()
    local o = ns.Orders
    if type(o) == "table" and type(o.Hold) == "function" then return o end
    return nil
end

--- What `toon` holds of itemID right now (bags + bank + mail), nil when
--- Syndicator cannot answer. Dot-declared on purpose: Synd.Held takes no self.
local function Held(toon, itemID)
    local synd = ns.Synd
    if type(synd) ~= "table" or type(synd.Held) ~= "function" then return nil end
    local ok, n = pcall(synd.Held, toon, itemID)
    if ok then return Num(n) end
    return nil
end

-- ------------------------------------------------------- QM-203: the split
--
-- The hover line used to print ONE number, `hold 33`: Synd.Held's bags + bank +
-- mail sum. The player read it as "in my bags", and asked why the surplus of 32
-- bag units was not being mailed off -- the mail rule moves BAG units only
-- (Judge:ApplyKeepCounts reads the local bag scan), so a correct behaviour wore
-- the face of a bug. One number hid three facts; the line now prints the three.
--
-- ONE call answers for EVERY character at once, so this cache is keyed by ITEM
-- and cleared at the start of each hover pass: a tooltip costs one call, never
-- one per toon and never one per field, and nothing here runs from OnUpdate.
local ANSWERS = {}

local function Answer(itemID)
    local id = tonumber(itemID)
    if not id then return nil end
    local cached = ANSWERS[id]
    if cached ~= nil then return cached or nil end
    -- ns.Silent + ns.PCall: the same guard Logic/Syndicator.lua asks with, so a
    -- broken or absent neighbour is a missing hint -- no error frame, no counter
    -- moved in /fac debug.
    local ok, called, info = ns.Silent(ns.PCall,
        "Syndicator.API.GetInventoryInfoByItemID", id, false, false)
    if not ok or not called or type(info) ~= "table" then
        ANSWERS[id] = false          -- answered "cannot say": do not re-ask
        return nil
    end
    ANSWERS[id] = info
    return info
end

local SPLIT_FIELDS = { "bags", "bank", "mail" }

--- QM-203: bags / bank / mail of ONE character inside ONE answer, per field.
---   * the answer is not an answer (no `characters` table) -> nil, and the line
---     falls back to its old `hold <n|?>` shape;
---   * no record for this name -> 0 / 0 / 0: QM-195, a real zero is a number;
---   * a record whose field carries no number (or a secret) -> nil for THAT
---     field only, printed `?`. A later record cannot un-know it.
local function Split(info, toon)
    if type(info) ~= "table" or type(info.characters) ~= "table" then return nil end
    if type(toon) ~= "string" or toon == "" then return nil end
    local parts, lost = { bags = 0, bank = 0, mail = 0 }, {}
    for _, held in ipairs(info.characters) do
        if type(held) == "table" and ns.SameToon(held.character, toon) then
            for _, field in ipairs(SPLIT_FIELDS) do
                local n = Num(held[field])
                if lost[field] then
                    -- already "did not answer": nothing later can fill it in
                elseif n then
                    parts[field] = parts[field] + n
                else
                    lost[field] = true
                    parts[field] = nil
                end
            end
        end
    end
    return parts
end

--- A number the split read, or `?` when the API did not answer for that field.
local function Show(part) return part ~= nil and tostring(part) or "?" end

--- The bank alt's line keeps today's single `hold N`: bags + bank + mail, the
--- arithmetic Logic/Syndicator's HeldFrom answers with. `?` only when a field
--- went unanswered -- a sum missing a term is not a measurement.
local function Sum(parts)
    if type(parts) ~= "table" then return nil end
    local total = 0
    for _, field in ipairs(SPLIT_FIELDS) do
        local n = parts[field]
        if n == nil then return nil end
        total = total + n
    end
    return total
end

-- ------------------------------------------------------------- the timing chip

--- The MidasAPI global, only when it says it is ready (false before
--- PLAYER_LOGIN, and asking then answers nil for every item).
local function Midas()
    local api = rawget(_G, "MidasAPI")
    if type(api) ~= "table" then return nil end
    local ready = rawget(api, "IsReady")
    if type(ready) == "function" then
        local ok, on = pcall(ready)
        if not ok or on ~= true then return nil end
    end
    return api
end

--- Midas's two numbers for ONE item in ONE call, or nil.
--- { fair = copper|nil, current = copper|nil } -- at least one is a number.
--- Midas/API.lua's GetMarketInfo answers both together; a link first (suffix
--- gear resolves to its base item) then the bare id, the same order Data/Prices
--- asks the getters in. nil is the normal "nothing": no fallback source here.
function UI.Market(itemID, link)
    local api = Midas()
    local get = type(api) == "table" and rawget(api, "GetMarketInfo") or nil
    local id = tonumber(itemID)
    if type(get) ~= "function" or not id then return nil end
    local args = { id }
    if type(link) == "string" and link ~= "" then args = { link, id } end
    for _, arg in ipairs(args) do
        local ok, info = pcall(get, arg)
        if ok and type(info) == "table" then
            local fair, current = Num(info.fair), Num(info.current)
            if (fair and fair > 0) or (current and current > 0) then
                return {
                    fair = (fair and fair > 0) and math.floor(fair + 0.5) or nil,
                    current = (current and current > 0) and math.floor(current + 0.5) or nil,
                }
            end
        end
    end
    return nil
end

--- The DECISION, pure: numbers in, a chip out. THIS is the whole rule.
---   current <  fair x UI.DISCOUNT  -> "stock up"  (a real discount)
---   current >  fair x UI.PREMIUM   -> "wait"      (paying over the odds)
---   in between                     -> "normal"
---   either number missing          -> "no data"   (never a guess)
function UI.Timing(fair, current)
    local f, c = Num(fair), Num(current)
    if not f or not c or f <= 0 or c <= 0 then
        return { key = "nodata", label = "no data" }
    end
    if c < f * UI.DISCOUNT then return { key = "up", label = "stock up" } end
    if c > f * UI.PREMIUM then return { key = "wait", label = "wait" } end
    return { key = "normal", label = "normal" }
end

--- The numbers the chip read: "now 2s 45c . fair 3s 10c" (one half when only
--- one number came back, "" when neither did). The card's wording, once.
function UI.ChipDetail(fair, current)
    local parts = {}
    if Num(current) then parts[#parts + 1] = "now " .. Money(current) end
    if Num(fair) then parts[#parts + 1] = "fair " .. Money(fair) end
    return table.concat(parts, " " .. DOT .. " ")
end

--- The chip as ONE sentence -- the verdict, then the numbers it read, so a
--- "normal" is never a number-less shrug ("normal . now 2s 45c . fair 3s 10c").
function UI.ChipText(fair, current)
    local t = UI.Timing(fair, current)
    local detail = UI.ChipDetail(fair, current)
    if detail == "" then return t.label, t.key end
    return t.label .. " " .. DOT .. " " .. detail, t.key
end

--- QM-188: the FULL timing sentence -- the chip's label, the two Midas numbers
--- it read AND the rule behind them. The thresholds are printed from
--- UI.DISCOUNT / UI.PREMIUM, so moving a constant moves this sentence; nothing
--- here hardcodes 0.8 or 1.2 as text. `no data` says WHY: no Midas price at all,
--- or which half of the pair is missing. There is still no other source.
function UI.TimingSentence(fair, current)
    local t = UI.Timing(fair, current)
    local detail = UI.ChipDetail(fair, current)
    if t.key == "nodata" then
        local f, c = Num(fair), Num(current)
        local hasF, hasC = f ~= nil and f > 0, c ~= nil and c > 0
        if not hasF and not hasC then return "no data " .. DOT .. " no Midas price" end
        if not hasF then return "no data " .. DOT .. " " .. detail .. " " .. DOT .. " fair missing" end
        return "no data " .. DOT .. " " .. detail .. " " .. DOT .. " now missing"
    end
    local rule
    if t.key == "up" then
        rule = ("now < %g x fair"):format(UI.DISCOUNT)
    elseif t.key == "wait" then
        rule = ("now > %g x fair"):format(UI.PREMIUM)
    else
        rule = ("%g <= now / fair <= %g"):format(UI.DISCOUNT, UI.PREMIUM)
    end
    return t.label .. " " .. DOT .. " " .. detail .. " " .. DOT .. " rule: " .. rule
end

-- -------------------------------------------------------------------- the model

--- Every character the selector may show: QM-121's roster (O.Toons -- the
--- playing toon, the bank alt and Syndicator's known names) MINUS the bank alt
--- (QM-096's rule: the bank alt is the sink, never a stocked toon).
function UI.Toons()
    local out, seen = {}, {}
    local bank = type(ns.Alts) == "table" and type(ns.Alts.Bank) == "function"
        and ns.Alts:Bank() or nil
    local o = Orders()
    if o and type(o.Toons) == "function" then
        local ok, got = pcall(o.Toons)
        if ok and type(got) == "table" then
            for _, t in ipairs(got) do
                local name = type(t) == "table" and t.name or nil
                if type(name) == "string" and name ~= ""
                    and not (type(t) == "table" and t.bank)
                    and not (bank and ns.SameToon(name, bank))
                    and not seen[name:lower()] then
                    seen[name:lower()] = true
                    out[#out + 1] = t
                end
            end
        end
    end
    if #out == 0 then
        -- no Orders module (an older install) or an empty roster: the playing
        -- toon, unless HE is the bank alt. Never an invented name.
        local me = type(ns.PlayerName) == "function" and ns.PlayerName() or nil
        if type(me) == "string" and me ~= "" and not (bank and ns.SameToon(me, bank)) then
            out[1] = { name = me, me = true }
        end
    end
    return out
end

--- The floor `toon` keeps of itemID: his OWN per-character rule, and nothing
--- else. nil = the item is not his to stock -- an everyone-floor is not a
--- STOCKS row (that is the whole per-character rule of this page).
--- Returns floor, isOverride -- isOverride is true whenever a number came back,
--- because every row on this page is his own rule.
function UI.Floor(toon, itemID)
    local o = Orders()
    if o then
        local ok, row = pcall(o.Row, toon, itemID)
        local n = ok and type(row) == "table" and Num(row.hold) or nil
        if n and n > 0 then return math.floor(n), true end
    end
    return nil, false
end

--- Every item id `toon` keeps a floor of HIS OWN: `stock[toonKey][itemKey].hold`
--- with a positive hold. The everyone-floor (`ns.db.minPerToon`) is NOT unioned
--- in -- a floor set for "everyone" never creates a row here, and removing a
--- toon's own row can never bring it back.
function UI.FlooredIDs(toon)
    local ids = {}
    local db = type(ns.db) == "table" and ns.db or {}
    local o = Orders()
    local key = o and type(o.Key) == "function" and o.Key(toon) or nil
    local stock = type(db.stock) == "table" and db.stock or nil
    local book = key and stock and stock[key] or nil
    if type(book) == "table" then
        for ik, row in pairs(book) do
            local id = tonumber(ik)
            if id and type(row) == "table" and Num(row.hold) and row.hold > 0 then
                ids[#ids + 1] = id
            end
        end
    end
    table.sort(ids)
    return ids
end

--- One row per floored item for `toon`, fully computed:
--- { id, name, floor, override, held, short, fair, current, chip, chipText }.
--- `held` nil = Syndicator cannot say (short is then nil, never 0: "don't
--- know" is not "ok"). This is the only place the shortfall is computed.
function UI.Rows(toon)
    local out = {}
    if type(toon) ~= "string" or toon == "" then return out end
    for _, id in ipairs(UI.FlooredIDs(toon)) do
        local floor, override = UI.Floor(toon, id)
        local held = Held(toon, id)
        local short = (held ~= nil and floor ~= nil) and math.max(0, floor - held) or nil
        local mk = UI.Market(id) or {}
        local chipText, chipKey = UI.ChipText(mk.fair, mk.current)
        out[#out + 1] = {
            id = id, name = ItemName(id), floor = floor, override = override,
            held = held, short = short, fair = mk.fair, current = mk.current,
            chip = chipKey, chipText = chipText,
        }
    end
    return out
end

--- QM-188: what each SHORT toon still needs of itemID, from JUDGE's own pass
--- (`StockPass().byID[id].roster` -- the same roster the LOW STOCK notice and the
--- settings column read), keyed by lowercased name. The page never re-derives
--- that arithmetic; when the item has no everyone-floor the pass has no entry and
--- this answers {} (no "needs" on any line). A pass that cannot be read is the
--- same empty answer: a hint may not invent a shortfall.
function UI.RosterNeeds(itemID)
    local out = {}
    local id = tonumber(itemID)
    local judge = ns.Judge
    local get = type(judge) == "table" and rawget(judge, "Stock") or nil
    if not id or type(get) ~= "function" then return out end
    local ok, item = pcall(get, id)
    local roster = ok and type(item) == "table" and item.roster or nil
    for _, who in ipairs(type(roster) == "table" and roster or {}) do
        local name = type(who) == "table" and who.name or nil
        local need = type(who) == "table" and Num(who.need) or nil
        if type(name) == "string" and name ~= "" and need and need > 0 then
            out[name:lower()] = need
        end
    end
    return out
end

--- QM-188: one line per character for THIS item -- what he holds (`Held`), his
--- OWN STOCKS floor (`UI.Floor`) and, when Judge's pass names him short of the
--- everyone-floor, what he still needs. `?` means "Syndicator cannot say", never
--- 0. The playing toon's line rides on the ROW's own numbers (the same readers,
--- so the line can never disagree with the columns above it) and is marked
--- `selected`; the bank alt is appended and labelled `(bank)` -- it is the sink,
--- never a stocked toon, but its stock is part of "what the account holds".
---
--- QM-203: the middle of the line is the SPLIT, not the sum -- `bags 32 . bank 1
--- . mail 0` -- because the surplus mail moves BAG units while `hold` counted
--- all three. The floor tail, `needs` and `selected` are unchanged, and the
--- bank alt keeps its single `hold N` (it is the sink; the number the player
--- asks about there is the account's, not a bag count). A line whose answer the
--- API could not give at all falls back to today's `hold <n|?>` byte for byte.
function UI.WhoLines(rec)
    local out = {}
    local id = tonumber(type(rec) == "table" and rec.id)
    if not id then return out end
    -- QM-203: a hover pass starts here, so here is where the answer cache ends.
    -- One GetInventoryInfoByItemID per item, asked once, reused by every line.
    for item in pairs(ANSWERS) do ANSWERS[item] = nil end
    local answer = Answer(id)
    local needs = UI.RosterNeeds(id)
    local sel = S.selected
    local bank = type(ns.Alts) == "table" and type(ns.Alts.Bank) == "function"
        and ns.Alts:Bank() or nil
    local function line(name, parts, held, floor, isBank)
        local text = tostring(name)
        if isBank then text = text .. " (bank)" end
        -- QM-256: this line's own toon decides the quantity's wording, not the
        -- loop's -- a holder "keeps 20 here", the toon you are stocking
        -- "restocks to 20".
        local selectedHere = not isBank and sel and ns.SameToon(name, sel)
        if parts then
            text = text .. " bags " .. Show(parts.bags)
                .. " " .. DOT .. " bank " .. Show(parts.bank)
                .. " " .. DOT .. " mail " .. Show(parts.mail)
        else
            -- no answer at all: today's line, byte for byte
            text = text .. " hold " .. (held ~= nil and tostring(held) or "?")
        end
        -- QM-256: the quantity, in the player's words. On the toon you are
        -- STOCKING it is what he restocks to; on any other holder it is what
        -- that holder keeps here. `floor` stays a /fac debug word only.
        if floor then
            text = text .. " " .. DOT .. " " .. (selectedHere and ("Restock to " .. tostring(floor))
                or ("Keep " .. tostring(floor) .. " here"))
        end
        local need = needs[name:lower()]
        if need then text = text .. " " .. DOT .. " needs " .. tostring(need) end
        if selectedHere then
            text = text .. " " .. DOT .. " selected"
        end
        out[#out + 1] = text
    end
    local listed = {}
    -- S.toons is what Draw last resolved; a call before the first draw falls
    -- back to the same reader (never a second roster rule).
    local toons = #S.toons > 0 and S.toons or UI.Toons()
    for _, t in ipairs(toons) do
        local name = type(t) == "table" and t.name or t
        if type(name) == "string" and name ~= "" then
            listed[#listed + 1] = name
            local isSel = sel and ns.SameToon(name, sel)
            local parts = Split(answer, name)
            -- `Held` is only read when there is no answer to split: same call
            -- count as before in the blind world, zero extra in the normal one.
            local held = not parts and (isSel and rec.held or Held(name, id)) or nil
            local floor = isSel and rec.floor or UI.Floor(name, id)
            line(name, parts, held, floor, false)
        end
    end
    if type(bank) == "string" and bank ~= "" then
        local seen = false
        for _, name in ipairs(listed) do
            if ns.SameToon(name, bank) then seen = true end
        end
        if not seen then
            local parts = Split(answer, bank)
            local held
            if parts then held = Sum(parts) else held = Held(bank, id) end
            line(bank, nil, held, UI.Floor(bank, id), true)
        end
    end
    return out
end

--- QM-188: everything a hover shows, in order -- the item, the full timing
--- sentence, a header for the columns below it, then one line per character.
--- PURE: no frame, no GameTooltip, so the suite can assert the exact lines.
function UI.RowTipLines(rec)
    local out = {}
    if type(rec) ~= "table" then return out end
    local id = tonumber(rec.id)
    if not id then return out end
    out[#out + 1] = tostring(rec.name or ItemName(id))
    out[#out + 1] = UI.TimingSentence(rec.fair, rec.current)
    out[#out + 1] = "characters " .. DOT .. " hold " .. DOT .. " keep or restock"
    for _, line in ipairs(UI.WhoLines(rec)) do out[#out + 1] = line end
    return out
end

--- The header's numbers off the rows the page is drawing: floors, how many are
--- short, the units they are short by, and one tally per chip state.
function UI.Totals(rows)
    local t = { floored = 0, short = 0, units = 0, up = 0, wait = 0, normal = 0, nodata = 0 }
    for _, r in ipairs(type(rows) == "table" and rows or {}) do
        t.floored = t.floored + 1
        if (r.short or 0) > 0 then
            t.short = t.short + 1
            t.units = t.units + r.short
        end
        local k = r.chip
        if k == "up" then t.up = t.up + 1
        elseif k == "wait" then t.wait = t.wait + 1
        elseif k == "normal" then t.normal = t.normal + 1
        else t.nodata = t.nodata + 1 end
    end
    return t
end

--- The bank alt's answer to "what should I BUY for this toon": the units the
--- account's floors are short of and what they cost at today's prices, read from
--- Logic/Buy.lua's OWN list (B.List -- the query the shortfall BUY draws).
--- nil (plus the reason) when this toon is not the bank alt or Buy is absent.
--- `cost` only counts rows with a price; `unpriced` is how many the market could
--- not price, so the estimate can never look complete when it is not.
function UI.BuyLine()
    local alts = ns.Alts
    if type(alts) ~= "table" or type(alts.IsMe) ~= "function" then return nil, "no alt roles" end
    local okMe, me = pcall(alts.IsMe, alts, "bank")
    if not okMe or not me then return nil, "not the bank alt" end
    local B = ns.Buy
    if type(B) ~= "table" or type(B.List) ~= "function" then return nil, "no buy module" end
    local ok, rows = pcall(B.List)
    if not ok or type(rows) ~= "table" then return nil, "buy list unreadable" end
    local units, cost, unpriced = 0, 0, 0
    for _, r in ipairs(rows) do
        local want = Num(r.want) or 0
        if want > 0 then
            units = units + want
            local unit = type(r.line) == "table" and Num(r.line.unit) or nil
            if unit and unit > 0 then
                cost = cost + want * unit
            else
                unpriced = unpriced + 1
            end
        end
    end
    local text
    if units == 0 then
        text = "BUY " .. DOT .. " nothing short of the floors"
    else
        text = ("BUY %s %d unit%s short %s est. %s"):format(DOT, units,
            units == 1 and "" or "s", DOT, Money(cost))
        if unpriced > 0 then
            text = text .. (" %s %d unpriced"):format(DOT, unpriced)
        end
    end
    return { units = units, cost = cost, unpriced = unpriced, rows = #rows, text = text }
end

-- --------------------------------------------------------------------- the edits

--- Write `toon`'s per-character floor for one item (the existing rule store),
--- then redraw: the row's shortfall is re-queried from the model, in place.
--- n <= 0 clears HIS rule -> the row leaves STOCKS (this page has no
--- everyone-floor to fall back to; the account setting is not touched).
function UI.SetFloor(toon, itemID, n)
    local o = Orders()
    if type(o) ~= "table" or type(o.SetHold) ~= "function" then return false, "no floor store" end
    local ok, res, why = pcall(o.SetHold, toon, itemID, n)
    if not ok then return false, tostring(res) end
    if res ~= true then return false, tostring(why or "refused") end
    S.edits = S.edits + 1
    UI.Draw()
    return true
end

--- Clear the toon's OWN floor: the row leaves his list. Silent and idempotent
--- -- the player-facing sentence is UI.RemoveFloor's.
function UI.ClearFloor(toon, itemID) return UI.SetFloor(toon, itemID, 0) end

--- The player's removal: clear the selected toon's own floor and say so.
--- ONE sentence for both paths (the editor's REMOVE chip and a blank SET), so
--- the page can never report two different outcomes for one write. The write
--- goes through O.SetHold, which clears only the `hold` field and keeps a row
--- that still carries an order or a recipe link; the everyone-floor and every
--- other toon's rule are never touched.
function UI.RemoveFloor(toon, itemID)
    local ok, err = UI.ClearFloor(toon, itemID)
    if not ok then
        ns.Print("stock: " .. tostring(err))
        return false, err
    end
    ns.Print(("stock: removed %s from %s's list %s Everyone needs stays in SETTINGS")
        :format(ItemName(itemID), tostring(toon), DOT))
    return true
end

--- The "keep N" quick-set: N = what the toon holds RIGHT NOW, so one press says
--- "keep exactly what he has". Refuses when the stock cannot be read (a guessed
--- floor is worse than none).
function UI.KeepHave(toon, itemID)
    local held = Held(toon, itemID)
    if not held then return false, "cannot read his stock" end
    if held <= 0 then return false, "he holds none of it" end
    return UI.SetFloor(toon, itemID, held)
end

--- Add a floor row for a fresh item (the + ITEM popup's write). Same store,
--- same rule: the per-character floor, never a new model.
function UI.AddFloor(toon, itemID, n)
    local id = tonumber(itemID)
    if not id then return false, "no item" end
    local count = math.floor(tonumber(n) or 0)
    if count <= 0 then return false, "no quantity" end
    local ok, why = UI.SetFloor(toon, id, count)
    if ok then S.adds = S.adds + 1 end
    return ok, why
end

--- Pick the toon on screen. Refuses a name that is not in the selector's list
--- (the bank alt in particular: it is a sink, not a stocked toon).
function UI.Select(name)
    for i, t in ipairs(S.toons) do
        if ns.SameToon(t.name, name) then
            S.selected, S.index, S.offset = t.name, i, 0
            UI.Draw()
            return true
        end
    end
    return false
end

function UI.Selected() return S.selected end

--- Move the selection by `step` (+1 / -1), wrapping. One toon at a time.
function UI.Step(step)
    local n = #S.toons
    if n == 0 then return false end
    local i = (S.index - 1 + (tonumber(step) or 0)) % n + 1
    S.selected, S.index, S.offset = S.toons[i].name, i, 0
    UI.Draw()
    return true
end

--- Scroll the row window. The wheel is the player's path; the suite calls it.
--- QM-227: the window's row count is DERIVED (RowWindow, defined further down
--- with the draw that reads it), so the wheel stops where the last row that
--- fits above the footer sits. Declared here because this reader comes first.
local RowWindow

function UI.Scroll(delta)
    local fit = RowWindow().fit
    local maxOffset = math.max(0, #S.rows - fit)
    local n = S.offset + (tonumber(delta) or 0)
    if n < 0 then n = 0 end
    if n > maxOffset then n = maxOffset end
    if n == S.offset then return false end
    S.offset = n
    UI.Draw()
    return true
end

-- ------------------------------------------- QM-214: the + ITEM popup's grid
-- The popup is ONE grid now. It used to be a fixed 340x200 box with five
-- hand-computed columns (a title, a field, a row pitch, a footer line and two
-- button x's, each its own arithmetic): nothing shared an edge, ADD's and
-- CLOSE's boxes were different sizes, and the frame kept an empty band under
-- the last row -- which is what read as "broken".
--
-- The numbers below are the popup's design grid, in the page's units (the same
-- units every chip and field on this page uses; the TEXT is still sized in
-- physical pixels through Px). POP_PAD is a POSITION on every edge -- the
-- QM-078 rule -- and every other position is POP_PAD plus a column, so a
-- change lands in one place. The HEIGHT is not a constant: it is the sum of
-- what is on screen, because a hidden result block must not leave a hole.
local POP_PAD     = 12
local POP_GAP     = 8
local POP_FIELD_H = 20
local POP_ROW_H   = 20
local POP_BTN_H   = 22
local POP_W       = 340
local POP_RULE_H  = 1
local POP_BTN_W   = 60      -- ADD and CLOSE: ONE width, ONE height, one grid
local POP_QTY_W   = 48
local POP_WHO_W   = 110     -- `for <toon>`, right of the title on its own line
local POP_HAVE_W  = 64      -- the result row's `have N` column
local POP_ID_W    = 64      -- the picked row's `<id>` meta
local POP_CLEAR_W = 18      -- the picked row's × ghost
local POP_ICON    = 16      -- the picked row's icon
local POP_INSET   = 6       -- text inset inside a row / the field
local POP_TOP     = HEAD_TOP + 54   -- the popup's spot under the page header

--- How many result rows are on screen (0..ADD_ROWS): the block's own height.
local function AddRowsShown(pop)
    local n = 0
    for i = 1, ADD_ROWS do
        local row = pop.resultRows and pop.resultRows[i]
        if row and row:IsShown() then n = n + 1 end
    end
    return n
end

--- QM-214: ADD's validity is visible BEFORE the press. Enabled for ANY
--- non-empty query: a pick and a typed id / link are ready at once, and a typed
--- NAME is ready too because the PRESS resolves it (UI.AddSubmit -> I.Resolve
--- scans the index by name). The first cut disabled a typed name and left the
--- press writing anyway -- the button lied about its own press. The refusal
--- belongs to the empty field (and to the index's own answer at the press),
--- never to a keystroke. Disabled, the button answers the control border and its
--- tooltip is the refusal itself -- `pick an item first`.
local function AddSync(pop)
    if type(pop) ~= "table" or type(pop.add) ~= "table" then return false end
    local picked = pop.picked
    local text = ""
    if type(pop.box) == "table" and type(pop.box.GetText) == "function" then
        text = tostring(pop.box:GetText() or "")
    end
    local id = picked or tonumber(text) or tonumber(text:match("item:(%d+)"))
    local ready = picked ~= nil or text ~= ""
    if type(pop.add.SetEnabled) == "function" then pop.add:SetEnabled(ready) end
    rawset(pop.add, "__ready", ready)
    rawset(pop.add, "__readyId", id)
    -- the typed query the tooltip can name when it is not an id (a name)
    rawset(pop.add, "__readyText", (id == nil and text ~= "") and text or nil)
    if type(pop.paintAdd) == "function" then
        pop.paintAdd(rawget(pop.add, "__step") or "fill")
    end
    return ready
end

--- QM-214: the primary action's SHAPE is the Fill mail button's (UI/Main.lua's
--- PaintActionBorder): the STATE is the border's alpha -- idle `fill`, hover
--- `hover`, press `press` -- and a disabled CTA answers the control border, so
--- "nothing picked" is visible without reading anything. `__border` carries the
--- four edges Skin.Border answered; a button without it is simply skipped.
local function PaintAdd(pop, step)
    local add = type(pop) == "table" and pop.add or nil
    if type(add) ~= "table" then return end
    local act = (type(ns.Skin) == "table" and type(ns.Skin.ACTION) == "table") and ns.Skin.ACTION
    local live = (type(add.IsEnabled) ~= "function") or add:IsEnabled() == true
    local alpha = live and ((act and act[step]) or 0.75) or nil
    local edges = rawget(add, "__border")
    if type(edges) == "table" then
        for i = 1, #edges do
            if alpha then ns.PaintTex(edges[i], C.accent, alpha)
            else ns.PaintTex(edges[i], C.borderControl) end
        end
    end
    if add.label then
        local ink = live and ((act and act.ghostInk) or 0.70) or ((act and act.offInk) or 0.41)
        ns.PaintText(add.label, C.text, ink)
    end
    rawset(add, "__step", live and (step or "fill") or nil)
end

--- QM-214: the title's own line box (QM-042's rule: measure the string you are
--- about to draw), so the header reserves what the text needs at any uiScale
--- instead of a guessed number.
local function PopTitleH(fs)
    local skin = ns.Skin
    local px = type(skin) == "table" and type(skin.PX) == "table" and skin.PX.title or 10
    if type(skin) == "table" and type(skin.TextBox) == "function" then
        local ok, v = pcall(skin.TextBox, fs, px)
        if ok and tonumber(v) and tonumber(v) > 0 then return tonumber(v) end
    end
    return 14
end

--- QM-214: the popup's spot is the page's top-left at the header's height, but
--- never past the page's bottom edge: when the content is taller than the room
--- left, it slides up until the WHOLE popup is visible.
local function AddPlace(pop)
    if type(pop) ~= "table" then return end
    local h = (type(pop.grid) == "table" and tonumber(pop.grid.height)) or 0
    local pageH = tonumber(pop.pageH) or 0
    local top = POP_TOP
    if pageH > 0 and top + h > pageH - POP_PAD then
        top = pageH - POP_PAD - h
        if top < POP_PAD then top = POP_PAD end
    end
    pop.top = top
    pop:ClearAllPoints()
    pop:SetPoint("TOPLEFT", pop.page, "TOPLEFT", PAD, -top)
end

--- QM-214: ONE layout pass. Header, then the field/pick slot, then the result
--- block, then the footer -- each row height is POP_PAD + the column above it,
--- and the frame's height is computed LAST from where the footer actually
--- landed (so no empty band can exist under it). Called on build, on a search,
--- on a pick and on a cleared pick, on open, and from the page's resize hook.
local function AddLayout(pop)
    if type(pop) ~= "table" or type(pop.title) ~= "table" then return end
    local pad, gap = POP_PAD, POP_GAP
    local cw = POP_W - 2 * pad
    local titleH = PopTitleH(pop.title)
    pop.titleH = titleH
    local y = pad

    -- header: the page's own title font, the rule the page uses under it, and
    -- the toon as a muted line beside it (never a shouting ALL-CAPS title).
    pop.title:ClearAllPoints()
    pop.title:SetPoint("TOPLEFT", pop, "TOPLEFT", pad, -y)
    pop.title:SetWidth(cw - POP_WHO_W - gap)
    pop.who:ClearAllPoints()
    pop.who:SetPoint("RIGHT", pop.title, "RIGHT", POP_WHO_W + gap, 0)
    pop.who:SetWidth(POP_WHO_W)
    y = y + titleH + POP_RULE_H + gap

    -- the search field and the picked row share ONE slot: a pick replaces the
    -- search line (it is the answer to it), it never stacks a second row.
    local slotY = y
    pop.box:ClearAllPoints()
    pop.box:SetPoint("TOPLEFT", pop, "TOPLEFT", pad, -slotY)
    pop.box:SetSize(cw, POP_FIELD_H)
    pop.pickRow:ClearAllPoints()
    pop.pickRow:SetPoint("TOPLEFT", pop, "TOPLEFT", pad, -slotY)
    pop.pickRow:SetSize(cw, POP_FIELD_H)
    local iconY = (POP_FIELD_H - POP_ICON) / 2
    pop.pickIcon:ClearAllPoints()
    pop.pickIcon:SetPoint("TOPLEFT", pop.pickRow, "TOPLEFT", POP_INSET, -iconY)
    pop.pickIcon:SetSize(POP_ICON, POP_ICON)
    local nameW = cw - POP_INSET * 2 - POP_ICON - POP_INSET - gap - POP_ID_W - gap - POP_CLEAR_W
    pop.pickName:ClearAllPoints()
    pop.pickName:SetPoint("LEFT", pop.pickRow, "LEFT", POP_INSET * 2 + POP_ICON, 0)
    pop.pickName:SetWidth(nameW)
    pop.pickId:ClearAllPoints()
    pop.pickId:SetPoint("RIGHT", pop.pickClear, "LEFT", -gap, 0)
    pop.pickId:SetWidth(POP_ID_W)
    pop.pickClear:ClearAllPoints()
    pop.pickClear:SetPoint("RIGHT", pop.pickRow, "RIGHT", -POP_INSET, 0)
    pop.pickClear:SetSize(POP_CLEAR_W, POP_FIELD_H - 2)
    y = y + POP_FIELD_H + gap

    -- the result block: rows at POP_ROW_H, no height at all when nothing
    -- matches (a hidden block is ZERO height, so the popup shrinks with it).
    local shown = AddRowsShown(pop)
    for i = 1, ADD_ROWS do
        local row = pop.resultRows[i]
        row:ClearAllPoints()
        row:SetPoint("TOPLEFT", pop, "TOPLEFT", pad, -(y + (i - 1) * POP_ROW_H))
        row:SetSize(cw, POP_ROW_H)
        if row.fsName then
            row.fsName:ClearAllPoints()
            row.fsName:SetPoint("LEFT", row, "LEFT", POP_INSET, 0)
            row.fsName:SetWidth(cw - POP_INSET * 2 - POP_HAVE_W)
        end
        if row.fsHave then
            row.fsHave:ClearAllPoints()
            row.fsHave:SetPoint("RIGHT", row, "RIGHT", -POP_INSET, 0)
            row.fsHave:SetWidth(POP_HAVE_W)
        end
    end
    y = y + shown * POP_ROW_H + gap

    -- the footer, right-aligned as ONE group: keeps [qty] ADD CLOSE, all
    -- POP_BTN_H tall, POP_GAP apart, the group's right edge at POP_W - POP_PAD.
    local closeX = POP_W - pad - POP_BTN_W
    local addX = closeX - gap - POP_BTN_W
    local qtyX = addX - gap - POP_QTY_W
    pop.qty:ClearAllPoints()
    pop.qty:SetPoint("TOPLEFT", pop, "TOPLEFT", qtyX, -y)
    pop.qty:SetSize(POP_QTY_W, POP_BTN_H)
    pop.add:ClearAllPoints()
    pop.add:SetPoint("TOPLEFT", pop, "TOPLEFT", addX, -y)
    pop.add:SetSize(POP_BTN_W, POP_BTN_H)
    pop.close:ClearAllPoints()
    pop.close:SetPoint("TOPLEFT", pop, "TOPLEFT", closeX, -y)
    pop.close:SetSize(POP_BTN_W, POP_BTN_H)
    pop.qlabel:ClearAllPoints()
    pop.qlabel:SetPoint("RIGHT", pop.qty, "LEFT", -gap, 0)
    pop.qlabel:SetWidth(qtyX - gap - pad)

    local footerBottom = y + POP_BTN_H
    local height = footerBottom + pad
    pop:SetSize(POP_W, height)
    pop:SetHeight(height)
    pop.grid = {
        pad = pad, gap = gap, field = POP_FIELD_H, row = POP_ROW_H, btn = POP_BTN_H,
        w = POP_W, rule = POP_RULE_H, title = titleH, rows = shown,
        height = height, footerBottom = footerBottom,
        qtyX = qtyX, addX = addX, closeX = closeX, qtyW = POP_QTY_W, btnW = POP_BTN_W,
    }
    AddPlace(pop)
end

-- ------------------------------------------------------------- the + ITEM search
-- The QM-123/161 pattern: the SEARCH itself is the index's (ns.ItemIndex.Search
-- ranks names; ns.ItemIndex.Resolve answers a link / an id / a name exactly one
-- item carries). What is reused is that machinery, not the + ORDER popup: that
-- one writes an ORDER (O.Add), and this one writes a per-toon FLOOR.

--- Run the index search for the popup's field. Returns how many rows it drew.
--- A bare id or a pasted link resolves at once and lists nothing.
function UI.SearchChanged(box)
    local pop = S.add
    if type(pop) ~= "table" then return 0 end
    if pop.__syncing then return type(pop.results) == "table" and #pop.results or 0 end
    local text = type(box) == "table" and box:GetText() or ""
    text = tostring(text or "")
    pop.picked, pop.pickedName = nil, nil
    local id = tonumber(text) or tonumber(text:match("item:(%d+)"))
    local rows = {}
    if id then
        pop.picked = math.floor(id)
    elseif #text >= 2 then
        local index = ns.ItemIndex
        if type(index) == "table" and type(index.Search) == "function" then
            local ok, got = pcall(index.Search, text, ADD_ROWS)
            if ok and type(got) == "table" then rows = got end
        end
    end
    -- QM-214: a TYPED hit is not a CLICKED one -- the picked row is the pick's
    -- confirmation, so it stays hidden here (the field already shows the text).
    pop.results = rows
    local toon = pop.toon or S.selected
    for i, host in ipairs(pop.resultRows or {}) do
        local r = rows[i]
        if r then
            host.__id = tonumber(r.itemID)
            host.__name = r.name
            host.__icon = r.icon
            host.fsName:SetText(tostring(r.name or ("item " .. tostring(r.itemID))))
            -- QM-214: `have N` beside the name. Two similar items are the same
            -- word to the search; the stock is what tells them apart.
            local held = Held(toon, host.__id)
            host.fsHave:SetText(held ~= nil and ("have " .. tostring(held)) or "have ?")
            host:Show()
        else
            host.__id, host.__name, host.__icon = nil, nil, nil
            host.fsHave:SetText("")
            host:Hide()
        end
    end
    if type(pop.box.SyncHint) == "function" then pop.box.SyncHint() end
    AddSync(pop)
    AddLayout(pop)
    return #rows
end

--- A result row was clicked: the row's id is the pick (a NUMBER, never text).
function UI.PickResult(i)
    local pop = S.add
    local host = type(pop) == "table" and pop.resultRows and pop.resultRows[i] or nil
    if type(host) ~= "table" or not host.__id then return false end
    pop.picked, pop.pickedName = host.__id, host.__name
    pop.__syncing = true
    pop.box:SetText(host.__name or tostring(host.__id))
    pop.__syncing = nil
    -- the list has done its job; the pick is the answer
    pop.results = {}
    for _, h in ipairs(pop.resultRows) do h:Hide() end
    -- QM-214: the pick is VISIBLE. The search line is replaced by a picked row
    -- (icon, name, `<id>`, the × ghost), so the player sees what ADD will
    -- write before pressing it -- and ADD goes enabled instead of refusing in
    -- silence. Layout AFTER the state, so the popup is sized to it.
    if type(pop.box.ClearFocus) == "function" then pop.box:ClearFocus() end
    pop.box:Hide()
    pop.pickName:SetText(tostring(host.__name or ItemName(host.__id)))
    pop.pickId:SetText("<" .. tostring(host.__id) .. ">")
    if host.__icon ~= nil and type(pop.pickIcon.SetTexture) == "function" then
        pop.pickIcon:SetTexture(host.__icon)
        pop.pickIcon:Show()
    else
        pop.pickIcon:Hide()
    end
    pop.pickRow:Show()
    AddSync(pop)
    AddLayout(pop)
    return true
end

--- QM-214: the picked row's × -- back to searching, the same popup, nothing
--- written. The field is the input again and ADD is disabled with its reason.
function UI.AddClearPick()
    local pop = S.add
    if type(pop) ~= "table" or type(pop.pickRow) ~= "table" then return false end
    pop.picked, pop.pickedName = nil, nil
    pop.results = {}
    for _, h in ipairs(pop.resultRows or {}) do h:Hide() end
    pop.__syncing = true
    pop.box:SetText("")
    pop.__syncing = nil
    if type(pop.box.SyncHint) == "function" then pop.box.SyncHint() end
    pop.pickRow:Hide()
    pop.box:Show()
    if type(pop.box.SetFocus) == "function" then pcall(pop.box.SetFocus, pop.box) end
    AddSync(pop)
    AddLayout(pop)
    return true
end

--- Resolve whatever the field holds (the pick first, then the index's own
--- resolution -- the same door UI/Orders.lua's ResolveItem uses).
function UI.Resolve(text)
    local pop = S.add
    if type(pop) == "table" and pop.picked then return pop.picked end
    local index = ns.ItemIndex
    if type(index) == "table" and type(index.Resolve) == "function" then
        local ok, id, why = pcall(index.Resolve, tostring(text or ""))
        if ok then
            if tonumber(id) then return math.floor(tonumber(id)) end
            if type(why) == "string" and why ~= "" then return nil, why end
        end
    end
    local id = tonumber(text) or tonumber(tostring(text or ""):match("item:(%d+)"))
    if id then return math.floor(id) end
    return nil, "paste an item link or type the item id"
end

--- Open the + ITEM popup for the selected toon.
function UI.AddOpen()
    local pop = S.add
    if type(pop) ~= "table" or not S.selected then return false end
    if type(S.edit) == "table" and S.edit:IsShown() then S.edit:Hide() end
    pop.toon = S.selected
    pop.picked, pop.pickedName, pop.results = nil, nil, {}
    pop.__syncing = true
    pop.box:SetText("")
    pop.qty:SetText("20")
    pop.__syncing = nil
    -- QM-214: no pick survives a close; the search line is what shows.
    pop.pickRow:Hide()
    pop.box:Show()
    pop.title:SetText("Add a floor")
    pop.who:SetText("for " .. tostring(S.selected))
    UI.SearchChanged(nil)
    AddSync(pop)
    AddLayout(pop)
    pop:Show()
    return true
end

function UI.AddClose()
    if S.add then S.add:Hide() end
end

--- ADD: write the per-toon floor. `n` is the box's number (20 when blank), and
--- the id is resolved from the pick / the index.
function UI.AddSubmit()
    local pop = S.add
    if type(pop) ~= "table" then return false, "no popup" end
    local toon = pop.toon or S.selected
    local text = type(pop.box.GetText) == "function" and pop.box:GetText() or ""
    -- QM-214: NOTHING CHOSEN is its own refusal, in the tooltip's own words.
    -- The press used to resolve an empty string and answer a different
    -- question ("paste an item link...") than the one the player was looking at.
    if not pop.picked and tostring(text or "") == "" then
        ns.Print("stock: pick an item first")
        return false, "pick an item first"
    end
    local id, why = UI.Resolve(text)
    if not id then
        ns.Print("stock: " .. tostring(why))
        return false, why
    end
    local n = math.floor(tonumber(pop.qty:GetText()) or 20)
    local ok, err = UI.AddFloor(toon, id, n)
    if not ok then
        ns.Print("stock: " .. tostring(err))
        return false, err
    end
    ns.Print(("stock: %s keeps %d of %s"):format(tostring(toon), n, ItemName(id)))
    UI.AddClose()
    return true
end

-- ------------------------------------------------------------------ the editor

--- Open the row editor for (toon, item): the current floor in the box, the keep
--- quick-set labelled with what he holds, and REMOVE for his own row.
function UI.EditOpen(row)
    local pop = S.edit
    local id = type(row) == "table" and tonumber(row.id or row.__id) or nil
    if type(pop) ~= "table" or not id then return false end
    if type(S.add) == "table" and S.add:IsShown() then S.add:Hide() end
    local rec = nil
    for _, r in ipairs(S.rows) do
        if r.id == id then rec = r break end
    end
    rec = rec or { id = id, name = type(row) == "table" and row.name or row.__name }
    pop.toon, pop.id = S.selected, id
    pop.title:SetText(tostring(rec.name or ItemName(id)))
    pop.who:SetText(("floor for %s %s has %s"):format(tostring(S.selected), DOT,
        rec.held ~= nil and tostring(rec.held) or "?"))
    pop.box:SetText(rec.floor and tostring(rec.floor) or "")
    pop.keep:SetText(rec.held ~= nil and ("KEEP " .. tostring(rec.held)) or "KEEP ?")
    pop.keep.__held = rec.held
    pop:Show()
    return true
end

function UI.EditClose()
    if S.edit then S.edit:Hide() end
end

--- SET: the number in the box becomes the toon's floor. A blank box (or 0)
--- removes his row -- the page has no everyone-floor to fall back to.
function UI.EditSubmit()
    local pop = S.edit
    if type(pop) ~= "table" or not pop.id then return false, "no row" end
    local text = tostring(pop.box:GetText() or ""):gsub("%s", "")
    local n = 0
    if text ~= "" then
        if not text:match("^%d+$") then
            ns.Print(("stock: couldn't read \"%s\" - type a whole number (blank removes)"):format(text))
            return false, "not a number"
        end
        n = tonumber(text)
    end
    if n <= 0 then
        local removed, err = UI.EditRemove()
        if not removed then return false, err end
        return true
    end
    local ok, err = UI.SetFloor(pop.toon, pop.id, n)
    if not ok then
        ns.Print("stock: " .. tostring(err))
        return false, err
    end
    ns.Print(("stock: %s keeps %d of %s"):format(tostring(pop.toon), n, ItemName(pop.id)))
    UI.EditClose()
    return true
end

--- REMOVE: the editor's one-press removal of the SELECTED toon's row. Clears
--- only HIS per-character floor (O.SetHold keeps order/recipe fields); the
--- everyone-floor and every other toon's rule are untouched, and the row leaves
--- the list because STOCKS shows personal floors only.
function UI.EditRemove()
    local pop = S.edit
    if type(pop) ~= "table" or not pop.id then return false, "no row" end
    local ok, err = UI.RemoveFloor(pop.toon or S.selected, pop.id)
    if not ok then return false, err end
    UI.EditClose()
    return true
end

-- --------------------------------------------------------------- QM-227: the footer
-- The sentence under the row window is longer than the table at the page's
-- minimum width, and a FontString with no word wrap CUT it mid-word ("...blank
-- or REMOVE drops") -- the QM-225 evidence, page-stock.png. Wrapping alone
-- would grow the second line INTO the last row, so the box has to be measured
-- and the row window's height has to reserve it. ONE measurement answers both
-- readers (the draw and the window), the shape Auction.lua's CaptionBox uses
-- for the AH captions; the line count is the client's own greedy wrap on
-- spaces, measured with GetStringWidth on a hidden scratch string that is
-- never drawn (the page's own footer is the only thing on screen).
local FOOTER_BOTTOM = 8     -- the footer's own bottom inset: 16 + a 22-unit box
                            -- (two lines at 0.64) put its top at 38, four units
                            -- INSIDE the BUY line's box (anchored at 34); 8 keeps
                            -- the wrapped footer clear of BUY at every scale and
                            -- still stands 8 units off the page's edge
local FOOTER_GAP = 4        -- air between the row window's bottom and the footer's top

local function FooterClauses()
    return {
        "click a row to set his floor " .. DOT,
        "hover for the timing rule and every character's stock " .. DOT,
        "blank or REMOVE drops it",
    }
end

local function FooterSentence()
    return table.concat(FooterClauses(), " ")
end

--- The ink of one candidate line, measured on the scratch string (blanked right
--- after the read so it never lingers as a stray line on the page).
local function FooterInk(str)
    local m = S.measure
    if not m then return 0 end
    m:SetText(str)
    local ink = tonumber(m:GetStringWidth()) or 0
    m:SetText("")
    return ink
end

--- lines, widest line's ink, does every line fit `width`, the sentence, and the
--- sentence BROKEN at those line ends ("\n"-joined). The draw states these
--- breaks instead of leaving it to the client's own wrap: at 0.65 the sentence
--- measures 594.9 against a 594 table, so the client's sub-unit decision can
--- keep one line and clip the last glyph (the QM-225 evidence) while our
--- measurement breaks it -- one answer for the box AND the draw removes the
--- disagreement. The 2-unit slack keeps the client's wrap from re-breaking a
--- line we already measured.
local function FooterWrap(width)
    local text = FooterSentence()
    width = tonumber(width) or TABLE_W
    local limit = (width > 4) and (width - 2) or width
    local out, widest, cur = {}, 0, ""
    local function flush()
        if cur ~= "" then
            out[#out + 1] = cur
            local ink = FooterInk(cur)
            if ink > widest then widest = ink end
            cur = ""
        end
    end
    --- greedy word pack of ONE clause; its last partial line stays open so the
    --- next clause can still join it.
    local function pack(clause)
        for word in clause:gmatch("%S+") do
            local candidate = (cur == "") and word or (cur .. " " .. word)
            local ink = FooterInk(candidate)
            if cur ~= "" and ink > limit then
                flush()
                cur = word
                ink = FooterInk(cur)
            else
                cur = candidate
            end
            if ink > widest then widest = ink end
        end
    end
    for _, clause in ipairs(FooterClauses()) do
        if FooterInk(clause) <= limit then
            local candidate = (cur == "") and clause or (cur .. " " .. clause)
            local ink = FooterInk(candidate)
            if cur ~= "" and ink > limit then
                flush()
                cur = clause
                ink = FooterInk(cur)
            else
                cur = candidate
            end
            if ink > widest then widest = ink end
        else
            -- a clause longer than a line starts a line of its own, then wraps
            flush()
            pack(clause)
        end
    end
    flush()
    local lines = #out
    if lines < 1 then lines = 1; out[1] = "" end
    return lines, widest, widest <= width + 0.001, text, table.concat(out, "\n")
end

--- The footer's box at `width`, in UI units: one Skin.TextBox line per wrapped
--- line (the client stacks line boxes). Returns box, lines, widest ink, fits,
--- the sentence and the wrapped text the draw will state.
local function FooterBox(width)
    local lines, widest, fits, text, wrapped = FooterWrap(width)
    local px = 7
    local skin = ns.Skin
    if type(skin) == "table" and type(skin.PX) == "table" and tonumber(skin.PX.meta) then
        px = tonumber(skin.PX.meta) or px
    end
    local line
    if S.footer and type(skin) == "table" and type(skin.TextBox) == "function" then
        local ok, h = pcall(skin.TextBox, S.footer, px)
        if ok then line = tonumber(h) end
    end
    if not line or line <= 0 then
        local scale = (type(ns.Main) == "table" and type(ns.Main.Scale) == "function")
            and tonumber(ns.Main.Scale()) or 1
        if not scale or scale <= 0 then scale = 1 end
        line = math.ceil(px / scale)
    end
    return line * lines, lines, widest, fits, text, wrapped
end

--- QM-227: the row window, from ONE derivation: the page's live height, the
--- footer's measured box and its own bottom inset. `fit` is how many of the
--- pool's rows stand above the footer; the wheel, the draw and UI.Window() all
--- read this answer, so a wrapped footer can neither overlap a row nor leave
--- the pool drawing one it has no room for. (Forward-declared above UI.Scroll,
--- which reads it.)
function RowWindow()
    local pageH = tonumber(S.pageH) or 0
    if pageH <= 0 then
        local page = S.frame
        pageH = (page and type(page.GetHeight) == "function" and tonumber(page:GetHeight())) or 490
    end
    local box, lines, widest, fits, wrapped = 0, 1, 0, true, nil
    if S.footer then box, lines, widest, fits, _, wrapped = FooterBox(TABLE_W) end
    local top = pageH - FOOTER_BOTTOM - box
    local height = top - FOOTER_GAP - S.rowsTop
    local fit = math.floor((height + ROW_GAP) / (ROW_H + ROW_GAP))
    if fit < 1 then fit = 1 end
    if fit > POOL then fit = POOL end
    return { rowsTop = S.rowsTop, footerBox = box, footerLines = lines,
        footerInk = widest, footerFits = fits, footerTop = top,
        footerText = wrapped, height = height, fit = fit }
end

-- ------------------------------------------------------------------- the drawing

local function Place(host, page, y)
    host:ClearAllPoints()
    host:SetPoint("TOPLEFT", page, "TOPLEFT", PAD, -y)
    host:SetPoint("TOPRIGHT", page, "TOPRIGHT", -PAD, -y)
end

--- The chip's ink: the discount is the accent (a good moment), paying over the
--- odds is the warning amber, `normal`/`no data` stay text greys.
local function ChipInk(key)
    if key == "up" then return Ink("accent") end
    if key == "wait" then return Ink("warn") end
    if key == "normal" then return Ink("textDim") end
    return Ink("textMuted")
end

--- QM-188: the row's hover. Composer first (pure), then the SAME GameTooltip
--- pattern UI/Main.lua's row hints use: SetOwner on the row, one AddLine per
--- line, Show. Nothing protected, nothing written -- and the row's OnClick
--- editor path still fires on a click.
function UI.RowEnter(row)
    if not GameTooltip then return end
    local lines = UI.RowTipLines(type(row) == "table" and row.__rec or nil)
    if #lines == 0 then return end
    GameTooltip:SetOwner(row, "ANCHOR_TOP")
    GameTooltip:AddLine(lines[1], C.text[1], C.text[2], C.text[3])
    for i = 2, #lines do
        GameTooltip:AddLine(lines[i], ns.Shade(C.textDim))
    end
    GameTooltip:Show()
end

local function PaintRow(row, r)
    row.fsName:SetText(tostring(r.name or ""))
    row.fsHave:SetText(r.held ~= nil and ("have " .. tostring(r.held)) or "have ?")
    row.fsFloor:SetText(r.floor and ("Restock to " .. tostring(r.floor)) or "Restock to -")
    if r.short == nil then
        row.fsShort:SetText("?")
        ns.PaintText(row.fsShort, Ink("textMuted"))
    elseif r.short > 0 then
        row.fsShort:SetText("+" .. tostring(r.short))
        ns.PaintText(row.fsShort, Ink("warn"))
    else
        row.fsShort:SetText("ok")
        ns.PaintText(row.fsShort, Ink("textDim"))
    end
    local timing = UI.Timing(r.fair, r.current)
    row.fsChip:SetText(timing.label)
    ns.PaintText(row.fsChip, ChipInk(timing.key))
    local detail = UI.ChipDetail(r.fair, r.current)
    row.fsNums:SetText(detail ~= "" and detail or "no Midas price")
    ns.PaintText(row.fsNums, Ink("textMuted"))
    -- every row here IS his own floor, and the accent is not a text role (three
    -- jobs: selection, on-states, primary action) -- the value stays on the ramp
    ns.PaintText(row.fsFloor, Ink("textDim"))
    row.__id, row.__name = r.id, r.name
    -- QM-188: the hover's source IS the record the columns were painted from
    row.__rec = r
end

local function MakeRow(page, i)
    local row = CreateFrame("Button", nil, page)
    row:SetSize(TABLE_W, ROW_H)
    row.ground = Solid(row, "BACKGROUND", -5, C.panelAlt, 0.55)
    row.ground:SetAllPoints(row)
    row.hl = Solid(row, "HIGHLIGHT", 0, C.hover)
    row.hl:SetAllPoints(row)
    -- QM-197: every cell is kept by its column key, so a resize can re-place it
    -- from the SAME anchor table the header reads (never a second copy).
    row.__cells = {}
    local function cell(key)
        local c
        for _, col in ipairs(COLUMNS) do if col.key == key then c = col end end
        local fs = FS(row, "GameFontNormalSmall", "body")
        fs:SetPoint("TOPLEFT", row, "TOPLEFT", c.x, LINE1)
        fs:SetWidth(c.w)
        fs:SetJustifyH(c.right and "RIGHT" or "LEFT")
        row.__cells[key] = fs
        return fs
    end
    row.fsName = cell("name")
    row.fsHave = cell("have")
    row.fsFloor = cell("floor")
    row.fsShort = cell("short")
    row.fsChip = cell("chip")
    ns.PaintText(row.fsName, Ink("text"))
    ns.PaintText(row.fsHave, Ink("textDim"))
    -- the numbers line: the chip's own sentence, under the name
    row.fsNums = FS(row, "GameFontNormalSmall", "meta")
    row.fsNums:SetPoint("TOPLEFT", row, "TOPLEFT", COLUMNS[1].x, LINE2)
    row.fsNums:SetWidth(COLUMNS[1].w + COLUMNS[2].w + COLUMNS[3].w)
    row.fsNums:SetJustifyH("LEFT")
    row:SetScript("OnClick", function(self) UI.EditOpen({ id = self.__id, name = self.__name }) end)
    -- QM-188: the hover adds information; the click still opens the editor.
    row:SetScript("OnEnter", function(self) UI.RowEnter(self) end)
    row:SetScript("OnLeave", function() if GameTooltip then GameTooltip:Hide() end end)
    row.__index = i
    return row
end

--- Re-draw the page from the model. No scan, no cached answer: a floor edit or
--- a price change is visible on the next draw, in place.
function UI.Draw()
    local page = S.frame
    if not page then return 0 end
    S.draws = S.draws + 1
    local toons = UI.Toons()
    S.toons = toons
    local sel, index
    for i, t in ipairs(toons) do
        if S.selected and ns.SameToon(t.name, S.selected) then sel, index = t.name, i end
    end
    if not index then
        sel = toons[1] and toons[1].name or nil
        index = 1
        S.offset = 0
    end
    S.selected, S.index = sel, index
    if S.who then
        S.who:SetText(sel or "no characters")
        ns.PaintText(S.who, sel and Ink("text") or Ink("textMuted"))
    end
    if S.count then
        S.count:SetText(#toons > 0 and ("%d/%d"):format(index, #toons) or "")
        ns.PaintText(S.count, Ink("textMuted"))
    end
    local prev, nxt = S.buttons.prev, S.buttons.next
    if prev then if #toons > 1 then prev:Show() else prev:Hide() end end
    if nxt then if #toons > 1 then nxt:Show() else nxt:Hide() end end

    local rows = sel and UI.Rows(sel) or {}
    S.rows = rows
    local totals = UI.Totals(rows)
    if S.header then
        S.header:SetText(("per-toon floors %s %d item%s %s %d short (%d units)"):format(
            DOT, totals.floored, totals.floored == 1 and "" or "s", DOT, totals.short, totals.units))
        ns.PaintText(S.header, Ink("textDim"))
    end

    -- QM-227: the row window is DERIVED -- page height, the footer's measured
    -- box, one gap -- and the pool draws only what stands above the footer.
    local window = RowWindow()
    local fit = window.fit
    local maxOffset = math.max(0, #rows - fit)
    if S.offset > maxOffset then S.offset = maxOffset end
    if S.offset < 0 then S.offset = 0 end
    local rn = 0
    for i = 1, POOL do
        local host = S.pool[i]
        local r = (i <= fit) and rows[S.offset + i] or nil
        if host and r then
            rn = rn + 1
            PaintRow(host, r)
            Place(host, page, S.rowsTop + (rn - 1) * (ROW_H + ROW_GAP))
            host:Show()
        elseif host then
            host:Hide()
        end
    end
    window.drawn = rn
    S.window = window
    if S.empty then
        if #rows == 0 then
            if not sel then
                S.empty:SetText("No characters to stock. Set the bank alt in SETTINGS.")
            else
                S.empty:SetText(("No floors for %s. + ITEM sets one for him."):format(tostring(sel)))
            end
            S.empty:Show()
        else
            S.empty:Hide()
        end
    end

    -- the bank alt's BUY band, and the sentence when it does not apply
    local buy = UI.BuyLine()
    if S.buy then
        if buy then
            S.buy:SetText(buy.text)
            ns.PaintText(S.buy, Ink("text"))
        else
            local me = type(ns.PlayerName) == "function" and ns.PlayerName() or "not him"
            S.buy:SetText(("BUY list is the bank alt's %s this is %s"):format(DOT, tostring(me)))
            ns.PaintText(S.buy, Ink("textMuted"))
        end
        S.buy:Show()
    end
    if S.footer then
        -- QM-227: the sentence is drawn WRAPPED at the live width -- the single
        -- unwrapped line was clipped at the right edge -- and the box it needs
        -- is the number the row window above reserved (FooterBox: one reader for
        -- the box AND these line breaks, so the draw and the reserve can never
        -- disagree by a sub-unit).
        S.footer:SetWidth(TABLE_W)
        S.footer:SetWordWrap(true)
        S.footer:SetText(window.footerText or FooterSentence())
        ns.PaintText(S.footer, Ink("textMuted"))
    end
    return #rows
end

-- --------------------------------------------------------------- the popups

local function Backdrop(p, w, h)
    p:SetSize(w, h)
    p:SetBackdrop({
        bgFile = "Interface\\Tooltips\\UI-Tooltip-Background",
        edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border",
        tile = true, tileSize = 8, edgeSize = 12,
        insets = { left = 3, right = 3, top = 3, bottom = 3 },
    })
    p:SetBackdropColor(0, 0, 0, 0.96)
    p:EnableMouse(true)
    return p
end

--- A chip: a Button with a label and a ground, the QM-036/Eui square press.
local function Chip(parent, text, width, handler)
    local b = CreateFrame("Button", nil, parent)
    b:SetSize(width, 20)
    b.label = FS(b, "GameFontNormalSmall", "meta", text)
    b.label:SetPoint("CENTER", b, "CENTER", 0, 0)
    b.label:SetJustifyH("CENTER")
    ns.PaintText(b.label, Ink("text"))
    b.ground = Solid(b, "BACKGROUND", -5, C.panelAlt, 1)
    b.ground:SetAllPoints(b)
    if type(ns.Skin) == "table" and type(ns.Skin.ChipPress) == "function" then
        b:SetScript("OnMouseDown", function() ns.Skin.ChipPress(b) end)
    end
    b:SetScript("OnClick", function() if handler then handler() end end)
    return b
end

--- An EditBox the player is meant to click into, so it carries what the working
--- filter box carries: a font object (a bare EditBox draws no text and no
--- caret), the body size in physical pixels, text insets, a ground, a border and
--- an optional placeholder hint that hides while the field has text or focus.
--- One composition point (UI/Orders.lua's Field is the same shape).
local function Field(parent, w, h, placeholder)
    local box = CreateFrame("EditBox", nil, parent)
    box:SetSize(w or 120, h or 20)
    box:SetAutoFocus(false)
    box:SetMaxLetters(120)
    box:SetFontObject(_G.GameFontHighlightSmall or "GameFontHighlightSmall")
    Px(box, "body")
    box:SetTextInsets(6, 6, 0, 0)
    ns.PaintText(box, Ink("text"))
    local ground = Solid(box, "BACKGROUND", -4, C.panelAlt, 1)
    ground:SetAllPoints(box)
    if type(ns.Skin) == "table" and type(ns.Skin.Border) == "function" then
        ns.Skin.Border(box, C.divider, 1)
    end
    box:SetScript("OnEscapePressed", function(self) self:ClearFocus() end)
    if type(placeholder) == "string" and placeholder ~= "" then
        local hint = FS(box, "GameFontNormalSmall", "meta", placeholder)
        hint:SetPoint("LEFT", box, "LEFT", 6, 0)
        hint:SetWidth((w or 120) - 12)
        ns.PaintText(hint, Ink("textMuted"))
        box.placeholder = hint
        box.SyncHint = function()
            local empty = (box:GetText() or "") == ""
            if empty and not box:HasFocus() then hint:Show() else hint:Hide() end
        end
        box.SyncHint()
    end
    return box
end

--- The ROW EDITOR: one item, one toon. Built once, on the page.
local function BuildEdit(page)
    local pop = CreateFrame("Frame", "FacteurStockEdit", page, "BackdropTemplate")
    pop:SetFrameStrata("DIALOG")
    pop:SetFrameLevel((page:GetFrameLevel() or 1) + 40)
    Backdrop(pop, 320, 136)
    pop:SetPoint("TOPLEFT", page, "TOPLEFT", PAD, -62)

    pop.title = FS(pop, "GameFontNormal", "body")
    pop.title:SetPoint("TOPLEFT", pop, "TOPLEFT", 10, -10)
    pop.title:SetWidth(300)
    pop.title:SetJustifyH("LEFT")
    ns.PaintText(pop.title, Ink("text"))

    pop.who = FS(pop, "GameFontNormalSmall", "meta")
    pop.who:SetPoint("TOPLEFT", pop, "TOPLEFT", 10, -28)
    pop.who:SetWidth(300)
    pop.who:SetJustifyH("LEFT")
    ns.PaintText(pop.who, Ink("textDim"))

    pop.box = Field(pop, 70, 20, "N")
    pop.box:SetPoint("TOPLEFT", pop, "TOPLEFT", 10, -50)

    local set = Chip(pop, "SET", 56, function() UI.EditSubmit() end)
    set:SetPoint("TOPLEFT", pop, "TOPLEFT", 90, -50)
    pop.keep = Chip(pop, "KEEP ?", 76, function()
        local held = tonumber(pop.keep.__held)
        if not held or held <= 0 then
            ns.Print("stock: cannot read his stock - type a number instead")
            return
        end
        pop.box:SetText(tostring(held))
        UI.EditSubmit()
    end)
    pop.keep:SetPoint("TOPLEFT", pop, "TOPLEFT", 152, -50)
    -- the removal action: the row IS his own floor, so clearing it removes it
    -- from THIS list. The account-wide "Everyone needs" setting is not involved
    -- and keeps its own home in SETTINGS.
    local remove = Chip(pop, "REMOVE", 76, function() UI.EditRemove() end)
    remove:SetPoint("TOPLEFT", pop, "TOPLEFT", 234, -50)
    -- ONE short line: the popup is a fixed 320x136 dialog, so a long sentence
    -- wraps into the CLOSE chip at 0.5 scale. The SETTINGS pointer rides the
    -- chat line the press prints instead (UI.RemoveFloor).
    pop.hint = FS(pop, "GameFontNormalSmall", "meta", "REMOVE drops HIS floor")
    pop.hint:SetPoint("TOPLEFT", pop, "TOPLEFT", 10, -78)
    pop.hint:SetWidth(300)
    pop.hint:SetJustifyH("LEFT")
    ns.PaintText(pop.hint, Ink("textMuted"))
    local close = Chip(pop, "CLOSE", 60, function() UI.EditClose() end)
    close:SetPoint("TOPLEFT", pop, "TOPLEFT", 10, -100)

    pop.box:SetScript("OnEnterPressed", function() UI.EditSubmit() end)
    pop.box:SetScript("OnEscapePressed", function() UI.EditClose() end)
    pop:Hide()
    return pop
end

--- The + ITEM popup: the index's search, a picked item and the units to keep.
-- QM-214: built on the ONE grid above. Nothing here states a position of its
-- own -- every SetPoint/SetSize is in AddLayout, derived from POP_PAD and the
-- columns -- so the popup cannot drift back into five hand-computed columns.
local function BuildAdd(page)
    local pop = CreateFrame("Frame", "FacteurStockAdd", page, "BackdropTemplate")
    pop:SetFrameStrata("DIALOG")
    pop:SetFrameLevel((page:GetFrameLevel() or 1) + 40)
    -- a starting size only: AddLayout sets the real one from the content, and
    -- Backdrop keeps the theme's ground/border on this frame.
    Backdrop(pop, POP_W, POP_PAD * 2 + POP_FIELD_H)
    pop.page = page
    pop.pageH = tonumber(S.pageH) or 0

    pop.title = FS(pop, "GameFontNormal", "title", "Add a floor")
    pop.title:SetJustifyH("LEFT")
    ns.PaintText(pop.title, Ink("text"))
    if type(ns.Skin) == "table" and type(ns.Skin.TitleRule) == "function" then
        ns.Skin.TitleRule(pop, pop.title)
    end
    pop.who = FS(pop, "GameFontNormalSmall", "meta")
    pop.who:SetJustifyH("RIGHT")
    ns.PaintText(pop.who, Ink("textDim"))

    pop.box = Field(pop, POP_W - 2 * POP_PAD, POP_FIELD_H, "item name, id or link")

    -- QM-214: the RESULT ROWS: name left, `have N` right, the ground ON THE
    -- BUTTON (QM-178: the euitheme walk counts flat art the button itself
    -- carries, so the row is a texture region of its own -- never a child frame).
    pop.results = {}
    pop.resultRows = {}
    for i = 1, ADD_ROWS do
        local row = CreateFrame("Button", nil, pop)
        row.ground = Solid(row, "BACKGROUND", -5, C.panelAlt, 0.55)
        row.ground:SetAllPoints(row)
        row.hl = Solid(row, "HIGHLIGHT", 0, C.hover)
        row.hl:SetAllPoints(row)
        row.fsName = FS(row, "GameFontNormalSmall", "meta")
        row.fsName:SetJustifyH("LEFT")
        ns.PaintText(row.fsName, Ink("text"))
        row.fsHave = FS(row, "GameFontNormalSmall", "meta")
        row.fsHave:SetJustifyH("RIGHT")
        ns.PaintText(row.fsHave, Ink("textMuted"))
        row:SetScript("OnClick", function() UI.PickResult(i) end)
        row:Hide()
        pop.resultRows[i] = row
    end

    -- QM-214: the PICKED ROW, in the search field's own slot: icon, name,
    -- `<id>` meta and the × ghost that goes back to searching. A FRAME, not a
    -- button: its only control is the ×, and a Button inside a Button is a
    -- click-routing question this popup does not need to ask.
    local pick = CreateFrame("Frame", nil, pop)
    pick:EnableMouse(false)
    pick.ground = Solid(pick, "BACKGROUND", -5, C.panelAlt, 0.85)
    pick.ground:SetAllPoints(pick)
    pop.pickRow = pick
    local edge = Solid(pick, "BACKGROUND", -4, C.divider, 1)
    edge:SetHeight(POP_RULE_H)
    edge:SetPoint("BOTTOMLEFT", pick, "BOTTOMLEFT", 0, 0)
    edge:SetPoint("BOTTOMRIGHT", pick, "BOTTOMRIGHT", 0, 0)
    pop.pickIcon = pick:CreateTexture(nil, "ARTWORK")
    pop.pickIcon:Hide()
    pop.pickName = FS(pick, "GameFontNormalSmall", "body")
    pop.pickName:SetJustifyH("LEFT")
    ns.PaintText(pop.pickName, Ink("text"))
    pop.pickId = FS(pick, "GameFontNormalSmall", "meta")
    pop.pickId:SetJustifyH("RIGHT")
    ns.PaintText(pop.pickId, Ink("textMuted"))
    pop.pickClear = Chip(pick, "\195\151", POP_CLEAR_W, function() UI.AddClearPick() end)
    pick:Hide()

    -- the footer: keeps + qty + ADD (primary) + CLOSE (ghost), one right edge
    pop.qlabel = FS(pop, "GameFontNormalSmall", "meta", "keeps")
    pop.qlabel:SetJustifyH("RIGHT")
    ns.PaintText(pop.qlabel, Ink("textDim"))
    pop.qty = Field(pop, POP_QTY_W, POP_BTN_H, "N")
    pop.add = Chip(pop, "ADD", POP_BTN_W, function() UI.AddSubmit() end)
    pop.close = Chip(pop, "CLOSE", POP_BTN_W, function() UI.AddClose() end)
    -- QM-214: ADD is the primary action and CLOSE is the band's ghost -- the
    -- SAME two shapes the Fill mail footer wears (UI/Main.lua's Make): one
    -- panelAlt ground, one hover wash, one border; only the border's COLOUR
    -- separates them -- ADD the accent (its alpha is the state), CLOSE the
    -- static control border. Never a filled surface.
    for _, b in ipairs({ pop.add, pop.close }) do
        local wash = Solid(b, "HIGHLIGHT", 0, C.hover)
        wash:SetAllPoints(b)
    end
    if type(ns.Skin) == "table" and type(ns.Skin.Border) == "function" then
        rawset(pop.add, "__border", ns.Skin.Border(pop.add, C.accent, 1))
        ns.Skin.Border(pop.close, C.borderControl, 1)
    end
    rawset(pop.add, "__primary", true)
    pop.paintAdd = function(step) PaintAdd(pop, step) end
    pop.add:SetScript("OnEnter", function()
        pop.paintAdd("hover")
        if type(GameTooltip) ~= "table" then return end
        GameTooltip:SetOwner(pop.add, "ANCHOR_TOP")
        local id = rawget(pop.add, "__readyId")
        local typed = rawget(pop.add, "__readyText")
        if id then
            GameTooltip:AddLine("add a floor for " .. tostring(pop.pickedName or ItemName(id)))
        elseif typed then
            -- a typed NAME resolves at the press (I.Resolve), so the tooltip
            -- names the query rather than claiming nothing is chosen.
            GameTooltip:AddLine("add a floor for " .. tostring(typed))
        else
            -- QM-214: the refusal is named BEFORE the press, not after it.
            GameTooltip:AddLine("pick an item first")
        end
        if type(GameTooltip.Show) == "function" then GameTooltip:Show() end
    end)
    pop.add:SetScript("OnMouseDown", function() pop.paintAdd("press") end)
    pop.add:SetScript("OnMouseUp", function() pop.paintAdd("hover") end)
    pop.add:SetScript("OnLeave", function()
        pop.paintAdd("fill")
        if type(GameTooltip) == "table" and type(GameTooltip.Hide) == "function" then
            GameTooltip:Hide()
        end
    end)

    pop.box:SetScript("OnTextChanged", function(box) UI.SearchChanged(box) end)
    pop.box:SetScript("OnEnterPressed", function() UI.AddSubmit() end)
    pop.box:SetScript("OnEscapePressed", function() UI.AddClose() end)

    -- QM-214: the popup answers the KEYBOARD in BOTH states. In the search
    -- state the field's own OnEnterPressed / OnEscapePressed fire while it holds
    -- focus; the PICKED state hides that field (PickResult), so without a path
    -- of its own Escape went dead exactly where this card adds a state. Typing
    -- keeps priority: while the box holds focus this handler stands down, so
    -- Enter cannot submit twice.
    pop:EnableKeyboard(true)
    if type(pop.SetPropagateKeyboardInput) == "function" then
        pop:SetPropagateKeyboardInput(true)
    end
    pop:SetScript("OnKeyDown", function(self, key)
        if type(self.IsShown) == "function" and self:IsShown() == false then return end
        local box = self.box
        if type(box) == "table" and type(box.HasFocus) == "function" and box:HasFocus() then return end
        if key == "ESCAPE" then UI.AddClose()
        elseif key == "ENTER" then UI.AddSubmit() end
    end)

    -- QM-214: a click anywhere OFF the popup closes it -- the sibling popovers'
    -- own shape (UI/Orders.lua's catcher), one level BELOW the popup so every
    -- control in the popup keeps its own clicks. The + ITEM popup had no such
    -- path before; the card lists it as expected behaviour, so it is built here
    -- instead of assumed.
    local uiParent = rawget(_G, "UIParent") or page
    local catcher = CreateFrame("Frame", "FacteurStockAddCatcher", page)
    catcher:SetFrameStrata("DIALOG")
    catcher:SetFrameLevel((page:GetFrameLevel() or 1) + 1)
    catcher:SetPoint("TOPLEFT", uiParent, "TOPLEFT", 0, 0)
    catcher:SetPoint("BOTTOMRIGHT", uiParent, "BOTTOMRIGHT", 0, 0)
    catcher:EnableMouse(true)
    catcher:SetScript("OnMouseDown", function() UI.AddClose() end)
    catcher:Hide()
    pop.catcher = catcher
    pop:SetScript("OnHide", function() catcher:Hide() end)
    pop:SetScript("OnShow", function() catcher:Show() end)

    AddSync(pop)
    AddLayout(pop)
    pop:Hide()
    return pop
end

-- --------------------------------------------------------------- the page

--- Build the page into the /fac window and return it. Always built (the page
--- has no feature flag of its own: it reads the floors, which always exist).
function UI.BuildPage(parent, width, height, pageLevel)
    if S.frame then return S.frame end
    local page = CreateFrame("Frame", "FacteurStock", parent)
    if pageLevel then page:SetFrameLevel(pageLevel) end
    page:SetSize(width or 618, height or 490)
    page:EnableMouse(true)
    S.frame = page
    -- QM-214: the popup clamps itself inside THIS rect, and the resize hook
    -- keeps the two numbers in step (the popup sits on the page, so its room is
    -- the page's own height, never a guessed one).
    S.pageW = tonumber(width) or 618
    S.pageH = tonumber(height) or 490
    S.built = S.built + 1

    local ground = Solid(page, "BACKGROUND", -7, C.bg or C.panel, 1)
    ground:SetAllPoints(page)

    local title = FS(page, "GameFontNormal", "title", "STOCK")
    title:SetPoint("TOPLEFT", page, "TOPLEFT", PAD, -HEAD_TOP)
    ns.PaintText(title, Ink("text"))
    if type(ns.Skin) == "table" and type(ns.Skin.TitleRule) == "function" then
        ns.Skin.TitleRule(page, title)
    end
    S.title = title

    S.header = FS(page, "GameFontNormalSmall", "meta")
    S.header:SetPoint("TOPLEFT", page, "TOPLEFT", PAD, -(HEAD_TOP + 18))
    S.header:SetWidth(420)
    -- QM-218: LEFT is stated, not inherited. The template's own default is
    -- CENTER, so this line drew ~70 px indented while the SAME summary on ORDERS
    -- (and the ITEMS summary) started at the page's left edge -- switching tabs
    -- shifted the numbers sideways.
    S.header:SetJustifyH("LEFT")
    ns.PaintText(S.header, Ink("textDim"))

    -- + ITEM: the door is a button (the player does not type commands)
    local add = Chip(page, "+ ITEM", 72, function() UI.AddOpen() end)
    add:SetPoint("TOPRIGHT", page, "TOPRIGHT", -PAD, -HEAD_TOP - 2)
    S.buttons.add = add

    -- the toon selector: < name 1/4 >, one character at a time
    local prev = Chip(page, "<", 20, function() UI.Step(-1) end)
    prev:SetPoint("TOPLEFT", page, "TOPLEFT", PAD, -(HEAD_TOP + 36))
    S.buttons.prev = prev
    S.who = FS(page, "GameFontNormalSmall", "body")
    S.who:SetPoint("LEFT", prev, "RIGHT", 6, 0)
    S.who:SetWidth(140)
    S.who:SetJustifyH("LEFT")
    ns.PaintText(S.who, Ink("text"))
    local nxt = Chip(page, ">", 20, function() UI.Step(1) end)
    nxt:SetPoint("LEFT", S.who, "RIGHT", 6, 0)
    S.buttons.next = nxt
    S.count = FS(page, "GameFontNormalSmall", "meta")
    S.count:SetPoint("LEFT", nxt, "RIGHT", 6, 0)
    S.count:SetWidth(50)
    S.count:SetJustifyH("LEFT")
    ns.PaintText(S.count, Ink("textMuted"))

    -- the column header: ONE anchor table, the same the rows read
    S.rowsTop = HEAD_TOP + 74
    S.heads = {}
    for _, c in ipairs(COLUMNS) do
        local fs = FS(page, "GameFontNormalSmall", "meta", c.head)
        fs:SetPoint("TOPLEFT", page, "TOPLEFT", PAD + c.x, -(S.rowsTop - 14))
        fs:SetWidth(c.w)
        fs:SetJustifyH(c.right and "RIGHT" or "LEFT")
        ns.PaintText(fs, Ink("textMuted"))
        S.heads[c.key] = fs
    end

    S.empty = FS(page, "GameFontNormal", "body")
    S.empty:SetPoint("TOPLEFT", page, "TOPLEFT", PAD, -S.rowsTop)
    S.empty:SetWidth(TABLE_W)
    S.empty:SetJustifyH("LEFT")
    ns.PaintText(S.empty, Ink("textMuted"))

    S.pool = {}
    for i = 1, POOL do
        local row = MakeRow(page, i)
        row:Hide()
        S.pool[i] = row
    end

    -- the bottom band: the bank alt's BUY answer, and the row hint
    S.buy = FS(page, "GameFontNormalSmall", "body")
    S.buy:SetPoint("BOTTOMLEFT", page, "BOTTOMLEFT", PAD, 34)
    S.buy:SetWidth(TABLE_W)
    S.buy:SetJustifyH("LEFT")
    ns.PaintText(S.buy, Ink("text"))
    S.footer = FS(page, "GameFontNormalSmall", "meta")
    S.footer:SetPoint("BOTTOMLEFT", page, "BOTTOMLEFT", PAD, FOOTER_BOTTOM)
    S.footer:SetWidth(TABLE_W)
    S.footer:SetJustifyH("LEFT")
    S.footer:SetWordWrap(true)

    -- QM-227: the MEASURING string. One hidden FontString wearing the footer's
    -- own face and size, drawn nowhere: FooterWrap asks it how wide a candidate
    -- line is, so the wrap the layout reserves is the wrap the client draws.
    -- It is blanked after every read, so it never lingers as a stray line.
    S.measure = FS(page, "GameFontNormalSmall", "meta")
    S.measure:SetJustifyH("LEFT")
    S.measure:SetWordWrap(false)
    S.measure:Hide()

    -- the wheel scrolls the row window (the player's path over a long list)
    page:EnableMouseWheel(true)
    page:SetScript("OnMouseWheel", function(_, delta) UI.Scroll(-(tonumber(delta) or 0)) end)

    S.edit = BuildEdit(page)
    S.add = BuildAdd(page)

    -- QM-197: the window owns the resize; this page re-derives its columns when
    -- it is told the frame moved. A FIELD on the page, so Tabs.Resize can call
    -- it without knowing which module built the page.
    page.__qmRelayout = function(p, w, h) return UI.Relayout(p, w, h) end

    -- a scale change re-states every physical-pixel string (Skin's own watcher
    -- has already refreshed the scale and fonts when this fires) AND moves the
    -- page's own size under the anchored frame, so the columns follow it.
    local watch = CreateFrame("Frame", nil, page)
    watch:RegisterEvent("UI_SCALE_CHANGED")
    watch:SetScript("OnEvent", function() UI.Relayout() end)

    UI.Draw()
    return page
end

--- QM-197: the window RESIZED (or the UI scale moved), so the page re-derives
--- its ONE column table from its OWN live width and re-places every reader of
--- it -- header labels, pooled row cells, the two bottom lines -- then redraws.
--- The rows themselves are anchored to the page's two edges (Place), so their
--- width follows without a second number.
function UI.Relayout(page, width, height)
    local f = S.frame
    if not f then return false end
    -- `width` is Tabs' answer for the anchored page (the truth of a two-edge
    -- anchor); the page's own GetWidth is the fallback for a direct call.
    local w = tonumber(width) or 0
    if w <= 0 then
        local live = (type(f.GetWidth) == "function" and tonumber(f:GetWidth())) or nil
        if live and live > 0 then w = live end
    end
    if w <= 0 then w = TABLE_W + 2 * PAD end
    local tableW = w - 2 * PAD
    if tableW < 240 then tableW = 240 end
    PlaceColumns(tableW)
    for _, c in ipairs(COLUMNS) do
        local head = S.heads and S.heads[c.key]
        if head then
            head:ClearAllPoints()
            head:SetPoint("TOPLEFT", f, "TOPLEFT", PAD + c.x, -(S.rowsTop - 14))
            head:SetWidth(c.w)
        end
    end
    for i = 1, #(S.pool or {}) do
        local row = S.pool[i]
        row:SetWidth(TABLE_W)
        for _, c in ipairs(COLUMNS) do
            local fs = row.__cells and row.__cells[c.key]
            if fs then
                fs:ClearAllPoints()
                fs:SetPoint("TOPLEFT", row, "TOPLEFT", c.x, LINE1)
                fs:SetWidth(c.w)
            end
        end
        if row.fsNums then
            row.fsNums:SetWidth(COLUMNS[1].w + COLUMNS[2].w + COLUMNS[3].w)
        end
    end
    if S.empty then S.empty:SetWidth(TABLE_W) end
    if S.buy then S.buy:SetWidth(TABLE_W) end
    if S.footer then S.footer:SetWidth(TABLE_W) end
    -- QM-214: the popup's room is the PAGE's rect, so it is re-measured here and
    -- the popup re-lays itself out: its height is its content, and a shorter
    -- page can turn a popup that sat comfortably inside into one that hangs
    -- past the bottom edge.
    local ph = tonumber(height) or 0
    if ph > 0 then S.pageH = ph end
    if w > 0 then S.pageW = w end
    if type(S.add) == "table" then
        S.add.pageH = S.pageH or 0
        AddLayout(S.add)
    end
    UI.Draw()
    return true
end

--- The page frame (for the suite and for a /fac debug reader). Never builds.
function UI.Frame() return S.frame end

--- QM-197: where the ONE column table sits right now (the page's live width less
--- its padding). Read-only, for the resize suite and /fac debug.
function UI.TableWidth() return TABLE_W end

--- QM-197: read-only geometry of the ONE column table as it is drawn right now:
--- the columns' own x/width (relative to the table's left edge), the table's
--- inset and the PAGE's live width. Read-only -- it builds, selects and draws
--- nothing, so a /fac debug read never moves what it prints.
function UI.Columns()
    local out = {}
    for _, c in ipairs(COLUMNS) do
        out[#out + 1] = { key = c.key, x = c.x, w = c.w, right = c.right }
    end
    return out
end

function UI.Insets()
    local f = S.frame
    local page = (f and type(f.GetWidth) == "function") and tonumber(f:GetWidth()) or nil
    return PAD, TABLE_W, page
end

--- QM-227: the row window's live geometry, READ-ONLY, exactly the numbers the
--- last draw used: where the pool starts, the footer's measured box and top,
--- the height the rows may use, how many fit, how many were drawn, and the wrap
--- (line count, widest line's ink, whether every line fits the live width).
function UI.Window()
    local w = S.window or {}
    return { rowsTop = w.rowsTop, footerBox = w.footerBox, footerLines = w.footerLines,
        footerInk = w.footerInk, footerFits = w.footerFits, footerTop = w.footerTop,
        height = w.height, fit = w.fit, drawn = w.drawn, tableW = TABLE_W }
end
-- ------------------------------------------------------------------- readers

--- Read-only state for /fac debug and the suite. Never builds, selects or draws.
function UI.Info()
    local chips = { up = 0, wait = 0, normal = 0, nodata = 0 }
    for _, r in ipairs(S.rows) do chips[r.chip] = (chips[r.chip] or 0) + 1 end
    return {
        built = S.frame ~= nil, selected = S.selected, index = S.index,
        toons = #S.toons, rows = #S.rows, offset = S.offset, draws = S.draws,
        edits = S.edits, adds = S.adds, chips = chips, errors = S.errors,
    }
end

--- One `ui ...` line for /fac debug: per toon, his floors, his shortfall and
--- the chip tally -- the same numbers the page draws, from the same model.
--- READ-ONLY and idempotent: it builds nothing, selects nothing, draws nothing.
function UI.DebugLines()
    local toons = UI.Toons()
    local line = ("ui toons=%d selected=%s"):format(#toons, tostring(S.selected or "-"))
    local shown = 0
    for _, t in ipairs(toons) do
        if shown >= 4 then
            line = line .. (" %s +%d more"):format(DOT, #toons - shown)
            break
        end
        local totals = UI.Totals(UI.Rows(t.name))
        line = line .. (" %s %s floors=%d short=%d units=%d up=%d wait=%d normal=%d nodata=%d")
            :format(DOT, tostring(t.name), totals.floored, totals.short, totals.units,
                totals.up, totals.wait, totals.normal, totals.nodata)
        shown = shown + 1
    end
    return { line }
end
