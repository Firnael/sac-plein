--[[ SacPlein — WoW Forever
     Vous lootez, vos sacs sont pleins : une petite fenêtre s'ouvre à côté de la fenêtre de
     butin et liste les 5 piles de plus faible valeur de vos sacs. Un double-clic sur une
     ligne jette la pile (avec confirmation à partir de la qualité Inhabituelle), un clic droit
     ignore l'objet : il n'est plus jamais proposé.

     Valeur d'une pile = meilleur prix unitaire × nombre d'objets. Le meilleur prix est le plus
     haut entre le prix de vente au marchand et le prix à l'hôtel des ventes relevé par
     Auctionator (s'il est installé et a déjà scanné l'objet). On prend le plus haut parce
     qu'un objet qui se vend mal à l'HV peut toujours partir chez le marchand.
     Les objets sans aucun prix ne sont pas proposés, pas plus que les objets de quête, la
     Pierre de foyer, les coffres et autres objets à ouvrir (verrouillés ou non), ceux qu'une
     quête du journal demande, ni le dernier exemplaire d'un
     outil (Silex et amadou, pioche…).
     Avec l'addon « Ça sert ce truc ? », ce qui sert encore au personnage (quête, recette, outil…)
     n'est pas proposé, et chaque ligne dit ce que vaut l'objet pour lui.
     Seuls les sacs ordinaires comptent : une place libre dans une giberne ou un sac
     de profession ne permet pas de ramasser n'importe quel objet.
]]
local ADDON, ns = ...

local MAX_ROWS = 5
local ROW_HEIGHT = 22
-- « Ça sert ce truc ? » se charge avant nous (OptionalDeps) ; ses raisons prennent une 2e ligne.
local HAS_VERDICTS = CaSertCeTruc ~= nil and CaSertCeTruc.Verdict ~= nil
local STACK_HEIGHT = HAS_VERDICTS and 34 or ROW_HEIGHT
local WIDTH = 360
local IGNORED_ROWS = 8 -- lignes visibles dans la fenêtre des objets ignorés
local IGNORED_WIDTH = 300
local DOUBLE_CLICK = 0.4 -- secondes entre les deux clics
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
    hint = "Double-clic : jeter  ·  Clic droit : ignorer",
    ignoredNotice = "Ignoré !",
    legend = "Marchand  ·  HV",
    empty = "Aucun objet à jeter",
    allUseful = "Rien à jeter : tout ce qui a un prix vous sert encore",
    confirm = "Jeter %s ?",
    ignored = "%s ne sera plus proposé. Pour annuler : /sacplein ignore",
    restored = "%s peut de nouveau être proposé.",
    ignoredTitle = "Objets ignorés",
    ignoredHint = "Clic : proposer de nouveau",
    ignoredEmpty = "Aucun objet ignoré",
    usage = "/sacplein : afficher la liste • /sacplein reset : replacer la fenêtre"
        .. " • /sacplein ignore : objets ignorés • /sacplein ignore [lien] : ignorer un objet ou annuler",
}
if GetLocale() ~= "frFR" then
    L = {
        title = "Bags full",
        hint = "Double-click: delete  ·  Right-click: ignore",
        ignoredNotice = "Ignored!",
        legend = "Vendor  ·  AH",
        empty = "Nothing to delete",
        allUseful = "Nothing to delete: everything with a price still has a use",
        confirm = "Delete %s?",
        ignored = "%s will no longer be offered. To undo: /sacplein ignore",
        restored = "%s can be offered again.",
        ignoredTitle = "Ignored items",
        ignoredHint = "Click: offer again",
        ignoredEmpty = "No ignored items",
        usage = "/sacplein: show the list • /sacplein reset: reset the window position"
            .. " • /sacplein ignore: ignored items • /sacplein ignore [link]: ignore an item, or undo",
    }
end

---------------------------------------------------------------------------
-- Accès aux sacs (C_Container sur les clients récents, API globale sinon)
---------------------------------------------------------------------------
local C = C_Container or {}
local GetNumSlots = C.GetContainerNumSlots or GetContainerNumSlots
local GetNumFreeSlots = C.GetContainerNumFreeSlots or GetContainerNumFreeSlots
local PickupItem = C.PickupContainerItem or PickupContainerItem
-- Sur WoW Forever, ces fonctions n'existent plus qu'en version espace de noms.
local GetItemInfo = (C_Item and C_Item.GetItemInfo) or GetItemInfo
local GetItemInfoInstant = (C_Item and C_Item.GetItemInfoInstant) or GetItemInfoInstant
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

local QUEST_CLASS = Enum and Enum.ItemClass and Enum.ItemClass.Questitem or 12

-- Objet de quête, ou objet qui démarre une quête (le sac l'entoure d'or).
-- Le sac ne signale pas tous les objets de quête : certains ne sont pas liés, et Auctionator
-- leur connaît alors un prix (Draco-Incarcinatrix 900…). D'où le test de la classe d'objet.
local function IsQuestItem(bag, slot, itemID)
    if select(6, GetItemInfoInstant(itemID)) == QUEST_CLASS then return true end
    if not C.GetContainerItemQuestInfo then return false end
    local info = C.GetContainerItemQuestInfo(bag, slot)
    return info and (info.isQuestItem or info.questID) and true or false
end

-- L'avis de « Ça sert ce truc ? » sur une pile, ou nil (addon absent, ou pas encore prêt).
local function Verdict(entry)
    if not HAS_VERDICTS then return nil end
    local info = C.GetContainerItemInfo and C.GetContainerItemInfo(entry.bag, entry.slot)
    local ok, verdict = pcall(CaSertCeTruc.Verdict, entry.itemID, type(info) == "table" and info.isBound or false)
    return ok and verdict or nil
end

-- Les 5 piles les moins chères, tous sacs confondus, sans celles qui servent encore. Renvoie
-- aussi le nombre de piles écartées pour cette raison.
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
                and not SacPleinDB.ignored[itemID]
                and not IsContainer(itemID, hasLoot)
                and not (TOOLS[itemID] and totals[itemID] <= 1)
                and not IsQuestItem(bag, slot, itemID)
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
    local cheapest, useful = {}, 0
    for _, entry in ipairs(list) do
        if #cheapest == MAX_ROWS then break end
        entry.verdict = Verdict(entry)
        if entry.verdict and entry.verdict.status == "keep" then
            useful = useful + 1
        else
            entry.rank = #cheapest + 1
            cheapest[entry.rank] = entry
        end
    end
    -- L'inutile en premier, mais seulement parmi les 5 moins chères : un objet inutile à ce
    -- personnage peut se vendre très cher.
    local function Useless(entry) return entry.verdict ~= nil and entry.verdict.status == "useless" end
    table.sort(cheapest, function(a, b)
        if Useless(a) ~= Useless(b) then return Useless(a) end
        return a.rank < b.rank
    end)
    return cheapest, useful
end

---------------------------------------------------------------------------
-- Fenêtre
---------------------------------------------------------------------------
-- Le même habillage que les sacs (fond, bandeau de titre, liseré doré, icône ronde) ;
-- un simple cadre sur les clients qui n'ont pas ces modèles.
local function NewBareWindow(name)
    for _, template in ipairs({ "PortraitFrameFlatTemplate", "PortraitFrameTemplate" }) do
        local ok, window = pcall(CreateFrame, "Frame", name, UIParent, template)
        if ok and window then return window, true end
    end
    local window = CreateFrame("Frame", name, UIParent, "BackdropTemplate")
    window:SetBackdrop({
        bgFile = "Interface\\DialogFrame\\UI-DialogBox-Background-Dark",
        edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border",
        tile = true, tileSize = 16, edgeSize = 16,
        insets = { left = 4, right = 4, top = 4, bottom = 4 },
    })
    return window, false
end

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

-- Fenêtre déplaçable avec `rowsHeight` de hauteur pour les lignes, avec titre, icône et aide. Renvoie la fenêtre, la
-- hauteur où commencent les lignes, et vrai si elle a l'habillage des sacs.
local function NewWindow(name, title, hintText, width, rowsHeight)
    local window, chrome = NewBareWindow(name)
    window:SetSize(width, (chrome and 62 or 52) + rowsHeight)
    window:SetFrameStrata("DIALOG")
    window:SetToplevel(true)
    window:SetClampedToScreen(true)
    window:SetMovable(true)
    window:EnableMouse(true)
    window:RegisterForDrag("LeftButton")
    window:SetScript("OnDragStart", window.StartMoving)
    window:SetScript("OnDragStop", window.StopMovingOrSizing)
    window:Hide()

    local hint = window:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
    hint:SetText(hintText)
    if chrome then
        -- Petit cadre rond et petite icône, réglés comme le sac (ContainerFrame_OnLoad).
        if NineSliceUtil and NineSliceUtil.ApplyLayoutByName and window.NineSlice then
            pcall(NineSliceUtil.ApplyLayoutByName, window.NineSlice, "HeldBagLayout")
        end
        if window.SetPortraitTextureSizeAndOffset then
            pcall(window.SetPortraitTextureSizeAndOffset, window, 36, -4, 1)
        end
        if window.SetTitleOffsets then pcall(window.SetTitleOffsets, window, 35) end
        SetIcon(window, ICON)
        if window.SetTitle then
            window:SetTitle(title)
        elseif window.TitleContainer and window.TitleContainer.TitleText then
            window.TitleContainer.TitleText:SetText(title)
        end
        hint:SetPoint("TOPLEFT", 14, -36)
    else
        local titleText = window:CreateFontString(nil, "OVERLAY", "GameFontNormal")
        titleText:SetPoint("TOPLEFT", 12, -10)
        titleText:SetText(title)
        local close = CreateFrame("Button", nil, window, "UIPanelCloseButton")
        close:SetPoint("TOPRIGHT", 2, 2)
        hint:SetPoint("BOTTOMLEFT", 12, 9)
    end
    -- Avec l'habillage, l'aide passe dans une bande sous le bandeau, et les lignes en dessous.
    return window, chrome and -54 or -28, chrome
end

local frame, ROWS_TOP, chrome = NewWindow("SacPleinFrame", L.title, L.hint, WIDTH, MAX_ROWS * STACK_HEIGHT)

local legend = frame:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
legend:SetText(L.legend)
if chrome then
    legend:SetPoint("TOPRIGHT", -14, -36)
else
    legend:SetPoint("BOTTOMRIGHT", -14, 9)
end

local emptyText = frame:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
emptyText:SetPoint("TOP", 0, ROWS_TOP - 12)

local function SavePosition()
    local point, _, relPoint, x, y = frame:GetPoint(1)
    SacPleinDB.pos = { point, relPoint, x, y }
end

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

local Refresh, RefreshIgnored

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

local function Print(text)
    print("|cffffd100SacPlein|r " .. text)
end

-- Ignore l'objet, ou le propose de nouveau s'il était déjà ignoré.
local function ToggleIgnored(itemID, link)
    local ignored = SacPleinDB.ignored
    ignored[itemID] = not ignored[itemID] or nil
    Print((ignored[itemID] and L.ignored or L.restored):format(link))
    if frame:IsShown() then Refresh() end
    RefreshIgnored()
end

-- Lien de l'objet, ou son numéro tant que le client ne le connaît pas.
local function ItemLink(itemID)
    return select(2, GetItemInfo(itemID)) or ("item:" .. itemID)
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

-- « Ignoré ! » s'affiche un instant sur la ligne cliquée, puis s'efface.
local notice = CreateFrame("Frame", nil, frame)
notice:SetFrameLevel(frame:GetFrameLevel() + 20)
notice:Hide()
notice.bg = notice:CreateTexture(nil, "BACKGROUND")
notice.bg:SetAllPoints()
notice.bg:SetColorTexture(0, 0, 0, 0.9)
notice.text = notice:CreateFontString(nil, "OVERLAY", "GameFontNormal")
notice.text:SetPoint("CENTER")
notice.text:SetText(L.ignoredNotice)
notice:SetSize(notice.text:GetStringWidth() + 24, ROW_HEIGHT)
notice.fade = notice:CreateAnimationGroup()
local fadeOut = notice.fade:CreateAnimation("Alpha")
fadeOut:SetFromAlpha(1)
fadeOut:SetToAlpha(0)
fadeOut:SetStartDelay(0.7)
fadeOut:SetDuration(0.4)
notice.fade:SetScript("OnFinished", function() notice:Hide() end)
-- Fenêtre fermée en plein fondu : rien ne doit réapparaître à la prochaine ouverture.
notice:SetScript("OnHide", function(self)
    self.fade:Stop()
    self:Hide()
end)

local function ShowIgnoredNotice(row)
    notice.fade:Stop()
    notice:ClearAllPoints()
    notice:SetPoint("CENTER", row)
    notice:Show()
    notice.fade:Play()
end

-- Vrai au deuxième clic rapproché sur la même pile. On ne se fie pas à OnDoubleClick : si la
-- liste bouge entre les deux clics, le second tomberait sur un autre objet et le jetterait.
local lastClick = {}
local function IsDoubleClick(entry)
    local now = GetTime()
    local double = lastClick.time and now - lastClick.time <= DOUBLE_CLICK
        and lastClick.bag == entry.bag and lastClick.slot == entry.slot and lastClick.link == entry.link
    if double then
        lastClick.time = nil
    else
        lastClick.time, lastClick.bag, lastClick.slot, lastClick.link = now, entry.bag, entry.slot, entry.link
    end
    return double
end

local rows = {}
for i = 1, MAX_ROWS do
    local row = CreateFrame("Button", nil, frame)
    row:SetSize(WIDTH - 20, STACK_HEIGHT)
    row:SetPoint("TOPLEFT", 10, ROWS_TOP - (i - 1) * STACK_HEIGHT)
    row:SetHighlightTexture("Interface\\QuestFrame\\UI-QuestTitleHighlight", "ADD")

    row.icon = row:CreateTexture(nil, "ARTWORK")
    row.icon:SetSize(STACK_HEIGHT - 4, STACK_HEIGHT - 4)
    row.icon:SetPoint("LEFT", 2, 0)

    row.count = row:CreateFontString(nil, "OVERLAY", "NumberFontNormalSmall")
    row.count:SetPoint("BOTTOMRIGHT", row.icon, "BOTTOMRIGHT", 1, -1)

    row.value = row:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    row.value:SetJustifyH("RIGHT")

    row.name = row:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    row.name:SetJustifyH("LEFT")
    row.name:SetWordWrap(false)

    row.reason = row:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    row.reason:SetPoint("LEFT", row.icon, "RIGHT", 6, -8)
    row.reason:SetPoint("RIGHT", -4, -8)
    row.reason:SetJustifyH("LEFT")
    row.reason:SetWordWrap(false)

    local function ShowTooltip(self)
        if not self.entry then return end
        GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
        GameTooltip:SetBagItem(self.entry.bag, self.entry.slot)
        GameTooltip:Show()
    end
    row:SetScript("OnEnter", ShowTooltip)
    row:SetScript("OnLeave", GameTooltip_Hide)
    row:RegisterForClicks("LeftButtonUp", "RightButtonUp")
    row:SetScript("OnClick", function(self, button)
        local entry = self.entry
        if not entry then return end
        if button == "RightButton" then
            ToggleIgnored(entry.itemID, entry.link)
            ShowIgnoredNotice(self)
            -- Un autre objet a pris la place sous la souris : l'infobulle doit suivre.
            GameTooltip:Hide()
            ShowTooltip(self)
        elseif not IsDoubleClick(entry) then
            return
        elseif entry.quality >= 2 then
            StaticPopup_Show("SACPLEIN_CONFIRM_DELETE", entry.link, nil, entry)
        else
            DeleteStack(entry)
        end
    end)

    rows[i] = row
end

-- La raison sous le nom ; sans raison, le nom et le prix sont centrés sur la ligne.
local function ShowReason(row, verdict)
    local text = verdict and verdict.text
    if text then
        if verdict.icon then text = ("|T%s:12|t %s"):format(verdict.icon, text) end
        row.reason:SetTextColor(verdict.r, verdict.g, verdict.b)
    end
    row.reason:SetText(text or "")
    local y = text and 8 or 0
    row.value:ClearAllPoints()
    row.value:SetPoint("RIGHT", -4, y)
    row.name:ClearAllPoints()
    row.name:SetPoint("LEFT", row.icon, "RIGHT", 6, y)
    row.name:SetPoint("RIGHT", row.value, "LEFT", -6, 0)
end

function Refresh()
    local list, useful = CheapestStacks()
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
            ShowReason(row, entry.verdict)
            row:Show()
        else
            row:Hide()
        end
    end
    emptyText:SetText(useful > 0 and L.allUseful or L.empty)
    emptyText:SetShown(#list == 0)
end

---------------------------------------------------------------------------
-- Fenêtre des objets ignorés : un clic sur un objet le retire de la liste.
---------------------------------------------------------------------------
local ignoredFrame, IGNORED_TOP =
    NewWindow("SacPleinIgnoredFrame", L.ignoredTitle, L.ignoredHint, IGNORED_WIDTH, IGNORED_ROWS * ROW_HEIGHT)
ignoredFrame:SetPoint("CENTER", UIParent, "CENTER", -180, 0)
tinsert(UISpecialFrames, "SacPleinIgnoredFrame") -- Échap la ferme

local ignoredEmpty = ignoredFrame:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
ignoredEmpty:SetPoint("TOP", 0, IGNORED_TOP - 12)
ignoredEmpty:SetText(L.ignoredEmpty)

local scroll = CreateFrame("ScrollFrame", "SacPleinIgnoredScroll", ignoredFrame, "UIPanelScrollFrameTemplate")
scroll:SetPoint("TOPLEFT", 10, IGNORED_TOP)
scroll:SetSize(IGNORED_WIDTH - 44, IGNORED_ROWS * ROW_HEIGHT) -- la barre de défilement est à droite
local scrollBar = scroll.ScrollBar or SacPleinIgnoredScrollScrollBar
local content = CreateFrame("Frame", nil, scroll)
content:SetSize(IGNORED_WIDTH - 44, 1)
scroll:SetScrollChild(content)

local ignoredRows = {}
local function IgnoredRow(i)
    if ignoredRows[i] then return ignoredRows[i] end
    local row = CreateFrame("Button", nil, content)
    row:SetSize(IGNORED_WIDTH - 44, ROW_HEIGHT)
    row:SetPoint("TOPLEFT", 0, -(i - 1) * ROW_HEIGHT)
    row:SetHighlightTexture("Interface\\QuestFrame\\UI-QuestTitleHighlight", "ADD")

    row.icon = row:CreateTexture(nil, "ARTWORK")
    row.icon:SetSize(ROW_HEIGHT - 2, ROW_HEIGHT - 2)
    row.icon:SetPoint("LEFT", 2, 0)

    row.name = row:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    row.name:SetPoint("LEFT", row.icon, "RIGHT", 6, 0)
    row.name:SetPoint("RIGHT", -4, 0)
    row.name:SetJustifyH("LEFT")
    row.name:SetWordWrap(false)

    local function ShowTooltip(self)
        if not self.itemID then return end
        GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
        GameTooltip:SetHyperlink("item:" .. self.itemID)
        GameTooltip:Show()
    end
    row:SetScript("OnEnter", ShowTooltip)
    row:SetScript("OnLeave", GameTooltip_Hide)
    row:SetScript("OnClick", function(self)
        if not self.itemID then return end
        ToggleIgnored(self.itemID, ItemLink(self.itemID))
        -- Un autre objet a pris la place sous la souris : l'infobulle doit suivre.
        GameTooltip:Hide()
        ShowTooltip(self)
    end)

    ignoredRows[i] = row
    return row
end

function RefreshIgnored()
    if not ignoredFrame:IsShown() then return end
    local list = {}
    for itemID in pairs(SacPleinDB.ignored) do
        -- Nom inconnu du client : GetItemInfo le demande, GET_ITEM_INFO_RECEIVED rafraîchira.
        list[#list + 1] = { itemID = itemID, name = GetItemInfo(itemID) or "" }
    end
    table.sort(list, function(a, b)
        if a.name ~= b.name then return a.name < b.name end
        return a.itemID < b.itemID
    end)
    for i = 1, math.max(#list, #ignoredRows) do
        local row, entry = IgnoredRow(i), list[i]
        row.itemID = entry and entry.itemID
        if entry then
            row.icon:SetTexture((select(5, GetItemInfoInstant(entry.itemID))))
            row.name:SetText(ItemLink(entry.itemID))
        end
        row:SetShown(entry ~= nil)
    end
    content:SetHeight(math.max(1, #list * ROW_HEIGHT))
    local overflow = math.max(0, #list - IGNORED_ROWS) * ROW_HEIGHT
    if scroll:GetVerticalScroll() > overflow then scroll:SetVerticalScroll(overflow) end
    if scrollBar then scrollBar:SetShown(overflow > 0) end
    ignoredEmpty:SetShown(#list == 0)
end

local function ToggleIgnoredWindow()
    ignoredFrame:SetShown(not ignoredFrame:IsShown())
    RefreshIgnored()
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
events:RegisterEvent("GET_ITEM_INFO_RECEIVED")

-- Vrai entre LOOT_OPENED et LOOT_CLOSED.
local looting = false

events:SetScript("OnEvent", function(_, event, arg1, arg2)
    if event == "ADDON_LOADED" then
        if arg1 == ADDON then
            SacPleinDB = SacPleinDB or {}
            SacPleinDB.ignored = SacPleinDB.ignored or {}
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
    elseif event == "GET_ITEM_INFO_RECEIVED" then
        if SacPleinDB and SacPleinDB.ignored and SacPleinDB.ignored[arg1] then RefreshIgnored() end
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
    elseif msg == "ignore" then
        ToggleIgnoredWindow()
    elseif msg:match("^ignore%s.*item:%d+") then
        local itemID = tonumber(msg:match("item:(%d+)"))
        ToggleIgnored(itemID, ItemLink(itemID))
    else
        Print(L.usage)
    end
end
