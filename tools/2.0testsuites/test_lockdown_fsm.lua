#!/usr/bin/env lua
-- ---------------------------------------------------------------------------
-- test_lockdown_fsm.lua  —  Lockdown handoff state machine tests
-- Run from the repo root:  lua tools/2.0testsuites/test_lockdown_fsm.lua
-- ---------------------------------------------------------------------------
-- Loads the REAL Src/State.lua, Src/Utils.lua, Src/EditBox.lua and
-- Src/Hooks/ShowHide.lua and exercises the combat/lockdown handoff FSM:
--
--   1. _lockdown flag defaults
--   2. UpdateFocusOverride truth table (lockdown x combat x overlay x handedOff)
--   3. HandoffToBlizzard sets handedOff BEFORE clearing the focus override
--      (regression: the flag was write-never after the 348668e file split,
--      leaving a stale CHAT_FOCUS_OVERRIDE pointing at the hidden overlay,
--      which silently ate Enter presses around lockdown events)
--   4. HandoffToBlizzard saves a lockdown draft and enters LOCKDOWN state
--   5. Show() resets handedOff so a stale flag can't leak into the next open
--   6. ClearLockdownState cancels timers and resets transient flags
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

_G.date = os.date
_G.GetTime = function() return 100 end
_G.UnitGUID = function() return "Player-1-AABBCCDD" end
_G.IsInGroup = function() return false end
_G.IsInRaid = function() return false end
_G.IsInGuild = function() return false end
_G.IsInInstance = function() return false end
_G.LE_PARTY_CATEGORY_HOME = 1
_G.LE_PARTY_CATEGORY_INSTANCE = 2

-- Combat / chat lockdown switches the tests flip directly.
local combatLockdown = false
local chatLockdown = false
_G.InCombatLockdown = function() return combatLockdown end
_G.C_ChatInfo = { InChatMessagingLockdown = function() return chatLockdown end }
_G.issecretvalue = function(value)
    return type(value) == "number" and value == 777
end
_G.canaccessvalue = function(value)
    return value ~= 777
end

-- Focus override spy: records the current override target.
local focusOverride = nil
local deactivateCalls = 0
_G.ChatFrameUtil = {
    SetChatFocusOverride = function(box) focusOverride = box end,
    ClearChatFocusOverride = function() focusOverride = nil end,
    GetChatFocusOverride = function() return focusOverride end,

    DeactivateChat = function() deactivateCalls = deactivateCalls + 1 end,
    OpenChat = function() end,
}

-- Controllable timers.
local pendingTimers = {}
_G.C_Timer = {
    NewTimer = function(duration, callback)
        local t = { duration = duration, callback = callback, _cancelled = false }
        t.Cancel = function(self) self._cancelled = true end
        pendingTimers[#pendingTimers + 1] = t
        return t
    end,
    NewTicker = function(duration, callback)
        local t = { duration = duration, callback = callback, _cancelled = false, _ticker = true }
        t.Cancel = function(self) self._cancelled = true end
        pendingTimers[#pendingTimers + 1] = t
        return t
    end,
    After = function(duration, callback)
        pendingTimers[#pendingTimers + 1] =
            { duration = duration, callback = callback, _cancelled = false, Cancel = function(self) self._cancelled = true end }
    end,
}

local function MockFontString()
    local fs = { _text = "", _font = { "Fonts\\FRIZQT__.TTF", 14, "" } }
    function fs:SetText(t) self._text = t end
    function fs:GetText() return self._text end
    function fs:GetStringWidth() return #self._text * 7 end
    function fs:SetFont(f, s, fl) self._font = { f, s, fl } end
    function fs:GetFont() return self._font[1], self._font[2], self._font[3] end
    function fs:SetTextColor() end
    function fs:SetWidth() end
    function fs:SetJustifyH() end
    function fs:SetPoint() end
    return fs
end

local function MockFrame(name)
    local f = {
        _name = name, _shown = false, _points = {}, _parent = nil, _scale = 1,
        _left = 10, _bottom = 30, _top = 60, _width = 390, _height = 30,
    }
    function f:Show() self._shown = true end
    function f:Hide() self._shown = false end
    function f:IsShown() return self._shown end
    function f:GetName() return self._name end
    function f:SetParent(p) self._parent = p end
    function f:GetParent() return self._parent end
    function f:ClearAllPoints() self._points = {} end
    function f:SetPoint(point, relTo, relPoint, x, y)
        self._points[#self._points + 1] = { point, relTo, relPoint, x, y }
    end
    function f:GetNumPoints() return #self._points end
    function f:GetPoint(i)
        local p = self._points[i]
        if not p then return nil end
        return p[1], p[2], p[3], p[4], p[5]
    end
    function f:SetScale(s) self._scale = s end
    function f:GetScale() return self._scale end
    function f:GetEffectiveScale() return self._scale end
    function f:GetLeft() return self._left end
    function f:GetRight() return self._left + self._width end
    function f:GetTop() return self._top end
    function f:GetBottom() return self._bottom end
    function f:GetWidth() return self._width end
    function f:GetHeight() return self._height end
    function f:SetWidth() end
    function f:SetHeight() end
    function f:SetFrameLevel() end
    function f:GetFrameLevel() return 1 end
    function f:SetFrameStrata() end
    function f:EnableMouse() end
    function f:SetAlpha() end
    function f:RegisterEvent() end
    function f:SetScript() end
    function f:HookScript() end
    return f
end

local function MockEditBoxFrame(name)
    local f = MockFrame(name)
    f._text = ""
    f._focused = false
    function f:SetText(t) self._text = t or "" end
    function f:GetText() return self._text end
    function f:SetFocus() self._focused = true end
    function f:ClearFocus() self._focused = false end
    function f:HasFocus() return self._focused end
    function f:SetCursorPosition() end
    function f:GetFont() return "Fonts\\FRIZQT__.TTF", 14, "" end
    function f:SetFont() end
    function f:Deactivate() self._shown = false end
    function f:SetTextColor() end
    return f
end

_G.UIParent = MockFrame("UIParent")
_G.UIParent:Show()
_G.CreateFrame = function(frameType, name)
    if frameType == "EditBox" then return MockEditBoxFrame(name) end
    return MockFrame(name)
end
_G.hooksecurefunc = function() end
_G.DEFAULT_CHAT_FRAME = { AddMessage = function() end, editBox = MockEditBoxFrame("ChatFrame1EditBox") }
_G.ChatFrame1EditBox = _G.DEFAULT_CHAT_FRAME.editBox

-- ===========================================================================
-- Build YapperTable and load the real modules
-- ===========================================================================

local YapperTable = {}

YapperTable.Config = {
    System = { DEBUG = false },
    EditBox = {},
}

-- Stub the modules ShowHide only touches through guarded calls.
local savedDrafts = {}
YapperTable.History = {
    SaveDraft = function(_, editBox) savedDrafts[#savedDrafts + 1] = editBox:GetText() end,
    MarkDirty = function() end,
    LoadDraft = function() return savedDrafts[#savedDrafts] or "" end,
    GetDraft = function() return nil end,
    ClearDraft = function() end,
}
YapperTable.Core = {
    GetCharacterLanguage = function(_, v) return v end,
}
YapperTable.EditBoxHooksCore = {
    ResolveChannelName = function() return nil end,
    IsWhisperSlashPrefill = function() return false end,
    ParseWhisperSlash = function() return nil end,
    RefreshOverlayVisuals = function() end,
}

local function loadModule(path, ...)
    local loader, err = loadfile(path)
    if not loader then
        print("FATAL: cannot load " .. path .. ": " .. tostring(err))
        os.exit(1)
    end
    loader("Yapper", YapperTable)
end

loadModule("Src/Utils.lua")
-- Silence prints from the real Utils.
YapperTable.Utils.Print = function() end
YapperTable.Utils.DebugPrint = function() end
YapperTable.Utils.VerbosePrint = function() end
YapperTable.Utils.GetChatParent = function() return _G.UIParent end
YapperTable.Utils.MakeFullscreenAware = function() end

loadModule("Src/State.lua")
-- ShowHide reads canonical text through Recolour (production dependency).
loadModule("Src/Spellcheck/Recolour.lua")
loadModule("Src/EditBox.lua")

-- ShowHide and the test harness use the internal State object directly.
loadModule("Src/Hooks/ShowHide.lua")
loadModule("Src/Multiline.lua")
-- Handlers.lua owns the lockdown event FSM and the idle handoff timer
-- (ResetLockdownIdleTimer); it only needs the EditBox hub surface that
-- EditBox.lua already exposed.
loadModule("Src/EditBox/Handlers.lua")

local EditBox = YapperTable.EditBox
local Multiline = YapperTable.Multiline
local State = YapperTable.State

-- Attach mock overlay widgets; CreateOverlay is defined in Overlay.lua,
-- which pulls in far more UI surface than this FSM test needs.
EditBox.CreateOverlay = function(self)
    if self.Overlay then return end
    self.Overlay = MockFrame("YapperOverlay")
    self.OverlayEdit = MockEditBoxFrame("YapperOverlayEditBox")
    self.ChannelLabel = MockFontString()
    self.LabelBg = MockFrame("YapperLabelBg")
end
EditBox.RefreshLabel = function() end

local blizzBox = MockEditBoxFrame("ChatFrame1EditBox")
blizzBox:Show()

local function ResetWorld()
    combatLockdown = false
    chatLockdown = false
    focusOverride = nil
    pendingTimers = {}
    savedDrafts = {}
    if EditBox.Overlay then EditBox.Overlay:Hide() end
    EditBox._lockdown.handedOff = false
    EditBox._lockdown.savedDraft = false
    EditBox._lockdown.eventRunning = false
    State:ToIdle()
end

-- ===========================================================================
-- 1. Defaults
-- ===========================================================================
print("\nTest 1: _lockdown defaults")

check("handedOff defaults false", EditBox._lockdown.handedOff == false)
check("savedDraft defaults false", EditBox._lockdown.savedDraft == false)
check("eventRunning defaults false", EditBox._lockdown.eventRunning == false)

-- ===========================================================================
-- 2. UpdateFocusOverride truth table
-- ===========================================================================
print("\nTest 2: UpdateFocusOverride truth table")

ResetWorld()
EditBox:Show(blizzBox)
EditBox:UpdateFocusOverride()  -- keybind pipeline calls this right after Show
check("open: overlay shown", EditBox.Overlay:IsShown())
check("open (keybind pipeline): focus override -> OverlayEdit", focusOverride == EditBox.OverlayEdit)

-- Combat starts while overlay is open and NOT handed off: override must stay
-- so the user can finish typing during the idle grace window.
combatLockdown = true
EditBox:UpdateFocusOverride()
check("combat + overlay active: override kept", focusOverride == EditBox.OverlayEdit)

-- Same, but the overlay has been handed off: override must clear.
EditBox._lockdown.handedOff = true
EditBox:UpdateFocusOverride()
check("combat + handed off: override cleared", focusOverride == nil)

-- Chat lockdown with overlay closed: override must clear.
ResetWorld()
chatLockdown = true
EditBox:UpdateFocusOverride()
check("chat lockdown + overlay closed: override cleared", focusOverride == nil)

-- No lockdown, overlay OPEN: override set (steady state).
ResetWorld()
EditBox:Show(blizzBox)
EditBox:UpdateFocusOverride()
check("no lockdown + overlay open: override set (steady state)", focusOverride == EditBox.OverlayEdit)

print("\nTest 2b: Reposition geometry cache")

ResetWorld()
EditBox._repositionCache = nil
EditBox._repositionSecretLogKey = nil
blizzBox._scale = 1
blizzBox._left = 10
blizzBox._bottom = 30
blizzBox._top = 60
local initialOpenOK = pcall(function() EditBox:Show(blizzBox) end)
check("initial valid geometry open succeeds", initialOpenOK)
check("initial valid geometry is cached",
    EditBox._repositionCache and EditBox._repositionCache.editBox == blizzBox
        and EditBox._repositionCache.origLeft == 10)
EditBox:Hide()

blizzBox._scale = 777
blizzBox._left = 777
blizzBox._bottom = 777
blizzBox._top = 777
blizzBox._width = 777
blizzBox._height = 777
local cachedOpenOK = pcall(function() EditBox:Show(blizzBox) end)
check("secret geometry open succeeds with cached snapshot", cachedOpenOK)
check("secret geometry does not replace cached left", EditBox._repositionCache.origLeft == 10)
check("secret geometry does not replace cached size",
    EditBox._repositionCache.origWidth == 390 and EditBox._repositionCache.origHeight == 30)
EditBox:Hide()

EditBox._repositionCache = nil
EditBox._repositionSecretLogKey = nil
local firstSecretOpenOK = pcall(function() EditBox:Show(blizzBox) end)
local firstSecretPoint, firstSecretRelative = EditBox.Overlay:GetPoint(1)
check("first secret geometry open succeeds without cache", firstSecretOpenOK)
check("first secret geometry uses direct anchor",
    firstSecretPoint == "TOPLEFT" and firstSecretRelative == blizzBox)
EditBox:Hide()

blizzBox._scale = 1
blizzBox._left = 10
blizzBox._bottom = 30
blizzBox._top = 60
EditBox:Show(blizzBox)

print("\nTest 2c: Secret whisper-target quarantine")

-- SanitizeTarget: the 777 marker is "secret" via the issecretvalue stub.
check("SanitizeTarget passes ordinary target",
    YapperTable.Utils:SanitizeTarget("Arthas") == "Arthas")
check("SanitizeTarget rejects secret value",
    YapperTable.Utils:SanitizeTarget(777) == nil)
check("SanitizeTarget rejects nil", YapperTable.Utils:SanitizeTarget(nil) == nil)
check("SanitizeTarget rejects empty string", YapperTable.Utils:SanitizeTarget("") == nil)

-- GetLastTellTargetInfo must contain a Blizzard GetLastTellTarget that errors
-- on its internal secret comparison (the /r + REPLY regression).
EditBox.ReplyQueue = {}
_G.ChatFrameUtil.GetLastTellTarget = function()
    error("attempt to compare local 'value' (a secret string value)")
end
local tellOK, tellType, tellTarget = pcall(EditBox.GetLastTellTargetInfo)
check("GetLastTellTargetInfo survives secret comparison error", tellOK)
check("GetLastTellTargetInfo returns no target on secret error",
    tellType == nil and tellTarget == nil)

-- And a plain-value Blizzard response still resolves normally.
_G.ChatFrameUtil.GetLastTellTarget = function()
    return "Jaina", "WHISPER"
end
local okType, okTarget = EditBox.GetLastTellTargetInfo()
check("GetLastTellTargetInfo resolves ordinary Blizzard target",
    okType == "WHISPER" and okTarget == "Jaina")

-- GetLastToldTargetInfo gets the same containment.
_G.ChatFrameUtil.GetLastToldTarget = function()
    error("attempt to compare local 'value' (a secret string value)")
end
local toldOK, toldType, toldTarget = pcall(EditBox.GetLastToldTargetInfo)
check("GetLastToldTargetInfo survives secret comparison error", toldOK)
check("GetLastToldTargetInfo returns no target on secret error",
    toldType == nil and toldTarget == nil)
_G.ChatFrameUtil.GetLastTellTarget = nil
_G.ChatFrameUtil.GetLastToldTarget = nil

-- Under chat lockdown the whole reader bails: the overlay and reply keys are
-- inactive in that state, so nothing should resolve targets at all.
EditBox.ReplyQueue = { { name = "PersonB", kind = "WHISPER" } }
chatLockdown = true
local ldType, ldTarget = EditBox.GetLastTellTargetInfo()
check("GetLastTellTargetInfo bails under lockdown",
    ldType == nil and ldTarget == nil)
EditBox.ReplyQueue = {}
chatLockdown = false

-- Multiline takes ownership while its frame is visible, then returns it to
-- the overlay when the frame closes.
local multilineFrame = MockFrame("YapperMultilineFrame")
local multilineEdit = MockEditBoxFrame("YapperMultilineEdit")
YapperTable.Multiline = { Frame = multilineFrame, EditBox = multilineEdit }
multilineFrame:Show()
EditBox:UpdateFocusOverride()
check("multiline open: active editor is multiline", EditBox:GetActiveEditor() == multilineEdit)
check("multiline open: focus override -> multiline", focusOverride == multilineEdit)
multilineFrame:Hide()
EditBox:UpdateFocusOverride()
check("multiline closed: active editor returns to overlay", EditBox:GetActiveEditor() == EditBox.OverlayEdit)
check("multiline closed: focus override -> overlay", focusOverride == EditBox.OverlayEdit)
YapperTable.Multiline = nil

-- No lockdown, overlay CLOSED: override cleared. Yapper no longer keeps a
-- stale CHAT_FOCUS_OVERRIDE pointing at the hidden overlay while closed — that
-- made ChatFrameUtil.OpenChat("") short-circuit and broke addons relying on
-- OpenChat -> ChatFrameUtil.GetActiveWindow() -> SendText() (e.g. Paste).
-- Interception on the next open is re-established by the overlay Show hook.
ResetWorld()
EditBox:Show(blizzBox)
EditBox:Hide()
EditBox:UpdateFocusOverride()
check("no lockdown + overlay closed: override cleared", focusOverride == nil)

-- ===========================================================================
-- 3. HandoffToBlizzard clears the focus override (the 348668e regression)
-- ===========================================================================
print("\nTest 3: HandoffToBlizzard focus override + handedOff")

ResetWorld()
EditBox:Show(blizzBox)
EditBox.OverlayEdit:SetText("half-typed message during a boss pull")
combatLockdown = true
chatLockdown = true

local deactivationsBeforeHandoff = deactivateCalls
EditBox:HandoffToBlizzard()

check("handoff: handedOff = true", EditBox._lockdown.handedOff == true)
check("handoff: skips tainted native deactivation", deactivateCalls == deactivationsBeforeHandoff)
check("handoff: focus override cleared (OpenChat fallback must not target the hidden overlay)",
    focusOverride == nil)
check("handoff: overlay hidden", not EditBox.Overlay:IsShown())
check("handoff: state = LOCKDOWN", State:IsLockdown())
-- Regression: Hide(true) used to SetText+SetFocus the Blizzard editbox
-- unconditionally, re-activating the (proxy-mode) skin frame right after
-- DeactivateChat closed it. bypassOpen defaults true: Blizzard's box must
-- stay untouched until the user presses Enter after combat.
check("handoff (bypassOpen): Blizzard editbox not focused", blizzBox._focused == false)
check("handoff (bypassOpen): Blizzard editbox text untouched", blizzBox:GetText() == "")

-- ===========================================================================
-- 4. Handoff draft semantics
-- ===========================================================================
print("\nTest 4: Handoff draft semantics")

check("handoff: draft saved", savedDrafts[#savedDrafts] == "half-typed message during a boss pull")
check("handoff: savedDraft flag set", EditBox._lockdown.savedDraft == true)
check("handoff: overlay text cleared", EditBox.OverlayEdit:GetText() == "")

-- Empty-text handoff: no draft, but still hands off.
ResetWorld()
EditBox:Show(blizzBox)
EditBox.OverlayEdit:SetText("")
combatLockdown = true
chatLockdown = true
local draftsBefore = #savedDrafts
EditBox:HandoffToBlizzard()
check("empty handoff: no draft saved", #savedDrafts == draftsBefore)
check("empty handoff: handedOff still true", EditBox._lockdown.handedOff == true)

-- ===========================================================================
-- 5. Show() ends the handoff
-- ===========================================================================
print("\nTest 5: Show() resets handedOff")

ResetWorld()
EditBox._lockdown.handedOff = true  -- stale, e.g. lockdown outlived recovery poll
EditBox:Show(blizzBox)
EditBox:UpdateFocusOverride()  -- keybind pipeline calls this right after Show
check("reopen: handedOff reset to false", EditBox._lockdown.handedOff == false)
check("reopen (keybind pipeline): focus override -> OverlayEdit", focusOverride == EditBox.OverlayEdit)

-- The reset matters at the NEXT lockdown start: UpdateFocusOverride while the
-- overlay is open mid-combat must keep the override (grace window), which a
-- stale handedOff=true would break.
combatLockdown = true
EditBox:UpdateFocusOverride()
check("next lockdown start: grace window intact after reopen", focusOverride == EditBox.OverlayEdit)

-- ===========================================================================
-- 6. ClearLockdownState
-- ===========================================================================
print("\nTest 6: ClearLockdownState")

ResetWorld()
EditBox._lockdown.idleTimer = _G.C_Timer.NewTimer(1.5, function() end)
EditBox._lockdown.ticker = _G.C_Timer.NewTicker(0.1, function() end)
EditBox._lockdown.eventRunning = true
EditBox:ClearLockdownState()
check("timers cancelled", pendingTimers[1]._cancelled and pendingTimers[2]._cancelled)
check("idleTimer/ticker fields nil", EditBox._lockdown.idleTimer == nil and EditBox._lockdown.ticker == nil)
check("eventRunning reset", EditBox._lockdown.eventRunning == false)

print("\nTest 7: Multiline chat-lockdown gating")

ResetWorld()
local multilineFrame = MockFrame("LockdownMultilineFrame")
local multilineEdit = MockEditBoxFrame("LockdownMultilineEdit")
multilineFrame:Show()
multilineEdit:SetText("draft during passive damage")
Multiline.Frame = multilineFrame
Multiline.EditBox = multilineEdit
State._current = State.STATES.MULTILINE
chatLockdown = false
Multiline:OnLockdownStart()
check("passive combat: no immediate multiline handoff", Multiline._lockdownIdleTimer == nil)
check("passive combat: deferred lockdown check scheduled", Multiline._lockdownCheckTicker ~= nil)

local lockdownCheck = Multiline._lockdownCheckTicker
chatLockdown = true
lockdownCheck.callback(lockdownCheck)
check("chat lockdown: multiline idle handoff scheduled", Multiline._lockdownIdleTimer ~= nil)

Multiline:OnLockdownEnd()
check("lockdown end: multiline timers cleared",
    Multiline._lockdownCheckTicker == nil and Multiline._lockdownIdleTimer == nil)
Multiline.Frame = nil
Multiline.EditBox = nil
State._current = State.STATES.IDLE

-- ===========================================================================
-- 8. Lockdown idle timer verifies the regime before drafting
-- ===========================================================================
print("\nTest 8: ResetLockdownIdleTimer re-verifies the lockdown")

-- Real lockdown persists through the idle wait: handoff proceeds.
ResetWorld()
EditBox:Show(blizzBox)
EditBox.OverlayEdit:SetText("mid-lockdown compose")
chatLockdown = true
EditBox:ResetLockdownIdleTimer()
check("idle timer armed", EditBox._lockdown.idleTimer ~= nil)
local handoffTimer = EditBox._lockdown.idleTimer
handoffTimer.callback(handoffTimer)
check("real lockdown: handoff fired", EditBox._lockdown.handedOff == true)
check("real lockdown: draft saved", savedDrafts[#savedDrafts] == "mid-lockdown compose")

-- Lockdown lifted during the idle wait: the overlay must be kept and the
-- compose session must NOT be drafted (transient probe flap regression).
ResetWorld()
EditBox:Show(blizzBox)
EditBox.OverlayEdit:SetText("flap compose")
chatLockdown = true
EditBox:ResetLockdownIdleTimer()
handoffTimer = EditBox._lockdown.idleTimer
chatLockdown = false
handoffTimer.callback(handoffTimer)
check("lifted lockdown: no handoff", EditBox._lockdown.handedOff == false)
check("lifted lockdown: no draft", savedDrafts[#savedDrafts] ~= "flap compose")
check("lifted lockdown: overlay still shown", EditBox.Overlay:IsShown())
check("lifted lockdown: idle timer cleared", EditBox._lockdown.idleTimer == nil)

-- Chat restriction armed (grace window) with no live lockdown yet: the
-- pre-enforcement handoff still fires, matching the immediate check.
ResetWorld()
EditBox:Show(blizzBox)
EditBox.OverlayEdit:SetText("grace compose")
chatLockdown = false
EditBox._restrictionArmed = true
EditBox:ResetLockdownIdleTimer()
handoffTimer = EditBox._lockdown.idleTimer
handoffTimer.callback(handoffTimer)
check("armed grace window: handoff fired", EditBox._lockdown.handedOff == true)
EditBox._restrictionArmed = false
chatLockdown = false

-- ===========================================================================
print("\n" .. string.rep("-", 50))
print(string.format("Results: %d/%d passed", TESTS - FAILURES, TESTS))
if FAILURES > 0 then
    print(FAILURES .. " FAILURE(S)")
    os.exit(1)
end
print("All tests passed.")
