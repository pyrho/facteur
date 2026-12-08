-- UI/Tooltip.lua
-- QM-049: the addon's block on an item tooltip -- the decision this character
-- would get for the hovered item, and why.
--
-- Client facts (16001, checked):
--   * `OnTooltipSetItem` is not a script on this client (wow_api_diff: NOT
--     AVAILABLE on every flavour), so the hook is TooltipDataProcessor's item
--     post-call (Blizzard_SharedXMLGame/Tooltip/TooltipDataHandler.lua:199-201)
--     -- the same branch the installed Disenchant Buddy takes
--     (DisenchantBuddy.lua:58-63). The HasScript branch below stays for a
--     client that does expose the old script; on this one it is never taken.
--   * The callback receives the tooltip as its one argument
--     (TooltipDataHandler.lua:295). It also fires for comparison tooltips,
--     which carry no GetItem -- hence the guard (DisenchantBuddy's own).
--   * AddLine takes the colour as arguments (and returns the FontString);
--     EllesmereUI's tooltip skin only re-fonts the lines, it never recolours
--     them (EUI_BlizzardSkin_TooltipSkin.lua, _ttFonts -> SetFontFamily), so the
--     accent on the header survives the skin.
--   * NumLines exists (Blizzard_AchievementUI/Cata/Blizzard_AchievementUI.lua:2419,
--     TooltipUtil.lua:67) and is how our own block is found again on a re-fire.
--
-- The block NEVER scans the bags: it reads the rows the last Judge pass left
-- (Judge.last.rows) and, for an item that pass never saw, evaluates that one
-- item id through Scan.Entry. Off means zero work: the setting is read first
-- and nothing else runs.

local _, ns = ...   -- luacheck: ignore

local Tooltip = {}

local MAX_SHORT = 3      -- names the floor line carries before "+N"
local MAX_LINES = 4      -- header + decision + destination + floor

local fires = 0          -- item tooltips the hook saw while enabled
local drawn = 0          -- blocks that were actually added
local hookState = "unhooked"

-- ---------------------------------------------------------------- the setting

--- Absent/nil means ON; only an explicit false disables it. A save written
--- before this feature and a fresh one therefore both start enabled.
function Tooltip.Enabled()
    local db = ns.db
    return not (type(db) == "table" and db.tooltip == false)
end

--- ON deletes the key (nil = on, the shape a fresh save has); OFF writes false.
--- Nothing is rebuilt: the next hover reads the answer, so both directions are
--- live without a reload and the value rides the save across one.
function Tooltip.Set(on)
    local db = ns.db
    if type(db) ~= "table" then return false end
    if on then db.tooltip = nil else db.tooltip = false end
    return true
end

--- /fac debug: the state, the hook and its counters. READ-ONLY.
--- QM-174: the market block (markettip / lines / lastItem) is gone -- Midas has
--- its own tooltip price chart.
function Tooltip.State()
    return ("%s hook=%s fires=%d blocks=%d"):format(
        Tooltip.Enabled() and "on" or "off", hookState, fires, drawn)
end

-- ------------------------------------------------------------------- helpers

local function Accent()
    local skin = ns.Skin
    local t = type(skin) == "table" and skin.T or nil
    local col = type(t) == "table" and t.accent or nil
    if type(col) ~= "table" then col = { 0.345, 0.650, 1.000, 0.900 } end
    return ns.Shade(col)
end

--- The row the last Judge pass left for this item id, or nil. Judge.last keeps
--- every stack (post-floor rows included). A floored item has a keep row plus
--- one mail row per recipient: the tooltip answers with the ACTION (where it
--- goes), so the first row that leaves this toon wins over "you keep 20".
local function RowFor(itemID)
    local judge = ns.Judge
    local last = type(judge) == "table" and judge.last or nil
    local rows = type(last) == "table" and last.rows or nil
    if type(rows) ~= "table" then return nil end
    local first
    for _, row in ipairs(rows) do
        local e = type(row) == "table" and row.entry or nil
        if type(e) == "table" and tonumber(e.itemID) == itemID then
            if not first then first = row end
            if type(judge.DeliveryTo) == "function" then
                local ok, to = pcall(judge.DeliveryTo, row)
                if ok and type(to) == "string" and to ~= "" then return row end
            end
        end
    end
    return first
end

--- The block's decision word: the long word when the verdict has one, else the
--- chip's own tag. Both come from UI/Main.lua's single tables (QM-093: "DE -"
--- on a tooltip reads as a code; the block says "Disenchant -").
local function Word(verdict)
    local main = ns.Main
    if type(main) == "table" and type(main.VerdictWord) == "function" then
        local ok, word = pcall(main.VerdictWord, verdict)
        if ok and type(word) == "string" and word ~= "" then return word end
    end
    return tostring(verdict or "?"):upper()
end

--- "-> bank alt" / "-> Nocturne +14": who the row goes to, with the share when
--- only part of the stack leaves (a floor's sendCount). nil for a keep.
local function DeliveryLabel(row)
    local judge = ns.Judge
    if type(judge) ~= "table" or type(judge.DeliveryTo) ~= "function" then return nil end
    local ok, to = pcall(judge.DeliveryTo, row)
    if not ok or type(to) ~= "string" or to == "" then return nil end
    local bank = ns.Alts and ns.Alts.Bank and ns.Alts:Bank() or nil
    local label = (type(bank) == "string" and ns.SameToon(bank, to))
        and "bank alt" or (to:match("^(%S+)") or to)
    -- QM-093: a disenchant row that leaves this toon IS a mail, and the block
    -- says so. A bare "-> Brinwen" would read like a mail row the player set.
    if row.verdict == "disenchant" then label = "Mail to " .. label end
    local e = type(row.entry) == "table" and row.entry or {}
    local units = tonumber(row.sendCount) or tonumber(row.units)
    local count = tonumber(e.count) or 1
    if units and units > 0 and units < count then
        label = label .. (" +%d"):format(units)
    end
    return label
end

--- A treasure-path reason already names its destination ("... -> bank alt");
--- the block must not say it a second time.
local function ReasonNames(reason, label)
    if type(reason) ~= "string" or type(label) ~= "string" then return false end
    return reason:find("-> " .. label, 1, true) ~= nil
end

--- "Floor 20 / toon - short: Nocturne +14, Brinwen +5": the item's per-toon
--- minimum and who is below it, read from the same Syndicator roster the row
--- hint uses. Nobody short reads "- short: none"; Syndicator absent leaves the
--- bare floor (an honest absence, never an invented shortfall).
local function FloorLine(itemID)
    local judge = ns.Judge
    if type(judge) ~= "table" or type(judge.Minimum) ~= "function" then return nil end
    local okN, minimum = pcall(judge.Minimum, judge, itemID)
    local n = okN and math.floor(tonumber(minimum) or 0) or 0
    if n <= 0 then return nil end
    local line = ("Floor %d / toon"):format(n)
    local synd = ns.Synd
    if type(synd) ~= "table" or type(synd.Short) ~= "function" then return line end
    local okS, list = pcall(synd.Short, itemID, n)
    if not okS or type(list) ~= "table" then return line end
    if #list == 0 then return line .. " - short: none" end
    local names = {}
    for i = 1, math.min(#list, MAX_SHORT) do
        local entry = type(list[i]) == "table" and list[i] or {}
        local who = tostring(entry.name or "")
        if #who > 12 then who = who:match("^(%S+)") or who end
        names[#names + 1] = ("%s +%d"):format(who, math.floor(tonumber(entry.short) or 0))
    end
    line = line .. " - short: " .. table.concat(names, ", ")
    if #list > MAX_SHORT then line = line .. (" +%d"):format(#list - MAX_SHORT) end
    return line
end

--- The decision for one item: the cached row, else one item evaluated. Returns
--- row, why-not.
local function Decide(itemID, link)
    local row = RowFor(itemID)
    if row then return row end
    local scan = ns.Scan
    if type(scan) ~= "table" or type(scan.Entry) ~= "function" then
        return nil, "scan module missing"
    end
    local okE, entry = pcall(scan.Entry, scan, itemID, link, 1)
    if not okE or type(entry) ~= "table" then return nil, "item not readable" end
    -- The client's item cache is COLD right after a login/hover: without the
    -- type there is nothing to judge, and a verdict invented from nil would be
    -- a lie on a tooltip.
    if entry.classID == nil and entry.infoCached ~= true then
        return nil, "item not cached yet"
    end
    local judge = ns.Judge
    if type(judge) ~= "table" or type(judge.Verdict) ~= "function" then
        return nil, "judge missing"
    end
    local okV, verdict, reason, to, hint = pcall(judge.Verdict, judge, entry)
    if not okV then return nil, "item not judged" end
    return { verdict = verdict, reason = reason, to = to, deHint = hint, entry = entry }
end

--- The block's lines as { text, r, g, b }. Four at most, header first.
local function Block(itemID, link)
    local name = ns.DisplayName
    if type(name) ~= "string" or name == "" then return nil end
    local ar, ag, ab = Accent()
    local tr, tg, tb = ns.Shade(ns.Ink("text"))
    local dr, dg, db = ns.Shade(ns.Ink("textDim"))
    local lines = { { name, ar, ag, ab } }

    local row, why = Decide(itemID, link)
    if not row then
        lines[#lines + 1] = { "no decision - " .. tostring(why or "not judged yet"), dr, dg, db }
        return lines
    end
    local reason = (type(row.reason) == "string" and row.reason ~= "") and row.reason
        or "no reason"
    lines[#lines + 1] = { ("%s - %s"):format(Word(row.verdict), reason), tr, tg, tb }
    local label = DeliveryLabel(row)
    if label and not ReasonNames(reason, label) and #lines < MAX_LINES then
        lines[#lines + 1] = { "-> " .. label, dr, dg, db }
    end
    local floor = FloorLine(itemID)
    if floor and #lines < MAX_LINES then
        lines[#lines + 1] = { floor, dr, dg, db }
    end
    return lines
end

--- Put the block on the tooltip. If an earlier fire left our header on this
--- same tooltip state, rewrite those fontstrings in place (never append a second
--- block); a client rebuild has wiped them, so the header is gone and one
--- append is correct. Returns whether it appended.
local function Place(tooltip, lines)
    local num = 0
    if type(tooltip.NumLines) == "function" then
        local okN, n = pcall(tooltip.NumLines, tooltip)
        if okN then num = tonumber(n) or 0 end
    end
    local tipName = type(tooltip.GetName) == "function" and tooltip:GetName() or nil
    local header = lines[1] and lines[1][1]
    local start
    if tipName and num > 0 then
        for i = 1, num do
            local fs = _G[tipName .. "TextLeft" .. i]
            if fs and type(fs.GetText) == "function" then
                local okT, text = pcall(fs.GetText, fs)
                if okT and text == header then start = i break end
            end
        end
    end
    if start then
        for i, line in ipairs(lines) do
            local fs = tipName and _G[tipName .. "TextLeft" .. (start + i - 1)]
            if fs then
                fs:SetText(line[1])
                if type(fs.SetTextColor) == "function" then
                    fs:SetTextColor(line[2], line[3], line[4])
                end
                if type(fs.Show) == "function" then fs:Show() end
            end
        end
        local old = math.floor(tonumber(tooltip.__qmTooltipLines) or 0)
        for i = #lines + 1, old do
            local fs = _G[tipName .. "TextLeft" .. (start + i - 1)]
            if fs then
                fs:SetText("")
                if type(fs.Hide) == "function" then fs:Hide() end
            end
        end
        tooltip.__qmTooltipLines = #lines
        return false
    end
    for _, line in ipairs(lines) do
        tooltip:AddLine(line[1], line[2], line[3], line[4], true)
    end
    tooltip.__qmTooltipLines = #lines
    return true
end

--- The post-call. Enabled is read FIRST: off means no verdict, no cache read and
--- no tooltip touch. `busy` is the re-entry guard: judging an item that is not
--- in the bags runs the real verdict, which can probe Disenchant Buddy -- and
--- that probe fires this same item post-call from inside our own call. Without
--- the flag an uncached hover recurses through the DE probe.
local busy = false
local function OnItemTooltip(tooltip)
    if busy then return end
    if not Tooltip.Enabled() then return end
    fires = fires + 1
    if type(tooltip) ~= "table" or type(tooltip.GetItem) ~= "function" then return end
    if type(tooltip.IsForbidden) == "function" then
        local okF, forbidden = pcall(tooltip.IsForbidden, tooltip)
        if okF and forbidden then return end
    end
    local okGet, _, link = pcall(tooltip.GetItem, tooltip)
    if not okGet or type(link) ~= "string" then return end
    local itemID = tonumber(link:match("item:(%d+)"))
    if not itemID then return end
    busy = true
    local okBlock, lines = pcall(Block, itemID, link)
    busy = false
    if not okBlock or type(lines) ~= "table" then return end
    local okPlace, appended = pcall(Place, tooltip, lines)
    if okPlace and appended then drawn = drawn + 1 end
end
Tooltip.OnItemTooltip = OnItemTooltip

-- --------------------------------------------------------------------- hook

--- Register once. On 16001 the item post-call is the one path; the old script is
--- only tried when the client says it exists (never here, see the header).
local function Register()
    if hookState == "installed" then return true end
    local tip = rawget(_G, "GameTooltip")
    if tip and tip.HasScript then
        local okHas, has = pcall(tip.HasScript, tip, "OnTooltipSetItem")
        if okHas and has then
            pcall(tip.HookScript, tip, "OnTooltipSetItem", OnItemTooltip)
            local ref = rawget(_G, "ItemRefTooltip")
            if ref and type(ref.HookScript) == "function" then
                pcall(ref.HookScript, ref, "OnTooltipSetItem", OnItemTooltip)
            end
            hookState = "installed"
            return true
        end
    end
    local processor = rawget(_G, "TooltipDataProcessor")
    local enum = rawget(_G, "Enum")
    local datatype = type(enum) == "table" and type(enum.TooltipDataType) == "table"
        and enum.TooltipDataType.Item or nil
    if type(processor) ~= "table" or type(processor.AddTooltipPostCall) ~= "function"
        or datatype == nil then
        hookState = "no TooltipDataProcessor"
        return false
    end
    local ok = pcall(processor.AddTooltipPostCall, datatype, OnItemTooltip)
    hookState = ok and "installed" or "register failed"
    return ok
end
Tooltip.Register = Register
Register()

ns.Tooltip = Tooltip
