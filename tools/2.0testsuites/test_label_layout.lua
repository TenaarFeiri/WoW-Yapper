#!/usr/bin/env lua
-- ---------------------------------------------------------------------------
-- test_label_layout.lua  --  channel-label measurement and width clamping
-- Run from the repo root:  lua tools/2.0testsuites/test_label_layout.lua
--
-- Covers the label layout hardening:
--   * UpdateLabelBackgroundForText measures the label at width 0 so a stale
--     SetWidth constraint from the previous refresh can't shrink the
--     measurement (and therefore the label background) on reopen.
--   * GetLabelUsableWidth clamps to the background width so the label can
--     never draw wider than its own backdrop.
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
-- Minimal WoW environment mock
-- ===========================================================================

_G.hooksecurefunc = function() end
_G.ChatTypeInfo = {}
_G.GetChannelName = function() return 0, nil end

local YapperTable = {}

YapperTable.Utils = {
    IsSecret = function() return false end,
    GetChatParent = function() return nil end,
}

YapperTable.Config = { EditBox = {} }

local EditBox = {
    SetFrameFillColour = function() end,
    _LABEL_PREFIXES = {},
}
YapperTable.EditBox = EditBox

local loader, err = loadfile("Src/EditBox/Overlay.lua")
if not loader then
    print("FATAL: cannot load Src/EditBox/Overlay.lua: " .. tostring(err))
    os.exit(1)
end
loader("Yapper", YapperTable)

-- ===========================================================================
-- FontString mock emulating engine measurement semantics: SetWidth stores a
-- wrap constraint; GetStringWidth reports the unconstrained width when the
-- constraint is 0/unset, otherwise the constrained (wrapped) width.
-- ===========================================================================

local CHAR_W = 7

local function MockFontString()
    local fs = { _text = "", _width = 0 }
    function fs:SetText(t) self._text = t or "" end
    function fs:GetText() return self._text end
    function fs:SetWidth(w) self._width = w end
    function fs:GetWidth() return self._width end
    function fs:GetStringWidth()
        local full = #self._text * CHAR_W
        if not self._width or self._width == 0 then return full end
        return math.min(full, self._width)
    end
    return fs
end

local function MockRegion(w)
    local f = { _w = w }
    function f:SetWidth(v) self._w = v end
    function f:GetWidth() return self._w end
    return f
end

local function MakeEditBox()
    return {
        Overlay      = { GetWidth = function() return 400 end },
        ChannelLabel = MockFontString(),
        LabelBg      = MockRegion(100),
    }
end

-- ===========================================================================
-- Test 1: stale width constraint must not shrink the measured label
-- ===========================================================================
print("\nTest 1: UpdateLabelBackgroundForText measures unconstrained")

local eb = MakeEditBox()
-- Previous refresh left a 40px wrap constraint on the FontString.
eb.ChannelLabel:SetWidth(40)

-- "Aphoex Longname" is 15 chars -> 105px unconstrained. Overlay width 400
-- gives maxAllowed = floor(400 * 0.28) = 112, headroom = 7 -> pad 7 ->
-- labelW = ceil(105 + 7) = 112. A stale 40px constraint would measure 40
-- and produce a wrong (smaller) background.
EditBox._UpdateLabelBackgroundForText(eb, "Aphoex Longname")

check("LabelBg width from full measurement, not stale constraint",
    eb.LabelBg:GetWidth() == 112)

-- ===========================================================================
-- Test 2: usable width never exceeds the label background
-- ===========================================================================
print("\nTest 2: GetLabelUsableWidth clamps to the background")

eb.LabelBg:SetWidth(20)
check("bg 20 -> usable 20", EditBox._GetLabelUsableWidth(eb) == 20)

eb.LabelBg:SetWidth(100)
check("bg 100 -> usable 90", EditBox._GetLabelUsableWidth(eb) == 90)

eb.LabelBg:SetWidth(45)
check("bg 45 -> usable 40", EditBox._GetLabelUsableWidth(eb) == 40)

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
