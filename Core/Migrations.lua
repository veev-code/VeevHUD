--[[
    VeevHUD - Migration System

    Consolidated, versioned migration system. Each migration is a numbered
    version with optional data logic and/or popup notification.

    How it works:
      - db.global.dataVersion tracks the last completed migration version (popups).
      - db.profile._dataVersion tracks per-profile data migration progress, so
        each character's profile gets migrated even if another character logged
        in first and bumped the global version.
      - On first encounter (dataVersion == nil), ALL users (new and existing)
        start at CURRENT_VERSION — legacy migrations are skipped.
      - Future migrations are added as sequential version entries.
      - Data migrations (run) execute per-profile. Popups show once per account.

    Adding a new migration:
      1. Bump CURRENT_VERSION
      2. Add an entry to the migrations table:

         [5] = {
             -- Optional: data migration (always runs, even if popup is skipped)
             run = function(db)
                 -- modify db.profile, db.global, etc.
             end,
             -- Optional: conditional check for the popup
             -- Omit to always show. Return false to skip popup silently.
             check = function(db)
                 return shouldShow, extraData
             end,
             -- Optional: popup notification
             popup = {
                 title = "What Changed",
                 message = "Static explanation...",
                 -- Or dynamic: getMessage = function(extraData) return "..." end,
                 -- Optional: getExtraInfo = function(extraData) return "..." end,
                 buttons = {
                     { text = "Open Settings", action = function(extraData) ... end },
                     { text = "Got It" },
                 },
             },
         },
]]

local ADDON_NAME, addon = ...
local L = LibStub("AceLocale-3.0"):GetLocale("VeevHUD")

addon.Migrations = {}
local Migrations = addon.Migrations

-------------------------------------------------------------------------------
-- Version Registry
-------------------------------------------------------------------------------

-- Bump this when adding new migrations.
-- Versions 1-4 are legacy (pre-dataVersion system). All users start at
-- CURRENT_VERSION on first encounter, so legacy versions never run.
local CURRENT_VERSION = 11

-- Migration definitions, keyed by version number.
-- Versions 1-4 (legacy) are intentionally omitted — they corresponded to:
--   v1: Aura Tracker rename popup
--   v2: UI scale compensation popup
--   v3: Buff Reminders feature popup + per-spec data migration
--   v4: Trinket Tracking feature popup
--
-- Future migrations start at version 5+.
local migrations = {
    -- v5: Auxiliary Row + Totem Element Slots
    -- Converts standalone Totem Bar into icon row slots within a new 4th row.
    [5] = {
        run = function(db)
            local profile = db.profile
            if not profile then return end

            -- 1. Carry a customized totem bar icon size into the new Auxiliary
            -- row. NOTE: rows[4] itself always exists by the time migrations
            -- run — AceDB copyDefaults backfills integer keys at profile load,
            -- so the old "#rows == 3 then create rows[4]" structural check
            -- never fired and silently dropped this carry-over. Structural
            -- "table has N entries" checks are invalid post-defaults-merge.
            if profile.totemBar and profile.totemBar.iconSize
                and profile.rows and profile.rows[4] then
                profile.rows[4].iconSize = profile.totemBar.iconSize
            end

            -- 2. Replace "totemBar" with "auxiliaryRow" in layout.elementOrder
            if profile.layout and profile.layout.elementOrder then
                for i, key in ipairs(profile.layout.elementOrder) do
                    if key == "totemBar" then
                        profile.layout.elementOrder[i] = "auxiliaryRow"
                        break
                    end
                end
            end

            -- 3. Copy totemBar gap to auxiliaryRow gap
            if profile.layout and profile.layout.gaps then
                if profile.layout.gaps.totemBar then
                    profile.layout.gaps.auxiliaryRow = profile.layout.gaps.totemBar
                    profile.layout.gaps.totemBar = nil
                end
            end

            -- 4. If user had totemBar disabled, disable all 4 totem sentinels
            -- Only shaman profiles have totemBar.enabled explicitly set to false
            -- (AceDB defaults it to true, so non-shamans never match)
            if profile.totemBar and profile.totemBar.enabled == false then
                if profile.spellConfig then
                    for specKey, specCfg in pairs(profile.spellConfig) do
                        if type(specCfg) == "table" then
                            specCfg[9999901] = specCfg[9999901] or {}
                            specCfg[9999901].enabled = false
                            specCfg[9999902] = specCfg[9999902] or {}
                            specCfg[9999902].enabled = false
                            specCfg[9999903] = specCfg[9999903] or {}
                            specCfg[9999903].enabled = false
                            specCfg[9999904] = specCfg[9999904] or {}
                            specCfg[9999904].enabled = false
                        end
                    end
                end
            end

            -- 5. Clean up stale legacy migration tracking (replaced by dataVersion)
            if db.global and db.global.migrationsShown then
                db.global.migrationsShown = nil
            end
        end,
        popup = {
            title = L["New: Auxiliary Row"],
            message = L["A new 4th icon row — the Auxiliary Row — is now available. Use it to separate spells you want visually distinct from your main rows, like tracking totems, trinkets, or niche abilities in their own group.\n\nDrag spells into it via Spell Configuration (/vh spells). By default it sits above the Health Bar, but you can reposition it in the Layout tab. It has its own icon size and aspect ratio settings under Ability Rows.\n\nFor Shamans, totem element slots now live here instead of the old standalone Totem Bar. Warriors, Druids, and Paladins get a stance/form/aura indicator showing your current active state.\n\nThe row collapses automatically when empty."],
            buttons = {
                { text = L["Got It"] },
            },
        },
    },

    -- v6: Cooldown Pulse feature announcement
    [6] = {
        popup = {
            title = L["New: Cooldown Pulse"],
            message = L["Cooldown Pulse is a new feature — inspired by addons like Doom_CooldownPulse — that flashes a large ability icon in the center of your screen when it comes off cooldown.\n\nYou can choose which rows trigger pulses (default: all rows), adjust the icon size, opacity, and animation style — or disable it entirely.\n\nConfigure it in the new Cooldown Pulse tab."],
            buttons = {
                { text = L["Open Settings"], action = function()
                    C_Timer.After(0.1, function()
                        if addon.Options then
                            addon.Options:Open()
                            local AceConfigDialog = LibStub and LibStub("AceConfigDialog-3.0", true)
                            if AceConfigDialog then
                                AceConfigDialog:SelectGroup(ADDON_NAME, "cooldownPulse")
                            end
                        end
                    end)
                end },
                { text = L["Got It"] },
            },
        },
    },

    -- v8: Sound Notifications feature announcement
    [8] = {
        popup = {
            title = L["New: Sound Notifications"],
            message = L["VeevHUD can now play sounds for combat events. All sounds default to silent — configure the ones you want.\n\nSupported on: proc activation (Aura Tracker), ability ready (Spell Config > Ready Glow Sound), and missing buff alerts (Buff Reminders). Each supports per-spell overrides.\n\nSounds come from LibSharedMedia (WeakAuras, SharedMedia packs, etc.). You can also register WoW Sound Kit IDs in General > Sound."],
            buttons = {
                { text = L["Open Settings"], action = function()
                    C_Timer.After(0.1, function()
                        if addon.Options then
                            addon.Options:Open()
                        end
                    end)
                end },
                { text = L["Got It"] },
            },
        },
    },

    -- v9: Consumable Tracking feature announcement
    [9] = {
        popup = {
            title = L["New: Consumable Tracking"],
            message = L["You can now track combat consumables on your HUD — potions, runes, sappers, and more.\n\nOpen Settings > Spell Config > Consumables tab, then select items from the Potions or Other Consumables dropdowns. Each icon shows the item cooldown, buff duration (if applicable), and your current bag count.\n\nOnce added, consumables appear in the Spell Configuration window where you can drag them between rows or reorder them alongside your abilities."],
            buttons = {
                { text = L["Open Settings"], action = function()
                    C_Timer.After(0.1, function()
                        if addon.Options then
                            addon.Options:Open()
                            local AceConfigDialog = LibStub and LibStub("AceConfigDialog-3.0", true)
                            if AceConfigDialog then
                                AceConfigDialog:SelectGroup(ADDON_NAME, "spells", "consumablesTab")
                            end
                        end
                    end)
                end },
                { text = L["Got It"] },
            },
        },
    },

    -- v7: Default icon clutter reduction across all classes
    [7] = {
        popup = {
            title = L["Cleaner Default Icons"],
            message = L["Default icon setups have been streamlined across all classes to reduce clutter out of the box.\n\nSituational and niche abilities (melee attacks for hunters, creature-type-specific spells, threat drops, etc.) are now hidden by default. Spammable filler abilities with no meaningful cooldown are also excluded.\n\nAll hidden spells can be re-enabled at any time via Spell Configuration — just drag them into the row you want."],
            buttons = {
                { text = L["Spell Configuration"], action = function()
                    C_Timer.After(0.1, function()
                        if addon.SpellsOptions then
                            addon.SpellsOptions:Open()
                        end
                    end)
                end },
                { text = L["Got It"] },
            },
        },
    },

    -- v11: SoD Fel Armor joined the Warlock armor buff group in LibSpellDB.
    -- Its old standalone Buff Reminder was keyed by its own spellID; the
    -- group's reminder is keyed by the group representative (Demon Skin), so
    -- standalone settings would be silently orphaned. Carry them over.
    -- Hardcoded IDs: a one-time key move has no generic LibSpellDB query.
    [11] = {
        run = function(db)
            local OLD_KEY = 403619   -- SoD Fel Armor (old standalone reminder)
            local GROUP_KEY = 687    -- WARLOCK_ARMOR representative (Demon Skin)
            local profile = db.profile
            if not profile then return end

            -- Only explicitly saved entries are moved. Whether a default
            -- (untouched) Fel Armor reminder was on can't be inferred safely here:
            -- the profile is shared across characters and data migrations may
            -- re-run, so the release notes cover that case instead.
            local spellConfig = profile.buffReminders and profile.buffReminders.spellConfig
            local soundConfig = profile.buffReminderSoundConfig
            local specKeys = {}
            for specKey in pairs(spellConfig or {}) do specKeys[specKey] = true end
            for specKey in pairs(soundConfig or {}) do specKeys[specKey] = true end

            for specKey in pairs(specKeys) do
                local specConfig = spellConfig and spellConfig[specKey]
                local old = specConfig and specConfig[OLD_KEY]
                local oldDisabled = type(old) == "table" and old.enabled == false

                if type(old) == "table" then
                    local group = specConfig[GROUP_KEY]
                    -- Fel Armor's reminder was kept on while the group's was off
                    -- (or untouched): Fel Armor's settings become the group's.
                    -- A disabled Fel Armor reminder is simply dropped.
                    if not oldDisabled and (group == nil or group.enabled == false) then
                        local merged = {}
                        for k, v in pairs(old) do merged[k] = v end
                        merged.enabled = nil  -- back to the default (on)
                        if group and group.priority ~= nil then merged.priority = group.priority end
                        specConfig[GROUP_KEY] = next(merged) and merged or nil
                    end
                    specConfig[OLD_KEY] = nil
                end

                -- A sound chosen for a Fel Armor reminder that was on moves to the
                -- group when the group has none; otherwise it is dropped.
                local specSounds = soundConfig and soundConfig[specKey]
                if specSounds and specSounds[OLD_KEY] ~= nil then
                    if not oldDisabled and specSounds[GROUP_KEY] == nil then
                        specSounds[GROUP_KEY] = specSounds[OLD_KEY]
                    end
                    specSounds[OLD_KEY] = nil
                end
            end
        end,
    },

    -- v10: Aura Tracker bar display mode
    [10] = {
        popup = {
            title = L["New: Aura Tracker Bars"],
            message = L["Aura Tracker auras can now be shown as status bars instead of icons — each with the aura name, a smooth depleting timer, and the remaining time, stacked together just beneath the Aura Tracker's icons.\n\nFlip any aura between Icon and Bar using the new Display dropdown in the Class Procs, External Buffs, and Custom Auras tabs. Bars are colored automatically from the spell's icon, with a per-aura color override if you want something different.\n\nFine-tune bar width, height, spacing, and text under Aura Tracker > Settings > Bars."],
            buttons = {
                { text = L["Open Settings"], action = function()
                    C_Timer.After(0.1, function()
                        if addon.Options then
                            addon.Options:Open()
                            local AceConfigDialog = LibStub and LibStub("AceConfigDialog-3.0", true)
                            if AceConfigDialog then
                                AceConfigDialog:SelectGroup(ADDON_NAME, "procs", "settings")
                            end
                        end
                    end)
                end },
                { text = L["Got It"] },
            },
        },
    },
}

-------------------------------------------------------------------------------
-- Initialization (called from Database:Initialize after AceDB:New)
-------------------------------------------------------------------------------

function Migrations:Initialize()
    local db = addon.db
    if not db or not db.global then return end

    if db.global.dataVersion == nil then
        -- First time on the versioned system (both new and existing users).
        -- All migrations 1-CURRENT_VERSION are legacy — skip them all.
        db.global.dataVersion = CURRENT_VERSION
    end

    -- Per-profile migration tracking: ensures each character's profile gets
    -- migrated even if a different character logged in first and bumped the
    -- global dataVersion. A profile seen for the first time is seeded by
    -- inspecting its RAW SavedVariables: an empty raw profile is genuinely
    -- new (nothing to migrate → CURRENT), while one with stored deviations
    -- predates versioning and must run all data migrations (they are
    -- idempotent by convention). Seeding from the GLOBAL version here was
    -- wrong — a dormant profile silently skipped every migration another
    -- character had already bumped the global version past.
    if db.profile._dataVersion == nil then
        local profileKey = db:GetCurrentProfile()
        local rawProfile = db.sv and db.sv.profiles and db.sv.profiles[profileKey]
        if rawProfile and next(rawProfile) ~= nil then
            db.profile._dataVersion = 0
        else
            db.profile._dataVersion = CURRENT_VERSION
        end
    end

    self.pendingPopups = {}
end

-------------------------------------------------------------------------------
-- Run Pending Migrations (called from Core:OnPlayerLogin)
-------------------------------------------------------------------------------

function Migrations:Run()
    local db = addon.db
    if not db or not db.global then return end

    -- Determine which migrations this profile still needs.
    -- Profile version may lag behind global version if a different character
    -- logged in first and bumped the global version.
    local profileVersion = db.profile._dataVersion or db.global.dataVersion
    local globalVersion = db.global.dataVersion
    local startVersion = math.min(profileVersion, globalVersion)

    if startVersion >= CURRENT_VERSION then return end

    -- Run all migrations above the lowest pending version.
    -- A failed migration stops the version bump at its predecessor so it is
    -- retried next login instead of being silently marked complete.
    local completedVersion = startVersion
    local anyFailure = false
    for v = startVersion + 1, CURRENT_VERSION do
        local migration = migrations[v]
        if migration then
            -- Data migration: runs per-profile (idempotent checks inside)
            if migration.run and v > profileVersion then
                local ok, err = pcall(migration.run, db)
                if not ok then
                    anyFailure = true
                    addon.Utils:LogError("Migration v" .. v .. " failed:", err)
                end
            end

            -- Popup: only show once per account (use global version as gate).
            -- Suppressed for brand-new users who haven't dismissed the welcome
            -- popup yet — but ONLY the popups; data migrations must still run.
            if migration.popup and v > globalVersion and db.global.welcomeShown then
                local shouldShow = true
                local extraData = nil
                if migration.check then
                    shouldShow, extraData = migration.check(db)
                end
                if shouldShow then
                    table.insert(self.pendingPopups, {
                        popup = migration.popup,
                        extraData = extraData,
                    })
                end
            end
        end
        if not anyFailure then
            completedVersion = v
        end
    end

    -- Mark the successfully completed prefix as done
    db.global.dataVersion = math.max(globalVersion, completedVersion)
    db.profile._dataVersion = math.max(profileVersion, completedVersion)

    -- Show queued popups after a delay (same timing as old system)
    if #self.pendingPopups > 0 then
        C_Timer.After(2, function()
            self:ShowNextPopup()
        end)
    end
end


-------------------------------------------------------------------------------
-- Popup Display
-------------------------------------------------------------------------------

function Migrations:ShowNextPopup()
    if #self.pendingPopups == 0 then return end

    local entry = table.remove(self.pendingPopups, 1)
    self:ShowDialog(entry.popup, entry.extraData)
end

function Migrations:CreateDialog()
    if self.dialog then return self.dialog end

    local dialog = CreateFrame("Frame", "VeevHUDMigrationDialog", UIParent, "BasicFrameTemplateWithInset")
    dialog:SetSize(460, 280)
    -- Position ~30% down from top to avoid hiding the HUD
    dialog:SetPoint("CENTER", UIParent, "CENTER", 0, UIParent:GetHeight() * 0.20)
    dialog:SetFrameStrata("DIALOG")
    dialog:SetMovable(true)
    dialog:EnableMouse(true)
    dialog:RegisterForDrag("LeftButton")
    dialog:SetScript("OnDragStart", dialog.StartMoving)
    dialog:SetScript("OnDragStop", dialog.StopMovingOrSizing)
    dialog:Hide()

    -- Title
    local title = dialog:CreateFontString(nil, "OVERLAY", "GameFontHighlightLarge")
    title:SetPoint("TOP", 0, -6)
    dialog.titleText = title

    -- Message
    local message = dialog:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    message:SetPoint("TOP", title, "BOTTOM", 0, -12)
    message:SetWidth(420)
    message:SetJustifyH("CENTER")
    message:SetSpacing(2)
    dialog.messageText = message

    -- Extra info (dimmer, below message)
    local extraInfo = dialog:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    extraInfo:SetPoint("TOP", message, "BOTTOM", 0, -8)
    extraInfo:SetWidth(420)
    extraInfo:SetJustifyH("CENTER")
    extraInfo:SetTextColor(0.7, 0.7, 0.7)
    dialog.extraInfoText = extraInfo

    dialog.buttons = {}

    self.dialog = dialog
    return dialog
end

function Migrations:ShowDialog(popup, extraData)
    local dialog = self:CreateDialog()

    -- Title
    dialog.titleText:SetText(L["|cff00ccffVeevHUD|r - %s"]:format(popup.title or L["Update"]))

    -- Message (static or dynamic)
    local message = popup.message or ""
    if popup.getMessage then
        message = popup.getMessage(extraData) or message
    end
    dialog.messageText:SetText(message)

    -- Extra info (optional)
    local extra = ""
    if popup.getExtraInfo then
        extra = popup.getExtraInfo(extraData) or ""
    end
    dialog.extraInfoText:SetText(extra)

    -- Clear old buttons
    for _, btn in ipairs(dialog.buttons) do
        btn:Hide()
        btn:SetParent(nil)
    end
    wipe(dialog.buttons)

    -- Create buttons
    local buttonConfigs = popup.buttons or {{ text = L["OK"] }}
    local numButtons = #buttonConfigs
    local buttonWidth = 160
    local buttonSpacing = 20
    local totalWidth = (buttonWidth * numButtons) + (buttonSpacing * (numButtons - 1))
    local startX = -totalWidth / 2 + buttonWidth / 2

    for i, btnConfig in ipairs(buttonConfigs) do
        local btn = CreateFrame("Button", nil, dialog, "UIPanelButtonTemplate")
        btn:SetSize(buttonWidth, 26)
        btn:SetPoint("BOTTOM", startX + (i - 1) * (buttonWidth + buttonSpacing), 16)
        btn:SetText(btnConfig.text or L["OK"])

        btn:SetScript("OnClick", function()
            if btnConfig.action then
                btnConfig.action(extraData)
            end
            dialog:Hide()
            self:ShowNextPopup()
        end)

        table.insert(dialog.buttons, btn)
    end

    dialog:Show()
end
