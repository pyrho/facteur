-- splitstack.lua -- QM-004 evidence: keep cap splitting (Keep 20 of a 47 stack
-- -> 27 mailed, 20 kept). Run AFTER harness.lua (uses its strict widget stub):
--
--   node run.js <addonDir> harness.lua splitstack.lua
--
-- Models Forever's real container, split, cursor and SendMail mechanics:
--   * C_Container.SplitContainerItem / PickupContainerItem / GetContainerItemInfo
--     / GetContainerNumFreeSlots / GetContainerNumSlots
--   * C_Item.GetItemFamily
--   * CursorHasItem / ClearCursor
--   * ClickSendMailItemButton(slot, rightClick) / HasSendMailItem / GetSendMailItem
--     (Blizzard_MailFrame/MailFrame.lua:1297, 1495)

unpack = unpack or table.unpack
local DOT = "\194\183"   -- U+00B7, the middle dot the CTA label carries (QM-037)

local out = print
local failures, passes = 0, 0
local function check(name, cond, detail)
    if cond then
        passes = passes + 1
        out("PASS  " .. name)
    else
        failures = failures + 1
        out("FAIL  " .. name .. (detail and ("  :: " .. tostring(detail)) or ""))
    end
end
local function has(text, needle) return type(text) == "string" and text:find(needle, 1, true) ~= nil end

local baseline = {}
for k in pairs(_G) do baseline[k] = true end
local originals = {}
-- A stub entry replaced for one scenario. A dotted name walks the stub table,
-- so a suite plants C_Item.GetItemInfo instead of a bare global the client does
-- not have (wow_api_diff: bare GetItemInfo is NOT AVAILABLE on Forever).
local function override(name, value)
    local head, field = name:match("^([^%.]+)%.(.+)$")
    if head then
        local holder = _G[head]
        if type(holder) ~= "table" then holder = {}; _G[head] = holder end
        if originals[name] == nil then originals[name] = { value = holder[field] } end
        holder[field] = value
        return
    end
    if originals[name] == nil then
        originals[name] = { had = rawget(_G, name) ~= nil, value = rawget(_G, name) }
    end
    _G[name] = value
end
local function reset()
    for name, o in pairs(originals) do
        local head, field = name:match("^([^%.]+)%.(.+)$")
        if head then
            if type(_G[head]) == "table" and o.value ~= nil then _G[head][field] = o.value end
        else
            _G[name] = o.had and o.value or nil
        end
    end
    originals = {}
    for k in pairs(_G) do
        if not baseline[k] then _G[k] = nil end
    end
    _G.SlashCmdList = {}
    _G.UISpecialFrames = {}
    _G.FacteurDB = nil
end
-- QM-086: ONE load funnel (harness.lua's LoadFile). It names a file that
-- throws OR that loads and defines no module, and marks the run failed; the
-- fallback keeps the same contract for a suite run without harness.lua.
local LoadFile = _G.LoadFile or function(file, ns)
    local chunk, err = load(file.code, "@" .. file.name)
    if not chunk then error("LOAD error: " .. file.name .. ": SYNTAX " .. tostring(err), 0) end
    local ok, e = pcall(chunk, "Facteur", ns)
    if not ok then error("LOAD error: " .. file.name .. ": " .. tostring(e), 0) end
    return true
end

local function loadFresh(files)
    local ns = {}
    for _, f in ipairs(files) do LoadFile(f, ns) end
    return ns
end

local ITEMS = {
    [2589] = { name = "Linen Cloth", classID = 7, sub = 5, ilvl = 1, q = 1, sell = 1, maxStack = 100, family = 0 },
    [2592] = { name = "Wool Cloth", classID = 7, sub = 5, ilvl = 1, q = 1, sell = 2, maxStack = 100, family = 0 },
    [765]  = { name = "Silverleaf", classID = 7, sub = 9, ilvl = 1, q = 1, sell = 10, maxStack = 100, family = 32 },
    [2770] = { name = "Copper Ore", classID = 7, sub = 7, ilvl = 1, q = 1, sell = 1, maxStack = 100, family = 64 },
    [4306] = { name = "Silk Cloth", classID = 7, sub = 5, ilvl = 1, q = 1, sell = 3, maxStack = 100, family = 0 },
}

--- Build a realistic Forever bag + cursor + SendMail world.
--- bagsSpec: { [bagID] = { size = N, family = 0, slots = { [slot] = { id, count } } } }
--- opts: splitDelay (ticks before split settles), splitNeverSettles, bugAttachWhole,
---       preAttached = { [slot] = { id, count } }
local function buildWorld(bagsSpec, opts)
    opts = opts or {}
    local bags = {}
    for b, spec in pairs(bagsSpec) do
        local slots = {}
        for s = 1, (spec.size or 0) do
            local init = spec.slots and spec.slots[s]
            if init then
                slots[s] = { id = init.id, count = init.count, locked = false, settleAt = 0 }
            end
        end
        bags[b] = { size = spec.size or 0, family = spec.family or 0, slots = slots }
    end

    local tick = 0
    local timers = {}
    local cursor = nil         -- { kind = "whole"|"split", bag, slot, id, count }
    local attached = {}        -- [mailSlot] = { id, count, fromBag, fromSlot }
    if opts.preAttached then
        for s, it in pairs(opts.preAttached) do
            attached[s] = { id = it.id, count = it.count }
        end
    end
    local calls = { split = {}, pickup = {}, attach = {}, detach = {} }
    local inCombat = false
    local clock = 1000
    local chat = {}
    local level = 10

    local function link(id)
        local it = ITEMS[id]
        -- Field 9 of an item link is the PLAYER's level: it changes when he levels up.
        return ("|cff9d9d9d|Hitem:%d::::::::%d:::::|h[%s]|h|r"):format(id, level, it and it.name or "?")
    end

    local function slotCanTake(bagID, itemID)
        local bag = bags[bagID]
        if not bag then return false end
        if bagID == 5 and bag.family == 0 then
            -- Reagent bag only takes crafting goods in this model unless family matches
            local it = ITEMS[itemID]
            if not it or it.classID ~= 7 then return false end
        end
        if bag.family == 0 then return true end
        local fam = (ITEMS[itemID] and ITEMS[itemID].family) or 0
        local a, b = bag.family, fam
        while a > 0 and b > 0 do
            if a % 2 == 1 and b % 2 == 1 then return true end
            a, b = math.floor(a / 2), math.floor(b / 2)
        end
        return false
    end

    override("Enum", { BagIndex = { ReagentBag = 5 } })
    override("GetTime", function() return clock end)
    override("InCombatLockdown", function() return inCombat end)
    override("C_Timer", { After = function(_, fn) timers[#timers + 1] = fn end })
    override("print", function(...)
        local parts = {}
        for i = 1, select("#", ...) do parts[#parts + 1] = tostring((select(i, ...))) end
        chat[#chat + 1] = table.concat(parts, " ")
    end)

    override("C_Item", {
        GetItemFamily = function(itemID)
            local it = ITEMS[itemID]
            return it and it.family or 0
        end,
    })

    override("C_Container", {
        GetContainerNumSlots = function(b) return bags[b] and bags[b].size or 0 end,
        GetContainerNumFreeSlots = function(b)
            local bag = bags[b]
            if not bag then return 0, 0 end
            local free = 0
            for s = 1, bag.size do
                if bag.slots[s] == nil then free = free + 1 end
            end
            return free, bag.family
        end,
        GetContainerItemLink = function(b, s)
            local st = bags[b] and bags[b].slots[s]
            if not st then return nil end
            if st.settleAt and tick < st.settleAt then return nil end
            return link(st.id)
        end,
        GetContainerItemInfo = function(b, s)
            local st = bags[b] and bags[b].slots[s]
            if not st then return nil end
            -- Before server confirmation: either invisible (nil) or still locked.
            if st.settleAt and tick < st.settleAt then
                if opts.invisibleWhileSettling then return nil end
                local it = ITEMS[st.id]
                return { itemID = st.id, stackCount = st.count, quality = it.q,
                    isLocked = true, hyperlink = link(st.id) }
            end
            local it = ITEMS[st.id]
            return { itemID = st.id, stackCount = st.count, quality = it.q,
                isLocked = st.locked == true, hasNoValue = it.sell == 0,
                hyperlink = link(st.id) }
        end,
        SplitContainerItem = function(b, s, amount)
            calls.split[#calls.split + 1] = { b, s, amount }
            if cursor then return end
            local st = bags[b] and bags[b].slots[s]
            if not st or st.locked or amount <= 0 or amount >= st.count then return end
            st.locked = true
            cursor = { kind = "split", bag = b, slot = s, id = st.id, count = amount }
        end,
        PickupContainerItem = function(b, s)
            calls.pickup[#calls.pickup + 1] = { b, s }
            local bag = bags[b]
            if not bag or s < 1 or s > bag.size then return end
            if not cursor then
                local st = bag.slots[s]
                -- A locked stack, or a split still settling server-side, cannot be picked up.
                if not st or st.locked or (st.settleAt and tick < st.settleAt) then return end
                st.locked = true
                cursor = { kind = "whole", bag = b, slot = s, id = st.id, count = st.count }
                return
            end
            if cursor.kind == "split" then
                if bag.slots[s] ~= nil or not slotCanTake(b, cursor.id) then
                    return   -- leaves cursor holding item, like the client
                end
                local src = bags[cursor.bag].slots[cursor.slot]
                src.count = src.count - cursor.count
                src.locked = false
                if opts.splitNeverSettles then
                    bag.slots[s] = { id = cursor.id, count = cursor.count, locked = true, settleAt = 999999 }
                else
                    local delay = opts.splitDelay or 0
                    -- Locked (GetContainerItemInfo) only until settleAt; the
                    -- slot's own `locked` flag is for attach/pickup locks.
                    bag.slots[s] = { id = cursor.id, count = cursor.count, locked = false, settleAt = tick + delay }
                end
                cursor = nil
            end
        end,
    })

    override("C_Item.GetItemInfo", function(id)
        local it = ITEMS[id]
        if not it then return nil end
        return it.name, link(id), it.q, it.ilvl, 1, "Trade Goods", "x", it.maxStack or 100, "",
            "icon", it.sell, it.classID, it.sub, 0, 0, 0, false
    end)
    override("C_Item.GetItemInfoInstant", function(id)
        local it = ITEMS[id]
        if not it then return nil end
        return id, "x", "x", "", "icon", it.classID, it.sub
    end)

    override("CursorHasItem", function() return cursor ~= nil end)
    override("ClearCursor", function()
        if cursor and cursor.bag and cursor.slot then
            local src = bags[cursor.bag] and bags[cursor.bag].slots[cursor.slot]
            if src then src.locked = false end
        end
        cursor = nil
    end)

    override("HasSendMailItem", function(i) return attached[i] ~= nil end)
    override("GetSendMailItem", function(i)
        local a = attached[i]
        if not a then return nil end
        local it = ITEMS[a.id]
        return it and it.name or "?", a.id, "icon", a.count, it and it.q or 1
    end)
    override("ClickSendMailItemButton", function(i, rightClick)
        if rightClick then
            calls.detach[#calls.detach + 1] = i
            local a = attached[i]
            if a then
                if a.fromBag and a.fromSlot and bags[a.fromBag].slots[a.fromSlot] then
                    bags[a.fromBag].slots[a.fromSlot].locked = false
                end
                attached[i] = nil
            end
            return
        end
        calls.attach[#calls.attach + 1] = i
        if not cursor or attached[i] then return end
        local src = bags[cursor.bag].slots[cursor.slot]
        local attachedCount = opts.bugAttachWhole and 47 or cursor.count
        attached[i] = { id = cursor.id, count = attachedCount, fromBag = cursor.bag, fromSlot = cursor.slot }
        if src then src.locked = true end
        cursor = nil
    end)

    local mail = CreateFrame("Frame", "MailFrame", UIParent)
    CreateFrame("EditBox", "SendMailNameEditBox", UIParent)
    CreateFrame("EditBox", "SendMailSubjectEditBox", UIParent)

    local w = {
        bags = bags, attached = attached, calls = calls, chat = chat, mail = mail,
        setCombat = function(v) inCombat = v end,
        setLevel = function(v) level = v end,
        pump = function(maxTicks)
            for _ = 1, (maxTicks or 80) do
                local fn = table.remove(timers, 1)
                if not fn then return end
                tick = tick + 1
                fn()
            end
        end,
        stepTimers = function(n)
            for _ = 1, (n or 1) do
                local fn = table.remove(timers, 1)
                if not fn then return end
                tick = tick + 1
                fn()
            end
        end,
        simulateSend = function()
            for s, a in pairs(attached) do
                if a.fromBag and a.fromSlot then
                    bags[a.fromBag].slots[a.fromSlot] = nil
                end
                attached[s] = nil
            end
        end,
        totalOf = function(itemID)
            local total = 0
            for _, bag in pairs(bags) do
                for _, st in pairs(bag.slots) do
                    if st.id == itemID then total = total + st.count end
                end
            end
            return total
        end,
        chatHas = function(needle)
            for _, line in ipairs(chat) do
                if has(line, needle) then return true end
            end
            return false
        end,
    }
    return w
end

local function run(files)
    -- ================================================================== 1
    -- Definition of done: Keep 20 of a 47 stack -> 27 mailed, 20 kept.
    reset()
    do
        local w = buildWorld({
            [0] = { size = 8, family = 0, slots = { [1] = { id = 2589, count = 47 } } },
            [1] = { size = 4, family = 0 },
        }, { splitDelay = 2 })
        local ns = loadFresh(files)
        ns.Alts:Set("bank", "Coppergate")
        ns.Judge:SetKeepCount(2589, 20)

        local rows = ns.Judge:Verdicts()
        check("[1] single 47-stack judged as mail (surplus 27)",
            #rows == 1 and rows[1].verdict == "mail" and rows[1].to == "Coppergate"
            and rows[1].sendCount == 27 and rows[1].keepCount == 20,
            rows[1] and (tostring(rows[1].verdict) .. "/" .. tostring(rows[1].sendCount)))
        check("[1] reason explains both keep and mail counts",
            rows[1] and rows[1].reason == "Keep 20, mail 27", rows[1] and rows[1].reason)

        local to, items = ns.Judge:FirstDeliveryFrom(rows)
        check("[1] FirstDeliveryFrom requests split=true, count=27",
            to == "Coppergate" and #items == 1 and items[1].count == 27
            and items[1].stackCount == 47 and items[1].split == true,
            items and items[1] and (tostring(items[1].count) .. "/" .. tostring(items[1].split)))

        -- Drive the real Fill mail button path.
        ns.Main:Toggle()
        local layout = ns.Main.LayoutInfo()
        check("[1] UI groups it under Mail to Coppergate and states the count on the CTA",
            layout and layout.mailButton == "FILL " .. DOT .. " 1"
            and layout.footNote == "to Coppergate " .. DOT .. " 1 item",
            layout and (tostring(layout.mailButton) .. " / " .. tostring(layout.footNote)))

        ns.Main.FillMail()
        w.pump()

        check("[1] SplitContainerItem(0, 1, 27) called once",
            #w.calls.split == 1 and w.calls.split[1][1] == 0 and w.calls.split[1][2] == 1 and w.calls.split[1][3] == 27,
            #w.calls.split)
        check("[1] bag 0 slot 1 retains 20 unlocked",
            w.bags[0].slots[1] and w.bags[0].slots[1].count == 20 and not w.bags[0].slots[1].locked,
            w.bags[0].slots[1] and w.bags[0].slots[1].count)
        local mName, mID, _, mCount = _G.GetSendMailItem(1)
        check("[1] Send Mail slot 1 holds 27 Linen Cloth",
            mName == "Linen Cloth" and mID == 2589 and mCount == 27,
            tostring(mName) .. " x" .. tostring(mCount))
        check("[1] driver unlocked, cursor clear, 0 ns.Call errors",
            ns.Mail.filling == false and not _G.CursorHasItem() and ns.CallStats().errors == 0)
        check("[1] chat prints 1 attached for Coppergate", w.chatHas("1 attached for Coppergate"))

        local dbg = ns.Debug.Build("mail")
        check("[1] /fac debug mail reports split 27 -> bag 0 slot 2 and done: 1 attached",
            has(dbg, "split 27 -> bag 0 slot 2") and has(dbg, "result     : done: 1 attached"), dbg)

        -- After player presses Send, bags contain strictly 20 kept.
        w.simulateSend()
        check("[1] after Send: 20 Linen Cloth remain in bags", w.totalOf(2589) == 20, w.totalOf(2589))
        local afterRows = ns.Judge:Verdicts()
        check("[1] after Send: remaining 20 is judged keep",
            #afterRows == 1 and afterRows[1].verdict == "keep", afterRows[1] and afterRows[1].verdict)
    end

    -- ================================================================== 2
    -- Multiple stacks straddling cap: 15 + 12 + 20, keep 20 -> keep 15+5=20,
    -- mail 7 (split from 12) + 20 (whole stack) = 27 mailed.
    reset()
    do
        local w = buildWorld({
            [0] = { size = 8, family = 0, slots = {
                [1] = { id = 2589, count = 15 },
                [2] = { id = 2589, count = 12 },
                [3] = { id = 2589, count = 20 },
            } },
        }, { invisibleWhileSettling = true, splitDelay = 1 })
        local ns = loadFresh(files)
        ns.Alts:Set("bank", "Coppergate")
        ns.Judge:SetKeepCount(2589, 20)

        local rows = ns.Judge:Verdicts()
        check("[2] 3 stacks: first kept, second split (7), third whole (20)",
            rows[1].verdict == "keep"
            and rows[2].verdict == "mail" and rows[2].sendCount == 7
            and rows[3].verdict == "mail" and rows[3].sendCount == 20)

        ns.Main.FillMail()
        w.pump()

        check("[2] only 1 split call (for the 12-stack, amount 7)",
            #w.calls.split == 1 and w.calls.split[1][2] == 2 and w.calls.split[1][3] == 7, #w.calls.split)
        check("[2] slot 1 untouched (15), slot 2 holds 5",
            w.bags[0].slots[1].count == 15 and w.bags[0].slots[2].count == 5)
        local _, _, _, c1 = _G.GetSendMailItem(1)
        local _, _, _, c2 = _G.GetSendMailItem(2)
        check("[2] Send Mail holds 7 + 20 = 27", c1 == 7 and c2 == 20, tostring(c1) .. "+" .. tostring(c2))
        w.simulateSend()
        check("[2] after Send: 20 kept in bags (15 + 5)", w.totalOf(2589) == 20, w.totalOf(2589))
    end

    -- ================================================================== 3
    -- No split when under/exact cap or on bank alt.
    reset()
    do
        local w = buildWorld({
            [0] = { size = 4, family = 0, slots = { [1] = { id = 2589, count = 20 } } },
        })
        local ns = loadFresh(files)
        ns.Alts:Set("bank", "Coppergate")
        ns.Judge:SetKeepCount(2589, 20)
        local to = ns.Judge:FirstDelivery()
        check("[3] exact 20 with cap 20: nothing to mail", to == nil)

        w.bags[0].slots[1] = { id = 2589, count = 47 }
        ns.Alts:Set("bank", "Nocturne")   -- we ARE the bank alt
        local rows = ns.Judge:Verdicts()
        check("[3] on bank alt: keeps all 47", rows[1].verdict == "keep" and ns.Judge:FirstDeliveryFrom(rows) == nil)
        check("[3] no split attempted", #w.calls.split == 0)
    end

    -- ================================================================== 4
    -- Exact slot targeting: slot 1 kept (20), slot 2 mailed (20, whole). Even if
    -- slot 2 is locked when Fill runs, ResolveSource must NEVER steal slot 1:
    -- both hold the same item and both are big enough, so only the exact-slot
    -- rule keeps the kept stack at home.
    reset()
    do
        local w = buildWorld({
            [0] = { size = 4, family = 0, slots = {
                [1] = { id = 2589, count = 20 },
                [2] = { id = 2589, count = 20 },
            } },
        })
        local ns = loadFresh(files)
        ns.Alts:Set("bank", "Coppergate")
        ns.Judge:SetKeepCount(2589, 20)
        local to, items = ns.Judge:FirstDelivery()
        check("[4] FirstDelivery targets slot 2 only (20)",
            #items == 1 and items[1].bag == 0 and items[1].slot == 2 and items[1].count == 20 and not items[1].split)

        w.bags[0].slots[2].locked = true
        ns.Mail:Fill({ to = to, items = items })
        w.pump()
        check("[4] locked slot 2 does NOT steal kept slot 1",
            w.bags[0].slots[1].count == 20 and not w.bags[0].slots[1].locked
            and w.attached[1] == nil and #w.calls.split == 0)
    end

    -- ================================================================== 5
    -- Bag family rules & reservation: skip incompatible herb bag for cloth,
    -- use herb bag for herbs, reserve distinct empty slots for 2 splits.
    reset()
    do
        -- Bag 0 full (only 1 slot: 47 Linen Cloth), Bag 1 is Herb Bag (family 32),
        -- Bag 2 is normal (family 0, 2 slots, slot 1 occupied by 47 Wool Cloth, slot 2 free) -> wait:
        -- 1 empty slot in Bag 2 for Linen Cloth split, AND Bag 3 (1 empty slot) for Wool Cloth split!
        local w = buildWorld({
            [0] = { size = 1, family = 0, slots = { [1] = { id = 2589, count = 47 } } },
            [1] = { size = 4, family = 32 },
            [2] = { size = 2, family = 0, slots = { [1] = { id = 2592, count = 47 } } },
            [3] = { size = 1, family = 0 },
        })
        local ns = loadFresh(files)
        ns.Alts:Set("bank", "Coppergate")
        ns.Judge:SetKeepCount(2589, 20)
        ns.Judge:SetKeepCount(2592, 20)
        ns.Main.FillMail()
        w.pump()

        local steps = ns.Mail.lastFill.steps
        check("[5] Linen Cloth split skipped Herb Bag (bag 1) and landed in bag 2 slot 2",
            steps[1].splitBag == 2 and steps[1].splitSlot == 2,
            tostring(steps[1].splitBag) .. ":" .. tostring(steps[1].splitSlot))
        check("[5] Wool Cloth split used reserved distinct slot bag 3 slot 1",
            steps[2].splitBag == 3 and steps[2].splitSlot == 1,
            tostring(steps[2].splitBag) .. ":" .. tostring(steps[2].splitSlot))
        local _, id1, _, c1 = _G.GetSendMailItem(1)
        local _, id2, _, c2 = _G.GetSendMailItem(2)
        check("[5] both 27-stacks attached cleanly", id1 == 2589 and c1 == 27 and id2 == 2592 and c2 == 27)
    end
    reset()
    do
        -- Herb (Silverleaf, family 32) CAN split into an Herb Bag (family 32) when normal bags are full!
        local w = buildWorld({
            [0] = { size = 1, family = 0, slots = { [1] = { id = 765, count = 47 } } },
            [1] = { size = 2, family = 32 },
        })
        local ns = loadFresh(files)
        ns.Alts:Set("bank", "Coppergate")
        ns.Judge:SetKeepCount(765, 20)
        ns.Main.FillMail()
        w.pump()
        local _, id1, _, c1 = _G.GetSendMailItem(1)
        check("[5b] Herb split uses matching Herb Bag when normal bags are full",
            id1 == 765 and c1 == 27 and w.bags[0].slots[1].count == 20,
            tostring(id1) .. " x" .. tostring(c1))
    end

    -- ================================================================== 6
    -- No free bag slot -> graceful abort, nothing split, stack untouched.
    reset()
    do
        local w = buildWorld({
            [0] = { size = 1, family = 0, slots = { [1] = { id = 2589, count = 47 } } },
            [1] = { size = 1, family = 32 },   -- wrong family for Linen Cloth!
        })
        local ns = loadFresh(files)
        ns.Alts:Set("bank", "Coppergate")
        ns.Judge:SetKeepCount(2589, 20)
        ns.Main.FillMail()
        w.pump()
        check("[6] full bags: 0 splits, 0 attached, stack stays 47",
            #w.calls.split == 0 and w.attached[1] == nil and w.bags[0].slots[1].count == 47)
        check("[6] driver unlocked and error counter 0",
            ns.Mail.filling == false and ns.CallStats().errors == 0)
        check("[6] user told to free a bag slot",
            w.chatHas("Need a free bag slot to split a stack"))
        check("[6] /fac debug mail explains why",
            has(ns.Debug.Build("mail"), "no free bag slot to split stack"))
    end

    -- ================================================================== 7
    -- Post-attach count check: if client/server attaches 47 instead of 27,
    -- pull it right back so the user never accidentally sends the whole stack!
    reset()
    do
        local w = buildWorld({
            [0] = { size = 4, family = 0, slots = { [1] = { id = 2589, count = 47 } } },
        }, { bugAttachWhole = true })
        local ns = loadFresh(files)
        ns.Alts:Set("bank", "Coppergate")
        ns.Judge:SetKeepCount(2589, 20)
        ns.Main.FillMail()
        w.pump()
        check("[7] oversized attachment detected and pulled back (ClickSendMailItemButton(1, true))",
            #w.calls.detach == 1 and w.calls.detach[1] == 1 and w.attached[1] == nil,
            #w.calls.detach)
        check("[7] attached count reported as 0, pullback recorded in lastFill",
            ns.Mail.lastFill.attached == 0
            and has(ns.Mail.lastFill.steps[1].result, "pulled back: attached 47, wanted 27"),
            ns.Mail.lastFill.steps[1].result)
        check("[7] chat warns the user about the pullback", w.chatHas("Pulled back"))
    end

    -- ================================================================== 8
    -- Mid-split guards + existing SendMail attachment + ReagentBag (bag 5).
    reset()
    do
        -- Mailbox closes while WaitSplit is polling.
        local w = buildWorld({
            [0] = { size = 4, family = 0, slots = { [1] = { id = 2589, count = 47 } } },
        }, { splitDelay = 5 })
        local ns = loadFresh(files)
        ns.Alts:Set("bank", "Coppergate")
        ns.Judge:SetKeepCount(2589, 20)
        ns.Main.FillMail()
        w.stepTimers(2)   -- Step -> SplitContainerItem + WaitSplit tick 1
        w.mail:Hide()
        w.pump()
        check("[8a] mailbox closed mid-split: stops cleanly, unlocks, nothing attached",
            ns.Mail.filling == false and w.attached[1] == nil
            and ns.Mail.lastFill.result == "stopped: the mailbox closed",
            tostring(ns.Mail.lastFill.result))
    end
    reset()
    do
        -- Combat starts while WaitSplit is polling.
        local w = buildWorld({
            [0] = { size = 4, family = 0, slots = { [1] = { id = 2589, count = 47 } } },
        }, { splitDelay = 5 })
        local ns = loadFresh(files)
        ns.Alts:Set("bank", "Coppergate")
        ns.Judge:SetKeepCount(2589, 20)
        ns.Main.FillMail()
        w.stepTimers(2)
        w.setCombat(true)
        w.pump()
        check("[8b] combat mid-split: stops cleanly, unlocks",
            ns.Mail.filling == false and w.attached[1] == nil
            and ns.Mail.lastFill.result == "stopped: in combat",
            tostring(ns.Mail.lastFill.result))
    end
    reset()
    do
        -- Split never settles -> times out at SPLIT_TRIES and unlocks cleanly.
        local w = buildWorld({
            [0] = { size = 4, family = 0, slots = { [1] = { id = 2589, count = 47 } } },
        }, { splitNeverSettles = true })
        local ns = loadFresh(files)
        ns.Alts:Set("bank", "Coppergate")
        ns.Judge:SetKeepCount(2589, 20)
        ns.Main.FillMail()
        w.pump()
        check("[8c] split timeout: stops after SPLIT_TRIES, unlocks, nothing attached",
            ns.Mail.filling == false and w.attached[1] == nil
            and has(ns.Mail.lastFill.steps[1].result, "split did not settle"),
            ns.Mail.lastFill.steps[1].result)
    end
    reset()
    do
        -- Pre-attached item in mail slot 1 + ReagentBag (bag 5) split. Bag 0 is
        -- empty on purpose: any other mailable stack in it would take mail slot 2.
        local w = buildWorld({
            [0] = { size = 1, family = 0 },
            [5] = { size = 4, family = 0, slots = { [1] = { id = 2589, count = 47 } } },
        }, { preAttached = { [1] = { id = 2770, count = 1 } } })
        local ns = loadFresh(files)
        ns.Alts:Set("bank", "Coppergate")
        ns.Judge:SetKeepCount(2589, 20)
        ns.Main.FillMail()
        w.pump()
        local _, id1, _, c1 = _G.GetSendMailItem(1)
        local _, id2, _, c2 = _G.GetSendMailItem(2)
        check("[8d] existing mail slot 1 preserved; split from ReagentBag (bag 5) lands in mail slot 2",
            id1 == 2770 and c1 == 1 and id2 == 2589 and c2 == 27 and w.bags[5].slots[1].count == 20,
            tostring(id2) .. " x" .. tostring(c2))
        local st = ns.Mail.lastFill and ns.Mail.lastFill.steps[1]
        check("[8d] the split stayed in the source bag (bag 5 slot 2) and mail slot 2 took it",
            st and st.splitBag == 5 and st.splitSlot == 2 and st.attachSlot == 2,
            st and (tostring(st.splitBag) .. ":" .. tostring(st.splitSlot) .. " -> mail " .. tostring(st.attachSlot)))
    end

    -- ================================================================== 9
    -- The in-game report (0.13.2): "1x Silk Cloth -> Amelia Bankerson", yet Fill
    -- said "no unlocked stack found in the bags - skipped" while the scan still
    -- counted it. Scan reads bags 0-5 (bag 5 = the reagent bag); the old finder
    -- looked in 0-4 only. Silk Cloth sits ONLY in bag 5 here.
    reset()
    do
        local w = buildWorld({
            [0] = { size = 4, family = 0 },
            [5] = { size = 4, family = 0, slots = { [2] = { id = 4306, count = 1 } } },
        })
        local ns = loadFresh(files)
        -- QM-023: cloth is not routed to the tailor any more, so the delivery
        -- to Amelia is the PLAYER's own classification (a real path).
        ns.Judge:SetOverride(4306, "mail", "Amelia Bankerson")
        local rows = ns.Judge:Verdicts()
        local to, items = ns.Judge:FirstDeliveryFrom(rows)
        check("[9a] the scan offers 1x Silk Cloth from bag 5 to Amelia Bankerson",
            to == "Amelia Bankerson" and #items == 1 and items[1].bag == 5 and items[1].slot == 2
            and items[1].count == 1 and not items[1].split,
            to and (tostring(items and items[1] and items[1].bag)))
        ns.Main.FillMail()
        w.pump()
        local nm, id, _, c = _G.GetSendMailItem(1)
        check("[9a] Fill mail attaches it (the old finder skipped it)",
            nm == "Silk Cloth" and id == 4306 and c == 1 and #w.calls.split == 0,
            tostring(nm) .. " x" .. tostring(c))
        check("[9a] 1 attached, nothing skipped", w.chatHas("1 attached for Amelia Bankerson")
            and not w.chatHas("Skipped"))
    end
    reset()
    do
        -- Same stack, handed over the way 0.13.2 did: a link and a count, no bag/slot/itemID.
        local w = buildWorld({
            [0] = { size = 4, family = 0 },
            [5] = { size = 4, family = 0, slots = { [2] = { id = 4306, count = 1 } } },
        })
        local ns = loadFresh(files)
        local silk = _G.C_Container.GetContainerItemLink(5, 2)
        ns.Mail:Fill({ to = "Amelia Bankerson", items = { { link = silk, count = 1 } } })
        w.pump()
        local nm, id, _, c = _G.GetSendMailItem(1)
        check("[9b] link-only delivery finds the stack in the reagent bag",
            nm == "Silk Cloth" and id == 4306 and c == 1, tostring(nm))
        local st = ns.Mail.lastFill.steps[1]
        check("[9b] the step records where it came from (bag 5 slot 2)",
            st.bag == 5 and st.slot == 2, tostring(st.bag) .. ":" .. tostring(st.slot))
    end
    reset()
    do
        -- Same item, but the only stack is locked (a drag left on the cursor, say):
        -- the skip names the locked stack instead of claiming nothing exists.
        local w = buildWorld({
            [0] = { size = 4, family = 0, slots = { [1] = { id = 4306, count = 1 } } },
        })
        local ns = loadFresh(files)
        -- QM-023: cloth is not routed to the tailor any more, so the delivery
        -- to Amelia is the PLAYER's own classification (a real path).
        ns.Judge:SetOverride(4306, "mail", "Amelia Bankerson")
        local to, items = ns.Judge:FirstDeliveryFrom(ns.Judge:Verdicts())
        w.bags[0].slots[1].locked = true
        ns.Mail:Fill({ to = to, items = items })
        w.pump()
        local st = ns.Mail.lastFill.steps[1]
        check("[9c] locked stack: skipped, and the reason says locked at bag 0 slot 1",
            w.attached[1] == nil and has(st.result, "bag 0 slot 1") and has(st.result, "locked")
            and has(st.result, "skipped"), st.result)
        check("[9c] chat says why it skipped; /fac debug mail prints the same reason",
            w.chatHas("Skipped") and w.chatHas("locked") and has(ns.Debug.Build("mail"), "locked"))
        -- Same item, but absent altogether: the reason lists the bags searched.
        w.bags[0].slots[1] = nil
        ns.Mail:Fill({ to = "Amelia Bankerson", items = { { link = _G.C_Container.GetContainerItemLink(0, 1)
            or "|cff9d9d9d|Hitem:4306::::::::10:::::|h[Silk Cloth]|h|r", count = 1 } } })
        w.pump()
        local st2 = ns.Mail.lastFill.steps[1]
        check("[9c] absent stack: the reason names the item and the bags searched",
            has(st2.result, "no stack of item 4306 in bags 0,1,2,3,4,5"), st2.result)
    end
    reset()
    do
        -- The player levels up between the scan and the click: every link's level
        -- field changes. The item ID is what identifies the stack, not link text.
        local w = buildWorld({
            [0] = { size = 4, family = 0, slots = { [1] = { id = 2589, count = 47 } } },
        }, { splitDelay = 1 })
        local ns = loadFresh(files)
        ns.Alts:Set("bank", "Coppergate")
        ns.Judge:SetKeepCount(2589, 20)
        local to, items = ns.Judge:FirstDeliveryFrom(ns.Judge:Verdicts())
        w.setLevel(11)
        ns.Mail:Fill({ to = to, items = items })
        w.pump()
        local _, id, _, c = _G.GetSendMailItem(1)
        check("[9d] a level-up between scan and click does not strand the split",
            id == 2589 and c == 27 and w.bags[0].slots[1].count == 20, tostring(id) .. " x" .. tostring(c))
    end

    reset()
    do
        -- Bags rearranged between the scan and the click: the scanned slot now holds
        -- another item. Fill must not mail whatever is there now.
        local w = buildWorld({
            [0] = { size = 4, family = 0, slots = { [1] = { id = 2589, count = 47 } } },
        })
        local ns = loadFresh(files)
        ns.Alts:Set("bank", "Coppergate")
        ns.Judge:SetKeepCount(2589, 20)
        local to, items = ns.Judge:FirstDeliveryFrom(ns.Judge:Verdicts())
        w.bags[0].slots[1] = { id = 2592, count = 47, locked = false, settleAt = 0 }   -- Wool Cloth now
        ns.Mail:Fill({ to = to, items = items })
        w.pump()
        local st = ns.Mail.lastFill.steps[1]
        check("[9e] scanned slot now holds another item: nothing attached, nothing split, reason given",
            w.attached[1] == nil and #w.calls.split == 0 and has(st.result, "different item"), st.result)
    end

    reset()
    do
        -- QM-193: a stack LARGER than the destination's remaining floor budget
        -- is split, not mailed whole. 40 in one stack, Brinwen's per-character
        -- floor 20, Brinwen holding none -> 20 ride (a split) and 20 stay.
        local w = buildWorld({
            [0] = { size = 8, family = 0, slots = { [1] = { id = 2589, count = 40 } } },
        }, { splitDelay = 2 })
        override("Syndicator", {
            API = {
                GetInventoryInfoByItemID = function()
                    return { characters = { { character = "Brinwen Stonecursed",
                        realmNormalized = "Realm", className = "PALADIN", race = "Human",
                        sex = 2, bags = 0, bank = 0, mail = 0, equipped = 0,
                        void = 0, auctions = 0 } }, guilds = {} }
                end,
                IsReady = function() return true end,
            },
        })
        local ns = loadFresh(files)
        ns.Alts:Set("bank", "Coppergate")
        assert(ns.Orders.SetHold("Brinwen Stonecursed", 2589, 20))
        ns.Judge:SetOverride(2589, "mail", "Brinwen Stonecursed")

        local rows = ns.Judge:Verdicts()
        check("[10] a 40-stack capped at the floor's 20 carries sendCount 20",
            rows[1] and rows[1].verdict == "mail" and rows[1].sendCount == 20,
            rows[1] and (tostring(rows[1].verdict) .. "/" .. tostring(rows[1].sendCount)))
        check("[10] the row names the gate and the split share",
            rows[1].stockHint == "Brinwen has 0, floor 20 - send 20", tostring(rows[1].stockHint))

        ns.Main:Toggle()
        ns.Main.FillMail()
        w.pump()
        check("[10] SplitContainerItem(0, 1, 20) called once",
            #w.calls.split == 1 and w.calls.split[1][1] == 0
            and w.calls.split[1][2] == 1 and w.calls.split[1][3] == 20,
            #w.calls.split)
        check("[10] the bag keeps the other 20, unlocked",
            w.bags[0].slots[1] and w.bags[0].slots[1].count == 20
            and not w.bags[0].slots[1].locked,
            w.bags[0].slots[1] and w.bags[0].slots[1].count)
        local _, mID, _, mCount = _G.GetSendMailItem(1)
        check("[10] the mail page holds exactly 20", mID == 2589 and mCount == 20,
            tostring(mID) .. " x" .. tostring(mCount))
        check("[10] the chat says what rode and what stayed",
            w.chatHas("1 attached for Brinwen") and w.chatHas("Brinwen has 0, floor 20 - send 20"))
        check("[10] driver unlocked, cursor clear", ns.Mail.filling == false
            and not _G.CursorHasItem())
    end

    reset()
    do
        -- QM-193 player rule: "Brinwen holds exactly 20". She holds 12, her floor
        -- is 20, the bank alt has a 20-stack -> exactly 8 ride (a split), she
        -- ENDS at 20. Not a whole 20-stack, and not 12+20.
        local w = buildWorld({
            [0] = { size = 8, family = 0, slots = { [1] = { id = 2589, count = 20 } } },
        }, { splitDelay = 2 })
        override("Syndicator", {
            API = {
                GetInventoryInfoByItemID = function()
                    return { characters = { { character = "Brinwen Stonecursed",
                        realmNormalized = "Realm", className = "PALADIN", race = "Human",
                        sex = 2, bags = 12, bank = 0, mail = 0, equipped = 0,
                        void = 0, auctions = 0 } }, guilds = {} }
                end,
                IsReady = function() return true end,
            },
        })
        local ns = loadFresh(files)
        ns.Alts:Set("bank", "Coppergate")
        assert(ns.Orders.SetHold("Brinwen Stonecursed", 2589, 20))
        ns.Judge:SetOverride(2589, "mail", "Brinwen Stonecursed")

        local rows = ns.Judge:Verdicts()
        check("[11] held 12 / floor 20: sendCount 8 off a 20-stack",
            rows[1] and rows[1].sendCount == 8,
            rows[1] and tostring(rows[1].sendCount))
        check("[11] the row names the gate", rows[1].stockHint == "Brinwen has 12, floor 20 - send 8",
            tostring(rows[1].stockHint))

        ns.Main:Toggle()
        ns.Main.FillMail()
        w.pump()
        check("[11] SplitContainerItem(0, 1, 8) called once",
            #w.calls.split == 1 and w.calls.split[1][3] == 8, #w.calls.split)
        check("[11] the bag keeps 12, unlocked",
            w.bags[0].slots[1] and w.bags[0].slots[1].count == 12
            and not w.bags[0].slots[1].locked,
            w.bags[0].slots[1] and w.bags[0].slots[1].count)
        check("[11] the recipient lands exactly on the floor: 8 on the mail",
            select(4, _G.GetSendMailItem(1)) == 8, select(4, _G.GetSendMailItem(1)))
    end

    reset()
    out(("\n%d passed, %d failure(s)"):format(passes, failures))
    if failures > 0 then error("splitstack harness failures: " .. failures) end
end

_G.RUN = run
