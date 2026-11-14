#!/usr/bin/env lua
-- ---------------------------------------------------------------------------
-- test_minimap_button.lua  --  minimap button Show/Hide addon-name argument
-- Run from the repo root:  lua tools/2.0testsuites/test_minimap_button.lua
--
-- Regression: Interface:ApplyMinimapButtonVisibility passes the addon name
-- to LibDBIcon's Show/Hide. The name arrives via the file's vararg chunk
-- (`local YapperName, YapperTable = ...`); when the chunk discarded it, the
-- name was nil and LibDBIcon silently no-opped, leaving the button stuck in
-- whatever visibility state it already had.
-- ---------------------------------------------------------------------------

local PASS, FAIL, TESTS, FAILURES = "PASS", "FAIL", 0, 0

local function check(label, condition)
    TESTS = TESTS + 1
    if condition then
        print("  [" .. PASS .. "] " .. label)
    else
        FAILURES = FAILURES + 1
        print("  [" .. FAIL .. "] " .. label)
    end
end

-- ===========================================================================
-- Interface hub stub (what Config.lua re-localises at load time)
-- ===========================================================================

local Interface = {}

-- Real implementations for the path helpers GetConfigPath relies on.
Interface.JoinPath = function(path)
    return table.concat(path, ".")
end

Interface.GetPathValue = function(root, path)
    local cursor = root
    for i = 1, #path do
        if type(cursor) ~= "table" then return nil end
        cursor = cursor[path[i]]
    end
    return cursor
end

Interface.SetPathValue = function(root, path, value)
    if type(root) ~= "table" then return end
    local cursor = root
    for i = 1, #path - 1 do
        local key = path[i]
        local child = rawget(cursor, key)
        if type(child) ~= "table" then
            child = {}
            rawset(cursor, key, child)
        end
        cursor = child
    end
    rawset(cursor, path[#path], value)
end

-- The rest are re-localised at load time but unused on this code path.
Interface.NormalizeChatMarkers = function(_, value) return value end
Interface.Clamp01            = function(v) return v end
Interface.TrimString         = function(s) return s end
Interface.PruneUnknown       = function() end
Interface._COLOUR_KEYS       = {}
Interface._FRIENDLY_LABELS   = {}

_G.YapperDB = {}
_G.YapperLocalConf = { FrameSettings = { EnableMinimapButton = false } }

local YapperTable = {
    Interface = Interface,
    Utils = {
        EnsureTable = function(_, t) return type(t) == "table" and t or {} end,
        IsSecret = function() return false end,
    },
    Config = _G.YapperLocalConf,
    Core = nil,
}

local loader, err = loadfile("Src/Interface/Config.lua")
if not loader then
    print("FATAL: " .. tostring(err))
    os.exit(1)
end
loader("Yapper", YapperTable)

-- LibDBIcon stub: records the addon name passed to Show/Hide.
local iconCalls = {}
local dbIcon = {}
function dbIcon:Show(name) iconCalls[#iconCalls + 1] = { method = "Show", name = name } end
function dbIcon:Hide(name) iconCalls[#iconCalls + 1] = { method = "Hide", name = name } end

Interface.LauncherCreated   = true
Interface.MinimapLDBObject  = {}
Interface.DBIcon            = dbIcon

-- ===========================================================================
-- Test 1: disabled -> DBIcon:Hide("Yapper") and persisted hide flag
-- ===========================================================================
print("\nTest 1: minimap button disabled")

Interface:ApplyMinimapButtonVisibility()

check("DBIcon:Hide called once",
    #iconCalls == 1 and iconCalls[1].method == "Hide")
check("name argument is the addon name, not nil",
    iconCalls[1] ~= nil and iconCalls[1].name == "Yapper")
check("hide flag persisted",
    type(_G.YapperDB.minimapbutton) == "table"
    and _G.YapperDB.minimapbutton.hide == true)

-- ===========================================================================
-- Test 2: enabled -> DBIcon:Show("Yapper") and hide flag cleared
-- ===========================================================================
print("\nTest 2: minimap button enabled")

iconCalls = {}
_G.YapperLocalConf.FrameSettings.EnableMinimapButton = true

Interface:ApplyMinimapButtonVisibility()

check("DBIcon:Show called once",
    #iconCalls == 1 and iconCalls[1].method == "Show")
check("name argument is the addon name, not nil",
    iconCalls[1] ~= nil and iconCalls[1].name == "Yapper")
check("hide flag cleared", _G.YapperDB.minimapbutton.hide == false)

-- ===========================================================================
-- Results
-- ===========================================================================
print("\n" .. string.rep("-", 50))
print(string.format("Results: %d/%d passed", TESTS - FAILURES, TESTS))
if FAILURES > 0 then
    print(FAILURES .. " FAILURE(S)")
    os.exit(1)
else
    print("All tests passed.")
end
