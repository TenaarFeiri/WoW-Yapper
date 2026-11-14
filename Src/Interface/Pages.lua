--[[
    Interface/Pages.lua
    Complex custom control pages: channel colour overrides, YAS learning
    summary, queue diagnostics, credits, spellcheck dropdowns, user
    dictionary editor, and theme selector.
]]

local _, YapperTable = ...
local Interface      = YapperTable.Interface
local Utils          = YapperTable.Utils

-- Re-localise shared helpers from hub.
local JoinPath                    = Interface.JoinPath
local IsColourTable               = Interface.IsColourTable
local CopyColour                  = Interface.CopyColour
local LAYOUT                      = Interface._LAYOUT
local CHANNEL_OVERRIDE_OPTIONS    = Interface._CHANNEL_OVERRIDE_OPTIONS
local CREDITS_DICTIONARIES_BUNDLED  = Interface._CREDITS_BUNDLED
local CREDITS_DICTIONARIES_OPTIONAL = Interface._CREDITS_OPTIONAL

-- OpenColorPicker is defined in Widgets.lua which loads before us.
local OpenColorPicker = Interface._OpenColorPicker

local type       = type
local pairs      = pairs
local ipairs     = ipairs
local tostring   = tostring
local tonumber   = tonumber
local math_floor = math.floor
local math_max   = math.max
local table_concat  = table.concat
local string_format = string.format

local TrimString    = Interface.TrimString

function Interface:CreateChannelOverrideControls(parent, cursor)
    -- Custom row block (outside schema renderer) for per-channel colours.
    local y = cursor:Y()
    self:CreateLabel(parent, "Channel Text Colour Overrides",
        LAYOUT.WINDOW_PADDING, y, 340, self:GetTooltip("CHANNEL.HEADER"), "GameFontNormal")

    local rows = {}

    local function getChannelColor(key)
        local color = self:GetConfigPath({ "EditBox", "ChannelTextColors", key })
        if IsColourTable(color) then
            return color
        end
        local def = self:GetDefaultPath({ "EditBox", "ChannelTextColors", key })
        if IsColourTable(def) then
            return def
        end
        return { r = 1, g = 1, b = 1, a = 1 }
    end

    local function setChannelColor(key, color)
        self:SetLocalPath({ "EditBox", "ChannelTextColors", key }, color)
    end

    -- Forward-declared: resetAllChannelColors calls refreshRows, whose
    -- definition needs the row helpers below.
    local refreshRows

    local function resetAllChannelColors()
        for _, option in ipairs(CHANNEL_OVERRIDE_OPTIONS) do
            local def = self:GetDefaultPath({ "EditBox", "ChannelTextColors", option.key })
            if IsColourTable(def) then
                setChannelColor(option.key, CopyColour(def))
            end
            self:SetLocalPath({ "EditBox", "ChannelColorMode", option.key }, "custom")
        end
        for _, row in ipairs(rows) do
            if row.refreshColor then row.refreshColor() end
        end
        refreshRows()
    end

    local colorX = 132
    local colorWidth = Interface._ScaleButtonWidth(72)
    local resetWidth = Interface._ScaleButtonWidth(50)
    local resetX = colorX + colorWidth + 4
    local masterX = resetX + resetWidth
    local modeX = masterX + 40

    local resetAllBtn = self:CreateResetButton(parent, LAYOUT.WINDOW_PADDING + 350, y - 2, function()
        resetAllChannelColors()
    end)
    resetAllBtn:SetSize(Interface._ScaleButtonWidth(74), 20)
    resetAllBtn:SetText("Reset all")
    self:AttachTooltip(resetAllBtn, self:GetTooltip("CHANNEL.RESET_ALL"))

    cursor:Advance(self:ScaledRow(LAYOUT.ROW_CHANNEL_HEADER))
    y = cursor:Y()

    self:CreateLabel(parent, "Colour", colorX + 4, y, 60)
    self:CreateLabel(parent, "Master", masterX - 6, y, 40, self:GetTooltip("CHANNEL.MASTER"))
    self:CreateLabel(parent, "Mode", modeX, y, 110, self:GetTooltip("CHANNEL.MODE"))

    cursor:Advance(self:ScaledRow(LAYOUT.ROW_CHANNEL_LABELS))
    y = cursor:Y()

    local function getMaster()
        local m = self:GetConfigPath({ "EditBox", "ChannelColorMaster" })
        if type(m) ~= "string" then return nil end
        if m == "" then return nil end
        for _, option in ipairs(CHANNEL_OVERRIDE_OPTIONS) do
            if option.key == m then
                return m
            end
        end
        return nil
    end

    local function getModeValue(key)
        local mode = self:GetConfigPath({ "EditBox", "ChannelColorMode", key })
        if type(mode) == "string" and mode ~= "" then
            return mode
        end
        return "blizzard" -- default
    end

    refreshRows = function()
        local master = getMaster()
        for _, row in ipairs(rows) do
            local isMaster = (row.key == master)
            row.master:SetChecked(isMaster)

            local mode = getModeValue(row.key)
            local modeText = mode:sub(1, 1):upper() .. mode:sub(2)
            if mode == "master" then
                modeText = "Follow Master"
            elseif mode == "blizzard" then
                modeText = "Blizzard Chat"
            end
            UIDropDownMenu_SetText(row.modeDropdown, modeText)
            row.refreshColor()
        end
    end

    for _, option in ipairs(CHANNEL_OVERRIDE_OPTIONS) do
        self:CreateLabel(parent, option.label, LAYOUT.LABEL_X, y - 2, LAYOUT.LABEL_WIDTH)

        local colorBtn = self:AcquireWidget("ColorPickerButtonSmall", parent, "UIPanelButtonTemplate", "Button")
        colorBtn:SetSize(colorWidth, 20)
        colorBtn:SetPoint("TOPLEFT", parent, "TOPLEFT", colorX, y + 1)
        colorBtn:SetText("Pick")

        local swatch = colorBtn.swatch
        if not swatch then
            swatch = colorBtn:CreateTexture(nil, "ARTWORK")
            swatch:SetPoint("LEFT", colorBtn, "LEFT", 6, 0)
            swatch:SetSize(14, 14)
            swatch:SetTexture("Interface\\Buttons\\WHITE8x8")
            colorBtn.swatch = swatch
        end

        local function refreshColor()
            local mode = getModeValue(option.key)
            local c
            if mode == "blizzard" then
                local info = ChatTypeInfo[option.key]
                if info and type(info.r) == "number" then
                    c = { r = info.r, g = info.g, b = info.b, a = 1 }
                end
            end
            if not c then
                c = getChannelColor(option.key) or { r = 1, g = 1, b = 1, a = 1 }
            end
            swatch:SetVertexColor(c.r or 1, c.g or 1, c.b or 1, 1)
        end

        colorBtn:SetScript("OnClick", function()
            local clr = CopyColour(getChannelColor(option.key))
            OpenColorPicker({
                color      = clr,
                hasOpacity = false,
                onApply    = function(newColor)
                    setChannelColor(option.key, {
                        r = newColor.r, g = newColor.g, b = newColor.b, a = 1,
                    })
                    refreshColor()
                end,
                onCancel   = function(prev)
                    setChannelColor(option.key, prev)
                    refreshColor()
                end,
            })
        end)

        local resetBtn = self:CreateResetButton(parent, resetX, y + 1, function()
            local key = option.key

            -- "Def" restores the ACTIVE theme's colour so reset behaviour
            -- is predictable regardless of which theme is in use.
            local root = self:GetLocalConfigRoot()
            root.EditBox = Utils:EnsureTable(root.EditBox)
            root.EditBox.ChannelTextColors = Utils:EnsureTable(root.EditBox.ChannelTextColors)

            -- Active theme colour first, global defaults as fallback.
            local applied = nil
            if YapperTable and YapperTable.Theme and type(YapperTable.Theme.GetTheme) == "function" then
                local th = YapperTable.Theme:GetTheme()
                if th and type(th.channelTextColors) == "table" and type(th.channelTextColors[key]) == "table" then
                    applied = CopyColour(th.channelTextColors[key])
                end
            end
            if not applied then
                local d = self:GetDefaultPath({ "EditBox", "ChannelTextColors", key })
                if type(d) == "table" then applied = CopyColour(d) end
            end
            if type(applied) == "table" then
                -- SetLocalPath applies normalisation and live hooks.
                self:SetLocalPath({ "EditBox", "ChannelTextColors", key }, applied)
            else
                -- Remove the local value so config falls back to defaults.
                local troot = self:GetLocalConfigRoot()
                if type(troot.EditBox) == "table" and type(troot.EditBox.ChannelTextColors) == "table" then
                    troot.EditBox.ChannelTextColors[option.key] = nil
                    _G.YapperLocalConf = troot
                end
            end
            -- Clear the theme-override flag so future theme changes apply.
            local clearRoot = self:GetLocalConfigRoot()
            if type(clearRoot._themeOverrides) == "table" then
                clearRoot._themeOverrides[key] = nil
            end
            _G.YapperLocalConf = clearRoot
            -- Read back the stored value for the ColorPicker sync below.
            local rawStored = (type(clearRoot.EditBox) == "table" and type(clearRoot.EditBox.ChannelTextColors) == "table") and
                clearRoot.EditBox.ChannelTextColors[key] or nil

            -- Sync Blizzard's ColorPickerFrame cache so the next picker
            -- opens on the reset value, not a stale one.
            if ColorPickerFrame then
                local appliedColor = rawStored or self:GetDefaultPath({ "EditBox", "ChannelTextColors", key })
                if type(appliedColor) == "table" then
                    if ColorPickerFrame.SetColorRGB then
                        ColorPickerFrame:SetColorRGB(appliedColor.r or 1, appliedColor.g or 1,
                            appliedColor.b or 1)
                    end
                    if ColorPickerFrame.Content and ColorPickerFrame.Content.ColorPicker and ColorPickerFrame.Content.ColorPicker.SetColorRGB then
                        ColorPickerFrame.Content.ColorPicker:SetColorRGB(appliedColor.r or 1,
                            appliedColor.g or 1, appliedColor.b or 1)
                    end
                    -- Keep the 'previous' swatch in sync too.
                    ColorPickerFrame.previousValues = {
                        r = appliedColor.r or 1,
                        g = appliedColor.g or 1,
                        b = appliedColor.b or 1,
                        a = appliedColor.a ~= nil and appliedColor.a or 1
                    }
                end
            end

            -- Reset mode back to custom.
            self:SetLocalPath({ "EditBox", "ChannelColorMode", key }, "custom")
            local overrideRoot = (root.System and root.System.UseGlobalProfile == true) and _G.YapperDB or root
            if type(overrideRoot._themeOverrides) == "table" then
                overrideRoot._themeOverrides[key] = nil
            end

            -- Force UI refresh and reapply to live overlay.
            refreshRows()
            if YapperTable.EditBox and type(YapperTable.EditBox.ApplyConfigToLiveOverlay) == "function" then
                YapperTable.EditBox:ApplyConfigToLiveOverlay(true)
            end
        end)
        resetBtn:SetSize(resetWidth, 20)
        resetBtn:SetText("Def")
        resetBtn:ClearAllPoints()
        resetBtn:SetPoint("TOPLEFT", parent, "TOPLEFT", resetX, y + 1)

        local masterCb = self:AcquireWidget("CheckBoxSmall", parent, "UICheckButtonTemplate", "CheckButton")
        masterCb:SetPoint("TOPLEFT", parent, "TOPLEFT", masterX, y)
        masterCb:SetScript("OnClick", function(selfFrame)
            if selfFrame:GetChecked() then
                self:SetLocalPath({ "EditBox", "ChannelColorMaster" }, option.key)
            else
                self:SetLocalPath({ "EditBox", "ChannelColorMaster" }, "")
            end
            refreshRows()
        end)

        local modeDropdown = self:AcquireWidget("Dropdown", parent, "UIDropDownMenuTemplate", "Frame")
        modeDropdown:SetPoint("TOPLEFT", parent, "TOPLEFT", modeX, y - 4)
        UIDropDownMenu_SetWidth(modeDropdown, 110)
        UIDropDownMenu_Initialize(modeDropdown, function()
            local info = UIDropDownMenu_CreateInfo()
            info.text = "Custom"
            info.value = "custom"
            info.func = function()
                self:SetLocalPath({ "EditBox", "ChannelColorMode", option.key }, "custom")
                refreshRows()
            end
            UIDropDownMenu_AddButton(info)

            info = UIDropDownMenu_CreateInfo()
            info.text = "Follow Master"
            info.value = "master"
            info.func = function()
                self:SetLocalPath({ "EditBox", "ChannelColorMode", option.key }, "master")
                refreshRows()
            end
            UIDropDownMenu_AddButton(info)

            info = UIDropDownMenu_CreateInfo()
            info.text = "Blizzard Chat"
            info.value = "blizzard"
            info.func = function()
                self:SetLocalPath({ "EditBox", "ChannelColorMode", option.key }, "blizzard")
                refreshRows()
            end
            UIDropDownMenu_AddButton(info)
        end)

        self:AddControl(colorBtn)
        self:AddControl(masterCb)
        self:AddControl(modeDropdown)
        rows[#rows + 1] = {
            key = option.key,
            master = masterCb,
            modeDropdown = modeDropdown,
            refreshColor = refreshColor,
        }

        cursor:Advance(self:ScaledRow(LAYOUT.ROW_CHANNEL_ROW))
        y = cursor:Y()
    end

    refreshRows()
    cursor:Pad(10)
end

function Interface:CreateGlobalSyncControls(parent, cursor)
    local y = cursor:Y()
    local localConf = self:GetLocalConfigRoot()
    local isGlobal = localConf.System and localConf.System.UseGlobalProfile == true

    if not isGlobal then
        local pushBtn = self:AcquireWidget("PushToGlobalButton", parent, "UIPanelButtonTemplate", "Button")
        pushBtn:SetSize(Interface._ScaleButtonWidth(200), 24)
        pushBtn:SetPoint("TOPLEFT", parent, "TOPLEFT", LAYOUT.WINDOW_PADDING, y)
        local pushLabel = self:GetTooltip("BUTTON.PUSH_TO_GLOBAL") or "Push to Global"
        pushBtn:SetText(pushLabel)
        pushBtn._yButtonTooltip = self:GetTooltip("TOOLTIP.PUSH_TO_GLOBAL")
        pushBtn:SetScript("OnClick", function()
            if YapperTable.Core and YapperTable.Core.PushToGlobal then
                YapperTable.Core:PushToGlobal()
                -- Refresh UI to show the now-global values (inherited via metatable)
                self:BuildConfigUI()
            end
        end)
        self:AttachTooltip(pushBtn, pushBtn._yButtonTooltip, pushLabel)
        self:AddControl(pushBtn)
        cursor:Advance(30)
    else
        local fs = self:CreateLabel(parent, "Using Global Profile: Settings changed here affect all characters.",
            LAYOUT.WINDOW_PADDING, y, 400, nil, "GameFontNormalSmall")
        fs:SetTextColor(0.4, 1.0, 0.4, 1)
        cursor:Advance(20)
    end
end

-- ---------------------------------------------------------------------------
-- YAS Learning Page
-- ---------------------------------------------------------------------------

local TIME_UNITS = {
    { s = 31536000, label = "y" },
    { s = 2592000,  label = "mo" },
    { s = 604800,   label = "w" },
    { s = 86400,    label = "d" },
    { s = 3600,     label = "h" },
    { s = 60,       label = "m" },
    { s = 1,        label = "s" },
}

local function FormatRelativeTime(ts)
    if not ts or ts == 0 then return "Never" end
    local now = time()
    local diff = now - ts
    if diff < 10 then return "Just now" end

    for _, unit in ipairs(TIME_UNITS) do
        if diff >= unit.s then
            local val = math_floor(diff / unit.s)
            return val .. unit.label .. " ago"
        end
    end
    return "Just now"
end

function Interface:CreateYASLearningPage(parent, cursor)
    local sc = YapperTable.Spellcheck
    local yas = sc and sc.YAS
    if not yas or not yas.GetDataSummary then
        self:CreateLabel(parent, "YAS engine not initialized.", LAYOUT.WINDOW_PADDING, cursor:Y(), 400)
        return
    end

    local locale = sc:GetLocale()
    local data = yas:GetDataSummary(locale)
    if not data then return end

    local titleFs = self:CreateLabel(
        parent,
        string_format("Adaptive Learning (YAS) - %s", locale or "Global"),
        LAYOUT.WINDOW_PADDING,
        cursor:Y(),
        400,
        self:GetTooltip("YAS.TITLE"),
        "GameFontNormal"
    )
    titleFs:SetTextColor(1, 0.82, 0)
    cursor:Advance(self:ScaledRow(LAYOUT.ROW_SECTION))

    -- Tracking overview: what YAS currently holds, against its caps.
    local c, caps = data.counts or {}, data.caps or {}
    self:CreateLabel(parent, string_format(
        "|cffaaaaaaTracking %d/%d words · %d correction pairs · %d auto-learn candidates · "
            .. "%d intent records · %d context pairs · %d phonetic patterns|r",
        c.freq or 0, caps.freq or 0, c.bias or 0, c.auto or 0,
        c.intent or 0, c.bigram or 0, c.phBias or 0),
        LAYOUT.WINDOW_PADDING, cursor:Y(), 520, nil, "GameFontHighlightSmall")
    cursor:Advance(self:ScaledRow(16))
    cursor:Pad(4)

    -- 1. Top Vocabulary Trends
    self:CreateLabel(parent, "Top Vocabulary Trends", LAYOUT.WINDOW_PADDING, cursor:Y(), 400, self:GetTooltip("YAS.SECTION.TRENDS"), "GameFontHighlightMedium")
    cursor:Advance(self:ScaledRow(20))
    
    local freqCount = 0
    if data.freq then
        for i = 1, math.min(5, #data.freq) do
            local item = data.freq[i]
            self:CreateLabel(parent, string.format("%d. %s (%d uses)", i, item.word, item.count), LAYOUT.WINDOW_PADDING + 10, cursor:Y(), 400)
            cursor:Advance(self:ScaledRow(15))
            freqCount = freqCount + 1
        end
    end
    if freqCount == 0 then
        self:CreateLabel(parent, "No word usage recorded yet.", LAYOUT.WINDOW_PADDING + 10, cursor:Y(), 400)
        cursor:Advance(self:ScaledRow(15))
    end
    cursor:Advance(self:ScaledRow(10))

    -- 2. Common Corrections
    self:CreateLabel(parent, "Common Corrections", LAYOUT.WINDOW_PADDING, cursor:Y(), 400, self:GetTooltip("YAS.SECTION.CORRECTIONS"), "GameFontHighlightMedium")
    cursor:Advance(self:ScaledRow(20))
    
    local biasCount = 0
    if data.bias then
        for i = 1, math.min(6, #data.bias) do
            local item = data.bias[i]
            local text = string.format("|cffff4444%s|r -> |cff44ff44%s|r (%d times)", item.typo, item.correction, item.count)
            self:CreateLabel(parent, text, LAYOUT.WINDOW_PADDING + 120, cursor:Y(), 460)
            cursor:Advance(self:ScaledRow(15))
            biasCount = biasCount + 1
        end
    end
    if biasCount == 0 then
        self:CreateLabel(parent, "No correction patterns learned yet.", LAYOUT.WINDOW_PADDING + 10, cursor:Y(), 400)
        cursor:Advance(self:ScaledRow(15))
    end
    cursor:Advance(self:ScaledRow(10))

    -- 3. Learning Candidates
    self:CreateLabel(parent, "Learning Candidates", LAYOUT.WINDOW_PADDING, cursor:Y(), 400, self:GetTooltip("YAS.SECTION.CANDIDATES"), "GameFontHighlightMedium")
    cursor:Advance(self:ScaledRow(20))
    
    local autoCount = 0
    if data.auto then
        for i = 1, math.min(3, #data.auto) do
            local item = data.auto[i]
            local progress = math.min(100, math.floor((item.count / (data.threshold or 10)) * 100))
            local text = string.format("%s: %d/%d (%d%% to auto-learned)", item.word, item.count, data.threshold or 10, progress)
            self:CreateLabel(parent, text, LAYOUT.WINDOW_PADDING + 120, cursor:Y(), 400)
            cursor:Advance(self:ScaledRow(15))
            autoCount = autoCount + 1
        end
    end
    if autoCount == 0 then
        self:CreateLabel(parent, "No candidate words identified for auto-learning.", LAYOUT.WINDOW_PADDING + 10, cursor:Y(), 400)
        cursor:Advance(self:ScaledRow(15))
    end
    cursor:Advance(self:ScaledRow(10))

    -- 4. Detailed Data (Granular Tables)
    self:CreateLabel(parent, "Detailed Engine Context", LAYOUT.WINDOW_PADDING, cursor:Y(), 400, self:GetTooltip("YAS.SECTION.DETAIL"), "GameFontHighlightMedium")
    cursor:Advance(self:ScaledRow(20))

    local function renderTable(list, headers, emptyMsg, maxHeight)
        if not list or #list == 0 then
            self:CreateLabel(parent, emptyMsg or "No data recorded yet.", LAYOUT.WINDOW_PADDING + 10, cursor:Y(), 400)
            cursor:Advance(self:ScaledRow(20))
            return
        end

        local headerY = cursor:Y()
        local curX = LAYOUT.WINDOW_PADDING + 5
        for _, col in ipairs(headers) do
            local fs = self:AcquireWidget("YASTableHead", parent, "GameFontNormalSmall", "FontString")
            fs:SetPoint("TOPLEFT", parent, "TOPLEFT", curX, headerY)
            fs:SetText(col.label)
            fs:SetTextColor(0.6, 0.6, 0.6)
            self:AddControl(fs)
            curX = curX + col.width
        end
        cursor:Advance(self:ScaledRow(16))

        maxHeight = maxHeight or 120
        local rowCount = #list
        local totalContentHeight = rowCount * 15 + 10
        local useScroll = totalContentHeight > maxHeight

        local container = parent
        local renderCursorY = cursor:Y()

        if useScroll then
            local sf = self:AcquireWidget("YASTableScroll", parent, nil, "ScrollFrame")
            sf:SetSize(520, maxHeight)
            sf:SetPoint("TOPLEFT", parent, "TOPLEFT", LAYOUT.WINDOW_PADDING, renderCursorY)
            self:AddControl(sf)

            local child = self:AcquireWidget("YASTableScrollChild", sf, nil, "Frame")
            child:SetSize(500, totalContentHeight)
            child:SetPoint("TOPLEFT", sf, "TOPLEFT", 0, 0)
            sf:SetScrollChild(child)

            sf:EnableMouseWheel(true)
            sf:SetScript("OnMouseWheel", function(s, delta)
                s:SetVerticalScroll(math.max(0, math.min(totalContentHeight - maxHeight, s:GetVerticalScroll() - delta * 20)))
            end)

            container = child
            renderCursorY = 0
            cursor:Advance(maxHeight + 10)
        end

        local INTENT_COLOURS = {
            INTENTIONAL = "|cff44ff44", ACCIDENT = "|cffffaa44", WAIVER = "|cff66aaff",
        }
        for i = 1, #list do
            local row = list[i]
            local rowY = renderCursorY - ((i - 1) * 15)
            local rX = useScroll and 5 or (LAYOUT.WINDOW_PADDING + 5)

            for _, col in ipairs(headers) do
                local v = row[col.key]
                local val
                if col.key == "typo" then val = row.typo or row.hash or "-"
                elseif col.key == "last" then val = FormatRelativeTime(v)
                elseif col.key == "class" then
                    local cls = (row.pinned and row.class and row.class ~= "—") and (row.class .. "*") or row.class or "-"
                    local colr = INTENT_COLOURS[row.class]
                    val = colr and (colr .. cls .. "|r") or cls
                elseif col.key == "progress" then
                    val = tostring(math.min(100, math.floor(((row.count or 0) / (data.threshold or 10)) * 100))) .. "%"
                elseif col.key == "utility" then
                    val = string.format("%.1f", v or 1)
                elseif type(v) == "number" then
                    val = col.float and string.format("%.2f", v) or tostring(v)
                else
                    val = v or "-"
                end

                local fs = self:AcquireWidget("YASTableRow", container, "GameFontHighlightSmall", "FontString")
                fs:SetPoint("TOPLEFT", container, "TOPLEFT", rX, rowY)
                fs:SetSize(col.width - 5, 14)
                fs:SetJustifyH("LEFT")
                fs:SetText(val)
                self:AddControl(fs)
                rX = rX + col.width
            end
            if not useScroll then cursor:Advance(15) end
        end
        if not useScroll then cursor:Pad(10) end
    end

    -- Intent: what YAS believes about each flagged token. A pinned class
    -- (from "Add to Dictionary"/"Ignore Word") is shown with a * suffix.
    self:CreateLabel(parent, "Intent Classification", LAYOUT.WINDOW_PADDING + 10, cursor:Y(), 520, self:GetTooltip("YAS.SECTION.INTENT"))
    cursor:Advance(self:ScaledRow(15))
    self:CreateLabel(parent, "|cffaaaaaa[* = pinned by you — immune to pruning]|r",
        LAYOUT.WINDOW_PADDING + 10, cursor:Y(), 520)
    cursor:Advance(self:ScaledRow(14))
    renderTable(data.intent, {
        { label = "Word",      width = 120, key = "word" },
        { label = "Verdict",   width = 90,  key = "class" },
        { label = "Sent",      width = 45,  key = "sentUnchanged" },
        { label = "Waived",    width = 55,  key = "waived" },
        { label = "Fixed",     width = 45,  key = "corrected" },
        { label = "Last Seen", width = 110, key = "last" },
    }, "No intent evidence recorded yet.", 120)

    -- Bigrams: habitual prev -> next transitions feeding context scoring.
    self:CreateLabel(parent, "Context Habits", LAYOUT.WINDOW_PADDING + 10, cursor:Y(), 520, self:GetTooltip("YAS.SECTION.CONTEXT"))
    cursor:Advance(self:ScaledRow(15))
    self:CreateLabel(parent, "|cffaaaaaa[<s> = sentence opener]|r",
        LAYOUT.WINDOW_PADDING + 10, cursor:Y(), 520)
    cursor:Advance(self:ScaledRow(14))
    renderTable(data.bigram, {
        { label = "Previous",  width = 160, key = "prev" },
        { label = "Then",      width = 160, key = "nxt" },
        { label = "Times",     width = 55,  key = "count" },
        { label = "Last Seen", width = 110, key = "last" },
    }, "No word-pair habits recorded yet.", 120)

    -- Error profile: which slip classes dominate your typos, plus the
    -- substitution confusion pairs (a>e means you typed a where e belonged).
    self:CreateLabel(parent, "Typing Error Profile", LAYOUT.WINDOW_PADDING + 10, cursor:Y(), 520, self:GetTooltip("YAS.SECTION.ERRORS"))
    cursor:Advance(self:ScaledRow(15))
    renderTable(data.errOps, {
        { label = "Error Type", width = 180, key = "op" },
        { label = "Count",      width = 80,  key = "count" },
    }, "No error profile yet.", 80)
    renderTable(data.errConf, {
        { label = "Confusion (typed > meant)", width = 180, key = "pair" },
        { label = "Count",                     width = 80,  key = "count" },
    }, "No letter-confusion data yet.", 80)

    -- Learned scoring model: per-signal multipliers over the frozen weights.
    self:CreateLabel(parent, "Learned Scoring Model", LAYOUT.WINDOW_PADDING + 10, cursor:Y(), 520, self:GetTooltip("YAS.SECTION.MODEL"))
    cursor:Advance(self:ScaledRow(15))
    local m = data.model
    if m then
        self:CreateLabel(parent, string.format(
            "|cffaaaaaa%d updates · self-eval: %d promoted picks kept, %d re-corrected (model regresses above 40%%)|r",
            m.updates or 0, m.evalAccepted or 0, m.evalRecorrected or 0),
            LAYOUT.WINDOW_PADDING + 10, cursor:Y(), 520)
        cursor:Advance(self:ScaledRow(14))
    end
    renderTable(m and m.mults, {
        { label = "Signal",     width = 180, key = "feature" },
        { label = "Multiplier", width = 90,  key = "value", float = true },
    }, "No learned scoring yet (neutral model).", 110)

    -- Shadow autocorrect decisions (opt-in; nothing mutates text).
    self:CreateLabel(parent, "Autocorrect Shadow Log", LAYOUT.WINDOW_PADDING + 10, cursor:Y(), 520, self:GetTooltip("YAS.SECTION.AUTOCORR"))
    cursor:Advance(self:ScaledRow(15))
    if not data.shadowEnabled then
        self:CreateLabel(parent, "|cffaaaaaa[Disabled — set Spellcheck.YASAutocorrectShadow to observe would-be autocorrections]|r",
            LAYOUT.WINDOW_PADDING + 10, cursor:Y(), 520)
        cursor:Advance(self:ScaledRow(14))
        cursor:Pad(6)
    else
        renderTable(data.autocorr, {
            { label = "Typo",         width = 120, key = "typo" },
            { label = "Would pick",   width = 140, key = "suggestion" },
            { label = "Tier",         width = 75,  key = "tier" },
            { label = "Conf",         width = 55,  key = "conf", float = true },
            { label = "When",         width = 95,  key = "last" },
        }, "No shadow decisions recorded yet.", 120)
    end

    -- Utility > 1.0 means the user implicitly confirmed the correction was
    -- useful (YAS promoted a lower-ranked candidate and the user accepted it).
    self:CreateLabel(parent, "Correction Bias (Full)", LAYOUT.WINDOW_PADDING + 10, cursor:Y(), 520, self:GetTooltip("YAS.SECTION.BIAS"))
    cursor:Advance(self:ScaledRow(15))
    self:CreateLabel(parent, "|cffaaaaaa[Utility > 1.0 = implicitly learned — user accepted a YAS-promoted candidate]|r",
        LAYOUT.WINDOW_PADDING + 10, cursor:Y(), 520)
    cursor:Advance(self:ScaledRow(14))
    renderTable(data.bias, {
        { label = "Typo",       width = 130, key = "typo" },
        { label = "Correction", width = 130, key = "correction" },
        { label = "Uses",       width = 55,  key = "count" },
        { label = "Utility",    width = 55,  key = "utility" },
        { label = "Last Seen",  width = 110, key = "last" },
    }, "No correction patterns learned yet.", 120)

    -- Phonetic bias: patterns learned by sound, applied even to typos YAS
    -- has never seen before.
    self:CreateLabel(parent, "Phonetic Pattern Bias", LAYOUT.WINDOW_PADDING + 10, cursor:Y(), 520, self:GetTooltip("YAS.SECTION.PHONETIC"))
    cursor:Advance(self:ScaledRow(15))
    self:CreateLabel(parent, "|cffaaaaaa[Generalised corrections by sound — hash is the phonetic fingerprint of the typo]|r",
        LAYOUT.WINDOW_PADDING + 10, cursor:Y(), 520)
    cursor:Advance(self:ScaledRow(14))
    renderTable(data.phBias, {
        { label = "Phonetic Hash", width = 130, key = "typo" },
        { label = "Correction",   width = 130, key = "correction" },
        { label = "Uses",         width = 55,  key = "count" },
        { label = "Last Seen",    width = 110, key = "last" },
    }, "No phonetic patterns learned yet.", 120)

    -- Rejections: explicit ("More..." click) or implicit (ResolveImplicitTrace
    -- saw the user retype over a YAS suggestion).
    self:CreateLabel(parent, "Rejected Suggestions / Implicit Backtracks", LAYOUT.WINDOW_PADDING + 10, cursor:Y(), 520, self:GetTooltip("YAS.SECTION.REJECTIONS"))
    cursor:Advance(self:ScaledRow(15))
    self:CreateLabel(parent, "|cffaaaaaa[Populated when user clicks \"More...\" or manually retypes over a YAS suggestion]|r",
        LAYOUT.WINDOW_PADDING + 10, cursor:Y(), 520)
    cursor:Advance(self:ScaledRow(14))
    renderTable(data.negBias, {
        { label = "Typo",      width = 130, key = "typo" },
        { label = "Rejected",  width = 130, key = "word" },
        { label = "Rejections",width = 70,  key = "count" },
        { label = "Penalty",   width = 55,  key = "utility" },
        { label = "Last Seen", width = 110, key = "last" },
    }, "No rejections or backtracks recorded yet.", 120)

    -- Full Vocabulary Frequency
    self:CreateLabel(parent, "Complete Vocabulary", LAYOUT.WINDOW_PADDING + 10, cursor:Y(), 520, self:GetTooltip("YAS.SECTION.VOCAB"))
    cursor:Advance(self:ScaledRow(15))
    renderTable(data.freq, {
        { label = "Word",      width = 270, key = "word" },
        { label = "Uses",      width = 80,  key = "count" },
        { label = "Last Seen", width = 110, key = "last" },
    }, "No word usage recorded yet.", 150)

    cursor:Advance(self:ScaledRow(20))

    -- 5. Management
    self:CreateLabel(parent, "Management", LAYOUT.WINDOW_PADDING, cursor:Y(), 400, self:GetTooltip("YAS.SECTION.MANAGEMENT"), "GameFontHighlightMedium")
    cursor:Advance(self:ScaledRow(20))

    local resetAllBtn = self:AcquireWidget("YASResetAll", parent, "UIPanelButtonTemplate", "Button")
    resetAllBtn:SetSize(Interface._ScaleButtonWidth(180), 24)
    resetAllBtn:SetPoint("TOPLEFT", parent, "TOPLEFT", LAYOUT.WINDOW_PADDING + 10, cursor:Y() - 2)
    resetAllBtn:SetText(string_format("Reset %s Learning", locale or "All"))
    self:AttachTooltip(resetAllBtn, self:GetTooltip("YAS.RESET"))
    resetAllBtn:SetScript("OnClick", function()
        StaticPopup_Show("YAPPER_CONFIRM_RESET_LEARNING", locale or "All")
    end)
    self:AddControl(resetAllBtn)

    -- Toast preview: fires the same code path as a real learned-word
    -- notification so users can see where the card lands on their layout.
    local previewBtn = self:AcquireWidget("YASToastPreview", parent, "UIPanelButtonTemplate", "Button")
    previewBtn:SetSize(Interface._ScaleButtonWidth(180), 24)
    previewBtn:SetPoint("TOPLEFT", resetAllBtn, "TOPRIGHT", 10, 0)
    previewBtn:SetText("Preview Learned-Word Toast")
    self:AttachTooltip(previewBtn, "Show the toast Yapper displays when YAS learns a new word. Nothing is learned.")
    previewBtn:SetScript("OnClick", function()
        if YapperTable.Toast and YapperTable.Toast.ShowLearned then
            YapperTable.Toast:ShowLearned("exampleword", locale)
        end
    end)
    self:AddControl(previewBtn)
    cursor:Advance(30)
end

function Interface:CreateQueueDiagnostics(parent, cursor)
    local y = cursor:Y()
    self:CreateLabel(
        parent,
        "Queue Diagnostics",
        LAYOUT.WINDOW_PADDING,
        y,
        400,
        "Live state for the event-driven send pipeline.",
        "GameFontNormal"
    )
    cursor:Advance(self:ScaledRow(LAYOUT.ROW_SECTION))

    local frame = self:AcquireWidget("QueueDiagnosticsFrame", parent, nil, "Frame")
    frame:SetPoint("TOPLEFT", parent, "TOPLEFT", LAYOUT.WINDOW_PADDING, cursor:Y())
    frame:SetSize(520, 10)
    self:AddControl(frame)

    local refreshBtn = self:AcquireWidget("QueueDiagnosticsRefresh", parent, "UIPanelButtonTemplate", "Button")
    refreshBtn:SetSize(Interface._ScaleButtonWidth(78), 20)
    refreshBtn:SetPoint("TOPLEFT", parent, "TOPLEFT", LAYOUT.WINDOW_PADDING + 360, cursor:Y() - 2)
    refreshBtn:SetText("Refresh")
    self:AddControl(refreshBtn)

    local rows = {
        { label = "Active",           key = "active" },
        { label = "Policy",           key = "policyClass" },
        { label = "Chat Type",        key = "chatType" },
        { label = "Expected Ack",     key = "expectedAckEvent" },
        { label = "Pending Chunks",   key = "pending" },
        { label = "In Flight",        key = "inFlight" },
        { label = "Needs Continue",   key = "needsContinue" },
        { label = "Strict Ack Match", key = "strictAck" },
    }

    local rowHeight = self:ScaledRow(22)
    local rowY = 0

    for _, row in ipairs(rows) do
        local labelFs = self:AcquireWidget("QueueDiagLabel", frame, "GameFontHighlightSmall", "FontString")
        labelFs:SetFontObject("GameFontHighlightSmall")
        labelFs:SetTextColor(0.85, 0.85, 0.85, 1)
        labelFs:SetPoint("TOPLEFT", frame, "TOPLEFT", 0, -rowY)
        labelFs:SetText(row.label .. ":")
        self:AddControl(labelFs)

        local valueFs = self:AcquireWidget("QueueDiagValue", frame, "GameFontHighlightSmall", "FontString")
        valueFs:SetFontObject("GameFontHighlightSmall")
        valueFs:SetTextColor(1, 1, 1, 1)
        valueFs:SetPoint("TOPLEFT", frame, "TOPLEFT", 200, -rowY)
        valueFs:SetText("-")
        self:AddControl(valueFs)

        row._value = valueFs
        rowY = rowY + rowHeight
    end

    frame._yDiagRows = rows
    frame._yNextUpdate = 0

    local function formatValue(value)
        if value == nil then return "-" end
        if type(value) == "boolean" then
            return value and "Yes" or "No"
        end
        return tostring(value)
    end

    local function RefreshQueueDiagnostics(selfFrame)
        local q = YapperTable.Queue
        local snapshot = q and q.GetActivePolicySnapshot and q:GetActivePolicySnapshot() or {}

        for _, row in ipairs(selfFrame._yDiagRows) do
            local value = nil
            if row.key == "needsContinue" then
                value = q and q.NeedsContinue or false
            elseif row.key == "strictAck" then
                value = q and q.StrictAckMatching or false
            else
                value = snapshot[row.key]
            end
            row._value:SetText(formatValue(value))
        end
    end

    refreshBtn:SetScript("OnClick", function()
        RefreshQueueDiagnostics(frame)
    end)

    frame:SetScript("OnUpdate", function(selfFrame, elapsed)
        if Interface.IsVisible ~= true or Interface._activeCategory ~= "diagnostics" then
            return
        end

        selfFrame._yNextUpdate = (selfFrame._yNextUpdate or 0) - elapsed
        if selfFrame._yNextUpdate > 0 then return end
        selfFrame._yNextUpdate = 0.2
        RefreshQueueDiagnostics(selfFrame)
    end)

    cursor:Advance(rowY)
    cursor:Pad(10)
end

function Interface:CreateTutorialPage(parent, cursor)
    local P = LAYOUT
    local W = 520  -- content width
    local help = YapperTable.HelpContent or {}

    local function heading(text)
        local fs = self:AcquireWidget("TutHead", parent, "GameFontNormalLarge", "FontString")
        fs:SetFontObject("GameFontNormalLarge")
        fs:SetTextColor(0.9, 0.75, 0.2, 1)
        fs:SetPoint("TOPLEFT", parent, "TOPLEFT", P.WINDOW_PADDING, cursor:Y())
        fs:SetWidth(W)
        fs:SetJustifyH("LEFT")
        fs:SetWordWrap(false)
        fs:SetText(text)
        self:AddControl(fs)
        cursor:Advance(self:ScaledRow(20))
    end

    local function body(text)
        local fs = self:AcquireWidget("TutBody", parent, "GameFontHighlightSmall", "FontString")
        fs:SetFontObject("GameFontHighlightSmall")
        fs:SetTextColor(0.85, 0.85, 0.85, 1)
        fs:SetPoint("TOPLEFT", parent, "TOPLEFT", P.WINDOW_PADDING, cursor:Y())
        fs:SetWidth(W)
        fs:SetJustifyH("LEFT")
        fs:SetWordWrap(true)
        self:ApplyUIFontScaleToFontString(fs)
        fs:SetText(text)
        self:AddControl(fs)
        local h = math_max(fs:GetStringHeight(), 14)
        cursor:Advance(math_max(self:ScaledRow(18), h + 4))
    end

    local function sep()
        cursor:Pad(8)
        -- Use a poolable Frame as separator so ClearConfigControls can hide
        -- it on page switch; a bare CreateTexture child is never pooled.
        local f = self:AcquireWidget("TutSep", parent, nil, "Frame")
        f:SetSize(W, 1)
        f:SetPoint("TOPLEFT", parent, "TOPLEFT", P.WINDOW_PADDING, cursor:Y())
        local tex = f._sepTex
        if not tex then
            tex = f:CreateTexture(nil, "ARTWORK")
            tex:SetAllPoints(f)
            f._sepTex = tex
        end
        tex:SetColorTexture(0.4, 0.4, 0.4, 0.4)
        tex:Show()
        self:AddControl(f)
        cursor:Advance(self:ScaledRow(10))
    end

    local function renderParts(parts)
        local rendered = {}
        local function appendPart(part)
            if type(part) == "table" and part.kind == "key" then
                rendered[#rendered + 1] = "|cFFFFD700" .. tostring(part.text or "") .. "|r"
            else
                rendered[#rendered + 1] = tostring(part or "")
            end
        end

        if type(parts) == "table" and type(parts.ForEach) == "function" then
            parts.ForEach(appendPart)
        else
            for _, part in ipairs(parts or {}) do
                appendPart(part)
            end
        end
        return table_concat(rendered)
    end

    self:CreateLabel(
        parent,
        help.Title or "How to use Yapper",
        P.WINDOW_PADDING,
        cursor:Y(),
        W,
        help.Subtitle or "A quick reference for Yapper's chat features.",
        "GameFontNormal"
    )
    cursor:Advance(self:ScaledRow(P.ROW_SECTION))

    if type(help.ForEachItem) == "function" then
        help.ForEachItem(function(item)
            if item.kind == "heading" then
                heading(item.text)
            elseif item.kind == "body" then
                body(renderParts(item.parts))
            elseif item.kind == "separator" then
                sep()
            end
        end)
    end

    cursor:Pad(10)
end

function Interface:CreateCreditsPage(parent, cursor)
    self:CreateLabel(
        parent,
        "Credits",
        LAYOUT.WINDOW_PADDING,
        cursor:Y(),
        500,
        "Things used by Yapper and their licenses.",
        "GameFontNormal"
    )
    cursor:Advance(self:ScaledRow(LAYOUT.ROW_SECTION))

    self:CreateLabel(
        parent,
        "Spellcheck Dictionaries",
        LAYOUT.WINDOW_PADDING,
        cursor:Y(),
        500,
        "Spellcheck wordlists are derived from Hunspell dictionaries.",
        "GameFontNormal"
    )
    cursor:Advance(self:ScaledRow(LAYOUT.ROW_SECTION))

    local function addLine(text)
        local fs = self:AcquireWidget("CreditsLine", parent, "GameFontHighlightSmall", "FontString")
        fs:SetFontObject("GameFontHighlightSmall")
        fs:SetTextColor(0.9, 0.9, 0.9, 1)
        fs:SetPoint("TOPLEFT", parent, "TOPLEFT", LAYOUT.WINDOW_PADDING, cursor:Y())
        fs:SetWidth(520)
        fs:SetJustifyH("LEFT")
        fs:SetWordWrap(true)
        self:ApplyUIFontScaleToFontString(fs)
        fs:SetText(text)
        self:AddControl(fs)
        local h = math_max(fs:GetStringHeight(), 14)
        cursor:Advance(math_max(self:ScaledRow(18), h + 4))
    end

    addLine("Source: https://github.com/wooorm/dictionaries")
    addLine("Each dictionary retains its original license. See dictionaries/<code>/license in the source repo.")
    cursor:Pad(6)

    addLine("Bundled dictionaries:")
    for _, entry in ipairs(CREDITS_DICTIONARIES_BUNDLED) do
        addLine(string_format(
            "%s (%s) - %s - %s",
            entry.locale,
            entry.label,
            entry.package,
            entry.license
        ))
    end

    cursor:Pad(6)
    addLine("Optional dictionary addons:")
    addLine("Install the locale addon to enable it in Yapper settings.")
    addLine("Addon naming: Yapper_Dict_<locale> (example: Yapper_Dict_frFR).")
    for _, entry in ipairs(CREDITS_DICTIONARIES_OPTIONAL) do
        addLine(string_format(
            "%s (%s) - %s - %s",
            entry.locale,
            entry.label,
            entry.package,
            entry.license
        ))
    end

    cursor:Pad(10)
end

function Interface:CreateChangelogPage(parent, cursor)
    local cfgSize = self:GetConfigPath({ "FrameSettings", "WhatsNewFontSize" }) or 12
    local uiOffset = self:GetUIFontOffset()
    local textW = 500

    self:ForEachWhatsNewVersion(false, function(version, notes)
        -- Version Header
        local vHeader = self:CreateLabel(parent, "Version " .. version, LAYOUT.WINDOW_PADDING, cursor:Y(), textW, nil, "GameFontNormalLarge", true)
        vHeader:SetTextColor(1, 0.9, 0, 1)
        local vFont, _, vFlags = vHeader:GetFont()
        vHeader:SetFont(vFont, math_max(8, cfgSize + 4 + uiOffset), vFlags)
        vHeader._ySkipUIFontScale = true
        cursor:Advance(vHeader:GetStringHeight() + 6)

        for _, entry in ipairs(notes) do
            local hLabel = self:CreateLabel(parent, entry.title, LAYOUT.WINDOW_PADDING + 12, cursor:Y(), textW - 12, nil, "GameFontNormal", true)
            hLabel:SetTextColor(1, 0.82, 0, 0.95)
            local hFont, _, hFlags = hLabel:GetFont()
            hLabel:SetFont(hFont, math_max(8, cfgSize + 2 + uiOffset), hFlags)
            hLabel._ySkipUIFontScale = true
            cursor:Advance(hLabel:GetStringHeight() + 2)

            -- Clean body text of trailing newlines/spaces
            local cleanBody = (entry.body or ""):match("^%s*(.-)%s*$")
            local bLabel = self:AcquireWidget("ChangelogBody", parent, "GameFontHighlightSmall", "FontString")
            bLabel:SetFontObject("GameFontHighlightSmall")
            bLabel:SetTextColor(0.8, 0.8, 0.8, 1)
            bLabel:SetPoint("TOPLEFT", parent, "TOPLEFT", LAYOUT.WINDOW_PADDING + 12, cursor:Y())
            bLabel:SetWidth(textW - 12)
            bLabel:SetJustifyH("LEFT")
            bLabel:SetWordWrap(true)
            local bFont, _, bFlags = bLabel:GetFont()
            bLabel:SetFont(bFont, math_max(8, cfgSize + uiOffset), bFlags)
            bLabel:SetText(cleanBody)
            bLabel._ySkipUIFontScale = true
            self:AddControl(bLabel)
            cursor:Advance(bLabel:GetStringHeight() + 10)
        end
        cursor:Pad(6)
    end)
end

function Interface:CreateSpellcheckLocaleDropdown(parent, label, path, cursor)
    local y = cursor:Y()
    self:CreateLabel(parent, label, LAYOUT.LABEL_X, y - 2, LAYOUT.LABEL_WIDTH, self:GetTooltip(JoinPath(path)))

    local dd = self:AcquireWidget("Dropdown", parent, "UIDropDownMenuTemplate", "Frame")
    dd:SetPoint("TOPLEFT", parent, "TOPLEFT", 165, y - 4)
    UIDropDownMenu_SetWidth(dd, 180)

    local spell = YapperTable and YapperTable.Spellcheck
    local current = self:GetConfigPath(path)
    local wasUnset = false
    if not current or current == "" then
        wasUnset = true
        if spell and spell.GetLocale then
            current = spell:GetLocale()
        else
            current = (GetLocale and GetLocale()) or "enUS"
        end
    end
    -- If this is the first run (user hasn't chosen a locale), persist the chosen default.
    if wasUnset then
        self:SetLocalPath(path, current)
    end
    UIDropDownMenu_SetText(dd, tostring(current))

    UIDropDownMenu_Initialize(dd, function(frame, level)
        local spell = YapperTable and YapperTable.Spellcheck
        local locales = spell and spell.KnownLocales or { "enUS", "enGB" }
        for _, locale in ipairs(locales) do
            local info = UIDropDownMenu_CreateInfo()
            local available = spell and spell.IsLocaleAvailable and spell:IsLocaleAvailable(locale)
            local canLoad = spell and spell.CanLoadLocale and spell:CanLoadLocale(locale)
            local labelText = locale

            if not available then
                if canLoad then
                    labelText = locale .. " (installed)"
                else
                    labelText = locale .. " (addon missing)"
                end
            end

            info.text = labelText
            info.checked = (locale == current)
            info.disabled = (not available and not canLoad)
            info.func = function()
                if spell and spell.ApplyState then
                    if not spell:ApplyState(spell:IsEnabled(), locale) then
                        if spell.Notify then
                            if spell.HasLocaleAddon and spell:HasLocaleAddon(locale) then
                                spell:Notify("Yapper: failed to load " ..
                                    (spell:GetLocaleAddon(locale) or "") .. " for " .. locale .. ".")
                            else
                                spell:Notify("Yapper: install the " ..
                                    (spell:GetLocaleAddon(locale) or "") .. " addon to use " .. locale .. ".")
                            end
                        end
                        return
                    end
                end
                current = locale
                Interface:SetLocalPath(path, locale)
                UIDropDownMenu_SetText(frame, locale)

                -- Only prompt for a reload if spellcheck is enabled and a
                -- dictionary is resident that would benefit from a purge.
                local shouldPrompt =
                    spell and spell.IsEnabled and spell:IsEnabled()
                    and spell.Dictionaries and next(spell.Dictionaries) ~= nil
                if shouldPrompt then
                    StaticPopup_Show("YAPPER_LOCALE_CHANGE_RELOAD")
                end
            end
            UIDropDownMenu_AddButton(info, level)
        end
    end)

    local resetBtn = Interface:CreateResetButton(parent, LAYOUT.RESET_X, y - 4, function()
        local d = Interface:GetDefaultPath(path)
        current = d
        Interface:SetLocalPath(path, d)
        UIDropDownMenu_SetText(dd, d)
    end)

    local disabled = self:IsPathDisabledByTheme(path)
    if disabled then
        dd:SetAlpha(0.6)
        resetBtn:SetEnabled(false)
        resetBtn:SetAlpha(0.6)
    else
        dd:SetAlpha(1.0)
        resetBtn:SetEnabled(true)
        resetBtn:SetAlpha(1.0)
    end

    self:AddControl(dd)
    cursor:Advance(self:ScaledRow(LAYOUT.ROW_TEXT_INPUT))
    return dd
end

function Interface:CreateSpellcheckKeyboardLayoutDropdown(parent, label, path, cursor)
    local y = cursor:Y()
    self:CreateLabel(parent, label, LAYOUT.LABEL_X, y - 2, LAYOUT.LABEL_WIDTH, self:GetTooltip(JoinPath(path)))

    local dd = self:AcquireWidget("Dropdown", parent, "UIDropDownMenuTemplate", "Frame")
    dd:SetPoint("TOPLEFT", parent, "TOPLEFT", 165, y - 4)
    UIDropDownMenu_SetWidth(dd, 180)

    local current = self:GetConfigPath(path) or "QWERTY"
    UIDropDownMenu_SetText(dd, current)

    UIDropDownMenu_Initialize(dd, function(frame, level)
        -- Layouts are owned by the active language engine (KBLayouts); when
        -- no engine is loaded the dropdown offers just the current value.
        local spell = YapperTable and YapperTable.Spellcheck
        local layouts = (spell and spell.GetKeyboardLayoutNames and spell:GetKeyboardLayoutNames()) or {}
        if #layouts == 0 then
            layouts = { current }
        else
            -- Keep a saved-but-unknown layout selectable (engine may load later).
            local found = false
            for _, l in ipairs(layouts) do
                if l == current then found = true break end
            end
            if not found and type(current) == "string" and current ~= "" then
                layouts[#layouts + 1] = current
                table.sort(layouts)
            end
        end
        for _, layout in ipairs(layouts) do
            local info = UIDropDownMenu_CreateInfo()
            info.text = layout
            info.checked = (layout == current)
            info.func = function()
                current = layout
                Interface:SetLocalPath(path, layout)
                UIDropDownMenu_SetText(frame, layout)
            end
            UIDropDownMenu_AddButton(info, level)
        end
    end)

    local resetBtn = Interface:CreateResetButton(parent, LAYOUT.RESET_X, y - 4, function()
        local d = Interface:GetDefaultPath(path)
        current = d
        Interface:SetLocalPath(path, d)
        UIDropDownMenu_SetText(dd, d)
    end)

    local disabled = self:IsPathDisabledByTheme(path)
    if disabled then
        dd:SetAlpha(0.6)
        resetBtn:SetEnabled(false)
        resetBtn:SetAlpha(0.6)
    else
        dd:SetAlpha(1.0)
        resetBtn:SetEnabled(true)
        resetBtn:SetAlpha(1.0)
    end

    self:AddControl(dd)
    cursor:Advance(self:ScaledRow(LAYOUT.ROW_TEXT_INPUT))
    return dd
end

function Interface:CreateSpellcheckUserDictEditor(parent, cursor)
    local spell = YapperTable and YapperTable.Spellcheck
    if not spell then return end

    cursor:Pad(10)
    self:CreateLabel(
        parent,
        "Spellcheck User Dictionary",
        LAYOUT.WINDOW_PADDING,
        cursor:Y(),
        520,
        "Edit added and ignored words per dictionary locale.",
        "GameFontNormal"
    )
    cursor:Advance(self:ScaledRow(LAYOUT.ROW_SECTION))

    local y = cursor:Y()
    self:CreateLabel(parent, "Dictionary to edit", LAYOUT.LABEL_X, y - 2, LAYOUT.LABEL_WIDTH)

    local dd = self:AcquireWidget("Dropdown", parent, "UIDropDownMenuTemplate", "Frame")
    dd:SetPoint("TOPLEFT", parent, "TOPLEFT", 165, y - 4)
    UIDropDownMenu_SetWidth(dd, 180)

    local current = self._spellcheckUserDictLocale
    if not current or current == "" then
        current = (spell.GetLocale and spell:GetLocale()) or (GetLocale and GetLocale()) or "enUS"
    end
    self._spellcheckUserDictLocale = current
    UIDropDownMenu_SetText(dd, tostring(current))

    local function TextToList(text)
        local out = {}
        for line in (text or ""):gmatch("[^\r\n]+") do
            local word = TrimString(line)
            if word ~= "" then
                out[#out + 1] = word
            end
        end
        return out
    end

    local function ListToText(list)
        if not list or #list == 0 then return "" end
        return table_concat(list, "\n")
    end

    local function RefreshEditors()
        local locale = self._spellcheckUserDictLocale
        local dict = spell.GetUserDict and spell:GetUserDict(locale) or nil
        local added = dict and dict.AddedWords or {}
        local ignored = dict and dict.IgnoredWords or {}
        local blocked = dict and dict.BlockedWords or {}
        if self._spellcheckUserDictAddedEdit then
            self._spellcheckUserDictAddedEdit:SetText(ListToText(added))
        end
        if self._spellcheckUserDictIgnoredEdit then
            self._spellcheckUserDictIgnoredEdit:SetText(ListToText(ignored))
        end
        if self._spellcheckUserDictBlockedEdit then
            self._spellcheckUserDictBlockedEdit:SetText(ListToText(blocked))
        end
    end

    UIDropDownMenu_Initialize(dd, function(frame, level)
        local locales = {}
        if spell.GetKnownLocales then
            locales = spell:GetKnownLocales()
        elseif spell.GetAvailableLocales then
            locales = spell:GetAvailableLocales()
        end
        if #locales == 0 then
            locales = { current }
        end

        for _, locale in ipairs(locales) do
            local info = UIDropDownMenu_CreateInfo()
            info.text = tostring(locale)
            info.checked = (locale == current)
            info.func = function()
                current = locale
                self._spellcheckUserDictLocale = locale
                UIDropDownMenu_SetText(frame, locale)
                RefreshEditors()
            end
            UIDropDownMenu_AddButton(info, level)
        end
    end)

    self:AddControl(dd)
    cursor:Advance(self:ScaledRow(LAYOUT.ROW_TEXT_INPUT))

    local function CreateMultiLineBox(labelText)
        local labelY = cursor:Y()
        self:CreateLabel(parent, labelText, LAYOUT.LABEL_X, labelY - 2, LAYOUT.LABEL_WIDTH)

        local sf = self:AcquireWidget("SpellcheckUserDictScroll", parent, "InputScrollFrameTemplate", "ScrollFrame")
        sf:SetPoint("TOPLEFT", parent, "TOPLEFT", LAYOUT.CONTROL_X, labelY)
        sf:SetSize(300, 110)
        sf:SetClipsChildren(true)
        local edit = sf.EditBox
        if edit then
            edit:SetAutoFocus(false)
            edit:SetMultiLine(true)
            edit:SetMaxLetters(0)
            edit:SetFontObject(GameFontHighlightSmall)
            edit:SetWidth(sf:GetWidth() - 20)

            local function RefreshWordCount()
                if not sf.CharCount then return end
                local count = 0
                for line in (edit:GetText() or ""):gmatch("[^\r\n]+") do
                    if TrimString(line) ~= "" then
                        count = count + 1
                    end
                end
                sf.CharCount:SetText("Words: " .. count)
            end

            edit:SetScript("OnEscapePressed", function(selfFrame)
                selfFrame:ClearFocus()
            end)
            edit:SetScript("OnTextChanged", function(selfFrame, isUserChange)
                InputScrollFrame_OnTextChanged(selfFrame, isUserChange)
                RefreshWordCount()
            end)

            sf.hideCharCount = false
            if sf.CharCount then sf.CharCount:Show() end
            RefreshWordCount()
        end

        self:AddControl(sf)
        -- NOTE: sf.EditBox is a template child. Do NOT give it a widgetType or add it
        -- to DynamicControls -- doing so causes it to be pooled and hidden, breaking
        -- the ScrollFrame after the first UI rebuild.
        cursor:Advance(120)
        return edit
    end

    local addedEdit = CreateMultiLineBox("Added words (one per line)")
    self._spellcheckUserDictAddedEdit = addedEdit
    local ignoredEdit = CreateMultiLineBox("Ignored words (one per line)")
    self._spellcheckUserDictIgnoredEdit = ignoredEdit
    local blockedEdit = CreateMultiLineBox("Blocked words (one per line)")
    self._spellcheckUserDictBlockedEdit = blockedEdit

    local function commit(editBox, kind)
        local locale = self._spellcheckUserDictLocale
        local dict = spell.GetUserDict and spell:GetUserDict(locale) or nil
        if not dict then return end
        local list = TextToList(editBox and editBox:GetText() or "")
        if kind == "added" then
            dict.AddedWords = list
        elseif kind == "ignored" then
            dict.IgnoredWords = list
        elseif kind == "blocked" then
            dict.BlockedWords = list
        end
        if spell.TouchUserDict then
            spell:TouchUserDict(dict)
        end

        if spell.ScheduleRefresh then
            spell:ScheduleRefresh()
        end
    end

    if addedEdit then
        addedEdit:SetScript("OnEditFocusLost", function(selfFrame)
            commit(selfFrame, "added")
        end)
    end
    if ignoredEdit then
        ignoredEdit:SetScript("OnEditFocusLost", function(selfFrame)
            commit(selfFrame, "ignored")
        end)
    end
    if blockedEdit then
        blockedEdit:SetScript("OnEditFocusLost", function(selfFrame)
            commit(selfFrame, "blocked")
        end)
    end

    RefreshEditors()
end

function Interface:CreateThemeDropdown(parent, label, path, cursor)
    local y = cursor:Y()
    self:CreateLabel(parent, label, LAYOUT.LABEL_X, y - 2, LAYOUT.LABEL_WIDTH, self:GetTooltip(JoinPath(path)))

    local dd = self:AcquireWidget("Dropdown", parent, "UIDropDownMenuTemplate", "Frame")
    dd:SetPoint("TOPLEFT", parent, "TOPLEFT", 165, y - 4)
    UIDropDownMenu_SetWidth(dd, 180)

    local current = self:GetConfigPath(path) or (YapperTable.Theme and YapperTable.Theme._current)
    UIDropDownMenu_SetText(dd, tostring(current or "Default"))

    UIDropDownMenu_Initialize(dd, function(frame, level)
        local names = {}
        if YapperTable and YapperTable.GetRegisteredThemes then
            names = YapperTable:GetRegisteredThemes()
        elseif YapperTable and YapperTable.Theme and YapperTable.Theme.GetRegisteredNames then
            names = YapperTable.Theme:GetRegisteredNames()
        end

        -- Ensure there's at least the default entry.
        if #names == 0 then names = { "Yapper Default" } end

        for _, name in ipairs(names) do
            local info = UIDropDownMenu_CreateInfo()
            info.text = name
            info.checked = (name == current)
            info.func = function()
                current = name
                Interface:SetLocalPath(path, name)
                Utils:VerbosePrint("Interface: theme selected -> " .. tostring(name))
                UIDropDownMenu_SetText(frame, name)
            end
            UIDropDownMenu_AddButton(info, level)
        end
    end)

    self:AddControl(dd)
    cursor:Advance(self:ScaledRow(LAYOUT.ROW_TEXT_INPUT))
    return dd
end
