-- Core/Core.lua
-- A shared namespace and small helpers. Everything game-facing is wrapped
-- so one bad call never stops the addon.

local _, ns = ...

ns.version = "0.29.51"

--- QM-049: what the addon calls itself where the toc ## Title is not read --
--- the item tooltip's block header. ONE constant: the rename card changes this
--- line and no other file has to know the name.
ns.DisplayName = "Facteur"

-- The account-wide save. TOC declares FacteurDB.
ns.db = _G.FacteurDB or {}
if not _G.FacteurDB then _G.FacteurDB = ns.db end

-- If the client restores saved variables AFTER this file runs (it does on some
-- builds), the table above is an orphan: writes land in it, the real database
-- replaces the global later, and nothing is ever loaded from disk or saved.
-- That silently empties roles/known/overrides every session. ADDON_LOADED is
-- the guaranteed point, so re-point ns.db there and migrate what we wrote.
function ns.BindDB()
    local saved = _G.FacteurDB
    if type(saved) ~= "table" then return false end
    if saved == ns.db then return true end
    local orphan = ns.db
    ns.db = saved
    if type(orphan) == "table" then
        for k, v in pairs(orphan) do
            if saved[k] == nil then saved[k] = v end
        end
    end
    return true
end

local binder = CreateFrame("Frame")
binder:RegisterEvent("ADDON_LOADED")
binder:SetScript("OnEvent", function(_, _, addon)
    if addon == "Facteur" then ns.BindDB() end
end)

_G.Facteur = ns

-- Call a (possibly guarded) WoW global. Accepts a function, a global name as
-- a string (dotted paths like "C_Container.GetContainerItemInfo" resolve
-- through tables), or a list of such names to fall back across (modern then
-- legacy). Returns nil on any error so a missing API quietly gives nil
-- instead of an error frame. Carries enough returns for GetItemInfo (15).
local function Resolve(name)
    if type(rawget(_G, name)) == "function" then return rawget(_G, name) end
    local obj = _G
    for part in (name .. ""):gmatch("[^.]+") do
        obj = obj and obj[part]
    end
    return type(obj) == "function" and obj or nil
end

-- What ns.Call swallowed, so a silent nil can be found afterwards (/fac debug).
-- `errors` counts calls that threw, `missing` counts calls whose API does not
-- exist on this client; `ring` keeps the last CALL_RING distinct failures and
-- `missingNames` how often each absent API was asked for. Bounded on purpose:
-- a call that fails every frame must not grow memory.
local CALL_RING = 10
local MISSING_MAX = 30
local stats = { errors = 0, missing = 0, ring = {}, missingNames = {}, missingCount = 0 }
local muted = 0   -- > 0 while ns.Silent runs: those calls are not counted

-- "C_Foo.Bar" / "A|B" fallback list / "<function>" - what to call the failed
-- thing in a report. (Never "|": it is a chat escape character.)
local function Label(path)
    if type(path) == "string" then return path end
    if type(path) == "table" then
        local parts = {}
        for _, p in ipairs(path) do parts[#parts + 1] = tostring(p) end
        return table.concat(parts, "/")
    end
    return "<function>"
end

-- The first stack line that is not this file, i.e. who called ns.Call.
-- debugstack() exists on Forever (wow_api_diff: callable as a global); its
-- text format is NOT documented, so this only trims and never parses.
local function CallerOf()
    local fn = rawget(_G, "debugstack")
    local text
    if type(fn) == "function" then
        local ok, s = pcall(fn, 1)
        if ok then text = s end
    end
    if type(text) ~= "string" then return nil end
    for line in text:gmatch("[^\r\n]+") do
        if not line:find("Core[\\/]Core%.lua") and not line:find("^%[C%]") then
            line = line:gsub("Interface[\\/]AddOns[\\/]Facteur[\\/]", "")
            return line:sub(1, 120)
        end
    end
    return nil
end

local function NoteFailure(path, msg)
    if muted > 0 then return end
    stats.errors = stats.errors + 1
    local label = Label(path)
    local text = tostring(msg):gsub("[\r\n]+", " "):sub(1, 200)
    local last = stats.ring[#stats.ring]
    if last and last.path == label and last.msg == text then
        last.n = last.n + 1
        return
    end
    local okWhere, where = pcall(CallerOf)
    stats.ring[#stats.ring + 1] = { path = label, msg = text, n = 1,
        where = okWhere and where or nil }
    if #stats.ring > CALL_RING then table.remove(stats.ring, 1) end
end

local function NoteMissing(path)
    if muted > 0 then return end
    stats.missing = stats.missing + 1
    local label = Label(path)
    local seen = stats.missingNames[label]
    if seen then
        stats.missingNames[label] = seen + 1
    elseif stats.missingCount < MISSING_MAX then
        stats.missingNames[label] = 1
        stats.missingCount = stats.missingCount + 1
    end
end

--- { errors, missing, ring = {{path,msg,n,where}...oldest first}, missingNames }
function ns.CallStats() return stats end

-- Run fn(...) in a pcall without counting its ns.Call failures. /fac debug
-- reads the addon's own state through this so that looking at the counters
-- never moves them. Returns pcall's results.
local function Unmute(ok, ...)
    muted = muted - 1
    return ok, ...
end
function ns.Silent(fn, ...)
    muted = muted + 1
    return Unmute(pcall(fn, ...))
end

-- The function a path names, or nil. A list is tried in order (modern, then
-- legacy); a function is used as is.
local function Lookup(path)
    local fn = path
    if type(path) == "table" then
        for _, name in ipairs(path) do
            fn = Resolve(name)
            if fn then break end
        end
    elseif type(path) == "string" then
        fn = Resolve(path)
    end
    if type(fn) ~= "function" then return nil end
    return fn
end

-- pcall's results come straight through as varargs, so a nil in the middle of
-- GetItemInfo's returns keeps its position (a packed table would lose it).
local function Done(path, ok, ...)
    if not ok then
        NoteFailure(path, (...))
        return nil
    end
    return ...
end

local function Call(path, ...)
    local fn = Lookup(path)
    if not fn then
        NoteMissing(path)
        return nil
    end
    return Done(path, pcall(fn, ...))
end
ns.Call = Call

-- Same guard, but the caller learns whether it threw: ok, results... (ok is
-- false with the message when the call threw or the API is absent).
local function DonePC(path, ok, ...)
    if not ok then
        NoteFailure(path, (...))
        return false, (...)
    end
    return true, ...
end

function ns.PCall(path, ...)
    local fn = Lookup(path)
    if not fn then
        NoteMissing(path)
        return false, "missing"
    end
    return DonePC(path, pcall(fn, ...))
end

-- Seconds on the client's clock (GetTime), 0 when it is not there. Used to
-- stamp scans and mail attempts so /fac debug can say how old they are.
function ns.Now()
    local fn = rawget(_G, "GetTime")
    if type(fn) ~= "function" then return 0 end
    local ok, t = pcall(fn)
    return (ok and tonumber(t)) or 0
end

-- Chat line with the QM: prefix so the message throttle never collides.
function ns.Print(text)
    Call({ "C_ChatInfo.Print", "print" },
        ("|cff4f8bbdFacteur|r %s"):format(type(text) == "string" and text or tostring(text)))
end

-- Plain color helper: "color" is "rrggbbaa".
function ns.Color(color)
    return "|cff" .. color
end

-- Two toon names can be written "First" or "First Last": Forever characters
-- carry a surname and mail targets are addressed with it, but UnitName's
-- first return is only the given name. Butler's MailFill hunts the surname
-- across these same calls, so do the same, cheapest first.
function ns.PlayerName()
    local first = ns.Call({ "UnitName" }, "player") or ""
    if first == "" then return "" end
    for _, path in ipairs({ "UnitName", "UnitFullName" }) do
        local a, b = ns.Call(path, "player")
        if type(a) == "string" and a ~= "" and a:lower() == first:lower()
            and type(b) == "string" and b ~= "" and b ~= a and not b:find("[%-]") then
            return first .. " " .. b
        end
    end
    local full = ns.Call({ "GetUnitName" }, "player", true)
    if type(full) == "string" and full ~= "" then
        local noRealm = full:match("^(.-)%-") or full
        if noRealm:lower():sub(1, #first) == first:lower() and noRealm:find(" ", 1, true) then
            return noRealm
        end
    end
    return first
end

--- Register a named frame in the client's own UISpecialFrames list so ESC
--- closes it. Entries are global frame names; later entries win, so a popup
--- registered after its window closes first.
function ns.EscClose(name)
    if type(UISpecialFrames) ~= "table" or type(name) ~= "string" then return end
    for _, existing in ipairs(UISpecialFrames) do
        if existing == name then return end
    end
    UISpecialFrames[#UISpecialFrames + 1] = name
end

-- QM-031: the "fill the roles from this character's professions" machinery
-- (SKILLLINE_ROLE, MyProfessions, FillRolesFromProfessions and the PLAYER_LOGIN
-- frame that called it) is DELETED. QM-023 removed the material->profession
-- route and QM-031 removed the profession roles themselves, so there is nothing
-- for it to fill: the who-is-who is the bank alt, which is not something the
-- client can tell us. ns.db.roles keeps the bank key and any older profession
-- entries are left in place (nothing reads them).

--- QM-033: the one way Facteur creates a fontstring. Live string font
--- handling is UI/Skin.lua's (Skin.Font / Skin.RefreshFonts): the face comes
--- from EllesmereUI when it is installed and nothing is touched when it is
--- not. The factory lives HERE, next to ns.CloseButton and for the same
--- reason: a window still has to build with UI/Skin.lua out of the picture
--- (tabs [10] pins it), so the creation call cannot hang off the skin. It
--- degrades to a plain template fontstring -- exactly today's look -- and the
--- skin re-fonts it whenever the skin is there.
function ns.FontString(parent, name, layer, template, size, flags)
    if not parent then return nil end
    local fs = parent:CreateFontString(name, layer, template)
    local skin = ns.Skin
    if type(skin) == "table" and type(skin.Font) == "function" then
        return skin.Font(fs, size, flags)
    end
    return fs
end

--- QM-035: paint a fontstring / texture from a Skin token table (Skin.T.text,
--- C.textDim, ...) and have the skin remember it, so a theme change repaints it
--- without a rebuild. Without UI/Skin.lua they paint once, exactly as a plain
--- SetTextColor / SetVertexColor would. Live here (not in the UI files) so a
--- call site costs no new local -- `ns` is already an upvalue everywhere.
function ns.PaintText(fs, col, alpha)
    local skin = ns.Skin
    if type(skin) == "table" and type(skin.Text) == "function" then
        return skin.Text(fs, col, alpha)
    end
    fs:SetTextColor(col[1], col[2], col[3], alpha or col[4] or 1)
    return fs
end

-- The plain greys the text-only pages (settings, debug menu, debug dump) wore
-- before the skin owned them. Only read when UI/Skin.lua is not loaded.
local PLAIN_INK = {
    text      = { 0.95, 0.95, 0.97, 1 },
    textDim   = { 0.70, 0.70, 0.70, 1 },
    textMuted = { 0.55, 0.55, 0.55, 1 },
    -- QM-098: the amber of "LOW STOCK" and the settings shortfall column. NOT a
    -- Skin token (Skin.NAMES is pinned); a theme that publishes Skin.T.warn wins.
    warn      = { 0.94, 0.72, 0.25, 1 },
}

--- A text token table by name ("text", "textDim", "textMuted"): the live skin
--- token when the skin is there, else the plain grey it replaced.
function ns.Ink(name)
    local skin = ns.Skin
    local T = type(skin) == "table" and skin.T or nil
    return (type(T) == "table" and T[name]) or PLAIN_INK[name] or PLAIN_INK.text
end

--- r, g, b of a token as a tooltip line wants it (AddLine takes no alpha): the
--- token's white-plus-alpha flattened onto the tooltip's dark ground, so a dim
--- line stays dimmer than a primary one.
function ns.Shade(col)
    local a = col[4] or 1
    return col[1] * a, col[2] * a, col[3] * a
end

function ns.PaintTex(tex, col, alpha)
    local skin = ns.Skin
    if type(skin) == "table" and type(skin.Tint) == "function" then
        return skin.Tint(tex, col, alpha)
    end
    tex:SetVertexColor(col[1], col[2], col[3], alpha or col[4] or 1)
    return tex
end

--- QM-030: the one close-button factory -- a plain Button (no template) with a
--- single centred "X" fontstring. `UIMenuButtonStretchTemplate` already draws a
--- glyph texture of its own, so a `SetText("X")` on top of it gave every close
--- button TWO X's (and EllesmereUI's house close skin draws a third art glyph
--- over both). UI/Skin.lua restyles this button and hands it to that skin,
--- which hides this fontstring instead of stacking: one glyph, always.
--- Lives in Core so a page still gets a working close button when UI/Skin.lua
--- is not loaded.
function ns.CloseButton(parent, size, x, y)
    if not parent then return end
    local btn = CreateFrame("Button", nil, parent)
    btn:SetSize(size or 20, size or 20)
    btn:SetPoint("TOPRIGHT", parent, "TOPRIGHT", x or -4, y or -4)
    local glyph = ns.FontString(btn, nil, "OVERLAY", "GameFontHighlight")
    glyph:SetPoint("CENTER", btn, "CENTER", 0, 0)
    glyph:SetText("X")
    btn.__qmClose = true
    btn.__qmGlyph = glyph
    return btn
end

-- Two toon names can be written "First" or "First Last"; compare the first
-- word as well as the whole string. Without this, "never mail to yourself"
-- fails the moment a full name is configured.
function ns.SameToon(a, b)
    if type(a) ~= "string" or type(b) ~= "string" then return false end
    a = a:lower():match("^%s*(.-)%s*$")
    b = b:lower():match("^%s*(.-)%s*$")
    if a == "" or b == "" then return false end
    if a == b then return true end
    local af, bf = a:match("^(%S+)"), b:match("^(%S+)")
    return af ~= nil and bf ~= nil and af == bf
end

-- ------------------------------------------------------------- panel positions
--- QM-198: where the player parked a SIDE panel, remembered across /reload.
--- ONE account-wide table, `ns.db.panelPos`, keyed by the panel's own id
--- ("ah", "vendor", "bank" -- the bank panel wires the same two calls). An entry
--- is exactly the ONE anchor the drag writes -- QM-139's nearest-corner rule,
--- shared here so the side panels cannot drift apart:
---
---     panelPos = { ah = { point = "TOPRIGHT", x = -4, y = -140 } }
---
--- A panel anchored on a screen corner grows INWARD when a wider draw arrives
--- and keeps its spot at any resolution; `SetClampedToScreen` pulls a spot saved
--- on an old screen size back on screen. Nothing here touches the client beyond
--- the frame it is handed: it reads the frame's own rectangle and the saved
--- table, and never opens, builds or draws a panel.
---
--- Bound like every other key: `ns.db` is the client's restored table after
--- `ns.BindDB()` (ADDON_LOADED), so a read at OPEN time -- long after that
--- event -- sees what the client loaded from disk. A value that is not the
--- shape below is a NO-OP with a named reason, never a Lua error and never an
--- off-screen panel.
local PanelPos = {}
ns.PanelPos = PanelPos

-- Every corner a saved entry may name. The park rule writes the four corners;
-- the four edges and the centre are accepted so a hand-edited table still
-- resolves to an anchor the client's SetPoint understands.
local CORNERS = {
    TOPLEFT = true, TOP = true, TOPRIGHT = true,
    LEFT = true, CENTER = true, RIGHT = true,
    BOTTOMLEFT = true, BOTTOM = true, BOTTOMRIGHT = true,
}
-- Past this an offset is a corrupt number (or inf), not a layout.
local MAX_OFFSET = 20000
-- id -> the panel's own "forget the session flags" function (Clear calls them).
local forgetful = {}

--- The bound save, or nil + why. `ns.db` is the table BindDB pointed at; when
--- the client replaced the global with something that is not a table, the read
--- fails closed instead of writing into an orphan.
local function Saved()
    local db = ns.db
    if type(db) ~= "table" then return nil, "no saved database" end
    local live = _G.FacteurDB
    if live ~= db then
        if type(live) ~= "table" then return nil, "FacteurDB is not a table" end
        db = live          -- the client swapped the save: its table is the one saved
    end
    return db, nil
end

--- A frame's rectangle, or nil when it has not been laid out (0x0 is "no
--- geometry yet", the same answer as nil).
local function RectOf(f)
    if type(f) ~= "table" then return nil end
    local l = type(f.GetLeft) == "function" and f:GetLeft() or nil
    local b = type(f.GetBottom) == "function" and f:GetBottom() or nil
    local w = type(f.GetWidth) == "function" and f:GetWidth() or nil
    local h = type(f.GetHeight) == "function" and f:GetHeight() or nil
    if type(l) ~= "number" or type(b) ~= "number"
        or type(w) ~= "number" or type(h) ~= "number" then return nil end
    if w <= 0 or h <= 0 then return nil end
    return { left = l, bottom = b, width = w, height = h, right = l + w, top = b + h }
end

--- A finite offset? NaN fails its own identity, inf fails the range.
local function Offset(v)
    v = tonumber(v)
    if not v or v ~= v then return nil end
    if v > MAX_OFFSET or v < -MAX_OFFSET then return nil end
    return v
end

--- Read one panel's saved spot. Returns (record, nil) when it is usable or
--- (nil, why) otherwise; `why` is the reason /fac debug prints. The record is a
--- COPY, so a caller can never mutate the save through it.
function PanelPos.Read(id)
    if type(id) ~= "string" or id == "" then return nil, "no panel id" end
    local db, why = Saved()
    if not db then return nil, why end
    local book = db.panelPos
    if book == nil then return nil, "no saved key" end
    if type(book) ~= "table" then return nil, "saved table is not a table" end
    local rec = book[id]
    if rec == nil then return nil, "no saved key" end
    if type(rec) ~= "table" then return nil, "saved entry is not a table" end
    local point = rec.point
    if type(point) ~= "string" or not CORNERS[point] then
        return nil, "saved entry has no usable corner"
    end
    local x, y = Offset(rec.x), Offset(rec.y)
    if not x or not y then return nil, "saved entry has no usable offsets" end
    return { point = point, x = x, y = y }, nil
end

--- Remember ONE panel's anchor. A save replaces only its own key, so two panels
--- can never overwrite each other. Returns the record written, or nil + why.
function PanelPos.Write(id, point, x, y)
    if type(id) ~= "string" or id == "" then return nil, "no panel id" end
    if type(point) ~= "string" or not CORNERS[point] then return nil, "not a corner" end
    x, y = Offset(x), Offset(y)
    if not x or not y then return nil, "offsets out of range" end
    local db, why = Saved()
    if not db then return nil, why end
    local book = db.panelPos
    if type(book) ~= "table" then
        book = {}
        db.panelPos = book
    end
    local rec = { point = point, x = x, y = y }
    book[id] = rec
    return rec, nil
end

--- QM-226: a BARE record -- one { point, x, y } sitting directly at ns.db[key],
--- with no panel id in between (the floating collapse mark's parked spot). Same
--- corner list, same offset range, same db binding as a panel's entry, so two
--- readers of "where the player put it" can never drift apart. nil + why when
--- the key is missing, another shape, or a hand-edited table that will not
--- anchor -- a no-op with a named reason, never an error and never off screen.
function PanelPos.ReadAt(key)
    if type(key) ~= "string" or key == "" then return nil, "no key" end
    local db, why = Saved()
    if not db then return nil, why end
    local rec = db[key]
    if rec == nil then return nil, "no saved key" end
    if type(rec) ~= "table" then return nil, "saved entry is not a table" end
    local point = rec.point
    if type(point) ~= "string" or not CORNERS[point] then
        return nil, "saved entry has no usable corner"
    end
    local x, y = Offset(rec.x), Offset(rec.y)
    if not x or not y then return nil, "saved entry has no usable offsets" end
    return { point = point, x = x, y = y }, nil
end

--- Remember a bare spot. Replaces only its own key, so nothing else in the save
--- is touched; a bad shape is refused with a reason instead of being written.
function PanelPos.WriteAt(key, point, x, y)
    if type(key) ~= "string" or key == "" then return nil, "no key" end
    if type(point) ~= "string" or not CORNERS[point] then return nil, "not a corner" end
    x, y = Offset(x), Offset(y)
    if not x or not y then return nil, "offsets out of range" end
    local db, why = Saved()
    if not db then return nil, why end
    local rec = { point = point, x = x, y = y }
    db[key] = rec
    return rec, nil
end

--- Put `frame` where the player parked it, if the save says. TRUE plus the
--- record on a restore, FALSE plus the reason otherwise -- a false is a normal
--- answer (nothing was ever parked) and never an error.
function PanelPos.Restore(id, frame)
    local rec, why = PanelPos.Read(id)
    if not rec then return false, why end
    if type(frame) ~= "table" or type(frame.SetPoint) ~= "function" then
        return false, "no frame to place"
    end
    if type(frame.ClearAllPoints) == "function" then frame:ClearAllPoints() end
    frame:SetPoint(rec.point, _G.UIParent, rec.point, rec.x, rec.y)
    if type(frame.SetClampedToScreen) == "function" then frame:SetClampedToScreen(true) end
    return true, rec
end

--- QM-139's parking rule, one place for every side panel: anchor on the corner
--- NEAREST the screen edge the drag ended against, so a wider draw grows INWARD
--- instead of off screen, and remember that anchor. Returns the record written
--- (nil + why when the frame has no rectangle yet).
function PanelPos.Park(id, frame)
    local r, s = RectOf(frame), RectOf(_G.UIParent)
    if not r or not s then return nil, "no rectangle to park" end
    local right = (s.right - r.right) < (r.left - s.left)
    local top = (s.top - r.top) < (r.bottom - s.bottom)
    local hx = right and (r.right - s.right) or (r.left - s.left)
    local vy = top and (r.top - s.top) or (r.bottom - s.bottom)
    local point = (top and "TOP" or "BOTTOM") .. (right and "RIGHT" or "LEFT")
    if type(frame.ClearAllPoints) == "function" then frame:ClearAllPoints() end
    frame:SetPoint(point, _G.UIParent, point, hx, vy)
    if type(frame.SetClampedToScreen) == "function" then frame:SetClampedToScreen(true) end
    return PanelPos.Write(id, point, hx, vy)
end

--- A panel registers how to drop its OWN session flags, so the Diagnostics
--- button clears the save and the live state together (a panel that kept
--- `moved` would ignore the clear until the next /reload).
function PanelPos.Register(id, fn)
    if type(id) == "string" and id ~= "" and type(fn) == "function" then
        forgetful[id] = fn
    end
    return forgetful[id] ~= nil
end

--- Forget every parked spot -- the "Reset panel positions" button. Returns how
--- many panels lost a saved spot and how many live panels were told to forget.
function PanelPos.Clear()
    local db, why = Saved()
    if not db then return 0, 0, why end
    local book = db.panelPos
    local saved = 0
    if type(book) == "table" then
        for _ in pairs(book) do saved = saved + 1 end
    end
    db.panelPos = nil
    local live = 0
    for _, fn in pairs(forgetful) do
        local ok = pcall(fn)
        if ok then live = live + 1 end
    end
    return saved, live, nil
end

--- One line for a click's answer, so the button and /fac debug cannot read
--- differently about what the clear did.
function PanelPos.Summary(saved, live)
    saved, live = tonumber(saved) or 0, tonumber(live) or 0
    if saved == 0 then return "no saved panel positions to clear" end
    return ("forgot %d saved panel position%s; the panels auto-place on their next open")
        :format(saved, saved == 1 and "" or "s")
end

-- ------------------------------------------------------------- the window fade
--- QM-243: how see-through the window is while he is not using it, so the game
--- behind it stays readable. ONE number -- `ns.db.fade` -- ONE reader
--- (`Fade.Value`) and ONE writer (`Fade.Set`): the slider, the draw, /fac debug
--- and the panels all ask this table, so the saved value, the drawn value and
--- the reported value cannot drift apart.
---
--- 1.00 is the ceiling AND the default: an install whose save never wrote
--- `fade` draws exactly what 0.29.45 drew, and at 1.00 every path below is a
--- no-op (nothing is lifted, no presence check runs, no frame is repainted).
--- The floor is 0.40, because a window he cannot read is a bug, not a setting.
---
--- Surfaces: ONE -- the /fac window. QM-250, the player's own call ("the fading
--- of Facteur's UI should not fade side panels"): a side panel (AH, bank,
--- vendor) is a reading surface, not a backdrop, so it stands at full opacity
--- and is simply never registered. That is also why no counter-alpha exists:
--- `Fade.Over` reads the window's own rectangle, so the cursor over a panel
--- leaves the window at its saved value instead of lifting it.
local Fade = {}
ns.Fade = Fade

Fade.FLOOR, Fade.CEIL, Fade.STEP = 0.40, 1.00, 0.05
-- QM-247: the hover lift / leave drop EASES. 0.18 s in 12 steps, each step one
-- C_Timer one-shot that schedules the next -- never an OnUpdate poll -- with ONE
-- step queued at a time, so a second hover cannot stack a curve on this one.
Fade.DURATION, Fade.STEPS = 0.18, 12
-- How often the presence check looks while a surface is up and a fade is set.
-- NOT an OnUpdate: one C_Timer one-shot schedules the next only while there is
-- a fade to honour, it stops on its own when nothing is shown, and the alpha is
-- only written when the answer CHANGED (a still cursor costs nothing).
local PRESENCE = 0.25

--- The saved number, clamped. Anything that is not a number inside
--- 0.40..1.00 is 1.00 -- a string that READS as one is accepted ("0.8" -> 0.8),
--- a hand-edited 0.2 or a word becomes 1.00 -- and nothing is printed: a save
--- is not a chat event. The result is ON the slider's own step and on whole
--- percents, so the thumb, the label and the save are one number.
function Fade.Clamp(value)
    local n = tonumber(value)
    if type(n) ~= "number" or n ~= n then return Fade.CEIL end
    if n == math.huge or n == -math.huge then return Fade.CEIL end
    if n < Fade.FLOOR or n > Fade.CEIL then return Fade.CEIL end
    local steps = math.floor((n - Fade.FLOOR) / Fade.STEP + 0.5)
    n = Fade.FLOOR + steps * Fade.STEP
    return math.floor(n * 100 + 0.5) / 100
end

--- The saved fade, read through the clamp. A missing key (every install that
--- has not touched the slider) answers 1.00 without writing anything.
function Fade.Value()
    local db = type(ns.db) == "table" and ns.db or nil
    return Fade.Clamp(db and db.fade)
end

--- The value as the page prints it: the number, never a word.
function Fade.Percent(value)
    return math.floor(Fade.Clamp(value) * 100 + 0.5)
end

-- frame -> true; weak, so a panel the client let go never stays here alive.
local surfaces = setmetatable({}, { __mode = "k" })
local hovering, token = false, 0
-- QM-247: the running ease's own identity. Bumped by every new curve AND by
-- every instant paint, so a step that is already queued can only return: this
-- client cannot cancel a C_Timer.After, so the token IS the cancel.
local animToken, animating, animStep = 0, false, 0

--- The eased progress for p in 0..1: smoothstep, so the lift starts and lands
--- softly instead of starting and stopping at full speed. It passes through the
--- midpoint exactly (0.5 -> 0.5), which is why a curve is told apart from a
--- straight line at p = 0.25 / 0.75, never in the middle.
function Fade.Ease(p)
    local n = tonumber(p) or 0
    if n <= 0 then return 0 end
    if n >= 1 then return 1 end
    return n * n * (3 - 2 * n)
end

--- The timer API, or nil on a client that has none: nothing animates then and
--- the value is written straight away -- the fade never depends on the scheduler.
local function Timer()
    local timer = type(_G.C_Timer) == "table" and _G.C_Timer or nil
    if timer and type(timer.After) == "function" then return timer end
    return nil
end

--- Write one alpha to every surface. Returns the alpha and how many frames took
--- it; a stale or hand-registered entry is skipped, never an error.
local function Paint(alpha)
    alpha = tonumber(alpha) or Fade.CEIL
    local n = 0
    for frame in pairs(surfaces) do
        if type(frame) == "table" and type(frame.SetAlpha) == "function" then
            local ok = pcall(frame.SetAlpha, frame, alpha)
            if ok then n = n + 1 end
        end
    end
    Fade.alpha = alpha
    return alpha, n
end

local Step   -- a step schedules the next one, so it is declared before it is used

Step = function(my, step, from, target)
    if my ~= animToken then return end      -- a newer curve owns the surfaces
    animStep = step
    if step >= Fade.STEPS then
        animating = false
        Paint(target)                       -- arrive EXACTLY: never a 0.98
        return
    end
    Paint(from + (target - from) * Fade.Ease(step / Fade.STEPS))
    local timer = Timer()
    if not timer then                       -- no scheduler: land, never hang
        animating = false
        Paint(target)
        return
    end
    timer.After(Fade.DURATION / Fade.STEPS, function() Step(my, step + 1, from, target) end)
end

--- Move the surfaces to `target` along the eased curve, from the alpha they
--- wear NOW -- a curve interrupted by the opposite one reverses from where it
--- is, never from where it began. Returns how many timers it scheduled: 0 when
--- there is nothing to move (already there, no surface on screen, no scheduler)
--- and 1 otherwise. ONE step is queued at a time, so a second hover/leave
--- cannot stack two curves: the older one dies on its next look at the token.
function Fade.Animate(target)
    local from = tonumber(Fade.alpha)
    if from == nil then from = Fade.Value() end
    target = tonumber(target) or Fade.Value()
    animToken = animToken + 1
    animating, animStep = false, 0
    local timer = Timer()
    if math.abs(from - target) < 1e-6 or not Fade.Live() or not timer then
        Paint(target)
        return 0
    end
    animating = true
    local my = animToken
    timer.After(Fade.DURATION / Fade.STEPS, function() Step(my, 1, from, target) end)
    return 1
end

--- The curve's own state, read-only, for a suite and for a report: is one
--- running, which one, which step, where it is heading. /fac debug keeps
--- printing the saved value, not this.
function Fade.State()
    return {
        animating = animating, token = animToken, step = animStep,
        alpha = Fade.alpha, target = Fade.Alpha(),
    }
end

--- How many frames wear the fade. /fac debug prints it, and the suite reads it.
function Fade.Surfaces()
    local n = 0
    for frame in pairs(surfaces) do
        if type(frame) == "table" then n = n + 1 end
    end
    return n
end

--- Is the cursor in one of the faded frames? `IsMouseOver` is the frame's own
--- rectangle -- a child inside it counts, which is exactly the question ("is he
--- using it"), not "which child is under the pointer".
function Fade.Over()
    for frame in pairs(surfaces) do
        if type(frame) == "table" and type(frame.IsMouseOver) == "function" then
            local shown = type(frame.IsShown) ~= "function" or frame:IsShown()
            if shown then
                local ok, over = pcall(frame.IsMouseOver, frame)
                if ok and over == true then return true end
            end
        end
    end
    return false
end

--- Any surface on screen? The presence check runs only while one is.
function Fade.Live()
    for frame in pairs(surfaces) do
        if type(frame) == "table" and type(frame.IsShown) == "function" and frame:IsShown() then
            return true
        end
    end
    return false
end

--- The alpha in effect: the saved value, lifted to full while he is in it.
function Fade.Alpha()
    local v = Fade.Value()
    if hovering and v < Fade.CEIL then return Fade.CEIL end
    return v
end

--- Write the alpha to every surface, instantly: this is the open, the close and
--- every slider move -- a state change, not a hover -- and it ends any curve.
--- Returns the alpha and how many frames took it.
function Fade.Apply()
    animToken = animToken + 1
    animating, animStep = false, 0
    return Paint(Fade.Alpha())
end

local function Presence(myToken)
    local timer = type(_G.C_Timer) == "table" and _G.C_Timer or nil
    if not (timer and type(timer.After) == "function") then return end
    timer.After(PRESENCE, function()
        if myToken ~= token or not Fade.Live() then return end
        local want = Fade.Over()
        if want ~= hovering then
            hovering = want
            -- QM-247: the cursor arrived (or left) without an OnEnter/OnLeave:
            -- the same eased move as the handlers, from wherever the alpha is.
            Fade.Animate(Fade.Alpha())
        end
        Presence(myToken)
    end)
end

--- Re-state everything: the saved value, the lift, and the presence check.
--- Called by the window's OnShow and by every slider move (QM-250: a side panel
--- no longer registers, so a panel build has nothing to re-state).
function Fade.Sync()
    token = token + 1
    hovering = Fade.Over()
    Fade.Apply()
    if Fade.Live() and Fade.Value() < Fade.CEIL then Presence(token) end
    return Fade.alpha
end

--- The window went down: nothing is hovered (a hidden frame's alpha is nobody's
--- business, but the next show must start honest). The window is the only faded
--- surface (QM-250), so the presence check stops on its own once it is hidden --
--- there is no open side panel left that could keep it alive.
function Fade.Close()
    hovering = false
    Fade.Apply()
    return Fade.alpha
end

--- Remember a value the player picked: ONE write, then one re-state, so the
--- save and the screen can never disagree about the number.
function Fade.Set(value)
    local v = Fade.Clamp(value)
    local db = type(ns.db) == "table" and ns.db or nil
    if not db then return v end
    db.fade = v
    Fade.Sync()
    return v
end

--- `OnEnter` / `OnLeave` on a surface: the lift and the drop.
--- A leave that still finds the cursor inside (a mouse-enabled CHILD took the
--- focus -- a row, the slider, a page) is not a leave: the click that carries
--- the pointer from a row to the bare window must not blink the fade on.
function Fade.Hover(on)
    on = on and true or false
    if on == hovering then return false end
    if not on and Fade.Over() then return false end
    hovering = on
    -- QM-247: the lift and the drop EASE -- from the alpha the surfaces wear
    -- now, so an OnEnter that arrives mid-leave turns the curve around where it
    -- is instead of snapping to the saved value and starting over.
    Fade.Animate(Fade.Alpha())
    return true
end

--- A surface that fades with the window states itself here once, at build: it
--- wears the value straight away, lifts under the cursor and drops on leave.
--- QM-250: the /fac window (`UI/Main.lua`) is the ONLY caller. A side panel is
--- a reading surface and stands at full opacity -- do not register one here.
function Fade.Watch(frame)
    if type(frame) ~= "table" or type(frame.SetAlpha) ~= "function" then return false end
    surfaces[frame] = true
    if type(frame.SetScript) == "function" then
        frame:SetScript("OnEnter", function() Fade.Hover(true) end)
        frame:SetScript("OnLeave", function() Fade.Hover(false) end)
    end
    pcall(frame.SetAlpha, frame, Fade.Alpha())
    return true
end

--- The dump's own line: the number the addon is using, two decimals, so a
--- report can quote it ("fade = 0.85"). The hover state rides beside it --
--- "0.85 lifted" is the difference between a bug and the feature working.
function Fade.Report()
    local v = Fade.Value()
    local line = ("fade = %.2f"):format(v)
    if hovering and v < Fade.CEIL then line = line .. " (lifted)" end
    return line
end
