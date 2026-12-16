--[[
	Multiline.lua
	Expanded multi-line editor frame for storyteller-mode posts.

	When the user's presses shift-Enter while typing, Yapper transitions into a larger,
	resizable editing surface. The multiline frame is a ScrollingEditBox that
	delineates paragraphs by blank lines for sequential queued delivery.

	Features & Integrations:
		- Spellcheck: Suggestion panel sync and caret anchoring.
		- Autocomplete: Ghost-text acceptance and channel cycling (Tab).
		- History: Undo/Redo (Ctrl+Z/Y), auto-save drafts, and message logging.
		- Icon Gallery: In-line emoji/icon picker ({word pattern).
		- Navigation: Caret-tracking auto-scroll and manual wheel suppression.
		- Stashing: Preserves hard newlines when collapsing to single-line.

	Lifecycle (FSM Integrated):
		IDLE -> EDITING: User opens the overlay.
		EDITING -> MULTILINE: User triggers expand (Multiline:Enter).
		  └- captures draft + channel context + anchors to chat frame
		  └- binds Spellcheck/Autocomplete/History to the new widget

		MULTILINE -> IDLE: User submits (Multiline:Submit).
		  └- collapses paragraphs (single newlines -> spaces)
		  └- runs PRE_SEND filters, chunks text, hands off to Queue/Chat
		  └- clears drafts and closes UI

		MULTILINE -> EDITING: User cancels (Multiline:Exit/Cancel).
		  └- stashes full multiline draft (for re-expansion)
		  └- restores collapsed text to single-line overlay

		MULTILINE -> IDLE: User loses focus or closes UI.
]]

local _, YapperTable                 = ...

local Multiline                      = {}
YapperTable.Multiline                = Multiline
local State                          = YapperTable.State
local Utils                          = YapperTable.Utils


-- Localise Lua globals for performance
local type                           = type
local tostring                       = tostring
local math_max                       = math.max
local math_min                       = math.min
local math_abs                       = math.abs
local table_insert                   = table.insert
local table_concat                   = table.concat

-- Hot-path upvalues (preview refresh runs on a debounce while typing).
local Chunking                       = YapperTable.Chunking
local Recolour                       = YapperTable.Recolour
local Strings                        = YapperTable.Strings

local CARET_VIEWPORT_PADDING         = 8
local AUTO_SCROLL_SUPPRESSION_SECS   = 1.5
local PREVIEW_WIDTH                  = 260
local PREVIEW_DEBOUNCE_SECS          = 0.15
local PREVIEW_MAX_CHUNKS             = 200 -- beyond this the counter still updates; the pane list is truncated

-- ---------------------------------------------------------------------------
-- State
-- ---------------------------------------------------------------------------

Multiline.Frame                      = nil -- main container frame
Multiline.ScrollFrame                = nil -- scroll wrapper (ScrollFrame)
Multiline.EditBox                    = nil -- the actual multi-line EditBox widget
Multiline.LabelFS                    = nil -- channel label FontString
Multiline.ChatType                   = nil -- current channel type (SAY, YELL, ...)
Multiline.Language                   = nil -- language index
Multiline.Target                     = nil -- whisper / channel target
Multiline._autoScrollSuppressedUntil = 0
Multiline._lockdownIdleTimer         = nil -- combat lockdown idle timer (1.5s wait after last keystroke)
Multiline._lockdownCheckTicker       = nil
Multiline.PreviewFrame               = nil -- side pane showing the exact split (read-only)
Multiline.PreviewScroll              = nil -- scroll wrapper inside the preview pane
Multiline.PreviewEdit                = nil -- non-editable EditBox inside the preview scroll frame
Multiline.PreviewFS                  = nil -- chunk counter in the label row
Multiline.PreviewToggle              = nil -- collapse/expand button in the label row
Multiline._previewTimer              = nil -- debounce timer for preview refresh
Multiline._previewLastText           = nil -- last rendered counter string (skip redundant SetText)
Multiline._previewChunks             = nil -- last rendered pane body (skip redundant SetText)
Multiline._previewGlyph              = nil -- last rendered toggle glyph

-- ---------------------------------------------------------------------------
-- Label helpers
-- ---------------------------------------------------------------------------

--- Refresh the multiline frame's channel label and edit-text colour.
--- Mirrors the label-building logic from EditBox.RefreshLabel but is
--- intentionally simpler: channel colour master/override chains and theme
--- integration are omitted to keep this maintainable independently.
--- For EMOTE the player's character name is shown as the uneditable label.
local function RefreshMLLabel(ml)
	local BuildLabelText = YapperTable.EditBox and YapperTable.EditBox._BuildLabelText
	local chatType       = ml.ChatType or "SAY"
	local target         = ml.Target
	local eb             = YapperTable.EditBox
	local channelName    = eb and eb.ChannelName

	local label, r, g, b
	if BuildLabelText then
		label, r, g, b = BuildLabelText(chatType, target, channelName)
	else
		label = "[" .. chatType .. "]"
		r, g, b = 1, 0.82, 0
	end

	-- Apply any per-channel colour overrides from config.
	local cfg = YapperTable.Config and YapperTable.Config.EditBox or {}
	local colorMode = cfg.ChannelColorMode
	local channelColors = cfg.ChannelTextColors
	local masterKey = cfg.ChannelColorMaster
	local modeResolved = false

	if type(colorMode) == "table" and type(colorMode[chatType]) == "string" then
		local mode = colorMode[chatType]

		if mode == "blizzard" then
			-- Blizzard mode: use ChatTypeInfo
			local safeTarget = Utils and Utils:SanitizeTarget(ml.ChatTarget) or ml.ChatTarget
			if chatType == "CHANNEL" and safeTarget then
				local info = ChatTypeInfo["CHANNEL" .. tostring(safeTarget)]
				if info and type(info.r) == "number" then
					r, g, b = info.r, info.g, info.b
					modeResolved = true
				end
			else
				local info = ChatTypeInfo[chatType]
				if info and type(info.r) == "number" then
					r, g, b = info.r, info.g, info.b
					modeResolved = true
				end
			end
		elseif mode == "master" and type(masterKey) == "string" and masterKey ~= "" and chatType ~= masterKey then
			-- Master mode: follow master channel's colour
			if type(channelColors) == "table" and type(channelColors[masterKey]) == "table" then
				local c = channelColors[masterKey]
				if type(c.r) == "number" and type(c.g) == "number" and type(c.b) == "number" then
					r, g, b = c.r, c.g, c.b
					modeResolved = true
				end
			elseif ChatTypeInfo[masterKey] then
				local info = ChatTypeInfo[masterKey]
				r, g, b = info.r or r, info.g or g, info.b or b
				modeResolved = true
			end
		end
	end

	-- Custom mode (or no mode set, or mode resolution failed): use ChannelTextColors
	if not modeResolved and type(channelColors) == "table" and type(channelColors[chatType]) == "table" then
		local c = channelColors[chatType]
		if type(c.r) == "number" and type(c.g) == "number" and type(c.b) == "number" then
			r, g, b = c.r, c.g, c.b
		end
	end

	if ml.LabelFS then
		ml.LabelFS:SetText(label)
		ml.LabelFS:SetTextColor(r, g, b)
	end
	-- Tint input text to match the channel colour; the preview pane shows
	-- the same text, so it shares the tint.
	if ml.EditBox then
		ml.EditBox:SetTextColor(r, g, b)
		if ml.PreviewEdit then
			ml.PreviewEdit:SetTextColor(r, g, b)
		end
	end

	-- Remember the resolved channel colour so ApplyTheme can tint the drop
	-- shadow to match when MultilineShadowChannelColor is enabled.
	if type(r) == "number" and type(g) == "number" and type(b) == "number" then
		ml._lastChannelRGB = { r = r, g = g, b = b }
		if cfg.MultilineShadowChannelColor == true and ml.Frame then
			local tint = YapperTable.EditBox and YapperTable.EditBox._ApplyShadowTint
			if tint then
				tint(ml.Frame, r, g, b, (cfg.ShadowColor and cfg.ShadowColor.a) or 0.5)
			end
		end
	end
end

-- ---------------------------------------------------------------------------
-- Split preview (counter + read-only chunk pane)
-- ---------------------------------------------------------------------------

local function PreviewEnabled()
	local cfg = YapperTable.Config and YapperTable.Config.EditBox
	return cfg and cfg.ShowSplitPreview ~= false
end

local function PreviewCollapsed()
	local cfg = YapperTable.Config and YapperTable.Config.EditBox
	return cfg and cfg.PreviewCollapsed == true
end

--- Place the preview pane beside the editor: right when it fits on screen,
--- otherwise left; hidden while collapsed or disabled. Same UIParent space
--- as AnchorAbsolute, so chat-frame scale cannot skew the fit test.
local function LayoutPreview(ml)
	local pane = ml.PreviewFrame
	if not pane then return end
	if not PreviewEnabled() or PreviewCollapsed() or not (ml.Frame and ml.Frame:IsShown()) then
		pane:Hide()
		return
	end
	local screenW = UIParent:GetWidth() or 1024
	local left    = ml.Frame:GetLeft() or 0
	local right   = ml.Frame:GetRight() or (left + (ml.Frame:GetWidth() or 0))
	pane:ClearAllPoints()
	if right + 4 + PREVIEW_WIDTH <= screenW - 4 then
		pane:SetPoint("TOPLEFT", ml.Frame, "TOPRIGHT", 4, 0)
	else
		pane:SetPoint("TOPRIGHT", ml.Frame, "TOPLEFT", -4, 0)
	end
	pane:SetHeight(ml.Frame:GetHeight() or 250)
	pane:Show()
end

--- Recompute the split and refresh counter + pane. Allocation-light: the
--- chunk array is Chunking scratch (reused), and SetText is skipped when
--- the rendered string is unchanged. Runs only from the debounce timer,
--- Enter, and ApplyTheme -- never synchronously per keystroke.
function Multiline:RefreshPreview()
	local fs = self.PreviewFS
	if not fs then return end
	if not PreviewEnabled() then
		if fs:IsShown() then fs:Hide() end
		if self.PreviewToggle and self.PreviewToggle:IsShown() then self.PreviewToggle:Hide() end
		if self.PreviewFrame then self.PreviewFrame:Hide() end
		self._previewLastText = nil
		self._previewChunks = nil
		return
	end
	if not fs:IsShown() then fs:Show() end
	if self.PreviewToggle then
		if not self.PreviewToggle:IsShown() then self.PreviewToggle:Show() end
		-- « = pane open (click collapses), » = pane collapsed (click expands).
		local glyph = PreviewCollapsed() and "\194\187" or "\194\171"
		if self._previewGlyph ~= glyph then
			self._previewGlyph = glyph
			self.PreviewToggle:SetText(glyph)
		end
	end

	local text  = self.EditBox and Recolour.CanonicalText(self.EditBox) or ""
	local cfg   = YapperTable.Config and YapperTable.Config.Chat or {}
	local limit = cfg.CHARACTER_LIMIT or 255
	local count, maxVis, totalChars, chunks = Chunking:PreviewSplit(text, limit)

	local counter
	if count == 0 then
		counter = Strings:Get("ui.multiline.chunkBytes", 0, limit)
	elseif count == 1 then
		counter = Strings:Get("ui.multiline.post", count) .. " \194\183 " .. Strings:Get("ui.multiline.chunkBytes", maxVis, limit)
	else
		counter = Strings:Get("ui.multiline.posts", count) .. " \194\183 " .. Strings:Get("ui.multiline.chunkBytes", maxVis, limit)
	end
	if counter ~= self._previewLastText then
		self._previewLastText = counter
		fs:SetText(counter)
	end

	LayoutPreview(self)
	if PreviewCollapsed() or not self.PreviewEdit then return end

	-- Build the pane body only when the pane is visible: a total character
	-- count header, then the chunks as sent, blank-line separated. Chunk
	-- strings are Chunking scratch -- consumed into the display string now.
	local shown = math_min(count, PREVIEW_MAX_CHUNKS)
	local parts = { Strings:Get("ui.multiline.totalChars", totalChars), "" }
	for i = 1, shown do
		parts[#parts + 1] = chunks[i]
		parts[#parts + 1] = ""
	end
	if count > shown then
		parts[#parts + 1] = "... (" .. tostring(count - shown) .. " more)"
	end
	local body = table_concat(parts, "\n")
	parts = nil
	chunks = nil
	if body ~= self._previewChunks then
		self._previewChunks = body
		self.PreviewEdit:SetText(body)
		self.PreviewEdit:SetCursorPosition(0)
		-- Grow the scroll child to its content so long posts scroll via
		-- the pane's scroll frame instead of clipping. EditBox has no
		-- GetStringHeight, so measure with a FontString at the same font
		-- and wrap width (same pattern as Spellcheck's MeasureFS).
		local mfs = self._previewMeasureFS
		if not mfs then
			-- Hidden 1x1 parent frame keeps the measuring FontString
			-- invisible -- same pattern as Spellcheck's MeasureFS.
			local hidden = CreateFrame("Frame", nil, self.PreviewFrame)
			hidden:SetSize(1, 1)
			hidden:Hide()
			mfs = hidden:CreateFontString(nil, "OVERLAY", "ChatFontNormal")
			mfs:SetJustifyV("TOP")
			mfs:SetWordWrap(true)
			mfs:SetNonSpaceWrap(true)
			self._previewMeasureFS = mfs
		end
		mfs:SetWidth(self.PreviewEdit:GetWidth() or (PREVIEW_WIDTH - 38))
		local face, size, flags = self.PreviewEdit:GetFont()
		if face and size then mfs:SetFont(face, size, flags or "") end
		mfs:SetText(body)
		local textH = mfs:GetStringHeight() or 0
		local paneH = (self.PreviewFrame and self.PreviewFrame:GetHeight()) or 0
		self.PreviewEdit:SetHeight(math_max(paneH - 12, textH + 8))
	end
	body = nil
end

--- Debounced preview refresh: coalesces a burst of keystrokes into one
--- split pass. The timer nils itself when it fires (no rubbish retained).
function Multiline:SchedulePreviewRefresh()
	if self._previewTimer then return end
	self._previewTimer = C_Timer.NewTimer(PREVIEW_DEBOUNCE_SECS, function()
		self._previewTimer = nil
		if self.Frame and self.Frame:IsShown() then
			self:RefreshPreview()
		end
	end)
end

function Multiline:CancelPreviewTimer()
	if self._previewTimer then
		self._previewTimer:Cancel()
		self._previewTimer = nil
	end
end

--- Adjust the scroll frame's top anchor so the text area starts just below
--- the channel label, regardless of label font size.  Call after any font
--- change that might affect label height.
function Multiline:UpdateLabelGap()
	if not self.ScrollFrame or not self.LabelFS or not self.Frame then return end
	local labelH = self.LabelFS:GetStringHeight() or 14
	local gap = 8 + labelH + 4 -- 8 = label top inset, 4 = padding below label
	self.ScrollFrame:SetPoint("TOPLEFT", self.Frame, "TOPLEFT", 8, -gap)
end

-- ---------------------------------------------------------------------------
-- Config helpers
-- ---------------------------------------------------------------------------

--- Maximum font size (in points) for the channel label.  The label sits in
--- a fixed slot above the scroll frame; allowing it to grow with the text
--- font causes it to clip or overlap the typing area at large scales.
local MAX_LABEL_FONT_SIZE = 16

--- Return the storyteller / multiline configuration subtable.
local function GetConfig()
	local cfg = YapperTable.Config and YapperTable.Config.EditBox or {}
	return {
		slideSpeed    = (YapperTable.Config and YapperTable.Config.System
			and YapperTable.Config.System.StorytellerSlideSpeed) or 0.25,
		defaultWidth  = cfg.StorytellerWidth or 400,
		defaultHeight = cfg.StorytellerHeight or 250,
	}
end

-- ---------------------------------------------------------------------------
-- Frame creation (lazy)
-- ---------------------------------------------------------------------------

function Multiline:CreateFrame()
	if self.Frame then return end

	local cfg = GetConfig()

	local f = CreateFrame("Frame", "YapperMultilineFrame", UIParent, "BackdropTemplate")
	f:SetSize(cfg.defaultWidth, cfg.defaultHeight)
	f:SetFrameStrata("HIGH") -- above DIALOG overlay and chat messages
	f:SetClampedToScreen(true)
	f:Hide()
	self.Frame = f

	-- Backdrop: background fill and border.  Colors are overridden immediately
	-- by ApplyTheme() which reads live config; these are safe defaults only.
	f:SetBackdrop({
		bgFile   = "Interface/ChatFrame/ChatFrameBackground",
		edgeFile = "Interface/Tooltips/UI-Tooltip-Border",
		edgeSize = 10,
		insets   = { left = 3, right = 3, top = 3, bottom = 3 },
	})
	f:SetBackdropColor(0.05, 0.05, 0.05, 0.95)
	f:SetBackdropBorderColor(0.3, 0.3, 0.3, 0.8)

	-- Channel label -- capped at a readable size so it never clips the
	-- fixed vertical slot even when the text-field font is scaled up.
	local label = f:CreateFontString(nil, "OVERLAY", "GameFontNormal")
	label:SetPoint("TOPLEFT", f, "TOPLEFT", 8, -8)
	label:SetText("")
	self.LabelFS = label

	-- Split-preview counter, right-aligned on the label row, plus a small
	-- collapse toggle for the preview pane. Both start hidden; RefreshPreview
	-- shows them when the feature is enabled.
	local counter = f:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
	counter:SetPoint("TOPRIGHT", f, "TOPRIGHT", -22, -8)
	counter:SetJustifyH("RIGHT")
	counter:SetTextColor(0.65, 0.65, 0.65)
	counter:Hide()
	self.PreviewFS = counter

	local toggle = CreateFrame("Button", nil, f)
	toggle:SetSize(14, 14)
	toggle:SetPoint("TOPRIGHT", f, "TOPRIGHT", -6, -7)
	toggle:SetNormalFontObject("GameFontNormalSmall")
	toggle:SetText("\194\187") -- »
	toggle:SetScript("OnClick", function()
		local cfg = YapperTable.Config and YapperTable.Config.EditBox
		if cfg then cfg.PreviewCollapsed = not PreviewCollapsed() end
		GameTooltip:Hide()
		Multiline:RefreshPreview()
		-- Clicking the toggle steals focus; hand it straight back so the
		-- user can keep typing without clicking into the editor again.
		if Multiline.Frame and Multiline.Frame:IsShown() and Multiline.EditBox then
			Multiline.EditBox:SetFocus()
		end
	end)
	toggle:SetScript("OnEnter", function(btn)
		GameTooltip:SetOwner(btn, "ANCHOR_LEFT")
		GameTooltip:SetText(PreviewCollapsed()
			and Strings:Get("ui.multiline.previewShow")
			or Strings:Get("ui.multiline.previewHide"))
		GameTooltip:Show()
	end)
	toggle:SetScript("OnLeave", function() GameTooltip:Hide() end)
	toggle:Hide()
	self.PreviewToggle = toggle

	-- Read-only preview pane: its own frame (not a child of f) so it can sit
	-- on either side of the editor without moving the editor itself.
	local pane = CreateFrame("Frame", "YapperMultilinePreviewFrame", UIParent, "BackdropTemplate")
	pane:SetWidth(PREVIEW_WIDTH)
	pane:SetFrameStrata("HIGH")
	pane:SetClampedToScreen(true)
	pane:SetBackdrop({
		bgFile   = "Interface/ChatFrame/ChatFrameBackground",
		edgeFile = "Interface/Tooltips/UI-Tooltip-Border",
		edgeSize = 10,
		insets   = { left = 3, right = 3, top = 3, bottom = 3 },
	})
	pane:SetBackdropColor(0.05, 0.05, 0.05, 0.95)
	pane:SetBackdropBorderColor(0.3, 0.3, 0.3, 0.8)
	pane:Hide()
	self.PreviewFrame = pane

	local psf = CreateFrame("ScrollFrame", "YapperMultilinePreviewScroll", pane, "UIPanelScrollFrameTemplate")
	psf:SetPoint("TOPLEFT", pane, "TOPLEFT", 6, -6)
	psf:SetPoint("BOTTOMRIGHT", pane, "BOTTOMRIGHT", -24, 6)
	self.PreviewScroll = psf

	local pedit = CreateFrame("EditBox", "YapperMultilinePreviewEdit", psf)
	pedit:SetMultiLine(true)
	pedit:SetAutoFocus(false)
	pedit:SetFontObject(ChatFontNormal)
	pedit:SetWidth(PREVIEW_WIDTH - 34)
	pedit:SetHeight(cfg.defaultHeight)
	pedit:SetTextInsets(2, 2, 2, 2)
	-- Read-only display: never disabled (a disabled EditBox renders dimmed
	-- and updates unreliably as a scroll child). Mouse is off so it can
	-- never take focus or clicks; wheel input passes through to the
	-- scroll frame, and the scrollbar stays draggable.
	pedit:EnableMouse(false)
	psf:SetScrollChild(pedit)
	self.PreviewEdit = pedit

	-- Scroll wrapper -- top anchor is updated in UpdateLabelGap() after
	-- the label font is known so the text area doesn't overlap the label.
	local sf = CreateFrame("ScrollFrame", "YapperMultilineScroll", f, "UIPanelScrollFrameTemplate")
	sf:SetPoint("TOPLEFT", f, "TOPLEFT", 8, -28)
	sf:SetPoint("BOTTOMRIGHT", f, "BOTTOMRIGHT", -28, 8)
	self.ScrollFrame = sf

	local edit = CreateFrame("EditBox", "YapperMultilineEdit", sf)
	edit:SetMultiLine(true)
	edit:SetAutoFocus(false)
	edit:SetFontObject(ChatFontNormal)
	-- Width is set to a safe fixed default here; it's updated in Enter() once
	-- the scroll frame has been laid out and GetWidth() returns a real value.
	local innerW = cfg.defaultWidth - 40 -- 8 outer pad + 28 scroll bar + 4 spare
	edit:SetWidth(innerW)
	-- Explicit height required: without it the EditBox has zero height and
	-- text renders invisibly (clipped to 0px).  OnTextChanged grows it.
	edit:SetHeight(cfg.defaultHeight)
	edit:SetTextInsets(4, 4, 4, 4)
	edit:SetScript("OnEscapePressed", function()
		-- If icon gallery is open, close it and stay.
		if YapperTable.IconGallery and YapperTable.IconGallery.Active then
			YapperTable.IconGallery:Hide()
			return
		end
		-- If a spellcheck suggestion panel is open, ESC closes only the
		-- panel rather than exiting the multiline editor entirely.
		if YapperAPI:IsSuggestionOpen() then
			YapperAPI:HideSuggestions()
			return
		end
		Multiline:Cancel()
	end)
	sf:SetScrollChild(edit)
	self.EditBox = edit

	edit:SetScript("OnMouseDown", function(_, button)
		if button == "MiddleButton" then
			edit:SetFocus()
		end
	end)

	if YapperTable.Core and type(YapperTable.Core.RegisterFrame) == "function" then
		YapperTable.Core:RegisterFrame("Multiline", "Frame", f)
		YapperTable.Core:RegisterFrame("Multiline", "ScrollFrame", sf)
		YapperTable.Core:RegisterFrame("Multiline", "EditBox", edit)
		YapperTable.Core:RegisterFrame("Multiline", "Label", label)
		YapperTable.Core:RegisterFrame("Multiline", "PreviewFrame", pane)
		YapperTable.Core:RegisterFrame("Multiline", "PreviewEdit", pedit)
	end

	if YapperTable and YapperTable.InstallCompatMethods then
		YapperTable.InstallCompatMethods(edit)
	end

	-- Keep the caret in view while typing/navigating in multiline mode.
	-- Cursor y from Blizzard is a negative offset from the EditBox's top.
	edit:HookScript("OnCursorChanged", function(_, x, y, w, h)
		if not y or not h or h <= 0 then return end
		if GetTime() < (Multiline._autoScrollSuppressedUntil or 0) then return end

		local scroll = Multiline.ScrollFrame
		if not scroll or not scroll.GetVerticalScroll then return end

		local view = scroll:GetVerticalScroll() or 0
		local viewH = scroll:GetHeight() or 0
		if viewH <= 0 then return end

		local padding = CARET_VIEWPORT_PADDING
		local caretTop = -y
		local caretBottom = -y + h

		local newScroll = view
		if caretBottom > (view + viewH - padding) then
			newScroll = caretBottom - viewH + padding
		elseif caretTop < (view + padding) then
			newScroll = caretTop - padding
		end

		if newScroll ~= view then
			local maxScroll = scroll:GetVerticalScrollRange() or 0
			newScroll = math_max(0, math_min(newScroll, maxScroll))
			scroll:SetVerticalScroll(newScroll)
			if scroll.ScrollBar and scroll.ScrollBar.SetValue then
				scroll.ScrollBar:SetValue(newScroll)
			end
		end
	end)

	-- Respect user wheel scrolling briefly before resuming caret tracking.
	sf:HookScript("OnMouseWheel", function()
		Multiline._autoScrollSuppressedUntil = GetTime() + AUTO_SCROLL_SUPPRESSION_SECS
	end)

	-- Enter sends; Shift+Enter inserts a literal newline (multi-line default).
	edit:SetScript("OnEnterPressed", function(box)
		-- If a suggestion was just applied, _justAppliedSuggestion tells us
		-- not to send. Ignore the flag if it's older than 100ms (stale).
		if YapperTable.Spellcheck and YapperTable.Spellcheck._justAppliedSuggestion then
			local appliedTime = YapperTable.Spellcheck._justAppliedSuggestion
			if type(appliedTime) == "number" and GetTime() > (appliedTime + 0.1) then
				YapperTable.Spellcheck._justAppliedSuggestion = nil
			else
				return
			end
		end
		-- If a suggestion panel is still visible, Enter applies the selected
		-- entry instead of submitting the message.
		if YapperAPI:IsSuggestionOpen() then
			local sc = YapperTable.Spellcheck
			local relIdx = (sc and sc.ActiveIndex and sc._suggestionOffset) and (sc.ActiveIndex - sc._suggestionOffset) or 1
			YapperAPI:ApplySuggestion(relIdx)
			return
		end
		if IsShiftKeyDown() then
			box:Insert("\n")
			return
		end
		Multiline:Submit()
	end)

	-- Key routing: icon gallery first, then spellcheck (Shift+Tab, number
	-- keys, arrows); plain Tab goes to autocomplete ghost-text acceptance.
	edit:HookScript("OnKeyDown", function(box, key)
		-- Let icon gallery consume ESC/numbers/Enter/Tab first.
		if YapperTable.IconGallery and YapperTable.IconGallery:HandleKeyDown(key) then
			return
		end
		if YapperTable.Spellcheck and type(YapperTable.Spellcheck.HandleKeyDown) == "function" then
			YapperTable.Spellcheck:HandleKeyDown(key)
		end

		-- Tab -> accept ghost text; if not consumed, cycle channel.
		if key == "TAB" and not IsShiftKeyDown() and not IsAltKeyDown() then
			local scOpen = YapperTable.Spellcheck
				and type(YapperTable.Spellcheck.IsSuggestionOpen) == "function"
				and YapperTable.Spellcheck:IsSuggestionOpen()

			local acConsumed = false
			if not scOpen
				and YapperTable.Autocomplete
				and type(YapperTable.Autocomplete.OnTabPressed) == "function"
			then
				acConsumed = YapperTable.Autocomplete:OnTabPressed(box)
			end

			-- Tab not consumed: cycle channel via EditBox.CycleChatType
			-- (it owns availability checks + API events); mirror state in,
			-- read result back.
			if not acConsumed then
				local eb = YapperTable.EditBox
				if eb and type(eb.CycleChatType) == "function" then
					eb.ChatType = Multiline.ChatType
					eb.Target   = Multiline.Target
					eb:CycleChatType(1)
					Multiline.ChatType = eb.ChatType
					Multiline.Target   = eb.Target
					RefreshMLLabel(Multiline)
					-- Persist the new channel choice so it syncs back to single-line overlay
					if type(eb.PersistLastUsed) == "function" then
						eb.Language = Multiline.Language
						eb:PersistLastUsed()
					end
				end
			end
		end

		-- Ctrl+Z / Ctrl+Y -> undo/redo.
		if IsControlKeyDown() and YapperTable.History then
			if key == "Z" then
				YapperTable.History:Undo(box)
			elseif key == "Y" then
				YapperTable.History:Redo(box)
			end
		end
	end)

	-- Snapshot on focus lost (mirrors the overlay's focus handling).
	-- Signal-driven, not polled: OnEditFocus* handlers run inside
	-- whatever stack moved focus (e.g. InsertLink's SetFocus in a map-pin
	-- CHATLINK click) and addon Lua there taints the remainder -- see
	-- EditBoxCompat.lua RegisterFocusHandler.
	-- Any hide path (including external ones bypassing Exit/Submit) must take
	-- the preview pane and its debounce timer down with the editor.
	hooksecurefunc(f, "Hide", function()
		Multiline:CancelPreviewTimer()
		if Multiline.PreviewFrame then Multiline.PreviewFrame:Hide() end
		Multiline._previewLastText = nil
		Multiline._previewChunks = nil
	end)

	local yapperEditBox = YapperTable.EditBox
	if yapperEditBox and yapperEditBox.RegisterFocusHandler then
		yapperEditBox:RegisterFocusHandler(edit, function(box)
			-- Resume typing signals when clicking back in.
			if State and State:IsIdle() then
				State:ToMultiline()
			end
		end, function(box)
			-- Don't re-save if we're closing clean (sent).
			if yapperEditBox._closedClean then
				return
			end

			if YapperTable.History then
				YapperTable.History:AddSnapshot(box, true)
			end

			-- If focus is lost (e.g. clicked game world), stop typing signals.
			if State and State:IsMultiline() then
				State:ToIdle()
			end
		end)

		-- Container owns widget visibility: a hidden box cannot hold focus.
		hooksecurefunc(f, "Hide", function()
			yapperEditBox:_NotifyFocus(edit, false)
		end)
		-- Clicking into the box is a gain-intent signal: C-internal focus
		-- grants don't call the Lua SetFocus method we can post-hook.
		edit:HookScript("OnMouseDown", function()
			yapperEditBox:_NotifyFocus(edit, true)
		end)
	end

	-- Mirror the overlay's OnChar suppression: after a suggestion hotkey
	-- (1-6), the digit must not reach the EditBox text. HandleKeyDown sets
	-- _suppressNextChar/_suppressChar; this hook restores the pre-key text.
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
				local cursor   = sc._expectedCursor
				box:SetText(expected)
				if cursor then box:SetCursorPosition(cursor) end
				sc._suppressNextChar = nil
				sc._suppressChar     = nil
				sc._expectedText     = nil
				sc._expectedCursor   = nil
				return
			end
		end
	end)

	-- Keep the scroll-child width in sync with the scroll frame.
	-- Height is intentionally not auto-grown here: the EditBox lives inside
	-- a ScrollFrame so the scrollbar handles overflow.  Auto-growing via
	-- SetText/SetHeight would reset the cursor position on every keystroke.
	edit:SetScript("OnTextChanged", function(box, isUserInput)
		if not isUserInput then return end

		Multiline:SchedulePreviewRefresh()

		-- Passive spellcheck: only reads the EditBox (never calls SetText),
		-- so this is safe without disturbing cursor or scroll state.
		if YapperTable.Spellcheck and type(YapperTable.Spellcheck.OnTextChanged) == "function" then
			YapperTable.Spellcheck:OnTextChanged(box, isUserInput)
		end

		if YapperTable.Autocomplete and type(YapperTable.Autocomplete.OnTextChanged) == "function" then
			YapperTable.Autocomplete:OnTextChanged(box)
		end

		-- Icon gallery: detect open `{word` pattern and show/hide picker.
		if YapperTable.IconGallery then
			YapperTable.IconGallery:OnTextChanged(box, Multiline.Frame)
		end

		-- Draft auto-save (crash recovery): mirrors the overlay's
		-- word-boundary + idle-timer approach in History:HookOverlayEditBox.
		local History = YapperTable.History
		if History then
			-- Canonical read: snapshots and drafts replay with plain-text
			-- byte math; display escapes would corrupt offsets and persist.
			local text = YapperTable.Recolour.CanonicalText(box)
			local last = box._yapperLastText or ""

			local function IsWordBoundary(b)
				return b == 32 or b == 9 or b == 10 or b == 13
					or b == 46 or b == 44 or b == 33 or b == 63 or b == 58 or b == 59
			end
			local textLast         = (#text > 0) and text:byte(#text) or nil
			local lastLast         = (#last > 0) and last:byte(#last) or nil
			local insertedBoundary = (#text > #last) and textLast and IsWordBoundary(textLast)
			local removedBoundary  = (#text < #last) and lastLast and IsWordBoundary(lastLast)

			if insertedBoundary or removedBoundary then
				History:AddSnapshot(box, true, last, #last)
				History:SaveDraft(box, true) -- true = multiline
			elseif math_abs(#text - #last) >= 20 then
				History:AddSnapshot(box, false)
			end

			box._yapperLastText = text

			-- Debounced idle save (0.5 s).
			if box._yapperPauseTimer then box._yapperPauseTimer:Cancel() end
			if #text > 0 then
				box._yapperPauseTimer = C_Timer.NewTimer(0.5, function()
					if YapperTable.Recolour.CanonicalText(box) == text then
						History:AddSnapshot(box, true)
						History:SaveDraft(box, true)
					end
				end)
			end
		end

		local sfW = sf:GetWidth()
		if sfW and sfW > 10 and math_abs(box:GetWidth() - sfW) > 1 then
			box:SetWidth(sfW)
		end

		if YapperTable.API and type(YapperTable.API.Fire) == "function" then
			YapperTable.API:Fire("EDITBOX_TEXT_CHANGED", YapperTable.Recolour.CanonicalText(box), isUserInput, box)
		end

		-- Reset lockdown idle timer while user keeps typing
		if Multiline._lockdownIdleTimer then
			Multiline:ResetLockdownIdleTimer()
		end
	end)

		-- Combat lockdown + colour-change events.
		f:RegisterEvent("PLAYER_REGEN_DISABLED")
		f:RegisterEvent("PLAYER_REGEN_ENABLED")
		f:RegisterEvent("UPDATE_CHAT_COLOR")
		-- WoW 12.x restriction transitions (see EditBox/Handlers.lua).
		if type(C_RestrictedActions) == "table"
			and type(C_RestrictedActions.IsAddOnRestrictionActive) == "function" then
			f:RegisterEvent("ADDON_RESTRICTION_STATE_CHANGED")
		end
		f:SetScript("OnEvent", function(_, event, ...)
			if event == "PLAYER_REGEN_DISABLED" then
				Multiline:OnLockdownStart()
			elseif event == "PLAYER_REGEN_ENABLED" then
				Multiline:OnLockdownEnd()
			elseif event == "ADDON_RESTRICTION_STATE_CHANGED" then
				local restrictionState = select(2, ...)
				local rstates = Enum.AddOnRestrictionState
				if rstates and (restrictionState == rstates.Activating
					or restrictionState == rstates.Active) then
					Multiline:OnLockdownStart()
				elseif rstates and restrictionState == rstates.Inactive then
					Multiline:OnLockdownEnd()
				end
			elseif event == "UPDATE_CHAT_COLOR" then
				if Multiline.Frame and Multiline.Frame:IsShown() then
					Multiline:UpdateLabelColour()
				end
			end
		end)

end

-- ---------------------------------------------------------------------------
-- Quadrant-aware positioning
-- ---------------------------------------------------------------------------

--- Position the multiline frame using absolute UIParent-relative coordinates.
--- GetLeft() / GetTop() / GetBottom() always return values in UIParent's
--- coordinate space regardless of intermediate parent frames or scales,
--- so this is safe even when ChatFrame1 has a non-1 effective scale.
---@param frame      Frame   The multiline container.
---@param overlay    Frame   The single-line overlay (for horizontal reference).
---@param chatFrame  Frame?  The specific chat frame to anchor against (e.g. an undocked window).
local function AnchorAbsolute(frame, overlay, chatFrame)
	local screenH = UIParent:GetHeight() or 768
	local screenW = UIParent:GetWidth() or 1024

	-- Horizontal: align left edge with the overlay's left edge.
	local leftX   = overlay:GetLeft() or 10
	local mlW     = frame:GetWidth()
	if leftX + mlW > screenW - 4 then leftX = screenW - mlW - 4 end
	if leftX < 4 then leftX = 4 end

	-- Vertical: use the specific chat frame's bounds when available.
	-- This ensures undocked windows position multiline correctly.
	local chatTop, chatBot
	local cf = chatFrame
		 or FCF_GetCurrentChatFrame()
		 or _G["ChatFrame1"]
	if cf and cf.GetTop then
		chatTop = cf:GetTop()
		chatBot = cf:GetBottom()
	end
	chatTop = chatTop or overlay:GetTop() or 200
	chatBot = chatBot or overlay:GetBottom() or 60

	-- Quadrant: chat centre in bottom half -> frame grows upward.
	local chatMidY = (chatTop + chatBot) / 2
	local popUp    = (chatMidY < screenH / 2)

	local mlH = frame:GetHeight() or 200

	frame:ClearAllPoints()
	if popUp then
		-- Bottom of multiline sits just above the top of the chat message area.
		-- Clamp so it doesn't overflow the top of the screen.
		local anchorY = chatTop + 2
		if anchorY + mlH > screenH - 4 then anchorY = screenH - mlH - 4 end
		frame:SetPoint("BOTTOMLEFT", UIParent, "BOTTOMLEFT", leftX, anchorY)
	else
		-- Top of multiline sits just below the bottom of the chat message area.
		-- Clamp so it doesn't overflow the bottom of the screen.
		local anchorY = chatBot - 2
		if anchorY - mlH < 4 then anchorY = mlH + 4 end
		frame:SetPoint("TOPLEFT", UIParent, "BOTTOMLEFT", leftX, anchorY)
	end
end

-- ---------------------------------------------------------------------------
-- Enter / Exit
-- ---------------------------------------------------------------------------

--- Transition from the single-line overlay into the expanded editor.
---@param text      string   Current text from the single-line overlay.
---@param chatType  string   Chat type (SAY, YELL, PARTY, ...).
---@param language  number?  Language index.
---@param target    string?  Whisper / channel target.
function Multiline:Enter(text, chatType, language, target)
	if State:IsMultiline() then return end

	-- Allow external addons to block or modify the multiline expansion.
	if YapperTable.API and type(YapperTable.API.RunFilter) == "function" then
		local payload = {
			text     = text,
			chatType = chatType,
			language = language,
			target   = target
		}
		local result = YapperTable.API:RunFilter("PRE_MULTILINE_SHOW", payload)
		if result == false then
			return
		end
		-- Re-apply potentially modified payload values.
		text     = result.text
		chatType = result.chatType
		language = result.language
		target   = result.target
	end

	self:CreateFrame()
	self:ApplyTheme() -- pick up current config every open (rounded corners, colours, shadow)

	-- Sync font from the overlay EditBox so the multiline editor respects
	-- the user's configured font size and any active theme font override.
	local syncEB = YapperTable.EditBox
	if syncEB and syncEB.OverlayEdit then
		local face, size, flags = syncEB.OverlayEdit:GetFont()
		if face and size then
			self.EditBox:SetFont(face, size, flags or "")
			local labelSize = math_min(size, MAX_LABEL_FONT_SIZE)
			if self.LabelFS then self.LabelFS:SetFont(face, labelSize, flags or "") end
			self:UpdateLabelGap()
		end
	end

	self.ChatType      = chatType or "SAY"
	self.Language      = language
	self.Target        = target

	-- Restore the stashed multiline draft (preserving hard newlines) ONLY
	-- when the overlay text still matches the collapsed fingerprint stored
	-- by Exit(true). If the user edited/cleared the overlay meanwhile, treat
	-- that as an intentional discard and use the overlay's text.
	local incomingText = text or ""
	local editorText
	if self._mlDraft and self._mlDraft ~= ""
		and self._mlDraftCollapsed and incomingText == self._mlDraftCollapsed then
		editorText = self._mlDraft
	else
		editorText = incomingText
	end
	self._mlDraft          = nil
	self._mlDraftCollapsed = nil
	self.EditBox:SetText(editorText)
	self.EditBox:SetCursorPosition(#editorText)

	RefreshMLLabel(self)

	local eb = YapperTable.EditBox
	local overlay = eb and eb.Overlay

	-- Clear the overlay's text, mark close clean, and wipe its saved draft
	-- so History's OnHide doesn't MarkDirty and surface a stale draft on
	-- the next open.
	if eb and eb.OverlayEdit then
		eb.OverlayEdit:SetText("")
	end
	if eb then
		eb._closedClean = true -- prevents OnHide from saving a dirty draft
	end
	if YapperTable.History and eb and eb.OverlayEdit then
		YapperTable.History:ClearDraft(eb.OverlayEdit)
	end

	-- Immediately persist the multiline draft so a /reload before any
	-- keystroke doesn't lose the text we just set.
	if YapperTable.History and self.EditBox then
		local t = YapperTable.Recolour.CanonicalText(self.EditBox)
		if t ~= "" then
			YapperTable.History:SaveDraft(self.EditBox, true)
		end
	end

	State:ToMultiline()

	-- Position using absolute UIParent coordinates before the overlay is
	-- hidden; derive the chat frame from OrigEditBox so undocked windows
	-- anchor correctly instead of always ChatFrame1.
	local activeChatFrame
	do
		local origEB = eb and eb.OrigEditBox
		if origEB and origEB.chatFrame then
			activeChatFrame = origEB.chatFrame
		elseif origEB and origEB.GetParent then
			activeChatFrame = origEB:GetParent()
		end
	end
	if overlay then
		AnchorAbsolute(self.Frame, overlay, activeChatFrame)
		-- Sync the inner EditBox width to the scroll frame's current width.
		local sfW = self.ScrollFrame and self.ScrollFrame:GetWidth()
		if sfW and sfW > 10 and self.EditBox then
			self.EditBox:SetWidth(sfW)
		end
		overlay:Hide()
	else
		self.Frame:ClearAllPoints()
		self.Frame:SetPoint("BOTTOM", UIParent, "BOTTOM", 0, 140)
	end

	-- Proxy mode: the original Blizzard editbox is visible behind
	-- Yapper's overlay. Hide it for the duration of multiline so it doesn't
	-- show through. Exit() re-shows it when we return to the overlay.
	-- _proxyPrevState is preserved so EditBox:Hide can still restore it.
	-- Skipped under enforcement: the Deactivate chain touches native state.
	if eb and eb._proxyOrigEditBox
		and not (YapperTable.Utils and YapperTable.Utils:IsChatOrAnyRestriction()) then
		pcall(function() eb._proxyOrigEditBox:Deactivate() end)
	end

	self.Frame:Show()
	-- Recalculate the label gap now that the frame is shown: while hidden
	-- GetStringHeight() returns 0, so the earlier call anchored wrong.
	self:UpdateLabelGap()
	self:RefreshPreview()
	self.EditBox:SetFocus()
	-- Move Blizzard's focus override to the editor that is now visible.
	if eb and type(eb.UpdateFocusOverride) == "function" then
		eb:UpdateFocusOverride()
	end

	-- Bind spellcheck to the multiline EditBox so underlines draw inside
	-- the multiline frame instead of (the now-hidden) overlay.
	if YapperTable.Spellcheck and type(YapperTable.Spellcheck.BindMultiline) == "function" then
		YapperTable.Spellcheck:BindMultiline(self.EditBox, self.Frame, self.ScrollFrame)
	end

	-- Bind autocomplete ghost text to the multiline EditBox.
	if YapperTable.Autocomplete and type(YapperTable.Autocomplete.BindMultiline) == "function" then
		YapperTable.Autocomplete:BindMultiline(self.EditBox)
	end
end

--- Close the expanded editor and return to the single-line overlay.
---@param restoreText boolean?  If true, push the current text back to the overlay.
---@param suppressOverlay boolean?  If true, don't show the single-line overlay (used during lockdown).
function Multiline:Exit(restoreText, suppressOverlay)
	if not (State:IsMultiline() or (self.Frame and self.Frame:IsShown())) then return end

	self:CancelPreviewTimer()
	if self.PreviewFrame then self.PreviewFrame:Hide() end
	self._previewLastText = nil
	self._previewChunks = nil

	-- Hide icon gallery if open.
	if YapperTable.IconGallery and YapperTable.IconGallery.Active then
		YapperTable.IconGallery:Hide()
	end

	-- Re-bind spellcheck/autocomplete to the overlay before re-showing it.
	if YapperTable.Spellcheck and type(YapperTable.Spellcheck.UnbindMultiline) == "function" then
		YapperTable.Spellcheck:UnbindMultiline()
	end

	if YapperTable.Autocomplete and type(YapperTable.Autocomplete.UnbindMultiline) == "function" then
		YapperTable.Autocomplete:UnbindMultiline()
	end

	local text = self.EditBox and YapperTable.Recolour.CanonicalText(self.EditBox) or ""

	-- Draft pipeline: persist the multiline draft for crash recovery before
	-- the frame is destroyed.  On Cancel (restoreText=true) the draft is
	-- kept dirty so it survives a /reload.  On non-restore Exit the
	-- overlay's own OnHide handler will take over draft management.
	if YapperTable.History and self.EditBox then
		if restoreText and text ~= "" then
			YapperTable.History:SaveDraft(self.EditBox, true)
			YapperTable.History:MarkDirty(true)
		else
			YapperTable.History:ClearDraft(self.EditBox)
		end
	end
	State:ToIdle()

	if self.Frame then
		self.Frame:Hide()
	end

	-- Restore text to the single-line overlay if requested.
	local eb = YapperTable.EditBox
	if eb then
		if restoreText and eb.OverlayEdit and text ~= "" then
			-- Hard newlines: stash the full draft for re-expansion and push
			-- a collapsed version to the overlay so the narrow box doesn't
			-- show raw control characters.
			if text:find("\n", 1, true) then
				self._mlDraft = text
				text = text:gsub("\n+", " "):match("^%s*(.-)%s*$") or text
				-- Enter() uses this collapsed string as a fingerprint: if the
				-- overlay text changed, the stash is discarded instead of
				-- overwriting what the user typed.
				self._mlDraftCollapsed = text
			end
			eb.OverlayEdit:SetText(text)
			eb.OverlayEdit:SetCursorPosition(#text)
		end
		-- Persist sticky channel so the overlay reopens on the correct channel
		-- when the user next opens it after cancelling multiline.
		if type(eb.PersistLastUsed) == "function" then
			eb.ChatType = self.ChatType
			eb.Target   = self.Target
			eb.Language = self.Language
			eb:PersistLastUsed()
		end

		-- Re-show the overlay and return focus to it, unless suppressed (lockdown).
		if not suppressOverlay then
			if eb.Overlay then
				eb.Overlay:Show()
			end
			-- Proxy mode: also re-show the underlying Blizzard editbox
			-- that Enter() hid, so the addon skin reappears under the overlay.
			if eb._proxyOrigEditBox then
				pcall(function() eb._proxyOrigEditBox:Show() end)
			end
			if eb.OverlayEdit then
				eb.OverlayEdit:SetFocus()
			end
		end
		-- Complete the active-editor handoff after the visible frame and focus
		-- have moved back to the single-line overlay.
		if type(eb.UpdateFocusOverride) == "function" then
			eb:UpdateFocusOverride()
		end
	end
end

--- Collapse raw multi-line text into an ordered list of chat posts.
--- Rules:
---   - A blank line (containing only whitespace) ends a paragraph.  One or
---     more consecutive blank lines count as a single paragraph separator.
---   - Single newlines within a paragraph are collapsed into a space.
---   - Leading/trailing whitespace on each post is stripped.
---   - Empty posts (all-whitespace paragraphs) are discarded.
---@param rawText string
---@return string[]  Ordered list of non-empty post strings.
local function CollapseText(rawText)
	rawText       = rawText:gsub("\r\n", "\n"):gsub("\r", "\n")
	local posts   = {}
	local current = {}
	for line in (rawText .. "\n"):gmatch("([^\n]*)\n") do
		local trimmed = line:match("^%s*(.-)%s*$")
		if trimmed == "" then
			-- Blank line: flush whatever has accumulated as one post.
			if #current > 0 then
				posts[#posts + 1] = table.concat(current, " ")
				current = {}
			end
			-- Additional consecutive blank lines are silently ignored.
		else
			current[#current + 1] = trimmed
		end
	end
	if #current > 0 then
		posts[#posts + 1] = table.concat(current, " ")
	end
	return posts
end

--- Submit the current editor contents through the chat pipeline.
--- Blank lines create hard chunk boundaries; single newlines within a
--- paragraph collapse to a space.  PRE_SEND filters (RPPrefix, etc.) run
--- once on the first post so the prefix appears on the first chunk only.
--- All posts are chunked and delivered as one queued sequence.
--- After sending, the overlay is closed entirely.
function Multiline:Submit()
	if not (State:IsMultiline() or (self.Frame and self.Frame:IsShown())) then return end

	self:CancelPreviewTimer()
	if self.PreviewFrame then self.PreviewFrame:Hide() end
	self._previewLastText = nil
	self._previewChunks = nil

	-- If chat messaging is locked down, save draft and close instead of
	-- attempting to send. Verified against the messaging verdict itself:
	-- regime-probe transients must not draft a storyteller post that
	-- Blizzard would still accept.
	if YapperTable.Utils and YapperTable.Utils.IsChatMessagingLockdown
		and YapperTable.Utils:IsChatMessagingLockdown() then
		YapperTable.Utils:DebugPrint("Multiline:Submit: messaging lockdown verified - drafting.",
			YapperTable.Utils.DebugLockdownSnapshot
				and YapperTable.Utils:DebugLockdownSnapshot() or "")
		if self.EditBox and YapperTable.History then
			local text = YapperTable.Recolour.CanonicalText(self.EditBox)
			if text ~= "" then
				YapperTable.History:SaveDraft(self.EditBox, true)
				YapperTable.History:MarkDirty(true)
			end
		end
		self:Exit(false, true)
		return
	end

	-- Canonical read: CollapseText and the send pipeline operate on
	-- escape-free text (the SendPosts strip is a backstop, not the cleaner).
	local rawText          = self.EditBox and YapperTable.Recolour.CanonicalText(self.EditBox) or ""
	local posts            = CollapseText(rawText)
	self._mlDraft          = nil -- discard any stashed draft; we're sending now
	self._mlDraftCollapsed = nil

	-- Draft pipeline: clear the saved draft since we're committing the text.
	local eb = YapperTable.EditBox
	if eb then
		eb._closedClean = true
	end
	if YapperTable.History then
		YapperTable.History:ClearDraft(self.EditBox)
	end

	-- Empty editor: close entirely (do not return to the overlay).
	if #posts == 0 then
		local eb = YapperTable.EditBox
		if self.Frame then self.Frame:Hide() end
		if YapperTable.Spellcheck and type(YapperTable.Spellcheck.UnbindMultiline) == "function" then
			YapperTable.Spellcheck:UnbindMultiline()
		end
		if YapperTable.Autocomplete and type(YapperTable.Autocomplete.UnbindMultiline) == "function" then
			YapperTable.Autocomplete:UnbindMultiline()
		end
		if eb and eb.OverlayEdit then eb.OverlayEdit:SetText("") end
		if eb then eb:Hide() end
		State:ToIdle()
		return
	end

	-- Close the multiline frame before handing off to the pipeline.
	State:ToIdle()
	if self.Frame then self.Frame:Hide() end
	local editBoxOwner = YapperTable.EditBox
	if editBoxOwner and type(editBoxOwner.UpdateFocusOverride) == "function" then
		editBoxOwner:UpdateFocusOverride()
	end

	-- Restore spellcheck and autocomplete to the single-line overlay.
	if YapperTable.Spellcheck and type(YapperTable.Spellcheck.UnbindMultiline) == "function" then
		YapperTable.Spellcheck:UnbindMultiline()
	end
	if YapperTable.Autocomplete and type(YapperTable.Autocomplete.UnbindMultiline) == "function" then
		YapperTable.Autocomplete:UnbindMultiline()
	end

	local eb = YapperTable.EditBox
	if eb and eb.OverlayEdit then
		eb.OverlayEdit:SetText("")
	end

	if self.EditBox then
		self.EditBox:SetText("") -- Kill the storyteller zombie source
	end

	-- Use the shared send pipeline for the whole composition.
	if eb and type(eb.SyncLanguageFromNative) == "function" then
		eb:SyncLanguageFromNative()
		self.Language = eb.Language or self.Language
	end
	local chatType = self.ChatType
	local language = YapperTable.Core:GetCharacterLanguage(self.Language or (eb and eb.LastUsed and eb.LastUsed.language))
	local target   = self.Target

	local Chat = YapperTable.Chat
	local ok, sentChatType, sentLanguage, sentTarget = false, nil, nil, nil
	if Chat then
		ok, sentChatType, sentLanguage, sentTarget =
			Chat:SendPosts(posts, chatType, language, target)
	end

	-- Persist the resolved channel before hiding the overlay.
	if ok and eb and type(eb.PersistLastUsed) == "function" then
		eb.ChatType = sentChatType
		eb.Target   = sentTarget
		eb.Language = sentLanguage
		eb:PersistLastUsed()
	end

	if eb then eb:Hide() end
end

--- Cancel editing: return to the single-line overlay with the draft intact.
function Multiline:Cancel()
	self:Exit(true)
end

-- ---------------------------------------------------------------------------
-- Combat lockdown handling
-- ---------------------------------------------------------------------------

--- Reset the lockdown idle timer to 1.5s from now.
--- Called when combat starts and on each keystroke while the timer is active.
function Multiline:ResetLockdownIdleTimer()
	if self._lockdownIdleTimer then
		self._lockdownIdleTimer:Cancel()
	end
	self._lockdownIdleTimer = C_Timer.NewTimer(1.5, function()
		self._lockdownIdleTimer = nil
		if not (self.Frame and self.Frame:IsShown()) then return end

		-- Same verification as EditBox's idle handoff: the lockdown must
		-- still be real (or a Chat restriction still armed) when the idle
		-- wait ends, or the editor stays open instead of drafting.
		local eb = YapperTable.EditBox
		local debugSim = YapperTable.Config and YapperTable.Config.System
			and YapperTable.Config.System.DEBUG
		if not debugSim
			and not ((eb and eb._restrictionArmed)
				or (YapperTable.Utils and YapperTable.Utils:IsChatLockdown())) then
			return
		end

		-- Collapse to the overlay; Exit saves the full multiline draft.
		self:Exit(true, false)

		-- Hand off to Blizzard's lockdown flow immediately (skip overlay
		-- timer). isMultiline=true skips re-saving the draft; bypassOpen=true
		-- stops Blizzard's editbox from opening.
		local eb = YapperTable.EditBox
		if eb and type(eb.HandoffToBlizzard) == "function" then
			eb:HandoffToBlizzard(false, true, true)
		end
	end)
end

--- Called when combat starts (PLAYER_REGEN_DISABLED).
--- Starts the lockdown idle timer if multiline is active.
function Multiline:OnLockdownStart()
	if not (self.Frame and self.Frame:IsShown()) then return end
	if not State:IsMultiline() then return end

	if not (YapperTable.Utils and YapperTable.Utils:IsChatLockdown()) then
		if self._lockdownCheckTicker then
			self._lockdownCheckTicker:Cancel()
		end
		local ticks = 0
		self._lockdownCheckTicker = C_Timer.NewTicker(0.1, function(ticker)
			ticks = ticks + 1
			if not (self.Frame and self.Frame:IsShown()) or not State:IsMultiline() then
				ticker:Cancel()
				self._lockdownCheckTicker = nil
				return
			end
			if YapperTable.Utils and YapperTable.Utils:IsChatLockdown() then
				ticker:Cancel()
				self._lockdownCheckTicker = nil
				self:OnLockdownStart()
				return
			end
			if ticks >= 20 then
				ticker:Cancel()
				self._lockdownCheckTicker = nil
			end
		end)
		return
	end

	local text = self.EditBox and YapperTable.Recolour.CanonicalText(self.EditBox) or ""
	if text == "" then
		self:Exit(false, true)
		return
	end

	self:ResetLockdownIdleTimer()
end

--- Called when combat ends (PLAYER_REGEN_ENABLED).
--- Cancels the lockdown idle timer.
function Multiline:OnLockdownEnd()
	if self._lockdownCheckTicker then
		self._lockdownCheckTicker:Cancel()
		self._lockdownCheckTicker = nil
	end
	if self._lockdownIdleTimer then
		self._lockdownIdleTimer:Cancel()
		self._lockdownIdleTimer = nil
	end
end

-- ---------------------------------------------------------------------------
-- Theme / appearance
-- ---------------------------------------------------------------------------

--- Apply the current theme's colours and font to the multi-line frame.
--- Mirrors the same font-resolution logic as the single-line overlay:
---   cfg.FontFace / cfg.FontSize override; otherwise inherit from OrigEditBox.
--- Called from Enter() and whenever ApplyConfigToLiveOverlay fires.
function Multiline:ApplyTheme()
	if not self.Frame or not self.EditBox then return end

	local cfg      = (YapperTable.Config and YapperTable.Config.EditBox) or {}
	local cfgFace  = cfg.FontFace
	local cfgSize  = cfg.FontSize or 0
	local cfgFlags = cfg.FontFlags or ""

	local eb       = YapperTable.EditBox
	local origEB   = eb and eb.OrigEditBox

	if cfgFace or cfgSize > 0 then
		local baseFace, baseSize, baseFlags
		if origEB and origEB.GetFont then
			baseFace, baseSize, baseFlags = origEB:GetFont()
		end
		local face  = cfgFace or baseFace or "Fonts\\FRIZQT__.TTF"
		local size  = cfgSize > 0 and cfgSize or baseSize or 14
		local flags = (cfgFlags ~= "") and cfgFlags or baseFlags or ""
		self.EditBox:SetFont(face, size, flags)
		local labelSize = math_min(size, MAX_LABEL_FONT_SIZE)
		if self.LabelFS then self.LabelFS:SetFont(face, labelSize, flags) end
	elseif origEB and origEB.GetFontObject then
		local fontObj = origEB:GetFontObject()
		if fontObj then
			self.EditBox:SetFontObject(fontObj)
			-- Clamp the label even when inheriting a font object.
			if self.LabelFS then
				local lf, ls, lfg = fontObj:GetFont()
				if lf and ls then
					self.LabelFS:SetFont(lf, math_min(ls, MAX_LABEL_FONT_SIZE), lfg or "")
				else
					self.LabelFS:SetFontObject(fontObj)
				end
			end
		end
	else
		-- Fallback: inherit from the overlay edit box if available.
		local overlayEdit = eb and eb.OverlayEdit
		if overlayEdit and overlayEdit.GetFontObject then
			local fontObj = overlayEdit:GetFontObject()
			if fontObj then
				self.EditBox:SetFontObject(fontObj)
				if self.LabelFS then
					local lf, ls, lfg = fontObj:GetFont()
					if lf and ls then
						self.LabelFS:SetFont(lf, math_min(ls, MAX_LABEL_FONT_SIZE), lfg or "")
					else
						self.LabelFS:SetFontObject(fontObj)
					end
				end
			end
		else
			self.EditBox:SetFontObject(ChatFontNormal)
		end
	end

	self:UpdateLabelGap()

	-- Preview follows the editor's font/visibility settings.
	if self.PreviewEdit and self.EditBox then
		local face, size, flags = self.EditBox:GetFont()
		if face and size then self.PreviewEdit:SetFont(face, size, flags or "") end
	end
	self:RefreshPreview()

	-- Keep the autocomplete ghost font in sync with the EditBox.
	if YapperTable.Autocomplete and type(YapperTable.Autocomplete.SyncGhostFont) == "function" then
		YapperTable.Autocomplete:SyncGhostFont()
	end

	-- Fill colour: reuse the overlay's rendered fill, cached on the frame by
	-- SetFrameFillColour as _yapperFillColor (avoids GetVertexColor/
	-- GetBackdropColor quirks). The skin proxy renders the overlay
	-- transparent though, so in proxy mode fall back to config/theme.
	local eb                         = YapperTable.EditBox
	local overlay                    = eb and eb.Overlay

	local fillR, fillG, fillB, fillA = 0.05, 0.05, 0.05, 0.95
	local rounded                    = false
	local proxyActive = cfg.UseBlizzardSkinProxy == true

	local activeTheme = YapperTable.Theme and YapperTable.Theme:GetTheme()
	if overlay and overlay._yapperFillColor and not proxyActive then
		local c = overlay._yapperFillColor
		fillR, fillG, fillB, fillA = c.r, c.g, c.b, c.a
		rounded = overlay._yapperFillRounded == true
	else
		-- Proxy mode makes the overlay transparent, so its cached fill isn't
		-- valid for multiline. Theme colours are already resolved into config;
		-- reading them here must not overwrite a live reset.
		local inputBg = cfg.InputBg or {}
		fillR = inputBg.r or 0.05
		fillG = inputBg.g or 0.05
		fillB = inputBg.b or 0.05
		fillA = inputBg.a or 0.95
		rounded = (cfg.RoundedCorners == true)
		if activeTheme and activeTheme.allowRoundedCorners == false then rounded = false end
	end

	local borderCfg = cfg.BorderColor or {}
	local bR = borderCfg.r or 0.3
	local bG = borderCfg.g or 0.3
	local bB = borderCfg.b or 0.3
	local bA = borderCfg.a or 0.8
	if rounded then bR, bG, bB, bA = fillR, fillG, fillB, fillA end

	-- edgeFile switches with the rounded setting so the border shape matches
	-- the overlay.
	local f = self.Frame
	f:SetBackdrop({
		bgFile   = "Interface/ChatFrame/ChatFrameBackground",
		edgeFile = rounded and "Interface/Tooltips/UI-Tooltip-Border"
			or "Interface/Buttons/WHITE8X8",
		edgeSize = rounded and 10 or 1,
		insets   = rounded and { left = 3, right = 3, top = 3, bottom = 3 }
			or { left = 1, right = 1, top = 1, bottom = 1 },
	})
	f:SetBackdropColor(fillR, fillG, fillB, fillA)
	f:SetBackdropBorderColor(bR, bG, bB, bA)

	-- Shadow: read settings from config (same source the overlay uses).
	local shadow               = cfg.Shadow == true
	local activeThemeForShadow = YapperTable.Theme and YapperTable.Theme:GetTheme()
	if activeThemeForShadow and activeThemeForShadow.allowDropShadow == false then shadow = false end
	local shadCol = cfg.ShadowColor or { r = 0, g = 0, b = 0, a = 0.5 }
	local shadSz  = cfg.ShadowSize or 4
	-- When enabled, the shadow follows the resolved channel colour (stored by
	-- RefreshMLLabel); the configured alpha still governs base opacity.
	local shadR, shadG, shadB = shadCol.r or 0, shadCol.g or 0, shadCol.b or 0
	if cfg.MultilineShadowChannelColor == true then
		local c = self._lastChannelRGB
		if c and type(c.r) == "number" and type(c.g) == "number" and type(c.b) == "number" then
			shadR, shadG, shadB = c.r, c.g, c.b
		end
	end
	if shadow then
		if not f._yapperShadowLayer then
			f._yapperShadowLayer = CreateFrame("Frame", nil, f)
			f._yapperShadowLayer:SetFrameLevel(math_max(0, f:GetFrameLevel() - 1))
			f._yapperShadowLayer:SetAllPoints(f)
			f._yapperShadows = {}
			for i = 1, 3 do
				local stex = f._yapperShadowLayer:CreateTexture(nil, "BACKGROUND")
				table_insert(f._yapperShadows, stex)
			end
		end
		f._yapperShadowLayer:Show()
		for i, stex in ipairs(f._yapperShadows) do
			local offset  = (i / 3) * shadSz
			local falloff = { 0.5, 0.3, 0.15 }
			stex:ClearAllPoints()
			stex:SetPoint("TOPLEFT", f, "TOPLEFT", -offset, offset)
			stex:SetPoint("BOTTOMRIGHT", f, "BOTTOMRIGHT", offset, -offset)
			stex:SetColorTexture(
				shadR, shadG, shadB,
				(shadCol.a or 0.5) * (falloff[i] or 0.1))
		end
	else
		if f._yapperShadowLayer then f._yapperShadowLayer:Hide() end
	end
end

-- Export for external use in HardRefocus / Config updates.
Multiline._RefreshLabel = RefreshMLLabel
