--[[
    EditBox/Handlers.lua
    All overlay script handlers (OnTextChanged, OnEnterPressed,
    OnEscapePressed, OnKeyDown, OnHide), event registration, lockdown
    detection, and idle timer management. Focus transitions are tracked
    via EditBox:RegisterFocusHandler signals (see EditBoxCompat.lua) --
    never OnEditFocus* scripts, which would execute inside foreign
    hardware-event stacks and taint them.
]]

local _, YapperTable        = ...
local EditBox               = YapperTable.EditBox
local State                 = YapperTable.State

-- Re-localise shared helpers from hub.
local SLASH_MAP             = EditBox._SLASH_MAP
local GetLastTellTargetInfo = EditBox.GetLastTellTargetInfo
local GetLastToldTargetInfo = EditBox.GetLastToldTargetInfo

-- Resolve from Overlay.lua (loaded before us).
local ResolveChannelName    = EditBox._ResolveChannelName

-- Closure accessors for mutable hub-scoped locals.
local function UserBypassingYapper() return EditBox._UserBypassingYapper() end
local function SetUserBypassingYapper(v) EditBox._SetUserBypassingYapper(v) end

-- Re-localise Lua globals.
local type     = type
local tostring = tostring
local tonumber = tonumber
local strmatch = string.match
local strlower = string.lower
local strbyte  = string.byte

local function SafeToString(value)
    local utils = YapperTable.Utils
    if utils and type(utils.SafeToString) == "function" then
        return utils:SafeToString(value)
    end
    local ok, result = pcall(tostring, value)
    return ok and result or "<unavailable>"
end

function EditBox:SetupOverlayScripts()
    local edit         = self.OverlayEdit
    local frame        = self.Overlay

    -- When true, we're changing text programmatically (skip OnTextChanged).
    local updatingText = false

    -- OnTextChanged: slash-command channel switches ----------------------
    edit:SetScript("OnTextChanged", function(box, isUserInput)
        if updatingText then return end

        local function FireChanged()
            if YapperTable.API then
                YapperTable.API:Fire("EDITBOX_TEXT_CHANGED",
                    YapperTable.Recolour.CanonicalText(box), isUserInput, box)
            end
        end

        if YapperTable.Emotes and YapperTable.Emotes:IsActive() then
            -- Skip spellcheck while emote viewer is active
        elseif YapperTable.Spellcheck and type(YapperTable.Spellcheck.OnTextChanged) == "function" then
            YapperTable.Spellcheck:OnTextChanged(box, isUserInput)
        end
        -- A suggestion applied via numeric hotkey may also inject the digit
        -- into the editbox; strip it before further processing.
        if YapperTable.Spellcheck and YapperTable.Spellcheck._suppressNextChar then
            local sc = YapperTable.Spellcheck
            local textNow = YapperTable.Recolour.CanonicalText(box)
            if sc._expectedText and sc._suppressChar and textNow == (sc._expectedText .. sc._suppressChar) then
                updatingText = true
                box:SetText(sc._expectedText)
                if sc._expectedCursor then box:SetCursorPosition(sc._expectedCursor) end
                updatingText = false
                sc._suppressNextChar = nil
                sc._suppressChar = nil
                sc._expectedText = nil
                sc._expectedCursor = nil
                return
            else
                sc._suppressNextChar = nil
                sc._suppressChar = nil
                sc._expectedText = nil
                sc._expectedCursor = nil
            end
        end
        if not isUserInput then return end

        local text = YapperTable.Recolour.CanonicalText(box)

        if YapperTable.Emotes and YapperTable.Emotes:IsActive() then
            -- Skip autocomplete while emote viewer is active
        elseif YapperTable.Autocomplete and type(YapperTable.Autocomplete.OnTextChanged) == "function" then
            YapperTable.Autocomplete:OnTextChanged(box)
        end

        -- Icon gallery: detect open `{word` pattern and show/hide picker.
        if YapperTable.IconGallery then
            YapperTable.IconGallery:OnTextChanged(box, frame)
        end

        if strbyte(text, 1) ~= 47 then -- '/'
            self.HistoryIndex = nil
            self.HistoryCache = nil
            self.HistoryDraft = nil
            if YapperTable.Emotes then
                YapperTable.Emotes:HideHint()
                YapperTable.Emotes:HideMenu()
            end
            FireChanged()
            return
        end

        if YapperTable.Emotes then
            if text == "/" then
                YapperTable.Emotes:ShowHint(box)
            else
                YapperTable.Emotes:HideHint()
            end

            if YapperTable.Emotes:IsActive() then
                -- Only continue filtering if there's no space yet
                if not string.find(text, " ") then
                    YapperTable.Emotes:FilterMenu(text)
                else
                    YapperTable.Emotes:HideMenu()
                end
            end
        end

        -- Bare numeric channel: "/2 message"
        local num, rest = strmatch(text, "^/(%d+)%s+([%s%S]*)")
        if num then
            local resolved = ResolveChannelName(tonumber(num))
            if resolved then
                self.ChatType    = "CHANNEL"
                self.Target      = num
                self.ChannelName = resolved
                self._secureReplySource = nil
                self.Language    = nil
                updatingText     = true
                box:SetText(rest or "")
                updatingText = false
                self:RefreshLabel()
                box:SetCursorPosition(#(rest or ""))
            end
            FireChanged()
            return
        end

        -- "/cmd rest": need a space before we act.
        local cmd, rest2 = strmatch(text, "^/([%w_]+)%s+([%s%S]*)")
        if not cmd then return end
        cmd = strlower(cmd)

        -- /c, /channel: wait for a space after the channel ID too, so we
        -- don't fire while the user is still typing it.
        if cmd == "c" or cmd == "channel" then
            local ch, remainder = strmatch(rest2 or "", "^(%S+)%s+([%s%S]*)")
            if ch then
                local chNum = tonumber(ch)
                if chNum then
                    local resolved = ResolveChannelName(chNum)
                    if not resolved then return end
                    self.ChatType    = "CHANNEL"
                    self.Target      = tostring(chNum)
                    self.ChannelName = resolved
                else
                    self.ChatType    = "CHANNEL"
                    self.Target      = ch
                    self.ChannelName = nil
                end
                self._secureReplySource = nil
                self.Language = nil
                updatingText = true
                box:SetText(remainder or "")
                updatingText = false
                self:RefreshLabel()
                box:SetCursorPosition(#(remainder or ""))
            end
            FireChanged()
            return
        end

        if cmd == "w" or cmd == "whisper" or cmd == "tell" or cmd == "t"
            or cmd == "cw" or cmd == "send" or cmd == "charwhisper" then
            local target, remainder
            if YapperTable.Utils and YapperTable.Utils.HasRegionalUniqueNames
                and YapperTable.Utils:HasRegionalUniqueNames()
                and EditBox.ExtractRegionalWhisperTarget then
                -- Forever parity: a bare space cannot terminate the target;
                -- wait for the surname boundary, mirroring Blizzard's
                -- ExtractTellTarget.
                target, remainder = EditBox.ExtractRegionalWhisperTarget(rest2)
            else
                target, remainder = strmatch(rest2 or "", "^(%S+)%s+([%s%S]*)")
            end
            if target then
                self.ChatType = "WHISPER"
                self.Target   = target
                self._secureReplySource = nil
                self.Language = nil
                updatingText  = true
                box:SetText(remainder or "")
                updatingText = false
                self:RefreshLabel()
                box:SetCursorPosition(#(remainder or ""))
            end
            FireChanged()
            return
        end

        if cmd == "r" or cmd == "reply" then
            local lastType, lastTell = GetLastTellTargetInfo()
            if lastTell and lastTell ~= "" then
                self.ChatType = lastType
                self.Target   = lastTell
                self._secureReplySource = nil
                self.Language = nil
                updatingText  = true
                box:SetText(rest2 or "")
                updatingText = false
                self:RefreshLabel()
                box:SetCursorPosition(#(rest2 or ""))
            end
            FireChanged()
            return
        end

        if cmd == "r2" or cmd == "rewhisper" then
            local lastType, lastTold = GetLastToldTargetInfo()
            if lastTold and lastTold ~= "" then
                self.ChatType = lastType
                self.Target   = lastTold
                self._secureReplySource = nil
                self.Language = nil
                updatingText  = true
                box:SetText(rest2 or "")
                updatingText = false
                self:RefreshLabel()
                box:SetCursorPosition(#(rest2 or ""))
            end
            FireChanged()
            return
        end

        if SLASH_MAP[cmd] then
            local ct = SLASH_MAP[cmd]

            -- Blizzard-style fallbacks: instance -> home raid/party;
            -- party/raid -> instance group when the home group is missing.
            if ct == "INSTANCE_CHAT" then
                if not IsInGroup(LE_PARTY_CATEGORY_INSTANCE) then
                    if IsInRaid(LE_PARTY_CATEGORY_HOME) then
                        ct = "RAID"
                    elseif IsInGroup(LE_PARTY_CATEGORY_HOME) then
                        ct = "PARTY"
                    end
                end
            elseif ct == "PARTY" or ct == "PARTY_LEADER" then
                if not IsInGroup(LE_PARTY_CATEGORY_HOME) and IsInGroup(LE_PARTY_CATEGORY_INSTANCE) then
                    ct = "INSTANCE_CHAT"
                end
            elseif ct == "RAID" or ct == "RAID_LEADER" then
                if not IsInRaid(LE_PARTY_CATEGORY_HOME) and IsInRaid(LE_PARTY_CATEGORY_INSTANCE) then
                    ct = "INSTANCE_CHAT"
                end
            end

            self.ChatType = ct
            self.Target   = nil
            self._secureReplySource = nil
            updatingText  = true
            box:SetText(rest2 or "")
            updatingText = false
            self:RefreshLabel()
            box:SetCursorPosition(#(rest2 or ""))
            FireChanged()
            return
        end

        FireChanged()
    end)

    edit:SetScript("OnEnterPressed", function(box)
        if State and State:GetFlag("SuppressNextEnter") then
            State:SetFlag("SuppressNextEnter", false)
            return
        end
        -- Shift+Enter is consumed by OnKeyDown to enter multiline mode.
        -- Guard here too in case the key event fires OnEnterPressed anyway.
        if IsShiftKeyDown() then return end

        -- Canonical read: display text may carry recolour escapes, which must
        -- not reach slash parsing, the send path, or Blizzard's history lines.
        local text = YapperTable.Recolour.CanonicalText(box)
        local first = text:find("%S")
        local trimmed = first and text:sub(first, text:find("%s*$", first) - 1) or ""

        if trimmed == "" then
            if self._openedFromBnetTransition
                and self.ChatType
                and self.ChatType ~= "BN_WHISPER" then
                self._preferStickyAfterBnet = true
            end
            self._closedClean = true
            if YapperTable.History then
                YapperTable.History:ClearDraft(box)
            end
            self:PersistLastUsed()
            self:Hide()
            return
        end

        -- Slash commands that OnTextChanged skipped (it waits for a trailing
        -- space) are resolved here before unknowns forward to Blizzard.
        if strbyte(trimmed, 1) == 47 then -- '/'
            local enterCmd, enterRest = strmatch(trimmed, "^/([%w_]+)%s*([%s%S]*)")
            if enterCmd then
                enterCmd = strlower(enterCmd)

                if enterCmd == "w" or enterCmd == "whisper"
                    or enterCmd == "tell" or enterCmd == "t"
                    or enterCmd == "cw" or enterCmd == "send" or enterCmd == "charwhisper" then
                    local target
                    if YapperTable.Utils and YapperTable.Utils.HasRegionalUniqueNames
                        and YapperTable.Utils:HasRegionalUniqueNames()
                        and EditBox.ExtractRegionalWhisperTarget then
                        -- Forever: Enter commits, so pad a trailing space to
                        -- let the extractor's boundary rule close the surname.
                        target = EditBox.ExtractRegionalWhisperTarget((enterRest or "") .. " ")
                        if not target then
                            local whole = (enterRest or ""):match("^%s*(.-)%s*$")
                            if whole ~= "" then target = whole end
                        end
                    else
                        target = strmatch(enterRest or "", "^(%S+)")
                    end
                    if target then
                        self.ChatType = "WHISPER"
                        self.Target   = target
                        self._secureReplySource = nil
                        self.Language = nil
                        -- Deactivating the native box suppresses Blizzard's
                        -- ghost editbox when switching to whisper. Under
                        -- enforcement the Deactivate chain touches native
                        -- state that can latch secrets -- skip it.
                        local eb      = self.OrigEditBox
                        if eb and eb.Deactivate
                            and not (YapperTable.Utils and YapperTable.Utils:IsChatOrAnyRestriction())
                            and YapperTable.Utils:SafeWidgetBoolean(eb, "IsShown") == true then
                            eb:Deactivate()
                        end
                        box:SetText("")
                        updatingText = false
                        self:RefreshLabel()
                        -- Don't close: user now has an empty whisper box.
                        return
                    end
                end

                if enterCmd == "r" or enterCmd == "reply" then
                    local lastType, lastTell = GetLastTellTargetInfo()
                    if lastTell and lastTell ~= "" then
                        self.ChatType = lastType
                        self.Target   = lastTell
                        self._secureReplySource = nil
                        self.Language = nil
                        updatingText  = true
                        box:SetText(enterRest or "")
                        updatingText = false
                        self:RefreshLabel()
                        box:SetCursorPosition(#(enterRest or ""))
                        return
                    end
                end

                if enterCmd == "r2" or enterCmd == "rewhisper" then
                    local lastType, lastTold = GetLastToldTargetInfo()
                    if lastTold and lastTold ~= "" then
                        self.ChatType = lastType
                        self.Target   = lastTold
                        self._secureReplySource = nil
                        self.Language = nil
                        updatingText  = true
                        box:SetText(enterRest or "")
                        updatingText = false
                        self:RefreshLabel()
                        box:SetCursorPosition(#(enterRest or ""))
                        return
                    end
                end

                if enterCmd == "c" or enterCmd == "channel" then
                    local ch = strmatch(enterRest or "", "^(%S+)")
                    if ch then
                        local chNum = tonumber(ch)
                        if chNum then
                            local resolved = ResolveChannelName(chNum)
                            if resolved then
                                self.ChatType    = "CHANNEL"
                                self.Target      = tostring(chNum)
                                self.ChannelName = resolved
                                self._secureReplySource = nil
                                self.Language    = nil
                                updatingText     = true
                                box:SetText("")
                                updatingText = false
                                self:RefreshLabel()
                                return
                            end
                        else
                            self.ChatType    = "CHANNEL"
                            self.Target      = ch
                            self.ChannelName = nil
                            self._secureReplySource = nil
                            self.Language    = nil
                            updatingText     = true
                            box:SetText("")
                            updatingText = false
                            self:RefreshLabel()
                            return
                        end
                    end
                end

                if SLASH_MAP[enterCmd] then
                    local ct = SLASH_MAP[enterCmd]

                    -- Same Blizzard-style group fallbacks as OnTextChanged.
                    if ct == "INSTANCE_CHAT" then
                        if not IsInGroup(LE_PARTY_CATEGORY_INSTANCE) then
                            if IsInRaid(LE_PARTY_CATEGORY_HOME) then
                                ct = "RAID"
                            elseif IsInGroup(LE_PARTY_CATEGORY_HOME) then
                                ct = "PARTY"
                            end
                        end
                    elseif ct == "PARTY" or ct == "PARTY_LEADER" then
                        if not IsInGroup(LE_PARTY_CATEGORY_HOME) and IsInGroup(LE_PARTY_CATEGORY_INSTANCE) then
                            ct = "INSTANCE_CHAT"
                        end
                    elseif ct == "RAID" or ct == "RAID_LEADER" then
                        if not IsInRaid(LE_PARTY_CATEGORY_HOME) and IsInRaid(LE_PARTY_CATEGORY_INSTANCE) then
                            ct = "INSTANCE_CHAT"
                        end
                    end

                    self.ChatType = ct
                    self.Target   = nil
                    self._secureReplySource = nil
                    self.Language = nil
                    updatingText  = true
                    box:SetText(enterRest or "")
                    updatingText = false
                    self:RefreshLabel()
                    box:SetCursorPosition(#(enterRest or ""))
                    if (enterRest or "") == "" then
                        return
                    end
                    -- Text after the command: fall through to send.
                end
            end

            if strbyte(trimmed, 1) == 47 then -- '/'
                self._closedClean = true
                if YapperTable.History then
                    YapperTable.History:ClearDraft(box)
                    -- Add regular slash commands to history (no channel context).
                    YapperTable.History:AddChatHistory(trimmed, nil, nil)
                end
                self:ForwardSlashCommand(trimmed)
                box:SetText("") -- Clear the box before hiding to prevent zombie drafts
                self:Hide()
                return
            end
        end

        -- Already in lockdown before this send: save draft and hand off.
        -- (A lockdown starting mid-typing is handled by the event path below.)
        -- Verified against the messaging verdict itself: the regime probes
        -- can transiently read locked while InChatMessagingLockdown is
        -- still false, and drafting on such a transient ate sends with no
        -- combat happening.
        if YapperTable.Utils and YapperTable.Utils.IsChatMessagingLockdown
            and YapperTable.Utils:IsChatMessagingLockdown() then
            YapperTable.Utils:DebugPrint("OnEnterPressed: messaging lockdown verified - handing off.",
                YapperTable.Utils:DebugLockdownSnapshot())
            self:HandoffToBlizzard()
            return
        end

        -- Manual bypass: hand off to Blizzard.
        if UserBypassingYapper() then
            YapperTable.Utils:DebugPrint("OnEnterPressed: UserBypassingYapper=true, calling HandoffToBlizzard")
            SetUserBypassingYapper(false)
            self:HandoffToBlizzard()
            return
        end

        -- Accept an open (or just-applied) suggestion instead of sending.
        -- OnKeyDown may already have applied and hidden the panel, so also
        -- check the transient _justAppliedSuggestion flag.
        if YapperTable.Spellcheck and type(YapperTable.Spellcheck.IsSuggestionOpen) == "function" then
            local sc = YapperTable.Spellcheck
            if sc:IsSuggestionOpen() or sc._justAppliedSuggestion then
                local idx = sc.ActiveIndex or 1
                if type(sc.ApplySuggestion) == "function" then
                    sc:ApplySuggestion(idx)
                end
                sc._justAppliedSuggestion = nil
                return
            end
        end

        if type(self.SyncLanguageFromNative) == "function" then
            self:SyncLanguageFromNative()
        end

        local chatType = self.ChatType or "SAY"
        local lang = YapperTable.Core:GetCharacterLanguage(self.Language or (self.LastUsed and self.LastUsed.language))

        -- Reply-keybind compositions may consult Blizzard's remembered
        -- target. For character whispers the selected compose target
        -- remains authoritative. Blizzard-sourced does not mean untainted
        -- execution; BN token recovery follows its own path.
        local target = self.Target
        local isSecure = false
        if chatType == "WHISPER" or chatType == "BN_WHISPER" then
            target, isSecure = self:ResolveWhisperTarget(chatType, self._secureReplySource, self.Target)
        end

        YapperTable.Utils:DebugPrint("OnEnterPressed: SENDING text=" .. SafeToString(trimmed):sub(1,40) .. ", chatType=" .. SafeToString(chatType) .. ", secure=" .. SafeToString(isSecure))

        local didSend = true
        if self.OnSend then
            didSend = (self.OnSend(trimmed, chatType, lang, target) ~= false)
        else
            C_ChatInfo.SendChatMessage(trimmed, chatType, lang, target)
        end

        -- Vetoed send (e.g. lockdown flipped between the guard and dispatch):
        -- keep the compose state; handoff was handled downstream.
        if not didSend then
            return
        end

        -- Keep the existing Blizzard-sourced outgoing-reply bookkeeping
        -- policy. This provenance gate does not make the native setter
        -- call untainted.
        if (chatType == "WHISPER" or chatType == "BN_WHISPER") and isSecure then
            local sentTarget = YapperTable.Utils and YapperTable.Utils:SanitizeTarget(target) or nil
            if sentTarget and sentTarget ~= "" then
                self:AddReplyTarget(sentTarget, chatType)
                -- Skip the shared-history write under enforcement: a tainted
                -- write into chatEditLastTold latches as a secret and makes
                -- Blizzard's next ReplyTell -> SetTellTarget -> UpdateHeader
                -- chain error permanently (#876).
                if not (YapperTable.Utils and YapperTable.Utils:IsChatOrAnyRestriction()) then
                    pcall(ChatFrameUtil.SetLastToldTarget, sentTarget, chatType)
                end
            end
            -- Replace the Yapper-stored target with the secure one so
            -- LastUsed doesn't retain a tainted copy.
            self.Target = target
        end

        if self.OrigEditBox
            and not (YapperTable.Utils and YapperTable.Utils:IsChatOrAnyRestriction()) then
            self.OrigEditBox:AddHistoryLine(text)
        end

        self._closedClean = true
        if YapperTable.History then
            YapperTable.History:ClearDraft(box)
        end
        box:SetText("") -- clear before Hide to prevent zombie drafts
        self:PersistLastUsed()
        self:Hide()
    end)

    edit:SetScript("OnEscapePressed", function(box)
        -- If icon gallery is open, close it and stay.
        if YapperTable.IconGallery and YapperTable.IconGallery.Active then
            YapperTable.IconGallery:Hide()
            return
        end
        -- If emote menu is open, close it and stay.
        if YapperTable.Emotes and YapperTable.Emotes:IsActive() then
            YapperTable.Emotes:HideMenu()
            return
        end
        -- Suggestions open: close only them so ESC doesn't nuke the overlay.
        if YapperTable.Spellcheck and type(YapperTable.Spellcheck.IsSuggestionOpen) == "function"
            and YapperTable.Spellcheck:IsSuggestionOpen() then
            YapperTable.Spellcheck:HideSuggestions()
            return
        end
        local text = YapperTable.Recolour.CanonicalText(box)
        local cfg = YapperTable.Config and YapperTable.Config.EditBox or {}
        local recoverOnEscape = (cfg.RecoverOnEscape == true)
        if text == "" then
            self._closedClean = true
            if YapperTable.History then
                YapperTable.History:ClearDraft(box)
            end
        else
            if recoverOnEscape then
                -- Bailed with text: keep it, OnHide saves the draft.
                self._closedClean = false
            else
                -- Save to history, but do not keep a draft.
                if YapperTable.History then
                    YapperTable.History:AddChatHistory(text, self.ChatType, self.Target)
                    YapperTable.History:MarkDirty(false)
                end
                self._closedClean = true
                -- One-shot hint at the moment the draft was discarded.
                if type(self.ShowRecoverHint) == "function" then
                    self:ShowRecoverHint()
                end
            end
        end
        box:SetText("")
        self:Hide()
    end)

    edit:HookScript("OnCursorChanged", function(box, x, y, w, h)
        if YapperTable.Spellcheck and type(YapperTable.Spellcheck.OnCursorChanged) == "function" then
            YapperTable.Spellcheck:OnCursorChanged(box, x, y, w, h)
        end
    end)

    -- OnChar: strip the digit hotkey char appended after applying a
    -- suggestion, so pressing '1'..'4' doesn't type the digit too.
    edit:HookScript("OnChar", function(box, char)
        if YapperTable.IconGallery and YapperTable.IconGallery._suppressNextChar then
            local ig = YapperTable.IconGallery
            if ig._suppressChar == char then
                local expected = ig._expectedText or YapperTable.Recolour.CanonicalText(box)
                local cursor   = ig._expectedCursor
                box:SetText(expected)
                if cursor then box:SetCursorPosition(cursor) end
                ig._suppressNextChar = nil
                ig._suppressChar     = nil
                ig._expectedText     = nil
                ig._expectedCursor   = nil
                return
            end
        end
        if YapperTable.Spellcheck and YapperTable.Spellcheck._suppressNextChar then
            local sc = YapperTable.Spellcheck
            if sc._suppressChar == char then
                local expected = sc._expectedText or YapperTable.Recolour.CanonicalText(box)
                local cursor = sc._expectedCursor
                box:SetText(expected)
                if cursor then box:SetCursorPosition(cursor) end
                sc._suppressNextChar = nil
                sc._suppressChar = nil
                sc._expectedText = nil
                sc._expectedCursor = nil
                return
            end
        end
    end)

    edit:HookScript("OnKeyDown", function(box, key)
        -- Let icon gallery consume ESC/numbers/Enter/Tab first.
        if YapperTable.IconGallery and YapperTable.IconGallery:HandleKeyDown(key) then
            return
        end
        if YapperTable.Spellcheck and type(YapperTable.Spellcheck.HandleKeyDown) == "function" then
            if YapperTable.Spellcheck:HandleKeyDown(key) then
                return
            end
        end
        -- Emote menu handling
        if YapperTable.Emotes then
            if key == "ENTER" or key == "NUMPADENTER" then
                if YapperTable.Emotes:IsActive() then
                    YapperTable.Emotes:ApplySelection(nil, true)
                    return -- Consume it so it doesn't send
                end
            elseif key == "UP" and YapperTable.Emotes:IsActive() then
                YapperTable.Emotes:MoveSelection(-1)
                return
            elseif key == "DOWN" and YapperTable.Emotes:IsActive() then
                YapperTable.Emotes:MoveSelection(1)
                return
            elseif key == "TAB" and YapperTable.Recolour.CanonicalText(box) == "/" then
                if YapperTable.Emotes.HintFrame and YapperTable.Emotes.HintFrame:IsShown() then
                    YapperTable.Emotes:OpenMenu(box)
                    return
                elseif YapperTable.Emotes:IsActive() then
                    YapperTable.Emotes:MoveSelection(1)
                    return
                end
            end
        end
        if key == "ENTER" and IsShiftKeyDown() then
            -- Shift+Enter: expand into multi-line storyteller editor.
            local ml = YapperTable.Multiline
            if ml and type(ml.Enter) == "function" and not (State and State:IsMultiline()) then
                local text = YapperTable.Recolour.CanonicalText(box)
                ml:Enter(text, self.ChatType, self.Language, self.Target)
                return
            end
        elseif key == "TAB" then
            -- Spellcheck owns Alt+Tab; don't cycle chat targets.
            if IsAltKeyDown() then
                return
            end
            -- Autocomplete acceptance first; else fall through to channel cycling.
            if YapperTable.Autocomplete and type(YapperTable.Autocomplete.OnTabPressed) == "function" then
                if YapperTable.Autocomplete:OnTabPressed(edit) then
                    return
                end
            end
            self:CycleChatType(IsShiftKeyDown() and -1 or 1)
        elseif key == "UP" then
            self:NavigateHistory(-1)
        elseif key == "DOWN" then
            self:NavigateHistory(1)
        end
    end)

    edit:SetScript("OnMouseDown", function(_, button)
        -- Clicking into the box is a gain-intent signal: C-internal focus
        -- grants don't call the Lua SetFocus method we can post-hook.
        self:_NotifyFocus(edit, true)
        if button == "MiddleButton" then
            edit:SetFocus()
        end
    end)

    frame:SetScript("OnHide", function()
        -- Hidden box cannot hold focus: deliver the lost edge.
        self:_NotifyFocus(edit, false)

        self.HistoryIndex = nil
        self.HistoryCache = nil
        self.HistoryDraft = nil

        if YapperTable.IconGallery and YapperTable.IconGallery.Active then
            YapperTable.IconGallery:Hide()
        end

        if YapperTable.Emotes then
            YapperTable.Emotes:HideHint()
            YapperTable.Emotes:HideMenu()
        end

        if YapperTable.Spellcheck and type(YapperTable.Spellcheck.OnOverlayHide) == "function" then
            YapperTable.Spellcheck:OnOverlayHide()
        end

        if YapperTable.Autocomplete and type(YapperTable.Autocomplete.OnOverlayHide) == "function" then
            YapperTable.Autocomplete:OnOverlayHide()
        end

        if not self._closedClean and YapperTable.History then
            local eb = self.OverlayEdit
            if eb then
                local text = YapperTable.Recolour.CanonicalText(eb)
                if text ~= "" then
                    YapperTable.History:SaveDraft(eb)
                    -- Normal (non-lockdown) saves should not be treated
                    -- as lockdown drafts.
                    self._lockdown.savedDraft = false
                end
                YapperTable.History:MarkDirty(true)
            end
        end
    end)

    -- When focus leaves the overlay editbox (e.g. clicking the game world),
    -- keep the overlay visible but let keypresses propagate through to the
    -- game so the player can move with WASD, use abilities, etc.
    -- Focus edges are signal-driven, not polled and not scripted:
    -- OnEditFocusGained/Lost would run inside whatever stack changed
    -- focus -- e.g. InsertLink's activeWindow:SetFocus() in a map-pin
    -- CHATLINK click -- and addon Lua there taints the rest of that stack
    -- (12.1 calls the protected CopyToClipboard right after, failing
    -- ADDON_ACTION_FORBIDDEN on the first click only, i.e. the one that
    -- moves focus). See EditBoxCompat.lua RegisterFocusHandler.
    self:RegisterFocusHandler(edit, function(box)
        if YapperTable.Spellcheck then
            YapperTable.Spellcheck:UpdateHint()
        end

        -- Resume typing signals when clicking back in.
        if State and State:IsIdle() then
            State:ToEditing()
        end

        -- Proxy mode: restore Blizzard's editbox to activated opacity (same
        -- alphaWasDefault guard as above).
        local cfg = YapperTable.Config and YapperTable.Config.EditBox
        if cfg and cfg.UseBlizzardSkinProxy == true then
            if self._proxyPrevState and self._proxyPrevState.alphaWasDefault then
                local origEditBox = self._proxyOrigEditBox or self.OrigEditBox
                if origEditBox and origEditBox.SetAlpha then
                    pcall(function() origEditBox:SetAlpha(1.0) end)
                end
            end
        end
    end, function(box)
        if YapperTable.Spellcheck then
            YapperTable.Spellcheck:UpdateHint()
        end

        -- Focus lost: stop typing signals.
        if State and State:IsEditing() then
            State:ToIdle()
        end

        -- Proxy mode: dim Blizzard's editbox to deactivated opacity, but only
        -- when its original alpha was a default value.
        local cfg = YapperTable.Config and YapperTable.Config.EditBox
        if cfg and cfg.UseBlizzardSkinProxy == true then
            if self._proxyPrevState and self._proxyPrevState.alphaWasDefault then
                local origEditBox = self._proxyOrigEditBox or self.OrigEditBox
                if origEditBox and origEditBox.SetAlpha then
                    pcall(function() origEditBox:SetAlpha(0.35) end)
                end
            end
        end
    end)

    -- Lockdown detection. When InChatMessagingLockdown flips mid-typing we
    -- hand the overlay back to Blizzard's secure editbox. The flag can lag
    -- PLAYER_REGEN_DISABLED, so a short ticker polls when the check fails.
    frame:RegisterEvent("PLAYER_REGEN_DISABLED")
    frame:RegisterEvent("PLAYER_REGEN_ENABLED")
    frame:RegisterEvent("CHALLENGE_MODE_START")
    frame:RegisterEvent("CHALLENGE_MODE_COMPLETED")
    frame:RegisterEvent("ENCOUNTER_STATE_CHANGED")
    -- WoW 12.x restrictions: Activating dispatches BEFORE enforcement
    -- (IsAddOnRestrictionActive still reads false) -- the sanctioned
    -- cleanup window. Inactive fires after the lift.
    if type(C_RestrictedActions) == "table"
        and type(C_RestrictedActions.IsAddOnRestrictionActive) == "function" then
        frame:RegisterEvent("ADDON_RESTRICTION_STATE_CHANGED")
    end
    -- Track incoming whispers so we can cycle reply targets.
    frame:RegisterEvent("CHAT_MSG_WHISPER")
    frame:RegisterEvent("CHAT_MSG_BN_WHISPER")
    -- Track Blizzard chat colour changes to refresh labels when using Blizzard mode.
    frame:RegisterEvent("UPDATE_CHAT_COLOR")
    -- Loading screens can swallow per-type Inactive dispatches; PEW resyncs
    -- cleanup so handoff flags can't stick across teleports.
    frame:RegisterEvent("PLAYER_ENTERING_WORLD")

    -- Close the overlay when the user hides their UI.
    UIParent:HookScript("OnHide", function()
        -- The housing editor hides UIParent; don't close while it's active.
        if C_HouseEditor.IsHouseEditorActive() then
            return
        end
        if EditBox.Overlay and EditBox.Overlay:IsShown() then
            EditBox:Hide()
        end
    end)

    local observedLockdown = false
    local lockdownPollElapsed = 0
    local lockdownStartConfirm = 0

    local function HandleEvent(_, event, ...)
        local isLockdownStartEvent = (event == "PLAYER_REGEN_DISABLED" or event == "CHALLENGE_MODE_START")
        local isLockdownEndEvent = (event == "PLAYER_REGEN_ENABLED" or event == "CHALLENGE_MODE_COMPLETED")
        local restrictionEnforcing = false
        -- Any Activating/Active restriction type (not just Chat): secret chat
        -- state can already exist, so the native bindings must own chat keys.
        local restrictionArmed = false

        if event == "ENCOUNTER_STATE_CHANGED" then
            local isInProgress = select(1, ...) == true
            isLockdownStartEvent = isInProgress
            isLockdownEndEvent = not isInProgress
        elseif event == "ADDON_RESTRICTION_STATE_CHANGED" then
            local restrictionType, restrictionState = ...
            local rtypes  = Enum.AddOnRestrictionType
            local rstates = Enum.AddOnRestrictionState
            if rstates and (restrictionState == rstates.Activating
                or restrictionState == rstates.Active) then
                -- Only the Chat restriction locks messaging. Other types
                -- (encounter/dungeon restrictions) leave /s /e whisper
                -- fully usable -- arming the FSM, sweeping the globals or
                -- suppressing keybinds there dead-keys Yapper through whole
                -- instances for no benefit. Chat's Activating is a reliable
                -- heads-up that InChatMessagingLockdown is about to flip.
                -- Unidentifiable types (rtypes missing) arm for safety.
                restrictionEnforcing = (rtypes == nil
                    or restrictionType == rtypes.Chat)
                if restrictionEnforcing then
                    isLockdownStartEvent = true
                    restrictionArmed = true
                    self._restrictionArmed = true
                    -- Decontaminate Blizzard's chat globals BEFORE
                    -- enforcement. Values written from tainted execution are
                    -- flagged permanently, and every secure reader of them
                    -- (OpenChat:434, ActivateChat:522/550,
                    -- SetLastActiveWindow:575) inherits the taint -- which is
                    -- how Blizzard's own chains ended up erroring on secret
                    -- state under our attribution. The poison cannot heal
                    -- itself: every Blizzard writer reads the poisoned slot
                    -- first. nil is the only untaintable write addon code
                    -- can make, and the native box keeps working with them
                    -- empty (fresh-login state); Blizzard's secure
                    -- activation repopulates them while restricted. (#876)
                    _G.CHAT_FOCUS_OVERRIDE = nil
                    _G.ACTIVE_CHAT_EDIT_BOX = nil
                    _G.LAST_ACTIVE_CHAT_EDIT_BOX = nil
                    -- The same rule sinks the old "sync our attributes in
                    -- the grace window" idea: tainted-execution SetAttribute
                    -- writes produce tainted attribute values, so
                    -- UpdateHeader's GetAttribute reads would re-taint
                    -- every secure activation for the whole restricted
                    -- period. The grace window grants legality, not
                    -- cleanliness -- the only clean attribute state is
                    -- what Blizzard wrote itself, so we touch nothing.
                end
            elseif rstates and restrictionState == rstates.Inactive then
                isLockdownEndEvent = true
                -- Restriction types lift independently: stay armed while any
                -- other type is still enforced.
                if not (YapperTable.Utils
                        and YapperTable.Utils:IsAnyAddOnRestriction()) then
                    self._restrictionArmed = nil
                end
            end
        elseif event == "PLAYER_ENTERING_WORLD" then
            -- Synthesise an end event only with stale lockdown state to clean
            -- AND a genuinely unrestricted destination; otherwise a plain zone
            -- change would stomp State mid-send. Pending timers self-resolve;
            -- the sticky flags are the real hazard.
            local hasPendingLockdown = self._lockdown.eventRunning or self._lockdown.handedOff
                or self._lockdown.showHandled
            local nothingRestricted = not (YapperTable.Utils and YapperTable.Utils:IsChatLockdown())
                and not (YapperTable.Utils
                    and type(YapperTable.Utils.IsAnyAddOnRestriction) == "function"
                    and YapperTable.Utils:IsAnyAddOnRestriction())
            isLockdownEndEvent = hasPendingLockdown and nothingRestricted or false
        end

        if isLockdownStartEvent or isLockdownEndEvent then
            observedLockdown = YapperTable.Utils and YapperTable.Utils:IsChatLockdown() or false
        end

        if isLockdownStartEvent then
            -- Strip Yapper's global active-window/focus wrappers before
            -- native lockdown paths can inspect secret chat state.
            if type(self.SetChatCompatibilityEnabled) == "function" then
                self:SetChatCompatibilityEnabled(false)
            end
            self:UpdateFocusOverride()
            -- While a handback regime is armed/enforced, invoking Blizzard's
            -- open/reply flow from our tainted keybind PostClick detonates on
            -- secret state inside UpdateHeader (issue #876). Drop the
            -- override bindings so the native bindings own the keys in
            -- secure context. Plain combat (REGEN alone) is excluded: chat
            -- stays usable in combat and Yapper still opens the overlay.
            -- IsChatOrAnyRestriction could not express that exclusion -- the
            -- 12.x Combat restriction type is active through every fight, so
            -- the broad probe read true in the open world and suppressed the
            -- chat keys until a later restriction lift restored them.
            if restrictionArmed
                or (YapperTable.Utils and YapperTable.Utils.IsChatHandbackRegime
                    and YapperTable.Utils:IsChatHandbackRegime()) then
                local kb = YapperTable.EditBox and YapperTable.EditBox.Keybinds
                if kb and kb.SuppressOverridesForRestrictions then
                    kb:SuppressOverridesForRestrictions()
                end
            end
            -- Helper: begin the deferred handoff.
            local function beginDeferredHandoff()
                local text = self.OverlayEdit and YapperTable.Recolour.CanonicalText(self.OverlayEdit) or ""
                if text == "" then
                    if self._lockdown.idleTimer then
                        self._lockdown.idleTimer:Cancel()
                        self._lockdown.idleTimer = nil
                    end
                    self:HandoffToBlizzard()
                    return
                end

                self:ResetLockdownIdleTimer()

                -- Reset the idle timer while the user keeps typing.
                if not self._lockdown.textHooked and self.OverlayEdit then
                    self._lockdown.textHooked = true
                    self.OverlayEdit:HookScript("OnTextChanged", function(box, isUserInput)
                        if isUserInput and self._lockdown.idleTimer then
                            self:ResetLockdownIdleTimer()
                        end
                    end)
                end
            end

            -- Immediate check. A Chat-restriction Activating dispatch counts
            -- even though IsChatLockdown still reads false during the grace
            -- window: hand off now, before enforcement lands.
            if restrictionEnforcing
                or (YapperTable.Utils and YapperTable.Utils:IsChatLockdown())
                or YapperTable.Config.System.DEBUG then
                if not self._lockdown.eventRunning then
                    self._lockdown.eventRunning = true
                    YapperTable.Utils:DebugPrint("Lockdown event triggered (DEBUG or real lockdown).",
                        YapperTable.Utils.DebugLockdownSnapshot
                            and YapperTable.Utils:DebugLockdownSnapshot() or "",
                        "restrictionEnforcing=" .. tostring(restrictionEnforcing == true))
                    beginDeferredHandoff()
                end
                return
            end
            -- Not in lockdown yet: poll briefly.
            if self._lockdown.ticker then
                self._lockdown.ticker:Cancel()
            end
            local ticks = 0
            self._lockdown.ticker = C_Timer.NewTicker(0.1, function(ticker)
                ticks = ticks + 1
                if not self.Overlay or not self.Overlay:IsShown() then
                    ticker:Cancel()
                    self._lockdown.ticker = nil
                    return
                end
                if YapperTable.Utils and YapperTable.Utils:IsChatLockdown() then
                    beginDeferredHandoff()
                    ticker:Cancel()
                    self._lockdown.ticker = nil
                    return
                end
                if ticks >= 20 then -- 2 seconds
                    ticker:Cancel()
                    self._lockdown.ticker = nil
                end
            end)
        elseif isLockdownEndEvent then
            -- Combat / M+ over: centralised cleanup.
            self:ClearLockdownState()
            local chatStillLocked = YapperTable.Utils and YapperTable.Utils:IsChatLockdown()
            -- A per-type Inactive event can fire while another restriction is
            -- still enforced; only restore compat wrappers once nothing is
            -- restricted.
            local stillRestricted = YapperTable.Utils
                and type(YapperTable.Utils.IsAnyAddOnRestriction) == "function"
                and YapperTable.Utils:IsAnyAddOnRestriction()
            if type(self.SetChatCompatibilityEnabled) == "function"
                and not chatStillLocked and not stillRestricted then
                self:SetChatCompatibilityEnabled(true)
            end
            -- Hand the chat keys back to our override bindings once nothing
            -- is restricted; the native bindings handled them meanwhile.
            if not chatStillLocked and not stillRestricted then
                local kb = YapperTable.EditBox and YapperTable.EditBox.Keybinds
                if kb and kb.RestoreOverridesAfterRestrictions then
                    kb:RestoreOverridesAfterRestrictions()
                end
            end
            if not chatStillLocked and type(self.ResyncFromBlizzardAfterLockdown) == "function" then
                pcall(function() self:ResyncFromBlizzardAfterLockdown() end)
            end
            State:ToIdle()
            self:UpdateFocusOverride()
            -- Handed off during lockdown: poll until it's truly over
            -- (1s checks, up to 5).
            if self._lockdown.handedOff then
                local checks = 0
                C_Timer.NewTicker(1, function(ticker)
                    checks = checks + 1
                    if not (YapperTable.Utils and YapperTable.Utils:IsChatLockdown()) then
                        -- Chat lifted, but another restriction may still be
                        -- enforced (e.g. Map for the rest of a dungeon); keep
                        -- wrappers off until nothing is restricted.
                        local nothingRestricted = not (YapperTable.Utils
                            and type(YapperTable.Utils.IsAnyAddOnRestriction) == "function"
                            and YapperTable.Utils:IsAnyAddOnRestriction())
                        if type(self.SetChatCompatibilityEnabled) == "function"
                            and nothingRestricted then
                            self:SetChatCompatibilityEnabled(true)
                        end
                        if nothingRestricted then
                            local kb = YapperTable.EditBox and YapperTable.EditBox.Keybinds
                            if kb and kb.RestoreOverridesAfterRestrictions then
                                kb:RestoreOverridesAfterRestrictions()
                            end
                        end
                        if type(self.ResyncFromBlizzardAfterLockdown) == "function" then
                            pcall(function() self:ResyncFromBlizzardAfterLockdown() end)
                        end
                        self._lockdown.handedOff = false
                        -- Blizzard-side sends during lockdown may have
                        -- changed the channel; persist that choice now.
                        if self._lockdown.savedDuring then
                            self:PersistLastUsed()
                            self._lockdown.savedDuring = false
                        end
                        -- Allow Show-hook lockdown logic to run again.
                        self._lockdown.showHandled = false
                        self:UpdateFocusOverride()
                        -- ADDON_RESTRICTION_STATE_CHANGED fires once per
                        -- restriction type, so a single lift can run this
                        -- recovery several times; coalesce the user-facing
                        -- notice behind a timer so it prints once.
                        if not self._lockdown.resumeNoticePending then
                            self._lockdown.resumeNoticePending = true
                            C_Timer.After(0.1, function()
                                self._lockdown.resumeNoticePending = false
                                if not (YapperTable.Utils and YapperTable.Utils:IsChatLockdown()) then
                                    YapperTable.Utils:Print("info", "Lockdown ended — press Enter to resume typing.")
                                end
                            end)
                        end
                        ticker:Cancel()
                        return
                    end
                    if checks >= 5 then
                        ticker:Cancel()
                    end
                end)
            end
        elseif event == "CHAT_MSG_WHISPER" or event == "CHAT_MSG_BN_WHISPER" then
            -- Incoming whisper: arg2 is sender name for both events.
            local sender = select(2, ...)
            local utils = YapperTable.Utils

            local function IsSecretValue(v)
                return utils and utils.IsSecret and utils:IsSecret(v) == true
            end

            local function HasComparableTarget(v)
                if v == nil then return false end
                if IsSecretValue(v) then return false end
                if type(v) == "string" then
                    local ok, nonEmpty = pcall(function()
                        return v:match("%S") ~= nil
                    end)
                    return ok and nonEmpty
                end
                return true
            end

            local senderKnown = HasComparableTarget(sender)
            if senderKnown then
                if event == "CHAT_MSG_BN_WHISPER" then
                    self:AddReplyTarget(sender, "BN_WHISPER")
                else
                    self:AddReplyTarget(sender, "WHISPER")
                end
            elseif event == "CHAT_MSG_BN_WHISPER" then
                -- Sender name is secret/unusable: fall back to the BN account
                -- ID (arg13), which is never secret and which Router:Send
                -- accepts directly. Without this the queue front goes stale
                -- and /r replies to the wrong whisperer. Prefer a resolvable
                -- display name.
                local bnSenderID = select(13, ...)
                if type(bnSenderID) == "number" and bnSenderID > 0 then
                    local replyTarget = bnSenderID
                    local info = C_BattleNet.GetAccountInfoByID(bnSenderID)
                    if type(info) == "table" and info.accountName
                        and not IsSecretValue(info.accountName) then
                        replyTarget = info.accountName
                    end
                    self:AddReplyTarget(replyTarget, "BN_WHISPER")
                end
            end

            local function NormaliseWhisperTarget(v, whisperKind)
                if not HasComparableTarget(v) then return nil end
                if whisperKind == "WHISPER"
                    and YapperTable.Utils and YapperTable.Utils.NormaliseCharName then
                    -- Realm suffixes are transient across whisper flows;
                    -- NormaliseCharName also canonicalises Forever surnames
                    -- ("First-Last" / "First Last").
                    return YapperTable.Utils:NormaliseCharName(v)
                end
                local s = v:lower()
                if whisperKind == "WHISPER" then
                    s = s:gsub("%-.*$", "")
                end
                return s
            end

            local kind = (event == "CHAT_MSG_BN_WHISPER") and "BN_WHISPER" or "WHISPER"
            local activeEditBox = self.OrigEditBox
                or self._lastActiveIMEditBox
                or DEFAULT_CHAT_FRAME.editBox
            local activeFrame = activeEditBox and (activeEditBox.chatFrame
                or (activeEditBox.GetParent and activeEditBox:GetParent())) or nil
            local activeType = activeFrame and activeFrame.chatType or nil
            local activeTarget = activeFrame and activeFrame.chatTarget or nil
            local frameIsWhisper = (activeType == "WHISPER" or activeType == "BN_WHISPER")
            local activeTargetKnown = HasComparableTarget(activeTarget)
            local senderSecret = IsSecretValue(sender)

            local targetsMatch = senderKnown and activeTargetKnown
                and (NormaliseWhisperTarget(sender, kind) == NormaliseWhisperTarget(activeTarget, kind))
            local trustKnownTarget = senderSecret and frameIsWhisper and activeTargetKnown

            if targetsMatch or trustKnownTarget then
                local affinityType = frameIsWhisper and activeType or kind
                self._incomingWhisperAffinity = {
                    chatType = affinityType,
                    target = activeTarget,
                    t = GetTime(),
                    frameName = activeFrame and activeFrame.GetName and activeFrame:GetName() or nil,
                }
            end
        elseif event == "UPDATE_CHAT_COLOR" then
            -- Refresh the label if the changed colour matches our channel.
            local chatType = select(1, ...)

            local shouldRefresh = false
            if chatType == self.ChatType then
                shouldRefresh = true
            elseif chatType:match("^CHANNEL%d+$") and self.ChatType == "CHANNEL" then
                -- CHANNEL# event: only refresh when the numbers match.
                local eventNum = tonumber(chatType:match("CHANNEL(%d+)"))
                local ourNum = tonumber(self.Target)
                if eventNum and ourNum and eventNum == ourNum then
                    shouldRefresh = true
                end
            end
            
            if shouldRefresh then
                self:RefreshLabel()
            end
        end
    end

    frame:HookScript("OnEvent", HandleEvent)
    frame:HookScript("OnUpdate", function(_, elapsed)
        lockdownPollElapsed = lockdownPollElapsed + (elapsed or 0)
        if lockdownPollElapsed < 0.25 then return end
        lockdownPollElapsed = 0

        local currentLockdown = YapperTable.Utils and YapperTable.Utils:IsChatLockdown() or false
        if currentLockdown == observedLockdown then
            lockdownStartConfirm = 0
            return
        end
        if currentLockdown then
            -- Start edges must hold across two polls. The poll exists to
            -- catch lockdowns the events miss, but arming the handoff FSM
            -- on a single transient read drafts the compose session once
            -- the idle timer fires -- the "Draft saved with no combat
            -- happening" report. End edges stay immediate: cleanup is safe.
            lockdownStartConfirm = lockdownStartConfirm + 1
            if lockdownStartConfirm < 2 then return end
        end
        lockdownStartConfirm = 0
        observedLockdown = currentLockdown
        HandleEvent(frame, currentLockdown and "PLAYER_REGEN_DISABLED" or "PLAYER_REGEN_ENABLED")
    end)
end

function EditBox:ResetLockdownIdleTimer(isMultiline)
    if self._lockdown.idleTimer then
        self._lockdown.idleTimer:Cancel()
    end
    YapperTable.Utils:DebugPrint("Lockdown handoff timer started/reset (1.5s idle wait)...")
    self._lockdown.idleTimer = C_Timer.NewTimer(1.5, function()
        -- Bail if the overlay was closed normally (sent/escaped) meanwhile.
        if not self.Overlay or not self.Overlay:IsShown() then
            YapperTable.Utils:DebugPrint("Timer fired but overlay was hidden - bailing handoff.")
            self._lockdown.idleTimer = nil
            return
        end

        -- The handoff must still have a real regime behind it. The timer is
        -- armed by event edges and the 0.25s poll; a lockdown that lifted
        -- (or a transient probe flap) during the idle wait must not draft
        -- the user's text. DEBUG simulates the FSM without a real lockdown,
        -- so it skips the verification like the immediate check does.
        local debugSim = YapperTable.Config and YapperTable.Config.System
            and YapperTable.Config.System.DEBUG
        if not debugSim
            and not (self._restrictionArmed
                or (YapperTable.Utils and YapperTable.Utils:IsChatLockdown())) then
            YapperTable.Utils:DebugPrint("Timer fired but lockdown lifted - keeping the overlay.")
            self._lockdown.idleTimer = nil
            return
        end

        YapperTable.Utils:DebugPrint("Lockdown idle timer fired!")
        self._lockdown.idleTimer = nil
        self:HandoffToBlizzard(false, true, isMultiline)
    end)
end
