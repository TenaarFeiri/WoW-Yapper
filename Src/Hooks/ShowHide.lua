--[[
    Hooks/ShowHide.lua
    Show/Hide lifecycle, Blizzard handoff, and live config application.
]]

local _, YapperTable = ...
local EditBox = YapperTable.EditBox
local State = YapperTable.State
local Utils = YapperTable.Utils


-- Resolve locals from Hub.lua
local Core = YapperTable.EditBoxHooksCore
local ResolveChannelName = Core.ResolveChannelName
local IsWhisperSlashPrefill = Core.IsWhisperSlashPrefill
local ParseWhisperSlash = Core.ParseWhisperSlash
local RefreshOverlayVisuals = Core.RefreshOverlayVisuals

-- Re-localise Lua globals.
local type       = type
local tostring   = tostring
local nativeToString = tostring
local tonumber   = tonumber
local math_max   = math.max
local table_concat = table.concat
local issecretvalue = _G["issecretvalue"]
local canaccessvalue = _G["canaccessvalue"]

local IsSecretValue = function(value)
    return Utils:IsSecret(value)
end

local function SafeToString(value)
    if Utils and type(Utils.SafeToString) == "function" then
        return Utils:SafeToString(value)
    end
    local ok, result = pcall(nativeToString, value)
    return ok and result or "<unavailable>"
end

local function IsUsableGeometryValue(value)
    return type(value) == "number" and not IsSecretValue(value)
end

local function IsInaccessibleSecret(value)
    if value == nil then
        return false
    end

    if issecretvalue(value) ~= true then
        return false
    end

    if canaccessvalue(value) == true then
        return false
    end

    return true
end

local function FireAPIEvent(event, ...)
    local api = YapperTable and YapperTable.API
    if type(api) == "table" and type(api.Fire) == "function" then
        api:Fire(event, ...)
    end
end

-- ---------------------------------------------------------------------------
-- Positioning
-- ---------------------------------------------------------------------------
local function DirectAnchorOverlay(overlay, origEditBox, chatParent)
    overlay:SetParent(chatParent)
    overlay:ClearAllPoints()
    overlay:SetPoint("TOPLEFT", origEditBox, "TOPLEFT", 0, 0)
    overlay:SetPoint("BOTTOMRIGHT", origEditBox, "BOTTOMRIGHT", 0, 0)
end

local function LogSecretGeometry(editBox, chatParent, fields)
    if #fields == 0 then return end

    local editName = type(editBox.GetName) == "function" and editBox:GetName() or "<unknown>"
    local parentName = type(chatParent.GetName) == "function" and chatParent:GetName() or "<unknown>"
    local key = SafeToString(editName) .. "|" .. SafeToString(parentName) .. "|" .. table_concat(fields, ",")
    if EditBox._repositionSecretLogKey == key then return end

    EditBox._repositionSecretLogKey = key
    Utils:VerbosePrint("RepositionOverlay: secret geometry on " .. SafeToString(editName)
        .. " (" .. table_concat(fields, ",") .. "); using cached layout when available.")
end

--- Reparent and reposition the overlay using absolute coordinates in the
--- current chat parent. This is used on initial show and again when the
--- fullscreen-aware parent changes.
---@param overlay     Frame  Yapper's overlay container.
---@param origEditBox Frame  The Blizzard editbox whose rect we mirror.
---@param useTop      boolean? If true, anchor the overlay's TOPLEFT to the
---                     original's top; otherwise anchor BOTTOMLEFT.
local function RepositionOverlay(overlay, origEditBox, useTop)
    if not overlay or not origEditBox then return end
    local chatParent = YapperTable.Utils:GetChatParent()
    local values = {
        parentScale = chatParent:GetEffectiveScale(),
        origScale = origEditBox:GetEffectiveScale(),
        parentLeft = chatParent:GetLeft(),
        parentBottom = chatParent:GetBottom(),
        origLeft = origEditBox:GetLeft(),
        origTop = origEditBox:GetTop(),
        origBottom = origEditBox:GetBottom(),
        origWidth = origEditBox:GetWidth(),
        origHeight = origEditBox:GetHeight(),
    }
    local fields = {
        "parentScale", "origScale", "parentLeft", "parentBottom",
        "origLeft", "origTop", "origBottom", "origWidth", "origHeight",
    }
    local invalidFields = {}
    local secretFields = {}

    local function MarkInvalid(field)
        invalidFields[#invalidFields + 1] = field
        if IsInaccessibleSecret(values[field]) then
            secretFields[#secretFields + 1] = field
        end
    end

    for _, field in ipairs(fields) do
        if not IsUsableGeometryValue(values[field]) then
            MarkInvalid(field)
        end
    end

    if #invalidFields == 0 then
        if values.parentScale == 0 then
            local fallbackScale = UIParent:GetEffectiveScale()
            if IsUsableGeometryValue(fallbackScale) and fallbackScale ~= 0 then
                values.parentScale = fallbackScale
            else
                values.parentScale = fallbackScale
                MarkInvalid("parentScale")
            end
        end
        if values.origScale == 0 then
            values.origScale = 1
        end
    end

    local snapshot
    if #invalidFields == 0 then
        snapshot = {
            editBox = origEditBox,
            parent = chatParent,
            parentScale = values.parentScale,
            origScale = values.origScale,
            parentLeft = values.parentLeft,
            parentBottom = values.parentBottom,
            origLeft = values.origLeft,
            origTop = values.origTop,
            origBottom = values.origBottom,
            origWidth = values.origWidth,
            origHeight = values.origHeight,
        }
        snapshot.scale = snapshot.origScale / snapshot.parentScale
        EditBox._repositionCache = snapshot
        EditBox._repositionSecretLogKey = nil
    else
        LogSecretGeometry(origEditBox, chatParent, secretFields)
        local cached = EditBox._repositionCache
        if cached and cached.editBox == origEditBox and cached.parent == chatParent then
            snapshot = cached
        else
            pcall(DirectAnchorOverlay, overlay, origEditBox, chatParent)
            return
        end
    end

    local origY = useTop and snapshot.origTop or snapshot.origBottom
    local offsetX = snapshot.origLeft
        - (snapshot.parentLeft * snapshot.parentScale / snapshot.origScale)
    local offsetY = origY
        - (snapshot.parentBottom * snapshot.parentScale / snapshot.origScale)
    local anchorPoint = useTop and "TOPLEFT" or "BOTTOMLEFT"

    if overlay:GetParent() == chatParent and overlay:GetNumPoints() == 1 then
        local curPoint, curRelTo, curRelPoint, curX, curY = overlay:GetPoint(1)
        local currentScale = overlay:GetScale()
        if curPoint == anchorPoint and curRelTo == chatParent
            and curRelPoint == "BOTTOMLEFT"
            and IsUsableGeometryValue(curX)
            and IsUsableGeometryValue(curY)
            and IsUsableGeometryValue(currentScale)
            and math.abs(curX - offsetX) < 0.01
            and math.abs(curY - offsetY) < 0.01
            and math.abs(currentScale - snapshot.scale) < 0.001 then
            return
        end
    end

    overlay:SetParent(chatParent)
    overlay:ClearAllPoints()
    overlay:SetScale(snapshot.scale)
    overlay:SetPoint(anchorPoint, chatParent, "BOTTOMLEFT", offsetX, offsetY)
end

-- ---------------------------------------------------------------------------
-- Show / Hide
-- ---------------------------------------------------------------------------

--- Present the overlay in place of a Blizzard editbox.
--- @param origEditBox table  The Blizzard ChatFrameNEditBox we're replacing.
function EditBox:Show(origEditBox)
    -- Hands off while chat is locked or a Chat restriction is armed:
    -- taking over the compose session then means tainted reads/writes on
    -- the native box (GetText/SetText/ApplyProxyMode) that latch secret
    -- values (#876). Non-Chat restriction types leave messaging usable and
    -- must not dead-key the overlay through whole dungeons/encounters.
    if Utils:IsChatLockdown() or self._restrictionArmed then
        -- The open refusal IS the "no unlimited text space" symptom; log
        -- which signal held the belief when debugging a report.
        if Utils.DebugLockdownSnapshot then
            Utils:DebugPrint("Show refused: lockdown belief active.",
                Utils:DebugLockdownSnapshot(),
                "restrictionArmed=" .. tostring(self._restrictionArmed == true))
        end
        return
    end

    -- Never replace the queue's active delivery editor; manual queue
    -- continuations are consumed by the hardware-event open paths before
    -- Show() is reached.
    local queue = YapperTable and YapperTable.Queue
    if queue and queue.IsActive and queue:IsActive() then
        return
    end

    -- Don't open while the UI is hidden, except in the housing editor,
    -- which purposely hides UIParent.
    if not UIParent:IsShown() then
        if C_HouseEditor.IsHouseEditorActive() then
            -- continue, fullscreen-aware parenting will keep us visible
        else
            if EditBox.Overlay and EditBox.Overlay:IsShown() then
                EditBox:Hide()
            end
            return
        end
    end

    -- While the multiline editor is open, suppress the single-line overlay
    -- (the game tries to re-open it on every chat-open keypress). Reclaim
    -- multiline focus too so Enter activates the expanded editor.
    local ml = YapperTable and YapperTable.Multiline
    if ml and ml.Frame and ml.Frame:IsShown() then
        if origEditBox and origEditBox.Deactivate then
            origEditBox:Deactivate()
        end
        if ml.EditBox and ml.EditBox.SetFocus then
            local mlb = ml.EditBox
            C_Timer.After(0, function()
                -- Restore MULTILINE state when refocusing.
                if State and not State:IsMultiline() then
                    State:ToMultiline()
                end
                if mlb and mlb.SetFocus then
                    mlb:SetFocus()
                end
            end)
            -- Keep the focus override aligned with the visible editor when a
            -- chat-open event arrives during multiline.
            if type(self.UpdateFocusOverride) == "function" then
                self:UpdateFocusOverride()
            end
        end
        return
    end
    self:CreateOverlay()
    if type(self.SetChatCompatibilityEnabled) == "function" then
        self:SetChatCompatibilityEnabled(true)
    end

    -- Reopening ends any lockdown handoff. Without this reset a stale
    -- handedOff=true (e.g. lockdown outlasting the REGEN_ENABLED recovery
    -- poll) makes UpdateFocusOverride drop the override mid-typing at the
    -- next lockdown start.
    self._lockdown.handedOff = false

    -- Apply pending tab switch info (from the FCF_Tab_OnClick hook).
    local pendingTabSwitch = self._pendingTabSwitch
    if pendingTabSwitch then
        self._pendingTabSwitch = nil
        YapperTable.Utils:VerbosePrint("Applying pending tab switch: chatType="..SafeToString(pendingTabSwitch.chatType).." target="..SafeToString(pendingTabSwitch.target))
        if pendingTabSwitch.editBox and pendingTabSwitch.editBox ~= origEditBox then
            origEditBox = pendingTabSwitch.editBox
        end
    end

    local openedFromBnetTransition   = self._nextShowFromBnetTransition == true
    self._nextShowFromBnetTransition = false
    self._openedFromBnetTransition   = openedFromBnetTransition

    self.OrigEditBox                 = origEditBox

    -- Blizzard code expects the editbox to know its chatFrame.
    if origEditBox and origEditBox.chatFrame then
        self.OverlayEdit.chatFrame = origEditBox.chatFrame
        if self.ChannelLabel then
            self.ChannelLabel.chatFrame = origEditBox.chatFrame
        end
    end

    -- Resolve the chat mode and target. Blizzard has two paths:
    --   - BNet whisper: SetAttribute fires BEFORE Show (cache is populated)
    --   - WoW friend whisper: SendTellWithMessage -> OpenChat -> Show fires
    --     first, then OnUpdate defers SetText + ParseText, so attributes
    --     arrive one frame later. For that case our SetAttribute hook does
    --     a live update when attributes arrive (see HookBlizzardEditBox);
    --     here we just read whatever is available now.
    --
    -- Priority:
    --   1. SetAttribute cache (chatType, tellTarget, channelTarget).
    --      Only the cache: raw GetAttribute returns stale values from
    --      previous opens (e.g. a right-click whisper target that persists
    --      across show/hide).
    --   2. LastUsed sticky
    --   3. "SAY"

    local cache     = self._attrCache[origEditBox] or {}
    local blizzType = cache.chatType
    -- The cache stores observed SetAttribute values raw; a latched secret
    -- chatType would error on the == comparisons below.
    if type(blizzType) == "string" and Utils:IsSecret(blizzType) then
        blizzType = nil
    end
    local blizzTell = Utils:SanitizeTarget(cache.tellTarget)
    local blizzChan = Utils:SanitizeTarget(cache.channelTarget)
    local lastUsed = self.LastUsed
        and {
            chatType = self.LastUsed.chatType,
            target = Utils:SanitizeTarget(self.LastUsed.target),
            language = self.LastUsed.language,
        }
    local blizzLang = cache.language or (origEditBox and origEditBox.languageID)
    if not blizzLang and origEditBox and type(origEditBox.GetLanguageID) == "function" then
        blizzLang = origEditBox:GetLanguageID()
    end
    -- Normalise to a valid language ID.
    if blizzLang and type(blizzLang) == "string" then
        blizzLang = YapperTable.Core:GetCharacterLanguage(blizzLang)
    end
    -- The native text itself can be a latched secret after restricted
    -- content; adopting it would make OUR overlay's text secret, after
    -- which every keystroke's OnTextChanged/concat errors ("string
    -- conversion on a secret string value"). Drop it like a secret target.
    local blizzText = origEditBox and origEditBox.GetText and origEditBox:GetText()
    if type(blizzText) == "string" and Utils:IsSecret(blizzText) then
        blizzText = nil
    end

    -- One-shot BN guard expiry: if we open normally a couple times without
    -- consuming this flag, treat it as stale and clear it.
    if self._ignoreNextBnetLiveUpdateFor then
        if blizzType ~= "BN_WHISPER" then
            self._ignoreNextBnetLiveUpdateOpenCount = (self._ignoreNextBnetLiveUpdateOpenCount or 0) + 1
            if self._ignoreNextBnetLiveUpdateOpenCount >= 2 then
                self._ignoreNextBnetLiveUpdateFor = nil
                self._ignoreNextBnetLiveUpdateOpenCount = 0
            end
        else
            self._ignoreNextBnetLiveUpdateOpenCount = 0
        end
    end

    self._attrCache[origEditBox] = {}

    local explicitChannel = self._explicitChannel
    if explicitChannel then
        self._explicitChannel = nil
        if not explicitChannel.chatType
            or (GetTime() - (explicitChannel.t or 0)) > 1 then
            explicitChannel = nil
        end
    end

    local pendingBnetWhisper = self._pendingBnetWhisper
    self._pendingBnetWhisper = nil
    if pendingBnetWhisper and GetTime() - pendingBnetWhisper.t <= 1 then
        local pendingTarget = Utils:SanitizeTarget(pendingBnetWhisper.target)
        if pendingTarget then
            explicitChannel = {
                chatType = "BN_WHISPER",
                target = pendingTarget,
                t = GetTime(),
            }
        end
    end

    -- Did Blizzard open with a specific target?
    local blizzHasTarget         = ((blizzType == "WHISPER" or blizzType == "BN_WHISPER")
            and blizzTell and blizzTell ~= "")
        or (blizzType == "CHANNEL" and blizzChan and blizzChan ~= "")

    local incomingWhisperAffinity = self._incomingWhisperAffinity
    if incomingWhisperAffinity and incomingWhisperAffinity.t and GetTime
        and (GetTime() - incomingWhisperAffinity.t) > 5 then
        incomingWhisperAffinity = nil
        self._incomingWhisperAffinity = nil
    end

    local frameChatType, frameChatTarget, frameChannelName
    if origEditBox then
        local liveFrame = origEditBox.chatFrame
            or (origEditBox.GetParent and origEditBox:GetParent())
        if liveFrame then
            local liveType = liveFrame.chatType
            -- Only trust whisper frame context from true temporary whisper tabs.
            -- Non-temporary frames can momentarily report WHISPER after SendTell,
            -- which would incorrectly override tab/channel selection once.
            if (liveType == "WHISPER" or liveType == "BN_WHISPER")
                and not liveFrame.isTemporary then
                liveType = nil
            end
            frameChatType = liveType
            -- SanitizeTarget: chatTarget can be a secret value under forced
            -- addon restrictions; downstream code compares/normalises it.
            frameChatTarget = Utils:SanitizeTarget(liveFrame.chatTarget)
            if not frameChatTarget
                and (liveType == "WHISPER" or liveType == "BN_WHISPER") then
                -- |K-token/secret chatTarget on whisper tabs: the helper
                -- resolves a numeric BNet account ID when possible.
                local _, wtTarget = self:ResolveWhisperFrameTarget(liveFrame)
                frameChatTarget = wtTarget
            end
            if frameChatType == "CHANNEL" and frameChatTarget then
                frameChannelName = ResolveChannelName(tonumber(frameChatTarget))
            end
        end
    end

    -- Fallback for IM/undocked whisper windows: if attribute cache missed the
    -- target this frame, prefer the chatFrame's live chatType/chatTarget over
    -- LastUsed so active DM tabs don't collapse back to SAY.
    -- Classic-mode opens always land on the main editbox, so when the box's
    -- own frame has no target also consult the chat window the user is
    -- actually looking at (selected window / dock-selected tab).  Only
    -- whisper context is adopted from those — channel stickiness stays
    -- scoped to the box's own frame.
    if not blizzHasTarget then
        local ownFrame = origEditBox
            and (origEditBox.chatFrame
                or (origEditBox.GetParent and origEditBox:GetParent()))
        local candidates = {}
        if ownFrame then candidates[#candidates + 1] = ownFrame end
        if _G.SELECTED_CHAT_FRAME then candidates[#candidates + 1] = _G.SELECTED_CHAT_FRAME end
        if GENERAL_CHAT_DOCK and FCFDock_GetSelectedWindow then
            local ok, dockSel = pcall(FCFDock_GetSelectedWindow, GENERAL_CHAT_DOCK)
            if ok and dockSel then candidates[#candidates + 1] = dockSel end
        end

        local seen = {}
        for _, liveFrame in ipairs(candidates) do
            if liveFrame and not seen[liveFrame] then
                seen[liveFrame] = true
                -- Frames other than the editbox's own must be visible so a
                -- minimized/hidden whisper tab can't hijack a normal open.
                if liveFrame == ownFrame
                    or (liveFrame.IsShown and liveFrame:IsShown()) then
                    local liveType, liveTarget = self:ResolveWhisperFrameTarget(liveFrame)
                    if liveType and liveTarget then
                        blizzType = liveType
                        blizzTell = liveTarget
                        blizzHasTarget = true
                        break
                    end
                    if liveFrame == ownFrame then
                        local ct = liveFrame.chatType
                        local cv = Utils:SanitizeTarget(liveFrame.chatTarget)
                        if ct == "CHANNEL" and cv and cv ~= "" then
                            blizzType = "CHANNEL"
                            blizzChan = cv
                            blizzHasTarget = true
                            break
                        end
                    end
                end
            end
        end
    end

    -- Priority for picking the channel on open:
    --   0. Re-Whisper keybind: primed by our ReplyTell2 hook immediately
    --      before this Show fires. Consumed once and cleared.
    --   1. Blizzard-provided whisper/channel target (reply key, name-click,
    --      Contacts list, etc.): always honoured.
    --   1b. Explicit channel selection (channel link / chat menu / typed
    --      slash): overrides LastUsed sticky for this open only.
    --   2. Lockdown draft: restore the channel used mid-combat.
    --   3. LastUsed sticky: last channel the user chose.
    --   4. Blizzard's editbox type (no specific target) or SAY fallback.
    -- (Former #1 pending re-whisper priority was removed with the
    -- ReplyTell2 hook.)
    local lockSavedDraft = type(self._lockdown) == "table" and self._lockdown.savedDraft == true
    local policy = YapperTable.ChannelPolicy
    local resolvedSelection
    if policy and type(policy.ResolveOpenSelection) == "function" then
        resolvedSelection = policy:ResolveOpenSelection({
            pendingTabSwitch = pendingTabSwitch,
            explicitChannel = explicitChannel,
            lockSavedDraft = lockSavedDraft,
            blizzHasTarget = blizzHasTarget,
            blizzType = blizzType,
            blizzTell = blizzTell,
            blizzChan = blizzChan,
            blizzLang = blizzLang,
            lastUsed = lastUsed,
            frameChatType = frameChatType,
            frameChatTarget = frameChatTarget,
            frameChannelName = frameChannelName,
            incomingWhisperAffinity = incomingWhisperAffinity,
            now = GetTime(),
            existingSelection = {
                chatType = self.ChatType,
                target = Utils:SanitizeTarget(self.Target),
                language = self.Language,
                channelName = self.ChannelName,
            },
        })
    end

    if incomingWhisperAffinity and resolvedSelection then
        local affinityTarget = incomingWhisperAffinity.target
        local isResolvedWhisper = (resolvedSelection.chatType == "WHISPER"
            or resolvedSelection.chatType == "BN_WHISPER")
        if isResolvedWhisper and affinityTarget and resolvedSelection.target == affinityTarget then
            self._incomingWhisperAffinity = nil
        end
    end

    if resolvedSelection then
        self.ChatType = resolvedSelection.chatType
        self.Language = resolvedSelection.language
        self.Target = resolvedSelection.target
        self._secureReplySource = nil
        self.ChannelName = resolvedSelection.channelName
    elseif pendingTabSwitch and pendingTabSwitch.chatType then
        -- Fallback mirrors the existing priority path.
        self.ChatType = pendingTabSwitch.chatType
        self.Language = pendingTabSwitch.language
            or blizzLang or (self.LastUsed and self.LastUsed.language) or nil
        self.Target = pendingTabSwitch.target
        self._secureReplySource = nil
        self.ChannelName = pendingTabSwitch.channelName
    else
        self.ChatType = (self.LastUsed and self.LastUsed.chatType)
            or blizzType
            or "SAY"
        self.Language = blizzLang
            or (self.LastUsed and self.LastUsed.language)
            or nil
        self.Target = (self.LastUsed and self.LastUsed.target)
            or blizzTell or blizzChan
            or nil
        self._secureReplySource = nil
    end

    -- Safety net: pseudo-types like VOICE_TEXT (transcription box) and
    -- PET_BATTLE_COMBAT_LOG are never valid compose targets; they can leak
    -- in through attribute caches, frame context, or sticky state.
    local sendablePolicy = YapperTable.ChannelPolicy
    if sendablePolicy and type(sendablePolicy.IsSendableChatType) == "function"
        and not sendablePolicy:IsSendableChatType(self.ChatType) then
        self.ChatType = "SAY"
        self.Target = nil
        self._secureReplySource = nil
        self.ChannelName = nil
    end

    -- Safety net: non-target chat types must not carry stale whisper/channel targets.
    if self.ChatType ~= "WHISPER" and self.ChatType ~= "BN_WHISPER" and self.ChatType ~= "CHANNEL" then
        self.Target = nil
        self._secureReplySource = nil
        self.ChannelName = nil
    end

    -- Smartly switch from Party/Raid to Instance if the Home group is missing.
    local resolvedCT = self:GetResolvedChatType(self.ChatType)
    if resolvedCT ~= self.ChatType then
        self.ChatType = resolvedCT
        self.Target   = nil
        self._secureReplySource = nil
    end

    -- Safeguard: Never open in a whisper state without a target.
    if (self.ChatType == "WHISPER" or self.ChatType == "BN_WHISPER") and (not self.Target or self.Target == "") then
        self.ChatType = "SAY"
        self.Target   = nil
        self._secureReplySource = nil
    end

    -- Validate channel availability (e.g. you left the party/raid/instance).
    if not self:IsChatTypeAvailable(self.ChatType) then
        self.ChatType = "SAY"
        self.Target   = nil
        self._secureReplySource = nil
    end

    -- Validate channel (might have been removed since last session).
    if self.ChatType == "CHANNEL" and self.Target then
        local num = tonumber(self.Target)
        if num then
            local resolved = ResolveChannelName(num)
            if resolved then
                self.ChannelName = resolved
            else
                -- Channel gone: fall back to SAY.
                self.ChatType    = "SAY"
                self.Target      = nil
                self._secureReplySource = nil
                self.ChannelName = nil
            end
        end
    end

    -- Position the overlay with absolute coordinates in the parent's space
    -- rather than anchoring to the original editbox. Avoids coordinate-space
    -- drift when the chat frame/editbox has a non-1 effective scale (4K
    -- scaling, chat addons).
    local overlay = self.Overlay
    local cfg = YapperTable.Config.EditBox or {}
    local wasShown = overlay:IsShown()

    -- Track whether we're anchored from the top edge (tall-font mode) so
    -- fullscreen-aware parent changes re-anchor correctly.
    local anchorTop = false
    overlay._yapperReposition = function()
        if self.Overlay and self.OrigEditBox then
            RepositionOverlay(self.Overlay, self.OrigEditBox, anchorTop)
        end
    end

    RepositionOverlay(overlay, origEditBox)
    local repositionCache = self._repositionCache
    local origWidth = repositionCache and repositionCache.editBox == origEditBox
        and repositionCache.origWidth or 32
    local origHeight = repositionCache and repositionCache.editBox == origEditBox
        and repositionCache.origHeight or 32
    overlay:SetWidth(origWidth)
    overlay:SetHeight(origHeight)
    overlay:Show()  -- ensure visible (CEBE may have hidden it on close)

    -- The edit widget's visibility is owned by the overlay frame; foreign
    -- active-window bookkeeping can still clear its shown flag (im-mode
    -- SetLastActiveWindow -> previousValue:Hide(), addon
    -- ACTIVE_CHAT_EDIT_BOX:Hide()). A hidden editbox still takes focus
    -- and fires OnEnterPressed -- that is how the invisible-typing bug
    -- presented -- so re-assert here.
    if self.OverlayEdit and self.OverlayEdit.Show then
        self.OverlayEdit:Show()
    end

    -- Font: config overrides Blizzard's; otherwise inherit.
    local cfgFace  = cfg.FontFace
    local cfgSize  = cfg.FontSize or 0
    local cfgFlags = cfg.FontFlags or ""

    if cfgFace or cfgSize > 0 then
        local baseFace, baseSize, baseFlags = origEditBox:GetFont()
        local face                          = cfgFace or baseFace
        local size                          = cfgSize > 0 and cfgSize or baseSize
        local flags                         = (cfgFlags ~= "") and cfgFlags or baseFlags
        Utils:SetFontIfChanged(self.OverlayEdit, face, size, flags)
    else
        local face, size, flags = origEditBox:GetFont()
        Utils:SetFontIfChanged(self.OverlayEdit, face, size, flags)
    end

    -- The overlay must be tall enough for the chosen font.
    local _, activeSize = self.OverlayEdit:GetFont()
    if not IsUsableGeometryValue(activeSize) then
        activeSize = 14
    end
    local fontPad       = cfg.FontPad or 8
    local fontNeeded    = activeSize + fontPad
    local blizzH        = origHeight
    local minH          = (cfg.MinHeight and cfg.MinHeight > 0) and cfg.MinHeight or blizzH
    local finalH        = math_max(minH, fontNeeded)
    if finalH > blizzH then
        overlay:ClearAllPoints()
        anchorTop = true
        RepositionOverlay(overlay, origEditBox, true)
        overlay:SetWidth(origWidth)
        overlay:SetHeight(finalH)
    end

    -- Stay on top of the original.
    local rawOrigLevel = origEditBox:GetFrameLevel()
    local origLevel = IsUsableGeometryValue(rawOrigLevel) and rawOrigLevel or 0
    overlay:SetFrameLevel(origLevel + 5)

    if cfg.UseBlizzardSkinProxy == true then
        -- Proxy mode: keep Blizzard's editbox visible underneath.
        pcall(function() self:ApplyProxyMode(origEditBox) end)
    else
        -- Otherwise hide it when configured.
        if cfg.HideBlizzardEditbox == true then
            if origEditBox and origEditBox.Hide then
                pcall(function() origEditBox:Hide() end)
            end
        end
    end

    do
        local activeThemeOnShow = YapperTable.Theme and YapperTable.Theme:GetTheme()
        local borderOnShow      = activeThemeOnShow and activeThemeOnShow.border == true
        local padOnShow         = (borderOnShow and overlay.BorderPad) or 0
        if YapperTable.EditBoxHooksCore and YapperTable.EditBoxHooksCore.RefreshOverlayVisuals then
            YapperTable.EditBoxHooksCore.RefreshOverlayVisuals(self, cfg, borderOnShow, padOnShow)
        end
    end

    -- Text: restore draft if available, otherwise use Blizzard's text.
    local draftText
    local draftMultiline = false
    if (lockSavedDraft or not blizzHasTarget) and YapperTable.History then
        local text, draftType, draftTarget, isML = YapperTable.History:GetDraft()
        if text then
            draftText = text
            draftMultiline = isML or false
            if draftType then self.ChatType = draftType end
            if draftTarget then self.Target = draftTarget end
            self._secureReplySource = nil
            YapperTable.History:MarkDirty(false)
            -- Lockdown drafts are one-shot recovery payloads.
            if lockSavedDraft and type(self._lockdown) == "table" then
                self._lockdown.savedDraft = false
            end
            YapperTable.Utils:VerbosePrint("Draft recovered: " ..
                #text .. " chars" .. (draftMultiline and " (multiline)" or "") .. ".")
        end
    end

    -- Carry over text Blizzard pre-populated on the native editbox (chat
    -- links, whisper prefills from friend-list clicks).
    local externalText
    if blizzText and blizzText ~= "" then
        if not (blizzHasTarget and IsWhisperSlashPrefill(blizzText)) then
            local preTarget, preRemainder = ParseWhisperSlash(blizzText)
            if preTarget and not blizzHasTarget then
                self.ChatType = "WHISPER"
                self.Target = preTarget
                self._secureReplySource = nil
                externalText = preRemainder
            else
                externalText = blizzText
            end
        end
    end

    -- Combine draft, existing overlay text, and external text.
    -- Canonical read: the overlay may retain recolour escapes across a
    -- hide/show cycle, and the find/concat dedupe below assumes both sides
    -- are escape-free.
    local existingText = YapperTable.Recolour.CanonicalText(self.OverlayEdit)
    local finalText = draftText or ""
    if existingText ~= "" then
        if not draftText then
            finalText = existingText
        elseif not string.find(draftText, existingText, 1, true) then
            finalText = existingText .. draftText
        end
    end

    if externalText and externalText ~= "" then
        if not draftText then
            finalText = externalText
        elseif not string.find(finalText, externalText, 1, true) then
            finalText = finalText .. externalText
        end
    end

    -- Restore a draft if found; otherwise only clear the box when coming
    -- from a hidden state -- avoids wiping text when refocusing an
    -- already-visible overlay. A secret finalText (latched draft, poisoned
    -- overlay remainder) is dropped rather than written into our box.
    if Utils:IsSecret(finalText) then
        finalText = ""
    end
    if not wasShown then
        self.OverlayEdit:SetText(finalText)
    elseif draftText and existingText == "" then
        self.OverlayEdit:SetText(finalText)
    end

    if finalText then
        self.OverlayEdit:SetCursorPosition(#finalText)
    end
    self:RefreshLabel()

    -- A recovered multiline draft goes straight back into multiline so
    -- hard newlines are preserved.
    if draftMultiline and draftText and YapperTable.Multiline
        and type(YapperTable.Multiline.Enter) == "function" then
        YapperTable.Multiline:Enter(
            draftText, self.ChatType, nil, self.Target)
    end

    -- Clear Blizzard's backing editbox so stale text doesn't carry over.
    if origEditBox and origEditBox.SetText then
        origEditBox:SetText("")
    end

    -- Clear stale bypass state so subsequent Shows don't short-circuit.
    if YapperTable.EditBoxHooksCore and YapperTable.EditBoxHooksCore.BypassEditBox then
        if YapperTable.EditBoxHooksCore.BypassEditBox() then
            YapperTable.EditBoxHooksCore.SetBypassEditBox(nil)
        end
    end

    -- Focus the overlay; addons like Chattynator can steal focus back via
    -- DeactivateChat hooks, so we reclaim on the next frame below.
    if self.OverlayEdit and type(self.OverlayEdit.SetFocus) == "function" then
        self.OverlayEdit:SetFocus()
    end
    if State and not State:IsMultiline() then
        State:ToEditing()
    end

    -- API callback: notify external addons that editbox is shown.
    FireAPIEvent("EDITBOX_SHOW", self.ChatType, self.Target)

    -- The onboarding hint is session-only and belongs to the single-line
    -- overlay; a recovered multiline draft transitions immediately, so gate
    -- on state to skip it in that path.
    if not (State and State:IsMultiline())
        and type(self.ShowMultilineHint) == "function" then
        self:ShowMultilineHint()
    end

    local shownOverlay = self.Overlay
    local shownOverlayEdit = self.OverlayEdit
    C_Timer.After(0, function()
        -- IsShown/HasFocus can be secret under addon restrictions;
        -- reclaim focus only when it is verifiably absent.
        if Utils:SafeWidgetBoolean(shownOverlay, "IsShown") == true
            and Utils:SafeWidgetBoolean(shownOverlayEdit, "HasFocus") == false
            and type(shownOverlayEdit.SetFocus) == "function" then
            shownOverlayEdit:SetFocus()
        end
    end)

end

function EditBox:Hide(isHandoff)
    local prevOrig = self.OrigEditBox
    -- _overlayUnfocused removed: focus state lives in _focusHandlers.

    -- Restore Blizzard's native compatibility functions before the hide/
    -- deactivation lifecycle runs without our overlay active.
    if type(self.SetChatCompatibilityEnabled) == "function" then
        self:SetChatCompatibilityEnabled(false)
    end

    -- Proxy mode: restore the original Blizzard editbox to its
    -- pre-Yapper state (mouse, header visibility, shown/hidden).
    -- Safe to call when proxy mode wasn't active.
    if self.RestoreProxyMode then
        pcall(function() self:RestoreProxyMode() end)
    end

    -- Undo the attributes SyncAttributesToBlizzard pushed onto the Blizzard
    -- box. MUST run before DeactivateChat (below) and any visibility change
    -- that could trigger Blizzard's Deactivate/ClearChat/UpdateHeader chain:
    -- a tainted tellTarget left behind makes UpdateHeader do arithmetic on
    -- a (secret) value under tainted execution and error (issue #57).
    -- Skip during handoff (we're restoring the Blizzard box). Gate on the
    -- broad restriction check -- tainted SetAttribute writes under ANY
    -- enforced restriction latch the attributes as secrets, which poisons
    -- Blizzard's UpdateHeader/Deactivate chain permanently (#876).
    if not isHandoff
        and self.ResetSyncedAttributes
        and not (YapperTable and YapperTable.Utils and YapperTable.Utils:IsRestricted()) then
        pcall(function() self:ResetSyncedAttributes() end)
    end

    -- Deactivate the Blizzard editbox so it clears text and stops input.
    -- During handoff/lockdown, or when the native whisper target is secret,
    -- DeactivateChat can enter UpdateHeader from tainted code and do
    -- arithmetic on secret geometry -- leave native ownership to Blizzard.
    local canDeactivate = not isHandoff
        and not (YapperTable and YapperTable.Utils and YapperTable.Utils:IsRestricted())
    if canDeactivate and prevOrig and prevOrig.GetAttribute then
        local ok, nativeTarget = pcall(function() return prevOrig:GetAttribute("tellTarget") end)
        if not ok or (nativeTarget and Utils:IsSecret(nativeTarget)) then
            canDeactivate = false
        end
    end
    if canDeactivate and prevOrig then
        pcall(function() ChatFrameUtil.DeactivateChat(prevOrig) end)
    end

    if self.Overlay then
        self.Overlay:Hide()
    end

    -- Clear CHAT_FOCUS_OVERRIDE now that the overlay is hidden. A stale
    -- override pointing at the hidden OverlayEdit makes OpenChat("")
    -- short-circuit without ActivateChat, so ACTIVE_CHAT_EDIT_BOX is never
    -- set and GetActiveWindow() returns nil -- breaking addons using the
    -- OpenChat -> GetActiveWindow -> SendText pattern after Yapper closes.
    if self.UpdateFocusOverride then
        self:UpdateFocusOverride()
    end

    if self.GhostFS then
        self.GhostFS:Hide()
    end

    -- Persist LastUsed for stickiness; PersistLastUsed applies
    -- StickyChannel/StickyGroupChannel rules and per-tab channel memory.
    if self.PersistLastUsed then
        self:PersistLastUsed()
    end

    -- NOTE: _externalWhisperTarget is intentionally NOT cleared here.
    -- PersistLastUsed consumed it, but the draft-save block below also
    -- needs it so an external whisper's binding isn't persisted into a
    -- draft. Cleared after that block.

    -- Auto-save draft on clean close (no text, or user pressed Escape).
    local text = self.OverlayEdit and self.OverlayEdit:GetText() or ""
    -- A poisoned (secret) box text can't be operated on at all; treat it as
    -- empty rather than erroring in the strip/match below.
    if Utils:IsSecret(text) then
        text = ""
    end
    -- Strip display-only escapes (spellcheck recolouring) before anything
    -- downstream (draft check, Blizzard handoff) sees it.
    if YapperTable.Utils then
        text = YapperTable.Utils:StripDisplayEscapes(text)
    end
    local trimmed = text:match("^%s*(.-)%s*$") or ""

    local history = YapperTable and YapperTable.History
    if not self._closedClean and trimmed ~= ""
        and type(history) == "table"
        and type(history.SaveDraft) == "function"
        and type(history.MarkDirty) == "function" then
        history:SaveDraft(self.OverlayEdit)
        history:MarkDirty(true)
    end

    -- Cleared after the draft-save block so the draft gate above can see it.
    self._externalWhisperTarget = nil

    -- Clear the lockdown draft flag on normal clean closes; handoff closes
    -- preserve it so the next open can recover.
    if self._closedClean and not isHandoff and type(self._lockdown) == "table" then
        self._lockdown.savedDraft = nil
    end

    self._closedClean = false

    -- NOTE: no draft restore/SetFocus for handoff closes. Every
    -- HandoffToBlizzard call site uses bypassOpen=true ("save draft, press
    -- Enter after combat"), and the not-bypassOpen case is handled inside
    -- HandoffToBlizzard. An unconditional SetFocus here re-activated
    -- Blizzard's editbox right after DeactivateChat closed it, leaving the
    -- proxy-mode skin frame open after every draft-save handoff.

    -- EDITBOX_HIDE callback: notify external addons.
    FireAPIEvent("EDITBOX_HIDE")
end

--- Save draft, close overlay, and notify during lockdown.
--- @param silent boolean: if true, skip the user message
--- @param bypassOpen boolean: if true, skip opening Blizzard's editbox with the draft (default true)
--- @param isMultiline boolean: if true, draft was already saved by multiline mode, skip saving again
function EditBox:HandoffToBlizzard(silent, bypassOpen, isMultiline)
    -- Default bypassOpen to true: don't auto-open Blizzard's editbox during lockdown.
    -- The user can press Enter after lockdown ends to resume typing.
    if bypassOpen == nil then
        bypassOpen = true
    end
    if not self.Overlay or not self.Overlay:IsShown() then
        return
    end
    local text = self.OverlayEdit and self.OverlayEdit:GetText() or ""
    if Utils:IsSecret(text) then
        text = ""
    end
    -- The overlay may carry display-only escapes (spellcheck recolouring);
    -- strip before anything downstream (draft check, Blizzard handoff) sees it.
    if YapperTable.Utils then
        text = YapperTable.Utils:StripDisplayEscapes(text)
    end
    local trimmed = text:match("^%s*(.-)%s*$") or ""

    -- Safe-state sync before the overlay is handed back. Unforced: it only
    -- writes while no restriction is enforced (e.g. the Activating grace
    -- window, where the Handlers event already ran the same sync); once
    -- enforcement lands, tainted attribute writes would latch as secrets,
    -- so the Blizzard box keeps whatever Blizzard wrote (#876).
    if self.SyncAttributesToBlizzard then
        pcall(function() self:SyncAttributesToBlizzard(nil, true) end)
    end

    -- Mark handoff BEFORE UpdateFocusOverride so overlayActive evaluates
    -- false and CHAT_FOCUS_OVERRIDE is cleared. A stale override pointing
    -- at the hidden OverlayEdit makes Blizzard's OpenChat (the lockdown
    -- Enter fallback) focus an invisible editbox and eat the keypress.
    -- This flag also gates the REGEN_ENABLED recovery ticker in Handlers.
    self._lockdown.handedOff = true

    State:ToLockdown()
    self:UpdateFocusOverride()

    -- Centralised lockdown cleanup (cancels timers/tickers).
    self:ClearLockdownState()

    -- Save as dirty draft for recovery on next open; skip when isMultiline
    -- (Multiline:Exit already saved the full text).
    local history = YapperTable and YapperTable.History
    local lockdown = type(self._lockdown) == "table" and self._lockdown or nil
    if text ~= "" and type(history) == "table" and not isMultiline
        and type(history.SaveDraft) == "function"
        and type(history.MarkDirty) == "function" then
        history:SaveDraft(self.OverlayEdit)
        history:MarkDirty(true)
        -- Mark it as a lockdown draft so callers can restore it to
        -- Blizzard's editbox.
        if lockdown then
            lockdown.savedDraft = true
        end
    elseif isMultiline and lockdown then
        lockdown.savedDraft = true
    end

    -- _closedClean stops OnHide from double-saving.
    self._closedClean = true

    -- Close overlay and mark the draft as handed off to Blizzard's flow.
    if self.OverlayEdit then
        self.OverlayEdit:SetText("")
    end
    self:Hide(true)

    -- Optionally notify the user.
    if not silent and trimmed ~= "" then
        YapperTable.Utils:Print("info", "Draft saved. Press Enter after combat ends to resume.")
    end

    -- Optionally restore the draft to Blizzard's editbox immediately.
    if not bypassOpen and self.OrigEditBox and type(self.OrigEditBox.SetText) == "function" then
        local draft = ""
        if type(history) == "table" and type(history.LoadDraft) == "function" then
            draft = history:LoadDraft() or ""
        end
        -- Backstop: Blizzard's editbox must never receive display escapes.
        if YapperTable.Utils then
            draft = YapperTable.Utils:StripDisplayEscapes(draft)
        end
        -- A secret draft would latch the native box's text wholesale.
        if Utils:IsSecret(draft) then
            draft = ""
        end
        self.OrigEditBox:SetText(draft)
        C_Timer.After(0, function()
            local eb = self.OrigEditBox
            if eb and type(eb.SetFocus) == "function" then eb:SetFocus() end
        end)
    end
end

-- ---------------------------------------------------------------------------
-- External whisper routing
-- ---------------------------------------------------------------------------
-- Shared by the ChatFrameUtil.SendTell hook (non-menu callers: chat name
-- left-click, LFG, Professions, Communities, ItemRef) and the unit-popup
-- Menu.ModifyMenu responder in Hooks/UnitPopup.lua (all unit-popup menu
-- whispers). One implementation so the two entry points cannot drift apart
-- or fight.

--- True only for Blizzard's native ChatFrameN editboxes (never our overlay).
function EditBox:IsNativeChatEditBox(eb)
    if not eb or eb == self.OverlayEdit or type(eb.GetName) ~= "function" then
        return false
    end
    local name = eb:GetName()
    return type(name) == "string" and name:match("^ChatFrame%d+EditBox$") ~= nil
end

--- Retarget the already-open overlay onto an external (transient) whisper.
--- Preconditions: the overlay must already be shown and `target` must be a
--- non-empty string or numeric Battle.net account ID. Returns true on success,
--- false if a precondition fails so callers fail fast instead of silently doing
--- nothing.
function EditBox:RetargetOpenWhisper(target, blizzBox, chatType)
    if not (self.Overlay and self.Overlay:IsShown()) then
        return false
    end
    -- SanitizeTarget first: a secret value passes a basic type check but can
    -- error when compared or passed into later routing logic.
    target = Utils:SanitizeTarget(target)
    if (type(target) ~= "string" and type(target) ~= "number") or target == "" then
        return false
    end

    local overlayText = (self.OverlayEdit and self.OverlayEdit:GetText()) or ""

    if self:IsNativeChatEditBox(blizzBox) then
        self:_IMPushActive(blizzBox)
        -- In Classic+IM tab mode SendTell can fire before the destination
        -- box has stable geometry; re-anchoring risks snapping to the wrong
        -- host, so only reanchor outside IM. Show() does the tab/proxy swap.
        if blizzBox ~= self.OrigEditBox and GetCVar("chatStyle") ~= "im" then
            self:Show(blizzBox)
        end
    end

    self.ChatType = chatType or "WHISPER"
    self.Target = target
    self._secureReplySource = nil
    self.ChannelName = nil
    -- Transient external whisper must not become the LastUsed sticky.
    self._externalWhisperTarget = target
    self:RefreshLabel()

    if overlayText ~= "" and self.OverlayEdit then
        self.OverlayEdit:SetText(overlayText)
        self.OverlayEdit:SetCursorPosition(#overlayText)
    end

    if self.OverlayEdit then
        self.OverlayEdit:SetFocus()
    end

    self:EnsureProxyBackgroundShown()
    return true
end

--- Record a message sent through Blizzard's native editbox (lockdown / bypass /
--- handoff fallback) into Yapper's persistent history.  Wired to the
--- `ChatFrame.OnEditBoxPreSendText` EventRegistry event.  Only native
--- ChatFrameEditBoxMixin boxes fire that event; the overlay sends through
--- Yapper's own pipeline and never triggers it, so there is no double-record.
function EditBox:RecordFallbackSend(editBox)
    local History = YapperTable.History
    if not (History and type(History.AddChatHistory) == "function") then
        return
    end
    if not editBox or type(editBox.GetText) ~= "function" then
        return
    end

    local text = editBox:GetText()
    if type(text) ~= "string" or text == "" then
        return
    end

    local utils = YapperTable.Utils
    -- Never read, compare, or store secret values (BN tokens, obfuscated text).
    if utils and utils:IsSecret(text) then
        return
    end
    -- Mirror Blizzard's own send guard: only record when a non-space char exists
    -- (slash commands are already cleared by ParseText before this fires).
    if not text:find("%S") then
        return
    end

    -- Read channel context via the ChatFrameEditBoxBaseMixin getters.
    local chatType = (type(editBox.GetChatType) == "function") and editBox:GetChatType() or nil
    local target
    if chatType == "WHISPER" or chatType == "BN_WHISPER" then
        target = (type(editBox.GetTellTarget) == "function") and editBox:GetTellTarget() or nil
    elseif chatType == "CHANNEL" then
        target = (type(editBox.GetChannelTarget) == "function") and editBox:GetChannelTarget() or nil
    end

    -- Keep the message text but drop unstorable secret channel context.
    if utils then
        target = utils:SanitizeTarget(target)
        if not target and (chatType == "WHISPER" or chatType == "BN_WHISPER" or chatType == "CHANNEL") then
            chatType = nil
        end
    end

    History:AddChatHistory(text, chatType, target)
end

--- Re-apply current config values to a live overlay if visible.
-- @param force boolean: when true, apply regardless of SettingsHaveChanged flag.
function EditBox:ApplyConfigToLiveOverlay(force)
    if not self.Overlay or not self.OverlayEdit then return end
    Utils:VerbosePrint("EditBox:ApplyConfigToLiveOverlay called (force=" .. SafeToString(force) .. ")")

    local localConf = _G.YapperLocalConf
    if type(localConf) ~= "table"
        or type(localConf.System) ~= "table"
        or (localConf.System.SettingsHaveChanged ~= true and not force) then
        return
    end

    local cfg = YapperTable.Config.EditBox or {}

    -- Font
    if cfg.FontFace or (cfg.FontSize and cfg.FontSize > 0) then
        local baseFace, baseSize, baseFlags
        if self.OrigEditBox and self.OrigEditBox.GetFont then
            baseFace, baseSize, baseFlags = self.OrigEditBox:GetFont()
        end

        local _, currentSize = self.OverlayEdit:GetFont()
        local face           = cfg.FontFace or baseFace
        local size           = cfg.FontSize > 0 and cfg.FontSize or baseSize or currentSize or 14
        local flags          = (cfg.FontFlags ~= "") and cfg.FontFlags or baseFlags or ""
        if face then
            self.OverlayEdit:SetFont(face, size, flags)
            if self.ChannelLabel then
                self.ChannelLabel:SetFont(face, size, flags)
            end
        end
    elseif self.OrigEditBox and self.OrigEditBox.GetFontObject then
        local fontObj = self.OrigEditBox:GetFontObject()
        if fontObj then
            self.OverlayEdit:SetFontObject(fontObj)
            if self.ChannelLabel then
                self.ChannelLabel:SetFontObject(fontObj)
            end
        end
    end

    -- Border
    local borderActive = cfg.BorderActive
    if borderActive ~= nil then
        if borderActive then
            self.Overlay.Border:Show()
        else
            self.Overlay.Border:Hide()
        end
    end

    -- Border colour
    local borderColour = cfg.BorderColour
    if borderColour and type(borderColour) == "table" then
        self.Overlay.Border:SetVertexColor(borderColour.r, borderColour.g, borderColour.b, borderColour.a or 1)
    end

    -- Border padding
    local borderPad = cfg.BorderPad
    if borderPad ~= nil then
        self.Overlay.BorderPad = borderPad
    end

    -- Single-pass visual refresh (fills, anchors, text colour, border)
    local pad = (borderActive and self.Overlay.BorderPad) or 0
    RefreshOverlayVisuals(self, cfg, borderActive, pad)

    self:RefreshLabel()
    localConf.System.SettingsHaveChanged = false
end
