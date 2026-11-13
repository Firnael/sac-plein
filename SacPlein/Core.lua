--[[ SacPlein — WoW Forever
     Vous lootez, vos sacs sont pleins : une petite fenêtre s'ouvre à côté de la fenêtre de
     butin et liste les 5 piles de plus faible valeur de vos sacs. Un clic sur une ligne jette
     la pile (avec confirmation à partir de la qualité Inhabituelle).

     Valeur d'une pile = meilleur prix unitaire × nombre d'objets. Le meilleur prix est le plus
     haut entre le prix de vente au marchand et le prix à l'hôtel des ventes relevé par
     Auctionator (s'il est installé et a déjà scanné l'objet). On prend le plus haut parce
     qu'un objet qui se vend mal à l'HV peut toujours partir chez le marchand.
     Les objets sans aucun prix (objets de quête, Pierre de foyer…) ne sont pas proposés.
     Seuls les sacs ordinaires comptent : une place libre dans une giberne ou un sac
     de profession ne permet pas de ramasser n'importe quel objet.
]]
local ADDON, ns = ...

local MAX_ROWS = 5
local ROW_HEIGHT = 22
local WIDTH = 360

local L = {
    title = "Sacs pleins",
    hint = "Clic : jeter la pile",
    legend = "Marchand  ·  HV",
    empty = "Aucun objet à jeter",
    confirm = "Jeter %s ?",
    usage = "/sacplein : afficher la liste • /sacplein reset : replacer la fenêtre",
}
if GetLocale() ~= "frFR" then
    L = {
        title = "Bags full",
        hint = "Click: delete the stack",
        legend = "Vendor  ·  AH",
        empty = "Nothing to delete",
        confirm = "Delete %s?",
        usage = "/sacplein: show the list • /sacplein reset: reset the window position",
    }
end

---------------------------------------------------------------------------
-- Accès aux sacs (C_Container sur les clients récents, API globale sinon)
---------------------------------------------------------------------------
local C = C_Container or {}
local GetNumSlots = C.GetContainerNumSlots or GetContainerNumSlots
local GetNumFreeSlots = C.GetContainerNumFreeSlots or GetContainerNumFreeSlots
local PickupItem = C.PickupContainerItem or PickupContainerItem
-- Sur WoW Forever, ces deux fonctions n'existent plus qu'en version espace de noms.
local GetItemInfo = (C_Item and C_Item.GetItemInfo) or GetItemInfo
local CoinText = (C_CurrencyInfo and C_CurrencyInfo.GetCoinTextureString) or GetCoinTextureString

-- Prix unitaire à l'HV d'après la base d'Auctionator (API publique v1), ou nil.
local function AuctionPrice(link)
    local api = Auctionator and Auctionator.API and Auctionator.API.v1
    if not (api and api.GetAuctionPriceByItemLink) then return nil end
    local ok, price = pcall(api.GetAuctionPriceByItemLink, ADDON, link)
    if ok and type(price) == "number" and price > 0 then return price end
end

local function GetSlotInfo(bag, slot)
    if C.GetContainerItemInfo then
        local info = C.GetContainerItemInfo(bag, slot)
        if info then
            return info.hyperlink, info.stackCount, info.itemID, info.quality, info.iconFileID, info.isLocked
        end
        return nil
    end
    local icon, count, locked, quality, _, _, link, _, _, itemID = GetContainerItemInfo(bag, slot)
    return link, count, itemID, quality, icon, locked
end

local FIRST_BAG, LAST_BAG = 0, NUM_BAG_SLOTS or 4

-- Places libres dans les sacs ordinaires (bagFamily 0).
local function FreeGeneralSlots()
    local free = 0
    for bag = FIRST_BAG, LAST_BAG do
        local n, family = GetNumFreeSlots(bag)
        if family == 0 then free = free + (n or 0) end
    end
    return free
end

-- Les 5 piles les moins chères, toutes sacs confondus.
local function CheapestStacks()
    local list = {}
    for bag = FIRST_BAG, LAST_BAG do
        for slot = 1, GetNumSlots(bag) or 0 do
            local link, count, itemID, quality, icon, locked = GetSlotInfo(bag, slot)
            if link and itemID and not locked then
                local vendor = select(11, GetItemInfo(itemID)) or 0
                local auction = AuctionPrice(link) or 0
                local unit = math.max(vendor, auction)
                if unit > 0 then
                    count = count or 1
                    list[#list + 1] = {
                        bag = bag, slot = slot, link = link, itemID = itemID,
                        count = count, quality = quality or 1, icon = icon,
                        value = unit * count,
                        vendorValue = vendor * count,
                        auctionValue = auction * count,
                    }
                end
            end
        end
    end
    table.sort(list, function(a, b)
        if a.value ~= b.value then return a.value < b.value end
        if a.quality ~= b.quality then return a.quality < b.quality end
        return a.count < b.count
    end)
    for i = #list, MAX_ROWS + 1, -1 do list[i] = nil end
    return list
end

---------------------------------------------------------------------------
-- Fenêtre
---------------------------------------------------------------------------
local frame = CreateFrame("Frame", "SacPleinFrame", UIParent, "BackdropTemplate")
frame:SetSize(WIDTH, 52 + MAX_ROWS * ROW_HEIGHT)
frame:SetFrameStrata("DIALOG")
frame:SetClampedToScreen(true)
frame:SetMovable(true)
frame:EnableMouse(true)
frame:RegisterForDrag("LeftButton")
frame:SetBackdrop({
    bgFile = "Interface\\DialogFrame\\UI-DialogBox-Background-Dark",
    edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border",
    tile = true, tileSize = 16, edgeSize = 16,
    insets = { left = 4, right = 4, top = 4, bottom = 4 },
})
frame:Hide()

local title = frame:CreateFontString(nil, "OVERLAY", "GameFontNormal")
title:SetPoint("TOPLEFT", 12, -10)
title:SetText(L.title)

local close = CreateFrame("Button", nil, frame, "UIPanelCloseButton")
close:SetPoint("TOPRIGHT", 2, 2)

local hint = frame:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
hint:SetPoint("BOTTOMLEFT", 12, 9)
hint:SetText(L.hint)

local legend = frame:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
legend:SetPoint("BOTTOMRIGHT", -14, 9)
legend:SetText(L.legend)

local emptyText = frame:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
emptyText:SetPoint("TOP", 0, -40)
emptyText:SetText(L.empty)

local function SavePosition()
    local point, _, relPoint, x, y = frame:GetPoint(1)
    SacPleinDB.pos = { point, relPoint, x, y }
end

frame:SetScript("OnDragStart", frame.StartMoving)
frame:SetScript("OnDragStop", function(self)
    self:StopMovingOrSizing()
    SavePosition()
end)

-- Position : celle que le joueur a choisie, sinon à droite de la fenêtre de butin.
local function Place()
    frame:ClearAllPoints()
    local pos = SacPleinDB and SacPleinDB.pos
    if pos then
        frame:SetPoint(pos[1], UIParent, pos[2], pos[3], pos[4])
    elseif LootFrame and LootFrame:IsShown() then
        frame:SetPoint("TOPLEFT", LootFrame, "TOPRIGHT", 4, 0)
    else
        frame:SetPoint("CENTER", UIParent, "CENTER", 200, 0)
    end
end

local Refresh

local function DeleteStack(entry)
    -- La pile a pu bouger ou changer depuis l'affichage : on revérifie avant de jeter.
    local link, count = GetSlotInfo(entry.bag, entry.slot)
    if link ~= entry.link or (count or 1) ~= entry.count then
        Refresh()
        return
    end
    ClearCursor()
    PickupItem(entry.bag, entry.slot)
    if CursorHasItem() then
        DeleteCursorItem()
    end
end

StaticPopupDialogs["SACPLEIN_CONFIRM_DELETE"] = {
    text = L.confirm,
    button1 = YES,
    button2 = NO,
    OnAccept = function(_, entry) DeleteStack(entry) end,
    timeout = 0,
    whileDead = true,
    hideOnEscape = true,
    preferredIndex = 3,
}

local rows = {}
for i = 1, MAX_ROWS do
    local row = CreateFrame("Button", nil, frame)
    row:SetSize(WIDTH - 20, ROW_HEIGHT)
    row:SetPoint("TOPLEFT", 10, -28 - (i - 1) * ROW_HEIGHT)
    row:SetHighlightTexture("Interface\\QuestFrame\\UI-QuestTitleHighlight", "ADD")

    row.icon = row:CreateTexture(nil, "ARTWORK")
    row.icon:SetSize(ROW_HEIGHT - 2, ROW_HEIGHT - 2)
    row.icon:SetPoint("LEFT", 2, 0)

    row.count = row:CreateFontString(nil, "OVERLAY", "NumberFontNormalSmall")
    row.count:SetPoint("BOTTOMRIGHT", row.icon, "BOTTOMRIGHT", 1, -1)

    row.value = row:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    row.value:SetPoint("RIGHT", -4, 0)
    row.value:SetJustifyH("RIGHT")

    row.name = row:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    row.name:SetPoint("LEFT", row.icon, "RIGHT", 6, 0)
    row.name:SetPoint("RIGHT", row.value, "LEFT", -6, 0)
    row.name:SetJustifyH("LEFT")
    row.name:SetWordWrap(false)

    row:SetScript("OnEnter", function(self)
        if not self.entry then return end
        GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
        GameTooltip:SetBagItem(self.entry.bag, self.entry.slot)
        GameTooltip:Show()
    end)
    row:SetScript("OnLeave", GameTooltip_Hide)
    row:SetScript("OnClick", function(self)
        local entry = self.entry
        if not entry then return end
        if entry.quality >= 2 then
            StaticPopup_Show("SACPLEIN_CONFIRM_DELETE", entry.link, nil, entry)
        else
            DeleteStack(entry)
        end
    end)

    rows[i] = row
end

function Refresh()
    local list = CheapestStacks()
    for i, row in ipairs(rows) do
        local entry = list[i]
        row.entry = entry
        if entry then
            row.icon:SetTexture(entry.icon)
            row.count:SetText(entry.count > 1 and entry.count or "")
            row.name:SetText(entry.link)
            -- Marchand · HV, pour la pile entière ; un tiret quand le prix est inconnu.
            local function Coins(v) return v > 0 and CoinText(v) or "|cff808080—|r" end
            row.value:SetText(Coins(entry.vendorValue) .. "  ·  " .. Coins(entry.auctionValue))
            row:Show()
        else
            row:Hide()
        end
    end
    emptyText:SetShown(#list == 0)
end

local function Open()
    Place()
    Refresh()
    frame:Show()
end

---------------------------------------------------------------------------
-- Événements
---------------------------------------------------------------------------
local events = CreateFrame("Frame")
events:RegisterEvent("ADDON_LOADED")
events:RegisterEvent("LOOT_OPENED")
events:RegisterEvent("LOOT_CLOSED")
events:RegisterEvent("BAG_UPDATE_DELAYED")
events:RegisterEvent("UI_ERROR_MESSAGE")

-- Vrai entre LOOT_OPENED et LOOT_CLOSED.
local looting = false

events:SetScript("OnEvent", function(_, event, arg1, arg2)
    if event == "ADDON_LOADED" then
        if arg1 == ADDON then
            SacPleinDB = SacPleinDB or {}
            events:UnregisterEvent("ADDON_LOADED")
        end
    elseif event == "LOOT_OPENED" then
        looting = true
        if FreeGeneralSlots() == 0 then Open() end
    elseif event == "LOOT_CLOSED" then
        looting = false
        frame:Hide()
    elseif event == "UI_ERROR_MESSAGE" then
        -- Il restait de la place à l'ouverture, mais pas assez pour tout le butin :
        -- le jeu refuse un objet avec « Votre inventaire est plein ».
        -- (arg1 = type d'erreur, arg2 = message ; on compare le message, plus stable.)
        if looting and not frame:IsShown() and ERR_INV_FULL and (arg2 == ERR_INV_FULL or arg1 == ERR_INV_FULL) then
            Open()
        end
    elseif event == "BAG_UPDATE_DELAYED" then
        if frame:IsShown() then Refresh() end
    end
end)

SLASH_SACPLEIN1 = "/sacplein"
SlashCmdList.SACPLEIN = function(msg)
    msg = (msg or ""):lower():match("^%s*(.-)%s*$")
    if msg == "reset" then
        SacPleinDB.pos = nil
        if frame:IsShown() then Place() end
    elseif msg == "" then
        if frame:IsShown() then frame:Hide() else Open() end
    else
        print("|cffffd100SacPlein|r " .. L.usage)
    end
end
