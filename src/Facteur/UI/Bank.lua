-- UI/Bank.lua
-- QM-190: the bank side panel. While the bank is open, Facteur opens a small
-- panel beside the banker's window and lists the TWO piles the BANK category
-- creates, in reading order:
--
--   STORE    -- what this toon's bags hold and the player judged `bank`
--   RETRIEVE -- what the bank holds and the player judged `bank`
--
-- One row per item (stacks grouped, like /fac), the count and the row's own
-- reason sentence. A hover shows the item; a left click moves ONE stack; a
-- right click reclassifies the item to `keep` through ns.ApplyVerdict (the AH
-- panel's verb) and redraws.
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
--   * Every gate is re-asked immediately before the calls: the switch, combat,
--     the bank window really on screen, a free cursor, the CURRENT verdict, the
--     source slot still holding the item, the destination slot still empty. A
--     refusal prints WHICH gate fired -- never a generic "can't".
--   * No second ledger. STORE is the judged rows (Judge.last / Judge:Verdicts)
--     filtered on the verdict; RETRIEVE is the bank containers read through
--     C_Container and judged through ns.Scan:Entry + Judge:Verdict, so the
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

--- STORE, RETRIEVE -- the two piles, grouped by item id. Store first: that is
--- the reading order (what to put away, then what to take back).
function Bank.Collect()
    local store, retrieve = {}, {}
    if not BankOn() then return store, retrieve end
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
    local byRetr = {}
    for _, s in ipairs(Bank.Held()) do
        local entry = EntryFor(s.itemID, s.link, s.count, s.bag, s.slot, s.bound)
        local verdict, reason = VerdictOf(entry)
        if verdict == "bank" then
            AddGroup(retrieve, byRetr, {
                itemID = s.itemID, entry = entry, kind = "retrieve",
                name = ItemName(s.itemID, s.link), reason = reason or "You set this",
                stacks = 1, total = s.count, bag = s.bag, slot = s.slot,
            })
        end
    end
    local function byName(a, b)
        local an, bn = tostring(a.name):lower(), tostring(b.name):lower()
        if an ~= bn then return an < bn end
        return a.itemID < b.itemID
    end
    table.sort(store, byName)
    table.sort(retrieve, byName)
    return store, retrieve
end

-- ------------------------------------------------------------------ the frame

local frame, scroll, content, titleFS, subFS, hintFS
local storeHead, retrHead, storeEmpty, retrEmpty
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
    retrEmpty = GroupEmpty("Nothing in the bank is judged for the bank.")

    hintFS = FS(frame, "GameFontNormalSmall", "meta")
    hintFS:SetPoint("BOTTOMLEFT", frame, "BOTTOMLEFT", EDGE + PAD, 7)
    hintFS:SetPoint("RIGHT", frame, "RIGHT", -(EDGE + PAD), 0)
    hintFS:SetWordWrap(false)
    hintFS:SetNonSpaceWrap(false)
    ns.PaintText(hintFS, C.textMuted)
    hintFS:SetText("Click a row to move one stack - right-click keeps it")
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
        local bankSide = rawget(self, "__direction") == "retrieve"
        GameTooltip:AddLine(bankSide and "Click: take one stack back"
            or "Click: put one stack in the bank", ns.Shade(C.textDim))
        GameTooltip:AddLine("Right-click: keep it (stop offering it here)",
            ns.Shade(C.textDim))
        GameTooltip:AddLine("One stack per click - nothing moves on its own",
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
        y = y + GROUP_HEAD
        if #list == 0 then
            empty:ClearAllPoints()
            empty:SetPoint("TOPLEFT", content, "TOPLEFT", 0, -y)
            empty:SetText(emptyText)
            empty:Show()
            y = y + GROUP_EMPTY
            return
        end
        empty:Hide()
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
            row.label:SetText(tostring(d.name) .. count)
            local stacks = (d.stacks > 1)
                and (("%d in %d stacks"):format(d.total, d.stacks)) or "1 stack"
            local where = (d.kind == "retrieve") and " in the bank" or ""
            row.hint:SetText(stacks .. where .. " \194\183 " .. tostring(d.reason or ""))
            if ns.Skin and type(ns.Skin.RowStripe) == "function" then
                ns.Skin.RowStripe(row, idx)
            end
            y = y + rowH + ROW_GAP
        end
    end
    DrawGroup(storeHead, "STORE", storeEmpty, store, "Nothing in your bags is judged for the bank.")
    y = y + GROUP_GAP
    DrawGroup(retrHead, "RETRIEVE", retrEmpty, retrieve, "Nothing in the bank is judged for the bank.")
    for i = idx + 1, #pool do pool[i]:Hide() end

    -- The window height carries the pads: content's footprint is PAD + blocks +
    -- PAD, and LIST_MAX still caps the visible window.
    local blocks = (y > 0) and (y - ROW_GAP) or 0
    local viewH = math.max(math.min(math.max(blocks, rowH), LIST_MAX), rowH)
    content:SetHeight(math.max(blocks + PAD, 1))
    panelH = HEAD_H + FOOT_H + 2 * EDGE + 2 * PAD + viewH
    frame:SetHeight(panelH)

    if #rows > 0 then
        subFS:SetText(("%d store \194\183 %d retrieve"):format(#store, #retrieve))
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

--- A refusal prints its OWN gate: one generic "can't" is indistinguishable
--- from a bug, and the three fixes differ.
local function Refuse(why)
    state.lastBlock = tostring(why)
    ns.Print("bank: " .. tostring(why) .. ".")
    return false
end

--- ONE stack, ONE transaction. Two client calls, adjacent, no loop, no timer,
--- and every gate re-asked right before them.
function Bank:MoveRow(row)
    local kind = type(row) == "table" and rawget(row, "__direction") or nil
    local itemID = type(row) == "table" and tonumber(rawget(row, "__itemID")) or nil
    if not kind or not itemID then return Refuse("the row lost its item") end
    if not BankOn() then return Refuse("the bank category is off") end
    if InCombat() then return Refuse("not while in combat") end
    local _, frameName = ShownWindow()
    if not frameName then return Refuse("the bank is not open") end
    if ns.Call({ "GetCursorInfo" }) then
        return Refuse("your cursor is holding something - put it down first")
    end
    local scan = ns.Scan
    local bagBags = (type(scan) == "table" and type(scan.BAGS) == "table") and scan.BAGS or { 0 }
    local srcBags = (kind == "store") and bagBags or Bank.BankBags()
    local srcBag, srcSlot, count, link, bound = FindSlot(srcBags, itemID)
    if not srcBag then
        return Refuse(kind == "store" and "that stack is no longer in your bags"
            or "that stack is no longer in the bank")
    end
    local entry = EntryFor(itemID, link, count, srcBag, srcSlot, bound)
    if VerdictOf(entry) ~= "bank" then
        return Refuse("it is no longer judged for the bank")
    end
    local dstBags = (kind == "store") and Bank.BankBags() or bagBags
    local dstBag, dstSlot = FirstFree(dstBags, srcBag, srcSlot)
    if not dstBag then
        return Refuse(kind == "store" and "no free bank slot" or "your bags are full")
    end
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
    if kind == "store" then
        local okCarried, carried = pcall(scan.Carried, scan, itemID)
        left = (okCarried and tonumber(carried)) or 0
    else
        left = Bank.Carried(itemID)
    end
    state.lastMove = {
        kind = kind, itemID = itemID, name = name, count = moved,
        bag = srcBag, slot = srcSlot, toBag = dstBag, toSlot = dstSlot,
        side = (kind == "store") and "bank" or "bags", left = left, at = ns.Now(),
    }
    state.movedStacks = (state.movedStacks or 0) + 1
    state.lastBlock = nil
    local where = (kind == "store") and "the bank" or "your bags"
    local tail
    if left > 0 then
        tail = ("%d still %s"):format(left, (kind == "store") and "in your bags" or "in the bank")
    else
        tail = ("nothing left %s"):format((kind == "store") and "in your bags" or "in the bank")
    end
    ns.Print(("bank: moved %s x%d to %s (%s)"):format(name, moved, where, tail))
    -- A move fires BAG_UPDATE on the client; draw now as well so the row can
    -- never keep contradicting the bags (the KeepRow rule, one verb over).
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
