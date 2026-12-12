-- tools/media/grip-probe.lua -- the QM-230 render's witness, for BOTH trees.
--
-- Loads the addon into the stub harness, builds the window at the player's 0.64
-- and at 1.0, and prints the resize grip's own child textures as one `QM230`
-- line per scale: the count, then per child its rect in DEVICE px measured from
-- the WINDOW's bottom-right corner (dx = how far its right edge sits inside the
-- window, dy = how high its bottom edge rides above the window's bottom, w, h)
-- and the alpha it was painted with. Nothing here is a constant the drawing
-- code does not already state: the numbers are read off the widgets' recorded
-- anchors and sizes and multiplied by the live UI scale.
--
-- It is deliberately generic, so it runs unchanged against a tree from BEFORE
-- the card:
--
--   cd tools/harness
--   node run.js <src> harness.lua ../media/grip-probe.lua > after.log
--   git archive <release> src/Facteur | tar -x -C /tmp/qm230-before
--   node run.js /tmp/qm230-before/src/Facteur harness.lua ../media/grip-probe.lua > before.log
--   python3 tools/media/render-grip.py after.log before.log
--
-- The AFTER pair then shows three 2-px bars with a hover state, and the BEFORE
-- pair the three 1-px hairlines 0.29.39 shipped -- from two different sources,
-- not one tree drawn twice.

local out = print

_G.RUN = function(files)
    local function dump(scale)
        _G.C_CVar = { GetCVar = function(name)
            if name == "uiScale" then return tostring(scale) end
            return nil
        end }
        -- record what the stub does not keep: the vertex colour of a texture
        local base = _G.CreateFrame
        _G.CreateFrame = function(kind, name, parent, template)
            local w = base(kind, name, parent, template)
            local ctex = w.CreateTexture
            w.CreateTexture = function(self, n, layer, tmpl, sub)
                local t = ctex(self, n, layer, tmpl, sub)
                t.SetVertexColor = function(s, r, g, b, a) rawset(s, "__vc", { r, g, b, a }) end
                t.SetColorTexture = function(s, r, g, b, a) rawset(s, "__vc", { r, g, b, a }) end
                return t
            end
            return w
        end
        local ns = {}
        for _, f in ipairs(files) do
            local chunk = assert(load(f.code, "@" .. f.name))
            assert(pcall(chunk, "Facteur", ns))
        end
        ns.Main:Toggle()
        local s = ns.Main.Scale()
        local g = _G.FacteurResizeGrip
        if not g then out("QM230 @" .. tostring(scale) .. " count=0") return end
        local _, _, _, gx, gy = g:GetPoint(1)
        gx, gy = tonumber(gx) or 0, tonumber(gy) or 0
        local parts, n = {}, 0
        for _, kid in ipairs(rawget(g, "__children") or {}) do
            if rawget(kid, "__kind") == "Texture" then
                n = n + 1
                local _, _, _, kx, ky = kid:GetPoint(1)
                kx, ky = tonumber(kx) or 0, tonumber(ky) or 0
                local kw = tonumber(kid:GetWidth()) or 0
                local kh = tonumber(kid:GetHeight()) or 0
                local vc = rawget(kid, "__vc") or {}
                parts[#parts + 1] = ("c%d=%s,%s,%s,%s,%s,%s,%s,%s"):format(n,
                    string.format("%.4f", -(gx + kx) * s),     -- right edge inside the window
                    string.format("%.4f", (gy + ky) * s),      -- bottom edge above the window's
                    string.format("%.4f", kw * s), string.format("%.4f", kh * s),
                    tostring(vc[1]), tostring(vc[2]), tostring(vc[3]), tostring(vc[4]))
            end
        end
        out(("QM230 @%s count=%d %s"):format(tostring(scale), n, table.concat(parts, " ")))
        -- let the next scale build a fresh window
        _G.FacteurFrame = nil
        _G.FacteurResizeGrip = nil
    end
    dump(0.64)
    dump(1.0)
end
