-- Run from the addon root: lua5.1 Tools/test_keybinds.lua
-- Uses the real keybind resolver and registered event handlers with mocked WoW
-- APIs. Work-count assertions catch the stutter regression without depending
-- on machine speed. This is not a live-client integration test.

local function fixture()
    local f = {
        actions = {}, macros = {}, bindings = {}, inventory = {}, timers = {},
        spells = { [1] = "Healing Wave", [2] = "Lesser Healing Wave", [3] = "Bash",
            [4] = "Dash", [5] = "Lightning Bolt", [6] = "Healing Wave" },
        items = { [101] = "Healing Potion", [102] = "Test Trinket", [103] = "Other Trinket" },
        counts = { actions = 0, macros = 0, names = 0, buttons = 0 }, now = 0,
    }
    local env = setmetatable({}, { __index = _G })
    env._G = env
    f.env = env
    env.wipe = function(t) for key in pairs(t) do t[key] = nil end end
    env.GetActionInfo = function(slot)
        f.counts.actions = f.counts.actions + 1
        local a = f.actions[slot]
        if a then return a[1], a[2] end
    end
    env.GetSpellInfo = function(id)
        f.counts.names = f.counts.names + 1
        return f.spells[id]
    end
    env.GetMacroInfo = function(id)
        f.counts.macros = f.counts.macros + 1
        local m = f.macros[id]
        if m then
            if f.legacyBodies then return m.name, 1, nil, nil, m.body end
            return m.name, 1, m.body
        end
    end
    env.GetMacroSpell = function(id)
        local m = f.macros[id]
        if not m then return nil end
        if f.legacySpellAPI then return f.spells[m.spell], nil, m.spell end
        return m.spell
    end
    env.GetSpellTexture = function(id) return id end
    env.GetActionTexture = function(slot) return f.actions[slot] and f.actions[slot].texture end
    env.HasAction = function(slot) return f.actions[slot] ~= nil end
    env.GetBindingKey = function(binding) return f.bindings[binding] end
    env.GetItemInfo = function(id) return f.items[id] end
    env.GetInventoryItemID = function(_, slot) return f.inventory[slot] end
    env.C_Timer = { After = function(delay, callback)
        f.timers[#f.timers + 1] = { due = f.now + delay, callback = callback }
    end }
    env.LibStub = function(name)
        if name == "AceLocale-3.0" then return { GetLocale = function() return {} end } end
    end
    local addon = {
        modules = {}, playerClass = "DRUID", iconProviders = {},
        Constants = { CLASS = { DRUID = "DRUID" } },
        db = { profile = { icons = { showKeybindText = "all" } } },
        Utils = { LogInfo = function() end, LogDebug = function() end, GetLibCustomGlow = function() end },
        Database = { IsRowSettingEnabled = function(_, setting, row)
            return setting == "all" or (setting == "primary" and row == 1)
        end },
    }
    function addon:RegisterModule(name, module) self.modules[name] = module end
    function addon:GetModule(name) return self.modules[name] end
    local handlers = {}
    addon.Events = {
        RegisterEvent = function(_, owner, event, callback) handlers[event] = { owner, callback } end,
        RegisterAddonEvent = function() end, RegisterCLEU = function() end,
    }
    for _, path in ipairs({ "Core/Keybinds.lua", "Modules/CooldownIcons.lua" }) do
        local chunk = assert(loadfile(path))
        setfenv(chunk, env)("VeevHUD", addon)
    end
    f.addon = addon
    f.keys = addon.Keybinds
    f.icons = addon.modules.CooldownIcons
    f.icons:Initialize()

    function f:fire(event, ...)
        local h = assert(handlers[event], "event not registered: " .. event)
        h[2](h[1], event, ...)
    end
    function f:advance(elapsed)
        self.now = self.now + elapsed
        local pending = self.timers
        self.timers = {}
        for _, timer in ipairs(pending) do
            if timer.due <= self.now then timer.callback()
            else self.timers[#self.timers + 1] = timer end
        end
    end
    function f:button(name, slot, key)
        local button = { GetName = function() return name end }
        -- Exercise fallback action attributes as well as plain .action below.
        button.GetAttribute = function(_, attribute)
            assert(attribute == "action")
            self.counts.buttons = self.counts.buttons + 1
            return slot
        end
        self.env[name] = button
        if key then self.bindings["CLICK " .. name .. ":LeftButton"] = key end
        return button
    end
    function f:showSpells(ids)
        local icons = {}
        for _, id in ipairs(ids) do
            local label = { Hide = function(t) t.visible = false end,
                Show = function(t) t.visible = true end, SetText = function(t, value) t.value = value end }
            icons[#icons + 1] = { spellID = id, keybindText = label, rowIndex = 1,
                IsShown = function() return true end }
        end
        self.icons.rows = { { icons = icons } }
        return icons
    end
    return f
end

local total = 0
local function equal(actual, expected)
    assert(actual == expected, "expected " .. tostring(expected) .. ", got " .. tostring(actual))
end
local function test(name, callback)
    local ok, err = pcall(callback)
    assert(ok, name .. ": " .. tostring(err))
    total = total + 1
    print("PASS " .. name)
end

test("default bar bindings and spell ranks", function()
    local f = fixture()
    f.actions[1] = { "spell", 6 }
    f.actions[49] = { "spell", 3 }
    f.bindings.ACTIONBUTTON1 = "SHIFT-X"
    f.bindings.MULTIACTIONBAR2BUTTON1 = "CTRL-B"
    equal(f.keys:GetKeybindForSpell(1), "SX")
    equal(f.keys:GetKeybindForSpell(3), "CB")
end)

test("direct macro beats focus macro and rank names match", function()
    local f = fixture()
    f.actions[1], f.actions[2] = { "macro", 1 }, { "macro", 2 }
    f.macros[1] = { name = "Focus", body = "/cast [@focus] Healing Wave" }
    f.macros[2] = { name = "Heal", body = "/cast [@mouseover,help][help] Healing Wave" }
    f.bindings.ACTIONBUTTON1, f.bindings.ACTIONBUTTON2 = "1", "2"
    equal(f.keys:GetKeybindForSpell(6), "2")
end)

test("castsequence conditions and tooltip scoring", function()
    local f = fixture()
    f.actions[1], f.actions[2] = { "macro", 1 }, { "macro", 2 }
    f.macros[1] = { body = "/castsequence reset=120 Healing Wave, Lightning Bolt" }
    f.macros[2] = { body = "#showtooltip Healing Wave\n/castsequence [combat] reset=120 Healing Wave, Lightning Bolt" }
    f.bindings.ACTIONBUTTON1, f.bindings.ACTIONBUTTON2 = "1", "2"
    equal(f.keys:GetKeybindForSpell(1), "2")
    equal(f.keys:GetKeybindForSpell(5), "1")
end)

test("tooltip alone and unrelated macro icons cannot bind a spell", function()
    local f = fixture()
    f.actions[1] = { "macro", 1, texture = 3 }
    f.macros[1] = { body = "#showtooltip Bash\n/cast Dash", spell = 3 }
    f.bindings.ACTIONBUTTON1 = "1"
    equal(f.keys:GetKeybindForSpell(3), nil)
    equal(f.keys:GetKeybindForSpell(4), "1")
end)

test("spell name boundaries reject partial words", function()
    local f = fixture()
    f.actions[1] = { "macro", 1 }
    f.macros[1] = { body = "/cast Healing Wavelet" }
    f.bindings.ACTIONBUTTON1 = "1"
    equal(f.keys:GetKeybindForSpell(1), nil)
end)

test("macro name bonus and modifier preference preserved", function()
    local f = fixture()
    f.actions[1], f.actions[2] = { "macro", 1 }, { "macro", 2 }
    f.macros[1] = { name = "Bash", body = "/cast Bash" }
    f.macros[2] = { name = "Other", body = "/cast Bash" }
    f.bindings.ACTIONBUTTON1, f.bindings.ACTIONBUTTON2 = "1", "2"
    equal(f.keys:GetKeybindForSpell(3), "1")
    f.bindings.ACTIONBUTTON1 = "SHIFT-1"
    f.keys:ClearCache()
    equal(f.keys:GetKeybindForSpell(3), "2")
end)

test("paged Bartender button outranks a hidden slot fallback", function()
    local f = fixture()
    f.env.Bartender4 = {}
    f.actions[1], f.actions[73] = { "spell", 3 }, { "spell", 3 }
    f.bindings.ACTIONBUTTON1 = "A"
    f:button("BT4Button1", 73, "B")
    equal(f.keys:GetKeybindForSpell(3), "B")
end)

test("ElvUI custom page mapping and Dominos bindings", function()
    local f = fixture()
    f.env.ElvUI = {}
    f.actions[85], f.actions[10] = { "spell", 3 }, { "spell", 4 }
    f:button("ElvUI_Bar1Button1", 85, "F")
    f:button("DominosActionButton10", 10, "G")
    equal(f.keys:GetKeybindForSpell(3), "F")
    equal(f.keys:GetKeybindForSpell(4), "G")
end)

test("Bartender extra slots and keyBoundTarget fallback", function()
    local f = fixture()
    f.env.Bartender4 = {}
    f.actions[180] = { "spell", 3 }
    f.env.BT4Button180 = { action = 180, config = { keyBoundTarget = "CUSTOM" },
        GetName = function() return "BT4Button180" end }
    f.bindings.CUSTOM = "ALT-F"
    equal(f.keys:GetKeybindForSpell(3), "AF")
    equal(f.counts.actions, 180)
end)

test("first successful button match retains priority", function()
    local f = fixture()
    f.actions[1] = { "spell", 3 }
    f:button("BT4Button1", 1) -- no binding, keep looking
    f:button("BT4Button2", 1, "X")
    f:button("DominosActionButton1", 1, "Y")
    equal(f.keys:GetKeybindForSpell(3), "X")
end)

for _, body in ipairs({ "/use item:101", "/use 101", "/use [combat] Healing Potion",
    "/castsequence reset=120 101, 102" }) do
    test("consumable macro: " .. body, function()
        local f = fixture()
        f.actions[1] = { "macro", 1 }
        f.macros[1] = { body = body }
        f.bindings.ACTIONBUTTON1 = "CTRL-H"
        equal(f.keys:GetKeybindForItem(101), "CH")
    end)
end

test("direct item and equipped trinket swap", function()
    local f = fixture()
    f.actions[1], f.actions[2] = { "item", "102" }, { "item", 103 }
    f.bindings.ACTIONBUTTON1, f.bindings.ACTIONBUTTON2 = "1", "2"
    f.inventory[13] = 102
    equal(f.keys:GetKeybindForItem(102), "1")
    equal(f.keys:GetKeybindForInventorySlot(13), "1")
    f.inventory[13] = 103
    equal(f.keys:GetKeybindForInventorySlot(13), "2")
end)

for _, body in ipairs({ "/use 13", "/use [combat] 13", "/castsequence reset=120 13, 14" }) do
    test("inventory macro: " .. body, function()
        local f = fixture()
        f.actions[1] = { "macro", 1 }
        f.macros[1] = { body = body }
        f.bindings.ACTIONBUTTON1 = "R"
        equal(f.keys:GetKeybindForInventorySlot(13), "R")
    end)
end

test("dedicated trinket bindings", function()
    local f = fixture()
    f.bindings.USETRINKET1, f.bindings.USETRINKET2 = "Q", "SHIFT-Q"
    equal(f.keys:GetKeybindForInventorySlot(13), "Q")
    equal(f.keys:GetKeybindForInventorySlot(14), "SQ")
end)

for _, legacy in ipairs({ false, true }) do
    test("unloaded macro remains retryable, legacy=" .. tostring(legacy), function()
        local f = fixture()
        f.legacyBodies, f.legacySpellAPI = legacy, legacy
        f.actions[1] = { "macro", 1 }
        f.macros[1] = { name = "Bash", spell = 3 }
        f.bindings.ACTIONBUTTON1 = "B"
        equal(f.keys:GetKeybindForSpell(3), nil)
        equal(f.keys:GetKeybindForItem(101), nil)
        equal(f.keys:GetKeybindForInventorySlot(13), nil)
        f.macros[1].body = "/cast Bash\n/use 101\n/use 13"
        equal(f.keys:GetKeybindForSpell(3), "B")
        equal(f.keys:GetKeybindForItem(101), "B")
        equal(f.keys:GetKeybindForInventorySlot(13), "B")
    end)
end

test("event burst does one refresh after bar state settles", function()
    local f = fixture()
    f.actions[1] = { "spell", 3 }
    f.bindings.ACTIONBUTTON1 = "A"
    local icons = f:showSpells({ 3 })
    local refreshes = 0
    local update = f.icons.UpdateAllKeybindText
    f.icons.UpdateAllKeybindText = function(self) refreshes = refreshes + 1; update(self) end
    for _ = 1, 12 do
        f:fire("ACTIONBAR_SLOT_CHANGED", 1)
        f:fire("UPDATE_BINDINGS")
        f:fire("UPDATE_MACROS")
    end
    equal(#f.timers, 1)
    equal(f.counts.actions, 12) -- cheap identity check per slot notification
    f.bindings.ACTIONBUTTON1 = "B"
    f:advance(0.1)
    equal(refreshes, 1)
    equal(icons[1].keybindText.value, "B")
    equal(#f.timers, 0)
    -- Continuous events cannot postpone refreshes indefinitely.
    for _ = 1, 3 do f:fire("UPDATE_BINDINGS"); f:advance(0.1) end
    equal(refreshes, 4)
end)

test("bonus bar changes refresh cached button actions and bindings", function()
    local f = fixture()
    f.actions[1], f.actions[73] = { "spell", 3 }, { "spell", 4 }
    local button = f:button("BT4Button1", 1, "B")
    f:showSpells({ 3, 4 })
    equal(f.keys:GetKeybindForSpell(3), "B")
    equal(f.keys:GetKeybindForSpell(4), nil)
    button.action = 73
    f.bindings["CLICK BT4Button1:LeftButton"] = "C"
    f:fire("UPDATE_BONUS_ACTIONBAR")
    f:fire("ACTIONBAR_PAGE_CHANGED")
    f:advance(0.1)
    equal(f.keys:GetKeybindForSpell(3), nil)
    equal(f.keys:GetKeybindForSpell(4), "C")
end)

test("macro edits and replaced action slots invalidate scan inputs", function()
    local f = fixture()
    f.actions[1] = { "macro", 1 }
    f.macros[1] = { body = "/cast Bash" }
    f.bindings.ACTIONBUTTON1 = "B"
    f:showSpells({ 3, 4 })
    equal(f.keys:GetKeybindForSpell(3), "B")
    f.macros[1].body = "/cast Dash"
    f:fire("UPDATE_MACROS")
    f:advance(0.1)
    equal(f.keys:GetKeybindForSpell(3), nil)
    equal(f.keys:GetKeybindForSpell(4), "B")
    f.actions[1] = { "spell", 3 }
    f:fire("ACTIONBAR_SLOT_CHANGED", 1)
    f:advance(0.1)
    equal(f.keys:GetKeybindForSpell(3), "B")
    equal(f.keys:GetKeybindForSpell(4), nil)
end)

test("disabled keybind text does no action or macro scans", function()
    local f = fixture()
    f.actions[1] = { "spell", 3 }
    f.bindings.ACTIONBUTTON1 = "B"
    local icons = f:showSpells({ 3 })
    f.addon.db.profile.icons.showKeybindText = "none"
    f.icons:UpdateAllKeybindText()
    for _ = 1, 12 do f:fire("ACTIONBAR_SLOT_CHANGED", 1) end
    f:advance(0.1)
    equal(f.counts.actions, 0)
    equal(f.counts.macros, 0)
    equal(icons[1].keybindText.visible, false)
    f.addon.db.profile.icons.showKeybindText = "all"
    f.icons:UpdateAllKeybindText()
    equal(icons[1].keybindText.value, "B")
end)

test("24 icons share one bar scan, macro read and button traversal", function()
    local f = fixture()
    local ids = {}
    for id = 1, 24 do
        ids[id] = id
        f.spells[id] = "Ability " .. id
        f.actions[id] = { "spell", id }
        f.actions[id + 24] = { "macro", id }
        f.macros[id] = { body = "/cast Ability " .. id }
        f:button("ActionButton" .. id, id) -- default bindings lack CLICK keys
        f.bindings["ACTIONBUTTON" .. ((id - 1) % 12 + 1)] = tostring(id)
    end
    f:showSpells(ids)
    for _ = 1, 12 do f:fire("ACTIONBAR_SLOT_CHANGED", 1) end
    f:advance(0.1)
    equal(f.counts.actions, 131) -- 12 event checks plus the other 119 slots
    equal(f.counts.macros, 24)
    equal(f.counts.names, 24)
    equal(f.counts.buttons, 24)
    local actions, macros, buttons = f.counts.actions, f.counts.macros, f.counts.buttons
    f.icons:UpdateAllKeybindText()
    equal(f.counts.actions, actions)
    equal(f.counts.macros, macros)
    equal(f.counts.buttons, buttons)
end)

test("unchanged slot notifications schedule no work after warming the cache", function()
    local f = fixture()
    f.actions[1] = { "macro", 1 }
    f.macros[1] = { body = "/cast Bash" }
    f.bindings.ACTIONBUTTON1 = "B"
    f:showSpells({ 3 })
    f.icons:UpdateAllKeybindText()
    local actions, macros, names = f.counts.actions, f.counts.macros, f.counts.names
    f.icons.UpdateAllKeybindText = function() error("unchanged event refreshed icons") end
    for _ = 1, 1000 do
        f:fire("ACTIONBAR_SLOT_CHANGED", 1)
        f:advance(0.1)
    end
    equal(#f.timers, 0)
    equal(f.counts.actions - actions, 1000)
    equal(f.counts.macros, macros)
    equal(f.counts.names, names)
    equal(f.keys:GetKeybindForSpell(3), "B")
end)

test("unchanged broad notifications never recompute keys", function()
    local f = fixture()
    f.actions[1] = { "macro", 1 }
    f.macros[1] = { body = "/cast Bash" }
    f.bindings.ACTIONBUTTON1 = "B"
    f:showSpells({ 3 })
    f.icons:UpdateAllKeybindText()
    local names = f.counts.names
    f.icons.UpdateAllKeybindText = function() error("unchanged inputs recomputed keys") end
    for _, event in ipairs({ "UPDATE_MACROS", "ACTIONBAR_SLOT_CHANGED", "ACTIONBAR_PAGE_CHANGED",
        "UPDATE_BONUS_ACTIONBAR", "ACTIONBAR_SHOWGRID", "ACTIONBAR_HIDEGRID" }) do
        for _ = 1, 12 do f:fire(event, 0) end
        equal(#f.timers, 1)
        f:advance(0.1)
        equal(#f.timers, 0)
        equal(f.keys:GetKeybindForSpell(3), "B")
    end
    equal(f.counts.names, names)
end)

test("real slot moves retain unrelated macro and spell caches", function()
    local f = fixture()
    f.actions[1], f.actions[2] = { "spell", 3 }, { "macro", 1 }
    f.macros[1] = { body = "/cast Dash" }
    f.bindings.ACTIONBUTTON1, f.bindings.ACTIONBUTTON2, f.bindings.ACTIONBUTTON3 = "B", "D", "F"
    f:showSpells({ 3, 4 })
    f.icons:UpdateAllKeybindText()
    local actions, macros, names = f.counts.actions, f.counts.macros, f.counts.names
    f.actions[1], f.actions[3] = nil, { "spell", 3 }
    f:fire("ACTIONBAR_SLOT_CHANGED", 1)
    f:fire("ACTIONBAR_SLOT_CHANGED", 3)
    f:advance(0.1)
    equal(f.keys:GetKeybindForSpell(3), "F")
    equal(f.keys:GetKeybindForSpell(4), "D")
    equal(f.counts.actions - actions, 2)
    equal(f.counts.macros, macros)
    equal(f.counts.names, names)
end)

test("bindings invalidate results but retain actions and parsed macros", function()
    local f = fixture()
    f.actions[1] = { "macro", 1 }
    f.macros[1] = { body = "/cast Bash" }
    f.bindings.ACTIONBUTTON1 = "B"
    f:showSpells({ 3 })
    f.icons:UpdateAllKeybindText()
    local actions, macros = f.counts.actions, f.counts.macros
    f.bindings.ACTIONBUTTON1 = "C"
    f:fire("UPDATE_BINDINGS")
    f:advance(0.1)
    equal(f.keys:GetKeybindForSpell(3), "C")
    equal(f.counts.actions, actions)
    equal(f.counts.macros, macros)
end)

test("slot zero detects replacements while retaining macro data", function()
    local f = fixture()
    f.actions[1] = { "macro", 1 }
    f.macros[1] = { body = "/cast Bash" }
    f.bindings.ACTIONBUTTON1, f.bindings.ACTIONBUTTON2 = "B", "D"
    f:showSpells({ 3 })
    f.icons:UpdateAllKeybindText()
    local macros = f.counts.macros
    f.actions[1], f.actions[2] = nil, { "macro", 1 }
    f:fire("ACTIONBAR_SLOT_CHANGED", 0)
    f:advance(0.1)
    equal(f.keys:GetKeybindForSpell(3), "D")
    equal(f.counts.macros, macros)
end)

test("ElvUI paging updates bindstring fallback without CLICK bindings", function()
    local f = fixture()
    f.env.ElvUI = {}
    f.actions[85] = { "spell", 3 }
    f:button("ElvUI_Bar1Button1", 1)
    local button = f:button("ElvUI_Bar8Button1", 1)
    button.bindstring = "ELVTEST"
    f.bindings.ELVTEST = "F"
    f:showSpells({ 3 })
    equal(f.keys:GetKeybindForSpell(3), nil)
    button.action = 85
    f:fire("ACTIONBAR_PAGE_CHANGED")
    f:advance(0.1)
    equal(f.keys:GetKeybindForSpell(3), "F")
end)

for _, slot in ipairs({ 0, 1 }) do
    test("unchanged slot retries newly loaded macro data, slot=" .. slot, function()
        local f = fixture()
        f.actions[1] = { "macro", 1 }
        f.macros[1] = { spell = 3 }
        f.bindings.ACTIONBUTTON1 = "B"
        local icons = f:showSpells({ 3 })
        f.icons:UpdateAllKeybindText()
        equal(icons[1].keybindText.visible, false)
        f.macros[1].body = "/cast Bash"
        f:fire("ACTIONBAR_SLOT_CHANGED", slot)
        f:advance(0.1)
        equal(icons[1].keybindText.value, "B")
    end)
end

print(string.format("All %d keybind tests passed.", total))
