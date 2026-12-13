-- UI/Bank.lua
-- QM-190: the bank side panel. While the bank is open, Facteur opens a small
-- panel beside the banker's window and lists the piles named by DIRECTION --
-- what goes in, what comes out -- never by a verdict:
--
--   STORE     -- bags -> bank:  what this toon's bags hold and the player judged `bank`
--   RETRIEVE  -- bank -> bags:  what the bank holds that ANOTHER TOON is short of
--
-- QM-236 (and the player's correction the same day): the report was "80
-- Enchanted Water in my Bank, Brinwen needs 20, the panel shows no action", and
-- his verdict on the first shape was blunt -- "'RETRIEVE' should be take out,
-- '(bank rows you judged bank' for 'RETRIEVE' does not make sense". So there is
-- NO third section: RETRIEVE is the bank -> bags direction, and its row is the
-- DEMAND row -- the bank holds an item ANOTHER TOON is short of. Label
-- `Enchanted Water . TAKE 20`, hint `bank 80 . need 20 . <his sentence>`. One
-- click takes EXACTLY the shortfall (a split when the stack is bigger).
--
-- QM-237 (the player, 2026-12-12): "I don't think 'IN BANK' is useful, the bank
-- is opened I can see what's in it." The second kind of row RETRIEVE used to
-- carry -- the STAGED row, bank stock the player judged `bank`, offered with a
-- one-stack take -- was the old misnamed pile under a new heading, and he is
-- right that it earns nothing: the bank window is open beside the panel, so it
-- only listed what he could already see, and the single case it served (pull a
-- stack out for an item nobody is short of) is two clicks in the bank frame
-- itself. Kind 2 is GONE -- no container read for it, no per-row verdict pass,
-- no label, no click path -- and RETRIEVE is not drawn at all while it is empty
-- (no `RETRIEVE (0)` header, no placeholder row): with nobody short the panel
-- reads as STORE alone. STORE is untouched -- bags -> bank is the direction the
-- bank window cannot tell him.
--
-- The demand row exists because the demanded item is judged for whoever wants
-- it (a `mail` row), so the verdict-filtered piles never showed it, and
-- Judge:BankDemand only turns the bank alt's BAG stacks into a delivery -- with
-- the stock in the bank the ORDERS row had nothing to send. The demand row is
-- that missing middle step, and one item gets one row.
--
-- The amount is computed, never assumed:
--
--   take = min(bank units, gap - units already in THIS toon's bags)
--
-- `gap` is Judge.Demand's answer (QM-199: the ONE reader the BUY list and the
-- bank alt's mail pass use), and the second term is ns.Scan:Carried -- the units
-- BankDemand is about to mail. A row whose take is 0 is not drawn, and a second
-- click re-reads both terms, so one take can never withdraw twice.
--
-- The verdict gates apply to the demand row too, asked through Judge.SkipReason
-- (bound / conjured / quest / equipment set / player override), so a bound or
-- overridden item never appears as a demand row either. Nothing is mailed by
-- this file: once the units are in the bags Judge:BankDemand turns them into the
-- mail row and ORDERS / FILL / SEND delivers the way it did.
--
-- Model limit this file does NOT change: `gap` is Syndicator's `Held` for the
-- demanding toon, so it stays non-zero until that toon's inventory is re-read.
-- The row can therefore come back once the withdrawn units are mailed -- the
-- same staleness Judge:CapDeliveries and Judge:BankDemand already live with.
--
-- One row per item (stacks grouped, like /fac), the count and the row's own
-- reason sentence. A hover shows the item; on a STORE row a left click moves ONE
-- stack into the bank, on a demand row it takes the exact shortfall (split off
-- the stack); a right click reclassifies the item to `keep` through
-- ns.ApplyVerdict (the AH panel's verb) and redraws.
--
-- Rules this file keeps (the spec's automation boundary, notes/bank-panel-spec.md):
--   * Facteur COMPUTES; the player clicks. Nothing moves without this file's
--     row click. No timer, no loop over items, no "deposit all", no
--     auto-withdraw, no synthetic clicks, no key sending. The player's own
--     Blizzard/Ellesmere bank window is the transaction surface.
--   * ONE click moves ONE stack in exactly TWO client calls:
--     C_Container.PickupContainerItem(source) then
--     C_Container.PickupContainerItem(destination). The client has no
--     single-call bag<->bank move at all: the Forever API dump
--     (wowlua-api/data/camelot.d.wowlua, project "Camelot") gives C_Container
--     PickupContainerItem / SplitContainerItem / UseContainerItem and C_Bank
--     only AutoDepositItemsIntoBank -- which is the bulk deposit this card
--     forbids. The installed EllesmereUI moves a bank stack with the same two
--     calls (EllesmereUIBags_Bank.lua:1461-1462). So "one client call" is
--     honoured as one TRANSACTION: two adjacent calls, never a third on any
--     path (a refused drop leaves the stack on the cursor and says so), and
--     never a loop.
--     QM-236 adds the one case the dump's SplitContainerItem exists for: the
--     stack is BIGGER than the take, so the take is split off onto the cursor
--     and dropped -- still two calls (SplitContainerItem then the destination
--     pickup), still one transaction, still never a loop.
--   * Every gate is re-asked immediately before the calls: the switch, combat,
--     the bank window really on screen, a free cursor, the CURRENT verdict, the
--     source slot still holding the item, the destination slot still empty. A
--     refusal prints WHICH gate fired -- never a generic "can't".
--   * No second ledger. STORE is the judged rows (Judge.last / Judge:Verdicts)
--     filtered on the verdict; RETRIEVE is the bank containers read through
--     C_Container and joined with Judge.Demand -- the demand passes a row only
--     when it survives ns.Scan:Entry + Judge:Verdict + Judge.SkipReason, so the
--     switch, the bound guard and the equip floor all answer. ns.db.overrides
--     stays the only store of a player call.
--   * While ns.db.flags.bank is off (absent = OFF) NOTHING is built and nothing
--     is read: Bank:Open() returns before Build(), and the event handler never
--     draws. The switch itself is asked through Judge.BankOn() -- this file
--     never reads db.flags.bank.
--
-- Client facts, all client-derived (the Forever API dump camelot.d.wowlua, a
-- recorded Forever session tests/client/scenarios/bank.lua, and the installed
-- EllesmereUI source -- no guide site, no Classic memory):
--   * BANKFRAME_OPENED / BANKFRAME_CLOSED are real events on this client and
--     the bank frame is a normal frame; the panel is built on that event only
--     (the QM-024 lesson: never touch the frame at load).
--   * The character bank's containers are Enum.BagIndex.CharacterBankTab_1 (6)
--     through _9 (14) -- base tab plus the bank bag slots. They are DERIVED from
--     the enum keys, never written as literals: a guessed bag id is exactly
--     what this card's mutants must kill.
--   * EllesmereUI REPARENTS Blizzard's BankFrame to a hidden frame
--     (EllesmereUIBags_Bank.lua:3926-3935, "Kill Blizzard bank frame ... do NOT
--     call BankFrame:Hide()") and draws EUI_BankFrame instead. So the panel
--     anchors to -- and gates on -- the first SHOWN window of a small ordered
--     list, never on BankFrame:IsShown() alone, which is false on his own
--     install while the bank is open.
--   * A cold item cache answers nil: the row then reads "item <id>" and fills on
--     ITEM_DATA_LOAD_RESULT (the QM-024 cache watcher, one panel over).

local _, ns = ...

local Bank = {}
ns.BankPanel = Bank

local WHITE8X8 = "Interface\\Buttons\\WHITE8X8"

-- Colour tokens: the live skin, with the house literal set only as a fallback
-- if UI/Skin.lua were ever absent (the Vendor/Auction panel pattern).
local C = {
    bg        = { 0.069, 0.058, 0.047, 0.94 },   -- the warm ground
    panel     = { 0.097, 0.086, 0.076, 1.00 },
    footer    = { 0.048, 0.041, 0.033, 1.00 },
    text      = { 0.974, 0.974, 0.974, 1.00 },
    textDim   = { 0.793, 0.801, 0.813, 1.00 },
    textMuted = { 0.635, 0.646, 0.663, 1.00 },
    border    = { 1.000, 1.000, 1.000, 0.05 },
    hover     = { 1.000, 1.000, 1.000, 0.07 },
    accent    = { 0.345, 0.647, 1.000, 1.00 },
}
if ns.Skin and type(ns.Skin.T) == "table" then
    for k, v in pairs(ns.Skin.T) do C[k] = v end
end

local PANEL_W = 300
local ROW_H = 30               -- name line + the subtext line (same as /fac)
local ROW_GAP = 2
local HEAD_H = 30
local FOOT_H = 22
local LIST_MAX = 380           -- the list scrolls past this height
local PAD = 10                 -- inset of the list from the panel edge (UI units)
local EDGE = 1                 -- the scroll's own border inset inside the panel
local GAP = 8                  -- between the bank window and this panel
local GROUP_HEAD = 14          -- "STORE (3)" line above its rows
local GROUP_EMPTY = 12         -- "nothing here" line inside an empty group
local GROUP_GAP = 6            -- between the two groups
local QUEUE_DELAY = 0.25       -- BAG_UPDATE bursts collapse into one redraw
local CACHE_DELAY = 0.2        -- one rescan per cache-fill burst
local PLACE_DELAY = 0.10       -- the bank window may not be laid out yet
local COUNT_HEX = "|cffa2a5a9"

-- What the panel last drew and what the last click did. Read-only for /fac
-- debug: a paste has to say what the panel thinks it is doing. Declared HERE,
-- above every function that touches it: a local declared below its reader is a
-- global inside that closure (the QM-120 lint shape).
local state = {
    shown = false, side = nil, anchored = nil, moved = false,
    rows = {}, store = {}, retrieve = {},
    -- QM-236/237: the demand pile and what the last take did. `take` is the row
    -- list, `takeUnits` the units it offers in total (the /fac debug line prints
    -- both). QM-237: RETRIEVE carries nothing but these, so `retrieve` and `take`
    -- are the same rows -- both keys stay because /fac debug and the probe read
    -- them by name.
    take = {}, takeUnits = 0, lastTake = nil, takenUnits = 0,
    clicks = 0, movedStacks = 0, lastMove = nil, lastBlock = nil,
    kept = 0, lastKeep = nil, bags = {}, cacheHits = 0, cacheScans = 0,
    frameName = nil, events = {},
}

-- QM-078: ONE inset, one home -- the row box is EDGE + PAD from the panel border
-- on BOTH sides (the padding is the POSITION, never just the width).
local function ListW()
    return PANEL_W - 2 * EDGE - 2 * PAD
end

--- QM-127: a row's height is CONTENT (Main.RowBox), read at draw time through
--- ns.Main -- this file loads BEFORE UI/Main.lua, so nothing may be touched at
--- file scope. Same five returns as Main.RowBox: height, labelBox, gap, hintBox,
--- topPad. Defined above Build() because a local named below its caller is a
--- global (nil) at that closure.
local function RowBox()
    local Main = ns.Main
    if type(Main) == "table" and type(Main.RowBox) == "function" then
        local ok, h, label, gap, hint, topPad = pcall(Main.RowBox)
        if ok and type(h) == "number" and h > 0 and type(label) == "number"
            and type(gap) == "number" and type(hint) == "number"
            and type(topPad) == "number" then
            return h, label, gap, hint, topPad
        end
    end
    return ROW_H, 13, 1, 11, 2.5
end

--- QM-061: every string states its size in PHYSICAL pixels; the template name
--- only picks the face and its flags.
local function FS(parent, template, role)
    local fs = ns.FontString(parent, nil, "OVERLAY", template)
    if fs and ns.Skin and type(ns.Skin.TextPx) == "function" then
        local PX = ns.Skin.PX or {}
        ns.Skin.TextPx(fs, PX[role or "body"] or 8)
    end
    return fs
end

local function Solid(parent, layer, sublevel, col, alpha)
    local t = parent:CreateTexture(nil, layer or "BACKGROUND", nil,
        math.max(-8, math.min(7, sublevel or 0)))
    t:SetTexture(WHITE8X8)
    ns.PaintTex(t, col, alpha)
    return t
end

local function InCombat()
    local fn = rawget(_G, "InCombatLockdown")
    if type(fn) ~= "function" then return false end
    local ok, v = pcall(fn)
    return ok and v and true or false
end

--- The bank switch: ONE reader, the parent card's (never db.flags.bank here).
local function BankOn()
    local judge = ns.Judge
    if type(judge) ~= "table" or type(judge.BankOn) ~= "function" then return false end
    local ok, v = pcall(judge.BankOn)
    return ok and v == true
end

-- ---------------------------------------------------------------- the window

-- Ordered candidates for "the window the player sees". EUI_BankFrame first
-- because the installed EllesmereUI reparents Blizzard's BankFrame to a HIDDEN
-- frame (so IsShown() on it is false while the bank is open); BankFrame next for
-- a client/addon set that keeps Blizzard's window; BankPanel is the modern name.
-- Every read is rawget + a type guard, so an absent addon costs one lookup.
local WINDOW_NAMES = { "EUI_BankFrame", "BankFrame", "BankPanel" }

local function WindowCandidates()
    local out = {}
    for _, name in ipairs(WINDOW_NAMES) do
        local f = rawget(_G, name)
        if type(f) == "table" and type(f.IsShown) == "function" then
            out[#out + 1] = { name = name, frame = f }
        end
    end
    return out
end

--- The first bank window actually on screen: frame, name. nil when none is.
local function ShownWindow()
    for _, c in ipairs(WindowCandidates()) do
        local ok, shown = pcall(c.frame.IsShown, c.frame)
        if ok and shown == true then return c.frame, c.name end
    end
    return nil
end
Bank.ShownWindow = ShownWindow

--- The character bank's containers, DERIVED from the client's own enum:
--- Enum.BagIndex.CharacterBankTab_1 .. _9 (6..14 on Forever). A missing key is
--- skipped; a literal bag id never appears here (the "guessed bag id" mutant).
function Bank.BankBags()
    local out = {}
    local enum = rawget(_G, "Enum")
    local idx = type(enum) == "table" and enum.BagIndex or nil
    if type(idx) ~= "table" then return out end
    for i = 1, 9 do
        local bag = idx["CharacterBankTab_" .. i]
        if type(bag) == "number" then out[#out + 1] = bag end
    end
    return out
end

local function NumSlots(bag)
    return tonumber(ns.Call({ "C_Container.GetContainerNumSlots" }, bag)) or 0
end

--- Every filled bank slot: bag, slot, itemID, count, link, bound. Read only
--- while the bank is open (the client does not serve a closed bank's contents).
function Bank.Held()
    local out = {}
    local bags = Bank.BankBags()
    state.bags = bags
    for _, bag in ipairs(bags) do
        local n = NumSlots(bag)
        for slot = 1, n do
            local info = ns.Call({ "C_Container.GetContainerItemInfo" }, bag, slot)
            if type(info) == "table" and tonumber(info.itemID) then
                out[#out + 1] = {
                    bag = bag, slot = slot, itemID = tonumber(info.itemID),
                    count = tonumber(info.stackCount) or 1,
                    link = info.hyperlink, bound = info.isBound == true,
                }
            end
        end
    end
    return out
end

--- Carried units of one item id in the BANK (the "what remains" half).
function Bank.Carried(itemID)
    local id, total = tonumber(itemID), 0
    if not id then return 0 end
    for _, s in ipairs(Bank.Held()) do
        if s.itemID == id then total = total + s.count end
    end
    return total
end

-- ------------------------------------------------------------------- strings

--- A string the client says is safe to read. 16001 can hand back SECRET strings
--- (a guarded name), and printing/concatenating one throws -- so a secret answers
--- nil and the caller falls back to "item <id>", never to tostring(secret).
local function Plain(s)
    if type(s) ~= "string" or s == "" then return nil end
    local issecret = rawget(_G, "issecretvalue")
    if type(issecret) == "function" then
        local ok, secret = pcall(issecret, s)
        if ok and secret then return nil end
    end
    return s
end

--- The item's name, or "item <id>" while the client's cache is cold. Read
--- through ns.Call ONLY (there is no bare GetItemInfo on 16001), and never a
--- fabricated name: unknown is a fact the row states.
local function ItemName(itemID, link)
    local id = tonumber(itemID)
    if not id then return "item ?" end
    local ci = rawget(_G, "C_Item")
    if type(ci) == "table" and type(ci.GetItemNameByID) == "function" then
        local name = Plain(ns.Call({ "C_Item.GetItemNameByID" }, id))
        if name then return name end
    end
    if type(link) == "string" then
        local name = Plain(link:match("%[(.-)%]"))
        if name then return name end
    end
    if type(ci) == "table" and type(ci.GetItemInfo) == "function" then
        -- the FIRST return is the name; a cold cache answers nil here too
        local name = Plain(ns.Call({ "C_Item.GetItemInfo" }, id))
        if name then return name end
    end
    return "item " .. tostring(id)
end
Bank.ItemName = ItemName

-- ------------------------------------------------------------- the verdict

local function EntryFor(itemID, link, count, bag, slot, bound)
    local scan = ns.Scan
    local entry
    if type(scan) == "table" and type(scan.Entry) == "function" then
        local ok, e = pcall(scan.Entry, scan, itemID, link, count)
        if ok and type(e) == "table" then entry = e end
    end
    entry = entry or { itemID = itemID, link = link, count = count or 1 }
    entry.bag, entry.slot = bag, slot
    -- the CONTAINER flag is authoritative for binding (Scan:Entry can only read
    -- the item's bindType), and a bound item may never be a bank row
    if bound then entry.bound = true end
    return entry
end

--- verdict, reason for one entry, through the judge's own public reader (so the
--- switch, the bound guard and the equip floor all answer). nil when unreadable.
local function VerdictOf(entry)
    local judge = ns.Judge
    if type(judge) ~= "table" or type(judge.Verdict) ~= "function" then return nil end
    local ok, verdict, reason = pcall(judge.Verdict, judge, entry)
    if not ok then return nil end
    return verdict, reason
end

local function SetItem(itemID)
    local equip = ns.Equip
    if type(equip) ~= "table" or type(equip.IsSetItem) ~= "function" then return false end
    local ok, yes = pcall(equip.IsSetItem, itemID)
    return ok and yes == true
end

--- The judged rows, FRESH (a scan per draw, the same shape UI/Vendor.lua uses):
--- a saved override fires no BAG_UPDATE, so a cached pass would keep drawing a
--- row the player just reclassified. `Judge.last` is only the fallback for a
--- judge that cannot rescan. NEVER a bank ledger of our own.
local function JudgeRows()
    local judge = ns.Judge
    if type(judge) ~= "table" then return {} end
    if type(judge.Verdicts) == "function" then
        local ok, fresh = pcall(judge.Verdicts, judge)
        if ok and type(fresh) == "table" then return fresh end
    end
    local last = rawget(judge, "last")
    local rows = type(last) == "table" and last.rows or nil
    return type(rows) == "table" and rows or {}
end

local function AddGroup(out, byID, group)
    local held = byID[group.itemID]
    if held then
        held.stacks = held.stacks + group.stacks
        held.total = held.total + group.total
        return
    end
    byID[group.itemID] = group
    out[#out + 1] = group
end

--- The toon being played, as the client spells it (empty when it will not say).
--- QM-236: the demand reader is asked to leave THIS toon out -- its own STOCK
--- floor is not "another toon's" demand.
local function Me()
    local fn = ns.PlayerName
    if type(fn) ~= "function" then return "" end
    local ok, name = pcall(fn)
    if ok and type(name) == "string" then return name end
    return ""
end

--- The verdict gates (bound / conjured / quest / equipment set / override) as
--- Judge answers them for the bank alt's own mail pass. nil = the item may be
--- offered; a word = WHY it may not. One rule, no copy: QM-236's pin 6.
local function SkipGate(row)
    local judge = ns.Judge
    local gate = type(judge) == "table" and judge.SkipReason or nil
    if type(gate) ~= "function" then return nil end
    local ok, why = pcall(gate, row)
    if not ok then return nil end
    return why
end

--- itemID -> { need, reason, toon, toons }: how far short every OTHER toon is,
--- from the ONE reader the BUY list and Judge:BankDemand already use (QM-199).
--- `gap` is already "his floor minus what he holds", so nothing is re-derived
--- here. A pair the reader could not answer for (Syndicator absent/throwing) is
--- simply absent -- unsure is NEVER "0 short" (the QM-196 rule).
local function DemandNeeds()
    local need = {}
    local judge = ns.Judge
    if type(judge) ~= "table" or type(judge.Demand) ~= "function" then return need end
    local ok, got = pcall(judge.Demand, nil, Me())
    if not ok or type(got) ~= "table"
        or type(got.order) ~= "table" or type(got.byItem) ~= "table" then return need end
    for _, id in ipairs(got.order) do
        local list = got.byItem[id]
        local units, first, toons = 0, nil, 0
        for _, d in ipairs(type(list) == "table" and list or {}) do
            local gap = tonumber(type(d) == "table" and d.gap or nil)
            if gap and gap > 0 then
                units = units + math.floor(gap)
                toons = toons + 1
                first = first or d
            end
        end
        if units > 0 and type(first) == "table" and tonumber(id) then
            -- the sentence is Judge.Demand's own (CapWord): the demand row and
            -- this one can never spell the same gap two ways.
            local reason = tostring(first.reason or "")
            if toons > 1 then reason = reason .. (" (+%d more)"):format(toons - 1) end
            need[tonumber(id)] = { need = units, reason = reason,
                toon = first.toon, toons = toons }
        end
    end
    return need
end

--- Units of one item in THIS toon's bags, read through the scanner's own reader
--- (never a second container walk): what BankDemand is about to mail.
local function BagsHolding(itemID)
    local scan = ns.Scan
    if type(scan) ~= "table" or type(scan.Carried) ~= "function" then return 0 end
    local ok, n = pcall(scan.Carried, scan, itemID)
    if not ok then return 0 end
    return math.floor(tonumber(n) or 0)
end

--- QM-236: TAKE OUT -- one row per item the bank holds AND another toon is short
--- of. `held` is the bank read Collect already paid for (one walk per draw).
--- The take is min(bank units, gap - units already in this toon's bags);
--- 0 is not a row. Membership is the demand plus Judge.SkipReason -- the same
--- gates RETRIEVE answers to.
local function CollectTake(held)
    local take = {}
    if not BankOn() then return take end
    local need = DemandNeeds()
    local groups, byID = {}, {}
    for _, s in ipairs(type(held) == "table" and held or {}) do
        local g = byID[s.itemID]
        if not g then
            g = { itemID = s.itemID, stacks = 0, total = 0,
                bag = s.bag, slot = s.slot, link = s.link, bound = s.bound == true }
            byID[s.itemID] = g
            groups[#groups + 1] = g
        end
        g.stacks = g.stacks + 1
        g.total = g.total + s.count
        if s.bound then g.bound = true end
    end
    for _, g in ipairs(groups) do
        local want = need[g.itemID]
        local takeUnits = 0
        if want then
            takeUnits = math.min(g.total, math.max(0, want.need - BagsHolding(g.itemID)))
        end
        if takeUnits > 0 then
            local entry = EntryFor(g.itemID, g.link, g.total, g.bag, g.slot, g.bound)
            local verdict, reason = VerdictOf(entry)
            local gate = SkipGate({
                verdict = verdict, reason = reason, entry = entry,
                questItem = (verdict == "keep" and reason == "Quest item") or nil,
            })
            if not gate then
                take[#take + 1] = {
                    itemID = g.itemID, entry = entry, kind = "takeout",
                    name = ItemName(g.itemID, g.link),
                    reason = want.reason or reason or "",
                    stacks = g.stacks, total = g.total,
                    bank = g.total, need = want.need, take = takeUnits,
                    toon = want.toon, bag = g.bag, slot = g.slot,
                }
            end
        end
    end
    table.sort(take, function(a, b)
        local an, bn = tostring(a.name):lower(), tostring(b.name):lower()
        if an ~= bn then return an < bn end
        return a.itemID < b.itemID
    end)
    return take
end

--- STORE, RETRIEVE -- the piles, named by DIRECTION. STORE first (what goes in),
--- then RETRIEVE (what comes out). QM-237: RETRIEVE carries the DEMAND rows and
--- nothing else -- one exact take per click, for an item another toon is short
--- of. The staged kind (bank stock the player judged `bank`) is gone with the
--- container read that fed it: the bank window is open beside the panel, so a
--- list of what is IN it told the player nothing, and the one case it served
--- (pull a stack for a non-demanded item) is two clicks in the bank frame. An
--- empty RETRIEVE is not drawn at all (Draw hides the section), so a panel with
--- nobody short reads as STORE alone. `held` is read ONCE and handed to the
--- demand pass, so a draw costs one container walk.
function Bank.Collect()
    local store = {}
    if not BankOn() then return store, {} end
    local byStore = {}
    for _, r in ipairs(JudgeRows()) do
        local e = type(r) == "table" and type(r.entry) == "table" and r.entry or nil
        if e and r.verdict == "bank" and not r.questItem and tonumber(e.itemID)
            and not SetItem(e.itemID) then
            AddGroup(store, byStore, {
                itemID = tonumber(e.itemID), entry = e, kind = "store",
                name = ItemName(e.itemID, e.link), reason = r.reason,
                stacks = 1, total = tonumber(e.count) or 1,
                bag = e.bag, slot = e.slot,
            })
        end
    end
    local function byName(a, b)
        local an, bn = tostring(a.name):lower(), tostring(b.name):lower()
        if an ~= bn then return an < bn end
        return a.itemID < b.itemID
    end
    table.sort(store, byName)
    local held = Bank.Held()
    return store, CollectTake(held)
end

-- ------------------------------------------------------------------ the frame

local frame, scroll, content, titleFS, subFS, hintFS
local storeHead, retrHead, storeEmpty
local pool = {}                -- row buttons, reused
local panelH = 240
local refreshQueued, cacheQueued = false, false

--- QM-127: a row's geometry, applied on EVERY call (the pool outlives a
--- uiScale change). Two-line block hanging from the row's TOP, icon and its
--- quality border centred on the NAME line. The NAME line carries the count
--- (dim suffix) -- this panel has no money column, so the label keeps the width.
local function LayoutRow(row)
    local rowH, labelBox, lineGap, hintBox, topPad = RowBox()
    row:SetSize(ListW(), rowH)
    local nameY = rowH / 2 - topPad - labelBox / 2
    row.iconBorder:ClearAllPoints()
    row.iconBorder:SetPoint("LEFT", row, "LEFT", PAD - 2, nameY)
    row.icon:ClearAllPoints()
    row.icon:SetPoint("LEFT", row, "LEFT", PAD - 1, nameY)
    row.label:ClearAllPoints()
    row.label:SetPoint("TOPLEFT", row, "TOPLEFT", 33, -topPad)
    row.label:SetPoint("RIGHT", row, "RIGHT", -2, 0)
    row.hint:ClearAllPoints()
    row.hint:SetPoint("TOPLEFT", row.label, "BOTTOMLEFT", 0, -lineGap)
    row.hint:SetPoint("RIGHT", row, "RIGHT", -2, 0)
    return row
end

local function Build()
    if frame then return frame end
    frame = CreateFrame("Frame", "FacteurBankPanel", UIParent)
    frame:SetSize(PANEL_W, panelH)
    frame:SetFrameStrata("DIALOG")
    frame:SetToplevel(true)
    frame:SetClampedToScreen(true)
    frame:EnableMouse(true)
    -- The player can park the panel (the vendor panel's drag); a parked spot
    -- survives the session and Place() stops auto-anchoring once dragged.
    frame:SetMovable(true)
    frame:RegisterForDrag("LeftButton")
    frame:SetScript("OnDragStart", function(this)
        state.moved = true
        this:StartMoving()
    end)
    frame:SetScript("OnDragStop", function(this)
        this:StopMovingOrSizing()
    end)
    frame:SetScript("OnHide", function() state.shown = false end)
    -- QM-243: the panel fades with the window -- ONE value (ns.Fade), so a panel
    -- standing beside a 60 % window can never draw at 100 %.
    if ns.Fade and type(ns.Fade.Watch) == "function" then ns.Fade.Watch(frame) end

    -- A dedicated header hit-area, so dragging by the title band works even
    -- where row content sits below.
    local hdr = CreateFrame("Frame", nil, frame)
    hdr:SetFrameLevel(frame:GetFrameLevel() + 10)
    hdr:SetPoint("TOPLEFT", frame, "TOPLEFT", 0, 0)
    hdr:SetPoint("TOPRIGHT", frame, "TOPRIGHT", 0, 0)
    hdr:SetPoint("BOTTOMLEFT", frame, "TOPLEFT", 0, -HEAD_H)
    hdr:EnableMouse(true)
    hdr:RegisterForDrag("LeftButton")
    hdr:SetScript("OnDragStart", function()
        state.moved = true
        frame:StartMoving()
    end)
    hdr:SetScript("OnDragStop", function() frame:StopMovingOrSizing() end)

    if ns.Skin then
        ns.Skin.Ground(frame, nil, C.bg)
        ns.Skin.HeaderBar(frame, HEAD_H)
        ns.Skin.AccentRule(frame, HEAD_H)
        ns.Skin.FooterBar(frame, FOOT_H)
    end

    titleFS = FS(frame, "GameFontNormalSmall", "header")
    titleFS:SetPoint("TOPLEFT", frame, "TOPLEFT", PAD, -10)
    titleFS:SetWordWrap(false)
    titleFS:SetNonSpaceWrap(false)
    ns.PaintText(titleFS, C.text)
    titleFS:SetText("BANK")

    subFS = FS(frame, "GameFontNormalSmall", "meta")
    -- TOPRIGHT names the box's top edge: RIGHT alone would anchor the vertical
    -- MIDDLE of the frame (QM-127's lesson on the vendor panel).
    subFS:SetPoint("TOPRIGHT", frame, "TOPRIGHT", -PAD, -10)
    subFS:SetWordWrap(false)
    subFS:SetNonSpaceWrap(false)
    ns.PaintText(subFS, C.textMuted)

    scroll = CreateFrame("ScrollFrame", "FacteurBankScroll", frame)
    scroll:SetPoint("TOPLEFT", frame, "TOPLEFT", EDGE, -(HEAD_H + EDGE))
    scroll:SetPoint("BOTTOMRIGHT", frame, "BOTTOMRIGHT", -EDGE, FOOT_H + EDGE)
    scroll:EnableMouseWheel(true)
    scroll:SetScript("OnMouseWheel", function(self, delta)
        local view = self:GetHeight() or 0
        local range = (self:GetVerticalScrollRange() or 0)
        local rowH = RowBox()
        local at = (self:GetVerticalScroll() or 0) - (delta or 0) * (rowH + ROW_GAP) * 2
        if at < 0 then at = 0 end
        if range > 0 and at > range then at = range end
        if view <= 0 and range <= 0 then at = 0 end
        self:SetVerticalScroll(at)
    end)

    content = CreateFrame("Frame", "FacteurBankContent", scroll)
    -- QM-078: the padding is the POSITION here, on all four sides; the rows then
    -- anchor at this frame's own top-left with 0, so the inset has one home.
    content:SetPoint("TOPLEFT", scroll, "TOPLEFT", PAD, -PAD)
    content:SetSize(ListW(), 1)
    scroll:SetScrollChild(content)

    local function GroupHead(y, label)
        local fs = FS(content, "GameFontNormalSmall", "header")
        fs:SetPoint("TOPLEFT", content, "TOPLEFT", 0, -y)
        fs:SetWidth(ListW())
        fs:SetJustifyH("LEFT")
        fs:SetWordWrap(false)
        fs:SetNonSpaceWrap(false)
        ns.PaintText(fs, C.textDim)
        fs:SetText(label)
        return fs
    end
    storeHead = GroupHead(0, "STORE")
    retrHead = GroupHead(0, "RETRIEVE")

    local function GroupEmpty(label)
        local fs = FS(content, "GameFontNormalSmall", "meta")
        fs:SetPoint("TOPLEFT", content, "TOPLEFT", 0, 0)
        fs:SetWidth(ListW())
        fs:SetJustifyH("LEFT")
        fs:SetWordWrap(true)
        fs:SetNonSpaceWrap(false)
        ns.PaintText(fs, C.textMuted)
        fs:SetText(label)
        fs:Hide()
        return fs
    end
    storeEmpty = GroupEmpty("Nothing in your bags is judged for the bank.")

    hintFS = FS(frame, "GameFontNormalSmall", "meta")
    hintFS:SetPoint("BOTTOMLEFT", frame, "BOTTOMLEFT", EDGE + PAD, 7)
    hintFS:SetPoint("RIGHT", frame, "RIGHT", -(EDGE + PAD), 0)
    hintFS:SetWordWrap(false)
    hintFS:SetNonSpaceWrap(false)
    ns.PaintText(hintFS, C.textMuted)
    hintFS:SetText("Click a row to move it - right-click keeps it")
    return frame
end

--- One reusable row: 16px icon (quality border) | name xTOTAL | reason line.
local function RowAt(i)
    local row = pool[i]
    if row then return row end
    row = CreateFrame("Button", nil, content)
    -- The client only delivers an OnClick for a button registered here.
    row:RegisterForClicks("LeftButtonUp", "RightButtonUp")

    local hl = row:CreateTexture(nil, "HIGHLIGHT")
    hl:SetTexture(WHITE8X8)
    ns.PaintTex(hl, C.hover)
    hl:SetAllPoints(row)

    row.iconBorder = Solid(row, "BORDER", 0, { 1, 1, 1, 1 })
    row.iconBorder:SetSize(18, 18)

    row.icon = row:CreateTexture(nil, "ARTWORK")
    row.icon:SetSize(16, 16)
    row.icon:SetTexCoord(0.07, 0.93, 0.07, 0.93)

    row.label = FS(row, "GameFontNormalSmall", "body")
    row.label:SetJustifyH("LEFT")
    row.label:SetWordWrap(false)
    row.label:SetNonSpaceWrap(false)
    ns.PaintText(row.label, C.text)

    row.hint = FS(row, "GameFontNormalSmall", "meta")
    row.hint:SetJustifyH("LEFT")
    row.hint:SetWordWrap(false)
    row.hint:SetNonSpaceWrap(false)
    ns.PaintText(row.hint, C.textMuted)

    row:SetScript("OnEnter", function(self)
        local e = rawget(self, "__entry")
        if type(e) ~= "table" or not GameTooltip then return end
        GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
        if type(e.link) == "string" then
            GameTooltip:SetHyperlink(e.link)
        else
            GameTooltip:AddLine(tostring(rawget(self, "__itemName") or "?"), 1, 1, 1)
        end
        local dir = rawget(self, "__direction")
        local what
        if dir == "takeout" then
            what = ("Click: take %s out to your bags for %s"):format(
                tostring(rawget(self, "__take") or "?"),
                tostring(rawget(self, "__toon") or "another toon"))
        else
            what = "Click: put one stack in the bank"
        end
        GameTooltip:AddLine(what, ns.Shade(C.textDim))
        GameTooltip:AddLine("Right-click: keep it (stop offering it here)",
            ns.Shade(C.textDim))
        GameTooltip:AddLine("One transaction per click - nothing moves on its own",
            ns.Shade(C.textMuted))
        GameTooltip:Show()
    end)
    row:SetScript("OnLeave", function()
        if GameTooltip then GameTooltip:Hide() end
    end)
    row:SetScript("OnMouseDown", function()
        -- Diagnostic: fires before any game logic, so a dead click is visible in
        -- /fac debug even if OnClick itself never runs.
        state.clicks = (state.clicks or 0) + 1
    end)
    row:SetScript("OnClick", function(self, button)
        if button == "RightButton" then return Bank:KeepRow(self) end
        -- QM-236: the demand verb. Its own click path (one exact take), never a
        -- branch inside the stack mover.
        if rawget(self, "__direction") == "takeout" then return Bank:TakeOut(self) end
        return Bank:MoveRow(self)
    end)

    pool[i] = row
    return row
end

local function QualityColor(quality)
    local q = tonumber(quality)
    if q == 2 then return { 0.118, 1.000, 0.000 } end
    if q == 3 then return { 0.000, 0.439, 0.867 } end
    if q == 4 then return { 0.639, 0.208, 0.933 } end
    if q == 5 then return { 1.000, 0.502, 0.000 } end
    return nil
end

-- ---------------------------------------------------------------- placement

local function Rect(f)
    if type(f) ~= "table" then return nil end
    local l = type(f.GetLeft) == "function" and f:GetLeft() or nil
    local b = type(f.GetBottom) == "function" and f:GetBottom() or nil
    local w = type(f.GetWidth) == "function" and f:GetWidth() or nil
    local h = type(f.GetHeight) == "function" and f:GetHeight() or nil
    if type(l) ~= "number" or type(b) ~= "number"
        or type(w) ~= "number" or type(h) ~= "number" then return nil end
    -- a frame the client has not laid out yet answers 0x0, exactly like nil
    if w <= 0 or h <= 0 then return nil end
    return { frame = f, left = l, bottom = b, width = w, height = h,
        right = l + w, top = b + h }
end

local function Overlaps(a, b)
    if not a or not b then return false end
    return a.left < b.right and b.left < a.right
        and a.bottom < b.top and b.bottom < a.top
end

local function ScreenRect()
    return Rect(rawget(_G, "UIParent"))
end

--- Where the panel goes, right now: beside the bank window the player sees --
--- right if there is room, else left, never on top of /fac when the other side
--- is free. Idempotent and cheap; Draw() calls it and so does the re-place.
local function PlaceNow()
    if not frame then return nil end
    if state.moved then
        state.anchored = "player"
        return state.side
    end
    frame:ClearAllPoints()
    local win, name = ShownWindow()
    state.frameName = name
    local m = Rect(win)
    local screen = ScreenRect()
    if not m or not screen then
        -- No bank rectangle to read yet (a reskin mid-layout, or a client that
        -- has not placed it): park at the right edge and re-place shortly.
        frame:SetPoint("TOPRIGHT", UIParent, "TOPRIGHT", -4, -140)
        state.side = "RIGHT"
        state.anchored = "screen"
        return state.side
    end
    local function fits(side)
        local left
        if side == "RIGHT" then left = m.right + GAP else left = m.left - GAP - PANEL_W end
        return left >= screen.left + 2 and left + PANEL_W <= screen.right - 2
    end
    local function rect(side)
        local left
        if side == "RIGHT" then left = m.right + GAP else left = m.left - GAP - PANEL_W end
        local bottom = m.top - panelH
        return { left = left, bottom = bottom, width = PANEL_W, height = panelH,
            right = left + PANEL_W, top = bottom + panelH }
    end
    local side = fits("RIGHT") and "RIGHT" or (fits("LEFT") and "LEFT" or "RIGHT")
    local other = (side == "RIGHT") and "LEFT" or "RIGHT"
    local mainFrame = rawget(_G, "FacteurFrame")
    local main = nil
    if mainFrame and (type(mainFrame.IsShown) ~= "function" or mainFrame:IsShown()) then
        main = Rect(mainFrame)
    end
    if main and Overlaps(rect(side), main)
        and fits(other) and not Overlaps(rect(other), main) then
        side = other
    end
    frame:ClearAllPoints()
    if side == "RIGHT" then
        frame:SetPoint("TOPLEFT", m.frame, "TOPRIGHT", GAP, 0)
    else
        frame:SetPoint("TOPRIGHT", m.frame, "TOPLEFT", -GAP, 0)
    end
    frame:SetClampedToScreen(true)
    state.side = side
    state.anchored = "bank"
    return side
end

--- Place the panel and re-place twice on a short timer, because BANKFRAME_OPENED
--- can beat the client's layout of the bank window (the QM-024 lesson, one window
--- over). Bounded on purpose: no OnUpdate poll, two attempts and it settles.
function Bank.Place()
    local side = PlaceNow()
    if state.anchored == "screen" and not state.moved then
        if type(C_Timer) == "table" and type(C_Timer.After) == "function" then
            local function again()
                if frame and frame:IsShown() and state.anchored == "screen" then
                    PlaceNow()
                end
            end
            C_Timer.After(PLACE_DELAY, again)
            C_Timer.After(PLACE_DELAY * 4, again)
        end
    end
    return side
end

-- ---------------------------------------------------------------- the drawing

--- Re-scan, then draw. Display + click only: nothing here reads or writes
--- another addon, and nothing here moves an item.
function Bank.Draw()
    if not BankOn() then return 0 end
    Build()
    local store, retrieve = Bank.Collect()
    state.store, state.retrieve = store, retrieve
    -- QM-237: RETRIEVE is the demand rows and nothing else, so this is the same
    -- list -- kept as its own state because /fac debug names it the take.
    local demand, units = {}, 0
    for _, d in ipairs(retrieve) do
        if d.kind == "takeout" then
            demand[#demand + 1] = d
            units = units + (tonumber(d.take) or 0)
        end
    end
    state.take, state.takeUnits = demand, units
    local rows = {}
    for _, g in ipairs(store) do rows[#rows + 1] = g end
    for _, g in ipairs(retrieve) do rows[#rows + 1] = g end
    state.rows = rows

    local rowH = RowBox()
    local idx, y = 0, 0
    local function DrawGroup(head, label, empty, list, emptyText)
        head:ClearAllPoints()
        head:SetPoint("TOPLEFT", content, "TOPLEFT", 0, -y)
        head:SetText(("%s (%d)"):format(label, #list))
        head:Show()
        y = y + GROUP_HEAD
        if #list == 0 then
            if not empty then return end   -- QM-237: no placeholder, no header
            empty:ClearAllPoints()
            empty:SetPoint("TOPLEFT", content, "TOPLEFT", 0, -y)
            empty:SetText(emptyText)
            empty:Show()
            y = y + GROUP_EMPTY
            return
        end
        if empty then empty:Hide() end
        for _, d in ipairs(list) do
            idx = idx + 1
            local row = RowAt(idx)
            LayoutRow(row)
            row:ClearAllPoints()
            row:SetPoint("TOPLEFT", content, "TOPLEFT", 0, -y)
            row:Show()
            -- the strict stub never re-shows a hidden parent's children
            row.icon:Show()
            row.iconBorder:Show()
            row.label:Show()
            row.hint:Show()
            row.__itemID = d.itemID
            row.__entry = d.entry
            row.__itemName = d.name
            -- NOT __kind / __name: the widget stub (and the client's own frame
            -- bookkeeping) reads those, so a row field must not shadow them.
            row.__direction = d.kind
            local q = QualityColor(type(d.entry) == "table" and d.entry.quality)
            row.iconBorder:SetVertexColor(q and q[1] or 1, q and q[2] or 1, q and q[3] or 1,
                q and 1 or 0.18)
            local icon = type(d.entry) == "table" and d.entry.icon or nil
            if type(icon) == "string" and icon ~= "" then
                row.icon:SetTexture(icon)
            else
                row.icon:SetTexture(tonumber(icon) or 134400)
            end
            local count = (d.total > 1) and (" " .. COUNT_HEX .. "x" .. d.total .. "|r") or ""
            if d.kind == "takeout" then
                -- QM-236: the demand row -- `Name . TAKE <n>` and the bank units,
                -- the need and the demand's own sentence underneath.
                row.label:SetText(tostring(d.name) .. " \194\183 TAKE " .. tostring(d.take))
                row.hint:SetText(("bank %d \194\183 need %d \194\183 %s"):format(
                    tonumber(d.bank) or 0, tonumber(d.need) or 0,
                    tostring(d.reason or "")))
                row.__take = tonumber(d.take)
                row.__toon = d.toon
            else
                row.label:SetText(tostring(d.name) .. count)
                local stacks = (d.stacks > 1)
                    and (("%d in %d stacks"):format(d.total, d.stacks)) or "1 stack"
                row.hint:SetText(stacks .. " \194\183 " .. tostring(d.reason or ""))
                row.__take, row.__toon = nil, nil
            end
            if ns.Skin and type(ns.Skin.RowStripe) == "function" then
                ns.Skin.RowStripe(row, idx)
            end
            y = y + rowH + ROW_GAP
        end
    end
    DrawGroup(storeHead, "STORE", storeEmpty, store, "Nothing in your bags is judged for the bank.")
    -- QM-237: RETRIEVE is drawn ONLY when it has a row -- no `RETRIEVE (0)`
    -- header and no placeholder row -- so a panel with nobody short reads as
    -- STORE alone. The text is CLEARED as well as hidden: a hidden FontString
    -- that still carried "RETRIEVE (0)" would read as a section to anything
    -- that scrapes text.
    if #retrieve > 0 then
        y = y + GROUP_GAP
        DrawGroup(retrHead, "RETRIEVE", nil, retrieve, nil)
    else
        retrHead:SetText("")
        retrHead:Hide()
    end
    for i = idx + 1, #pool do pool[i]:Hide() end

    -- The window height carries the pads: content's footprint is PAD + blocks +
    -- PAD, and LIST_MAX still caps the visible window.
    local blocks = (y > 0) and (y - ROW_GAP) or 0
    local viewH = math.max(math.min(math.max(blocks, rowH), LIST_MAX), rowH)
    content:SetHeight(math.max(blocks + PAD, 1))
    panelH = HEAD_H + FOOT_H + 2 * EDGE + 2 * PAD + viewH
    frame:SetHeight(panelH)

    if #retrieve > 0 then
        subFS:SetText(("%d store \194\183 %d retrieve"):format(#store, #retrieve))
    elseif #store > 0 then
        subFS:SetText(("%d store"):format(#store))
    else
        subFS:SetText("0 items")
    end
    Bank.Place()
    return #rows
end
Bank.Refresh = Bank.Draw

--- BAG_UPDATE fires in bursts while moving; collapse them into one redraw.
function Bank.QueueRefresh()
    if refreshQueued or not frame or not frame:IsShown() then return end
    refreshQueued = true
    if type(C_Timer) == "table" and type(C_Timer.After) == "function" then
        C_Timer.After(QUEUE_DELAY, function()
            refreshQueued = false
            if frame and frame:IsShown() then Bank.Draw() end
        end)
    else
        refreshQueued = false
        Bank.Draw()
    end
end

-- -------------------------------------------------------- the click (ONE move)

--- The first slot in `bags` that still holds `itemID`: bag, slot, count, link,
--- bound. Read fresh on every call -- the row's own slot is a snapshot.
local function FindSlot(bags, itemID)
    local id = tonumber(itemID)
    if not id then return nil end
    for _, bag in ipairs(bags) do
        for slot = 1, NumSlots(bag) do
            local info = ns.Call({ "C_Container.GetContainerItemInfo" }, bag, slot)
            if type(info) == "table" and tonumber(info.itemID) == id then
                return bag, slot, tonumber(info.stackCount) or 1, info.hyperlink,
                    info.isBound == true
            end
        end
    end
    return nil
end

--- The first slot in `bags` with nothing in it (the source's own slot excluded).
local function FirstFree(bags, skipBag, skipSlot)
    for _, bag in ipairs(bags) do
        for slot = 1, NumSlots(bag) do
            if not (bag == skipBag and slot == skipSlot) then
                local info = ns.Call({ "C_Container.GetContainerItemInfo" }, bag, slot)
                if not (type(info) == "table" and tonumber(info.itemID)) then
                    return bag, slot
                end
            end
        end
    end
    return nil
end

--- The verdict gates Judge answers with (Judge.SkipReason), spelled as the line a
--- refusal prints. QM-236: the panel never decides WHICH gate fired -- it asks.
local GATE_WORD = {
    equip = "it is in an equipment set",
    conjured = "it is conjured",
    bound = "it is soulbound",
    quest = "it is a quest item",
    override = "you set it to keep",
}

--- A refusal prints its OWN gate: one generic "can't" is indistinguishable
--- from a bug, and the three fixes differ.
local function Refuse(why)
    state.lastBlock = tostring(why)
    ns.Print("bank: " .. tostring(why) .. ".")
    return false
end

--- ONE stack, ONE transaction, bags -> bank. Two client calls, adjacent, no loop,
--- no timer, and every gate re-asked right before them.
---
--- QM-237: this is the only stack move the panel has left. The bank -> bags
--- direction belongs to the demand row (Bank:TakeOut) -- only somebody else's
--- shortfall justifies a withdrawal, and the bank frame itself is where the
--- player pulls a stack out for anything nobody is short of.
function Bank:MoveRow(row)
    local itemID = type(row) == "table" and tonumber(rawget(row, "__itemID")) or nil
    if not itemID then return Refuse("the row lost its item") end
    if not BankOn() then return Refuse("the bank category is off") end
    if InCombat() then return Refuse("not while in combat") end
    local _, frameName = ShownWindow()
    if not frameName then return Refuse("the bank is not open") end
    if ns.Call({ "GetCursorInfo" }) then
        return Refuse("your cursor is holding something - put it down first")
    end
    local scan = ns.Scan
    local bagBags = (type(scan) == "table" and type(scan.BAGS) == "table") and scan.BAGS or { 0 }
    local srcBag, srcSlot, count, link, bound = FindSlot(bagBags, itemID)
    if not srcBag then return Refuse("that stack is no longer in your bags") end
    local entry = EntryFor(itemID, link, count, srcBag, srcSlot, bound)
    if VerdictOf(entry) ~= "bank" then
        return Refuse("it is no longer judged for the bank")
    end
    local dstBag, dstSlot = FirstFree(Bank.BankBags(), srcBag, srcSlot)
    if not dstBag then return Refuse("no free bank slot") end
    -- Both ends are re-read IMMEDIATELY before the calls: a stack that moved, a
    -- destination that was taken, or a client that disagrees stops the click.
    local srcInfo = ns.Call({ "C_Container.GetContainerItemInfo" }, srcBag, srcSlot)
    if type(srcInfo) ~= "table" or tonumber(srcInfo.itemID) ~= itemID then
        return Refuse("that stack moved before the click")
    end
    local dstInfo = ns.Call({ "C_Container.GetContainerItemInfo" }, dstBag, dstSlot)
    if type(dstInfo) == "table" and tonumber(dstInfo.itemID) then
        return Refuse("the destination slot was taken")
    end
    local moved = tonumber(srcInfo.stackCount) or count or 1
    local okPick, pickErr = ns.PCall({ "C_Container.PickupContainerItem" }, srcBag, srcSlot)
    if not okPick then
        return Refuse("the client refused the pickup: " .. tostring(pickErr))
    end
    local okDrop, dropErr = ns.PCall({ "C_Container.PickupContainerItem" }, dstBag, dstSlot)
    if not okDrop then
        -- NO third call: the stack sits on the cursor and the PLAYER puts it
        -- down. Saying so is the honest report; a silent fail is not.
        state.lastBlock = "the drop was refused"
        ns.Print("bank: the drop was refused (" .. tostring(dropErr)
            .. ") - the stack is on your cursor.")
        Bank.Draw()
        return false
    end
    local name = ItemName(itemID, link)
    local left
    local okCarried, carried = pcall(scan.Carried, scan, itemID)
    left = (okCarried and tonumber(carried)) or 0
    state.lastMove = {
        kind = "store", itemID = itemID, name = name, count = moved,
        bag = srcBag, slot = srcSlot, toBag = dstBag, toSlot = dstSlot,
        side = "bank", left = left, at = ns.Now(),
    }
    state.movedStacks = (state.movedStacks or 0) + 1
    state.lastBlock = nil
    local tail
    if left > 0 then
        tail = ("%d still in your bags"):format(left)
    else
        tail = "nothing left in your bags"
    end
    ns.Print(("bank: moved %s x%d to the bank (%s)"):format(name, moved, tail))
    -- A move fires BAG_UPDATE on the client; draw now as well so the row can
    -- never keep contradicting the bags (the KeepRow rule, one verb over).
    Bank.Draw()
    return true
end

--- QM-236: ONE click, ONE transaction, the EXACT take. The amount is re-derived
--- here -- the same reader (Judge.Demand) and the same subtraction
--- (ns.Scan:Carried) the row was drawn from -- so a second click cannot withdraw
--- twice: the units are already in the bags, the take reads 0, and the click
--- refuses with the gate that says so.
---
--- A stack BIGGER than the take is SPLIT (C_Container.SplitContainerItem leaves
--- the take on the cursor) and dropped; a stack the take covers whole is picked
--- up and dropped. Two client calls either way, adjacent, never a third, never a
--- loop -- and every gate re-asked right before them.
function Bank:TakeOut(row)
    local itemID = type(row) == "table" and tonumber(rawget(row, "__itemID")) or nil
    if not itemID then return Refuse("the row lost its item") end
    if not BankOn() then return Refuse("the bank category is off") end
    if InCombat() then return Refuse("not while in combat") end
    local _, frameName = ShownWindow()
    if not frameName then return Refuse("the bank is not open") end
    if ns.Call({ "GetCursorInfo" }) then
        return Refuse("your cursor is holding something - put it down first")
    end
    local want = DemandNeeds()[itemID]
    if not want then return Refuse("nobody needs it any more") end
    -- One bank walk answers both questions: how much is there, and where is the
    -- stack the take comes off.
    local bankUnits, srcBag, srcSlot, count, link, bound = 0, nil, nil, nil, nil, nil
    for _, s in ipairs(Bank.Held()) do
        if s.itemID == itemID then
            bankUnits = bankUnits + s.count
            if not srcBag then
                srcBag, srcSlot, count, link, bound = s.bag, s.slot, s.count, s.link, s.bound
            end
        end
    end
    if not srcBag then return Refuse("that stack is no longer in the bank") end
    if bankUnits <= 0 then return Refuse("the bank has none of it left") end
    local short = math.max(0, want.need - BagsHolding(itemID))
    if short <= 0 then
        return Refuse("your bags already hold what another toon needs")
    end
    local entry = EntryFor(itemID, link, count, srcBag, srcSlot, bound)
    local verdict, reason = VerdictOf(entry)
    local gate = SkipGate({
        verdict = verdict, reason = reason, entry = entry,
        questItem = (verdict == "keep" and reason == "Quest item") or nil,
    })
    if gate then return Refuse(GATE_WORD[gate] or "the judge will not route it") end
    local scan = ns.Scan
    local bagBags = (type(scan) == "table" and type(scan.BAGS) == "table") and scan.BAGS or { 0 }
    local dstBag, dstSlot = FirstFree(bagBags, srcBag, srcSlot)
    if not dstBag then return Refuse("your bags are full - no slot for the take") end
    -- Both ends are re-read IMMEDIATELY before the calls (the MoveRow rule).
    local srcInfo = ns.Call({ "C_Container.GetContainerItemInfo" }, srcBag, srcSlot)
    if type(srcInfo) ~= "table" or tonumber(srcInfo.itemID) ~= itemID then
        return Refuse("that stack moved before the click")
    end
    local dstInfo = ns.Call({ "C_Container.GetContainerItemInfo" }, dstBag, dstSlot)
    if type(dstInfo) == "table" and tonumber(dstInfo.itemID) then
        return Refuse("the destination slot was taken")
    end
    local stackUnits = tonumber(srcInfo.stackCount) or count or 1
    local takeUnits = math.min(stackUnits, short)
    if takeUnits <= 0 then return Refuse("nothing to take") end
    local okTake, takeErr
    if stackUnits > takeUnits then
        -- bigger than the take: split the take ONTO THE CURSOR, then drop it
        okTake, takeErr = ns.PCall({ "C_Container.SplitContainerItem" },
            srcBag, srcSlot, takeUnits)
    else
        okTake, takeErr = ns.PCall({ "C_Container.PickupContainerItem" }, srcBag, srcSlot)
    end
    if not okTake then
        return Refuse("the client refused the pickup: " .. tostring(takeErr))
    end
    local okDrop, dropErr = ns.PCall({ "C_Container.PickupContainerItem" }, dstBag, dstSlot)
    if not okDrop then
        -- NO third call: the take sits on the cursor and the PLAYER puts it
        -- down. Saying so is the honest report; a silent fail is not.
        state.lastBlock = "the drop was refused"
        ns.Print("bank: the drop was refused (" .. tostring(dropErr)
            .. ") - the take is on your cursor.")
        Bank.Draw()
        return false
    end
    local name = ItemName(itemID, link)
    local left = Bank.Carried(itemID)
    state.lastTake = {
        itemID = itemID, name = name, count = takeUnits,
        bag = srcBag, slot = srcSlot, toBag = dstBag, toSlot = dstSlot,
        toon = want.toon, need = want.need, left = left, at = ns.Now(),
    }
    state.takenUnits = (state.takenUnits or 0) + takeUnits
    state.lastBlock = nil
    local tail
    if left > 0 then
        tail = ("%d still in the bank"):format(left)
    else
        tail = "nothing left in the bank"
    end
    ns.Print(("bank: took %s x%d to your bags (%s)"):format(name, takeUnits, tail))
    -- A move fires BAG_UPDATE on the client; draw now too, so the row can never
    -- keep contradicting the bank (the MoveRow rule, one verb over).
    Bank.Draw()
    return true
end

--- Right-click: keep the item (the AH panel's verb). A player override is
--- SavedVariables only -- no client call -- so it works in combat too.
function Bank:KeepRow(row)
    local itemID = type(row) == "table" and tonumber(rawget(row, "__itemID")) or nil
    if not itemID then return Refuse("the row lost its item") end
    local name = rawget(row, "__itemName")
    if type(name) ~= "string" or name == "" then name = ItemName(itemID) end
    local apply = ns.ApplyVerdict
    if type(apply) ~= "function" then return Refuse("the window module is not loaded") end
    local ok, applied = pcall(apply, { itemID }, "keep", nil, name)
    if not ok or tonumber(applied) == 0 then
        return Refuse("the client refused the reclassification")
    end
    state.kept = (state.kept or 0) + 1
    state.lastKeep = { itemID = itemID, name = name, at = ns.Now() }
    state.lastBlock = nil
    Bank.Draw()
    return true
end

-- --------------------------------------------------------------- the cache

--- An item just became readable. Debounced: a burst costs one rescan. The /fac
--- window is re-scanned too, but only when its own window is up (Main.Refresh
--- owns that check), so a cold cache settles without a second bank trip.
local function CacheRun()
    cacheQueued = false
    state.cacheScans = (state.cacheScans or 0) + 1
    if frame and frame:IsShown() then Bank.Draw() end
    local Main = ns.Main
    if type(Main) == "table" and type(Main.Refresh) == "function" then Main.Refresh() end
end

function Bank.ItemLoaded(itemID, success)
    if success == false then return false end
    state.cacheHits = (state.cacheHits or 0) + 1
    if cacheQueued then return false end
    cacheQueued = true
    if type(C_Timer) == "table" and type(C_Timer.After) == "function" then
        C_Timer.After(CACHE_DELAY, CacheRun)
    else
        CacheRun()
    end
    return true
end

-- ------------------------------------------------------------------- the panel

--- BANKFRAME_OPENED: open beside the bank and fill with the two piles. Never in
--- combat (the same guard the other panels use), and never while the switch is
--- off -- not even a frame.
function Bank:Open()
    if not BankOn() then return false end
    if InCombat() then return false end
    Build()
    Bank.Draw()
    frame:Show()
    state.shown = true
    if type(C_Timer) == "table" and type(C_Timer.After) == "function" then
        C_Timer.After(0, function()
            if frame and frame:IsShown() then Bank.Place() end
        end)
    end
    return true
end

--- BANKFRAME_CLOSED: put it away. The frame is kept for the next banker.
function Bank:Close()
    state.shown = false
    if frame and frame:IsShown() then frame:Hide() end
    return true
end

--- Read-only, for /fac debug and the Diagnostics probe. Never builds, never
--- scans, never moves a counter.
function Bank.Info()
    local shownWin, frameName = ShownWindow()
    return {
        flag = BankOn(),
        shown = (frame and frame:IsShown()) and true or false,
        built = frame ~= nil,
        side = state.side,
        anchored = state.anchored,
        frameName = state.frameName or frameName,
        bankOpen = shownWin ~= nil and true or false,
        rows = #state.rows,
        store = #state.store,
        retrieve = #state.retrieve,
        -- QM-236/237: the demand pile -- how many rows it offers, how many
        -- units. RETRIEVE holds exactly these rows now.
        take = #state.take,
        takeUnits = state.takeUnits or 0,
        takeList = state.take,
        taken = state.takenUnits or 0,
        lastTake = state.lastTake,
        list = state.rows,
        bags = state.bags,
        moved = state.movedStacks or 0,
        lastMove = state.lastMove,
        kept = state.kept or 0,
        lastKeep = state.lastKeep,
        clicks = state.clicks or 0,
        lastBlock = state.lastBlock,
        cacheHits = state.cacheHits or 0,
        cacheScans = state.cacheScans or 0,
        events = state.events,
    }
end

Bank.IsShown = function() return (frame and frame:IsShown()) and true or false end

--- QM-190 probe: ONE read-only line for the Diagnostics button (buttons, never a
--- slash command). It answers the questions the gateway cannot: which bank
--- window is on screen, which containers the client's enum names, what the
--- cursor/combat/flag state is when the paste is taken. Never builds the panel.
function Bank.Probe()
    local win, frameName = ShownWindow()
    local names = {}
    for _, c in ipairs(WindowCandidates()) do names[#names + 1] = c.name end
    local parts = {}
    for _, bag in ipairs(Bank.BankBags()) do
        parts[#parts + 1] = ("%s:%d"):format(tostring(bag), NumSlots(bag))
    end
    local bagText = (#parts > 0) and table.concat(parts, ",") or "none"
    local winText = frameName
    if not winText then
        winText = (#names > 0) and ("none-shown(" .. table.concat(names, ",") .. ")") or "none"
    end
    local cursor = ns.Call({ "GetCursorInfo" })
    return ("bank probe: open=%s frame=%s bags=%s cursor=%s combat=%s flag=%s"):format(
        win and "yes" or "no", winText, bagText,
        cursor and "holding" or "free", InCombat() and "yes" or "no",
        BankOn() and "on" or "off")
end

-- The panel follows the bank window. BANKFRAME_OPENED / BANKFRAME_CLOSED are
-- the pair on this client (camelot.d.wowlua declares both; EllesmereUI's bags
-- listen to the same two); BAG_UPDATE keeps the list live while it is up and
-- ITEM_DATA_LOAD_RESULT is the cold cache filling (the QM-024 lesson).
-- Nothing at all is created at login beyond this event frame.
local boot = CreateFrame("Frame")
for _, event in ipairs({ "BANKFRAME_OPENED", "BANKFRAME_CLOSED", "BAG_UPDATE",
    "ITEM_DATA_LOAD_RESULT", "UI_SCALE_CHANGED" }) do
    local ok = pcall(boot.RegisterEvent, boot, event)
    state.events[event] = ok and true or false
end
boot:SetScript("OnEvent", function(_, event, a, b)
    if event == "BANKFRAME_OPENED" then
        Bank:Open()
        return
    end
    if event == "BANKFRAME_CLOSED" then
        Bank:Close()
        return
    end
    if event == "UI_SCALE_CHANGED" then
        if frame and frame:IsShown() then Bank.Draw() end
        return
    end
    if event == "BAG_UPDATE" then
        Bank.QueueRefresh()
        return
    end
    if event == "ITEM_DATA_LOAD_RESULT" then
        Bank.ItemLoaded(a, b)
    end
end)
