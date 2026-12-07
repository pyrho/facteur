-- Logic/Mail.lua
-- Fills the game's Send Mail page with one item per toon, faithfully to how
-- Blackthornes Butler's QueueMail fills it: name and subject go in at once,
-- the items one at a time after, as many stacks as one mail holds; the
-- player reads it and presses Send. Nothing is mailed without that press.

local _, ns = ...

local Mail = {}

-- Items per mail (modern client global).
Mail.ATTACHMENTS = tonumber(rawget(_G, "ATTACHMENTS_MAX_SEND")) or 12
-- Seconds between picking up and checking one attachment, and how often / how
-- many times a newly split stack is polled in its destination bag slot.
local ATTACH_STEP = 0.35
Mail.ATTACH_STEP = ATTACH_STEP
Mail.SPLIT_STEP = 0.1
Mail.SPLIT_TRIES = 20

local function CursorHas()
    local fn = rawget(_G, "CursorHasItem")
    if type(fn) ~= "function" then return false end
    local ok, has = pcall(fn)
    return ok and has and true or false
end

local function ClearCursor()
    if CursorHas() then ns.Call("ClearCursor") end
end

local function BagIDs()
    if ns.Scan and type(ns.Scan.BAGS) == "table" and #ns.Scan.BAGS > 0 then
        return ns.Scan.BAGS
    end
    local ids = { 0, 1, 2, 3, 4 }
    local reagent = _G.Enum and _G.Enum.BagIndex and _G.Enum.BagIndex.ReagentBag
    if type(reagent) == "number" then ids[#ids + 1] = reagent end
    return ids
end

local function ItemIDFromLink(link)
    if type(link) ~= "string" then return nil end
    return tonumber(link:match("item:(%d+)"))
end

--- Click the mail's attachment slot `i` with whatever is on the cursor.
--- ClickSendMailItemButton is the intended entry point; the numbered button
--- frames are the fallback when the global is absent on this client.
--- Returns whether an entry point was invoked, and a one-line account of what
--- it returned (the send-mail clicks return nothing; the cursor is the proof),
--- which /fac debug mail prints.
local function AttachInto(i)
    local fn = rawget(_G, "ClickSendMailItemButton")
    if type(fn) == "function" then
        local ok, err = ns.PCall(fn, i)
        return true, ok and ("ClickSendMailItemButton(" .. i .. ") ran")
            or ("ClickSendMailItemButton(" .. i .. ") THREW: " .. tostring(err))
    end
    local btn = _G["SendMailAttachment" .. i]
    if btn and btn.Click then
        local ok, err = ns.PCall(btn.Click, btn)
        return true, ok and ("SendMailAttachment" .. i .. ":Click() ran")
            or ("SendMailAttachment" .. i .. ":Click() THREW: " .. tostring(err))
    end
    return false, "no ClickSendMailItemButton and no SendMailAttachment" .. i
end

--- Right-click an attachment slot to pull an over-sized stack back to bags.
local function DetachSlot(i)
    local fn = rawget(_G, "ClickSendMailItemButton")
    if type(fn) == "function" then
        return ns.PCall(fn, i, true)
    end
    local btn = _G["SendMailAttachment" .. i]
    if btn and btn.Click then
        return ns.PCall(btn.Click, btn, "RightButton")
    end
    return false
end

--- Stack count currently sitting in Send Mail attachment slot `i`, or nil
--- when empty or GetSendMailItem is absent.
local function AttachedCount(i)
    local fn = rawget(_G, "GetSendMailItem")
    if type(fn) ~= "function" then return nil end
    local ok, name, _, _, stackCount = ns.PCall(fn, i)
    if not ok or name == nil then return nil end
    return tonumber(stackCount) or 1
end

--- First empty Send Mail attachment slot (1..Mail.ATTACHMENTS), skipping any
--- slot already used in this fill.
local function FreeMailSlot(used)
    local has = rawget(_G, "HasSendMailItem")
    for i = 1, Mail.ATTACHMENTS do
        if not used[i] then
            if type(has) ~= "function" then return i end
            local ok, held = pcall(has, i)
            if ok and not held then return i end
        end
    end
    return nil
end

--- How many of the Send Mail page's attachment slots hold something right now,
--- and how many it has. Read-only (HasSendMailItem is what MailFrame.lua itself
--- asks per slot).
function Mail:Attached()
    local filled = 0
    local has = rawget(_G, "HasSendMailItem")
    if type(has) == "function" then
        for i = 1, Mail.ATTACHMENTS do
            local ok, held = pcall(has, i)
            if ok and held then filled = filled + 1 end
        end
    end
    return filled, Mail.ATTACHMENTS
end

--- What bag slot (bag, slot) holds: itemID, stackCount, locked, link.
--- The link comes from GetContainerItemLink first, the same call Scan stores,
--- then the container info's hyperlink.
local function SlotHolds(bag, slot)
    local data = ns.Call({ "C_Container.GetContainerItemInfo" }, bag, slot)
    if type(data) ~= "table" then return nil end
    local link = ns.Call({ "C_Container.GetContainerItemLink" }, bag, slot)
    if type(link) ~= "string" then
        link = type(data.hyperlink) == "string" and data.hyperlink or nil
    end
    local itemID = tonumber(data.itemID) or ItemIDFromLink(link)
    if not itemID then return nil end
    local count = tonumber(data.stackCount) or tonumber(data.count) or 1
    local locked = (data.isLocked == true or data.locked == true)
    return itemID, count, locked, link
end

local function WantItemID(item)
    return tonumber(item.itemID) or ItemIDFromLink(item.link)
end

-- Why a slot was refused, in the words /fac debug mail prints.
local WHY = {
    empty = "it is empty now",
    other = "it holds a different item now",
    locked = "the stack is locked (cursor, a mail slot or a split in flight)",
    link = "the item link does not match",
    small = "the stack is smaller than the count to mail",
}

--- True when (bag, slot) holds an unlocked stack usable for `item`; on a
--- refusal the second return is a key of WHY. The item is matched by item ID:
--- a link is compared only when no ID can be read from it, because the link
--- text carries the player's level and changes between the scan and the click.
local function SlotMatches(bag, slot, item)
    local id, count, locked, link = SlotHolds(bag, slot)
    if not id then return false, "empty" end
    local wantID = WantItemID(item)
    if wantID and id ~= wantID then return false, "other" end
    if locked then return false, "locked" end
    if not wantID then
        if type(item.link) ~= "string" or type(link) ~= "string"
            or not link:find(item.link, 1, true) then
            return false, "link"
        end
    end
    local need = tonumber(item.count)
    if need and need > 0 then
        if item.split then
            if count <= need then return false, "small" end
        else
            if count < need then return false, "small" end
        end
    end
    return true, count, id
end

--- Find one unlocked carried stack matching `item` in every bag Scan reads
--- (the reagent bag included). Returns bag, slot, count, itemID; or nil and
--- why not (a locked stack of that item is named, else the bags searched).
local function FindStack(item)
    local bags = BagIDs()
    local lockedAt
    for _, b in ipairs(bags) do
        local num = tonumber(ns.Call({ "C_Container.GetContainerNumSlots" }, b)) or 0
        for s = 1, num do
            local ok, count, id = SlotMatches(b, s, item)
            if ok then return b, s, count, id end
            if count == "locked" and not lockedAt then lockedAt = { b, s } end
        end
    end
    if lockedAt then
        return nil, ("the only stack, bag %d slot %d, is locked"):format(lockedAt[1], lockedAt[2])
    end
    return nil, ("no stack of item %s in bags %s"):format(
        tostring(WantItemID(item) or "?"), table.concat(bags, ","))
end

--- Resolve the source bag slot for `item`. When `bag`/`slot` were specified by
--- Judge, check that exact slot only so a locked mail stack never falls back
--- onto a kept stack of the same item. Returns bag, slot, count, itemID; or
--- nil and a sentence saying why.
local function ResolveSource(item)
    if item.bag ~= nil and item.slot ~= nil then
        local ok, count, id = SlotMatches(item.bag, item.slot, item)
        if ok then return item.bag, item.slot, count, id end
        return nil, ("bag %s slot %s: %s"):format(tostring(item.bag), tostring(item.slot),
            WHY[count] or tostring(count))
    end
    return FindStack(item)
end

--- Bitmask overlap without relying on Lua 5.1's `bit` global (absent in fengari).
local function SharesFamily(a, b)
    a, b = tonumber(a) or 0, tonumber(b) or 0
    while a > 0 and b > 0 do
        if a % 2 == 1 and b % 2 == 1 then return true end
        a, b = math.floor(a / 2), math.floor(b / 2)
    end
    return false
end

local function ItemFamily(itemID)
    if not itemID then return 0 end
    local ci = rawget(_G, "C_Item")
    local fn = type(ci) == "table" and rawget(ci, "GetItemFamily")
    if type(fn) ~= "function" then return 0 end
    local fam = ns.Call(fn, itemID)
    return tonumber(fam) or 0
end

local function BagFreeFamily(bag)
    local cc = rawget(_G, "C_Container")
    local fn = type(cc) == "table" and rawget(cc, "GetContainerNumFreeSlots")
    if type(fn) ~= "function" then return nil, 0 end
    local free, family = ns.Call(fn, bag)
    return tonumber(free), tonumber(family) or 0
end

--- Pick an empty bag slot to stage a split stack: source bag first (known to
--- accept the item), then ordinary bags (family == 0), then matching specialty
--- or reagent bags. Reserves the slot in `reserved` for this Fill().
local function EmptyBagSlot(reserved, fromBag, itemID)
    local itemFamily = ItemFamily(itemID)
    local reagent = _G.Enum and _G.Enum.BagIndex and _G.Enum.BagIndex.ReagentBag
    local function FreeIn(bag)
        local num = tonumber(ns.Call({ "C_Container.GetContainerNumSlots" }, bag)) or 0
        for slot = 1, num do
            local key = bag .. ":" .. slot
            if not reserved[key] then
                local info = ns.Call({ "C_Container.GetContainerItemInfo" }, bag, slot)
                if info == nil then
                    reserved[key] = true
                    return bag, slot
                end
            end
        end
        return nil
    end
    local function Takes(bag, sameBag)
        local free, family = BagFreeFamily(bag)
        if free ~= nil and free <= 0 then return false end
        return sameBag or family == 0 or SharesFamily(family, itemFamily)
    end

    if fromBag ~= nil and Takes(fromBag, true) then
        local b, s = FreeIn(fromBag)
        if b then return b, s end
    end
    local bags = BagIDs()
    for _, bag in ipairs(bags) do
        if bag ~= fromBag and bag ~= reagent then
            local free, family = BagFreeFamily(bag)
            if (free == nil or free > 0) and family == 0 then
                local b, s = FreeIn(bag)
                if b then return b, s end
            end
        end
    end
    for _, bag in ipairs(bags) do
        if bag ~= fromBag then
            local free, family = BagFreeFamily(bag)
            if (free == nil or free > 0) and family ~= 0 and SharesFamily(family, itemFamily) then
                local b, s = FreeIn(bag)
                if b then return b, s end
            end
        end
    end
    return nil
end

--- How many distinct item names one summary spells out before "+N more".
local SUMMARY_NAMES = 4

--- The item name a fill step carries, read from its link: the whole stack's
--- name with no extra item-info call, because the link is what the scan stored.
local function StepName(step)
    local link = type(step.link) == "string" and step.link or ""
    local name = link:match("|h%[(.-)%]|h")
    if name and name ~= "" then return name end
    return ("item %s"):format(tostring(step.itemID or "?"))
end

--- What a fill actually put on the mail page, as one line:
--- "4 stacks (x27 Feathered Arrow, x5 Linen Cloth)". Counts come from the fill
--- itself (step.attachedCount, else the count it asked for), never from another
--- addon's memory. nil when nothing was attached.
function Mail:FillSummary(steps)
    local order, counts, stacks = {}, {}, 0
    for _, step in ipairs(type(steps) == "table" and steps or {}) do
        if type(step) == "table" and step.result == "attached" then
            stacks = stacks + 1
            local name = StepName(step)
            if counts[name] == nil then
                counts[name] = 0
                order[#order + 1] = name
            end
            counts[name] = counts[name] + (tonumber(step.attachedCount)
                or tonumber(step.wantCount) or 1)
        end
    end
    if stacks == 0 then return nil end
    local parts = {}
    for i, name in ipairs(order) do
        if i > SUMMARY_NAMES then break end
        parts[#parts + 1] = ("x%d %s"):format(counts[name], name)
    end
    if #order > SUMMARY_NAMES then
        parts[#parts + 1] = ("+%d more"):format(#order - SUMMARY_NAMES)
    end
    return ("%d stack%s (%s)"):format(stacks, stacks == 1 and "" or "s",
        table.concat(parts, ", "))
end

--- QM-159: the player's rule (2026-12-07) -- conjured items are NEVER mailed. A
--- conjured stack belongs to the caster's session; mailed it is waste, and some
--- conjured items do not survive the mail at all. The gate below enforces it
--- wherever the verdict says mail.
---
--- Provenance of the detection, read from the client's own index before it was
--- written (api-forever.json, generatedAt 2026-11-20, upstream
--- Gethe/wow-ui-source@forever + Ketho/BlizzardInterfaceResources@forever):
--- 16001 exposes NO conjured flag. No namespace carries an IsConjured* function,
--- C_Item.GetItemInfo's 18 returns end at isCraftingReagent / itemDescription,
--- there is no CONJURED global, and TooltipDataLineType has no conjured line.
--- The one signal the client gives for free is the item's own name: the game
--- names conjured goods "Conjured <something>". So this answers TRUE only for a
--- name it could READ and that proves it; nil means "cannot prove" and the gate
--- MAILS -- refusing on a guess would strand a normal stack, and the player's
--- rule is about what is proven conjured, not what looks like it.
Mail.CONJURED_WHY = "conjured item in the pile: %s - never mailed, it belongs to the caster's session"

--- The item's name: the link's own text first (what Scan stored, no API call),
--- then the caller's `name`, then C_Item.GetItemInfo's first return. nil when
--- none of them answers.
local function ItemName(item)
    local link = type(item.link) == "string" and item.link or ""
    local name = link:match("|h%[(.-)%]|h")
    if type(name) == "string" and name ~= "" then return name end
    if type(item.name) == "string" and item.name ~= "" then return item.name end
    local id = WantItemID(item)
    if not id then return nil end
    local ci = rawget(_G, "C_Item")
    local fn = type(ci) == "table" and rawget(ci, "GetItemInfo") or nil
    if type(fn) ~= "function" then return nil end
    local ok, got = pcall(ns.Call, fn, id)
    if ok and type(got) == "string" and got ~= "" then return got end
    return nil
end

--- True only when the client's own name for `item` PROVES it conjured; nil when
--- nothing proves it (an unreadable name included) -- see the note above.
function Mail:IsConjured(item)
    if type(item) ~= "table" then return nil end
    local name = ItemName(item)
    if type(name) ~= "string" or name == "" then return nil end
    if name:find("^Conjured ") then return true end
    return nil
end

--- Would a fill be allowed right now for a mail to `to`? Read-only: same
--- checks, same order, same wording as the top of Fill, so /fac debug can say
--- "canFill=false reason=..." without touching the mail page.
function Mail:CanFill(to)
    if self.filling then return false, "already filling a mail" end
    if not (type(to) == "string" and to ~= "") then
        return false, "nobody to mail"
    end
    -- Never address a mail to the character holding it.
    local me = ns.Call({ "UnitName" }, "player")
    if ns.SameToon(to, me) then
        return false, "that is you - refusing to mail to yourself"
    end
    if not _G.SendMailNameEditBox then return false, "open a mailbox first" end
    -- SendMailNameEditBox survives the mailbox closing, so test the frame
    -- itself; otherwise a fill started at the box keeps picking items up.
    local mailFrame = _G.MailFrame or _G.SendMailFrame
    if mailFrame and mailFrame.IsShown and not mailFrame:IsShown() then
        return false, "open a mailbox first"
    end
    if InCombatLockdown and InCombatLockdown() then return false, "not in combat" end
    return true
end

--- QM-026: a finished Fill is one of the moments the gold history samples (the
--- module lives in UI/GoldGraph.lua and loads later, so it is read at call time;
--- the sample itself is rate-limited and never runs in combat).
local function SampleGold()
    local graph = ns.GoldGraph
    if type(graph) == "table" and type(graph.Take) == "function" then
        pcall(graph.Take)
    end
end

--- Fill the Send Mail page for one delivery: { to, items = { {link,...} } }.
--- Every attempt leaves a record in Mail.lastFill (the slots it tried, what
--- each click left on the cursor, how it ended) for /fac debug mail.
function Mail:Fill(delivery)
    local name = delivery.to or delivery.name
    local canFill, why = self:CanFill(name)
    if not canFill then
        -- A second press while a fill is running must not overwrite its record.
        if not self.filling then
            self.lastFill = { at = ns.Now(), to = name, refused = why, steps = {} }
        end
        return false, why
    end
    local nameBox = _G.SendMailNameEditBox
    local mailFrame = _G.MailFrame or _G.SendMailFrame
    local attempt = { at = ns.Now(), to = name, steps = {} }
    self.lastFill = attempt

    -- QM-103: the mailbox refuses a soulbound item, so never click an attach for
    -- one. Count them, name them once, and carry on with the rest of the pile: a
    -- mixed fill must not abort because one row cannot leave the toon. Runs
    -- BEFORE the page is touched, so an all-bound delivery writes nothing.
    local items = type(delivery.items) == "table" and delivery.items or {}
    local refusedBound, boundWhy = 0, nil
    if #items > 0 then
        local attachable = {}
        for _, item in ipairs(items) do
            if type(item) == "table" and item.bound then
                refusedBound = refusedBound + 1
                if not boundWhy then
                    boundWhy = "soulbound item in the pile: " .. StepName(item)
                end
            else
                attachable[#attachable + 1] = item
            end
        end
        items = attachable
    end
    if refusedBound > 0 then
        attempt.refusedBound, attempt.boundWhy = refusedBound, boundWhy
        if #items == 0 then
            attempt.wanted, attempt.fit = 0, 0
            attempt.result = "nothing attached: " .. boundWhy
            return false, boundWhy
        end
        ns.Print(boundWhy .. " - not attached")
    end

    -- QM-159: the player's rule -- a conjured stack is never mailed. Same
    -- discipline as the bound gate above: count them, name the first, say so at
    -- press time, and carry on with the rest of the pile (a mixed fill must not
    -- abort because one row belongs to the caster's session). Runs BEFORE the
    -- page is touched, so an all-conjured delivery writes nothing.
    local refusedConjured, conjuredWhy = 0, nil
    if #items > 0 then
        local attachable = {}
        for _, item in ipairs(items) do
            if type(item) == "table" and Mail:IsConjured(item) then
                refusedConjured = refusedConjured + 1
                if not conjuredWhy then
                    conjuredWhy = Mail.CONJURED_WHY:format(ItemName(item) or StepName(item))
                end
            else
                attachable[#attachable + 1] = item
            end
        end
        items = attachable
    end
    if refusedConjured > 0 then
        attempt.refusedConjured, attempt.conjuredWhy = refusedConjured, conjuredWhy
        -- The session's total: /fac debug reads it on every dump, whatever the
        -- last fill was (lastFill is overwritten by the next press).
        Mail.conjuredRefused = (Mail.conjuredRefused or 0) + refusedConjured
        if #items == 0 then
            attempt.wanted, attempt.fit = 0, 0
            attempt.result = "nothing attached: " .. conjuredWhy
            -- The caller prints the returned sentence; saying it here too would
            -- read as two refusals for one press.
            return false, conjuredWhy
        end
        ns.Print(conjuredWhy .. " - not attached")
    end

    -- The Send Mail tab (a mailbox opens on the Inbox tab).
    local tab = _G.MailFrameTab2
    if tab then
        if type(_G.MailFrameTab_OnClick) == "function" then
            ns.Call(_G.MailFrameTab_OnClick, tab, 2)
        elseif tab.Click then
            ns.Call(tab.Click, tab)
        end
    end

    ns.Call(nameBox.SetText, nameBox, name)
    local subject = _G.SendMailSubjectEditBox
    if subject then
        ns.Call(subject.SetText, subject, delivery.subject or "From Facteur")
    end
    -- QM-080: an ORDERS mail carries a BODY as well -- the shortfall is written
    -- down, so a partial send can never read as a complete one. Best effort: a
    -- client without the body box still gets the items and the subject.
    local bodyBox = _G.SendMailBodyEditBox
    if bodyBox and type(delivery.body) == "string" and delivery.body ~= "" then
        ns.Call(bodyBox.SetText, bodyBox, delivery.body)
    end

    -- QM-010: the caller may put this toon's surplus on the SAME mail (Fill mail
    -- at a mailbox, recipient = the bank alt). Mail never decides the amount and
    -- never presses Send; it writes the money once per fill, after the items.
    local moneyApplied = false
    -- QM-118: the success sentence names ITEMS and gold ("one Send covers items
    -- and gold"), so it may only print when a pile is riding too. A gold-only
    -- fill prints its own "rides alone" sentence below, and printing both made
    -- one press read as two mails with the first line a lie. The REFUSAL stays
    -- outside that flag: a gold-only mail whose money did not stick must still
    -- say so.
    local function ApplyMoney(withItems)
        local copper = math.floor(tonumber(delivery.money) or 0)
        if copper <= 0 or moneyApplied then return end
        moneyApplied = true
        local rec = { at = ns.Now(), to = name, copper = copper, method = "none" }
        local okMoney, whyMoney = Mail:MoneyOnMail(copper, rec)
        if okMoney then
            attempt.money = copper
            if withItems then
                ns.Print((("%s rides the same mail - one Send covers items and gold."):format(
                    ns.Prices.Money(copper))))
            end
        else
            attempt.moneyWhy = tostring(whyMoney)
            ns.Print("the items are on the mail, but the money did not stick: " .. tostring(whyMoney))
        end
    end

    if #items == 0 then
        attempt.wanted, attempt.fit = 0, 0
        -- A gold-only mail is a real outcome (QM-010): no items, but the
        -- surplus still rides. ApplyMoney runs where the item branch used to
        -- cut it off entirely. QM-118: withItems=false -- this mail carries no
        -- items, and the "rides alone" line below is the one true sentence.
        ApplyMoney(false)
        if attempt.money then
            attempt.result = "gold-only mail (0 items)"
            SampleGold()
            ns.Print((ns.Prices.Money(attempt.money))
                .. " rides alone - no items, one Send covers the gold.")
        else
            attempt.result = "nothing to mail"
            ns.Print("Nothing to mail.")
        end
        return true
    end
    -- One mail holds ATTACHMENTS_MAX_SEND stacks; the rest wait for the next
    -- /fac mail. Subtract any slots already holding attachments so we never
    -- overwrite them.
    local wanted = #items
    local alreadyAttached = Mail:Attached()
    local room = math.max(0, Mail.ATTACHMENTS - alreadyAttached)
    items = Mail:Fit(items, room)
    attempt.wanted, attempt.fit = wanted, #items
    if #items == 0 then
        attempt.result = "done: 0 attached (mail full)"
        attempt.attached = 0
        attempt.slotsFilledAfter = alreadyAttached
        ns.Print(("Send Mail already holds %d/%d attachment(s) - press Send, then /fac mail again.")
            :format(alreadyAttached, Mail.ATTACHMENTS))
        -- QM-118: the items are ALREADY on this mail (that is why no new stack
        -- fits), so "one Send covers items and gold" is true here.
        ApplyMoney(alreadyAttached > 0)
        return true
    end

    self.filling = true
    local attached, splitBlocked, pulledBack = 0, false, 0
    local index, reserved, usedMailSlots = 0, {}, {}

    -- Close the record and release the driver. `result` is the outcome line
    -- /fac debug mail prints.
    local function Finish(result)
        attempt.result = result
        attempt.attached = attached
        attempt.slotsFilledAfter = Mail:Attached()
        Mail.filling = false
    end

    local function Done()
        local extra = ""
        if splitBlocked then
            extra = " (split needed a free bag slot)"
        elseif pulledBack > 0 then
            extra = (" (%d pulled back)"):format(pulledBack)
        end
        Finish(("done: %d attached%s"):format(attached, extra))
        ClearCursor()
        if splitBlocked and attached == 0 then
            ns.Print("Need a free bag slot to split a stack - free one slot and press Fill mail again.")
        else
            -- One line for the whole fill (QM-012): how many stacks went on and
            -- what they were, counted from the fill's own steps.
            local summary = Mail:FillSummary(attempt.steps)
            ns.Print((summary and "%d attached for %s: %s. Check it and press Send."
                or "%d attached for %s. Check it and press Send."):format(attached, name, summary))
            if splitBlocked then
                ns.Print("Free a bag slot to split the remaining stack(s), then press Fill mail again.")
            elseif wanted > #items then
                ns.Print(("%d more stack(s) did not fit one mail - press Send, then /fac mail again.")
                    :format(wanted - #items))
            end
        end
        ApplyMoney(#items > 0)
        if attached > 0 then SampleGold() end
    end

    local function Aborted()
        if InCombatLockdown and InCombatLockdown() then
            Finish("stopped: in combat")
            ClearCursor()
            ns.Print("stopped: in combat")
            return true
        end
        if mailFrame and mailFrame.IsShown and not mailFrame:IsShown() then
            Finish("stopped: the mailbox closed")
            ClearCursor()
            ns.Print("stopped: the mailbox closed")
            return true
        end
        return false
    end

    -- Wrap every timer callback so an unexpected API error always unlocks the
    -- driver and clears the cursor instead of stranding Mail.filling = true.
    local function Guard(fn)
        return function()
            local ok, err = pcall(fn)
            if not ok then
                Finish("error: " .. tostring(err))
                ClearCursor()
                ns.Print("mail fill stopped: " .. tostring(err))
            end
        end
    end

    local Step

    local function AttachFrom(srcBag, srcSlot, wantCount, item, step)
        local attachSlot = FreeMailSlot(usedMailSlots)
        if not attachSlot then
            step.result = "no free mail attachment slot"
            Done()
            return
        end
        -- PickupContainerItem returns nothing; the cursor is the only proof.
        ClearCursor()
        ns.Call({ "C_Container.PickupContainerItem" }, srcBag, srcSlot)
        step.picked = CursorHas()
        if not step.picked then
            step.result = "pickup left the cursor empty - skipped"
            C_Timer.After(ATTACH_STEP, Guard(Step))
            return
        end
        step.attachSlot = attachSlot
        local invoked, account = AttachInto(attachSlot)
        step.click = account
        step.cursorAfter = CursorHas()
        if not invoked then
            ClearCursor()
            step.result = "no attachment slot to click"
            Finish("stopped: no attachment slot to click")
            ns.Print("no attachment slot to click - mail it by hand")
            return
        end
        if step.cursorAfter then
            -- The click did not take the stack: put it back and stop.
            ClearCursor()
            step.result = "cursor still holding the item: not attached"
            Finish("stopped: the click did not take the stack")
            ns.Print("couldn't attach " .. tostring(item.link) .. " - do it by hand")
            return
        end
        usedMailSlots[attachSlot] = true
        attached = attached + 1
        step.result = "attached"

        C_Timer.After(ATTACH_STEP, Guard(function()
            if Aborted() then return end
            -- Verify the attached stack count matches what we asked for: if
            -- the client attached more than `wantCount`, pull it right back.
            local actual = AttachedCount(attachSlot)
            if actual ~= nil then step.attachedCount = actual end
            if actual and wantCount and wantCount > 0 and actual > wantCount then
                DetachSlot(attachSlot)
                ClearCursor()
                usedMailSlots[attachSlot] = nil
                attached = math.max(0, attached - 1)
                pulledBack = pulledBack + 1
                step.result = ("pulled back: attached %d, wanted %d"):format(actual, wantCount)
                ns.Print(("Pulled back %s: mail held %d instead of %d.")
                    :format(tostring(item.link), actual, wantCount))
            end
            Step()
        end))
    end

    Step = function()
        -- The player can close the mailbox or pull aggro mid-fill: stop
        -- picking items up rather than dragging them out of the bags.
        if Aborted() then return end
        index = index + 1
        if index > #items then return Done() end
        local item = items[index]
        local step = { n = index, link = item.link }
        attempt.steps[#attempt.steps + 1] = step
        local bag, slot, stackCount, itemID = ResolveSource(item)
        if not bag then
            -- On a miss ResolveSource returns nil and a sentence (in `slot`).
            local why = type(slot) == "string" and slot or "no stack found"
            step.why = why
            step.result = why .. " - skipped"
            ns.Print(("Skipped %s: %s."):format(tostring(item.link), why))
            C_Timer.After(ATTACH_STEP, Guard(Step))
            return
        end
        step.bag, step.slot = bag, slot

        local need = tonumber(item.count)
        if need and need > 0 then step.wantCount = need end
        local needsSplit = (need ~= nil and need > 0 and stackCount > need)
        if needsSplit then
            step.split = true
            local toBag, toSlot = EmptyBagSlot(reserved, bag, itemID)
            if not toBag then
                splitBlocked = true
                step.result = "no free bag slot to split stack - skipped"
                C_Timer.After(ATTACH_STEP, Guard(Step))
                return
            end
            ClearCursor()
            ns.Call({ "C_Container.SplitContainerItem" }, bag, slot, need)
            step.splitPicked = CursorHas()
            if not step.splitPicked then
                step.result = "split left the cursor empty - skipped"
                C_Timer.After(ATTACH_STEP, Guard(Step))
                return
            end
            ns.Call({ "C_Container.PickupContainerItem" }, toBag, toSlot)
            if CursorHas() then
                -- Destination slot refused the split (e.g. wrong bag family).
                ClearCursor()
                step.result = "destination bag slot rejected split - skipped"
                C_Timer.After(ATTACH_STEP, Guard(Step))
                return
            end
            step.splitBag, step.splitSlot = toBag, toSlot
            local tries = 0
            local function WaitSplit()
                if Aborted() then return end
                tries = tries + 1
                local gotID, gotCount, locked = SlotHolds(toBag, toSlot)
                if gotID == itemID and gotCount == need and not locked then
                    step.splitTries = tries
                    -- The staged stack leaves the bag on the attach click, so the
                    -- slot is free for the next split in this fill. Holding the
                    -- reservation refused the (freeSlots+1)th over-cap stack with
                    -- "no free bag slot" while every earlier one was empty (0.19.4).
                    reserved[toBag .. ":" .. toSlot] = nil
                    AttachFrom(toBag, toSlot, need, item, step)
                    return
                end
                if tries >= Mail.SPLIT_TRIES then
                    step.splitTries = tries
                    step.result = ("split did not settle in bag %d slot %d (got %s x%s)")
                        :format(toBag, toSlot, tostring(gotID), tostring(gotCount))
                    -- The split-off stack is sitting in that bag slot, so free the
                    -- reservation for the next stack -- and SAY so: this used to
                    -- drop the stack silently while the summary read as if the mail
                    -- were complete (0.19.5).
                    reserved[toBag .. ":" .. toSlot] = nil
                    ns.Print((("Skipped %s: %s.")):format(tostring(item.link), step.result))
                    C_Timer.After(ATTACH_STEP, Guard(Step))
                    return
                end
                C_Timer.After(Mail.SPLIT_STEP, Guard(WaitSplit))
            end
            C_Timer.After(Mail.SPLIT_STEP, Guard(WaitSplit))
            return
        end

        AttachFrom(bag, slot, need, item, step)
    end

    C_Timer.After(0.1, Guard(Step))
    return true
end

--- Tick the "Send Money" radio: SendMailSendMoneyButton, the CheckButton with
--- id 1 (SendMailCODButton is id 2). NOT SendMailMoneyButton: that name is the
--- Frame around the money boxes and has no SetChecked. Only the Send Money side
--- is touched; the C.O.D. radio is left to Blizzard.
--- Returns what happened, and whether the page is safe to fill: a page with
--- no such radio has no C.O.D. mode to fall into, so "missing" is fine.
local function TickSendMoneyRadio()
    local radio = rawget(_G, "SendMailSendMoneyButton")
    if type(radio) ~= "table" then return "missing", true end
    if InCombatLockdown and InCombatLockdown() then return "skipped: in combat", false end
    local okSet, errSet = ns.PCall(radio.SetChecked, radio, true)
    if not okSet then return "THREW: " .. tostring(errSet), false end
    local okGet, checked = ns.PCall(radio.GetChecked, radio)
    if not okGet then return "set, not read back", true end
    if checked then return "ticked", true end
    return "not ticked", false
end

--- Put `copper` in the money input frame, the way Blizzard does at
--- MailFrame.lua:1489. MoneyInputFrame_SetCopper first; the three boxes only
--- when that global is missing (or it threw). Returns the name of the path that
--- wrote it, or nil and why not.
local function FillMoneyInput(copper)
    local frame = rawget(_G, "SendMailMoney")
    local setCopper = rawget(_G, "MoneyInputFrame_SetCopper")
    local why
    if type(setCopper) == "function" and type(frame) == "table" then
        local ok, err = ns.PCall(setCopper, frame, copper)
        if ok then return "MoneyInputFrame_SetCopper" end
        why = "MoneyInputFrame_SetCopper THREW: " .. tostring(err)
    end
    local gold, silver, bronze = rawget(_G, "SendMailMoneyGold"), rawget(_G, "SendMailMoneySilver"),
        rawget(_G, "SendMailMoneyCopper")
    if type(gold) == "table" and type(silver) == "table" and type(bronze) == "table" then
        ns.Call(gold.SetText, gold, tostring(math.floor(copper / 10000)))
        ns.Call(silver.SetText, silver, tostring(math.floor(copper / 100) % 100))
        ns.Call(bronze.SetText, bronze, tostring(copper % 100))
        return "SendMailMoneyGold/Silver/Copper:SetText", why
    end
    return nil, why
end

--- What the input frame holds now, in copper: MoneyInputFrame_GetCopper (the
--- call Send itself makes), else the three boxes. nil when neither can be read.
local function ReadMoneyInput()
    local frame, get = rawget(_G, "SendMailMoney"), rawget(_G, "MoneyInputFrame_GetCopper")
    if type(get) == "function" and type(frame) == "table" then
        local ok, value = pcall(get, frame)
        value = ok and tonumber(value) or nil
        if value then return math.floor(value) end
    end
    local gold, silver, bronze = rawget(_G, "SendMailMoneyGold"), rawget(_G, "SendMailMoneySilver"),
        rawget(_G, "SendMailMoneyCopper")
    if type(gold) == "table" and type(silver) == "table" and type(bronze) == "table" then
        local ok, value = pcall(function()
            return (tonumber(gold:GetText()) or 0) * 10000 + (tonumber(silver:GetText()) or 0) * 100
                + (tonumber(bronze:GetText()) or 0)
        end)
        if ok then return value end
    end
    return nil
end

--- Put `copper` on the mail page that is already open: tick the Send Money
--- radio, write the money input frame, read it back. Nothing is sent and no
--- recipient is set here -- Mail:FillMoney calls it for a money-only mail, and
--- Mail:Fill calls it so the surplus rides the same Send as the items (QM-010).
--- `rec` is the record /fac debug mail prints (a fresh one when not given);
--- method = "inputframe" | "setter" | "none". Returns true, or false and why.
function Mail:MoneyOnMail(copper, rec)
    rec = type(rec) == "table" and rec or { at = ns.Now() }
    if rec.method == nil then rec.method = "none" end
    Mail.lastMoney = rec
    local function refuse(why)
        rec.refused = why
        return false, why
    end
    copper = math.floor(tonumber(copper) or 0)
    rec.copper = copper
    if copper <= 0 then return refuse("nothing to send") end

    -- The amount that gets sent is whatever the money INPUT frame holds when the
    -- player presses Send: SendMailButtonMixin:OnClick (Blizzard_MailFrame/
    -- MailFrame.lua:1256) reads MoneyInputFrame_GetCopper(SendMailMoney), zeroes
    -- SetSendMailMoney, and sets it again only if the Send Money radio is ticked
    -- (otherwise the amount goes as C.O.D.). So, in this order:
    --   1. tick the Send Money radio;
    --   2. put the amount in the input frame;
    --   3. SetSendMailMoney, only if there is no input frame to fill. It is a
    --      no-op at Send time (Blizzard overwrites it): a last-ditch attempt.
    local radio, radioOk = TickSendMoneyRadio()
    rec.radio = radio
    if not radioOk then
        -- Money in the input frame with the radio off would be mailed as C.O.D.
        return refuse(("could not tick Send Money (%s) - tick it by hand, then enter the amount"):format(radio))
    end

    local done = false
    local via, errIn = FillMoneyInput(copper)
    rec.inputErr = errIn
    if via then
        rec.method, rec.via = "inputframe", via
        rec.readback = ReadMoneyInput()
        if rec.readback ~= nil and rec.readback ~= copper then
            return refuse(("the money box holds %s, not %s - set the amount by hand"):format(
                ns.Prices.Money(rec.readback), ns.Prices.Money(copper)))
        end
        done = true
    else
        local setter = rawget(_G, "SetSendMailMoney")
        if type(setter) == "function" then
            local okSet, errSet = ns.PCall(setter, copper)
            rec.method, rec.via = "setter", "SetSendMailMoney"
            rec.setterOk, rec.setterErr = okSet, (not okSet) and tostring(errSet) or nil
            if not okSet then return refuse("SetSendMailMoney failed: " .. tostring(errSet)) end
            done = true
        end
    end
    if not done then return refuse("this client has no money field on the mail") end
    rec.prepared = copper
    return true
end

--- Fill the Send Mail page with money only: recipient set, amount in the money
--- input frame, the Send Money radio ticked, nothing sent. The player presses Send.
--- Mail.lastMoney records the branch taken: method = "inputframe" | "setter" |
--- "none" (/fac debug mail prints it).
function Mail:FillMoney(to, copper)
    -- The record /fac debug prints: what was asked, which path took it.
    local rec = { at = ns.Now(), to = to, copper = tonumber(copper), method = "none" }
    Mail.lastMoney = rec
    local function refuse(why)
        rec.refused = why
        return false, why
    end
    if not (type(to) == "string" and to ~= "") then return refuse("nobody to mail") end
    copper = math.floor(tonumber(copper) or 0)
    rec.copper = copper
    if copper <= 0 then return refuse("nothing to send") end
    local me = ns.Call({ "UnitName" }, "player")
    if ns.SameToon(to, me) then return refuse("that is you - refusing to mail to yourself") end

    local mailFrame = _G.MailFrame or _G.SendMailFrame
    if mailFrame and mailFrame.IsShown and not mailFrame:IsShown() then
        return refuse("open a mailbox first")
    end
    if _G.InCombatLockdown and InCombatLockdown() then return refuse("not in combat") end

    local nameBox = _G.SendMailNameEditBox
    if not nameBox then return refuse("open a mailbox first") end

    local tab = _G.MailFrameTab2
    if tab then
        if type(_G.MailFrameTab_OnClick) == "function" then
            ns.Call(_G.MailFrameTab_OnClick, tab, 2)
        elseif tab.Click then
            ns.Call(tab.Click, tab)
        end
    end

    ns.Call(nameBox.SetText, nameBox, to)
    local subject = _G.SendMailSubjectEditBox
    if subject then
        ns.Call(subject.SetText, subject, ("Bank float from %s"):format(me or "Facteur"))
    end

    ns.Call("GetSendMailPrice")   -- let the client price the mail before we write it

    local ok, why = self:MoneyOnMail(copper, rec)
    if not ok then return false, why end

    ns.Print(("%s ready for %s - check it and press Send."):format(ns.Prices.Money(copper), to))
    return true
end

--- How many stacks one mail can take from a delivery list.
function Mail:Fit(items, maxSlots)
    local limit = tonumber(maxSlots) or Mail.ATTACHMENTS
    if limit < 0 then limit = 0 end
    local out, n = {}, 0
    for _, it in ipairs(type(items) == "table" and items or {}) do
        if n >= limit then break end
        out[#out + 1] = it
        n = n + 1
    end
    return out
end

--------------------------------------------------------------------------------
-- QM-100: "never send back" -- the sent-item ledger.
--
-- The player: "If the bank alt has set 'send to Y' on item I, Y should not have I
-- as 'send to $bank_alt'." The menu path (right-click -> Mail to Y) writes an
-- account-wide override that already keeps the item on Y. The Fill path wrote
-- NOTHING, so an item the bank alt mailed to Y fell into the bank-alt catch-all on
-- Y and bounced straight back. This ledger is what Fill leaves behind:
--
--   ns.db.sent[itemID] = { to = "Brinwen", from = "Amelia", at = <epoch>, count = 7 }
--
-- WHEN it is written: on MAIL_SEND_SUCCESS (Credits.Capture, the addon's one
-- witness -- UI/GoldGraph.lua registers the event, this file registers nothing),
-- never on Fill and never on Send-click: a refused send must leave no record.
--
-- WHAT it can read: nothing, by then. Blizzard's own MailFrame listens first (it
-- registered at load) and runs SendMailFrame_Reset() on that event
-- (Blizzard_MailFrame/MailFrame.lua:144-151): the name box, the subject, the body
-- AND the attachment slots are already empty when our handler runs. So the letter
-- is STASHED before the event (Mail:StashSent, called from Credits.Stash on
-- MAIL_SEND_INFO_UPDATE / MAIL_CLOSED / MAIL_SHOW and the Send button's own click)
-- exactly like the money is, and Mail:RecordSent spends the stash.
--
-- KNOWN LIMITATION, by design: the ledger is per ITEM ID, not per stack. A second
-- stack of the same id that the player farms himself on Y is indistinguishable
-- from the stack that was sent, so it is kept on Y too. Tracking one stack would
-- mean following a bag slot, and a slot's identity dies the moment the bags are
-- sorted (or a stack is split or merged); an id is the only key that survives.
-- The record expires after SENT_MAX_AGE, the player's own override clears it
-- (Judge:SetOverride), and the book is capped at SENT_CAP ids (oldest out).
--------------------------------------------------------------------------------

--- A record is forgotten after this long (seconds of wall clock).
Mail.SENT_MAX_AGE = 30 * 86400
--- At most this many item ids are remembered; the oldest go first.
Mail.SENT_CAP = 500
--- How long a stashed letter is trusted. It is spent by the send that uses it, so
--- this only bounds a mailbox left open with a letter on the page.
Mail.SENT_STASH_TTL = 600

--- Wall clock, NOT ns.Now(): the ledger is saved, and GetTime() restarts with
--- the machine, so a 30-day expiry measured on it would be meaningless.
local function Epoch()
    local fn = rawget(_G, "time")
    if type(fn) ~= "function" then return 0 end
    local ok, t = pcall(fn)
    return (ok and tonumber(t)) or 0
end

--- ns.db.sent, created on the first write. nil without a db (never in game).
local function SentBook(create)
    local db = type(ns.db) == "table" and ns.db or nil
    if not db then return nil end
    local book = db.sent
    if type(book) ~= "table" then
        if not create then return nil end
        book = {}
        db.sent = book
    end
    return book
end

--- A row this file can use that is still inside SENT_MAX_AGE. Pure.
local function SentFresh(rec, now)
    if type(rec) ~= "table" then return false end
    if type(rec.to) ~= "string" or rec.to == "" then return false end
    local at = tonumber(rec.at)
    if not at then return false end
    return (now - at) <= Mail.SENT_MAX_AGE
end

--- "34s" / "5m" / "3h" / "2d": the age style Credits.Age uses, whole units.
local function SentAge(seconds)
    seconds = math.max(0, tonumber(seconds) or 0)
    if seconds < 90 then return ("%ds"):format(math.floor(seconds)) end
    if seconds < 5400 then return ("%dm"):format(math.floor(seconds / 60)) end
    if seconds < 172800 then return ("%dh"):format(math.floor(seconds / 3600)) end
    return ("%dd"):format(math.floor(seconds / 86400))
end

--- Read the letter on the Send Mail page into Mail.sentStash. An EMPTY letter
--- (money only, or nothing) clears the stash: it must never inherit the previous
--- letter's items. Called from Credits.Stash, never from a Fill.
function Mail:StashSent()
    local has, get = rawget(_G, "HasSendMailItem"), rawget(_G, "GetSendMailItem")
    local items = {}
    if type(has) == "function" and type(get) == "function" then
        for i = 1, Mail.ATTACHMENTS do
            local okHas, held = pcall(has, i)
            if okHas and held then
                -- GetSendMailItem(i) returns itemName, itemID, itemTexture,
                -- stackCount, quality, in that order (Blizzard_MailFrame/
                -- MailFrame.lua:1300). ns.PCall puts its own `ok` in front, so the
                -- id is the 3rd value here and the stack size the 5th.
                local ok, _, itemID, _, stackCount = ns.PCall(get, i)
                itemID = ok and tonumber(itemID) or nil
                if itemID then
                    items[#items + 1] = { itemID = itemID,
                        count = math.max(1, math.floor(tonumber(stackCount) or 1)) }
                end
            end
        end
    end
    if #items == 0 then
        Mail.sentStash = nil
        return nil
    end
    Mail.sentStash = { at = Epoch(), items = items }
    return #items
end

--- Drop every expired (or unreadable) entry; returns how many went. Never
--- creates the book.
function Mail:PruneSent(now)
    local book = SentBook(false)
    if not book then return 0 end
    now = tonumber(now) or Epoch()
    local gone = 0
    for id, rec in pairs(book) do
        if not SentFresh(rec, now) then
            book[id] = nil
            gone = gone + 1
        end
    end
    return gone
end

--- MAIL_SEND_SUCCESS: the stashed letter really left, so remember each item id as
--- "sent to `to` by `from`". Returns how many ids it wrote, or nil when there was
--- nothing to write: no recipient, no sender, a send to yourself, no stash, or a
--- stash older than SENT_STASH_TTL. The stash is spent whatever happens.
function Mail:RecordSent(to, from, now)
    local stash = Mail.sentStash
    Mail.sentStash = nil
    if type(to) ~= "string" or to == "" then return nil end
    if type(from) ~= "string" or from == "" then return nil end
    if ns.SameToon(to, from) then return nil end
    if type(stash) ~= "table" or type(stash.items) ~= "table" then return nil end
    now = tonumber(now) or Epoch()
    if (now - (tonumber(stash.at) or 0)) > Mail.SENT_STASH_TTL then return nil end

    -- one id on two stacks of the same letter is one record with the total
    local total, order = {}, {}
    for _, it in ipairs(stash.items) do
        local id = tonumber(it.itemID)
        if id then
            id = math.floor(id)
            if total[id] == nil then
                total[id] = 0
                order[#order + 1] = id
            end
            total[id] = total[id] + math.max(1, math.floor(tonumber(it.count) or 1))
        end
    end
    if #order == 0 then return nil end
    local book = SentBook(true)
    if not book then return nil end
    for _, id in ipairs(order) do
        book[id] = { to = to, from = from, at = now, count = total[id] }
    end
    Mail:PruneSent(now)
    -- the cap: the oldest ids go first (an id breaks a tie, so the pass is stable)
    local ids = {}
    for id in pairs(book) do ids[#ids + 1] = id end
    if #ids > Mail.SENT_CAP then
        table.sort(ids, function(a, b)
            local ra, rb = tonumber(book[a].at) or 0, tonumber(book[b].at) or 0
            if ra ~= rb then return ra < rb end
            return a < b
        end)
        for i = 1, #ids - Mail.SENT_CAP do book[ids[i]] = nil end
    end
    return #order
end

--- The record that says `id` was mailed to the toon playing, or nil. An expired
--- entry it meets is pruned right here (a verdict pass is the read path, so a
--- stale row goes without a login hook). A record for another toon is never
--- returned and never touched.
function Mail:Sent(id, now)
    id = tonumber(id)
    if not id then return nil end
    local book = SentBook(false)
    if not book then return nil end
    local rec = book[id]
    if rec == nil then return nil end
    now = tonumber(now) or Epoch()
    if not SentFresh(rec, now) then
        book[id] = nil
        return nil
    end
    if not ns.SameToon(rec.to, ns.PlayerName()) then return nil end
    return rec
end

--- How many item ids the book holds (fresh or not: it is a count of rows).
function Mail:SentCount()
    local book = SentBook(false)
    if not book then return 0 end
    local n = 0
    for _ in pairs(book) do n = n + 1 end
    return n
end

--- How many fresh ids were mailed to the toon playing. Read-only.
function Mail:SentHere(now)
    local book = SentBook(false)
    if not book then return 0 end
    now = tonumber(now) or Epoch()
    local me, n = ns.PlayerName(), 0
    for _, rec in pairs(book) do
        if SentFresh(rec, now) and ns.SameToon(rec.to, me) then n = n + 1 end
    end
    return n
end

--- /fac debug's one line: "sent: 3 recorded, 2 here (51001 from Amelia 2d)", the
--- parenthesis naming the NEWEST record mailed to the toon playing; "sent: none"
--- for an empty book. Read-only and idempotent: it creates nothing, prunes
--- nothing, and two calls in a row answer the same string.
function Mail:SentLine(now)
    local total = Mail:SentCount()
    if total == 0 then return "sent: none" end
    local book = SentBook(false)
    now = tonumber(now) or Epoch()
    local me = ns.PlayerName()
    local here, newestID, newest = 0, nil, nil
    for id, rec in pairs(book) do
        if SentFresh(rec, now) and ns.SameToon(rec.to, me) then
            here = here + 1
            local at = tonumber(rec.at) or 0
            if newest == nil or at > newest.at or (at == newest.at and id < newestID) then
                newestID, newest = id, { at = at, from = rec.from }
            end
        end
    end
    local line = ("sent: %d recorded, %d here"):format(total, here)
    if newest then
        line = line .. (" (%s from %s %s)"):format(tostring(newestID),
            tostring(newest.from):match("^%s*(%S+)") or tostring(newest.from),
            SentAge(now - newest.at))
    end
    return line
end

ns.Mail = Mail
