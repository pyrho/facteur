-- UI/Minimap.lua
-- The round minimap button: left-click opens the bag verdicts, right-click the
-- who-is-who window. Its angle is remembered, and it drags around the ring the
-- way every other addon's does.
--
-- Self-contained on purpose: no LibDataBroker, no borrowed icon, no
-- dependency on any other addon's minimap handling. The mark ships with the
-- addon (Media\FacteurIcon64.tga for this button, Media\FacteurIcon128.tga for
-- the header badge and the collapsed mark -- both drawn by path; textures are
-- never listed in the toc, which only names loadable Lua).

local _, ns = ...

-- QM-229: TWO paths, one master. `MARK` is the 128px master the header badge
-- and the collapsed mark draw (1:1 physical pixels, never upscaled); `ICON` is
-- the minimap button's art, box-filtered down from that same master at 64px --
-- the smallest source that survives a 32 px draw without the sampler inventing
-- pixels. The 32px icon and the 16px white glyph of QM-059/064 are retired.
local MARK = "Interface\\AddOns\\Facteur\\Media\\FacteurIcon128"
local ICON = "Interface\\AddOns\\Facteur\\Media\\FacteurIcon64"
-- QM-211: ONE path, two marks. The floating collapse button draws the MASTER
-- (it is drawn at 32 device px, so the 128 source has pixels to spare), and the
-- export is the owner -- never a second copy of the string.
ns.MarkIcon = MARK
ns.MinimapIcon = ICON
local BORDER = "Interface\\Minimap\\MiniMap-TrackingBorder"
local RING = "Interface\\Minimap\\UI-Minimap-Background"
local GLOW = "Interface\\Minimap\\UI-Minimap-ZoomButton-Highlight"

local button

local atan2 = math.atan2 or function(y, x) return math.atan(y, x) end

local function Place(angle)
    if not button or not Minimap then return end
    local radius = 80
    local x = math.cos(angle) * radius
    local y = math.sin(angle) * radius
    button:ClearAllPoints()
    button:SetPoint("CENTER", Minimap, "CENTER", x, y)
end

local function AngleAtCursor()
    if not (button and Minimap) then return nil end
    local mx, my = Minimap:GetCenter()
    local cx, cy = GetCursorPosition()
    local scale = Minimap:GetEffectiveScale()
    if not (mx and my and cx and cy and scale) or scale == 0 then return nil end
    cx, cy = cx / scale, cy / scale
    return atan2(cy - my, cx - mx)
end

function ns.MinimapButton()
    if button and button.IsShown and button:IsShown() then return button end
    if button then return button end
    if not Minimap then return nil end

    button = CreateFrame("Button", "FacteurMinimapButton", Minimap)
    button:SetSize(32, 32)
    button:SetFrameStrata("MEDIUM")
    button:SetFrameLevel((Minimap:GetFrameLevel() or 0) + 8)
    button:RegisterForClicks("AnyUp")
    button:RegisterForDrag("LeftButton")

    -- QM-056: one border, one owner. The mark carries its own black rim, so
    -- Blizzard's minimap ring and tracking border would draw a SECOND ring
    -- around it -- the same doubled-glyph shape the player reported on the
    -- close button. Both are still built (a flat icon can turn them back on)
    -- but stay hidden; the HIGHLIGHT glow is the only overlay left.
    local ring = button:CreateTexture(nil, "BACKGROUND")
    ring:SetTexture(RING)
    ring:SetSize(52, 52)
    ring:SetPoint("CENTER", 0, 0)
    ring:Hide()

    local icon = button:CreateTexture(nil, "ARTWORK")
    icon:SetTexture(ICON)
    -- the art is 32x32 and the button is 32x32: draw it 1:1 and keep every
    -- pixel. The old 0.07 SetTexCoord inset trimmed Blizzard's icon frame; on
    -- the mark it would eat the rim that is the point.
    icon:SetSize(32, 32)
    icon:SetPoint("CENTER", 0, 1)
    button.icon = icon

    local border = button:CreateTexture(nil, "OVERLAY")
    border:SetTexture(BORDER)
    border:SetSize(54, 54)
    border:SetPoint("TOPLEFT", -2, 2)
    border:Hide()

    local glow = button:CreateTexture(nil, "HIGHLIGHT")
    glow:SetTexture(GLOW)
    glow:SetAllPoints(icon)

    button:SetScript("OnClick", function(_, mouseButton)
        if mouseButton == "RightButton" then
            if ns.Settings and ns.Settings.Open then ns.Settings:Open() end
        elseif ns.Main then
            ns.Main:Toggle()
        end
    end)

    button:SetScript("OnDragStart", function(self)
        self:SetScript("OnUpdate", function()
            local angle = AngleAtCursor()
            if angle then Place(angle) end
        end)
    end)

    button:SetScript("OnDragStop", function(self)
        self:SetScript("OnUpdate", nil)
        local angle = AngleAtCursor()
        if angle then
            ns.db.minimapAngle = angle
            Place(angle)
        end
    end)

    button:SetScript("OnEnter", function(self)
        if not GameTooltip then return end
        GameTooltip:SetOwner(self, "ANCHOR_LEFT")
        GameTooltip:AddLine("Facteur")
        GameTooltip:AddLine("Left-click: bag verdicts", 0.8, 0.8, 0.8)
        GameTooltip:AddLine("Right-click: settings", 0.8, 0.8, 0.8)
        GameTooltip:AddLine("Drag: move around the minimap", 0.5, 0.5, 0.5)
        GameTooltip:Show()
    end)
    button:SetScript("OnLeave", function()
        if GameTooltip then GameTooltip:Hide() end
    end)

    Place(tonumber(ns.db.minimapAngle) or math.rad(200))
    return button
end

ns.MinimapButtonPos = function() return button end

local boot = CreateFrame("Frame")
boot:RegisterEvent("PLAYER_LOGIN")
boot:SetScript("OnEvent", function()
    pcall(ns.MinimapButton)
end)
