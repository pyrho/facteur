-- Logic/Debug.lua
-- /fac debug: one block of text that says what the client actually shows this
-- addon, so a bug report is a paste instead of a screenshot and a guess.
--
--   ns.Debug.Build([arg]) -> string   the dump (arg "mail" / { mail = true }
--                                     appends the last-Fill() block)
--   ns.Debug.Run([arg])               chat (one line per section) + the copy window
--   ns.Debug.Show(text)               the read-only copy window
--   ns.Debug.Slash(rest)              what /fac debug <rest> does
--
-- Rules this file keeps:
--   * It NEVER throws. Every section is its own pcall, every game call goes
--     through Try(), every table read is nil-guarded. A closed mailbox, empty
--     bags, a cold item cache, a cold price cache and a half-set roster are all
--     normal states and print as such.
--   * It is READ-ONLY. It does not scan the bags, send or fill mail, parse the
--     price scan or write a saved variable. What it prints about the bags is
--     what the LAST scan (Judge:Verdicts, i.e. the window's Rescan) left behind,
--     with its age. Its own game calls bypass ns.Call, so reading the dump does
--     not change the error counts it reports.
--   * No other addon is touched; prices come through Data/Prices.lua.
--
-- CreateFrame is a global, not a frame method.

local _, ns = ...

local Debug = {}

local PREFIX = "|cff33ff99QM|r "
local LABEL_W = 11                       -- "client     : "
local CONT = string.rep(" ", LABEL_W + 2) -- continuation lines line up under the text
local MAX_VERDICTS = 40
local MAX_OVERRIDES = 10
local MAX_PREV_ERRORS = 4
local MAX_MISSING_SHOWN = 8
local MAX_DEMAND_ITEMS = 6               -- ids the `stock` line names in full
local MAX_SHORT = 4
local MAX_DE_ITEMS = 8

-- ------------------------------------------------------------------ helpers

--- A value as one safe line of text: nil -> "-", no newlines, no "|" (a chat
--- escape character), trimmed to `limit` characters.
local function T(v, limit)
    local s = (v == nil) and "-" or tostring(v)
    s = s:gsub("|", "/"):gsub("[\r\n]+", " ")
    if s == "" then s = "-" end
    limit = limit or 160
    if #s > limit then s = s:sub(1, limit - 3) .. "..." end
    return s
end

local function B(v) return v and "true" or "false" end

local function Floor(v) return math.floor(tonumber(v) or 0) end

--- Resolve "Name" or "C_Foo.Bar" to a function WITHOUT recording a miss in
--- ns.CallStats (the dump must not change what it reports). A list is tried in
--- order, modern first -- the same rule ns.Call applies.
local function Resolve(path)
    if type(path) == "table" then
        for _, name in ipairs(path) do
            local fn = Resolve(name)
            if fn then return fn end
        end
        return nil
    end
    local obj = _G
    for part in tostring(path):gmatch("[^%.]+") do
        if type(obj) ~= "table" then return nil end
        obj = obj[part]
    end
    return type(obj) == "function" and obj or nil
end

--- Call a game function; its results, or nothing on a miss or an error.
local function Try(path, ...)
    local fn = Resolve(path)
    if not fn then return nil end
    local ok, a, b, c, d, e, f, g, h, i, j, k = pcall(fn, ...)
    if ok then return a, b, c, d, e, f, g, h, i, j, k end
    return nil
end

local function Db()
    return type(ns.db) == "table" and ns.db or {}
end

--- Run one of the addon's own functions without its ns.Call misses counting
--- toward the numbers this dump prints. Returns pcall's results.
local function Quiet(fn, ...)
    if type(ns.Silent) == "function" then return ns.Silent(fn, ...) end
    return pcall(fn, ...)
end

--- QM-138: THE shape every Diagnostics line wears -- "Facteur <version> | <text>".
--- ns.Print already brands every chat line with the styled word "Facteur", so the
--- text handed to it starts at the version (the player reads the shape above, not
--- "Facteur Facteur ..."); the RETURNED line carries the whole shape, which is
--- what the popup box shows and what the suites read. The version is the same
--- ns.version the dump header prints; a missing one reads "?" and never throws.
function ns.DebugLine(text)
    text = type(text) == "string" and text or tostring(text)
    local v = ns.version
    if type(v) ~= "string" or v == "" then v = "?" end
    local body = v .. " | " .. text
    local say = ns.Print
    if type(say) == "function" then pcall(say, body) end
    return "Facteur " .. body
end

--- Count the keys of a table (0 for anything else).
local function Count(t)
    local n = 0
    if type(t) == "table" then for _ in pairs(t) do n = n + 1 end end
    return n
end

--- "34s" / "5m" / "2.1h" from seconds.
local function Age(seconds)
    seconds = tonumber(seconds)
    if not seconds or seconds < 0 then return "?" end
    if seconds < 90 then return ("%ds"):format(Floor(seconds)) end
    if seconds < 5400 then return ("%dm"):format(Floor(seconds / 60)) end
    return ("%.1fh"):format(seconds / 3600)
end

--- Seconds since a GetTime() stamp, nil when the clock or the stamp is missing.
local function Since(stamp)
    local now = ns.Now and ns.Now() or 0
    stamp = tonumber(stamp)
    if not stamp or now <= 0 then return nil end
    return now - stamp
end

local function Shown(name)
    local f = _G[name]
    if type(f) ~= "table" then return "unbuilt" end
    local ok, shown = pcall(function() return f:IsShown() end)
    if not ok then return "?" end
    return shown and "shown" or "hidden"
end

local function MailboxOpen()
    local frame = _G.MailFrame or _G.SendMailFrame
    if type(frame) ~= "table" then return false end
    local ok, shown = pcall(function() return frame:IsShown() end)
    return ok and shown and true or false
end

local function ItemName(entry)
    if type(entry) ~= "table" then return "?" end
    if type(entry.name) == "string" and entry.name ~= "" then return entry.name end
    if type(entry.link) == "string" then
        local n = entry.link:match("%[(.-)%]")
        if n then return n end
    end
    return "item " .. tostring(entry.itemID or "?")
end

local function LinkName(link)
    if type(link) == "string" then
        local n = link:match("%[(.-)%]")
        if n then return n end
    end
    return tostring(link or "?")
end

-- ----------------------------------------------------------------- sections
-- Each builder gets ctx and returns a list of lines (the first sits after the
-- label) and, optionally, the single line chat should show for the section.

-- QM-031: the who-is-who is the bank alt alone (the profession roles and their
-- skillLine ids are gone with the profession affinity), so the dump's roles
-- line has one cell and no (professions=...) column.
local ROLE_ORDER = {
    { "bank", "bank" },
    { "enchanter", "enchanter" },   -- QM-092: the disenchant mail target
}

local function Client()
    local ver, build, date, toc = Try("GetBuildInfo")
    return { ("%s (build %s, %s)  interface %s"):format(T(ver), T(build), T(date), T(toc)) }
end

local function Player()
    local full
    if ns.PlayerName then
        local ok, name = Quiet(ns.PlayerName)
        if ok then full = name end
    end
    local first = Try("UnitName", "player")
    local realm = Try("GetRealmName")
    return { ("%s first=%s realm=%s"):format(T(full), T(first), T(realm)) }
end

local function Zone()
    local zone = Try("GetZoneText")
    if type(zone) ~= "string" or zone == "" then zone = "?" end
    local combat = Try("InCombatLockdown")
    local auto = ns.Main and ns.Main.MailboxAutoOpened and ns.Main.MailboxAutoOpened()
    return { ("%s  inCombat=%s  mailboxOpen=%s  mailAutoOpen=%s"):format(
        T(zone), B(combat), B(MailboxOpen()), B(auto)) }
end

local function Roles()
    local roles = type(Db().roles) == "table" and Db().roles or {}
    local cells = {}
    for _, r in ipairs(ROLE_ORDER) do
        local who = roles[r[1]]
        if type(who) ~= "string" or who == "" then who = nil end
        cells[#cells + 1] = ("%s=%s"):format(r[2], T(who))
    end
    -- QM-031: the skillLine ids of this character's professions used to be
    -- listed here (professions=165,185). They are not read at all any more:
    -- the roles they filled no longer exist.
    local line = table.concat(cells, " ")
    return { line }, line
end

local function Keep()
    local db = Db()
    -- The amount that applies to the toon you are on. Per-character keep
    -- (QM-001) puts a toon's own amount over the account one; read both when
    -- Gold.lua offers them, else the account figure is all there is.
    local account = tonumber(db.goldKeep) or 0
    local effective, source = account, (account > 0) and "account" or "off"
    if ns.Gold and type(ns.Gold.Keep) == "function" and type(ns.Gold.KeepSource) == "function" then
        local ok, amount, from = Quiet(function() return ns.Gold.Keep(), ns.Gold.KeepSource() end)
        if ok and tonumber(amount) then effective, source = tonumber(amount), from or "off" end
    end
    local money = ns.Prices and ns.Prices.Money and ns.Prices.Money(effective) or "?"
    local line = ("%d per character   gold-keep=%s (%s; %s)"):format(
        Count(db.keepCounts), T(Floor(effective)), T(source), T(money))
    if source == "toon" then line = line .. ("  account=%s"):format(T(Floor(account))) end
    return { line }
end

--- QM-199: the account's per-toon STOCK demand -- every (toon, item) whose own
--- book carries a `hold` and whose holdings are below it -- read under Quiet
--- from the SAME reader the BUY list and the bank alt's mail pass use
--- (ns.Judge.Demand), so the dump, the AH panel and the STOCK page cannot
--- disagree. This replaces QM-098's floor-pass line: the account-wide "Everyone
--- needs" floor it reported is retired, the per-toon book is what is left.
---   2 short (2589 -7, 2593 -3)          ids and the units each is short by
---   1 short (2318 -20) unknown=1        ...and one pair nobody could read
---   unknown (syndicator off, 3 wanted)  no pair could be read at all
---   none short
--- `skipped=N` is the cap pass's counter (soulbound / quest / player-set rows it
--- left alone), which used to ride the retired `minimums` line.
local function DemandLine()
    local judge = ns.Judge
    if type(judge) ~= "table" or type(judge.Demand) ~= "function" then
        return { "unknown (judge missing)" }, "unknown"
    end
    local ok, dem = Quiet(judge.Demand)
    if not ok or type(dem) ~= "table" then
        return { "unknown (unreadable)" }, "unknown"
    end
    local list = type(dem.list) == "table" and dem.list or {}
    local total = #list
    local unknown = type(dem.unknown) == "table" and #dem.unknown or 0
    -- One number per ITEM id: the toons wanting it summed.
    local byID, order = {}, {}
    for _, d in ipairs(list) do
        local id = tonumber(d.itemID)
        if id then
            local rec = byID[id]
            if not rec then rec = { units = 0 }; byID[id] = rec; order[#order + 1] = id end
            rec.units = rec.units + (tonumber(d.gap) or 0)
        end
    end
    local cells, low, missing = {}, 0, 0
    for _, id in ipairs(order) do
        local units = byID[id].units
        if units > 0 then
            low = low + 1
            missing = missing + units
            if #cells < MAX_DEMAND_ITEMS then cells[#cells + 1] = ("%d -%d"):format(id, units) end
        end
    end
    local skipped = 0
    if type(judge.SkipCount) == "function" then
        local okN, n = Quiet(judge.SkipCount)
        if okN and tonumber(n) then skipped = tonumber(n) end
    end
    local tailSkipped = ("  skipped=%d"):format(Floor(skipped))
    if total > 0 and unknown >= total then
        return { ("unknown (%s, %d wanted)%s"):format(T(dem.why or "syndicator off", 30),
            total, tailSkipped) }, "unknown"
    end
    local tail = unknown > 0 and ((" unknown=%d"):format(unknown)) or ""
    if low < 1 then return { "none short" .. tail .. tailSkipped }, "none short" end
    local more = low > #cells and ((" +%d"):format(low - #cells)) or ""
    return { ("%d short (%s%s)%s%s"):format(low, table.concat(cells, ", "), more,
        tail, tailSkipped) }, ("%d short"):format(low)
end

--- QM-194: the own-floor cap's last pass, one continuation line under the
--- `stock:` label. Printed only when the pass acted or a read failed closed, so
--- a bag with no per-toon floors keeps today's dump byte for byte.
---   own floors: 13931 Nightfin Soup held 47, keep 20, mail 27 to Amelia
---   own floors: none applied (orders module missing)
local function OwnFloorLine()
    local judge = ns.Judge
    if type(judge) ~= "table" or type(judge.OwnFloorPass) ~= "function" then return nil end
    local ok, pass = Quiet(judge.OwnFloorPass)
    if not ok or type(pass) ~= "table" then return nil end
    local cells = {}
    for _, rec in ipairs(type(pass.items) == "table" and pass.items or {}) do
        if type(rec) == "table" then
            cells[#cells + 1] = ("%s %s held %d, keep %d, mail %d to %s"):format(
                T(rec.id), T(rec.name or ("item " .. tostring(rec.id)), 40),
                Floor(rec.held), Floor(rec.cap), Floor(rec.mail), T(rec.to))
        end
    end
    local why = type(pass.why) == "string" and pass.why or nil
    if #cells == 0 and not why then return nil end
    local line = ("own floors: %s"):format(
        #cells > 0 and table.concat(cells, "; ") or "none applied")
    if why then line = line .. ((" (%s)"):format(T(why, 60))) end
    return line
end

--- QM-196: the bank-alt DEMAND pass, one continuation line under the `stock:`
--- label (never a second label). Printed only when it made rows or a read failed
--- closed, so a bag with no per-toon floor keeps today's dump byte for byte.
---   bank sends: 16971 Clamlette Surprise -> Brinwen floor 20, held 0, send 20
---   bank sends: none applied (Brinwen: floor 20, held unknown)
local function BankSendLine()
    local judge = ns.Judge
    if type(judge) ~= "table" or type(judge.BankDemandPass) ~= "function" then return nil end
    local ok, pass = Quiet(judge.BankDemandPass)
    if not ok or type(pass) ~= "table" then return nil end
    local cells = {}
    for _, rec in ipairs(type(pass.items) == "table" and pass.items or {}) do
        if type(rec) == "table" then
            cells[#cells + 1] = ("%s %s -> %s floor %d, held %d, send %d"):format(
                T(rec.id), T(rec.name or ("item " .. tostring(rec.id)), 40),
                T(rec.toon), Floor(rec.floor), Floor(rec.held), Floor(rec.send))
        end
    end
    local why = type(pass.why) == "string" and pass.why or nil
    if #cells == 0 and not why then return nil end
    local line = ("bank sends: %s"):format(
        #cells > 0 and table.concat(cells, "; ") or "none applied")
    if why then line = line .. ((" (%s)"):format(T(why, 60))) end
    return line
end

--- QM-199: an old install's save still carries the retired account-wide floor
--- table (`ns.db.minPerToon`). Nothing reads it, and deleting a saved key to
--- "reset" an addon is not allowed -- so the dump says ONCE, as a footnote under
--- the `stock:` label, that the old floors are ignored. Silent on the new normal
--- (no key, or an empty table), and never one line per item.
---   save: 4 old "Everyone needs" floors ignored (retired in QM-199)
local function RetiredFloorLine()
    local old = Db().minPerToon
    if type(old) ~= "table" then return nil end
    local n = 0
    for _ in pairs(old) do n = n + 1 end
    if n == 0 then return nil end
    return ("save: %d old \"Everyone needs\" floor%s ignored (retired in QM-199)")
        :format(n, n == 1 and "" or "s")
end

--- QM-177: the STOCK page's per-toon line, APPENDED under the pass summary above
--- (the `stock:` label is QM-098's; the page's line is a continuation, so the
--- dump keeps exactly one `stock:` row). Shape, pinned by stockux:
---   ui toons=4 selected=Brinwen . Brinwen floors=3 short=2 units=6 up=1 wait=0
---   normal=1 nodata=1 . ...
--- READ-ONLY: UI.StockUI.DebugLines builds nothing and draws nothing.
local function Stock()
    local lines, chat = DemandLine()
    local ui = ns.StockUI
    if type(ui) == "table" and type(ui.DebugLines) == "function" then
        local okLines, extra = Quiet(ui.DebugLines)
        if okLines and type(extra) == "table" then
            for _, line in ipairs(extra) do
                if type(line) == "string" and line ~= "" then lines[#lines + 1] = line end
            end
        end
    end
    local own = OwnFloorLine()
    if own then lines[#lines + 1] = own end
    local sends = BankSendLine()
    if sends then lines[#lines + 1] = sends end
    local retired = RetiredFloorLine()
    if retired then lines[#lines + 1] = retired end
    return lines, chat
end

local function Scan(ctx)
    local last = ctx.last
    if not ctx.rows then
        return { "bags=? slots=?/? items=? unclassified=? unknownItemInfo=?"
            .. "  (no scan yet: open /fac or press Rescan - the dump never scans)" }
    end
    local layout = type(last) == "table" and type(last.layout) == "table" and last.layout or {}
    local unclassified, unknown = 0, 0
    for _, row in ipairs(ctx.rows) do
        local e = type(row) == "table" and row.entry
        if type(e) == "table" then
            if e.classID == nil then unclassified = unclassified + 1 end
            if e.infoCached == false then unknown = unknown + 1 end
        end
    end
    local age = Since(last.at)
    return { ("bags=%s slots=%s/%s items=%d unclassified=%d unknownItemInfo=%d%s"):format(
        T(layout.bags or "?"), T(layout.used or #ctx.rows), T(layout.total or "?"),
        #ctx.rows, unclassified, unknown, age and ("  age=" .. Age(age)) or "") }
end

-- QM-183: `equip` leads the list because it leads the window's sections; a
-- verdict missing here is reported as an "extra" the dump cannot place.
-- QM-189: `bank` follows keep, the window's own order.
local VERDICT_ORDER = { "equip", "keep", "bank", "disenchant", "mail", "auction", "vendor", "look" }

--- QM-092: the disenchant numbers behind the last scan, one line per item: the
--- estimate, the source that answered, the item's AH net and vendor price and
--- who disenchants. READ-ONLY: it walks the table Judge filled during the
--- verdict pass (Judge.deInfo) and asks neither Auctionator nor the tooltip
--- probe, so reading the dump cannot move the numbers it prints.
local function DisenchantNumbers(ctx)
    local judge = ns.Judge
    local record = type(judge) == "table" and judge.deInfo or nil
    local name
    if ns.Alts and type(ns.Alts.Enchanter) == "function" then
        local ok, got = pcall(ns.Alts.Enchanter, ns.Alts)
        name = ok and type(got) == "string" and got ~= "" and got or nil
    end
    local who = T(name, 60)
    if type(record) ~= "table" then
        return { ("enchanter=%s de_src=- (no record)"):format(who) }, "enchanter=" .. who
    end
    local ids, n = {}, 0
    for id in pairs(record) do ids[#ids + 1] = id; n = n + 1 end
    table.sort(ids)
    local lines = {}
    if n == 0 then lines[1] = ("enchanter=%s items=0"):format(who) end
    for i = 1, math.min(#ids, MAX_DE_ITEMS) do
        local r = type(record[ids[i]]) == "table" and record[ids[i]] or {}
        -- The card's shape, in its order: the estimate, the source that
        -- answered, the AH net, the vendor price, who disenchants -- then the
        -- item id, so a paste of two rows can still be told apart. The first
        -- line carries the `de` label; the rest line up under it.
        lines[#lines + 1] = ("%s de_src=%s ah=%s vendor=%s enchanter=%s item=%s"):format(
            T(r.copper), T(r.source, 20), T(r.ah), T(r.vendor), who, T(ids[i]))
    end
    if n > MAX_DE_ITEMS then
        lines[#lines + 1] = ("... %d more item(s)"):format(n - MAX_DE_ITEMS)
    end
    return lines, ("enchanter=%s items=%d"):format(who, n)
end

local function Verdicts(ctx)
    if not ctx.rows then
        return { "(no scan yet)" }, "no scan yet - open /fac or press Rescan"
    end
    local lines = { ("(first %d, one line each)  judged=%d"):format(MAX_VERDICTS, #ctx.rows) }
    local tally, extra = {}, {}
    for i, row in ipairs(ctx.rows) do
        if type(row) == "table" then
            local v = tostring(row.verdict or "?")
            if tally[v] == nil then
                tally[v] = 0
                local known = false
                for _, k in ipairs(VERDICT_ORDER) do if k == v then known = true end end
                if not known then extra[#extra + 1] = v end
            end
            tally[v] = tally[v] + 1
            if i <= MAX_VERDICTS then
                local e = type(row.entry) == "table" and row.entry or {}
                -- QM-012: the Syndicator hint rides the reason column here, so a
                -- paste-back shows it even when the window is closed.
                local reason = type(row.reason) == "string" and row.reason or nil
                if type(row.stockHint) == "string" and row.stockHint ~= "" then
                    reason = (reason and (reason .. " ") or "") .. row.stockHint
                end
                -- QM-016: the disenchant number the route could not use.
                if type(row.deHint) == "string" and row.deHint ~= "" then
                    reason = (reason and (reason .. " ") or "") .. row.deHint
                end
                -- QM-021: a floor row says how many UNITS it carries (the split
                -- share, not the whole bag stack it was cut from).
                lines[#lines + 1] = ("%s %dx %s %s -> %s [%s]"):format(
                    T(row.verdict), math.max(1, Floor(row.units or e.count)), T(e.itemID),
                    T(ItemName(e), 60), T(row.to), T(reason, 100))
            end
        end
    end
    local parts = {}
    for _, k in ipairs(VERDICT_ORDER) do
        if tally[k] then parts[#parts + 1] = ("%s %d"):format(k, tally[k]) end
    end
    for _, k in ipairs(extra) do parts[#parts + 1] = ("%s %d"):format(T(k), tally[k]) end
    return lines, ("%d judged (%s) - the list is in the copy window"):format(
        #ctx.rows, #parts > 0 and table.concat(parts, ", ") or "none")
end

--- QM-077: the `use:` line -- what the client ACTUALLY answered about one item,
--- with every argument shape's own answer. This is the line a player pastes
--- when a row says "can't use": it and the verdict come from the SAME probe
--- (ns.Judge.WearProbe), so the dump can never disagree with the row.
---
---   use: id=6197 usable=true equippable=true minLevel=40 playerLevel=38
---        classID=2 subclassID=2 loc=INVTYPE_RANGED  shapes id=false link=true table=true
---        bind=1 word=BoP          (QM-102: the bind branch, "-" when unbound)
local function UseText(entry, quiet)
    local judge = ns.Judge
    if type(judge) ~= "table" or type(judge.WearProbe) ~= "function" then return nil end
    local ok, probe = pcall(judge.WearProbe, entry, quiet)
    if not ok or type(probe) ~= "table" then return nil end
    local function yn(v) return v == true and "true" or (v == false and "false" or "-") end
    local line = ("use: id=%s usable=%s equippable=%s minLevel=%s playerLevel=%s"
        .. " classID=%s subclassID=%s loc=%s"):format(
        T(probe.id), yn(probe.usable), yn(probe.equippable), T(probe.minLevel),
        T(probe.playerLevel), T(probe.classID), T(probe.subclassID), T(probe.loc))
    -- QM-077 A: which ARGUMENT SHAPE answered, asked in this order (raw id, item
    -- link, GetItemInfo table). A shape the client ignores answers nothing ("-").
    line = line .. ("  shapes id=%s link=%s table=%s"):format(
        yn(probe.byID), yn(probe.byLink), yn(probe.byTable))
    -- The gate, from the SAME pure rule the row uses -- nothing is counted here,
    -- because /fac debug must never move the tally it prints.
    if type(judge.WearGate) == "function" then
        local okGate, can, code = pcall(judge.WearGate, entry, probe)
        if okGate and can == false and type(code) == "string" then
            line = line .. "  gate=" .. T(code)
        end
    end
    -- QM-102: the bind branch in one paste. `bind` is the client's own bindType
    -- ("-" when it answered nothing) and `word` is the word the row prints for
    -- it -- "-" when the item is not bound, because an unbound item has no word
    -- to agree with the tooltip about. Read-only: no counter and no cache moves.
    local bindWord = "-"
    if entry.bound and type(judge.BindWord) == "function" then
        local okWord, word = pcall(judge.BindWord, entry)
        if okWord and type(word) == "string" then bindWord = word end
    end
    line = line .. ("  bind=%s word=%s"):format(T(entry.bindType), T(bindWord))
    return line
end

--- The row the window has selected (the one the player is looking at), else the
--- first WEAPON row of the last pass, else the first gear row: "click the row,
--- then /fac debug" answers about THAT row, and a paste with nothing selected
--- still carries one item -- and weapons first, because a weapon is where the
--- three refusal gates live.
local function SelectedEntry(ctx)
    local rows = ctx and ctx.rows
    if type(rows) ~= "table" then return nil, "no scan yet - open /fac or press Rescan" end
    local main = ns.Main
    local ids
    if type(main) == "table" and type(main.SelectedIDs) == "function" then
        local ok, list = pcall(main.SelectedIDs)
        if ok and type(list) == "table" then ids = list end
    end
    if ids then
        for _, id in ipairs(ids) do
            for _, row in ipairs(rows) do
                local e = type(row) == "table" and row.entry
                if type(e) == "table" and e.itemID == id then return e, "selected" end
            end
        end
    end
    for _, row in ipairs(rows) do
        local e = type(row) == "table" and row.entry
        if type(e) == "table" and e.classID == 2 then return e, "first weapon row" end
    end
    for _, row in ipairs(rows) do
        local e = type(row) == "table" and row.entry
        if type(e) == "table" and e.classID == 4 then return e, "first gear row" end
    end
    return nil, "no gear in the bags"
end

--- QM-077: what the client said about WEARABILITY this pass, and the one item
--- under the player's eye. A nonzero fallback= means the addon assumed
--- "wearable" because neither C_Item.IsUsableItem nor C_Item.IsEquippableItem
--- answered -- which is exactly how a paladin was shown a dagger as an upgrade,
--- so a wrong verdict is visible here instead of silent. contradiction= means
--- the class TRAINS the weapon and the client refused it anyway: the row names
--- it, and this count says how often.
local function Wear(ctx)
    local tally = type(ns.Judge) == "table" and ns.Judge.wear or nil
    if type(tally) ~= "table" then
        return { "usable=? equippable=? fallback=?" }, "judge not loaded"
    end
    local line = ("usable=%d equippable=%d fallback=%d contradiction=%d"):format(
        Floor(tally.usable), Floor(tally.equippable), Floor(tally.fallback),
        Floor(tally.contradiction))
    local lines = { line }
    local entry = SelectedEntry(ctx)
    if entry then
        -- QUIET: the dump is READ-ONLY. A probe here must never move the
        -- `wear:` tally it prints (or /fac debug would answer differently the
        -- second time it was opened).
        lines[#lines + 1] = UseText(entry, true)
            or ("use: id=" .. T(entry.itemID) .. " (probe unavailable)")
    else
        lines[#lines + 1] = "use: nothing to probe - no gear in the bags"
    end
    return lines, line
end

--- QM-077: the `use:` line for the item under the mouse (or nil). /fac test
--- prints it: "hover the bow, run /fac test, paste the use: line". Diagnostic
--- only -- a quiet probe, so looking never moves the `wear:` tally.
function Debug.HoveredUseLine()
    local tip = rawget(_G, "GameTooltip")
    if type(tip) ~= "table" then return "use: no GameTooltip on this client" end
    local ok, _, link = pcall(tip.GetItem, tip)
    if not ok or type(link) ~= "string" or link == "" then
        return "use: nothing hovered - hover the item, then /fac test"
    end
    local id = tonumber(link:match("item:(%d+)"))
    if not id then return "use: the hovered link carries no item id" end
    local entry
    if ns.Scan and type(ns.Scan.Entry) == "function" then
        local okEntry, made = pcall(ns.Scan.Entry, ns.Scan, id, link)
        if okEntry then entry = made end
    end
    if type(entry) ~= "table" then return "use: id=" .. id .. " (no item entry)" end
    return UseText(entry, true) or ("use: id=" .. id .. " (probe unavailable)")
end

--- QM-055: which authority decided each upgrade verdict this pass. pawn= means
--- Pawn's own scales answered (its answer outranks ilvl); ilvl= means the raw
--- comparison did; none= means neither could (a worn item's data not cached);
--- noLink= counts the items Pawn was skipped on because the client has no item
--- link yet. pawn=0 with gear in the bags is a Pawn outage made visible.
local function UpgradeTally()
    local tally = type(ns.Judge) == "table" and ns.Judge.upgrade or nil
    if type(tally) ~= "table" then
        return { "pawn=? ilvl=? none=? noLink=?" }, "judge not loaded"
    end
    local line = ("pawn=%d ilvl=%d none=%d noLink=%d"):format(
        Floor(tally.pawn), Floor(tally.ilvl), Floor(tally.none), Floor(tally.noLink))
    return { line }, line
end

local function Prices()
    local status
    if ns.Prices and ns.Prices.Status then
        local ok, result = Quiet(ns.Prices.Status)
        if not ok then return { "prices=? (Prices.Status threw: " .. T(result, 100) .. ")" } end
        status = result
    end
    if type(status) ~= "table" then return { "auc=? none=? seen=? priced=? auctionator=?" } end
    -- QM-124: auc/none count the distinct items of the LAST judged pass by
    -- source; seen/priced are that same pass's coverage (items asked, items
    -- answered) so the player can compare one build's reach with the next;
    -- via=link/id says which Auctionator KEY answered (QM-107, a suffix row
    -- priced off the plain item's id key used to be invisible here);
    -- auctionator= says whether the addon is readable at all (its database only
    -- exists in game).
    -- QM-172: a SECOND line names WHO priced what -- Midas answers first, so
    -- `via=midas:fair=N midas:current=N midas:quick=N` is the count per getter,
    -- `auctionator=N` the fallback's cover, `none=N` the unanswerable rows, and
    -- `midas=yes <version>` whether the addon is loaded and ready.
    local midas = status.midas and "yes" or "no"
    if status.midas and status.midasVersion then midas = midas .. " " .. T(status.midasVersion) end
    -- QM-208: the gate's own bars ride the coverage line, in Lua form, so a reader
    -- of /fac debug can see the thresholds without opening Data/Prices.lua. Read
    -- from the module (nil-safe: a bare VM may hold a Prices without them).
    local gate = ""
    local prices = ns.Prices
    if type(prices) == "table" then
        local minNet = tonumber(prices.MIN_NET)
        local ratio = tonumber(prices.VENDOR_RATIO)
        local highNet = tonumber(prices.HIGH_VALUE_NET)
        if minNet and ratio and highNet then
            gate = (" MIN_NET=%d VENDOR_RATIO=%d HIGH_VALUE_NET=%d"):format(minNet, ratio, highNet)
        end
    end
    return {
        ("auc=%d none=%d seen=%d priced=%d via=link:%d id:%d auctionator=%s%s"):format(
            tonumber(status.auc) or 0, tonumber(status.none) or 0,
            tonumber(status.seen) or 0, tonumber(status.priced) or 0,
            tonumber(status.viaLink) or 0, tonumber(status.viaID) or 0,
            status.auctionator and "yes" or "no", gate),
        ("via=midas:fair=%d midas:current=%d midas:quick=%d auctionator=%d none=%d midas=%s"):format(
            tonumber(status.midasFair) or 0, tonumber(status.midasCurrent) or 0,
            tonumber(status.midasQuick) or 0, tonumber(status.auc) or 0,
            tonumber(status.none) or 0, midas),
    }
end

--- The first mail target of the last scan's verdicts, or nil.
local function NextMailTarget(ctx)
    if not ctx.rows or not ns.Judge or not ns.Judge.FirstDeliveryFrom then return nil end
    local to = ns.Judge:FirstDeliveryFrom(ctx.rows)
    return type(to) == "string" and to or nil
end

--- QM-193: the delivery cap's own sentence for the last scan, when the
--- destination's per-character floor is what emptied the mail pile. Read under
--- Quiet so asking never moves the ns.Call counters this dump reports.
local function CappedWhy()
    local judge = ns.Judge
    if type(judge) ~= "table" or type(judge.DeliveryCaps) ~= "function" then return nil end
    local ok, caps = Quiet(judge.DeliveryCaps)
    if not ok or type(caps) ~= "table" then return nil end
    for _, sentence in ipairs(caps) do
        if type(sentence) == "string" and sentence ~= "" then return sentence end
    end
    return nil
end

local function Mail(ctx)
    local to = NextMailTarget(ctx)
    local can, why = false, "mail module missing"
    if ns.Mail and ns.Mail.CanFill then
        local ok, canFill, reason = Quiet(ns.Mail.CanFill, ns.Mail, to or "-")
        if ok then
            can, why = canFill, reason
            if can and not to then
                -- QM-193: the destination's own floor emptied the pile -- name
                -- that gate before the generic answer.
                can, why = false, CappedWhy()
                    or "ok, but the last scan has nothing to mail"
            end
            if can then why = "ok" end
        else
            can, why = false, "CanFill threw: " .. T(canFill, 100)
        end
    end
    local filled, slotsMax = 0, 12
    if ns.Mail and ns.Mail.Attached then filled, slotsMax = ns.Mail:Attached() end
    local box = "-"
    local nameBox = _G.SendMailNameEditBox
    if MailboxOpen() and type(nameBox) == "table" then
        local ok, text = pcall(function() return nameBox:GetText() end)
        if ok then box = text end
    end
    -- QM-012: whether the Syndicator hint path is live, and why not. Read under
    -- Quiet so asking never moves the ns.Call counters this dump reports.
    local synd = "off"
    if ns.Synd and type(ns.Synd.Status) == "function" then
        local okSynd, text = Quiet(ns.Synd.Status)
        synd = okSynd and tostring(text) or "threw"
    end
    -- QM-016: whether Disenchant Buddy's numbers are being read at all, and why
    -- not when they are not.
    local de = "off"
    if ns.DE and type(ns.DE.Status) == "function" then
        local okDe, text = Quiet(ns.DE.Status)
        de = okDe and tostring(text) or "threw"
    end
    return { ("canFill=%s reason=%s attachments=%d/%d to=%s box=%s synd=%s de=%s"):format(
        B(can), T(why), Floor(filled), Floor(slotsMax), T(to), T(box), T(synd), T(de)) }
end

--- " via=... radio=... readback=..." for the money record: which input path
--- wrote the amount, what the Send Money radio did, what the input frame held
--- afterwards. "" when the fill never got that far (refused up front).
local function MoneyDetail(m, withMethod)
    local parts = {}
    if withMethod and m.method and m.method ~= "none" then parts[#parts + 1] = "method=" .. T(m.method) end
    if m.via then parts[#parts + 1] = "via=" .. T(m.via) end
    if m.radio then parts[#parts + 1] = "radio=" .. T(m.radio) end
    if m.readback ~= nil then parts[#parts + 1] = "readback=" .. T(m.readback) end
    if m.inputErr then parts[#parts + 1] = "input: " .. T(m.inputErr) end
    return #parts > 0 and ("  " .. table.concat(parts, " ")) or ""
end

local function Money()
    local rec = ns.Mail and ns.Mail.lastMoney
    rec = type(rec) == "table" and rec or {}
    local live = Try("GetSendMailMoney")
    local boxes = "-"
    local g, s, c = _G.SendMailMoneyGold, _G.SendMailMoneySilver, _G.SendMailMoneyCopper
    if MailboxOpen() and type(g) == "table" and type(s) == "table" and type(c) == "table" then
        local ok, text = pcall(function()
            return ("%sg %ss %sc"):format(T(g:GetText()), T(s:GetText()), T(c:GetText()))
        end)
        if ok then boxes = text end
    end
    -- What Send will actually use: the input frame (Blizzard re-reads it on the click).
    local input = "-"
    if MailboxOpen() and type(_G.SendMailMoney) == "table" then
        local got = Try("MoneyInputFrame_GetCopper", _G.SendMailMoney)
        if got ~= nil then input = T(got) end
    end
    local last = "no money mail prepared yet"
    if rec.refused then
        last = "refused: " .. T(rec.refused) .. MoneyDetail(rec, true)
    elseif rec.prepared then
        local since = Since(rec.at)
        last = ("to %s%s"):format(T(rec.to), since and (", " .. Age(since) .. " ago") or "")
        if rec.setterOk == false then last = last .. ("; setter THREW: %s"):format(T(rec.setterErr)) end
        last = last .. MoneyDetail(rec)
    end
    return {
        ("prepared=%s method=%s"):format(T(Floor(rec.prepared)), T(rec.method or "none")),
        ("live: GetSendMailMoney()=%s boxes=%s inputCopper=%s  last: %s"):format(
            live ~= nil and T(live) or "?", T(boxes), input, last),
    }, ("prepared=%s method=%s"):format(T(Floor(rec.prepared)), T(rec.method or "none"))
end

local function Frames()
    local esc = 0
    if type(UISpecialFrames) == "table" then
        for _, name in ipairs(UISpecialFrames) do
            if type(name) == "string" and name:find("^Facteur") then esc = esc + 1 end
        end
    end
    local mm = _G.FacteurMinimapButton
    local minimap = "no"
    if type(mm) == "table" then
        local ok, shown = pcall(function() return mm:IsShown() end)
        minimap = (ok and shown) and "yes" or "hidden"
    end
    local tab = (type(ns.Tabs) == "table" and type(ns.Tabs.Current) == "function")
        and ns.Tabs.Current() or "-"
    -- QM-211: the floating collapse mark is its own fact -- "the window is down
    -- and the mark is up" is the collapsed state, and a paste can tell it from
    -- "the mark never built".
    -- QM-243: the fade the window is actually wearing, so "it is see-through"
    -- arrives with the number (a hand-edited save reads 1.00 here) and with
    -- whether the hover lift is up.
    local fade = "fade = 1.00"
    if type(ns.Fade) == "table" and type(ns.Fade.Report) == "function" then
        local ok, line = pcall(ns.Fade.Report)
        if ok and type(line) == "string" then fade = line end
    end
    return { ("main=%s settings=%s tab=%s minimap=%s collapse=%s esc=%d %s"):format(
        Shown("FacteurFrame"), Shown("FacteurSettings"), tostring(tab), minimap,
        Shown("FacteurCollapseButton"), esc, fade) }
end

--- QM-049: the item tooltip block -- the setting, the hook and its counters, so
--- "nothing shows on hover" can be told apart from "the hook never installed".
local function TooltipState()
    local mod = ns.Tooltip
    if type(mod) ~= "table" or type(mod.State) ~= "function" then
        return { "module missing (UI/Tooltip.lua)" }
    end
    local ok, line = pcall(mod.State)
    if not ok then return { "<state failed: " .. T(line, 120) .. ">" } end
    return { T(line) }
end

local function Overrides()
    local ov = Db().overrides
    local ids = {}
    if type(ov) == "table" then
        for id in pairs(ov) do
            if tonumber(id) then ids[#ids + 1] = tonumber(id) end
        end
    end
    table.sort(ids)
    local shown = {}
    for i = 1, math.min(#ids, MAX_OVERRIDES) do
        local rec = ov[ids[i]]
        rec = type(rec) == "table" and rec or {}
        shown[#shown + 1] = ("%s -> %s [%s]"):format(T(ids[i]), T(rec.verdict), T(rec.to))
    end
    return { ("%d (first %d: %s)"):format(Count(ov), MAX_OVERRIDES,
        #shown > 0 and table.concat(shown, "; ") or "none") }
end

local function Errors()
    local stats = ns.CallStats and ns.CallStats() or nil
    if type(stats) ~= "table" then return { "? (ns.CallStats missing)" } end
    local ring = type(stats.ring) == "table" and stats.ring or {}
    local lines = { ("%d handled by ns.Call since login   missing-api calls=%d"):format(
        Floor(stats.errors), Floor(stats.missing)) }
    local chat = ("%d handled by ns.Call since login, %d missing-api"):format(
        Floor(stats.errors), Floor(stats.missing))

    local function describe(e)
        return ("%s: %s%s%s"):format(T(e.path, 60), T(e.msg, 140),
            (tonumber(e.n) or 1) > 1 and (" x" .. Floor(e.n)) or "",
            e.where and ("  @ " .. T(e.where, 100)) or "")
    end
    local newest = ring[#ring]
    if type(newest) == "table" then
        lines[#lines + 1] = "last: " .. describe(newest)
        chat = chat .. "; last: " .. T(newest.path, 60) .. ": " .. T(newest.msg, 80)
        local shown = 0
        for i = #ring - 1, 1, -1 do
            if shown >= MAX_PREV_ERRORS then break end
            if type(ring[i]) == "table" then
                lines[#lines + 1] = "prev: " .. describe(ring[i])
                shown = shown + 1
            end
        end
    end

    -- APIs that were asked for and are not on this client at all.
    local names = {}
    if type(stats.missingNames) == "table" then
        for name, n in pairs(stats.missingNames) do names[#names + 1] = { name = name, n = n } end
    end
    table.sort(names, function(a, b)
        if a.n == b.n then return a.name < b.name end
        return a.n > b.n
    end)
    if #names > 0 then
        local parts = {}
        for i = 1, math.min(#names, MAX_MISSING_SHOWN) do
            parts[#parts + 1] = ("%s(%dx)"):format(T(names[i].name, 60), Floor(names[i].n))
        end
        lines[#lines + 1] = "missing: " .. table.concat(parts, ", ")
    end
    return lines, chat
end

--- The window's grouping, read from what UI/Main.lua LAST DREW (QM-008): one
--- count per section in display order, what is folded or muted, the filter and
--- the summary line. Read-only: it never redraws or rescans.
local function Sections()
    local main = ns.Main
    local info = type(main) == "table" and type(main.LayoutInfo) == "function" and main.LayoutInfo() or nil
    if type(info) ~= "table" then
        return { "(window not drawn yet - open /fac)" }, "window not drawn yet - open /fac"
    end
    local parts, folded = {}, {}
    -- QM-091: the auction rows the DRAW filed under a Mail header (the
    -- bank-alt rule). Their own verdict is still "auction", so the section
    -- stays a mail section while this counts what rode along -- 0 on the bank
    -- alt itself and with no bank alt set.
    local auctionInMail = 0
    for _, s in ipairs(type(info.sections) == "table" and info.sections or {}) do
        if type(s) == "table" then
            parts[#parts + 1] = ("%s %d"):format(T(s.key, 40), Floor(s.count))
            if s.verdict == "mail" then auctionInMail = auctionInMail + Floor(s.mixedAuction) end
            if s.collapsed then folded[#folded + 1] = T(s.key, 40) end
        end
    end
    local muted = type(info.muted) == "table" and table.concat(info.muted, ",") or ""
    local filter = (type(info.filter) == "string" and info.filter ~= "") and ("\"" .. T(info.filter, 30) .. "\"") or "none"
    local drawn = (" (rows drawn=%d)"):format(Floor(info.rowsShown))
    local dropInfo = type(main.DropInfo) == "function" and main.DropInfo() or "none"
    -- QM-018: what the client sees on the cursor right now -- a drop that does
    -- nothing says here whether the cursor even held an item.
    local curs = type(main.CursorInfo) == "function" and T(main.CursorInfo(), 40) or "?"
    local lines = {
        (#parts > 0 and table.concat(parts, ", ") or "none") .. drawn,
        ("folded=%s muted=%s filter=%s selected=%d drop=%s curs=%s auctionInMail=%d"):format(
            #folded > 0 and table.concat(folded, ",") or "none",
            muted ~= "" and muted or "none", filter, Floor(info.selected), T(dropInfo, 80), curs,
            auctionInMail),
        "window: " .. T(info.summary, 200),
    }
    return lines, (#parts > 0 and table.concat(parts, ", ") or "none") .. drawn
end

--- QM-198: where a side panel's spot came from -- "saved" (the account-wide
--- ns.db.panelPos entry), "player" (this session's drag) or "auto" (placement
--- ran, no save used). A saved entry that was refused names its reason, so a
--- corrupt value is visible in the paste instead of an unexplained position.
local function PosWord(info)
    local word = tostring(info.posFrom or "auto")
    local why = info.posWhy
    if type(why) == "string" and why ~= "" then
        return word .. " why=" .. T(why, 40)
    end
    return word
end

--- The vendor side panel (QM-019), read from what it last drew and what the
--- last sale did. READ-ONLY: it never opens, closes, redraws or sells.
local function VendorPanel()
    local v = ns.VendorPanel
    if type(v) ~= "table" or type(v.Info) ~= "function" then
        return { "no vendor panel module" }, "none"
    end
    local ok, info = Quiet(v.Info)
    if not ok or type(info) ~= "table" then
        return { "panel state unreadable" }, "unreadable"
    end
    local function coin(value)
        local prices = ns.Prices
        if type(prices) == "table" and type(prices.Money) == "function" then
            local okMoney, text = Quiet(prices.Money, tonumber(value) or 0)
            if okMoney and type(text) == "string" and text ~= "" then return text end
        end
        return (tostring(tonumber(value) or 0) .. "c")
    end
    local lines = {
        ("shown=%s side=%s anchored=%s retry=%s vendRows=%d value=%s sold=%d merchantOpen=%s clicks=%d kept=%d blocked=%s cache=%d/%d pos=%s"):format(
            B(info.shown), T(info.side or "none"), T(info.anchored or "none"), T(info.retryTicks),
            Floor(info.rows), T(coin(info.value)),
            Floor(info.sold), B(info.merchantOpen), Floor(info.clicks), Floor(info.kept),
            T(info.lastBlock or "-", 60),
            Floor(info.cacheHits), Floor(info.cacheScans), PosWord(info)),
    }
    local last = type(info.lastSale) == "table" and info.lastSale or nil
    if last then
        lines[#lines + 1] = ("lastSale: %s x%d bag %s slot %s worth %s took=%s"):format(
            T(last.name, 40), Floor(last.count), T(last.bag), T(last.slot),
            T(coin(last.worth)), B(last.took))
    else
        lines[#lines + 1] = "lastSale: none yet"
    end
    -- QM-025: what the last RIGHT-click kept (a player override, not a sale).
    local kept = type(info.lastKeep) == "table" and info.lastKeep or nil
    if kept then
        lines[#lines + 1] = ("lastKeep: %s #%s"):format(T(kept.name, 40), Floor(kept.itemID))
    else
        lines[#lines + 1] = "lastKeep: none yet"
    end
    -- QM-186: the confirmed bulk sale -- its tally, and why it stopped when it
    -- did. `pending` is the offer on screen (nil = no confirmation open).
    local batch = type(info.lastSellAll) == "table" and info.lastSellAll or nil
    if batch then
        lines[#lines + 1] = ("sellAll: sold %s of %s worth %s pending=%s stopped=%s"):format(
            Floor(batch.sold), Floor(batch.asked), T(coin(batch.value)),
            T(info.pending or "-"), T(batch.stopped or "-", 48))
    else
        lines[#lines + 1] = ("sellAll: none yet pending=%s"):format(T(info.pending or "-"))
    end
    local parts = {}
    for _, d in ipairs(type(info.list) == "table" and info.list or {}) do
        parts[#parts + 1] = ("%s x%d"):format(T(d.name, 40), Floor(d.total))
    end
    lines[#lines + 1] = "rows: " .. (#parts > 0 and table.concat(parts, ", ") or "none")
    local chat = ("shown=%s side=%s rows=%d"):format(B(info.shown), T(info.side or "none"), Floor(info.rows))
    return lines, chat
end

--- The AH helper panel (QM-094), read from what it last drew and did. READ-ONLY:
--- it never builds, opens, draws or re-judges anything, so a dead drag or an
--- empty panel is visible without a screenshot.
local function AuctionPanel()
    local v = ns.AuctionPanel
    if type(v) ~= "table" or type(v.Info) ~= "function" then
        return { "no auction panel module" }, "none"
    end
    local ok, info = Quiet(v.Info)
    if not ok or type(info) ~= "table" then
        return { "panel state unreadable" }, "unreadable"
    end
    local line = ("shown=%s side=%s rows=%d picked=%d recat=%d blocked=%s ahOpen=%s w=%d need=%d cap=%d clipped=%d buyrows=%d bought=%d icons pending=%d asked=%d pos=%s"):format(
        B(info.shown), T(info.side or "none"), Floor(info.rows), Floor(info.picked),
        Floor(info.recat), T(info.lastBlock or "-", 60), B(info.ahOpen),
        Floor(info.w), Floor(info.need), Floor(info.cap), Floor(info.clipped),
        -- QM-174: the market view (market/bars/lines) and the scan spinner
        -- (scanning/phase) are gone from the panel -- Midas owns the data.
        -- QM-147: the shortfall block -- the rows the bank alt can buy and the
        -- units this session has paid for (a purchase arrives by mail).
        Floor(info.buyRows), Floor(info.bought),
        -- QM-165: the shortfall rows still waiting for their icon, and the load
        -- requests asked for (a row whose "?" is final stops counting here).
        Floor(info.iconsPending), Floor(info.iconsAsked), PosWord(info))
    local chat = ("shown=%s rows=%d picked=%d recat=%d"):format(
        B(info.shown), Floor(info.rows), Floor(info.picked), Floor(info.recat))
    return { line }, chat
end

--- QM-176: the GOLD tab is retired -- Midas tracks net worth across every
--- character and keeps the profit-and-loss ledger. The old `gold:` (purse
--- ledger) and `goldgraph:` (samples, projection, chart) sections are one line
--- now, so a dump still answers "where did the gold go" without pretending this
--- addon measures it.
--- READ-ONLY: it reads nothing at all.
local function GoldRetired()
    local line = "retired - see Midas (net worth + /midas trades)"
    return { line }, line
end

--- QM-069: a device-pixel count for the dump -- "16" when it is whole, "16.5"
--- when uiScale leaves it fractional (a rounded "17" would be a lie the next
--- reader has to re-derive).
local function DevicePx(v)
    v = tonumber(v) or 0
    local whole = math.floor(v + 0.5)
    if math.abs(v - whole) < 0.05 then return ("%d"):format(whole) end
    return ("%.1f"):format(v)
end

--- QM-069: where the header mark actually is -- the one line that answers "I
--- still can't see the logo" from a paste instead of a screenshot. Size in UI
--- units, top-left corner in window coordinates, and the size in DEVICE pixels
--- (the unit the player's uiScale eats). READ-ONLY: it reads what BuildHeader
--- recorded and the built texture's own size; it never builds, moves or redraws.
--- QM-075: it also states the COVERABILITY facts -- draw layer/sublevel, the
--- host frame's level next to the window's, the host's mouse state (it must be
--- off, or the title band stops dragging) and whether the mark is shown -- so a
--- fourth report is answered by the line, not by another round of guessing.
local function HeaderMark()
    local main = ns.Main
    if type(main) ~= "table" or type(main.HeaderMarkInfo) ~= "function" then
        return { "mark: no header module" }, "no module"
    end
    local ok, info = pcall(main.HeaderMarkInfo)
    if not ok or type(info) ~= "table" then
        return { "mark: " .. (ok and "window not built yet - open /fac, then /fac debug" or "unreadable") },
            "not built"
    end
    -- QM-229: the last fact the line answers is the ART the badge draws (the
    -- 128px master's file name). The plate and the serif face are retired, so an
    -- ink word and a font name would be answers about a badge that no longer
    -- exists.
    local art = tostring(info.art or "?")
    art = art:match("([^\\]+)$") or art
    local line = ("mark %.1fx%.1f UI at (%.1f, %.1f) -> %s device px, %s/%d, level %d (frame %d), host mouse=%s, shown=%s, art=%s"):format(
        tonumber(info.w) or 0, tonumber(info.h) or 0,
        tonumber(info.left) or 0, tonumber(info.top) or 0,
        DevicePx(info.device),
        tostring(info.layer or "?"), Floor(info.sublevel),
        Floor(info.hostLevel), Floor(info.frameLevel),
        info.mouse and "on" or "off", info.shown and "true" or "false",
        art)
    return { line }, line
end

--- QM-080: the Orders tab's one line. `orders: off` while the feature flag is
--- off (so a "where is the tab" report is answered by the paste), otherwise the
--- open count and the bill -- and the honesty counters. READ-ONLY: it reads the
--- model and never scans, mails or prices anything.
local function OrdersLine()
    local orders = ns.Orders
    if type(orders) ~= "table" or type(orders.Line) ~= "function" then
        return { "orders: off (module missing)" }, "off"
    end
    local ok, line = pcall(orders.Line)
    line = ok and tostring(line) or ("orders: unreadable (" .. tostring(line) .. ")")
    local lines = { line }
    -- QM-212: the ONE Auctionator list this addon owns, as the saved table holds
    -- it right now -- `present=N items`, `absent`, or why it cannot be read. A
    -- stale `Facteur orders` record is then visible in a paste instead of being
    -- inferred from Auctionator's own window.
    local shop = ns.ShopList
    if type(shop) == "table" and type(shop.DebugLine) == "function" then
        local okL, lline = pcall(shop.DebugLine)
        lines[#lines + 1] = okL and tostring(lline)
            or ("orders: Auctionator list unreadable (" .. tostring(lline) .. ")")
    end
    -- QM-082: the recipe half answers the one question a bug report needs: did
    -- the client give us the tracked list and the schematics, and was the
    -- profession page open at the time? One paste settles it.
    local recipes = ns.Recipes
    if type(recipes) == "table" and type(recipes.Line) == "function" then
        local okR, rline = pcall(recipes.Line)
        lines[#lines + 1] = okR and tostring(rline)
            or ("recipes: unreadable (" .. tostring(rline) .. ")")
    end
    return lines, line
end

-- ------------------------------------------------------------------ QM-125: market
--- QM-174: the scan recorder is retired -- Midas owns market data -- so this
--- section is the IMPORT state (QM-173's line) plus the two facts that remain
--- of the old module: the recorder switch (it gates the own-auction log now)
--- and how many legacy scans are still stored on disk. The session / seen /
--- pending / storage / read-cost numbers died with the recorder. READ-ONLY and
--- idempotent: Market.Status() asks the client nothing, so two dumps of the
--- same second are byte-identical.
local function MarketLine()
    local market = ns.Market
    if type(market) ~= "table" or type(market.Status) ~= "function" then
        return { "market module not loaded (Logic/Market.lua)" }
    end
    local ok, st = pcall(market.Status)
    if not ok or type(st) ~= "table" then
        return { "unreadable (" .. T(st, 80) .. ")" }
    end
    local lines = {}
    lines[1] = ("recorder=%s (Posting's stored-scan median)  stored scans=%s (legacy, offered to Midas)"):format(
        st.on and "ON" or "OFF", T(st.scans))
    -- QM-173: the one-way Midas import. registered/fp/keys/rows are what Facteur
    -- OFFERED; `ack=` appears only when Midas's IMPORT_COMPLETE callback fired.
    -- READ-ONLY: it reads the saved scans and module state, never Midas's store.
    if type(market.ImportLine) == "function" then
        local okImp, imp = Quiet(market.ImportLine)
        lines[#lines + 1] = okImp and tostring(imp)
            or ("midas import: unreadable (" .. T(imp, 80) .. ")")
    else
        lines[#lines + 1] = "midas import: module line missing"
    end
    return lines, ("recorder=%s scans=%s"):format(st.on and "ON" or "OFF", T(st.scans))
end

-- --------------------------------------------------------------- QM-175: posts
--- RETIRED (QM-126 -> QM-175): the own-auction log is gone. Its records, its
--- events and this section's measurements were a second copy of what Midas
--- keeps (a profit-and-loss ledger read from auction mail, with `GetTradeStats`
--- and `GetNetWorth`), so the log and its numbers went with it. The section
--- stays as ONE line, so a player who used to read `posts` here is pointed at
--- the addon that owns the record now instead of at a label that vanished.
local function PostsLine()
    return { "retired - see Midas (/midas trades)" }
end

-- -------------------------------------------------------------- QM-132: posting
--- Posting step one: the master switch, the duration set the client answered and
--- which rule fired, the undercut and the last pre-flight sentence. READ-ONLY and
--- idempotent: Posting.Status() reads the saved table and module state, and the
--- client was asked ONCE a session (the resolved memo), so a second dump is
--- byte-identical and no ns.Call counter moves.
local function PostingLine()
    local post = ns.Posting
    if type(post) ~= "table" or type(post.Status) ~= "function" then
        return { "posting module not loaded (Logic/Posting.lua)" }
    end
    local ok, st = pcall(post.Status)
    if not ok or type(st) ~= "table" then
        return { "unreadable (" .. T(st, 80) .. ")" }
    end
    local cut = math.floor((tonumber(st.cut) or 0) * 100 + 0.5)
    local lines = {}
    lines[1] = ("switch=%s  toon=%s  quote rule=row-undercut  undercut=%s  AH cut=%d%%"):format(
        st.on and "ON" or "OFF", T(st.key), T(st.undercut), cut)
    lines[2] = ("duration set=%s  rule=%s  posts at %sh (index %s)  deposit(1)=%s deposit(3)=%s"):format(
        T(st.set), T(st.rule), T(st.hours), T(st.index),
        tonumber(st.d1) and T(st.d1) or "-", tonumber(st.d3) and T(st.d3) or "-")
    lines[3] = ("min price vs vendor=%s  pending post=%s"):format(
        B(st.minVendor), B(st.pending))
    lines[4] = "last pre-flight=" .. (type(st.last) == "string" and st.last or "none yet")
    -- QM-153: the plan line -- price source, the median it would post at, the
    -- deposit and every gate that was checked. It is the LAST plan a caller
    -- computed (Posting.Status carries it): the dump never plans one itself,
    -- because a plan asks the client for a deposit and a dump asks nothing.
    local plan = type(st.plan) == "table" and st.plan or nil
    local cash = (type(ns.Prices) == "table" and type(ns.Prices.Money) == "function")
        and ns.Prices.Money or function(c) return T(c) .. "c" end
    if plan then
        local gates = type(plan.gates) == "table" and table.concat(plan.gates, " | ") or ""
        lines[5] = ("plan: item=%s x%s at %s per unit  source=%s price=%s%s  deposit=%s  at %sh%s  gates: %s"):format(
            T(plan.itemID), T(plan.units), T(cash(plan.unitPrice)), T(plan.source),
            T(plan.priceSource or plan.source),
            plan.staleH and ("  stale " .. T(plan.staleH) .. " h") or "",
            T(cash(plan.deposit)), T(plan.hours),
            plan.override and "  (shift override: a money floor was overridden)" or "",
            gates ~= "" and gates or "none")
    elseif type(st.planWhy) == "string" then
        lines[5] = "plan: refused - " .. T(st.planWhy)
    else
        lines[5] = "plan: none yet (a caller must plan a row: QM-154's button)"
    end
    -- QM-164: the last row PRESS's outcome (posted / filled / refused + why).
    -- READ-ONLY: the panel's Info() is counter-free and asks the client nothing,
    -- so a second dump is byte-identical.
    local panel = ns.AuctionPanel
    local press
    if type(panel) == "table" and type(panel.Info) == "function" then
        local okP, info = pcall(panel.Info)
        press = okP and type(info) == "table" and info.lastPost or nil
    end
    if type(press) == "table" then
        local what
        if press.mode == "posted" then
            what = ("posted %s x%s at %s per unit via %s"):format(
                T(press.name), T(press.units), T(cash(press.unitPrice)), T(press.call))
        elseif press.mode == "filled" then
            what = ("filled the sell frame with %s per unit for %s x%s"):format(
                T(cash(press.unitPrice)), T(press.name), T(press.units))
        else
            what = "refused - " .. T(press.why)
        end
        if type(press.settled) == "string" then what = what .. "  (" .. T(press.settled) .. ")" end
        lines[6] = "press: " .. what
    else
        lines[6] = "press: none yet (left-click a row: one press, one auction)"
    end
    return lines, ("posting=%s set=%s rule=%s undercut=%s hours=%s plan=%s press=%s last=%s"):format(
        st.on and "ON" or "OFF", T(st.set), T(st.rule), T(st.undercut), T(st.hours),
        plan and T(plan.source) or (type(st.planWhy) == "string" and "refused" or "none"),
        type(press) == "table" and T(press.mode or "refused") or "none",
        type(st.last) == "string" and T(st.last) or "-")
end

-- ------------------------------------------------------------ QM-122: item index
--- The name index's own state: what each pool produced, how many names are
--- cached, what is still waiting for the client, and what a build/tick costs.
--- QM-161: `known=` is the number of names the + ORDER search can match right
--- now (the count its no-match sentence quotes), and the ah pool reads ON by
--- default -- its provenance (Auctionator's price keys) sits on the pools line.
--- READ-ONLY and idempotent: Index.Status() reads module state and the saved
--- table, never the client, so a second dump is byte-identical and no ns.Call
--- counter moves (the `use:` line lesson).
local function ItemIndexLine()
    local index = ns.ItemIndex
    if type(index) ~= "table" or type(index.Status) ~= "function" then
        return { "item index module not loaded (Logic/ItemIndex.lua)" }
    end
    local ok, st = pcall(index.Status)
    if not ok or type(st) ~= "table" then
        return { "unreadable (" .. T(st, 80) .. ")" }
    end
    local pools = type(st.pools) == "table" and st.pools or {}
    local lines = {}
    lines[1] = ("built=%s  indexed=%s  names=%s/%s  known=%s  pending=%s  pruned=%s"):format(
        st.built and "yes" or "no", T(st.indexed), T(st.names), T(st.cap), T(st.known),
        T(st.pending), T(st.pruned))
    lines[2] = ("pools  bags=%s  recipe=%s  order=%s  ah=%s  (%s)"):format(
        T(pools.bags), T(pools.recipe), T(pools.order), T(pools.ah),
        st.auc and "ah pool ON (Auctionator price keys, default)"
            or "ah pool off (itemindex_auc=false)")
    -- QM-231: the pass's own state. `unnameable` is what the client could not
    -- name after the WHOLE pool was asked, `exhausted` says the pass is over
    -- (so "pending=0" is terminal, not a stall), `cursor` is where a /reload
    -- resumes, and `builds`/`paints` are the two counters the player's CPU
    -- report is about -- a rebuild loop or a repaint per learned name.
    lines[3] = ("drip  cursor=%s/%s (id %s)  unnameable=%s  exhausted=%s  ah names=%s/%s  persisted=%s"):format(
        T(st.cursor), T(st.indexed), T(st.cursorId), T(st.unnameable),
        st.exhausted and "yes" or "no", T(st.ahNames), T(st.ahCap), T(st.cursorMark))
    lines[4] = ("worker  asks=%s/tick each %ss  build=%sms  worst tick=%sms  builds=%s  paints=%s  (harness clock is not the client's)"):format(
        T(st.perTick), T(st.tick), st.lastBuildMs, st.worstFrameMs, T(st.builds), T(st.paints))
    local notes = type(st.notes) == "table" and table.concat(st.notes, "; ") or ""
    lines[5] = ("stamp  %s%s%s"):format(
        type(st.stamp) == "string" and st.stamp or "-",
        notes ~= "" and ("  notes: " .. notes) or "",
        st.err and ("  last error: " .. T(st.err, 80)) or "")
    return lines, ("itemindex built=%s indexed=%s names=%s pending=%s"):format(
        st.built and "yes" or "no", T(st.indexed), T(st.names), T(st.pending))
end

-- ------------------------------------------------------------------ QM-146: buy
--- The floor-shortfall buy logic's own state: which items the floors are short
--- of and by how many units, the last quote (units, cost, source) and the last
--- refusal, which names the gate that fired. READ-ONLY and idempotent: it reads
--- Buy's session state and Judge's memoised stock pass, never the client.
---
--- QM-156: `short items=N` counts FLOOR SHORTFALLS (Buy.List, the same rows the
--- buy surface draws), never "items whose quote happened to succeed" -- the bank
--- alt printed `short items=0` while the LOW STOCK notice above it said 3 items
--- and 28 short. Every listed item that cannot be bought right now wears its gate
--- sentence on the `why:` line, so a refusal is never silent.
local function BuyLine()
    local buy = ns.Buy
    if type(buy) ~= "table" or type(buy.Status) ~= "function" then
        return { "buy module not loaded (Logic/Buy.lua)" }
    end
    local ok, st = pcall(buy.Status)
    if not ok or type(st) ~= "table" then
        return { "unreadable (" .. T(st, 80) .. ")" }
    end
    local rows = type(st.rows) == "table" and st.rows or {}
    local parts, whys, shown = {}, {}, math.min(#rows, 6)
    for i = 1, shown do
        local r = rows[i]
        parts[#parts + 1] = ("%s short %s of %s"):format(T(r.id), T(r.want), T(r.floor))
        if type(r.why) == "string" and r.why ~= "" then
            whys[#whys + 1] = ("%s %s"):format(T(r.id), T(r.why))
        end
    end
    if #rows > shown then parts[#parts + 1] = ("+%d more"):format(#rows - shown) end
    local lines = {}
    lines[1] = ("short items=%s  price cap=%sx the market line  line max age=%sd%s"):format(
        T(#rows), T(st.mult), T(math.floor((tonumber(st.maxAge) or 0) / 86400)),
        (tonumber(st.unknown) or 0) > 0 and ("  unknown items=" .. T(st.unknown)) or "")
    lines[2] = "short: " .. (#parts > 0 and table.concat(parts, " | ") or "none")
    lines[3] = "why: " .. (#whys > 0 and table.concat(whys, " | ") or "none")
    local q = type(st.quote) == "table" and st.quote or nil
    if q then
        lines[4] = ("last quote: item %s want=%s units=%s cost=%sc via %s rows=%s%s"):format(
            T(q.itemID), T(q.want), T(q.units), T(q.cost), T(q.source),
            T(#(type(q.rows) == "table" and q.rows or {})),
            q.overshoot and " (a whole stack overshoots)" or "")
    else
        lines[4] = "last quote: none yet"
    end
    lines[5] = ("last refusal=%s  (quotes=%s refusals=%s asks=%s passes=%s unreadable rows=%s)"):format(
        type(st.last) == "string" and (T(st.lastKind) .. ": " .. st.last) or "none yet",
        T(st.quotes), T(st.refusals), T(st.asked), T(st.passes), T(st.unreadable))
    return lines, ("buy short=%s cap=%sx last=%s"):format(T(#rows), T(st.mult),
        type(st.last) == "string" and T(st.last) or "-")
end

--- QM-183: what the equipment-set snapshot holds. The four numbers a field
--- report needs: did the client answer at all (`api=`), how many sets it
--- enumerated, how many of those it could read, and how many item ids are
--- protected. READ-ONLY: it prints Equip.Info() and never re-enumerates, so
--- looking at the dump cannot move the verdicts it prints.
local function EquipLine()
    local equip = ns.Equip
    if type(equip) ~= "table" or type(equip.Info) ~= "function" then
        return { "equip module not loaded (Logic/Equip.lua)" }
    end
    local ok, info = pcall(equip.Info)
    if not ok or type(info) ~= "table" then
        return { "unreadable (" .. T(info, 80) .. ")" }
    end
    local line = ("api=%s sets=%s read=%s ids=%s"):format(
        T(info.api), T(info.sets), T(info.read), T(info.ids))
    if type(info.why) == "string" and info.why ~= "" then
        line = line .. ("  why=%s"):format(T(info.why, 60))
    end
    return { line }, line
end

--- QM-189: the BANK category's one line. `bank: off` while the feature flag is
--- off (so a "where is the chip" report is answered by the paste); otherwise the
--- verdict plus the one structural fact a bug report needs: it has no
--- destination. READ-ONLY -- it asks the same reader the verdict does.
local function BankLine()
    local judge = ns.Judge
    local on = type(judge) == "table" and type(judge.BankOn) == "function"
        and judge.BankOn() or false
    if not on then return { "off" }, "off" end
    return { "on  (verdict=bank, no destination)" }, "on"
end

--- QM-190: the bank SIDE PANEL's one line -- a different fact from the `bank`
--- category line above (that one is the verdict + switch; this one is the window
--- beside the banker). Flag off = `off (not built)`. READ-ONLY: it asks the
--- panel's Info(), which never builds, never scans and never moves a counter.
local function BankPanelLine()
    local panel = ns.BankPanel
    if type(panel) ~= "table" or type(panel.Info) ~= "function" then
        return { "not loaded (UI/Bank.lua)" }, "missing"
    end
    local ok, info = Quiet(panel.Info)
    if not ok or type(info) ~= "table" then
        return { "unreadable" }, "unreadable"
    end
    if not info.flag then return { "off (not built)" }, "off" end
    local bags = {}
    for _, bag in ipairs(type(info.bags) == "table" and info.bags or {}) do
        bags[#bags + 1] = tostring(bag)
    end
    -- a bank window the panel cannot name is the one fact a paste must carry:
    -- EllesmereUI reparents Blizzard's BankFrame, so "none-shown" is informative.
    local win = info.frameName
    if type(win) ~= "string" or win == "" then win = info.bankOpen and "?" or "none" end
    -- QM-237: RETRIEVE holds the demand rows only, so there is no staged
    -- count to print beside them -- `take` IS the pile.
    local line = ("shown=%s side=%s frame=%s bankOpen=%s bags=%s store=%s take=%s items/%s units moved=%s kept=%s clicks=%s blocked=%s cache=%s/%s"):format(
        B(info.shown), T(info.side or "none"), T(win), B(info.bankOpen),
        #bags > 0 and table.concat(bags, ",") or "none",
        T(info.store), T(info.take), T(info.takeUnits),
        T(info.moved), T(info.kept), T(info.clicks),
        T(info.lastBlock or "-", 60), T(info.cacheHits), T(info.cacheScans))
    local last = type(info.lastMove) == "table" and info.lastMove or nil
    if last then
        line = line .. ("  lastMove: %s x%s -> %s left=%s"):format(
            T(last.name, 32), T(last.count), T(last.side), T(last.left))
    end
    -- QM-236: the third pile's only click, so the next paste answers "did the
    -- take fire, and for whom" without a second question.
    local took = type(info.lastTake) == "table" and info.lastTake or nil
    if took then
        line = line .. ("  lastTake: %s x%s -> bags for %s left=%s"):format(
            T(took.name, 32), T(took.count), T(took.toon or "-"), T(took.left))
    end
    return { line }, ("shown=%s store=%s take=%s items/%s units"):format(
        B(info.shown), T(info.store), T(info.take), T(info.takeUnits))
end

--- QM-197: the RESIZE answer -- the live window size, the floor/ceiling the
--- addon stated to the client, whether SetResizeBounds was accepted, whether the
--- grip exists, and the last clamp that fired. One line, so "it will not resize"
--- names which of the four refused. Read-only: it never resizes or redraws.
--- QM-232: with the kill switch off the line LEADS with `off (flag)` and prints
--- only what is still true (the window, the drag counter -- which stays 0 -- and
--- the layout count): resizable/bounds/grip are not facts worth asking about
--- when there is no path to a size at all.
local function ResizeLine()
    local main = ns.Main
    local info = type(main) == "table" and type(main.resizeInfo) == "table" and main.resizeInfo or nil
    if not info then return { "(no Main module - the window is not built)" }, "no Main module" end
    local on = type(main.ResizeOn) == "function" and main.ResizeOn() and true or false
    if not on then
        local off = ("off (flag), window %sx%s drags=%d layouts=%d"):format(
            Floor(info.w), Floor(info.h), Floor(info.drags), Floor(info.layouts))
        if type(info.clamped) == "string" and info.clamped ~= "" then
            off = off .. (", clamped=%s"):format(T(info.clamped, 32))
        end
        return { off }, off
    end
    local line = ("window %sx%s min %sx%s max %sx%s"):format(
        Floor(info.w), Floor(info.h), Floor(info.minW), Floor(info.minH),
        Floor(info.maxW), Floor(info.maxH))
    line = line .. (", resizable=%s bounds=%s grip=%s drags=%d layouts=%d"):format(
        info.resizable and "yes" or "no", info.bounds and "yes" or "no",
        (type(main.grip) == "table") and "yes" or "no", Floor(info.drags), Floor(info.layouts))
    if type(info.clamped) == "string" and info.clamped ~= "" then
        line = line .. (", clamped=%s"):format(T(info.clamped, 24))
    end
    return { line }, line
end

local SECTIONS = {
    { "client", Client }, { "player", Player }, { "zone", Zone }, { "roles", Roles },
    { "equip", EquipLine },
    { "bank", BankLine },
    { "bankpanel", BankPanelLine },
    { "keep", Keep }, { "stock", Stock }, { "scan", Scan }, { "verdicts", Verdicts }, { "de", DisenchantNumbers }, { "wear", Wear }, { "upgrade", UpgradeTally }, { "sections", Sections },
    { "resize", ResizeLine },
    { "header", HeaderMark },
    { "orders", OrdersLine },
    -- QM-199: the buy section reads MARKET PRICES (each short row's current
    -- line), and a price read lands in the same per-item tally the `prices`
    -- section prints. Printing `prices` first made two dumps of one second
    -- differ (the second build showed the buy pass's own reads). Buy first, so
    -- the tally `prices` prints is the one the dump has already finished moving.
    { "buy", BuyLine },
    { "prices", Prices }, { "mail", Mail }, { "vendor", VendorPanel }, { "ahpanel", AuctionPanel }, { "money", Money },
    { "gold", GoldRetired },
    { "market", MarketLine },
    { "posts", PostsLine },
    { "posting", PostingLine },
    { "itemindex", ItemIndexLine },
    { "tooltip", TooltipState }, { "frames", Frames }, { "overrides", Overrides }, { "errors", Errors },
}

local function Label(name)
    return name .. string.rep(" ", math.max(0, LABEL_W - #name)) .. ": "
end

-- ------------------------------------------------------------------- mail block

local function MailBlock()
    local lines = { "--- mail: last Fill() attempt ---" }
    local function add(label, text) lines[#lines + 1] = Label(label) .. text end
    local fill = ns.Mail and ns.Mail.lastFill
    if type(fill) ~= "table" then
        add("attempt", "none yet this session (press Fill mail or /fac mail at a mailbox)")
    else
        local since = Since(fill.at)
        add("attempt", ("%s  to=%s  wanted=%s fit=%s/%s"):format(
            since and (Age(since) .. " ago") or "?", T(fill.to),
            fill.wanted ~= nil and T(fill.wanted) or "?",
            fill.fit ~= nil and T(fill.fit) or "?",
            ns.Mail and ns.Mail.ATTACHMENTS and T(ns.Mail.ATTACHMENTS) or "12"))
        if fill.refused then
            add("result", "refused: " .. T(fill.refused))
        elseif fill.result then
            add("result", T(fill.result))
        else
            add("result", "still running (or interrupted before it finished)")
        end
        -- QM-103: rows the fill refused to attach because the item is soulbound.
        -- Read-only: the count and the sentence come from the attempt it made.
        if tonumber(fill.refusedBound) and tonumber(fill.refusedBound) > 0 then
            add("bound", ("refusedBound=%s%s"):format(Floor(fill.refusedBound),
                fill.boundWhy and ("  " .. T(fill.boundWhy)) or ""))
        end
        -- QM-159: the player's rule -- a conjured row is refused at the gate and
        -- never attached. The count is THIS SESSION's total (it lives on the
        -- module, so the next fill overwriting lastFill cannot hide it); the
        -- sentence is the last one that fired. Read-only.
        local conjuredSession = tonumber(ns.Mail and ns.Mail.conjuredRefused) or 0
        add("conjured", ("refusedConjured=%s this session%s"):format(Floor(conjuredSession),
            fill.conjuredWhy and ("  last: " .. T(fill.conjuredWhy)) or ""))
        for _, step in ipairs(type(fill.steps) == "table" and fill.steps or {}) do
            local where = step.bag and ("bag %s slot %s"):format(T(step.bag), T(step.slot))
                or "no stack found"
            local splitNote = step.split and ("  split %s%s"):format(
                T(step.wantCount),
                step.splitBag and (" -> bag %s slot %s"):format(T(step.splitBag), T(step.splitSlot)) or "")
                or ""
            add("slot", ("#%s %s [%s]%s  picked=%s%s%s  -> %s"):format(
                T(step.n), where, T(LinkName(step.link), 50), splitNote,
                step.picked == nil and "-" or B(step.picked),
                step.attachSlot and ("  mail slot %s"):format(T(step.attachSlot)) or "",
                step.click and ("  %s  cursor-after=%s"):format(T(step.click, 90),
                    step.cursorAfter and "HELD" or "empty") or "",
                T(step.result or "no result")))
        end
        if fill.slotsFilledAfter ~= nil then
            add("slots", ("filled right after the fill: %s/%s"):format(
                T(fill.slotsFilledAfter), ns.Mail and T(ns.Mail.ATTACHMENTS) or "12"))
        end
        -- QM-010: the surplus that rode the same mail (nil when the recipient
        -- was not the bank alt, or nothing was over the keep).
        if fill.money ~= nil then
            add("gold on mail", ("%s copper rides this mail - one Send covers both"):format(T(fill.money)))
        elseif fill.moneyWhy then
            add("gold on mail", "not applied: " .. T(fill.moneyWhy))
        end
    end
    local m = ns.Mail and ns.Mail.lastMoney
    if type(m) ~= "table" then
        add("money", "no money mail prepared yet this session")
    elseif m.refused then
        add("money", ("refused: %s  (asked %s copper for %s)%s"):format(
            T(m.refused), T(m.copper), T(m.to), MoneyDetail(m, true)))
    else
        add("money", ("method=%s copper=%s to=%s%s%s"):format(T(m.method), T(m.prepared),
            T(m.to), m.setterOk == false and ("  setter THREW: " .. T(m.setterErr)) or "",
            MoneyDetail(m)))
    end
    -- QM-100: what the bank alt mailed to this toon (the "never send back" ledger).
    -- Read-only: Mail:SentLine creates, prunes and writes nothing.
    local okSent, sentText = false, nil
    if ns.Mail and type(ns.Mail.SentLine) == "function" then
        okSent, sentText = pcall(ns.Mail.SentLine, ns.Mail)
    end
    add("sent", okSent and type(sentText) == "string" and sentText or "none")
    lines[#lines + 1] = "--- end mail ---"
    return lines
end

-- -------------------------------------------------------------------- collect

local function WantsMail(arg)
    if arg == "mail" then return true end
    return type(arg) == "table" and arg.mail == true
end

--- Everything the dump says, as data: { header, sections = {{name, lines, chat}},
--- mail = {lines}|nil }. Never throws.
local function Collect(arg)
    local last = type(ns.Judge) == "table" and type(ns.Judge.last) == "table" and ns.Judge.last or nil
    local ctx = { last = last, rows = last and type(last.rows) == "table" and last.rows or nil }

    local version = ns.version
    local fromToc = Try("C_AddOns.GetAddOnMetadata", "Facteur", "Version")
    if type(fromToc) == "string" and fromToc ~= "" then
        version = fromToc
        if ns.version and ns.version ~= fromToc then version = fromToc .. " (core " .. T(ns.version) .. ")" end
    end

    local out = { header = ("=== Facteur %s debug ==="):format(T(version)), sections = {} }
    -- QM-138: the Lua that is RUNNING next to the toc the client READ -- the two
    -- differ after a hot file swap without /reload, which is how a stale build
    -- looked like a fresh bug. `build` is the client build, so a paste says which
    -- client it came from. Try() is counter-free, so the dump stays idempotent.
    local build = Try("GetBuildInfo")
    out.loaded = Label("loaded") .. ("%s  toc=%s  build=%s"):format(
        T(ns.version),
        (type(fromToc) == "string" and fromToc ~= "") and fromToc or "?",
        T(build))
    for _, def in ipairs(SECTIONS) do
        local ok, lines, chat = pcall(def[2], ctx)
        if not ok or type(lines) ~= "table" then
            lines, chat = { "<section failed: " .. T(ok and "no lines" or lines, 120) .. ">" }, nil
        end
        out.sections[#out.sections + 1] = { name = def[1], lines = lines, chat = chat }
    end
    if WantsMail(arg) then
        local ok, lines = pcall(MailBlock)
        out.mail = ok and lines or { "<mail block failed: " .. T(lines, 120) .. ">" }
    end
    return out
end

local function Join(dump)
    local lines = { dump.header }
    if type(dump.loaded) == "string" then lines[#lines + 1] = dump.loaded end
    for _, s in ipairs(dump.sections) do
        for i, line in ipairs(s.lines) do
            lines[#lines + 1] = (i == 1 and Label(s.name) or CONT) .. tostring(line)
        end
    end
    lines[#lines + 1] = "=== end ==="
    if dump.mail then
        for _, line in ipairs(dump.mail) do lines[#lines + 1] = line end
    end
    return table.concat(lines, "\n")
end

--- The dump as one multi-line string. Never throws; section order is fixed:
--- client, player, zone, roles, keep, stock, scan, verdicts, sections,
--- header, prices, mail, vendor, ahpanel, money, gold, frames,
--- overrides, errors.
function Debug.Build(arg)
    local ok, text = pcall(function() return Join(Collect(arg)) end)
    if ok and type(text) == "string" then return text end
    return "=== Facteur debug ===\n(the dump itself failed: " .. T(text, 200) .. ")\n=== end ==="
end

-- ----------------------------------------------------------------------- chat

local function Say(line)
    local fn = rawget(_G, "print")
    if type(fn) == "function" then pcall(fn, PREFIX .. tostring(line)) end
end

--- One chat line per section (the list sections are summarised; the copy
--- window has everything), then the mail block line by line.
local function SayDump(dump)
    Say(dump.header)
    for _, s in ipairs(dump.sections) do
        local text = s.chat
        if type(text) ~= "string" then text = table.concat(s.lines, "  ") end
        Say(Label(s.name) .. text)
    end
    Say("=== end ===")
    if dump.mail then
        for _, line in ipairs(dump.mail) do Say(line) end
    end
end

-- --------------------------------------------------------------------- window

local win   -- { frame, edit, scroll, text, arg }
local WIN_W, WIN_H = 620, 460
local EDIT_W = WIN_W - 70

-- Skin through EllesmereUI when it is there (UI/Eui.lua is pcall'd inside); a
-- missing Eui module must not stop the window opening.
local function Skin(kind, frame)
    local eui = ns.Eui
    if type(eui) == "table" and type(eui[kind]) == "function" then pcall(eui[kind], frame) end
end

local function CopyOut()
    if not win then return end
    local edit = win.edit
    pcall(function() edit:SetFocus() edit:HighlightText() end)
    local fn = rawget(_G, "CopyToClipboard")
    if type(fn) ~= "function" then
        Say("no clipboard call on this client - the text is selected: press Ctrl+C")
        return
    end
    -- CopyToClipboard is a restricted call; a button click is the hardware
    -- event it wants. If it refuses, the text is already selected for Ctrl+C.
    local ok, res = pcall(fn, win.text or "")
    if ok then
        Say(("copied %s characters to the clipboard (if paste comes up empty: Ctrl+C, it is selected)")
            :format(T(res)))
    else
        Say("the clipboard call refused (" .. T(res, 80) .. ") - the text is selected: press Ctrl+C")
    end
end

local function SizeToText(text)
    -- A multi-line EditBox inside a scroll frame needs a height that covers
    -- every wrapped line; err on the tall side (spare room at the bottom is
    -- harmless, a cut-off last line is not).
    local lines = 0
    local perLine = math.max(20, math.floor((EDIT_W - 16) / 7))
    for line in (text .. "\n"):gmatch("([^\n]*)\n") do
        lines = lines + math.max(1, math.ceil(#line / perLine))
    end
    return lines * 15 + 30
end

local function BuildWindow()
    local f = CreateFrame("Frame", "FacteurDebug", UIParent, "BackdropTemplate")
    f:SetSize(WIN_W, WIN_H)
    f:SetPoint("CENTER")
    f:SetMovable(true)
    f:EnableMouse(true)
    f:SetClampedToScreen(true)
    f:SetFrameStrata("FULLSCREEN_DIALOG")
    f:SetToplevel(true)
    f:RegisterForDrag("LeftButton")
    f:SetScript("OnDragStart", function(self) self:StartMoving() end)
    f:SetScript("OnDragStop", function(self) self:StopMovingOrSizing() end)
    f:SetBackdrop({
        bgFile = "Interface\\DialogFrame\\UI-DialogBox-Background",
        edgeFile = "Interface\\DialogFrame\\UI-DialogBox-Border",
        tile = true, tileSize = 32, edgeSize = 32,
        insets = { left = 11, right = 12, top = 12, bottom = 11 },
    })

    -- QM-030: one control, one glyph (see Skin.CloseButton).
    local close = (ns.Skin and ns.Skin.CloseButton or ns.CloseButton)(f, 24, -4, -4)
    close:SetScript("OnClick", function() f:Hide() end)

    local title = ns.Main.Px(ns.FontString(f, nil, "OVERLAY", "GameFontHighlightLarge"), "title")
    title:SetPoint("TOP", 0, -14)
    title:SetText("Facteur - debug")

    local hint = ns.Main.Px(ns.FontString(f, nil, "OVERLAY", "GameFontNormalSmall"), "meta")
    hint:SetPoint("TOPLEFT", 20, -40)
    hint:SetWidth(WIN_W - 40)
    hint:SetJustifyH("LEFT")
    ns.PaintText(hint, ns.Ink("textDim"))
    hint:SetText("Read-only. Press Copy (or Ctrl+C, the text is selected), then paste it where it is asked for.")

    local backdrop = f:CreateTexture(nil, "BACKGROUND")
    backdrop:SetPoint("TOPLEFT", 18, -62)
    backdrop:SetPoint("BOTTOMRIGHT", -18, 48)
    backdrop:SetColorTexture(0, 0, 0, 0.55)

    local scroll = CreateFrame("ScrollFrame", "FacteurDebugScroll", f, "UIPanelScrollFrameTemplate")
    scroll:SetPoint("TOPLEFT", 22, -66)
    scroll:SetPoint("BOTTOMRIGHT", -36, 52)

    local edit = CreateFrame("EditBox", "FacteurDebugEdit", scroll)
    edit:SetMultiLine(true)
    edit:SetAutoFocus(false)
    edit:SetMaxLetters(65535)
    edit:SetFontObject(_G.ChatFontNormal or _G.GameFontHighlightSmall or "GameFontHighlightSmall")
    edit:SetWidth(EDIT_W)
    edit:SetHeight(WIN_H)
    scroll:SetScrollChild(edit)

    -- Read-only: any typed or pasted change snaps back to the dump.
    edit:SetScript("OnTextChanged", function(self, userInput)
        if userInput and win and win.text and self:GetText() ~= win.text then
            self:SetText(win.text)
            self:HighlightText()
        end
    end)
    edit:SetScript("OnEscapePressed", function(self) self:ClearFocus() f:Hide() end)
    edit:SetScript("OnEditFocusGained", function(self) self:HighlightText() end)

    local copy = CreateFrame("Button", nil, f, "UIPanelButtonTemplate")
    copy:SetSize(120, 24)
    copy:SetPoint("BOTTOMLEFT", 20, 16)
    copy:SetText("Copy")
    copy:SetScript("OnClick", CopyOut)
    Skin("Button", copy)

    local refresh = CreateFrame("Button", nil, f, "UIPanelButtonTemplate")
    refresh:SetSize(120, 24)
    refresh:SetPoint("LEFT", copy, "RIGHT", 8, 0)
    refresh:SetText("Refresh")
    refresh:SetScript("OnClick", function()
        -- Re-reads the same cached state; it does not rescan the bags.
        local arg = win and win.arg
        Debug.Show(Debug.Build(arg), arg)
    end)
    Skin("Button", refresh)

    f:SetScript("OnShow", function() Skin("PaintShell", f) end)
    f:SetScript("OnHide", function() edit:ClearFocus() end)

    f:Hide()
    -- QM-028 / the 0.19.5 rule: NOT in UISpecialFrames. CloseSpecialWindows()
    -- hides EVERY listed shown frame in one pass, so a registered copy window
    -- made one ESC at a mailbox close the /fac window, the settings page and
    -- this dump together. It has its own Close (X) button and ESC in the box.
    win = { frame = f, edit = edit, scroll = scroll }
    return win
end

--- Close the copy window if it is up. The settings page that opens it calls
--- this from its own OnHide, so the dump a player opened from that page never
--- outlives it (QM-028: the page is the owner now that ESC is not).
function Debug.Hide()
    if win and win.frame then win.frame:Hide() end
end

--- Open the copy window on `text` (read-only, selected, focused).
function Debug.Show(text, arg)
    text = tostring(text or "")
    if not win then BuildWindow() end
    win.text = text
    win.arg = arg
    local edit = win.edit
    edit:SetText(text)
    edit:SetHeight(SizeToText(text))
    if win.scroll.UpdateScrollChildRect then win.scroll:UpdateScrollChildRect() end
    win.scroll:SetVerticalScroll(0)
    win.frame:Show()
    local function Focus()
        if win and win.frame:IsShown() then
            win.edit:SetFocus()
            win.edit:HighlightText()
        end
    end
    Focus()
    -- Typing Enter in the chat box closes it after this handler returns and can
    -- take the focus with it; take it back once more a moment later.
    if C_Timer and C_Timer.After then C_Timer.After(0.05, Focus) end
    return win.frame
end

--- Build the dump, say it in chat, open the copy window. Never throws.
function Debug.Run(arg)
    local ok, err = pcall(function()
        local dump = Collect(arg)
        SayDump(dump)
        Debug.Show(Join(dump), arg)
    end)
    if not ok then Say("debug failed: " .. T(err, 200)) end
end

--- What the autocomplete diagnostics print (the old /fac debug, kept for
--- /fac debug settings and /fac debug open).
local function SettingsReport(forceOpen)
    local settings = ns.Settings
    if not settings or not settings.DebugReport then
        Say("settings module missing")
        return
    end
    for _, line in ipairs(settings:DebugReport()) do ns.Print(line) end
    if forceOpen and settings.DebugOpen then
        for _, line in ipairs(settings:DebugOpen()) do ns.Print("  " .. line) end
    end
end

--- /fac debug [mail | settings | open]
function Debug.Slash(rest)
    rest = tostring(rest or ""):lower():match("^%s*(.-)%s*$")
    if rest == "" then return Debug.Run() end
    if rest == "mail" then return Debug.Run("mail") end
    if rest == "settings" then return SettingsReport(false) end
    if rest == "open" then return SettingsReport(true) end
    Say("/fac debug [mail | settings | open]  - no argument: the full state dump")
end

ns.Debug = Debug
