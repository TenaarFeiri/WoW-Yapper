#!/usr/bin/env lua
-- ---------------------------------------------------------------------------
-- test_queue_stall.lua  —  Queue stall recovery & policy test suite
-- Run from the repo root:  lua tools/2.0testsuites/test_queue_stall.lua
-- ---------------------------------------------------------------------------
-- Coverage:
--   1. Normal ack-driven delivery (auto-continue policies)
--   2. Stall timeout → Continue prompt shown → manual resume → delivery completes
--   3. QUEUE_STALL and QUEUE_COMPLETE callbacks fire at the right moments
--   4. GetQueueState() reflects stalled/active/pending correctly
--   5. CancelQueue() discards entries and fires QUEUE_COMPLETE
--   6. OPEN_WORLD_LOCAL (promptEveryChunk) requires hardware event from the start
--   7. INSTANCE_LOCAL auto-continues but stall-recovers via prompt (same path)
-- ---------------------------------------------------------------------------

local PASS, FAIL = "PASS", "FAIL"
local TESTS, FAILURES = 0, 0

local function check(label, condition)
    TESTS = TESTS + 1
    if condition then
        print("  [" .. PASS .. "] " .. label)
    else
        FAILURES = FAILURES + 1
        print("  [" .. FAIL .. "] " .. label)
        -- Uncomment for stack traces during development:
        -- error("FAILED: " .. label, 2)
    end
end

-- ===========================================================================
-- Minimal WoW environment mock
-- ===========================================================================

_G = _G or {}

-- Controllable timer: we drive it manually instead of real time.
local pendingTimers = {}
_G.C_Timer = {
    NewTimer = function(duration, callback)
        local t = { duration = duration, callback = callback, _cancelled = false }
        t.Cancel = function(self) self._cancelled = true end
        pendingTimers[#pendingTimers + 1] = t
        return t
    end,
    After = function(duration, callback)
        local t = { duration = duration, callback = callback, _cancelled = false }
        t.Cancel = function(self) self._cancelled = true end
        pendingTimers[#pendingTimers + 1] = t
        return t
    end,
}

local function FireAllTimers()
    local batch = pendingTimers
    pendingTimers = {}
    for _, t in ipairs(batch) do
        if not t._cancelled then
            t.callback()
        end
    end
end

-- Mutable so tests can age a stalled entry past the stale-resend window;
-- Queue.lua localises GetTime at load, so this must go through an upvalue.
local mockNow = 0
_G.GetTime = function() return mockNow end
_G.UnitGUID = function() return "Player-1-AABBCCDD" end
_G.IsInInstance = function() return false end  -- open world by default

-- Minimal frame factory (no real rendering needed).
local function MockFrame()
    local f = {}
    f.shown = false
    f.scripts = {}
    function f:Show() self.shown = true end
    function f:Hide() self.shown = false end
    function f:IsShown() return self.shown end
    function f:GetParent() return _G.UIParent end
    function f:SetParent(p) end
    function f:GetNumPoints() return 0 end
    function f:ClearAllPoints() end
    function f:SetPoint(...) end
    function f:SetSize(...) end
    function f:SetFrameStrata(...) end
    function f:SetBackdrop(...) end
    function f:SetBackdropColor(...) end
    function f:SetBackdropBorderColor(...) end
    function f:SetScript(evt, fn) self.scripts[evt] = fn end
    function f:EnableKeyboard(...) end
    function f:SetPropagateKeyboardInput(...) end
    function f:CreateFontString()
        local fs = { text = "" }
        function fs:SetPoint(...) end
        function fs:SetJustifyH(...) end
        function fs:SetTextColor(...) end
        function fs:SetWordWrap(...) end
        function fs:SetText(t) self.text = t end
        function fs:GetText() return self.text end
        function fs:SetFont(...) end
        return fs
    end
    return f
end

_G.UIParent = MockFrame()
_G.CreateFrame = function(frameType, name, parent, template)
    return MockFrame()
end
_G.hooksecurefunc = function(tbl, name, fn)
    local orig = tbl[name]
    tbl[name] = function(...) orig(...); fn(...) end
end
_G.ChatFrameUtil = { OpenChat = function() end }
_G.ChatFrame1EditBox = MockFrame()
_G.FrameUtil = nil   -- not needed
_G.DEFAULT_CHAT_FRAME = { AddMessage = function(_, msg) end }

-- ===========================================================================
-- Build YapperTable with stubs
-- ===========================================================================

local YapperTable = {}

-- Config
YapperTable.Config = { Chat = { STALL_TIMEOUT = 1.5 } }

-- Utils stub. IsChatLockdown models the broader regime probe (Chat
-- restriction type + messaging state); IsChatMessagingLockdown is the
-- authoritative send-time verdict the queue's gates verify against.
local regimeLockdown = false
local messagingLockdown = false
YapperTable.Utils = {
    IsChatLockdown  = function() return regimeLockdown end,
    IsChatMessagingLockdown = function() return messagingLockdown end,
    GetChatParent   = function() return _G.UIParent end,
    MakeFullscreenAware = function() end,
    DebugPrint      = function(_, ...) end,
    Print           = function(_, msg) end,
}

-- Events stub (Queue:Init registers chat events; we capture them so we can
-- fire them manually to simulate server acks).
local registeredEvents = {}
YapperTable.Events = {
    Register = function(_, scope, event, fn, key)
        registeredEvents[event] = fn
    end,
}

local unpack = table.unpack or unpack

local function SimulateAckEvent(event, text, ...)
    -- arg1=text, rest varies; arg12=GUID for local echoes
    -- Pack as Queue:OnChatEvent expects: (event, text, arg2..arg11, guid, ...)
    local args = { text }
    for i = 2, 11 do args[i] = nil end
    args[12] = _G.UnitGUID()   -- player GUID → passes the GUID check
    if registeredEvents[event] then
        registeredEvents[event](unpack(args, 1, 12))
    end
end

-- Router stub: captures sends for inspection.
local sentMessages = {}
YapperTable.Router = {
    Send = function(self, text, chatType, lang, target)
        sentMessages[#sentMessages + 1] = { text=text, type=chatType }
        return true
    end,
    DetectCommunityChannel = function() return false end,
}

-- EditBox stub (needed by ShowContinuePrompt)
YapperTable.EditBox = { Overlay = MockFrame() }

-- Load the real state machine first: Queue.lua re-localises
-- YapperTable.State at load time (TOC order guarantees it in production).
_G.date = _G.date or os.date
local state_loader, serr = loadfile("Src/State.lua")
if not state_loader then
    print("FATAL: " .. tostring(serr))
    os.exit(1)
end
state_loader("Yapper", YapperTable)

-- Load Queue.lua
local loader, err = loadfile("Src/Queue.lua")
if not loader then
    print("FATAL: " .. tostring(err))
    os.exit(1)
end
loader("Yapper", YapperTable)
local Queue = YapperTable.Queue

-- Load API.lua so QUEUE_STALL/QUEUE_COMPLETE callbacks work.
local api_loader, aerr = loadfile("Src/API.lua")
if not api_loader then
    print("FATAL: " .. tostring(aerr))
    os.exit(1)
end
api_loader("Yapper", YapperTable)
local YapperAPI = _G.YapperAPI

-- Wire Queue → API for the Fire calls.
-- (In production Yapper.lua does this; in tests we do it here.)

local function ResetAll()
    pendingTimers = {}
    sentMessages  = {}
    registeredEvents = {}
    Queue:Reset()
    Queue:Init()  -- re-registers events
end

-- The legacy Queue.Active boolean was replaced by the State machine
-- (SENDING / STALLED) exposed through YapperAPI:GetQueueState().
local function QueueBusy()
    local s = YapperAPI:GetQueueState()
    return s.active == true or s.stalled == true
end

local function QueueIdle()
    local s = YapperAPI:GetQueueState()
    return s.active == false and s.stalled == false
        and s.pending == 0 and s.inFlight == 0
end

-- Keep this suite runnable against the live 2.3.0 package, which predates
-- Queue:IsActive(). The fallback is equivalent to the new helper.
local function QueueIsActive()
    if Queue.IsActive then
        return Queue:IsActive()
    end
    return Queue.PendingEntry ~= nil
        or #Queue.Entries > 0
        or Queue.NeedsContinue == true
end

Queue:Init()

-- ===========================================================================
-- Test helpers
-- ===========================================================================

local function EnqueueSAY(chunks)
    for _, text in ipairs(chunks) do
        Queue.Entries[#Queue.Entries + 1] = { text=text, type="SAY", lang="Common", target=nil }
    end
end

local function EnqueueGROUP(chunks, chatType)
    for _, text in ipairs(chunks) do
        Queue.Entries[#Queue.Entries + 1] = { text=text, type=chatType or "PARTY", lang="Common", target=nil }
    end
end

-- ===========================================================================
-- 1. Normal ack-driven delivery — INSTANCE_LOCAL auto-continues
-- ===========================================================================
print("\nTest 1: INSTANCE_LOCAL auto-continue (ack arrives in time)")

_G.IsInInstance = function() return true end  -- → INSTANCE_LOCAL
ResetAll()

local chunks = { "Hello world part one.", "Hello world part two.", "Hello world part three." }
EnqueueSAY(chunks)
Queue:Flush(false)  -- no hardware event needed for INSTANCE_LOCAL

-- First chunk should be in-flight
check("Queue active after Flush", QueueBusy())
check("First chunk sent", #sentMessages == 1 and sentMessages[1].text == chunks[1])
check("PendingEntry set", Queue.PendingEntry ~= nil)

-- Simulate server echo for chunk 1
SimulateAckEvent("CHAT_MSG_SAY", chunks[1])
check("Chunk 1 acked: chunk 2 now in-flight", #sentMessages == 2)
check("No stall prompt after clean ack", Queue.ContinueFrame == nil or not Queue.ContinueFrame.shown)

SimulateAckEvent("CHAT_MSG_SAY", chunks[2])
check("Chunk 2 acked: chunk 3 now in-flight", #sentMessages == 3)

SimulateAckEvent("CHAT_MSG_SAY", chunks[3])
check("All chunks delivered, queue inactive", QueueIdle())
check("No entries remain", #Queue.Entries == 0)

-- ===========================================================================
-- 1b. Final in-flight chunk still owns the queue/open path
-- ===========================================================================
print("\nTest 1b: final pending chunk blocks open and accepts ACK after UI state change")

_G.IsInInstance = function() return true end
ResetAll()

Queue:Enqueue({ "Final emote chunk." }, "EMOTE", "Common", nil)
Queue:Flush(false)
check("Final emote sent", #sentMessages == 1 and sentMessages[1].text == "Final emote chunk.")
check("Final pending chunk blocks overlay open", Queue:TryContinue() == true)
check("Queue reports active while final chunk is pending", QueueIsActive() == true)

-- Simulate an addon changing the UI state while the queue still owns the entry.
YapperAPI:SetState("EDITING")
SimulateAckEvent("CHAT_MSG_EMOTE", "Final emote chunk.")
check("Pending EMOTE ACK is accepted after UI state change", Queue.PendingEntry == nil)
check("Final pending chunk completes without re-send", QueueIdle() and #sentMessages == 1)
check("Queue reports inactive after final ACK", QueueIsActive() == false)

-- ===========================================================================
-- 1c. Post-error multi-message duplicate stress
-- ===========================================================================
print("\nTest 1c: post-error extended-message duplicate stress")

_G.IsInInstance = function() return true end
ResetAll()

local stressMessages = {
    { "stress-1-a", "stress-1-b" },
    { "stress-2-a", "stress-2-b" },
    { "stress-3-a", "stress-3-b" },
    { "stress-4-a", "stress-4-b" },
    { "stress-5-a", "stress-5-b" },
}

for batchIndex, chunksForBatch in ipairs(stressMessages) do
    local before = #sentMessages
    Queue:Enqueue(chunksForBatch, "EMOTE", "Common", nil)
    Queue:Flush(false)

    check(("Stress batch %d first chunk sent once"):format(batchIndex),
        #sentMessages == before + 1
            and sentMessages[before + 1].text == chunksForBatch[1])

    SimulateAckEvent("CHAT_MSG_EMOTE", chunksForBatch[1])

    if batchIndex == 1 then
        -- Fault-inject the old failure's state corruption after confirming
        -- the fixed open gate would consume the attempted chat open.
        check("Fault injection: final pending chunk blocks open", Queue:TryContinue() == true)
        YapperAPI:SetState("EDITING")
    end

    SimulateAckEvent("CHAT_MSG_EMOTE", chunksForBatch[2])

    -- On the reverted queue, the state corruption above makes this ACK get
    -- ignored. Drive the resulting timeout/requeue/continuation path so the
    -- test observes the actual duplicate retry instead of stopping early.
    if QueueIsActive() then
        FireAllTimers()
        Queue:OnOpenChat()
        SimulateAckEvent("CHAT_MSG_EMOTE", chunksForBatch[2])
    end

    if #sentMessages ~= before + 2 then
        local observed = {}
        for i = before + 1, #sentMessages do
            observed[#observed + 1] = sentMessages[i].text
        end
        print(("  [INFO] Stress batch %d observed %d sends: %s"):format(
            batchIndex, #sentMessages - before, table.concat(observed, ", ")))
    end

    check(("Stress batch %d completes with exactly two sends"):format(batchIndex),
        #sentMessages == before + 2
            and sentMessages[before + 1].text == chunksForBatch[1]
            and sentMessages[before + 2].text == chunksForBatch[2]
            and QueueIsActive() == false)
end

check("Post-error stress produced no duplicate sends", #sentMessages == (#stressMessages * 2))

-- ===========================================================================
-- 2. Stall timeout → Continue prompt → manual resume
-- ===========================================================================
print("\nTest 2: INSTANCE_LOCAL stall → Continue prompt → manual resume")

_G.IsInInstance = function() return true end
ResetAll()

local stallCallbacks = {}
YapperAPI:RegisterCallback("QUEUE_STALL", function(chatType, policyClass, remaining)
    stallCallbacks[#stallCallbacks + 1] = { chatType=chatType, policyClass=policyClass, remaining=remaining }
end)

local completeCount = 0
YapperAPI:RegisterCallback("QUEUE_COMPLETE", function()
    completeCount = completeCount + 1
end)

EnqueueSAY({ "Chunk A.", "Chunk B." })
Queue:Flush(false)
check("Chunk A sent immediately", #sentMessages == 1)

-- Don't ack — let the stall timer fire
FireAllTimers()

check("Stall prompt shown", Queue.ContinueFrame ~= nil and Queue.ContinueFrame.shown)
check("NeedsContinue = true", Queue.NeedsContinue == true)
check("Stalled chunk re-queued", #Queue.Entries == 2)  -- A back + B still waiting
check("QUEUE_STALL fired", #stallCallbacks == 1)
check("QUEUE_STALL chatType = SAY", stallCallbacks[1].chatType == "SAY")
check("QUEUE_STALL policyClass = INSTANCE_LOCAL", stallCallbacks[1].policyClass == "INSTANCE_LOCAL")
check("QUEUE_STALL remaining = 2", stallCallbacks[1].remaining == 2)

local stateStalled = YapperAPI:GetQueueState()
check("GetQueueState: stalled = true", stateStalled.stalled == true)
check("GetQueueState: pending = 2", stateStalled.pending == 2)
check("GetQueueState: active = false while STALLED (distinct state)", stateStalled.active == false)

-- User presses Enter → OnOpenChat fires
Queue:OnOpenChat()
-- Prompt is hidden by HandleAck, not OnOpenChat itself — just check delivery resumes.
check("Chunk A re-sent", #sentMessages == 2)

SimulateAckEvent("CHAT_MSG_SAY", "Chunk A.")
check("Chunk B sent after ack", #sentMessages == 3)

SimulateAckEvent("CHAT_MSG_SAY", "Chunk B.")
check("Queue complete after all acks", QueueIdle())
check("QUEUE_COMPLETE fired once", completeCount == 1)

-- ===========================================================================
-- 2b. Stall → late ACK consumes the requeued head (no duplicate resend)
-- ===========================================================================
print("\nTest 2b: stall → late ACK consumes head; resume sends next chunk")

_G.IsInInstance = function() return true end
ResetAll()

EnqueueSAY({ "Late ack A.", "Late ack B." })
Queue:Flush(false)
check("Late-ack A sent", #sentMessages == 1)

FireAllTimers()   -- stall: A requeued at head
check("Stall requeues A", Queue.NeedsContinue == true and #Queue.Entries == 2)

-- The server echo arrives while still stalled: A already delivered, so the
-- requeued copy must be consumed rather than resent on the next Enter.
SimulateAckEvent("CHAT_MSG_SAY", "Late ack A.")
check("Late ACK consumes requeued A", #Queue.Entries == 1 and Queue.Entries[1].text == "Late ack B.")
check("No duplicate resend of A", #sentMessages == 1)

Queue:OnOpenChat()
check("Resume sends B, not A again", #sentMessages == 2 and sentMessages[2].text == "Late ack B.")

SimulateAckEvent("CHAT_MSG_SAY", "Late ack B.")
check("Queue completes without duplicates", QueueIdle() and #sentMessages == 2)

-- ===========================================================================
-- 2c. Stale requeued head is consumed on resume instead of resent
-- ===========================================================================
print("\nTest 2c: resume long after stall drops the presumed-delivered head")

_G.IsInInstance = function() return true end
ResetAll()

mockNow = 0
EnqueueSAY({ "Stale A.", "Stale B." })
Queue:Flush(false)
check("Stale-test A sent", #sentMessages == 1)

FireAllTimers()   -- stall at t=0
check("Stale-test A requeued", #Queue.Entries == 2)

mockNow = 60      -- user resumes long after the stall
Queue:OnOpenChat()
check("Stale head consumed, not resent", #sentMessages == 2 and sentMessages[2].text == "Stale B.")
check("A never posted twice", sentMessages[1].text == "Stale A." and sentMessages[2].text ~= "Stale A.")

SimulateAckEvent("CHAT_MSG_SAY", "Stale B.")
check("Queue completes after stale drop", QueueIdle())

mockNow = 0

-- ===========================================================================
-- 3. OPEN_WORLD_LOCAL requires hardware event from the start
-- ===========================================================================
print("\nTest 3: OPEN_WORLD_LOCAL requires hardware event on every chunk")

_G.IsInInstance = function() return false end  -- open world
ResetAll()

local promptShownCount = 0
local origShow = Queue.ShowContinuePrompt
Queue.ShowContinuePrompt = function(self)
    promptShownCount = promptShownCount + 1
    origShow(self)
end

EnqueueSAY({ "Open world chunk 1.", "Open world chunk 2." })
Queue:Flush(false)  -- no hardware event → should prompt immediately

check("Prompt shown without hardware event (open world)", promptShownCount == 1)
check("No message sent yet", #sentMessages == 0)
check("Queue still has both entries", #Queue.Entries == 2)

-- Simulate hardware event via OnOpenChat
Queue:OnOpenChat()
check("Chunk 1 sent after hardware event", #sentMessages == 1)

SimulateAckEvent("CHAT_MSG_SAY", "Open world chunk 1.")
check("Prompt shown again for chunk 2", promptShownCount == 2)

Queue:OnOpenChat()
check("Chunk 2 sent after second hardware event", #sentMessages == 2)

SimulateAckEvent("CHAT_MSG_SAY", "Open world chunk 2.")
check("Queue complete (open world)", QueueIdle())

Queue.ShowContinuePrompt = origShow  -- restore

-- ===========================================================================
-- 3b. OPEN_WORLD EMOTE also requires hardware event on every chunk
-- ===========================================================================
print("\nTest 3b: OPEN_WORLD EMOTE requires hardware event after each ack")

_G.IsInInstance = function() return false end
ResetAll()

local emotePromptCount = 0
local origEmoteShow = Queue.ShowContinuePrompt
Queue.ShowContinuePrompt = function(self)
    emotePromptCount = emotePromptCount + 1
    origEmoteShow(self)
end

Queue:Enqueue({ "Emote chunk 1.", "Emote chunk 2." }, "EMOTE", "Common", nil)
Queue:Flush(true)
check("Emote chunk 1 sent from initial hardware event", #sentMessages == 1)

SimulateAckEvent("CHAT_MSG_EMOTE", "Emote chunk 1.")
check("Emote ack prompts instead of auto-sending chunk 2", emotePromptCount == 1 and #sentMessages == 1)

Queue:OnOpenChat()
check("Emote chunk 2 sent after second hardware event", #sentMessages == 2)

SimulateAckEvent("CHAT_MSG_EMOTE", "Emote chunk 2.")
check("Open-world emote queue complete", QueueIdle())

Queue.ShowContinuePrompt = origEmoteShow

-- ===========================================================================
-- 3c. Messaging-verdict flap must not stall delivery
-- ===========================================================================
print("\nTest 3c: regime-probe flap (IsChatLockdown=true, messaging=false) does not stall")

_G.IsInInstance = function() return true end  -- INSTANCE_LOCAL: auto-continue
ResetAll()

-- Regime probe reads locked (e.g. a transient Chat-restriction read) while
-- the authoritative messaging verdict says chat is usable. The queue's
-- gates verify against the verdict, so delivery must proceed.
regimeLockdown = true
messagingLockdown = false

EnqueueSAY({ "Flap chunk 1.", "Flap chunk 2." })
Queue:Flush(false)
check("Flap: chunk 1 sent despite regime probe reading locked", #sentMessages == 1)

SimulateAckEvent("CHAT_MSG_SAY", "Flap chunk 1.")
check("Flap: chunk 2 auto-continues", #sentMessages == 2)

SimulateAckEvent("CHAT_MSG_SAY", "Flap chunk 2.")
check("Flap: queue completes without stalling", QueueIdle())

-- The real thing: messaging actually locked -> the queue stalls instead of
-- sending into a block Blizzard will reject anyway.
regimeLockdown = true
messagingLockdown = true
ResetAll()

EnqueueSAY({ "Locked chunk 1.", "Locked chunk 2." })
Queue:Flush(false)
check("Real lockdown: nothing sent", #sentMessages == 0)
check("Real lockdown: queue stalled with prompt", Queue.NeedsContinue == true)

messagingLockdown = false
regimeLockdown = false

-- ===========================================================================
-- 4. CancelQueue via API
-- ===========================================================================
print("\nTest 4: CancelQueue() via YapperAPI")

_G.IsInInstance = function() return true end
ResetAll()

local cancelCompleteCount = 0
YapperAPI:RegisterCallback("QUEUE_COMPLETE", function()
    cancelCompleteCount = cancelCompleteCount + 1
end)

EnqueueSAY({ "Cancel me 1.", "Cancel me 2.", "Cancel me 3." })
Queue:Flush(false)
check("Queue active before cancel", QueueBusy())

local discarded = YapperAPI:CancelQueue()
check("CancelQueue returns 3 (1 in-flight + 2 pending)", discarded == 3)
check("Queue inactive after cancel", QueueIdle())
check("QUEUE_COMPLETE fired on cancel", cancelCompleteCount == 1)

-- ===========================================================================
-- 5. GROUP policy (PARTY) — auto-continue, no hardware event
-- ===========================================================================
print("\nTest 5: GROUP policy auto-continue (PARTY)")

_G.IsInInstance = function() return false end
ResetAll()

EnqueueGROUP({ "Party line 1.", "Party line 2." }, "PARTY")
Queue:Flush(false)
check("Party chunk 1 sent", #sentMessages == 1)

SimulateAckEvent("CHAT_MSG_PARTY", "Party line 1.")
check("Party chunk 2 sent after ack", #sentMessages == 2)

SimulateAckEvent("CHAT_MSG_PARTY", "Party line 2.")
check("Party queue complete", QueueIdle())

-- ===========================================================================
-- 6. GetQueueState when queue is idle
-- ===========================================================================
print("\nTest 6: GetQueueState when idle")

ResetAll()
local idle = YapperAPI:GetQueueState()
check("Idle: active = false", idle.active == false)
check("Idle: stalled = false", idle.stalled == false)
check("Idle: pending = 0", idle.pending == 0)
check("Idle: inFlight = 0", idle.inFlight == 0)
check("Idle: expectedAckEvent not exposed", idle.expectedAckEvent == nil)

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
