-- identity.lua -- QM-047 evidence: the addon is Facteur, and nothing of the old
-- name survives in the shipped tree. Run AFTER harness.lua (it uses that strict
-- widget/API stub); it replaces RUN, so it runs on its own:
--
--   node run.js <addonDir> harness.lua identity.lua
--
--   [1]  the slash commands: /fac and /facteur on SlashCmdList.FACTEUR, /fs on
--        FACTEURS, /gold on FACTEURSGOLD -- and NO old key or SLASH_QUARTERMASTER*
--        global left behind (the player ruled an alias out).
--   [2]  the player paths: /fac opens the window, /fs opens the settings page,
--        /gold opens SETTINGS (the GOLD tab itself retired with QM-176).
--   [3]  the identity globals: _G.Facteur is the namespace, _G.FacteurDB is the
--        save, ns.DisplayName is "Facteur", and a full build creates no global
--        whose name starts with the old prefix.
--   [4]  the shipped source text carries no whole-word old name in any file the
--        toc loads (a leftover frame name or a comment naming the old addon
--        fails here), and the Auctionator caller id is "Facteur".
--   [5]  EllesmereUI is asked to skin "Facteur" (its registration is deduped by
--        name, so this is the user-visible one in EUI's own list).

unpack = unpack or table.unpack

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

local function has(text, needle)
    return type(text) == "string" and text:find(needle, 1, true) ~= nil
end

-- ----------------------------------------------------------------- the world
local baseline = {}
for k in pairs(_G) do baseline[k] = true end
local originals = {}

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

local frames = {}

local function instrument()
    local base = _G.CreateFrame
    override("CreateFrame", function(kind, name, parent, template)
        local w = base(kind, name, parent, template)
        frames[#frames + 1] = w
        return w
    end)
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

local chat = {}
local euiName

local function world(files)
    reset()
    frames = {}
    chat = {}
    euiName = nil
    instrument()
    override("print", function(...)
        local parts = {}
        for i = 1, select("#", ...) do parts[#parts + 1] = tostring((select(i, ...))) end
        chat[#chat + 1] = table.concat(parts, " ")
    end)
    override("C_ChatInfo", { Print = function(t) chat[#chat + 1] = tostring(t) end })
    -- EllesmereUI's public skin API, only far enough to hear the name it is given.
    override("EllesmereUI", {
        RegisterSkin = function(name, cb) euiName = name; return true end,
    })
    return loadFresh(files)
end

local function hasOldGlobal()
    for k in pairs(_G) do
        if type(k) == "string" and k:find("^Quartermaster", 1) then return k end
    end
    return nil
end

local function facteurGlobalCount()
    local n = 0
    for k in pairs(_G) do
        if type(k) == "string" and k:find("^Facteur", 1) then n = n + 1 end
    end
    return n
end

local function run(files)
    -- ============================================ [1] slash registration
    do
        local ns = world(files)
        check("[1] /fac and /facteur are SLASH_FACTEUR1/2",
            SLASH_FACTEUR1 == "/fac" and SLASH_FACTEUR2 == "/facteur",
            tostring(SLASH_FACTEUR1) .. "/" .. tostring(SLASH_FACTEUR2))
        check("[1] SlashCmdList.FACTEUR is the handler", type(SlashCmdList.FACTEUR) == "function")
        check("[1] /fs is SLASH_FACTEURS1 on SlashCmdList.FACTEURS",
            SLASH_FACTEURS1 == "/fs" and type(SlashCmdList["FACTEURS"]) == "function")
        check("[1] /gold is SLASH_FACTEURSGOLD1 on SlashCmdList.FACTEURSGOLD",
            SLASH_FACTEURSGOLD1 == "/gold" and type(SlashCmdList["FACTEURSGOLD"]) == "function")
        -- the old command is gone, not aliased: no handler and no SLASH_ global
        check("[1] SlashCmdList.QUARTERMASTER is nil (no /qm alias)", SlashCmdList["QUARTERMASTER"] == nil,
            tostring(SlashCmdList["QUARTERMASTER"]))
        check("[1] SlashCmdList.QUARTERMASTERSETTINGS is nil", SlashCmdList["QUARTERMASTERSETTINGS"] == nil)
        check("[1] SlashCmdList.QUARTERMASTERGOLD is nil", SlashCmdList["QUARTERMASTERGOLD"] == nil)
        check("[1] no SLASH_QUARTERMASTER* global survives",
            rawget(_G, "SLASH_QUARTERMASTER1") == nil and rawget(_G, "SLASH_QUARTERMASTER2") == nil
            and rawget(_G, "SLASH_QUARTERMASTERSETTINGS1") == nil
            and rawget(_G, "SLASH_QUARTERMASTERGOLD1") == nil)
        check("[1] ns.DisplayName is Facteur", ns.DisplayName == "Facteur", tostring(ns.DisplayName))
    end

    -- ============================================ [2] the player paths
    do
        local ns = world(files)
        local ok = pcall(SlashCmdList.FACTEUR, "")
        check("[2] /fac (no args) opens the window", ok and _G.FacteurFrame ~= nil
            and _G.FacteurFrame:IsShown() == true)
        pcall(SlashCmdList.FACTEURS)
        check("[2] /fs opens the settings page on its SETTINGS tab",
            _G.FacteurSettings ~= nil and _G.FacteurSettings:IsShown() == true
            and ns.Tabs.Current() == "settings")
        pcall(SlashCmdList["FACTEURSGOLD"])
        check("[2] /gold opens the settings page (the gold column callout)",
            _G.FacteurSettings ~= nil and _G.FacteurSettings:IsShown() == true
            and ns.Tabs.Current() == "settings", ns.Tabs.Current())
        -- QM-176: the GOLD tab retired; the old door answers with the pointer.
        local said = {}
        local realPrint = rawget(_G, "print")
        override("C_ChatInfo", { Print = function(t) said[#said + 1] = tostring(t) end })
        check("[2] /fac gold graph no longer lands on a GOLD tab (it points at Midas)",
            (function()
                pcall(SlashCmdList.FACTEUR, "gold graph")
                return ns.Tabs.Current() ~= "gold"
                    and table.concat(said, " "):find("see Midas", 1, true) ~= nil
            end)(), ns.Tabs.Current() .. " " .. table.concat(said, " "))
    end

    -- ============================================ [3] the identity globals
    do
        local ns = world(files)
        check("[3] _G.Facteur is the namespace", _G.Facteur == ns)
        check("[3] the save is _G.FacteurDB and ns.db points at it",
            type(_G.FacteurDB) == "table" and ns.db == _G.FacteurDB)
        -- build everything that names a frame, then walk _G
        pcall(ns.Main.Toggle, ns.Main)
        pcall(ns.Settings.Open, ns.Settings)
        local old = hasOldGlobal()
        check("[3] a full build creates no global with the old prefix", old == nil, tostring(old))
        check("[3] ...positive control: Facteur* globals exist", facteurGlobalCount() >= 10,
            facteurGlobalCount())
        local badName
        for _, w in ipairs(frames) do
            local n = rawget(w, "__name")
            if type(n) == "string" and n:find("^Quartermaster", 1) then badName = n end
        end
        check("[3] no created frame is named with the old prefix", badName == nil, tostring(badName))
        local named = 0
        for _, w in ipairs(frames) do
            if type(rawget(w, "__name")) == "string" then named = named + 1 end
        end
        check("[3] ...positive control: the walker sees the named frames", named >= 10, named)
    end

    -- ============================================ [4] the shipped source text
    do
        local hits = {}
        for _, f in ipairs(files) do
            if f.code:find("Quartermaster", 1, true) then hits[#hits + 1] = f.name end
        end
        check("[4] no shipped Lua file mentions the old name", #hits == 0, table.concat(hits, ", "))
        local prices
        for _, f in ipairs(files) do
            if f.name:find("Data/Prices.lua", 1, true) then prices = f.code end
        end
        check("[4] Auctionator caller id is Facteur",
            has(prices, 'AUC_CALLER = "Facteur"'))
        local main
        for _, f in ipairs(files) do
            if f.name:find("UI/Main.lua", 1, true) then main = f.code end
        end
        check("[4] the handler is declared as SlashCmdList.FACTEUR",
            has(main, "SlashCmdList.FACTEUR = function"))
        check("[4] ...and the old handler line is gone", not has(main, "SlashCmdList.QUARTERMASTER"))
    end

    -- ============================================ [5] the EUI skin name
    do
        local ns = world(files)
        check("[5] EllesmereUI.RegisterSkin is called with Facteur", euiName == "Facteur",
            tostring(euiName))
        check("[5] ...and the callback it hands over is Eui.OnSkin", ns.Eui.OnSkin ~= nil)
    end

    out(("\n%d passed, %d failure(s)"):format(passes, failures))
    if failures > 0 then error("identity failures: " .. failures) end
end

_G.RUN = run
