-- Logic/Mail.lua
-- Fills the game's Send Mail page with one item per toon, faithfully to how
-- Blackthornes Butler's QueueMail fills it: name and subject go in at once,
-- the items one at a time after, as many stacks as one mail holds; the
-- player reads it and presses Send. Nothing is mailed without that press.

local _, ns = ...

local Mail = {}

-- Items per mail (modern client global).
Mail.ATTACHMENTS = tonumber(rawget(_G, "ATTACHMENTS_MAX_SEND")) or 12
-- Seconds between picking up and checking one attachment.
local ATTACH_STEP = 0.35

local function CursorHas()
    local fn = rawget(_G, "CursorHasItem")
    if type(fn) ~= "function" then return false end
    local ok, has = pcall(fn)
    return ok and has and true or false
end

local function ClearCursor()
    if CursorHas() then ns.Call("ClearCursor") end
end

--- Click the mail's attachment slot `i` with whatever is on the cursor.
--- ClickSendMailItemButton is the intended entry point; the numbered button
--- frames are the fallback when the global is absent on this client.
local function AttachInto(i)
    local fn = rawget(_G, "ClickSendMailItemButton")
    if type(fn) == "function" then
        ns.Call(fn, i)
        return true
    end
    local btn = _G["SendMailAttachment" .. i]
    if btn and btn.Click then
        ns.Call(btn.Click, btn)
        return true
    end
    return false
end

--- Find one unlocked carried stack of `link`'s item. Returns bag, slot.
local function FindStack(link)
    for b = 0, 4 do
        local num = ns.Call({ "C_Container.GetContainerNumSlots" }, b) or 0
        for s = 1, num do
            local slotLink = ns.Call({ "C_Container.GetContainerItemLink" }, b, s)
            if type(slotLink) == "string" and link
                and slotLink:find(link, 1, true) then
                local data = ns.Call({ "C_Container.GetContainerItemInfo" }, b, s)
                local locked = data and (data.isLocked == true or data.locked == true)
                if data and not locked then return b, s end
            end
        end
    end
    return nil
end

--- Fill the Send Mail page for one delivery: { to, items = { {link,...} } }.
function Mail:Fill(delivery)
    if self.filling then return false, "already filling a mail" end
    local name = delivery.to or delivery.name
    if not (type(name) == "string" and name ~= "") then
        return false, "nobody to mail"
    end
    -- Never address a mail to the character holding it.
    local me = ns.Call({ "UnitName" }, "player")
    if ns.SameToon(name, me) then
        return false, "that is you - refusing to mail to yourself"
    end
    local nameBox = _G.SendMailNameEditBox
    if not nameBox then return false, "open a mailbox first" end
    -- SendMailNameEditBox survives the mailbox closing, so test the frame
    -- itself; otherwise a fill started at the box keeps picking items up.
    local mailFrame = _G.MailFrame or _G.SendMailFrame
    if mailFrame and mailFrame.IsShown and not mailFrame:IsShown() then
        return false, "open a mailbox first"
    end
    if InCombatLockdown and InCombatLockdown() then return false, "not in combat" end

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
        ns.Call(subject.SetText, subject, delivery.subject or "From Quartermaster")
    end

    local items = type(delivery.items) == "table" and delivery.items or {}
    if #items == 0 then
        ns.Print("Nothing to mail.")
        return true
    end
    -- One mail holds ATTACHMENTS_MAX_SEND stacks; the rest wait for the next
    -- /qm mail. (attached % 12) used to wrap back onto slot 1 and collide
    -- with a filled slot.
    local wanted = #items
    items = Mail:Fit(items)

    self.filling = true
    local attached, index = 0, 0

    local function Done()
        Mail.filling = false
        ClearCursor()
        ns.Print(("%d attached for %s. Check it and press Send."):format(attached, name))
        if wanted > #items then
            ns.Print(("%d more stack(s) did not fit one mail - press Send, then /qm mail again.")
                :format(wanted - #items))
        end
    end

    -- What runs each tick, and a wrapper that guarantees the driver unlocks
    -- even if one API call throws mid-sequence.
    local Step

    local function Tick()
        local ok, err = pcall(Step)
        if not ok then
            Mail.filling = false
            ClearCursor()
            ns.Print("mail fill stopped: " .. tostring(err))
        end
    end

    Step = function()
        -- The player can close the mailbox or pull aggro mid-fill: stop
        -- picking items up rather than dragging them out of the bags.
        if InCombatLockdown and InCombatLockdown() then
            Mail.filling = false
            ClearCursor()
            ns.Print("stopped: in combat")
            return
        end
        if mailFrame and mailFrame.IsShown and not mailFrame:IsShown() then
            Mail.filling = false
            ClearCursor()
            ns.Print("stopped: the mailbox closed")
            return
        end
        index = index + 1
        if index > #items then return Done() end
        local item = items[index]
        local bag, slot = FindStack(item.link)
        if not (bag and slot) then
            C_Timer.After(ATTACH_STEP, Tick)
            return
        end

        -- PickupContainerItem returns nothing; the cursor is the only proof.
        ClearCursor()
        ns.Call({ "C_Container.PickupContainerItem" }, bag, slot)
        if CursorHas() then
            local attachSlot = (attached % Mail.ATTACHMENTS) + 1
            if not AttachInto(attachSlot) then
                ClearCursor()
                Mail.filling = false
                ns.Print("no attachment slot to click - mail it by hand")
                return
            end
            if CursorHas() then
                -- The click did not take the stack: put it back and stop.
                ClearCursor()
                Mail.filling = false
                ns.Print("couldn't attach " .. tostring(item.link) .. " - do it by hand")
                return
            end
            attached = attached + 1
        end
        C_Timer.After(ATTACH_STEP, Tick)
    end

    C_Timer.After(0.1, Tick)
    return true
end

--- Fill the Send Mail page with money only: recipient set, amount in the money
--- fields, nothing sent. The player presses Send.
function Mail:FillMoney(to, copper)
    if not (type(to) == "string" and to ~= "") then return false, "nobody to mail" end
    copper = math.floor(tonumber(copper) or 0)
    if copper <= 0 then return false, "nothing to send" end
    local me = ns.Call({ "UnitName" }, "player")
    if ns.SameToon(to, me) then return false, "that is you - refusing to mail to yourself" end

    local mailFrame = _G.MailFrame or _G.SendMailFrame
    if mailFrame and mailFrame.IsShown and not mailFrame:IsShown() then
        return false, "open a mailbox first"
    end
    if _G.InCombatLockdown and InCombatLockdown() then return false, "not in combat" end

    local nameBox = _G.SendMailNameEditBox
    if not nameBox then return false, "open a mailbox first" end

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
        ns.Call(subject.SetText, subject, ("Bank float from %s"):format(me or "Quartermaster"))
    end

    -- Preferred: the client's own setter. Fallback: the three money boxes.
    local priced = tonumber(ns.Call("GetSendMailPrice"))
    local setter = rawget(_G, "SetSendMailMoney")
    local done = false
    if type(setter) == "function" then
        pcall(setter, copper)
        done = true
    else
        local goldBox, silverBox, copperBox = _G.SendMailMoneyGold, _G.SendMailMoneySilver, _G.SendMailMoneyCopper
        if goldBox and silverBox and copperBox then
            ns.Call(goldBox.SetText, goldBox, tostring(math.floor(copper / 10000)))
            ns.Call(silverBox.SetText, silverBox, tostring(math.floor(copper / 100) % 100))
            ns.Call(copperBox.SetText, copperBox, tostring(copper % 100))
            done = true
        end
    end
    if not done then return false, "this client has no money field on the mail" end

    ns.Print(("%s ready for %s - check it and press Send."):format(ns.Prices.Money(copper), to))
    return true
end

--- How many stacks one mail can take from a delivery list.
function Mail:Fit(items)
    local out, n = {}, 0
    for _, it in ipairs(type(items) == "table" and items or {}) do
        if n >= Mail.ATTACHMENTS then break end
        out[#out + 1] = it
        n = n + 1
    end
    return out
end

ns.Mail = Mail
