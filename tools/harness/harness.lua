-- harness.lua -- runs the Facteur files in a Lua VM against a stub of
-- the WoW API. The stub is deliberately STRICT: a widget only exposes the
-- methods the real client has, so `frame:CreateFrame(...)` (a global called
-- as a method) fails here exactly as it does in game.

unpack = unpack or table.unpack   -- WoW runs 5.1; fengari runs 5.3

local timers = {}
_G.C_Timer = { After = function(delay, fn) timers[#timers + 1] = { delay, fn } end }
function _G.RUN_TIMERS(maxPass)
    for _ = 1, (maxPass or 20) do
        local t = table.remove(timers, 1)
        if not t then return end
        t[2]()
    end
end

-- ---------------------------------------------------------------- widgets
local WIDGET_METHODS = {}
local function M(...)
    for _, name in ipairs({ ... }) do WIDGET_METHODS[name] = true end
end
M("SetPoint", "SetAllPoints", "ClearAllPoints", "SetSize", "SetWidth", "SetHeight",
    "SetParent", "Show", "Hide", "IsShown", "IsVisible", "SetAlpha", "GetAlpha",
    "SetScale", "GetName", "SetScript", "GetScript", "HookScript", "RegisterEvent",
    "UnregisterEvent", "RegisterForDrag", "SetMovable", "EnableMouse", "SetFrameStrata",
    "SetFrameLevel", "SetToplevel", "SetClampedToScreen", "SetHitRectInsets",
    "CreateFontString", "CreateTexture", "SetJustifyH", "SetJustifyV", "SetTextColor",
    "SetText", "GetText", "SetAutoFocus", "SetMaxLetters", "ClearFocus", "SetEnabled",
    "IsEnabled", "Enable", "Disable", "Click", "EnableKeyboard", "SetPropagateKeyboardInput",
    "SetBackdrop", "SetBackdropColor", "SetScrollChild", "GetScrollChild", "SetID",
    "GetParent", "SetFrameStrata", "Raise", "SetFrameLevel", "EnableMouseWheel",
    "SetHyperlink", "SetShadowColor", "SetShadowOffset", "SetVertexColor", "SetDrawLayer",
    "SetWordWrap", "SetNonSpaceWrap", "SetTexCoord", "SetTexture", "SetColorTexture",
    "IsMouseOver", "HasFocus", "SetFocus", "SetCursorPosition", "GetCursorPosition",
    "GetVerticalScroll", "GetVerticalScrollRange", "SetVerticalScroll",
    "AddLine", "SetOwner", "SetShown", "SetDrawLayer", "SetColorTexture",
    "GetFrameLevel", "SetFrameLevel", "GetTop", "GetBottom", "GetLeft", "GetRight", "GetHeight",
    "RegisterForClicks", "SetHighlightTexture", "GetEffectiveScale", "GetCenter",
    "SetBackdropBorderColor", "HighlightText", "SetTextInsets",
    -- QM-006 (copy window): both are real EditBox methods on 16001
    -- (SimpleEditBoxAPIDocumentation: SetMultiLine; Blizzard calls SetFontObject on edit boxes).
    -- QM-017: SimpleTextureBaseAPI has SetRotation(radians, normalizedRotationPoint?)
    -- on forever (wow_api_search) -- the fold caret is two turned hairlines.
    -- QM-019: RegionAPI's GetWidth is on every frame on 16001 (Blizzard's own
    -- ContainerFrame reads frame:GetWidth(); it was simply missing here) --
    -- the vendor panel measures the merchant window before choosing a side.
    -- QM-033: FontString:SetFont / GetFont are real on 16001 -- Blizzard's own
    -- shipped code reads them (Blizzard_ChatFrameBase/FloatingChatFrame.lua:647
    -- `local fontFile, fontHeight, fontFlags = currentChatFrame:GetFont()`);
    -- the stub records the face so a re-font can be observed.
    "SetMultiLine", "SetFontObject", "SetRotation", "GetWidth", "SetFont", "GetFont",
    -- QM-121: geometry is readable now (the +ORDER popover was drawn UNDER the
    -- table for a release; no suite could see it). GetPoint answers the anchor
    -- SetPoint recorded, GetFrameStrata/MSetFrameStrata let a popover be proven
    -- to sit above its page.
    "GetPoint", "GetFrameStrata", "GetFrameLevel",
    -- QM-116: EditBox:Insert(text) is SimpleEditBoxAPI on 16001 (wow_api_search
    -- flavor forever) -- the client's own typing entry point, so the suite can
    -- drive click -> type -> Enter instead of calling SetText.
    "Insert",
    -- QM-037: FontString:SetSpacing(spacing) is real on 16001 -- SimpleFontStringAPI
    -- (wow_api_search flavor forever); the unit is PIXELS. It is the Fill CTA's
    -- letterspacing, and it is recorded so a suite can assert the value.
    -- QM-042: SimpleFontStringAPI also carries GetStringHeight() and
    -- GetStringWidth() on 16001 (wow_api_search flavor forever, both -> uiUnit),
    -- so the addon may MEASURE the string it is about to draw instead of
    -- guessing a size. The stub answers them from the metric model below.
    "SetSpacing", "GetStringHeight", "GetStringWidth",
    -- QM-197: the resize surface. Every name below is on the Camelot client
    -- (crates/wowlua-api/data/camelot.api.json.gz, SimpleFrameAPI -- the same
    -- system that carries SetClampedToScreen/SetMovable/StartMoving, which this
    -- stub already models): SetResizable, IsResizable, SetResizeBounds,
    -- GetResizeBounds, StartSizing, StopMovingOrSizing.
    "SetResizable", "IsResizable", "SetResizeBounds", "GetResizeBounds",
    "StartSizing", "StartMoving", "StopMovingOrSizing",
    -- QM-243: SimpleSliderAPI (crates/wowlua-api/data/camelot.api.json.gz,
    -- class Slider -> system SimpleSliderAPI) -- the fade slider's whole surface:
    -- SetMinMaxValues/SetValueStep/SetObeyStepOnDrag state the settings, SetValue
    -- fires OnValueChanged as the client does, GetValue is the thumb's answer.
    "SetMinMaxValues", "GetMinMaxValues", "SetValueStep", "GetValueStep",
    "SetObeyStepOnDrag", "GetObeyStepOnDrag", "SetOrientation", "GetOrientation",
    "SetThumbTexture", "GetThumbTexture", "SetValue", "GetValue", "IsDraggingThumb",
    "SetStepsPerPage", "GetStepsPerPage")

-- ---------------------------------------------------------------- fonts
-- QM-033: what a template's fontstring carries, from Blizzard's own shipped
-- FontStyles (Blizzard_Fonts_Shared/Shared/FontStyles.xml + Fonts.xml):
--   GameFontNormalSmall    -> SystemFont_Shadow_Small -> FRIZQT__.TTF @10
--   GameFontNormal         -> SystemFont_Shadow_Med1  -> FRIZQT__.TTF @12
--   GameFontHighlight      -> inherits GameFontNormal  -> FRIZQT__.TTF @12
--   GameFontHighlightLarge -> SystemFont_Shadow_Large -> FRIZQT__.TTF @16
-- Recording the template's real face is what lets the suite see a SIZE survive
-- a re-font instead of reading back a number the test wrote itself.
local FONT_PATH = "Fonts\\FRIZQT__.TTF"
local FONT_TEMPLATES = {
    GameFontNormalSmall    = { FONT_PATH, 10, "" },
    GameFontNormal         = { FONT_PATH, 12, "" },
    GameFontHighlight      = { FONT_PATH, 12, "" },
    GameFontHighlightLarge = { FONT_PATH, 16, "" },
}
_G.STUB_TEMPLATE_FONT = FONT_PATH

-- ------------------------------------------------------- font metrics (QM-042)
-- What an offline stub can honestly say about type on 16001:
--   * the LINE BOX of one line is the font size rounded up -- the engine lays
--     text out on whole pixels, so the 10.5px CTA reserved a 11px line;
--   * the GLYPHS the client draws are taller than that box: the outline flag
--     adds a pixel above and below (EUI hands QM its own OUTLINE flag), so an
--     outlined 10.5px string is 13px of ink in an 11px box -- the bottoms are
--     what the player saw cut on the Fill CTA, and it reads "bolder" for the
--     same reason (the same flag);
--   * FontString:SetSpacing only ever WIDENS the run (it is the pixels between
--     glyphs up to 16001's own doc), never the line box.
-- A fontstring with NO explicit height therefore takes the line box, not the
-- ink: GetStringHeight() (the ink) > GetHeight() (the box) is exactly the bug,
-- and giving the label a box taller than its ink is exactly the fix. The suite's
-- job is to pin the FIT RULE (box explicit, ink inside the box, box inside the
-- button), not to reverse-engineer the client's font engine.
local function FontOf(s)
    local f = rawget(s, "__font")
    if type(f) ~= "table" then return 10, "" end
    return tonumber(f[2]) or 10, (type(f[3]) == "string" and f[3]) or ""
end
local function HasOutline(flags) return flags:find("OUTLINE", 1, true) ~= nil end
local function LineBox(s) return math.ceil((FontOf(s))) end
local function InkHeight(s)
    local size, flags = FontOf(s)
    return math.ceil(size) + (HasOutline(flags) and 2 or 0)
end
local function InkWidth(s)
    local size = FontOf(s)
    local spacing = tonumber(rawget(s, "__spacing")) or 0
    local text = tostring(rawget(s, "__text") or "")
    return #text * (size * 0.55 + spacing)
end

local function NewWidget(kind, name, parent)
    local w = {
        __kind = kind, __name = name, __parent = parent,
        __scripts = {}, __shown = true, __enabled = true, __text = "", __children = {},
    }
    if parent and parent.__children then parent.__children[#parent.__children + 1] = w end
    local mt = {}
    mt.__index = function(self, key)
        if key == "__scripts" or key == "__kind" or key == "__name"
            or key == "__parent" or key == "__shown" or key == "__enabled" or key == "__text" then
            return rawget(self, key)
        end
        if not WIDGET_METHODS[key] then return nil end   -- strict, like the client
        if key == "SetEnabled" then return function(s, v) rawset(s, "__enabled", v and true or false) end end
        if key == "Enable" then return function(s) rawset(s, "__enabled", true) end end
        if key == "Disable" then return function(s) rawset(s, "__enabled", false) end end
        if key == "IsEnabled" then return function(s) return rawget(s, "__enabled") ~= false end end
        if key == "Show" then
            return function(s)
                rawset(s, "__shown", true)
                local cb = rawget(s, "__scripts").OnShow
                if cb then pcall(cb, s) end
            end
        end
        if key == "Hide" then
            -- QM-247: a hidden frame's CHILDREN get their OnHide too, exactly as
            -- on the client -- but their own shown flag is NOT cleared. IsShown()
            -- is "this frame AND every ancestor" (see below), so a child reads
            -- hidden while a parent is down and comes back with it. The old
            -- version wrote __shown = false down the tree for good, so ONE hide
            -- of the window (or one tab switch, now that the ITEMS view is a
            -- page) left every widget on it reading hidden for the rest of the
            -- run -- and a suite can no longer see what the client draws.
            local function hideDown(w)
                local sc = rawget(w, "__scripts") or {}
                if sc.OnHide then pcall(sc.OnHide, w) end
                for _, kid in ipairs(rawget(w, "__children") or {}) do hideDown(kid) end
            end
            return function(s)
                rawset(s, "__shown", false)
                hideDown(s)
            end
        end
        if key == "IsShown" then
            -- QM-247: IsShown is the frame's OWN flag, exactly as this client has
            -- it (wowlua engine-core/widgets.rs `is_shown`; `IsVisible` below is
            -- the one that walks the parents). Reading it as "shown with every
            -- parent" made a page read hidden inside the window's own OnHide and
            -- turned the addon's "is this page already up" question into an
            -- ancestor test.
            return function(s) return rawget(s, "__shown") ~= false end
        end
        if key == "IsVisible" then
            -- QM-247: `IsVisible()` = shown with every parent (widgets.rs
            -- `is_visible` / `visible`). This is the question "is it on screen",
            -- which is what a suite asks of a child of a page.
            return function(s)
                local f = s
                while type(f) == "table" do
                    if rawget(f, "__shown") == false then return false end
                    f = rawget(f, "__parent")
                end
                return true
            end
        end
        -- QM-197: the resize surface. The stub RECORDS the call shape and
        -- answers the two readings a suite needs (is it resizable, what bounds
        -- were stated). It does NOT move the frame: the engine's drag is the
        -- engine's, and the addon's own OnSizeChanged clamp is what a suite
        -- drives by setting a size.
        if key == "SetResizable" then
            return function(s, v) rawset(s, "__resizable", v and true or false) end
        end
        if key == "IsResizable" then return function(s) return rawget(s, "__resizable") == true end end
        if key == "SetResizeBounds" then
            return function(s, minW, minH, maxW, maxH)
                rawset(s, "__resizeBounds", { tonumber(minW) or 0, tonumber(minH) or 0,
                    tonumber(maxW), tonumber(maxH) })
            end
        end
        if key == "GetResizeBounds" then
            return function(s)
                local b = rawget(s, "__resizeBounds") or {}
                return b[1] or 0, b[2] or 0, b[3], b[4]
            end
        end
        if key == "StartSizing" then
            return function(s, point, fromMouse)
                -- a non-resizable frame refuses, exactly as the client does
                if rawget(s, "__resizable") ~= true then return false end
                rawset(s, "__sizing", { point = point or "BOTTOMRIGHT", fromMouse = fromMouse })
                return true
            end
        end
        if key == "StartMoving" then
            return function(s) rawset(s, "__moving", true) return true end
        end
        -- QM-197: the event surface, RECORDED (the client has RegisterEvent; a
        -- suite must be able to ask "is this a subscription or a poll").
        if key == "RegisterEvent" then
            return function(s, ev)
                local t = rawget(s, "__events")
                if not t then t = {}; rawset(s, "__events", t) end
                t[ev] = true
            end
        end
        if key == "UnregisterEvent" then
            return function(s, ev)
                local t = rawget(s, "__events")
                if t then t[ev] = nil end
            end
        end
        if key == "StopMovingOrSizing" then
            return function(s)
                local was = rawget(s, "__sizing")
                rawset(s, "__sizingStopped", was and true or false)
                rawset(s, "__sizing", false)
                rawset(s, "__moving", false)
            end
        end
        -- QM-049: SetShown(shown) IS on 16001 and Blizzard's own shipped Lua uses
        -- it (Blizzard_AccountStore/Blizzard_AccountStore.lua:53,
        -- Blizzard_AccountStoreCardTemplates.lua:141). The strict stub used to
        -- swallow it, so "the fill is hidden when off" was unobservable.
        if key == "SetShown" then
            return function(s, v)
                -- fengari quirk: `s.Show()` (a FIELD call through __index) passes
                -- nil as the method's self; only `s:Show()` carries it.
                if v then return s:Show() end
                return s:Hide()
            end
        end
        if key == "SetText" then
            return function(s, t)
                -- 0.28.5: mirror the client. A FontString with no font raises
                -- here, which is the failure that blanked the whole 0.29.0 window
                -- (a cosmetic header mark aborting Build) and that no stub check
                -- could see because the stub used to invent a font.
                if rawget(s, "__kind") == "FontString" and rawget(s, "__font") == nil then
                    error("Font not set: SetText on a FontString with no font (" ..
                        tostring(rawget(s, "__name") or (rawget(s, "__tmpl") and "tmpl?") or "unnamed") ..
                        ")", 2)
                end
                s.__text = t
            end
        end
        if key == "GetText" then return function(s) return s.__text end end
        if key == "SetScript" then
            return function(s, ev, fn) s.__scripts[ev] = fn end
        end
        if key == "GetScript" then return function(s, ev) return s.__scripts[ev] end end
        if key == "GetFrameLevel" then return function(s) return rawget(s, "__frameLevel") or 1 end end
        if key == "SetFrameLevel" then return function(s, l) rawset(s, "__frameLevel", l) end end
        -- QM-121: GEOMETRY. SetPoint used to be a no-op here, so no suite could
        -- see two widgets on top of each other -- the +ORDER popover drew UNDER
        -- the table for a whole release and 5614 checks said "fine".
        -- NOTE: sizes and GetWidth/GetHeight are the QM-042 handlers further down
        -- (a FontString answers its measured ink); do not shadow them here.
        if key == "SetPoint" then
            return function(s, pt, rel, rpt, x, y)
                local list = rawget(s, "__points")
                if not list then list = {}; rawset(s, "__points", list) end
                list[#list + 1] = { pt = pt, rel = rel, rpt = rpt,
                                    x = tonumber(x) or 0, y = tonumber(y) or 0 }
            end
        end
        -- QM-229: ClearAllPoints really CLEARS. It used to fall through to the
        -- no-op every unhandled method gets, so a widget that re-anchored on
        -- every draw (the Orders column pass, QM-197) kept its FIRST anchor as
        -- `__points[1]` and a suite measured an anchor the page had replaced a
        -- hundred draws ago -- a header label read at the x of the first draw
        -- while its cell read the build-time x, and the pair "disagreed" on a
        -- page where both were correct. Both recorded shapes are reset (and
        -- `__pts` is nilled, not emptied -- see inside).
        if key == "ClearAllPoints" then
            return function(s)
                rawset(s, "__points", {})
                -- NOT `__pts = {}`: a suite instruments a widget by writing a
                -- `__pts` list, and its readers test `__pts or __points`. An
                -- EMPTY `__pts` shadowed the real `__points` list and every
                -- reader fell through to the parent-rect branch -- the QM-226
                -- ring measured the whole row. nil it so the fallthrough works.
                rawset(s, "__pts", nil)
            end
        end
        if key == "GetPoint" then
            return function(s, i)
                local list = rawget(s, "__points")
                local p = list and list[i or 1]
                if not p then return nil end
                return p.pt, p.rel, p.rpt, p.x, p.y
            end
        end
        -- QM-121: the strata too, so a popover can be asserted to sit over its page.
        if key == "SetFrameStrata" then return function(s, v) rawset(s, "__strata", v) end end
        if key == "GetFrameStrata" then return function(s) return rawget(s, "__strata") end end
        if key == "SetRotation" then return function(s, r) rawset(s, "__rot", tonumber(r) or 0) end end
        if key == "Click" then
            return function(s, ...)
                if rawget(s, "__enabled") == false then return end
                local h = s.__scripts["OnClick"]
                if h then h(s, ...) end
            end
        end
        if key == "CreateFontString" then
            return function(s, n, layer, tmpl)
                local fs = NewWidget("FontString", n, s)
                rawset(fs, "__tmpl", tmpl)
                -- 0.28.5: a FontString created WITHOUT a template has no font on
                -- this client, and SetText on it RAISES "Font not set". The stub
                -- used to hand every string GameFontNormal, which is why 0.29.0's
                -- header mark (CreateFontString(name,"OVERLAY") + SetText before
                -- SetFont) aborted the whole window and 5614 checks passed.
                rawset(fs, "__font", tmpl and FONT_TEMPLATES[tmpl] and
                    { FONT_TEMPLATES[tmpl][1], FONT_TEMPLATES[tmpl][2], FONT_TEMPLATES[tmpl][3] } or nil)
                return fs
            end
        end
        if key == "SetFont" then
            return function(s, path, size, fl)
                rawset(s, "__font", { path, tonumber(size) or 12, fl or "" })
            end
        end
        if key == "GetFont" then
            return function(s)
                local f = rawget(s, "__font")
                if type(f) ~= "table" then return nil end
                return f[1], f[2], f[3]
            end
        end
        if key == "SetSpacing" then
            return function(s, spacing) rawset(s, "__spacing", tonumber(spacing)) end
        end
        -- QM-042: a region keeps the box it was given, and a fontstring can be
        -- MEASURED. Without an explicit height a fontstring answers its line
        -- box (the auto layout), which is what every un-sized label in this
        -- addon gets today; a frame that was never sized answers nil, exactly
        -- as before (Vendor.lua's "no geometry yet" path depends on it).
        if key == "SetSize" then
            return function(s, ww, hh)
                rawset(s, "__w", ww)
                rawset(s, "__h", hh)
                -- QM-197: the client fires OnSizeChanged for a SetSize AND for
                -- every step of a user resize. Modelling it here is what lets a
                -- suite drive the REAL event path (SetSize -> clamp -> relayout)
                -- instead of calling a module function the player never calls.
                local cb = rawget(s, "__scripts").OnSizeChanged
                if cb then pcall(cb, s, ww, hh) end
            end
        end
        if key == "SetWidth" then return function(s, ww) rawset(s, "__w", ww) end end
        if key == "SetHeight" then return function(s, hh) rawset(s, "__h", hh) end end
        if key == "GetWidth" then
            return function(s)
                local w = rawget(s, "__w")
                if w ~= nil then return w end
                if rawget(s, "__kind") == "FontString" then return InkWidth(s) end
                return nil
            end
        end
        if key == "GetHeight" then
            return function(s)
                local h = rawget(s, "__h")
                if h ~= nil then return h end
                if rawget(s, "__kind") == "FontString" then return LineBox(s) end
                return nil
            end
        end
        if key == "GetStringHeight" then return function(s) return InkHeight(s) end end
        if key == "GetStringWidth" then return function(s) return InkWidth(s) end end
        if key == "SetJustifyV" then return function(s, v) rawset(s, "__justifyV", v) end end
        if key == "SetJustifyH" then return function(s, v) rawset(s, "__justifyH", v) end end
        if key == "CreateTexture" then
            return function(s, n, layer, tmpl, sub)
                local t = NewWidget("Texture", n, s)
                -- QM-116: the draw layer is what tells a GROUND from a border
                -- hairline; the suites that already instrument CreateFrame
                -- themselves record it, the base stub did not.
                rawset(t, "__layer", layer)
                rawset(t, "__sub", sub)
                return t
            end
        end
        -- QM-116: an EditBox is a font instance with its own ground and insets.
        -- A field built without a face renders no text and no caret, and with
        -- no ground there is nothing to aim at -- the "+ ORDER" popup's report.
        -- The stub RECORDS what the field was given; it changes no answer.
        if key == "SetFontObject" then
            return function(s, fo)
                rawset(s, "__fontObject", fo)
                -- the client applies the object's face to the box, so GetFont
                -- answers it and Skin.TextPx can size the box on a real face
                local t = FONT_TEMPLATES[tostring(fo)]
                if t and rawget(s, "__font") == nil then rawset(s, "__font", { t[1], t[2], t[3] }) end
            end
        end
        if key == "SetTextInsets" then
            return function(s, l, r, t, b)
                rawset(s, "__insets", { tonumber(l) or 0, tonumber(r) or 0,
                    tonumber(t) or 0, tonumber(b) or 0 })
            end
        end
        if key == "SetTextColor" then
            return function(s, r, g, b, a)
                rawset(s, "__col", { tonumber(r) or 1, tonumber(g) or 1, tonumber(b) or 1,
                    tonumber(a) or 1 })
            end
        end
        -- QM-116: the player's path is click -> type -> Enter. Insert(text) is
        -- the client's own typing entry point (SimpleEditBoxAPI, flavor
        -- forever) and fires OnTextChanged exactly as a keypress does.
        if key == "Insert" then
            return function(s, text)
                rawset(s, "__text", tostring(rawget(s, "__text") or "") .. tostring(text or ""))
                local cb = rawget(s, "__scripts").OnTextChanged
                if cb then pcall(cb, s) end
            end
        end
        -- QM-116: focus is a STATE the suite can read, and nothing more. The
        -- client does fire OnEditFocusGained / OnEditFocusLost, but this stub
        -- has a single global timer queue: a handler queued by a focus loss
        -- lands in the middle of another feature's C_Timer chain (QM-116 measured
        -- it: Settings' 0.15s list-hide timer broke the mail fill in 6 checks).
        -- So the script events stay the SUITE's to fire, the way every other
        -- suite already drives them (`fire(box, "OnEditFocusGained")`).
        if key == "SetFocus" then
            return function(s) rawset(s, "__focus", true) end
        end
        -- 2026-12-05: selection is a STATE too (the AUCTIONATOR copy box is selected so the player's Ctrl+C
        -- takes it): record the text that was highlighted, so a suite can ask "is THIS text selected".
        if key == "HighlightText" then
            return function(s) rawset(s, "__highlighted", tostring(rawget(s, "__text") or "")) end
        end
        if key == "ClearFocus" then
            return function(s) rawset(s, "__focus", false) end
        end
        if key == "HasFocus" then return function(s) return rawget(s, "__focus") == true end end
        -- QM-243: ALPHA is a state, not a no-op. The window fade's whole promise
        -- is "the frame wears 0.85 and 1.0 under the mouse", so the stub records
        -- what SetAlpha was handed (SetAlpha(0) is still used by the scrollbar
        -- styling and the combat dimmer -- those suites read __alpha now).
        if key == "SetAlpha" then
            return function(s, a)
                local v = tonumber(a)
                rawset(s, "__alpha", v == nil and 1 or v)
            end
        end
        if key == "GetAlpha" then
            return function(s)
                local a = rawget(s, "__alpha")
                return a == nil and 1 or a
            end
        end
        -- QM-243: ISMOUSEOVER was a silent nil. The fade's lift asks it, and a
        -- suite has to be able to put the cursor in the window: `__mouseOver`.
        if key == "IsMouseOver" then return function(s) return rawget(s, "__mouseOver") == true end end
        -- QM-243: SimpleSliderAPI, recorded exactly as the client takes it.
        if key == "SetMinMaxValues" then
            return function(s, lo, hi)
                rawset(s, "__min", tonumber(lo) or 0)
                rawset(s, "__max", tonumber(hi) or 0)
            end
        end
        if key == "GetMinMaxValues" then
            return function(s) return rawget(s, "__min") or 0, rawget(s, "__max") or 0 end
        end
        if key == "SetValueStep" then return function(s, v) rawset(s, "__step", tonumber(v) or 0) end end
        if key == "GetValueStep" then return function(s) return rawget(s, "__step") or 0 end end
        if key == "SetObeyStepOnDrag" then
            return function(s, v) rawset(s, "__obey", v and true or false) end
        end
        if key == "GetObeyStepOnDrag" then return function(s) return rawget(s, "__obey") == true end end
        if key == "SetOrientation" then return function(s, v) rawset(s, "__orientation", v) end end
        if key == "GetOrientation" then return function(s) return rawget(s, "__orientation") end end
        -- SetThumbTexture MAKES the thumb on the client (a Slider draws none
        -- without it), so the stub creates the region and GetThumbTexture answers
        -- it -- a suite can then read the size and the tint it was given.
        if key == "SetThumbTexture" then
            return function(s, asset)
                local thumb = rawget(s, "__thumb")
                if not thumb then
                    thumb = NewWidget("Texture", nil, s)
                    rawset(thumb, "__layer", "ARTWORK")
                    rawset(s, "__thumb", thumb)
                end
                rawset(thumb, "__texture", asset)
                rawset(s, "__thumbAsset", asset)
            end
        end
        if key == "GetThumbTexture" then return function(s) return rawget(s, "__thumb") end end
        -- SetValue fires OnValueChanged on the client, which is how the page
        -- learns a drag happened; a stub that swallowed it would let a slider
        -- that never saves pass. `userInput` is true, as it is for a drag.
        if key == "SetValue" then
            return function(s, v)
                local val = tonumber(v)
                if val == nil then return end
                rawset(s, "__value", val)
                local cb = rawget(s, "__scripts").OnValueChanged
                if cb then pcall(cb, s, val, true) end
            end
        end
        if key == "GetValue" then
            return function(s)
                local v = rawget(s, "__value")
                return v == nil and 0 or v
            end
        end
        if key == "IsDraggingThumb" then return function() return false end end
        return function() return nil end
    end
    return setmetatable(w, mt)
end

_G.CreateFrame = function(kind, name, parent, template)
    local w = NewWidget(kind, name, parent)
    if name then rawset(_G, name, w) end
    return w
end
_G.UIParent = NewWidget("Frame", "UIParent")
-- QM-197: a SCREEN to fit the window into. On the client UIParent's own rect IS
-- the screen in UI units (Main.Bounds reads its width/height for the resize
-- ceiling); without a size here the ceiling would collapse onto the 620x560
-- floor and no suite could tell a real resize from a refused one.
_G.STUB_SCREEN_W, _G.STUB_SCREEN_H = 1280, 720
_G.UIParent:SetSize(_G.STUB_SCREEN_W, _G.STUB_SCREEN_H)
_G.GameFontNormal = "GameFontNormal"
_G.GetBuildInfo = function() return "1.60.1", "16001", "Nov 20 2026", 16001 end

-- ------------------------------------------------------------- game data
local ITEMS = {
    [2318] = { name = "Light Leather", classID = 7, sub = 6, ilvl = 1, q = 1, sell = 2, bind = 0 },
    [2770] = { name = "Copper Ore", classID = 7, sub = 7, ilvl = 1, q = 1, sell = 1, bind = 0 },
    [765] = { name = "Silverleaf", classID = 7, sub = 9, ilvl = 1, q = 1, sell = 10, bind = 0 },
    [2589] = { name = "Linen Cloth", classID = 7, sub = 5, ilvl = 1, q = 1, sell = 1, bind = 0 },
    [4976] = { name = "Green Mail Vest", classID = 4, sub = 3, ilvl = 22, q = 2, sell = 40, bind = 2, equip = "INVTYPE_CHEST" },
    [3322] = { name = "Soulbound Plate", classID = 4, sub = 4, ilvl = 40, q = 2, sell = 90, bind = 1, equip = "INVTYPE_CHEST" },
    [1234] = { name = "Quest MacGuffin", classID = 12, sub = 0, ilvl = 1, q = 1, sell = 0, bind = 0 },
    [3333] = { name = "Broken Fang", classID = 15, sub = 0, ilvl = 1, q = 0, sell = 0, bind = 0 },
    [4444] = { name = "Copper Band", classID = 4, sub = 0, ilvl = 15, q = 1, sell = 5, bind = 2, equip = "INVTYPE_FINGER" },
}

local BAGS = {
    [0] = { 2318, 2770, 765, 2589, 4976, 3322, 1234, 3333 },
    [1] = { 4444, 2589 }, [2] = {}, [3] = {}, [4] = {},
}
_G.C_Container = {
    GetContainerNumSlots = function(bag) return #(BAGS[bag] or {}) end,
    GetContainerItemLink = function(bag, slot)
        local id = (BAGS[bag] or {})[slot]
        if not id then return nil end
        local it = ITEMS[id]
        return ("|cff9d9d9d|Hitem:%d::::::::::|h[%s]|h|r"):format(id, it.name)
    end,
    GetContainerItemInfo = function(bag, slot)
        local id = (BAGS[bag] or {})[slot]
        if not id then return nil end
        local it = ITEMS[id]
        return { itemID = id, stackCount = (id == 2589) and 6 or 1, quality = it.q,
            isBound = (it.bind == 1), hasNoValue = (it.sell == 0), questID = (it.classID == 12) and 1 or nil }
    end,
    PickupContainerItem = function() return nil end,   -- returns nothing, like the client
}

-- The item cache, exactly where 16001 keeps it: C_Item. There is NO bare
-- GetItemInfo / GetItemInfoInstant on this client (wow_api_diff, flavor
-- forever: both NOT AVAILABLE, "Moved into a namespace: C_Item.GetItemInfo").
-- The returns below are the client's documented 18, in the client's order
-- (wow_api_search flavor forever): name, link, quality, iLevel, minLevel,
-- itemType, itemSubType, stackCount, equipLoc, texture, sellPrice, classID,
-- subclassID, bindType, expansionID, setID, isCraftingReagent, description.
local function StubItemInfo(id)
    local it = ITEMS[id]
    if not it then return nil end
    local link = ("|cff9d9d9d|Hitem:%d::::::::::|h[%s]|h|r"):format(id, it.name)
    return it.name, link, it.q, it.ilvl, 1, "Trade Goods", "x", 20,
        it.equip or "", "icon", it.sell, it.classID, it.sub, it.bind, 0, 0, false,
        "stub item"
end

local function StubItemInfoInstant(id)
    local it = ITEMS[id]
    if not it then return nil end
    return id, "x", "x", it.equip or "", "icon", it.classID, it.sub
end

-- QM-054: the client answers WEARABILITY per item -- but QM-077 proved the
-- ARGUMENT matters. The client's index types the parameter as `itemInfo:
-- ItemInfo` (a link or an ItemInfo table), and a bare itemID is what shipped and
-- came back false for a hunter's bow. So this stub models the CONTRACT, not the
-- name: a bare number answers FALSE, a link or the ItemInfo table answers the
-- fixture's own value. A production call that passes an id therefore fails the
-- suite here instead of in the player's bag.
local function StubArgID(arg)
    if type(arg) == "number" then return arg, "id" end
    if type(arg) == "string" then return tonumber(arg:match("item:(%d+)")), "link" end
    if type(arg) == "table" then return tonumber(arg.itemID), "table" end
    return nil, nil
end

local function StubWearable(arg, field)
    local id, shape = StubArgID(arg)
    if not id then return nil end
    if shape == "id" then return false end       -- QM-077: the shape the client ignores
    local it = ITEMS[id]
    if not it then return true end
    return it[field] ~= false
end

_G.C_Item = {
    GetItemInfo = StubItemInfo,
    GetItemInfoInstant = StubItemInfoInstant,
    IsUsableItem = function(id) return StubWearable(id, "usable"), false end,
    IsEquippableItem = function(id) return StubWearable(id, "equippable") end,
}

local SLOTS = { HeadSlot = 1, NeckSlot = 2, ShoulderSlot = 3, BackSlot = 15, ChestSlot = 5,
    WaistSlot = 6, LegsSlot = 7, FeetSlot = 8, WristSlot = 9, HandsSlot = 10,
    Finger0Slot = 11, Finger1Slot = 12, Trinket0Slot = 13, Trinket1Slot = 14,
    MainHandSlot = 16, SecondaryHandSlot = 17, RangedSlot = 18, TabardSlot = 19 }
function _G.GetInventorySlotInfo(name) return SLOTS[name], "tex" end
function _G.GetInventoryItemLink(unit, id) return nil end   -- everything empty

function _G.UnitName(unit) return "Nocturne", nil end
function _G.UnitClass(unit) return "Hunter", "HUNTER", 3 end
-- QM-077: the player's own level -- Judge compares an item's itemMinLevel with
-- it ("requires level 45"). The real client always has it; its absence here was
-- a stub omission that made every suite count a phantom missing API the moment
-- a gear row was judged.
function _G.UnitLevel(unit) return 40 end
_G.print = function(...)
    local parts = {}
    for i = 1, select("#", ...) do parts[#parts + 1] = tostring((select(i, ...))) end
    io.write(table.concat(parts, " "), "\n")
end

_G.SlashCmdList = {}
_G.ATTACHMENTS_MAX_SEND = 12
_G.UISpecialFrames = {}          -- the client's own ESC-close list
-- Client-side profession read (locale-proof skillLine ids: 165 LW, 185 Cooking)
-- GetProfessionInfo's real order on 16001 (client proof: Blizzard_Professions/
-- Camelot/Blizzard_ProfessionsFrame.lua:48):
--   name, texture, rank, maxRank, numSpells, spellOffset, skillLine, ...
-- The 6th value is a spellbook offset (30), never a skill line id, so an addon
-- that unpacks only six names reads 30 as the skillLine and matches nothing.
_G.GetProfessions = function() return 1, 2 end
_G.GetProfessionInfo = function(index)
    if index == 1 then return "Leatherworking", "icon", 150, 225, 2, 30, 165 end
    if index == 2 then return "Cooking", "icon", 75, 150, 1, 60, 185 end
    return nil
end
_G.GameTooltip = NewWidget("GameTooltip", "GameTooltip")
_G.Minimap = NewWidget("Frame", "Minimap")
_G.GetCursorPosition = function() return 0, 0 end
_G.GetAutoCompleteResults = function() return {} end

-- Account-wide character list another addon already keeps, exactly like the
-- real LedgerGoblinDB.inventory the settings autocomplete reads.
_G.LedgerGoblinDB = {
    inventory = {
        ["Amelia Bankerson"] = {},
        ["Brinwen Stonecursed"] = {},
        ["Nocturne Shadowglide"] = {},
    },
}

-- ---------------------------------------------------------------- runner
local ns = {}
local failures = 0

-- ------------------------------------------------- QM-085: one load funnel
-- QM-080 shipped a Logic/Credits.lua that threw while it was being LOADED: the
-- module simply was not there, the suite said `type=nil` three hundred lines
-- later, and countall.sh stayed green (a run that dies prints 0 PASS and
-- 0 FAIL). Every loader in tools/harness goes through LoadFile() now:
--   * a file that throws is named ONCE: `LOAD error: <file>: <why>`
--   * the remaining files still load, so the rest of the suite still reports
--   * LOAD_FAIL_COUNT marks the run failed -- run.js exits non-zero, and
--     countall.sh counts the line as a failure, so TOTAL cannot be green while
--     a module silently failed to load.
LOAD_FAILS = _G.LOAD_FAILS or {}
_G.LOAD_FAILS = LOAD_FAILS
LOAD_FAIL_COUNT = _G.LOAD_FAIL_COUNT or 0
_G.LOAD_FAIL_COUNT = LOAD_FAIL_COUNT

--- QM-086: `--trace-load` (run.js) or `LOAD=<file>` (load-one debugging) sets
--- this before the suites run. One line per file -- what it set, or why it was
--- refused -- so a funnel that hands a module nowhere is visible in the log
--- instead of three hundred lines later as `type=nil`.
TRACE_LOAD = (_G.TRACE_LOAD == true)

local function LoadFail(fileName, err)
    if LOAD_FAILS[fileName] then return false end    -- once per file, by name
    local msg = ("LOAD error: %s: %s"):format(fileName, tostring(err))
    LOAD_FAILS[fileName] = msg
    LOAD_FAIL_COUNT = LOAD_FAIL_COUNT + 1
    _G.LOAD_FAIL_COUNT = LOAD_FAIL_COUNT
    print(msg)
    return false
end

--- Compile and run one addon file into `ns`; true when it loaded AND defined a
--- module. A throw is reported by name and loading continues (never a silently
--- missing module). QM-086: a file that is handed in, compiles, runs and leaves
--- `ns` untouched is a THIRD way to be broken -- it used to be the silent one.
--- Every file whose job is `ns.X = ...` must move `ns`, or it says so here.
local RELOADED = setmetatable({}, { __mode = "k" })   -- ns -> { [file] = true }

function _G.LoadFile(file, ns)
    local name = (type(file) == "table" and tostring(file.name)) or tostring(file)
    if type(file) ~= "table" or type(file.code) ~= "string" then
        return LoadFail(name, "no source handed to the funnel (file.code is not a string)")
    end
    local before = {}
    local seen = nil
    if type(ns) == "table" then
        for k in pairs(ns) do before[k] = true end
        seen = RELOADED[ns]
    end
    local chunk, err = load(file.code, "@" .. name)
    if not chunk then return LoadFail(name, "SYNTAX " .. tostring(err)) end
    local ok, e = pcall(chunk, "Facteur", ns)
    if not ok then return LoadFail(name, e) end
    local set = {}
    for k in pairs(ns or {}) do if not before[k] then set[#set + 1] = k end end
    table.sort(set)
    -- A file that only EXTENDS an existing module (no new key) says so in its
    -- source: `-- harness: no-module`. Everything else must register something,
    -- unless this exact file already registered it into this same `ns`.
    local allowed = file.code:find("harness:%s*no%-module") ~= nil
        or (seen ~= nil and seen[name] == true)
    if #set == 0 and not allowed then
        return LoadFail(name, "loaded but defined no module (ns unchanged)")
    end
    if type(ns) == "table" then
        seen = seen or {}
        seen[name] = true
        RELOADED[ns] = seen
    end
    if TRACE_LOAD then
        local shown = {}
        for _, k in ipairs(set) do shown[#shown + 1] = "ns." .. k .. "=" .. type(ns[k]) end
        print(("loaded %s -> %s"):format(name,
            #shown > 0 and table.concat(shown, " ") or "(no new key; already registered)"))
    end
    return true
end

local LoadFile = _G.LoadFile

local function loadAll(files)
    for _, f in ipairs(files) do LoadFile(f, ns) end
    if LOAD_FAIL_COUNT > 0 then
        error(("RUN error: %d file(s) failed to load"):format(LOAD_FAIL_COUNT))
    end
    print(("loaded %d files, 0 load failure(s)"):format(#files))
end

local function check(name, cond, detail)
    if cond then
        print("PASS  " .. name)
    else
        failures = failures + 1
        print("FAIL  " .. name .. (detail and ("  :: " .. tostring(detail)) or ""))
    end
end

local function run(files)
    -- QM-031: keep every frame the addon creates at load so PLAYER_LOGIN can be
    -- delivered the way the client delivers it (the strict stub has no event
    -- registry). The old profession filler listened for that event; this suite
    -- proves nothing listens for it any more.
    local bootFrames = {}
    local realCreateFrame = CreateFrame
    CreateFrame = function(...)
        local f = realCreateFrame(...)
        if f then bootFrames[#bootFrames + 1] = f end
        return f
    end
    loadAll(files)
    CreateFrame = realCreateFrame

    -- Wiring.
    check("core loaded", type(ns.Call) == "function")
    check("modules wired", type(ns.Scan) == "table" and type(ns.Judge) == "table"
        and type(ns.Mail) == "table" and type(ns.Alts) == "table")

    -- QM-062/QM-066: the release invariant. The deploy script reads
    -- `## Version:` out of the toc; the addon prints `ns.version` in its own
    -- header and version chip. Those two drifting apart is the hazard, and a
    -- literal version string here was a red gate on every release AFTER the one
    -- that shipped it (0.26.3 froze it, 0.26.4 failed it). So the check is the
    -- AGREEMENT, never a snapshot -- and it lives here, in the suite that
    -- protects the tree, not in a feature suite (QM-066 deleted the gold
    -- transfer suite this check used to ride in).
    do
        local function srcText(name)
            for _, f in ipairs(type(SRC_TEXT) == "table" and SRC_TEXT or {}) do
                if f.name == name then return f.code end
            end
        end
        local toc = srcText("Facteur.toc") or ""
        local tocVersion = toc:match("## Version:%s*([^\r\n]*)")
        tocVersion = tocVersion and tocVersion:match("^%s*(.-)%s*$") or nil
        local function semver(v)
            return type(v) == "string" and v:match("^%d+%.%d+%.%d+$") ~= nil
        end
        check("the toc states a version that parses as x.y.z", semver(tocVersion), tostring(tocVersion))
        check("...and ns.version parses as x.y.z too", semver(ns.version), tostring(ns.version))
        check("toc and ns.version agree (the deploy reads one, the addon prints the other)",
            tocVersion ~= nil and tocVersion == ns.version,
            ("toc=%s core=%s"):format(tostring(tocVersion), tostring(ns.version)))
    end

    -- Roles. QM-031: the bank alt is the only role the page offers, and a
    -- profession key must be REFUSED (Alts:Set gates on Professions.ROLES), not
    -- quietly stored for some future reader.
    ns.Alts:Set("bank", "Coppergate")
    check("the bank alt saves", ns.db.roles and ns.db.roles.bank == "Coppergate",
        ns.db.roles and ns.db.roles.bank)
    check("QM-031: Alts:Set('tailor') is refused", ns.Alts:Set("tailor", "X") == false,
        tostring(ns.Alts:Toon("tailor")))
    check("QM-031: ...and the refused key wrote nothing",
        ns.db.roles.tailor == nil and ns.db.roles.tailoring == nil)
    local assigned = ns.Alts:Assigned()
    check("QM-031: Assigned carries the bank alt alone",
        #assigned == 1 and assigned[1].key == "bank", #assigned)
    local roleList = ns.Professions.ROLES
    ns.Professions.ROLES = {}
    local okEmpty, emptyList = pcall(ns.Alts.Assigned, ns.Alts)
    ns.Professions.ROLES = roleList
    check("QM-031: Assigned survives an empty role list",
        okEmpty and type(emptyList) == "table" and #emptyList == 0,
        tostring(okEmpty) .. "/" .. tostring(emptyList))

    -- Scan.
    local slots = ns.Scan:All()
    check("scan found 10 items", #slots == 10, #slots)
    local byName = {}
    for _, e in ipairs(slots) do
        byName[e.name or ("#" .. tostring(e.itemID))] = e
    end
    check("leather classified", byName["Light Leather"] and byName["Light Leather"].classID == 7
        and byName["Light Leather"].subclassID == 6)
    check("quest flagged", byName["Quest MacGuffin"] and byName["Quest MacGuffin"].quest == "item")
    check("bound flagged", byName["Soulbound Plate"] and byName["Soulbound Plate"].bound == true)

    -- Routing.
    local verdicts = {}
    for _, row in ipairs(ns.Judge:Verdicts()) do
        local key = row.entry.name or ("#" .. tostring(row.entry.itemID))
        verdicts[key] = row
        print(("  %-18s %-5s %-22s %s"):format(tostring(key),
            row.verdict, tostring(row.to), tostring(row.reason)))
    end
    local function v(name) return verdicts[name] or {} end

    -- QM-023: a trade good has NO profession destination any more. With no
    -- Auctionator price it is left alone -- never mailed to the
    -- leatherworker/blacksmith/alchemist, never parked on the bank alt. The old
    -- checks here pinned "leather -> leatherworker" etc.
    -- QM-124: the no-price reason names the blocker -- here the addon is not
    -- loaded at all, which is a different fix from "it has no price for this
    -- item". The verdict and the empty destination are the rule; the exact new
    -- wording is pinned once below, so a wording drift still fails.
    -- QM-079: a reagent is never parked in Look any more. The player's rule is
    -- "always send regents to the AH", so an unpriced material is an AH row
    -- addressed to the bank alt whose reason says it has no price yet -- and it
    -- is still never routed to a profession toon.
    local function soldNoPrice(name)
        local row = v(name)
        local reason = type(row.reason) == "string" and row.reason or ""
        return row.verdict == "auction"
            and reason:find("reagent -> AH (Auctionator not loaded)", 1, true) ~= nil
            and row.to == "Coppergate",
            tostring(row.verdict) .. "/" .. tostring(row.reason) .. "/" .. tostring(row.to)
    end
    local okAll, detailAll = soldNoPrice("Light Leather")
    check("leather is not routed to a profession toon (no AH price -> AH, reagent rule)", okAll, detailAll)
    check("QM-079: the no-price reagent sentence is the route, not a source list",
        v("Light Leather").reason == "reagent -> AH (Auctionator not loaded) -> bank alt",
        tostring(v("Light Leather").reason))
    local okOre, detailOre = soldNoPrice("Copper Ore")
    check("ore is not routed to a profession toon (no AH price -> AH, reagent rule)", okOre, detailOre)
    local okHerb, detailHerb = soldNoPrice("Silverleaf")
    check("herb is not routed to a profession toon (no AH price -> AH, reagent rule)", okHerb, detailHerb)
    local okCloth, detailCloth = soldNoPrice("Linen Cloth")
    check("cloth is not routed to a profession toon (no AH price -> AH, reagent rule)", okCloth, detailCloth)
    check("wearable BoE into empty slot = upgrade", v("Green Mail Vest").verdict == "keep",
        v("Green Mail Vest").verdict .. "/" .. tostring(v("Green Mail Vest").reason))
    -- QM-016: bound and not an upgrade (a plate chest on a hunter) is vendor
    -- trash now, not a keep.
    check("soulbound non-upgrade is vendored", v("Soulbound Plate").verdict == "vendor",
        v("Soulbound Plate").verdict .. "/" .. tostring(v("Soulbound Plate").reason))
    check("quest item stays", v("Quest MacGuffin").verdict == "keep")
    check("no-value vendor trash -> bank alt", v("Broken Fang").to == "Coppergate",
        tostring(v("Broken Fang").to))
    -- Subclass 0 gear (rings, necks, trinkets) is not armour-type gated and
    -- must reach the upgrade check instead of falling through to the bank alt.
    check("ring counts as an upgrade", v("Copper Band").verdict == "keep",
        tostring(v("Copper Band").verdict) .. "/" .. tostring(v("Copper Band").reason))
    -- /fs must reach the settings handler, not the main window.
    check("/fs is bound to the settings handler",
        SLASH_FACTEURS1 == "/fs"
        and type(SlashCmdList["FACTEURS"]) == "function")

    -- Manual classification (right-click a row) must beat the automatic call.
    local oreEntry
    for _, e in ipairs(slots) do
        if e.itemID == 2770 then oreEntry = e end
    end
    local okOv = ns.Judge:SetOverride(2770, "keep")
    check("manual override stored", okOv == true and ns.Judge:OverrideCount() == 1,
        tostring(okOv))
    local ovV, ovReason = ns.Judge:Verdict(oreEntry)
    check("manual override beats routing", ovV == "keep" and ovReason == "You set this",
        tostring(ovV) .. "/" .. tostring(ovReason))
    local badOv = ns.Judge:SetOverride(2770, "mail", "Nocturne")
    check("override refuses mailing yourself", badOv == false, tostring(badOv))
    ns.Judge:ClearOverride(2770)
    check("override cleared", ns.Judge:OverrideCount() == 0)

    -- Per-item keep cap: stacks up to the cap stay, the tail goes to the bank
    -- alt. Two Linen Cloth stacks of 6 are in the bags.
    ns.Alts:Set("bank", "Coppergate")
    local okCap = ns.Judge:SetKeepCount(2589, 6)
    check("keep cap stored", okCap == true and ns.Judge:KeepCount(2589) == 6,
        tostring(ns.Judge:KeepCount(2589)))
    local capped = {}
    for _, capRow in ipairs(ns.Judge:Verdicts()) do
        if capRow.entry.itemID == 2589 then capped[#capped + 1] = capRow end
    end
    check("both cloth stacks are judged", #capped == 2, #capped)
    check("the stack under the cap stays", capped[1] and capped[1].verdict == "keep",
        capped[1] and capped[1].verdict)
    check("the stack past the cap goes to the bank alt",
        capped[2] and capped[2].verdict == "mail" and capped[2].to == "Coppergate",
        capped[2] and (capped[2].verdict .. "/" .. tostring(capped[2].to)))
    ns.Judge:ClearKeepCount(2589)
    check("keep cap cleared", ns.Judge:KeepCount(2589) == nil)

    -- Keep 20 of a 47 stack -> 27 mailed, 20 kept (QM-004).
    ns.Judge:SetKeepCount(2589, 20)
    local splitRows = {
        { verdict = "mail", reason = "bank alt", to = "Coppergate",
          entry = { bag = 0, slot = 1, itemID = 2589, count = 47,
              link = "|cff9d9d9d|Hitem:2589::::::::::|h[Linen Cloth]|h|r" } },
    }
    ns.Judge:ApplyKeepCounts(splitRows)
    local splitTo, splitItems = ns.Judge:FirstDeliveryFrom(splitRows)
    check("keep 20 of 47: row says mail 27, keep 20",
        splitRows[1].verdict == "mail" and splitRows[1].sendCount == 27 and splitRows[1].keepCount == 20,
        tostring(splitRows[1].verdict) .. "/" .. tostring(splitRows[1].sendCount))
    check("keep 20 of 47: delivery carries count=27 and split=true",
        splitTo == "Coppergate" and splitItems and #splitItems == 1
        and splitItems[1].count == 27 and splitItems[1].split == true,
        splitItems and splitItems[1] and (tostring(splitItems[1].count) .. "/" .. tostring(splitItems[1].split)))
    ns.Judge:ClearKeepCount(2589)

    -- First delivery is coherent.
    local to, items = ns.Judge:FirstDelivery()
    check("first delivery has a target + items", type(to) == "string" and #items >= 1,
        tostring(to) .. "/" .. tostring(items and #items))

    -- Other-toon safety. QM-031: the only mail target is the bank alt, so
    -- pointing it at this toon is how "never mail yourself" is proved -- the
    -- bank alt is read everywhere a destination is picked.
    ns.Alts:Set("bank", "Nocturne")
    local seen = {}
    for _, row in ipairs(ns.Judge:Verdicts()) do seen[row.entry.name] = row end
    -- QM-023: there is no profession destination to redirect, so the rule that
    -- must hold is the general one -- nothing is ever mailed to the toon you
    -- are on. QM-079: a material is an AH row now, and when the bank IS this
    -- toon it stays local (auction, no destination) instead of being mailed.
    check("never routes the toon you are on (a material is never mailed to self)",
        seen["Copper Ore"].verdict == "auction" and seen["Copper Ore"].to == nil,
        tostring(seen["Copper Ore"].verdict) .. "/" .. tostring(seen["Copper Ore"].to))
    ns.Alts:Set("bank", "Coppergate")

    -- Windows build (this is what the strict stub is for).
    local okMain, errMain = pcall(function() ns.Main:Build() end)
    check("main window builds", okMain, errMain)
    local okSet, errSet = pcall(function() ns.Settings:Open() end)
    check("settings window builds", okSet, errSet)
    if okMain then
        local okRef, errRef = pcall(function()
            ns.Main:Toggle()   -- show + refresh
        end)
        check("main window shows + lists rows", okRef, errRef)
    end

    -- Icons + name autocomplete. The pool must be Facteur's own memory:
    -- _G.LedgerGoblinDB is planted in this stub and must NOT leak into it.
    -- QM-031: the pool is the bank alt plus names the player has used; the
    -- profession roles that used to feed it are gone.
    check("item icons resolved", type(slots) == "table" and slots[1] and slots[1].icon ~= nil,
        slots[1] and tostring(slots[1].icon))
    ns.db.known = ns.db.known or {}
    ns.db.known["Mara"] = true
    ns.db.known["Nocturne Shadowglide"] = true
    local cands = ns.Settings:Candidates()
    local leaked = false
    for _, n in ipairs(cands) do
        if n == "Amelia Bankerson" then leaked = true end
    end
    check("ignores other addons' saved variables", not leaked, table.concat(cands, ", "))
    check(("autocomplete offers the bank alt and your known names (%d)"):format(#cands),
        #cands >= 3 and cands[1] ~= nil, table.concat(cands, ", "))
    local m1 = ns.Settings:Matches("shadow")
    check("typing 'shadow' finds Nocturne Shadowglide", m1[1] == "Nocturne Shadowglide",
        m1[1] and tostring(m1[1]))
    local m2 = ns.Settings:Matches("mara")
    check("typing 'mara' finds a known name", m2[1] == "Mara", m2[1] and tostring(m2[1]))
    local m3 = ns.Settings:Matches("")
    check(("an empty box lists your toons (%d)"):format(#m3), #m3 >= 3, #m3)

    -- QM-124: Auctionator is the ONLY price source now. The fixture models its
    -- v1 contract (InstallAuctionator, tools/harness/harness.lua).
    local function entryFor(id)
        for _, e in ipairs(slots) do if e.itemID == id then return e end end
    end
    _G.Auctionator = InstallAuctionator({ prices = {
        -- QM-023: ore is priced to clear the AH thresholds (20g each) so a
        -- material with a real price can be seen going to the AH, not to a
        -- profession toon.
        ["2589"] = 50000, ["2770"] = 20000, ["3333"] = 40000,
    } })
    check("Auctionator's price database is readable", ns.Prices.AuctionatorReady() == true)
    check("the unit price is Auctionator's own number", ns.Prices.Unit(2589) == 50000,
        tostring(ns.Prices.Unit(2589)))
    -- QM-031: a save written by an older version still carries profession
    -- entries. They must be INERT -- written straight into the table (which is
    -- what the old page left behind), never through Alts:Set (which refuses the
    -- key now). The cloth is still sold on the AH, to the bank alt.
    -- QM-023 acceptance: a TAILOR IS SET and the cloth is still sold, not
    -- mailed to her (the old rule sent it to the tailoring role).
    -- QM-029 re-pin: the AH category now rides the mail to the BANK ALT (the
    -- world has one), so the destination is the bank alt, never the tailor.
    ns.db.roles.tailoring = "Zephyrine"
    local pricedCloth, pricedClothReason, pricedClothTo = ns.Judge:Verdict(entryFor(2589))
    check("a stale tailor entry routes nothing: cloth is sold on the AH (to the bank alt)",
        pricedCloth == "auction" and pricedClothTo == ns.Alts:Bank()
        and not ns.SameToon(pricedClothTo, "Zephyrine"),
        tostring(pricedCloth) .. "/" .. tostring(pricedClothTo) .. "/" .. tostring(pricedClothReason))
    local mailCands = ns.Main.MailCandidates()
    local staleOffered = false
    for _, n in ipairs(mailCands) do
        if ns.SameToon(n, "Zephyrine") then staleOffered = true end
    end
    check("a stale profession entry is not offered as a mail target", not staleOffered,
        table.concat(mailCands, ","))
    ns.db.roles.tailoring = nil
    local pricedOre = ns.Judge:Verdict(entryFor(2770))
    -- QM-023: the old check pinned "profession routing still beats selling";
    -- there is no profession route, so a priced material is simply sold.
    check("priced ore is sold, never routed to a profession toon", pricedOre == "auction",
        tostring(pricedOre))
    local pricedJunk = ns.Judge:Verdict(entryFor(3333))
    check("verdicts come from Auctionator's price", pricedJunk == "auction",
        tostring(pricedJunk))
    _G.Auctionator = nil
    local bareCloth, bareReason, bareTo = ns.Judge:Verdict(entryFor(2589))
    -- QM-124: with no Auctionator there is no price at all, and the reason names
    -- THAT blocker (the addon is not loaded), not a generic "no price".
    check("cloth with no price -> AH, 'Auctionator not loaded', never a tailor",
        bareCloth == "auction" and bareTo == "Coppergate"
        and bareReason == "reagent -> AH (Auctionator not loaded) -> bank alt",
        tostring(bareCloth) .. "/" .. tostring(bareTo) .. "/" .. tostring(bareReason))

    -- QM-031: the client-side profession fill is DELETED, not merely unused.
    -- The stub still answers GetProfessions/GetProfessionInfo (that is the
    -- fixture a revived filler would need), so the only way this passes is that
    -- nothing asks.
    check("QM-031: ns.MyProfessions is gone", ns.MyProfessions == nil)
    check("QM-031: ns.FillRolesFromProfessions is gone", ns.FillRolesFromProfessions == nil)
    check("QM-031: ns.SKILLLINE_ROLE is gone", ns.SKILLLINE_ROLE == nil)
    ns.db.roles = { bank = "Coppergate" }
    local said = {}
    local realPrint = ns.Print
    ns.Print = function(text) said[#said + 1] = tostring(text) end
    for _, f in ipairs(bootFrames) do
        local cb = f.__scripts and f.__scripts.OnEvent
        if cb then pcall(cb, f, "PLAYER_LOGIN") end
    end
    ns.Print = realPrint
    local recorded = false
    for _, line in ipairs(said) do
        if line:find("recorded this toon", 1, true) then recorded = true end
    end
    check("QM-031: the PLAYER_LOGIN filler is gone (it records no professions)",
        not recorded, table.concat(said, " | "))
    check("QM-031: ...and login left the bank alt alone",
        ns.db.roles.bank == "Coppergate" and ns.db.roles.cooking == nil)

    -- Mail driver refuses to mail to yourself and needs a mailbox.
    local okFill, why = ns.Mail:Fill({ to = "Nocturne", items = {} })
    check("refuses self-mail (short name)", okFill == false and tostring(why):find("yourself") ~= nil, why)
    local okFull, whyFull = ns.Mail:Fill({ to = "Nocturne Shadowglide", items = {} })
    check("refuses self-mail (full name)", okFull == false and tostring(whyFull):find("yourself") ~= nil, whyFull)
    ns.Alts:Set("bank", "Nocturne Shadowglide")
    local selfRows = ns.Judge:Verdicts()
    local mailedSelf = false
    for _, r in ipairs(selfRows) do
        if r.verdict == "mail" and r.to and r.to:lower():match("^nocturne") then mailedSelf = true end
    end
    check("routing never targets the toon you are on (full name)", not mailedSelf)
    ns.Alts:Set("bank", "Coppergate")

    print(("\n%d failure(s)"):format(failures))
    if failures > 0 then error("harness failures: " .. failures) end
end

--- QM-088: every section header opens FOLDED except LOOK, so a suite that needs
--- the whole list on screen must do what the player does -- click each folded
--- header. The fold state is read from the window's own layout record and the
--- click goes through the header's OnClick script (the pooled widget the player
--- presses), never through a fold API the client does not have. Returns how many
--- headers it opened (0 when nothing was folded).
function _G.OpenEverySection(ns)
    local info = (ns and ns.Main and ns.Main.LayoutInfo and ns.Main.LayoutInfo()) or nil
    local folded = {}
    for _, s in ipairs((info and info.sections) or {}) do
        if s.collapsed then folded[s.key] = true end
    end
    local content = rawget(_G, "FacteurScrollContent")
    local list = {}
    for i, kid in ipairs((content and rawget(content, "__children")) or {}) do list[i] = kid end
    local clicked = 0
    for _, kid in ipairs(list) do
        local key = rawget(kid, "__key")
        if key and folded[key] and rawget(kid, "__shown")
            and type(kid.__scripts) == "table" and type(kid.__scripts.OnClick) == "function" then
            kid.__scripts.OnClick(kid)
            clicked = clicked + 1
        end
    end
    return clicked
end

--- QM-124: the ONE Auctionator fixture. Auctionator is Facteur's only price
--- source, so every suite seeds prices through this function instead of building
--- its own stub -- a fixture that bypasses it can clear a defect or invent one.
---
---   InstallAuctionator{ prices = { ["2589"] = 50000 }, ages = { ["2589"] = 3 } }
---
--- `prices` is keyed the way Auctionator's database is: the bare item id as a
--- string ("2589") and, on Forever, the random-suffix key ("gr:9850:4" --
--- Source/Utilities/DBKeyFromLink.lua's IsForever branch). `opts.linkKeys` maps
--- an item link to the dbKey walk Auctionator would perform for it (default: the
--- id parsed out of the link, which is what an unsuffixed item files under).
--- `opts.ages` is keyed the same way, in DAYS (Database:GetPriceAge,
--- Source/Database/Mixin.lua:183).
---
--- It models the REAL contract, not only the names (the QM-107 facts):
---   * an unscanned slot answers 0, never nil: Auctionator seeds a row it has not
---     scanned with 0 and `Database:GetFirstPrice` stops at the first NON-NIL
---     `.m`, so 0 for `gr:<id>:<suffix>` means "this exact item had nothing" and
---     must NOT fall through to the plain item's row. Seed 0 to model it;
---   * GetAuctionPriceByItemLink ERRORS on a non-string link (ComposeError ->
---     error), so a caller that passes nil without a shape check dies here.
--- Degraded shapes for the fail-closed cases: api=false (no public API table),
--- noLinkAPI=true (no link reader), apiThrow / linkThrow / dbThrow / ageThrow
--- (that read errors), utils=false (no Utilities.DBKeyFromLink, so a link answer
--- has no age key), deferKeys=true (the key walk answers asynchronously -- the
--- item's data is not cached yet).
--- Returns the stub; `.calls` counts the path taken (api/link/db/age).
function _G.InstallAuctionator(opts)
    opts = opts or {}
    local a = { calls = { api = 0, db = 0, age = 0, link = 0 } }
    local prices = opts.prices or {}
    local ages = opts.ages or {}

    --- The dbKeys Auctionator would walk for this link, in its order.
    local function keysFor(itemLink)
        local explicit = opts.linkKeys and opts.linkKeys[itemLink]
        if explicit then return explicit end
        local id = tostring(itemLink):match("Hitem:(%d+)") or tostring(itemLink):match("^item:(%d+)")
        return id and { id } or {}
    end

    a.Database = {
        GetPrice = function(self, key)
            a.calls.db = a.calls.db + 1
            a.lastKey = key
            if opts.dbThrow then error("db boom") end
            return prices[key]
        end,
        GetPriceAge = function(self, key)
            a.calls.age = a.calls.age + 1
            a.lastAgeKey = key
            if opts.ageThrow then error("age boom") end
            return ages[key]
        end,
    }
    if opts.api ~= false then
        a.API = { v1 = {
            GetAuctionPriceByItemID = function(callerID, itemID)
                a.calls.api = a.calls.api + 1
                a.lastCaller = callerID
                if opts.apiThrow then error("api boom") end
                if type(itemID) ~= "number" then
                    error("Contact the maintainer of " .. tostring(callerID))
                end
                return prices[tostring(itemID)]
            end,
        } }
        if not opts.noLinkAPI then
            a.API.v1.GetAuctionPriceByItemLink = function(callerID, itemLink)
                a.calls.link = a.calls.link + 1
                a.lastCaller = callerID
                a.lastLink = itemLink
                if opts.linkThrow then error("link boom") end
                if type(itemLink) ~= "string" then
                    error("Contact the maintainer of " .. tostring(callerID))
                end
                for _, key in ipairs(keysFor(itemLink)) do
                    -- non-nil, so a seeded 0 ANSWERS (an unscanned row) instead
                    -- of falling through to the next key.
                    if prices[key] ~= nil then return prices[key] end
                end
                return nil
            end
        end
    end
    if opts.utils ~= false then
        a.Utilities = { DBKeyFromLink = function(itemLink, callback)
            if opts.deferKeys then return end
            callback(keysFor(itemLink))
        end }
    end
    return a
end

--- QM-172: the Midas fixture. Midas's public API is the GLOBAL `MidasAPI`
--- (Midas/API.lua), so every suite seeds it through this function instead of
--- hand-rolling a table that can clear a defect or invent one.
---
---   InstallMidas{ fair = { ["2589"] = 1200 }, current = { ["2589"] = 1500 },
---                 quick = { ["2589"] = 600 },   odds = { ["2589"] = 0.62 } }
---
--- Tables are keyed by the item id as a STRING ("2589") -- Midas's own archive
--- key form -- and a MISSING key answers nil, exactly as the real API documents
--- ("every getter returns nil when Midas has no data (yet) - handle nil!").
--- Prices are COPPER; `odds` are 0..1; `info[id]` (a table) becomes
--- GetMarketInfo's answer and may carry `lastSeen` (epoch seconds). `item` may be
--- an id, "2589", a link or "item:2589", as the real keyOf accepts.
--- Degraded shapes: ready=false (IsReady() false -- before PLAYER_LOGIN),
--- throw=true (every getter errors), noInfo=true (no GetMarketInfo at all),
--- infoThrow=true (only GetMarketInfo errors).
--- Returns the stub; `.calls` counts each getter (fair/current/quick/odds/info)
--- and `.lastItem` is the last argument it was asked with.
function _G.InstallMidas(opts)
    opts = opts or {}
    local m = { calls = { fair = 0, current = 0, quick = 0, odds = 0, info = 0 } }

    --- Midas's keyOf, the forms it documents: number, "2589", a link, "item:2589".
    local function keyOf(item)
        if type(item) == "number" then
            return item > 0 and tostring(math.floor(item)) or nil
        end
        if type(item) ~= "string" or item == "" then return nil end
        local id = item:match("|Hitem:(%d+)") or item:match("^item:(%d+)")
        if id then return id end
        if item:match("^%d+$") then return item end
        return nil
    end

    local function answer(kind, item)
        m.calls[kind] = m.calls[kind] + 1
        m.lastItem = item
        if opts.throw then error("midas boom") end
        local key = keyOf(item)
        local prices = opts[kind]
        return key and prices and prices[key] or nil
    end

    m.IsReady = function() return opts.ready ~= false end
    m.GetVersion = function() return opts.version or "1.3.7", 1 end
    m.GetFairPrice = function(item) return answer("fair", item) end
    m.GetCurrentPrice = function(item) return answer("current", item) end
    m.GetQuickSellPrice = function(item) return answer("quick", item) end
    m.GetSellOdds = function(item, ask)
        m.calls.odds = m.calls.odds + 1
        m.lastAsk = ask
        if opts.throw then error("midas boom") end
        local key = keyOf(item)
        if not key then return nil end
        -- an explicit ask gets the model's answer only when the fixture has one:
        -- the real API returns nil for an ask it cannot place on its curve.
        if ask ~= nil and opts.oddsAt then return opts.oddsAt[key] end
        return opts.odds and opts.odds[key] or nil
    end
    if not opts.noInfo then
        m.GetMarketInfo = function(item)
            m.calls.info = m.calls.info + 1
            if opts.throw or opts.infoThrow then error("midas info boom") end
            local key = keyOf(item)
            if not key then return nil end
            local given = opts.info and opts.info[key] or nil
            local known = given
                or (opts.fair and opts.fair[key]) or (opts.current and opts.current[key])
                or (opts.quick and opts.quick[key]) or (opts.odds and opts.odds[key])
            if not known then return nil end
            -- a FRESH copy every call, per the API contract: a caller that
            -- mutates it must not corrupt the fixture.
            local out = {}
            if type(given) == "table" then
                for k, v in pairs(given) do out[k] = v end
            end
            if opts.fair and opts.fair[key] then out.fair = opts.fair[key] end
            if opts.current and opts.current[key] then out.current = opts.current[key] end
            if opts.quick and opts.quick[key] then out.quick = opts.quick[key] end
            if opts.odds and opts.odds[key] then out.odds = opts.odds[key] end
            out.itemKey = key
            return out
        end
    end
    _G.MidasAPI = m
    return m
end

_G.RUN = run