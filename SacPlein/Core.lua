--[[ SacPlein — WoW Forever
     Vous lootez, vos sacs sont pleins : une petite fenêtre s'ouvre à côté de la fenêtre de
     butin et liste les 5 piles de plus faible valeur de vos sacs. Un clic sur une ligne jette
     la pile (avec confirmation à partir de la qualité Inhabituelle).

     Valeur d'une pile = meilleur prix unitaire × nombre d'objets. Le meilleur prix est le plus
     haut entre le prix de vente au marchand et le prix à l'hôtel des ventes relevé par
     Auctionator (s'il est installé et a déjà scanné l'objet). On prend le plus haut parce
     qu'un objet qui se vend mal à l'HV peut toujours partir chez le marchand.
     Les objets sans aucun prix (objets de quête…) ne sont pas proposés, pas plus que la
     Pierre de foyer, les coffres et autres objets à ouvrir (verrouillés ou non), ceux qu'une
     quête du journal demande, ni le dernier exemplaire d'un
     outil (Silex et amadou, pioche…).
     Seuls les sacs ordinaires comptent : une place libre dans une giberne ou un sac
     de profession ne permet pas de ramasser n'importe quel objet.
]]
local ADDON, ns = ...

local MAX_ROWS = 5
local ROW_HEIGHT = 22
local WIDTH = 360
local ICON = "Interface\\Icons\\INV_Misc_Coin_02"

-- Objets jamais proposés.
local NEVER = {
    [6948] = true, -- Pierre de foyer
}

-- Outils qu'on garde tant qu'il n'en reste qu'un.
local TOOLS = {
    [4471] = true,  -- Silex et amadou
    [2901] = true,  -- Pioche de mineur
    [7005] = true,  -- Couteau à dépecer
    [5956] = true,  -- Marteau de forgeron
    [6219] = true,  -- Clé plate archaïque
    [6256] = true,  -- Canne à pêche
    [9149] = true,  -- Pierre philosophale
    [6218] = true,  -- Bâtonnet runique en cuivre
    [6339] = true,  -- Bâtonnet runique en argent
    [11130] = true, -- Bâtonnet runique en or
    [11145] = true, -- Bâtonnet runique en vrai-argent
    [16207] = true, -- Bâtonnet runique en arcanite
}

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
            return info.hyperlink, info.stackCount, info.itemID, info.quality, info.iconFileID, info.isLocked,
                info.hasLoot
        end
        return nil
    end
    local icon, count, locked, quality, _, lootable, link, _, _, itemID = GetContainerItemInfo(bag, slot)
    return link, count, itemID, quality, icon, locked, lootable
end

-- Coffres, boîtes et autres objets à ouvrir : jamais proposés. Ils valent 1 pc chez le marchand
-- mais peuvent contenir bien plus. Aucune classe d'objet ne les distingue ; leur infobulle dit
-- « <Clic droit pour ouvrir> » (ITEM_OPENABLE) ou « Verrouillé » (LOCKED) pour un coffre à
-- crocheter, dans la langue du client. Le sac le signale aussi (hasLoot) pour ceux qu'on peut
-- ouvrir tout de suite. Réponse gardée par objet : l'infobulle d'un objet ne change pas.
local scanTip
local openable = {}

local function TooltipSaysOpenable(itemID)
    if not (ITEM_OPENABLE or LOCKED) then return false end
    local get = C_TooltipInfo and C_TooltipInfo.GetItemByID
    if get then
        local ok, data = pcall(get, itemID)
        if not (ok and type(data) == "table" and type(data.lines) == "table") then return nil end
        for _, line in ipairs(data.lines) do
            if line.leftText == ITEM_OPENABLE or line.leftText == LOCKED then return true end
        end
        return false
    end
    if not scanTip then
        scanTip = CreateFrame("GameTooltip", "SacPleinScanTip", nil, "GameTooltipTemplate")
    end
    scanTip:SetOwner(WorldFrame, "ANCHOR_NONE")
    scanTip:ClearLines()
    if not pcall(scanTip.SetHyperlink, scanTip, "item:" .. itemID) then return nil end
    local n, found = scanTip:NumLines(), false
    for i = 1, n do
        local fs = _G["SacPleinScanTipTextLeft" .. i]
        local text = fs and fs:GetText()
        if text == ITEM_OPENABLE or text == LOCKED then found = true; break end
    end
    scanTip:Hide()
    if n == 0 then return nil end   -- objet pas encore connu du client : on redemandera
    return found
end

local function IsContainer(itemID, hasLoot)
    if hasLoot then return true end
    if openable[itemID] == nil then
        openable[itemID] = TooltipSaysOpenable(itemID)
    end
    return openable[itemID] ~= false   -- dans le doute (infobulle pas prête), on garde l'objet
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

-- Place restante dans les piles déjà entamées de cet objet, tous sacs ordinaires confondus.
local function StackRoom(itemID)
    local maxStack = select(8, GetItemInfo(itemID)) or 1
    if maxStack <= 1 then return 0 end
    local room = 0
    for bag = FIRST_BAG, LAST_BAG do
        local _, family = GetNumFreeSlots(bag)
        if family == 0 then
            for slot = 1, GetNumSlots(bag) or 0 do
                local _, count, id = GetSlotInfo(bag, slot)
                if id == itemID then room = room + math.max(0, maxStack - (count or 1)) end
            end
        end
    end
    return room
end

local LOOT_ITEM = Enum and Enum.LootSlotType and Enum.LootSlotType.Item or LOOT_SLOT_ITEM or 1

-- Vrai si la fenêtre de butin contient encore un objet qui ne rentre pas dans les sacs.
-- Si le dernier objet a pris la dernière place, il n'est plus dans le butin : rien ne bloque.
local function LootBlocked()
    if FreeGeneralSlots() > 0 then return false end
    for i = 1, (GetNumLootItems and GetNumLootItems() or 0) do
        if GetLootSlotType(i) == LOOT_ITEM then
            local link = GetLootSlotLink(i)
            local itemID = link and tonumber(link:match("item:(%d+)"))
            local quantity = select(3, GetLootSlotInfo(i)) or 1
            if not itemID or StackRoom(itemID) < quantity then return true end
        end
    end
    return false
end

-- Texte des objectifs « objet » des quêtes du journal (« Nom : 2/5 » ou « 2/5 Nom »).
-- Un objectif rempli compte aussi : il faut encore rendre les objets.
local function QuestObjectiveTexts()
    local texts = {}
    local QL = C_QuestLog or {}
    local count = QL.GetNumQuestLogEntries and QL.GetNumQuestLogEntries()
        or GetNumQuestLogEntries and GetNumQuestLogEntries() or 0
    for index = 1, count do
        local questID
        if QL.GetInfo then
            local info = QL.GetInfo(index)
            questID = info and not info.isHeader and info.questID
        elseif GetQuestLogTitle then
            local _, _, _, isHeader, _, _, _, id = GetQuestLogTitle(index)
            questID = not isHeader and id
        end
        local objectives = questID and QL.GetQuestObjectives and QL.GetQuestObjectives(questID)
        for _, objective in ipairs(objectives or {}) do
            if objective.type == "item" and type(objective.text) == "string" then
                texts[#texts + 1] = objective.text
            end
        end
    end
    return texts
end

local function WantedByQuest(itemID, texts)
    local name = GetItemInfo(itemID)
    if not name then return false end
    for _, text in ipairs(texts) do
        if text:find(name, 1, true) then return true end
    end
    return false
end

-- Objet de quête, ou objet qui démarre une quête (le sac l'entoure d'or).
local function IsQuestItem(bag, slot)
    if not C.GetContainerItemQuestInfo then return false end
    local info = C.GetContainerItemQuestInfo(bag, slot)
    return info and (info.isQuestItem or info.questID) and true or false
end

-- Les 5 piles les moins chères, toutes sacs confondus.
local function CheapestStacks()
    -- Combien de chaque objet au total, pour garder le dernier outil.
    local totals = {}
    for bag = FIRST_BAG, LAST_BAG do
        for slot = 1, GetNumSlots(bag) or 0 do
            local _, count, itemID = GetSlotInfo(bag, slot)
            if itemID then totals[itemID] = (totals[itemID] or 0) + (count or 1) end
        end
    end
    local questTexts = QuestObjectiveTexts()

    local list = {}
    for bag = FIRST_BAG, LAST_BAG do
        for slot = 1, GetNumSlots(bag) or 0 do
            local link, count, itemID, quality, icon, locked, hasLoot = GetSlotInfo(bag, slot)
            if link and itemID and not locked
                and not NEVER[itemID]
                and not IsContainer(itemID, hasLoot)
                and not (TOOLS[itemID] and totals[itemID] <= 1)
                and not IsQuestItem(bag, slot)
                and not WantedByQuest(itemID, questTexts) then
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
-- Le même habillage que les sacs (fond, bandeau de titre, liseré doré, icône ronde) ;
-- un simple cadre sur les clients qui n'ont pas ces modèles.
local function NewWindow()
    for _, template in ipairs({ "PortraitFrameFlatTemplate", "PortraitFrameTemplate" }) do
        local ok, window = pcall(CreateFrame, "Frame", "SacPleinFrame", UIParent, template)
        if ok and window then return window, true end
    end
    local window = CreateFrame("Frame", "SacPleinFrame", UIParent, "BackdropTemplate")
    window:SetBackdrop({
        bgFile = "Interface\\DialogFrame\\UI-DialogBox-Background-Dark",
        edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border",
        tile = true, tileSize = 16, edgeSize = 16,
        insets = { left = 4, right = 4, top = 4, bottom = 4 },
    })
    return window, false
end

local frame, chrome = NewWindow()
-- Avec l'habillage, l'aide passe dans une bande sous le bandeau, et les lignes en dessous.
local ROWS_TOP = chrome and -54 or -28
frame:SetSize(WIDTH, (chrome and 62 or 52) + MAX_ROWS * ROW_HEIGHT)
frame:SetFrameStrata("DIALOG")
frame:SetClampedToScreen(true)
frame:SetMovable(true)
frame:EnableMouse(true)
frame:RegisterForDrag("LeftButton")
frame:Hide()

local function SetIcon(window, icon)
    if window.SetPortraitToAsset and pcall(window.SetPortraitToAsset, window, icon) then return end
    local portrait = window.PortraitContainer and window.PortraitContainer.portrait or window.portrait
    if not portrait then return end
    portrait:SetTexture(icon)
    -- Les icônes sont carrées : on les découpe au rond du cadre.
    if portrait.AddMaskTexture and window.CreateMaskTexture then
        local mask = window:CreateMaskTexture()
        mask:SetAllPoints(portrait)
        mask:SetTexture("Interface\\CharacterFrame\\TempPortraitAlphaMask", "CLAMPTOBLACKADDITIVE", "CLAMPTOBLACKADDITIVE")
        portrait:AddMaskTexture(mask)
    end
end

local hint = frame:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
hint:SetText(L.hint)
local legend = frame:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
legend:SetText(L.legend)

if chrome then
    -- Petit cadre rond et petite icône, réglés comme le sac (ContainerFrame_OnLoad).
    if NineSliceUtil and NineSliceUtil.ApplyLayoutByName and frame.NineSlice then
        pcall(NineSliceUtil.ApplyLayoutByName, frame.NineSlice, "HeldBagLayout")
    end
    if frame.SetPortraitTextureSizeAndOffset then pcall(frame.SetPortraitTextureSizeAndOffset, frame, 36, -4, 1) end
    if frame.SetTitleOffsets then pcall(frame.SetTitleOffsets, frame, 35) end
    SetIcon(frame, ICON)
    if frame.SetTitle then
        frame:SetTitle(L.title)
    elseif frame.TitleContainer and frame.TitleContainer.TitleText then
        frame.TitleContainer.TitleText:SetText(L.title)
    end
    hint:SetPoint("TOPLEFT", 14, -36)
    legend:SetPoint("TOPRIGHT", -14, -36)
else
    local title = frame:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    title:SetPoint("TOPLEFT", 12, -10)
    title:SetText(L.title)
    local close = CreateFrame("Button", nil, frame, "UIPanelCloseButton")
    close:SetPoint("TOPRIGHT", 2, 2)
    hint:SetPoint("BOTTOMLEFT", 12, 9)
    legend:SetPoint("BOTTOMRIGHT", -14, 9)
end

local emptyText = frame:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
emptyText:SetPoint("TOP", 0, ROWS_TOP - 12)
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

-- La fenêtre du sac à dos ouverte (sacs combinés, ou sac à dos seul), ou nil.
local function OpenBagWindow()
    local combined = ContainerFrameCombinedBags
    if combined and combined:IsShown() then return combined end
    local backpack = ContainerFrame1
    if backpack and backpack:IsShown() then return backpack end
end

-- Position : collée à droite de la fenêtre de butin si elle est ouverte, sinon à gauche du
-- sac s'il est ouvert, sinon celle que le joueur a choisie.
local function Place()
    frame:ClearAllPoints()
    local pos = SacPleinDB and SacPleinDB.pos
    local bagWindow = OpenBagWindow()
    if LootFrame and LootFrame:IsShown() then
        -- L'écart laisse la place à notre icône ronde, qui déborde à gauche.
        frame:SetPoint("TOPLEFT", LootFrame, "TOPRIGHT", 16, 0)
    elseif bagWindow then
        -- L'écart laisse la place à l'icône ronde du sac, qui déborde à gauche.
        frame:SetPoint("TOPRIGHT", bagWindow, "TOPLEFT", -14, 0)
    elseif pos then
        frame:SetPoint(pos[1], UIParent, pos[2], pos[3], pos[4])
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
    row:SetPoint("TOPLEFT", 10, ROWS_TOP - (i - 1) * ROW_HEIGHT)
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

-- Le sac s'ouvre ou se ferme pendant que la fenêtre est affichée : on la recolle.
for _, bagWindow in ipairs({ ContainerFrameCombinedBags, ContainerFrame1 }) do
    if bagWindow and bagWindow.HookScript then
        local function Follow() if frame:IsShown() then Place() end end
        bagWindow:HookScript("OnShow", Follow)
        bagWindow:HookScript("OnHide", Follow)
    end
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
        if LootBlocked() then Open() end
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
