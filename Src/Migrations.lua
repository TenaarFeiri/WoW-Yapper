--[[
    Migrations.lua
    Configuration key migrations: copy old key to new key, clear the old one,
    log the change. Each migration runs once per version bump.
]]

local _, YapperTable = ...

local Migrations = {}
YapperTable.Migrations = Migrations

-- Localise Lua globals for performance
local type     = type
local pairs    = pairs
local math_abs = math.abs

-- ---------------------------------------------------------------------------
-- Migration Registry
-- ---------------------------------------------------------------------------

-- Track which migrations have been run to prevent re-migration
local _completedMigrations = {}

-- ---------------------------------------------------------------------------
-- YALLM -> YAS Migration (Version 2.2)
-- ---------------------------------------------------------------------------

--- Migrate YALLM config keys to YAS (rename from "Yapper Adaptive Language
--- Learning Model" to "Yapper Adaptive Spellcheck").
function Migrations:MigrateYALLMToYAS(configTable, configType)
    if not configTable or type(configTable) ~= "table" then return end
    if not configTable.Spellcheck or type(configTable.Spellcheck) ~= "table" then return end
    
    local sc = configTable.Spellcheck
    local migrationKey = "YALLM_TO_YAS_" .. (configType or "UNKNOWN")
    
    -- Skip if already migrated
    if _completedMigrations[migrationKey] then return end
    
    local migrated = false
    local changes = {}
    
    -- Migration map: old key -> new key
    local keyMap = {
        YALLMEnabled    = "YASEnabled",
        YALLMFreqCap    = "YASFreqCap", 
        YALLMBiasCap    = "YASBiasCap",
        YALLMNegBiasCap = "YASNegBiasCap",
        YALLMAutoThreshold = "YASAutoThreshold",
        YALLMAutoCap    = "YASAutoCap",
    }
    
    for oldKey, newKey in pairs(keyMap) do
        if sc[oldKey] ~= nil then
            sc[newKey] = sc[oldKey]
            sc[oldKey] = nil
            migrated = true
            changes[#changes + 1] = oldKey .. " → " .. newKey
        end
    end
    
    if migrated and YapperTable.Utils then
        local changeList = table.concat(changes, ", ")
        YapperTable.Utils:Print("info", "Migrated YALLM config keys to YAS: " .. changeList)
    end
    
    _completedMigrations[migrationKey] = true
end

-- ---------------------------------------------------------------------------
-- Channel Color Overrides -> Channel Color Mode Migration (Version 2.3)
-- ---------------------------------------------------------------------------

--- Migrate ChannelColorOverrides to ChannelColorMode.
--- Converts the old boolean override system to the new mode-based system
--- (custom/master/blizzard). Channels with customized colours default to
--- "custom", while untouched channels default to "blizzard".
function Migrations:MigrateChannelColorMode(configTable, configType)
    if not configTable or type(configTable) ~= "table" then return end
    if not configTable.EditBox or type(configTable.EditBox) ~= "table" then return end

    local eb = configTable.EditBox
    local migrationKey = "CHANNEL_COLOR_MODE_" .. (configType or "UNKNOWN")

    -- Skip if already migrated.
    if _completedMigrations[migrationKey] then return end

    -- In Global Profile mode per-character mode entries are never written
    -- legitimately (SetLocalPath writes global and clears local), so anything
    -- stored in the local table is leftover that must not shadow the global
    -- value; drop it outright.
    if configType == "LOCAL"
        and type(configTable.System) == "table"
        and configTable.System.UseGlobalProfile == true then
        eb.ChannelColorMode = nil
        _completedMigrations[migrationKey] = true
        return
    end

    -- Skip if a populated ChannelColorMode exists. Reads go through rawget:
    -- per-character tables may be empty inheritance proxies saved to disk,
    -- and an inherited populated table is not local data to preserve.
    local storedMode = rawget(eb, "ChannelColorMode")
    if type(storedMode) == "table" and next(storedMode) then
        _completedMigrations[migrationKey] = true
        return
    end

    local oldOverrides = rawget(eb, "ChannelColorOverrides")
    local oldColors = rawget(eb, "ChannelTextColors")
    local migrated = false

    -- Get hardcoded defaults for comparison
    local defaults = YapperTable.Core and YapperTable.Core.GetDefaults and YapperTable.Core:GetDefaults()
    local defColors = defaults and defaults.EditBox and defaults.EditBox.ChannelTextColors

    -- Channel keys to migrate
    local channelKeys = {
        "SAY", "YELL", "PARTY", "WHISPER", "BN_WHISPER",
        "CHANNEL", "CLUB", "INSTANCE_CHAT", "RAID", "RAID_WARNING"
    }

    local newModes = {}

    for _, key in ipairs(channelKeys) do
        local mode = "blizzard" -- default to blizzard for new installations

        -- Old override=true meant "follow master".
        if type(oldOverrides) == "table" and oldOverrides[key] == true then
            mode = "master"
            migrated = true
        -- A stored colour that differs from defaults stays custom. Only a
        -- real colour table counts; empty proxy tables are treated as absent.
        elseif type(oldColors) == "table" and type(oldColors[key]) == "table"
            and type(oldColors[key].r) == "number"
            and type(oldColors[key].g) == "number"
            and type(oldColors[key].b) == "number"
            and defColors and type(defColors[key]) == "table" then
            local userCol = oldColors[key]
            local defCol = defColors[key]
            local diff = math_abs((userCol.r or 0) - (defCol.r or 0)) +
                         math_abs((userCol.g or 0) - (defCol.g or 0)) +
                         math_abs((userCol.b or 0) - (defCol.b or 0))
            if diff > 0.01 then
                mode = "custom"
                migrated = true
            end
        end

        newModes[key] = mode
    end

    -- Persist only with actual legacy evidence (an overrides table or at
    -- least one resolved master/custom mode). With none, leave
    -- ChannelColorMode untouched so metatable inheritance supplies values.
    if type(oldOverrides) == "table" or migrated then
        eb.ChannelColorMode = newModes
    end

    if type(oldOverrides) == "table" then
        eb.ChannelColorOverrides = nil
    end

    if migrated and YapperTable.Utils then
        YapperTable.Utils:Print("Migrated channel colour overrides to new mode system.")
    end

    _completedMigrations[migrationKey] = true
end

-- ---------------------------------------------------------------------------
-- Underline colour/style -> MisspellingColour Migration (Version 2.4)
-- ---------------------------------------------------------------------------

--- Migrate the removed underline-style rendering settings to the single
--- MisspellingColour key. UnderlineColor carries over (alpha forced to 1.0 --
--- it is text colour now); UnderlineStyle and HighlightColor are dropped.
function Migrations:MigrateMisspellingColour(configTable, configType)
    if not configTable or type(configTable) ~= "table" then return end
    if not configTable.Spellcheck or type(configTable.Spellcheck) ~= "table" then return end

    local sc = configTable.Spellcheck
    local migrationKey = "MISSPELLING_COLOUR_" .. (configType or "UNKNOWN")

    -- Skip if already migrated
    if _completedMigrations[migrationKey] then return end

    local migrated = false

    if sc.UnderlineColor ~= nil then
        local c = sc.UnderlineColor
        if type(c) == "table" then
            sc.MisspellingColour = { r = c.r or 1.0, g = c.g or 0.2, b = c.b or 0.2, a = 1.0 }
        end
        sc.UnderlineColor = nil
        migrated = true
    end

    -- Removed with the underline-style rendering; no home in the new schema.
    if sc.UnderlineStyle ~= nil then
        sc.UnderlineStyle = nil
        migrated = true
    end
    if sc.HighlightColor ~= nil then
        sc.HighlightColor = nil
        migrated = true
    end

    if migrated and YapperTable.Utils then
        YapperTable.Utils:Print("info", "Migrated spellcheck underline settings to MisspellingColour.")
    end

    _completedMigrations[migrationKey] = true
end

-- ---------------------------------------------------------------------------
-- API Migration Entry Point
-- ---------------------------------------------------------------------------

--- Run all pending migrations for a given configuration table.
--- @param configTable table The configuration table to migrate (YapperDB or YapperLocalConf)
--- @param configType string "DB" for account-wide, "LOCAL" for per-character
function Migrations:RunMigrations(configTable, configType)
    if not configTable or type(configTable) ~= "table" then return end

    -- Each migration is isolated: a failure in one must not abort the rest of
    -- SavedVariable initialisation, and must be surfaced rather than swallowed.
    local function run(name, fn)
        local ok, err = pcall(fn, self, configTable, configType)
        if not ok and YapperTable.Error then
            YapperTable.Error:PrintError("MIGRATION_FAILED", name, tostring(err))
        end
    end

    run("YALLM_TO_YAS", self.MigrateYALLMToYAS)
    run("CHANNEL_COLOR_MODE", self.MigrateChannelColorMode)
    run("MISSPELLING_COLOUR", self.MigrateMisspellingColour)
end

--- Mark a migration as completed (for external callers)
--- @param migrationKey string Unique identifier for the migration
function Migrations:MarkCompleted(migrationKey)
    _completedMigrations[migrationKey] = true
end

--- Check if a migration has been completed
--- @param migrationKey string Unique identifier for the migration
--- @return boolean
function Migrations:IsCompleted(migrationKey)
    return _completedMigrations[migrationKey] == true
end
