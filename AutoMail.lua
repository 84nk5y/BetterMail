local ADDON_NAME, _ = ...
local ADDON_MSG = "|cffB0C4DE["..ADDON_NAME.."]|r"

local SavedVars = nil

local MAX_MAIL_ATTACHMENTS = 12
local BATCH_SEND_DELAY = 1.5


hooksecurefunc("MailFrameTab_OnClick", function(self, tabID)
    if tabID == 3 then
        MailFrameInset:SetPoint("TOPLEFT", 4, -58)
        InboxFrame:Hide()
        SendMailFrame:Hide()
        SetSendMailShowing(false)
        MailFrame:SetTitle("Auto Mail")
        AutoMailFrame:Show()
    else
        AutoMailFrame:Hide()
        MailFrameInset:SetPoint("TOPLEFT", 4, -80)
    end
end)

AutoMailFrameMixin = {}

function AutoMailFrameMixin:OnLoad()
    self.bagData = {}
    self.sortedItemIDs = {}
    self.updatePending = false
    self.renderingPending = false
    self.moreMailToSend = false
    self.isSending = false

    self:RegisterEvent("ADDON_LOADED")
    self:RegisterEvent("BAG_UPDATE_DELAYED")
    self:RegisterEvent("MAIL_SHOW")
    self:RegisterEvent("MAIL_CLOSED")
    self:RegisterEvent("MAIL_SEND_SUCCESS")

    self.RecipientText:SetTextColor(NORMAL_FONT_COLOR:GetRGB())
end

function AutoMailFrameMixin:TriggerUpdate()
    if self.updatePending or not self:IsVisible() then return end

    self.updatePending = true
    C_Timer.After(0.1, function()
        self.updatePending = false
        self:UpdateItemList()
    end)
end

function AutoMailFrameMixin:TriggerRendering()
    if self.renderingPending or not self:IsVisible() then return end

    self.renderingPending = true
    C_Timer.After(0.1, function()
        self.renderingPending = false
        self:RenderListElements()
    end)
end

function AutoMailFrameMixin:OnEvent(event, ...)
    if event == "ADDON_LOADED" and ... == ADDON_NAME then
        self:UnregisterEvent("ADDON_LOADED")

        BAM_SavedVars = BAM_SavedVars or { Items = {}, Recipient = nil }
        SavedVars = BAM_SavedVars

        if not SavedVars.Recipient and WOW_PROJECT_ID == WOW_PROJECT_MAINLINE then
            SavedVars.Recipient = "Sales-Draenor"
        else
            SavedVars.Recipient = "Sales Sales"
        end
    elseif event == "MAIL_CLOSED" then
        self.moreMailToSend = false
        self.isSending = false
        self:Hide()
    elseif event == "MAIL_SEND_SUCCESS" then
        if self.moreMailToSend then
            C_Timer.After(BATCH_SEND_DELAY, function() self:SendMailBatch() end)
        else
            self.isSending = false
        end
    elseif self:IsVisible() and (event == "MAIL_SHOW" or event == "BAG_UPDATE_DELAYED") then
       self:TriggerUpdate()
    end
end

function AutoMailFrameMixin:UpdateItemList()
    if self.isSending then return end

    local container = ContinuableContainer:Create()

    local uniqueBagItems = {}

    for bag = 0, NUM_TOTAL_EQUIPPED_BAG_SLOTS do
        for slot = 1, C_Container.GetContainerNumSlots(bag) do
            local info = C_Container.GetContainerItemInfo(bag, slot)
            if info and info.itemID and info.hyperlink and not info.isBound then
                local link = info.hyperlink

                if not uniqueBagItems[link] then
                    uniqueBagItems[link] = {
                        itemID = info.itemID,
                        itemName = info.itemName,
                        quality = info.quality,
                        hyperlink = link,
                        stackCount = 0,
                        locations = {}
                    }
                    container:AddContinuable(Item:CreateFromItemID(info.itemID))
                end

                table.insert(uniqueBagItems[link].locations, { bag = bag, slot = slot })
                uniqueBagItems[link].stackCount = uniqueBagItems[link].stackCount + info.stackCount
            end
        end
    end

    container:ContinueOnLoad(function()
        self:ProcessBagData(uniqueBagItems)
        self:TriggerRendering()
    end)
end

function AutoMailFrameMixin:ProcessBagData(uniqueBagItems)
    self.bagData = {}

    for link, info in pairs(uniqueBagItems) do
        local id = info.itemID

        local _, _, _, _, _, _, _, _, _, itemTexture, _, _, _, _, _, _, isCraftingReagent = C_Item.GetItemInfo(link)
        local craftingQualityInfo = isCraftingReagent and C_TradeSkillUI.GetItemReagentQualityInfo(id) or nil

        self.bagData[id] = {
            ID = id,
            link = link,
            name = info.itemName,
            locations = info.locations,
            isCraftingReagent = isCraftingReagent,
            count = info.stackCount,
            quality = info.quality,
            craftingQualityInfo = craftingQualityInfo,
            texture = itemTexture
        }
    end
end

function AutoMailFrameMixin:RenderListElements()
    self.RecipientText:SetText("Recipient: |cffffffff"..(SavedVars.Recipient or "Unknown").."|r")

    local container = self.ScrollFrame.Content

    if not self.pool then
        self.pool = CreateFramePool("Button", container, "AutoMailEntryTemplate")
    end
    self.pool:ReleaseAll()

    local displayList = {}
    for id, item in pairs(self.bagData) do
        item.isAllowed = (SavedVars.Items[id] ~= nil)
        table.insert(displayList, item)
    end

    table.sort(displayList, function(a, b)
        if a.isAllowed ~= b.isAllowed then return a.isAllowed end
        if a.isCraftingReagent ~= b.isCraftingReagent then return a.isCraftingReagent end
        if a.name ~= b.name then return a.name < b.name end
        return (a.quality or 0) > (b.quality or 0)
    end)

    local panel = self
    local anyItemsToSend = false

    for i, data in ipairs(displayList) do
        anyItemsToSend = anyItemsToSend or data.isAllowed

        local entry = self.pool:Acquire()

        entry.layoutIndex = i
        entry.item = data

        if data.quality then
            local r, g, b = C_Item.GetItemQualityColor(data.quality)
            entry.IconBorder:SetVertexColor(r, g, b)
            entry.IconBorder:Show()
        else
            entry.IconBorder:Hide()
        end

        entry.Icon:SetTexture(data.texture)

        if data.craftingQualityInfo then
            if not entry.QualityOverlay then
                entry.QualityOverlay = entry:CreateTexture(nil, "OVERLAY")
                entry.QualityOverlay:SetPoint("TOPLEFT", -2, 2)
                entry.QualityOverlay:SetDrawLayer("OVERLAY", 7)
            end

            entry.QualityOverlay:SetAtlas(data.craftingQualityInfo.iconInventory, TextureKitConstants.UseAtlasSize)
            entry.QualityOverlay:Show()
        elseif entry.QualityOverlay then
            entry.QualityOverlay:Hide()
        end

        if data.count > 1 then
            entry.Quantity:SetText(data.count)
            entry.Quantity:Show()
            if entry.Quantity:GetScale() ~= 0.7 then
                entry.Quantity:SetScale(0.7)
            end
        else
            entry.Quantity:Hide()
        end

        local color = data.isAllowed and "|cffffffff" or "|cff808080"
        entry.Text:SetText(string.format("%s%s|r", color, data.name))

        entry:SetScript("OnClick", function(self)
            if IsShiftKeyDown() then
                panel:ToggleItemSelection(self.item)
            end
        end)

        entry:SetScript("OnEnter", function(self)
            GameTooltip:SetOwner(self, "ANCHOR_TOPRIGHT")
            GameTooltip:SetItemByID(self.item.ID)
            GameTooltip:AddLine(" ")
            if self.item.isAllowed then
                GameTooltip:AddLine("|cffff4444Shift-click to remove from send list|r", 1, 1, 1)
            else
                GameTooltip:AddLine("|cff44ff44Shift-click to add to send list|r", 1, 1, 1)
            end
            GameTooltip:Show()
        end)

        entry:SetScript("OnLeave", GameTooltip_Hide)

        entry:Show()
    end

    container:Layout()
    container:Show()

    self.ScrollFrame:UpdateScrollChildRect()

    self.SendButton:SetEnabled(anyItemsToSend and not self.isSending)
    self.SendButton:SetText(anyItemsToSend and "Send All Items" or "No Items to Send")
end

function AutoMailFrameMixin:ToggleItemSelection(item)
    local itemID = item.ID
    local itemName = item.name

    if SavedVars.Items[itemID] then
        SavedVars.Items[itemID] = nil
        print(ADDON_MSG.." |cffff0000Removed|r item from list: "..itemName.." ("..itemID..")")
    else
        SavedVars.Items[itemID] = itemName
        print(ADDON_MSG.." |cff00ff00Added|r item to list: "..itemName.." ("..itemID..")")
    end

    self:TriggerRendering()
end


function AutoMailFrameMixin:SendMailBatch()
    if not self:IsVisible() then
        self.isSending = false
        return
    end

    local recipient = SavedVars.Recipient
    if not recipient or recipient == "" then
        print(ADDON_MSG.." |cffff0000Error:|r No recipient set!")
        self.isSending = false
        return
    end

    ClearCursor()
    ClearSendMail()

    local itemsAttached = 0
    self.moreMailToSend = false

    local toSend = {}
    for id, _ in pairs(SavedVars.Items) do
        local item = self.bagData[id]
        if item then
            table.insert(toSend, item)
        end
    end
    table.sort(toSend, function(a, b) return a.ID < b.ID end)

    for _, item in ipairs(toSend) do
        for _, loc in ipairs(item.locations) do
            if itemsAttached < MAX_MAIL_ATTACHMENTS then
                C_Container.PickupContainerItem(loc.bag, loc.slot)
                ClickSendMailItemButton(itemsAttached + 1)
                itemsAttached = itemsAttached + 1
            else
                self.moreMailToSend = true
                break
            end
        end
        if self.moreMailToSend then break end
    end

    if itemsAttached > 0 then
        local suffix = self.moreMailToSend and " (more to follow...)" or ""
        print(ADDON_MSG.." Sending "..itemsAttached.." item(s) to "..recipient..suffix)
        SendMail(recipient, "AutoMail package", "")
    else
        self.isSending = false
        print(ADDON_MSG.." Nothing left to send.")
    end
end