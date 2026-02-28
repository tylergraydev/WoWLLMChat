local ADDON_NAME = ...

-- Saved variables (loaded by WoW from SavedVariables)
WoWLLMChatDB = WoWLLMChatDB or {}

local defaults = {
    Enabled = false,
    Width = 400,
    Height = 350,
    FontSize = 13,
    Position = { "CENTER", nil, "CENTER", 300, 0 },
}

local LLM = {}
local chatFrame
local messageID = 0
local pendingChunks = {}
local waitingForResponse = false
local timeoutTimer = nil

-- ────────────────────────────────────────────
-- Helpers
-- ────────────────────────────────────────────
local function GetDB()
    for k, v in pairs(defaults) do
        if WoWLLMChatDB[k] == nil then
            WoWLLMChatDB[k] = v
        end
    end
    return WoWLLMChatDB
end

local function RGB(r, g, b)
    return r / 255, g / 255, b / 255
end

-- ────────────────────────────────────────────
-- Chat frame UI
-- ────────────────────────────────────────────
local function AddMessage(text, r, g, b)
    if not chatFrame then return end
    local msgFrame = chatFrame.messageFrame
    msgFrame:AddMessage(text, r, g, b)
end

local function ShowStatus(text)
    if chatFrame and chatFrame.statusText then
        chatFrame.statusText:SetText(text or "")
    end
end

local function SetWaiting(state)
    waitingForResponse = state
    if chatFrame then
        chatFrame.sendButton:SetEnabled(not state)
        chatFrame.editBox:SetEnabled(not state)
    end
    if state then
        ShowStatus("Waiting for response...")
    else
        ShowStatus("")
    end
end

local function CancelTimeout()
    if timeoutTimer then
        timeoutTimer:Cancel()
        timeoutTimer = nil
    end
end

local function StartTimeout()
    CancelTimeout()
    timeoutTimer = C_Timer.NewTimer(60, function()
        if waitingForResponse then
            SetWaiting(false)
            AddMessage("[Timeout] No response received after 60 seconds.", 1, 0.4, 0.4)
        end
    end)
end

local function CreateChatFrame()
    local db = GetDB()

    local f = CreateFrame("Frame", "BCDM_LLMChat", UIParent, "BackdropTemplate")
    f:SetSize(db.Width, db.Height)
    f:SetPoint(db.Position[1], db.Position[2] and _G[db.Position[2]] or UIParent, db.Position[3], db.Position[4], db.Position[5])
    f:SetBackdrop({
        bgFile = "Interface\\ChatFrame\\ChatFrameBackground",
        edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border",
        edgeSize = 16,
        insets = { left = 4, right = 4, top = 4, bottom = 4 },
    })
    f:SetBackdropColor(0.05, 0.05, 0.05, 0.9)
    f:SetBackdropBorderColor(0.3, 0.3, 0.3, 1)
    f:SetMovable(true)
    f:SetResizable(true)
    f:SetResizeBounds(250, 200, 800, 700)
    f:SetClampedToScreen(true)
    f:SetFrameStrata("DIALOG")
    f:EnableMouse(true)

    -- Title bar
    local titleBar = CreateFrame("Frame", nil, f)
    titleBar:SetHeight(24)
    titleBar:SetPoint("TOPLEFT", f, "TOPLEFT", 4, -4)
    titleBar:SetPoint("TOPRIGHT", f, "TOPRIGHT", -28, -4)
    titleBar:EnableMouse(true)
    titleBar:RegisterForDrag("LeftButton")
    titleBar:SetScript("OnDragStart", function() f:StartMoving() end)
    titleBar:SetScript("OnDragStop", function()
        f:StopMovingOrSizing()
        local point, _, relPoint, x, y = f:GetPoint()
        db.Position = { point, nil, relPoint, x, y }
    end)

    local titleText = titleBar:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
    titleText:SetPoint("LEFT", titleBar, "LEFT", 6, 0)
    titleText:SetText("LLM Chat")
    titleText:SetTextColor(0.8, 0.8, 0.8)

    -- Close button
    local closeBtn = CreateFrame("Button", nil, f, "UIPanelCloseButton")
    closeBtn:SetPoint("TOPRIGHT", f, "TOPRIGHT", -2, -2)
    closeBtn:SetScript("OnClick", function() f:Hide() end)

    -- Message area (scrolling message frame)
    local msgFrame = CreateFrame("ScrollingMessageFrame", nil, f)
    msgFrame:SetPoint("TOPLEFT", f, "TOPLEFT", 10, -30)
    msgFrame:SetPoint("BOTTOMRIGHT", f, "BOTTOMRIGHT", -30, 40)
    msgFrame:SetFontObject(ChatFontNormal)
    msgFrame:SetFont(msgFrame:GetFont(), db.FontSize)
    msgFrame:SetJustifyH("LEFT")
    msgFrame:SetMaxLines(500)
    msgFrame:SetFading(false)
    msgFrame:SetInsertMode("BOTTOM")
    msgFrame:EnableMouseWheel(true)
    msgFrame:SetScript("OnMouseWheel", function(self, delta)
        if delta > 0 then
            self:ScrollUp()
        else
            self:ScrollDown()
        end
    end)
    f.messageFrame = msgFrame

    -- Scroll bar
    local scrollBar = CreateFrame("Slider", nil, f, "UIPanelScrollBarTemplate")
    scrollBar:SetPoint("TOPRIGHT", msgFrame, "TOPRIGHT", 22, -16)
    scrollBar:SetPoint("BOTTOMRIGHT", msgFrame, "BOTTOMRIGHT", 22, 16)
    scrollBar:SetMinMaxValues(0, 1)
    scrollBar:SetValueStep(1)
    scrollBar:SetValue(0)

    -- Status text
    local statusText = f:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    statusText:SetPoint("BOTTOMLEFT", msgFrame, "BOTTOMLEFT", 0, -2)
    statusText:SetTextColor(0.7, 0.7, 0.7)
    statusText:SetText("")
    f.statusText = statusText

    -- Input row
    local editBox = CreateFrame("EditBox", nil, f, "InputBoxTemplate")
    editBox:SetPoint("BOTTOMLEFT", f, "BOTTOMLEFT", 12, 10)
    editBox:SetPoint("BOTTOMRIGHT", f, "BOTTOMRIGHT", -60, 10)
    editBox:SetHeight(22)
    editBox:SetAutoFocus(false)
    editBox:SetFont("Fonts\\FRIZQT__.TTF", db.FontSize, "")
    f.editBox = editBox

    local sendBtn = CreateFrame("Button", nil, f, "UIPanelButtonTemplate")
    sendBtn:SetSize(50, 24)
    sendBtn:SetPoint("LEFT", editBox, "RIGHT", 4, 0)
    sendBtn:SetText("Send")
    f.sendButton = sendBtn

    local function DoSend()
        local text = editBox:GetText()
        if text == "" then return end
        if waitingForResponse then return end
        editBox:SetText("")
        LLM:SendMessage(text)
    end

    sendBtn:SetScript("OnClick", DoSend)
    editBox:SetScript("OnEnterPressed", DoSend)

    -- Resize grip
    local resizeGrip = CreateFrame("Button", nil, f)
    resizeGrip:SetSize(16, 16)
    resizeGrip:SetPoint("BOTTOMRIGHT", f, "BOTTOMRIGHT", -4, 4)
    resizeGrip:SetNormalTexture("Interface\\ChatFrame\\UI-ChatIM-SizeGrabber-Up")
    resizeGrip:SetHighlightTexture("Interface\\ChatFrame\\UI-ChatIM-SizeGrabber-Highlight")
    resizeGrip:SetPushedTexture("Interface\\ChatFrame\\UI-ChatIM-SizeGrabber-Down")
    resizeGrip:SetScript("OnMouseDown", function()
        f:StartSizing("BOTTOMRIGHT")
    end)
    resizeGrip:SetScript("OnMouseUp", function()
        f:StopMovingOrSizing()
        db.Width = f:GetWidth()
        db.Height = f:GetHeight()
    end)

    f:Hide()
    return f
end

-- ────────────────────────────────────────────
-- Send message (addon → log file)
-- ────────────────────────────────────────────
function LLM:SendMessage(text)
    if waitingForResponse then return end

    messageID = messageID + 1
    local id = messageID
    pendingChunks[id] = {}

    -- Show user message in chat
    AddMessage("You: " .. text, 0.4, 0.7, 1.0)

    -- Enable combat logging so the message gets written to WoWChatLog.txt
    LoggingChat(true)

    -- Print tagged message to default chat frame → goes into the log
    local taggedMsg = "LLMQ:" .. id .. ":" .. text
    DEFAULT_CHAT_FRAME:AddMessage(taggedMsg, 0, 0, 0)

    SetWaiting(true)
    StartTimeout()
end

-- ────────────────────────────────────────────
-- Receive chunks (companion → addon via slash commands)
-- ────────────────────────────────────────────
function LLM:ReceiveChunk(id, chunkIdx, chunkText)
    id = tonumber(id)
    chunkIdx = tonumber(chunkIdx)
    if not id or not chunkIdx then return end

    if not pendingChunks[id] then
        pendingChunks[id] = {}
    end
    pendingChunks[id][chunkIdx] = chunkText

    -- Reset timeout on each chunk
    StartTimeout()
end

function LLM:ReceiveDone(id)
    id = tonumber(id)
    if not id then return end

    CancelTimeout()

    local chunks = pendingChunks[id]
    if not chunks then
        AddMessage("[Error] Received done signal for unknown message ID " .. id, 1, 0.4, 0.4)
        SetWaiting(false)
        return
    end

    -- Assemble chunks in order
    local assembled = {}
    local idx = 0
    while chunks[idx] do
        table.insert(assembled, chunks[idx])
        idx = idx + 1
    end
    local fullText = table.concat(assembled)
    pendingChunks[id] = nil

    AddMessage("LLM: " .. fullText, 0.4, 1.0, 0.4)
    SetWaiting(false)
end

function LLM:ReceiveError(id, errorText)
    id = tonumber(id)
    if id then pendingChunks[id] = nil end

    CancelTimeout()
    AddMessage("[Error] " .. (errorText or "Unknown error"), 1, 0.4, 0.4)
    SetWaiting(false)
end

-- ────────────────────────────────────────────
-- Slash commands
-- ────────────────────────────────────────────
local function RegisterSlashCommands()
    -- /llm - toggle chat frame
    SLASH_LLMCHAT1 = "/llm"
    SlashCmdList["LLMCHAT"] = function()
        local db = GetDB()
        if not db.Enabled then
            print("|cff66bbffWoW LLM Chat:|r LLM Chat is disabled. Enable it with /llmenable")
            return
        end
        if not chatFrame then return end
        if chatFrame:IsShown() then
            chatFrame:Hide()
        else
            chatFrame:Show()
            chatFrame.editBox:SetFocus()
        end
    end

    -- /llmenable - toggle enable
    SLASH_LLMENABLE1 = "/llmenable"
    SlashCmdList["LLMENABLE"] = function()
        local db = GetDB()
        db.Enabled = not db.Enabled
        if db.Enabled then
            print("|cff66bbffWoW LLM Chat:|r Enabled. Type /llm to open.")
            if not chatFrame then
                chatFrame = CreateChatFrame()
            end
        else
            print("|cff66bbffWoW LLM Chat:|r Disabled.")
            if chatFrame then chatFrame:Hide() end
        end
    end

    -- /llmr <id> <chunk_idx> <chunk_text> - receive response chunk
    SLASH_LLMR1 = "/llmr"
    SlashCmdList["LLMR"] = function(msg)
        local id, chunkIdx, chunkText = msg:match("^(%d+)%s+(%d+)%s+(.+)$")
        if id and chunkIdx and chunkText then
            LLM:ReceiveChunk(id, chunkIdx, chunkText)
        end
    end

    -- /llmrd <id> - response done
    SLASH_LLMRD1 = "/llmrd"
    SlashCmdList["LLMRD"] = function(msg)
        local id = msg:match("^(%d+)")
        if id then
            LLM:ReceiveDone(id)
        end
    end

    -- /llmre <id> <error_text> - error
    SLASH_LLMRE1 = "/llmre"
    SlashCmdList["LLMRE"] = function(msg)
        local id, errorText = msg:match("^(%d+)%s+(.+)$")
        if id then
            LLM:ReceiveError(id, errorText)
        end
    end
end

-- ────────────────────────────────────────────
-- Initialization
-- ────────────────────────────────────────────
local initFrame = CreateFrame("Frame")
initFrame:RegisterEvent("PLAYER_ENTERING_WORLD")
initFrame:SetScript("OnEvent", function(self, event)
    if event == "PLAYER_ENTERING_WORLD" then
        self:UnregisterEvent("PLAYER_ENTERING_WORLD")

        local db = GetDB()
        RegisterSlashCommands()

        if db.Enabled then
            chatFrame = CreateChatFrame()
            print("|cff66bbffWoW LLM Chat:|r Loaded. Type /llm to open chat.")
        end
    end
end)
