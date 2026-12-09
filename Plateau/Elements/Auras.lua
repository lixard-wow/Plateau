local _, ns = ...

local FOREVER = ns.flavor == "forever"
local issecretvalue = issecretvalue
local CreateFrame = CreateFrame
local InCombatLockdown = InCombatLockdown
local ShouldAurasBeSecret = C_Secrets and C_Secrets.ShouldAurasBeSecret
local Sort = AuraContainerSortMethod
local Flow = AnchorUtil.FlowDirection
local DispelStyle = Enum.CustomAuraButtonDispelTypeTextureStyle

local PANDEMIC_COLOR = { 1, 0.2, 0.2, 0.45 }

local SORT_METHODS = {
    expiration = Sort.Expiration,
    name = Sort.Name,
    default = Sort.Default,
}

local GROUPS = {
    {
        key = "mine",
        harmful = true,
        pandemic = true,
        parts = {
            { filter = "HARMFUL|PLAYER|!CROWD_CONTROL", sort = Sort.Expiration },
            { filter = "HARMFUL|!PLAYER|!CROWD_CONTROL", sort = Sort.Expiration, others = true },
        },
    },
    {
        key = "cc",
        harmful = true,
        parts = { { filter = "HARMFUL|CROWD_CONTROL", sort = Sort.Expiration } },
    },
    {
        key = "purge",
        helpful = true,
        parts = {
            { filter = "HELPFUL|!IMPORTANT|!PLAYER", candidates = { isStealable = true, excludeDispelTypes = { Enrage = true } } },
            { filter = "HELPFUL|!IMPORTANT|!PLAYER", candidates = { includeDispelTypes = { Enrage = true } } },
        },
    },
    {
        key = "important",
        helpful = true,
        parts = {
            { filter = "HELPFUL|IMPORTANT|!PLAYER" },
            FOREVER and { filter = "HELPFUL|!IMPORTANT|!PLAYER", boss = true } or nil,
        },
    },
}

local NAMEPLATE_ONLY = "|INCLUDE_NAME_PLATE_ONLY"
local OTHERS_SAMPLE = "Interface\\Icons\\Spell_Shadow_CurseOfTounges"

local timerFormatter = ns.NewSecondsFormatter(0)
local DURATION_TEXT_OPTIONS = { textFormatter = timerFormatter }

local configs = {}
local signatureCache = {}

local Auras = {
    key = "auras",
}
ns.Elements = ns.Elements or {}
ns.Elements.Auras = Auras

local CORNER_OFFSETS = {
    CENTER = { 0, 0 }, TOP = { 0, 1 }, BOTTOM = { 0, -1 },
    TOPLEFT = { -2, 1 }, TOPRIGHT = { 2, 1 }, BOTTOMLEFT = { -2, -1 }, BOTTOMRIGHT = { 2, -1 },
}

local function PlaceText(text, button, point)
    local offset = CORNER_OFFSETS[point] or CORNER_OFFSETS.CENTER
    text:ClearAllPoints()
    text:SetPoint(CORNER_OFFSETS[point] and point or "CENTER", button, CORNER_OFFSETS[point] and point or "CENTER", offset[1], offset[2])
end

local SHAPE_HEIGHTS = { square = 1, wide = 0.75, flat = 0.62 }

local function Shape(db)
    local height = SHAPE_HEIGHTS[db.shape] or 1
    local crop = 0.42 * height
    return height, 0.5 - crop, 0.5 + crop
end
ns.AuraShape = Shape

local function StyleButton(button, group, container)
    local config = configs[container.state]
    local db = config[group.key]
    local size = db.size * ns.Scaling:AuraFactor()
    local height, top, bottom = Shape(db)
    ns.SizeIcon(button, size, size * height)
    button.iconTexture:SetTexCoord(0.08, 0.92, top, bottom)
    button.cooldownFrame:SetDrawSwipe(db.swipe ~= false)
    PlaceText(button.timer, button, db.timerPosition)
    PlaceText(button.stacks, button, db.stackPosition)
    button:SetMouseClickEnabled(false)
    button:EnableMouseMotion(config.tooltips == true)
    if button.SetHideTooltipInCombat then
        button:SetHideTooltipInCombat(not config.tooltipsInCombat)
    end

    ns.SetIconBorder(button, db.borderSize, db.borderColor)
    local reach = button.border.reach
    if not reach or reach <= 0 then reach = 1 end
    button.dispel:ClearAllPoints()
    button.dispel:SetPoint("TOPLEFT", button, "TOPLEFT", -reach, reach)
    button.dispel:SetPoint("BOTTOMRIGHT", button, "BOTTOMRIGHT", reach, -reach)
    ns.ApplyFont(button.timer, config.font, db.timerSize, config.outline)
    ns.ApplyFont(button.stacks, config.font, db.stackSize, config.outline)
    ns.ApplyShadow(button.timer, config.shadow)
    ns.ApplyShadow(button.stacks, config.shadow)

    button:ClearDurationText()
    if db.showTimer then
        button:SetDurationText(button.timer, DURATION_TEXT_OPTIONS)
    end
    button.timer:SetShown(db.showTimer)
    button.stacks:SetShown(db.showStacks)
    button.dispel:SetAlpha(db.dispelBorder and 1 or 0)
    if button.pandemic then
        button.pandemic:SetAlpha(db.pandemic and 1 or 0)
    end
end

local restyle

local function StyleContainerButtons(container)
    local locked = false
    for i = 1, #container.buttons do
        local button = container.buttons[i]
        if ns.Zone.Locked(button) then
            locked = true
        else
            StyleButton(button, container.group, container)
        end
    end
    if locked then
        restyle:Mark(container)
    end
end

restyle = ns.Zone.RestyleQueue(StyleContainerButtons, function(container) return container.plate and container.plate.active end, function() return configs.enemy end)

local function Initializer(container, group)
    return function(button)
        if button.plateauInit then return end
        button.plateauInit = true
        container.buttons[#container.buttons + 1] = button

        ns.DecorateIcon(button)
        local icon = button.art
        button.iconTexture = icon
        button.border.restricted = true
        button.border:SetColor(0, 0, 0, 1)

        local cooldown = CreateFrame("Cooldown", nil, button, "CooldownFrameTemplate")
        cooldown:SetAllPoints()
        cooldown:SetDrawBling(false)
        cooldown:SetDrawEdge(false)
        cooldown:SetHideCountdownNumbers(true)
        cooldown:SetReverse(true)
        button.cooldownFrame = cooldown

        button.timer = cooldown:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        button.timer:SetPoint("CENTER", 0, 0)
        button.stacks = cooldown:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        button.stacks:SetPoint("BOTTOMRIGHT", 2, -1)

        local tinted = DispelStyle.PreserveAsset ~= nil
        local dispel = tinted and ns.SnapTexture(button:CreateTexture(nil, "BACKGROUND", nil, 1)) or cooldown:CreateTexture(nil, "OVERLAY", nil, 7)
        if tinted then dispel:SetColorTexture(1, 1, 1, 1) end
        dispel:SetPoint("TOPLEFT", button, "TOPLEFT", -1, 1)
        dispel:SetPoint("BOTTOMRIGHT", button, "BOTTOMRIGHT", 1, -1)
        button.dispel = dispel

        button:SetIcon(icon)
        button:SetDurationCooldown(cooldown)
        button:SetApplicationCount(button.stacks, {})
        button:AddDispelTypeTexture(dispel, {
            showWhenHarmful = group.harmful or false,
            showWhenHelpful = group.helpful or false,
            style = tinted and DispelStyle.PreserveAsset or DispelStyle.Border,
        })

        if group.pandemic and button.AddPandemicRegion then
            local pandemic = button:CreateTexture(nil, "OVERLAY")
            pandemic:SetAllPoints(icon)
            pandemic:SetColorTexture(PANDEMIC_COLOR[1], PANDEMIC_COLOR[2], PANDEMIC_COLOR[3], PANDEMIC_COLOR[4])
            button:AddPandemicRegion(pandemic)
            button.pandemic = pandemic
        end

        if configs[container.state] then
            StyleButton(button, group, container)
        end
        ns.RoundLayout(button)
    end
end

local parking = CreateFrame("Frame")
parking:Hide()
local spareSets = {}
local setsBuilt = 0
local auraVersion = 0
local warming
local SET_TARGET, SET_BUFFER = 32, 8

local function NewSet(state)
    local set = { containers = {} }
    for _, group in ipairs(GROUPS) do
        local container = CreateFrame("AuraContainer", nil, parking, "CustomAuraContainerTemplate")
        container:SetEnabled(false)
        container.buttons = {}
        container.group = group
        container.set = set
        container.state = state
        container.keys = {}
        container.filters = {}
        container.added = {}
        for index in ipairs(group.parts) do
            container.keys[index] = group.key .. index
        end
        set.containers[group.key] = container
    end
    setsBuilt = setsBuilt + 1
    return set
end

function Auras:Create(plate)
    plate.auras = nil
    plate.auraSet = nil
end

function Auras:Configure(db, state)
    configs[state] = db
    auraVersion = auraVersion + 1
end

local HORIZONTAL = AnchorUtil.FlowLayoutAxis.Horizontal
local VERTICAL = AnchorUtil.FlowLayoutAxis.Vertical

local GROW = {
    ["right-down"] = { Flow.Right, Flow.Down, HORIZONTAL },
    ["right-up"] = { Flow.Right, Flow.Up, HORIZONTAL },
    ["left-down"] = { Flow.Left, Flow.Down, HORIZONTAL },
    ["left-up"] = { Flow.Left, Flow.Up, HORIZONTAL },
    ["down-right"] = { Flow.Right, Flow.Down, VERTICAL },
    ["down-left"] = { Flow.Left, Flow.Down, VERTICAL },
    ["up-right"] = { Flow.Right, Flow.Up, VERTICAL },
    ["up-left"] = { Flow.Left, Flow.Up, VERTICAL },
}

local function AutoPlacement(db)
    local right = db.align == "RIGHT"
    local center = db.align == "CENTER"
    local horizontal = right and Flow.Left or Flow.Right
    if db.side == "BOTTOM" then
        if center then
            return "TOPLEFT", "BOTTOM", Flow.Right, Flow.Down, "TOP"
        end
        return right and "TOPRIGHT" or "TOPLEFT", right and "BOTTOMRIGHT" or "BOTTOMLEFT", horizontal, Flow.Down
    elseif db.side == "LEFT" then
        return "TOPRIGHT", "TOPLEFT", Flow.Left, Flow.Down
    elseif db.side == "RIGHT" then
        return "TOPLEFT", "TOPRIGHT", Flow.Right, Flow.Down
    end
    if center then
        return "BOTTOMLEFT", "TOP", Flow.Right, Flow.Up, "BOTTOM"
    end
    return right and "BOTTOMRIGHT" or "BOTTOMLEFT", right and "TOPRIGHT" or "TOPLEFT", horizontal, Flow.Up
end

local function Placement(db)
    local point, relative, horizontal, vertical, anchor = AutoPlacement(db)
    local attach = anchor or point
    local grow = GROW[db.grow]
    if not grow then
        return point, relative, horizontal, vertical, HORIZONTAL, attach
    end
    horizontal, vertical = grow[1], grow[2]
    point = (vertical == Flow.Down and "TOP" or "BOTTOM") .. (horizontal == Flow.Right and "LEFT" or "RIGHT")
    if db.side == "LEFT" or db.side == "RIGHT" then
        local row = vertical == Flow.Down and "TOP" or "BOTTOM"
        local inner = db.side == "LEFT" and "RIGHT" or "LEFT"
        return point, row .. db.side, horizontal, vertical, grow[3], row .. inner
    end
    return point, relative, horizontal, vertical, grow[3], attach
end
ns.AuraPlacement = Placement

local GetSpellName = C_Spell.GetSpellName
local GetSpellTexture = C_Spell.GetSpellTexture
local IsChallengeModeActive = C_PartyInfo and C_PartyInfo.IsChallengeModeActive
local LAST_SPELL_ID, SCAN_BATCH, SCAN_BUDGET_MS, SCAN_RETRY = 2000000, 250, 1, 0.5
local scanWanted, scanFound, scanIcons, scanning, scanProgress = {}, {}, {}, false, 0
local pendingWanted = {}
local migratedSpellNames = false
ns.spellNameVersion = 0

local function NameCache()
    local global = ns.DB and ns.DB.saved and ns.DB.saved.global
    if not global then return nil end
    if not migratedSpellNames then
        migratedSpellNames = true
        global.spellNames = nil
    end
    global.spellIDsByName = global.spellIDsByName or {}
    return global.spellIDsByName
end

local WantName

local function ScanBlocked()
    return InCombatLockdown() or (IsChallengeModeActive and IsChallengeModeActive())
end

local function ScanStep(from)
    if ScanBlocked() then
        C_Timer.After(SCAN_RETRY, function() ScanStep(from) end)
        return
    end
    local last = from
    local started = debugprofilestop()
    repeat
        local batchEnd = math.min(last + SCAN_BATCH, LAST_SPELL_ID)
        for id = last + 1, batchEnd do
            local name = GetSpellName(id)
            local key = name and scanWanted[name]
            if key then
                local list = scanFound[key]
                list[#list + 1] = id
            end
        end
        last = batchEnd
    until last >= LAST_SPELL_ID or debugprofilestop() - started > SCAN_BUDGET_MS or ScanBlocked()
    scanProgress = last
    if last < LAST_SPELL_ID then
        C_Timer.After(0, function() ScanStep(last) end)
        return
    end
    local cache = NameCache()
    for key, list in pairs(scanFound) do
        local icon = scanIcons[key]
        if icon then
            local same = {}
            for _, id in ipairs(list) do
                if GetSpellTexture(id) == icon then
                    same[#same + 1] = id
                end
            end
            list = same
        end
        if cache then cache[key] = list end
    end
    scanWanted, scanFound, scanIcons, scanning, scanProgress = {}, {}, {}, false, 0
    ns.spellNameVersion = ns.spellNameVersion + 1
    ns.Driver:RequestRestyle(true)
    if next(pendingWanted) then
        local queued = pendingWanted
        pendingWanted = {}
        for token, resolved in pairs(queued) do
            WantName(token, resolved)
        end
    end
end

function WantName(token, resolved)
    if scanning and scanProgress > 0 then
        pendingWanted[token] = resolved or pendingWanted[token]
        return
    end
    local key = token:lower()
    scanFound[key] = scanFound[key] or {}
    scanWanted[token] = key
    scanIcons[key] = resolved and GetSpellTexture(resolved) or nil
    local canonical = resolved and GetSpellName(resolved)
    if canonical then
        scanWanted[canonical] = key
    end
    if not scanning then
        scanning = true
        C_Timer.After(0, function() ScanStep(0) end)
    end
end

local function SpellSet(text)
    if type(text) ~= "string" or text == "" then return nil end
    local set
    local cache = NameCache()
    for token in text:gmatch("[^,;]+") do
        token = token:match("^%s*(.-)%s*$")
        local id = tonumber(token)
        if id then
            set = set or {}
            set[id] = true
        elseif token ~= "" then
            local resolved = C_Spell.GetSpellIDForSpellIdentifier and C_Spell.GetSpellIDForSpellIdentifier(token)
            if resolved then
                set = set or {}
                set[resolved] = true
            end
            local known = cache and cache[token:lower()]
            if known then
                for _, spellID in ipairs(known) do
                    set = set or {}
                    set[spellID] = true
                end
            elseif cache and not scanFound[token:lower()] then
                WantName(token, resolved)
            end
        end
    end
    return set
end
ns.AuraSpellSet = SpellSet

local function SpecLists(groupKey)
    return ns.DB:GetSpecSpells(groupKey, "hide"), ns.DB:GetSpecSpells(groupKey, "only")
end

local PERMANENT_CUTOFF = 31536000

local function Candidates(base, db, groupKey)
    local maxDuration = db.maxDuration > 0 and db.maxDuration or nil
    if not maxDuration and db.hidePermanent then
        maxDuration = PERMANENT_CUTOFF
    end
    local hideText, onlyText = SpecLists(groupKey)
    local hide, only = SpellSet(hideText), SpellSet(onlyText)
    local hideBoss = db.hideBoss == true
    if not maxDuration and not hide and not only and not hideBoss then
        return base
    end
    local filters = {}
    if base then
        for key, value in pairs(base) do
            filters[key] = value
        end
    end
    filters.maxDuration = maxDuration
    if hideBoss then
        filters.isBossAura = false
    end
    filters.excludeSpellIDs = hide
    filters.includeSpellIDs = only
    return filters
end

local DISPELS = {
    { { 370 }, { 378773 }, { 528 }, { 30449 }, { 278326 }, { 19801 }, { 19505, true } },
    { { 2908 }, { 19801 }, { 5938 } },
}
local canDispel = { true, true }

local function KnowsAny(list)
    if not ns.FindKnownSpell then return true end
    local banks = Enum.SpellBookSpellBank
    for _, entry in ipairs(list) do
        if ns.FindKnownSpell(entry[1], entry[2] and banks.Pet or banks.Player) then
            return true
        end
    end
    return false
end

local function DetectDispels()
    local changed = false
    for i, list in ipairs(DISPELS) do
        local known = KnowsAny(list)
        if canDispel[i] ~= known then
            canDispel[i] = known
            changed = true
        end
    end
    return changed
end
Auras.DetectDispels = DetectDispels
Auras.canDispel = canDispel

local function PartCount(group, index, groupDb, allBuffs)
    if groupDb.enabled ~= true then
        return 0
    end
    if group.parts[index].others and groupDb.includeOthers ~= true then
        return 0
    end
    if allBuffs and index > 1 then
        return 0
    end
    if group.key == "purge" and not allBuffs then
        if (index == 1 and groupDb.showMagic == false) or (index == 2 and groupDb.showEnrage == false) then
            return 0
        end
        if not canDispel[index] then
            return 0
        end
    end
    return groupDb.maxIcons
end
Auras.PartCount = PartCount

local function BossShown(container, index, count)
    if container.group.parts[index].boss and not container.isBoss then
        return 0
    end
    return count
end

local function ApplyBoss(container, groupDb)
    local counts, enabled = container.partCount, container.partEnabled
    if not counts then return end
    local group = container.group
    for index, part in ipairs(group.parts) do
        if part.boss and container.added[index] then
            local shown = BossShown(container, index, PartCount(group, index, groupDb, groupDb.allBuffs == true))
            local key = container.keys[index]
            if counts[index] ~= shown then
                counts[index] = shown
                container:SetAuraGroupMaxFrameCount(key, shown)
            end
            local on = shown > 0
            if container.SetAuraGroupEnabled and enabled[index] ~= on then
                enabled[index] = on
                container:SetAuraGroupEnabled(key, on)
            end
        end
    end
end

local function AddPart(container, group, index)
    local part = group.parts[index]
    local filter = part.filter .. (group.key == "important" and NAMEPLATE_ONLY or "")
    container:AddAuraGroup(container.keys[index], filter, {
        initializeFrame = Initializer(container, group),
        sortMethod = part.sort,
        candidateFilters = part.candidates,
    })
    container.added[index] = true
    container.filters[index] = filter
    if container.partSpacing then
        container.partSpacing[index], container.partCount[index], container.partEnabled[index] = nil, nil, nil
    end
end

local function StyleSet(set, state, db)
    local containers = set.containers
    for _, group in ipairs(GROUPS) do
        local container = containers[group.key]
        local groupDb = db[group.key]
        local point, _, horizontal, vertical, axis = Placement(groupDb)
        if container.flowAxis ~= axis then
            container.flowAxis = axis
            container:SetFlowLayoutAxis(axis)
        end
        if container.flowPoint ~= point then
            container.flowPoint = point
            container:SetFlowLayoutAnchorPoint(point)
        end
        if container.flowHorizontal ~= horizontal or container.flowVertical ~= vertical then
            container.flowHorizontal, container.flowVertical = horizontal, vertical
            container:SetFlowLayoutGrowthDirection(horizontal, vertical)
        end
        local perRow = math.max(1, groupDb.perRow)
        local lineSize = perRow * groupDb.size * ns.Scaling:AuraFactor() + (perRow - 1) * groupDb.spacing
        if container.flowLineSize ~= lineSize then
            container.flowLineSize = lineSize
            container:SetFlowLayoutMaximumLineSize(lineSize)
        end
        local spacings, counts, enabled = container.partSpacing, container.partCount, container.partEnabled
        if not spacings then
            spacings, counts, enabled = {}, {}, {}
            container.partSpacing, container.partCount, container.partEnabled = spacings, counts, enabled
        end
        local sortMethod = SORT_METHODS[groupDb.sort] or Sort.Default
        if container.sortMethod ~= sortMethod then
            container.sortMethod = sortMethod
            for index, key in ipairs(container.keys) do
                if container.added[index] then
                    container:SetAuraGroupSortMethod(key, sortMethod, AuraContainerSortDirection.Normal)
                end
            end
        end
        local allBuffs = groupDb.allBuffs == true
        local nameplateOnly = group.key == "important" and NAMEPLATE_ONLY or ""
        local added = false
        for index, key in ipairs(container.keys) do
            local count = PartCount(group, index, groupDb, allBuffs)
            if count > 0 and not container.added[index] then
                AddPart(container, group, index)
                added = true
            end
            if container.added[index] then
                local spacing = groupDb.spacing
                if spacings[index] ~= spacing then
                    spacings[index] = spacing
                    container:SetAuraGroupLayout(key, { elementSpacing = spacing, lineSpacing = spacing })
                end
                local shown = BossShown(container, index, count)
                if counts[index] ~= shown then
                    counts[index] = shown
                    container:SetAuraGroupMaxFrameCount(key, shown)
                end
                local on = shown > 0
                if container.SetAuraGroupEnabled and enabled[index] ~= on then
                    enabled[index] = on
                    container:SetAuraGroupEnabled(key, on)
                end
            end
        end
        if added then
            container.filterSignature = nil
            for index, key in ipairs(container.keys) do
                if container.added[index] then
                    container:SetAuraGroupSortMethod(key, sortMethod, AuraContainerSortDirection.Normal)
                end
            end
        end
        local hideText, onlyText = SpecLists(group.key)
        local byState = signatureCache[state]
        if not byState then
            byState = {}
            signatureCache[state] = byState
        end
        local cached = byState[group.key]
        local signature
        if cached and cached.allBuffs == allBuffs and cached.maxDuration == groupDb.maxDuration
            and cached.hidePermanent == groupDb.hidePermanent and cached.hideBoss == groupDb.hideBoss
            and cached.hideText == hideText and cached.onlyText == onlyText and cached.version == ns.spellNameVersion then
            signature = cached.signature
        else
            signature = table.concat({ tostring(allBuffs), tostring(groupDb.maxDuration), tostring(groupDb.hidePermanent), tostring(groupDb.hideBoss), hideText, onlyText, ns.spellNameVersion }, "|")
            byState[group.key] = {
                allBuffs = allBuffs,
                maxDuration = groupDb.maxDuration,
                hidePermanent = groupDb.hidePermanent,
                hideBoss = groupDb.hideBoss,
                hideText = hideText,
                onlyText = onlyText,
                version = ns.spellNameVersion,
                signature = signature,
            }
        end
        for index, key in ipairs(container.keys) do
            local filter = group.parts[index].filter .. nameplateOnly
            if container.added[index] and container.filters[index] ~= filter then
                container.filters[index] = filter
                container:SetAuraGroupFilterString(key, filter)
            end
        end
        if container.filterSignature ~= signature then
            container.filterSignature = signature
            for index, key in ipairs(container.keys) do
                if container.added[index] then
                    local base = group.parts[index].candidates
                    if group.key == "purge" and index == 1 and allBuffs then
                        base = nil
                    end
                    container:SetAuraGroupCandidateFilters(key, Candidates(base, groupDb, group.key))
                end
            end
        end
    end
    for _, group in ipairs(GROUPS) do
        restyle:Restyle(containers[group.key])
    end
    set.styledState = state
    set.version = auraVersion
end

local function Anchor(plate, db)
    for _, group in ipairs(GROUPS) do
        local container = plate.auras[group.key]
        local groupDb = db[group.key]
        local _, relative, _, _, _, anchor = Placement(groupDb)
        container:ClearAllPoints()
        container:SetPoint(anchor, plate, relative, groupDb.offsetX, groupDb.offsetY)
    end
end

function Auras:Style(plate, db)
    local set = plate.auraSet
    if not set then
        return
    end
    StyleSet(set, plate.state, db)
    Anchor(plate, db)
end


local function SetOn(container, on)
    if container.isOn ~= on then
        container.isOn = on
        container:SetEnabled(on)
    end
end

local function RepixelSet(plate)
    local set = plate.auraSet
    if not set then return end
    local scale = plate:GetEffectiveScale()
    if type(scale) ~= "number" or issecretvalue(scale) or set.pixelScale == scale then return end
    set.pixelScale = scale
    for _, container in pairs(set.containers) do
        restyle:Mark(container)
    end
    restyle:Flush()
end
if ns.OnRepixel then
    ns.OnRepixel(RepixelSet)
end

local function Attach(plate)
    local set = table.remove(spareSets) or NewSet(plate.state)
    set.plate = plate
    local level = plate.overlay:GetFrameLevel() + 1
    for _, container in pairs(set.containers) do
        container.plate = plate
        container.state = plate.state
        container:SetParent(plate.overlay)
        container:SetFrameLevel(level)
    end
    plate.auraSet = set
    plate.auras = set.containers
    local db = configs[plate.state]
    if set.styledState ~= plate.state or set.version ~= auraVersion then
        StyleSet(set, plate.state, db)
    end
    Anchor(plate, db)
    RepixelSet(plate)
    if not InCombatLockdown() and ns.Driver.WarmPools then
        ns.Driver:WarmPools()
    end
end

local function Detach(plate)
    local set = plate.auraSet
    if not set then return end
    for _, container in pairs(set.containers) do
        SetOn(container, false)
        container.currentUnit = nil
        container:ClearAllPoints()
        container:SetParent(parking)
        container.plate = nil
    end
    set.plate = nil
    plate.auraSet = nil
    plate.auras = nil
    spareSets[#spareSets + 1] = set
end

local function SetsWanted()
    local want = setsBuilt < SET_TARGET and SET_TARGET or SET_BUFFER
    return #spareSets < want
end

function Auras:WarmStep(deadline)
    local db = configs.enemy
    if not (db and Auras.enabledIn.enemy) then
        return false
    end
    if not warming then
        if not SetsWanted() then
            return false
        end
        warming = NewSet("enemy")
    end
    for _, group in ipairs(GROUPS) do
        local container = warming.containers[group.key]
        local groupDb = db[group.key]
        local allBuffs = groupDb.allBuffs == true
        for index in ipairs(container.keys) do
            if not container.added[index] and PartCount(group, index, groupDb, allBuffs) > 0 then
                if debugprofilestop() > deadline then
                    return true
                end
                AddPart(container, group, index)
                container.sortMethod = nil
                container.filterSignature = nil
            end
        end
    end
    if debugprofilestop() > deadline then
        return true
    end
    StyleSet(warming, "enemy", db)
    spareSets[#spareSets + 1] = warming
    warming = nil
    return true
end

function Auras:UpdateBoss(plate)
    if not FOREVER or not plate.auras then return end
    local boss = plate.mobType == "boss"
    local db = configs[plate.state]
    for _, group in ipairs(GROUPS) do
        local container = plate.auras[group.key]
        if container.isBoss ~= boss then
            container.isBoss = boss
            if db then ApplyBoss(container, db[group.key]) end
        end
    end
end

function Auras:Enable(plate, unit)
    if not plate.auraSet then
        Attach(plate)
    end
    self:UpdateBoss(plate)
    for _, group in ipairs(GROUPS) do
        local container = plate.auras[group.key]
        if container.currentUnit ~= unit then
            container.currentUnit = unit
            container:SetUnit(unit)
        end
        SetOn(container, configs[plate.state][group.key].enabled == true)
        restyle:Settle(container)
    end
    if plate.fakeAuras then
        for _, fake in pairs(plate.fakeAuras) do
            fake:Hide()
        end
    end
end

function Auras:Disable(plate)
    Detach(plate)
    if plate.fakeAuras then
        for _, fake in pairs(plate.fakeAuras) do
            fake:Hide()
        end
    end
end

local SAMPLE_ICONS = {
    mine = { "Interface\\Icons\\Spell_Shadow_ShadowWordPain", "Interface\\Icons\\Spell_Shadow_AbominationExplosion", "Interface\\Icons\\Spell_Nature_FaerieFire" },
    cc = { "Interface\\Icons\\Spell_Nature_Polymorph" },
    purge = { "Interface\\Icons\\Spell_Holy_PowerWordShield", "Interface\\Icons\\Spell_Shadow_UnholyFrenzy" },
    important = { "Interface\\Icons\\Spell_Nature_LightningShield" },
}
local CLASS_SAMPLES = {
    DRUID = { mine = { 77758, 106830, 8921, 93402, 1822, 1079, 202347 }, cc = { 99, 5211, 339, 33786, 2637 } },
    PRIEST = { mine = { 589, 34914, 335467 }, cc = { 8122, 9484, 64044 } },
    WARLOCK = { mine = { 980, 172, 316099, 348 }, cc = { 5782, 6789, 30283 } },
    HUNTER = { mine = { 271788, 257284 }, cc = { 187650, 19577, 213691 } },
    ROGUE = { mine = { 703, 1943, 121411 }, cc = { 6770, 408, 2094, 1833 } },
    DEATHKNIGHT = { mine = { 77575, 50842, 85948 }, cc = { 221562, 108194, 207167 } },
    MAGE = { mine = { 12654, 44614 }, cc = { 118, 122, 31661 } },
    SHAMAN = { mine = { 188389 }, cc = { 51514, 118905, 192058 } },
    WARRIOR = { mine = { 772, 6343, 12294 }, cc = { 107570, 5246, 46968 } },
    PALADIN = { mine = { 20271, 26573 }, cc = { 853, 20066, 115750 } },
    MONK = { mine = { 115098 }, cc = { 115078, 119381 } },
    DEMONHUNTER = { mine = { 204596, 204021 }, cc = { 217832, 179057, 207684 } },
    EVOKER = { mine = { 357208 }, cc = { 360806, 357210 } },
}

local function KnownIcons(list)
    local icons = {}
    if not list then return icons end
    for _, id in ipairs(list) do
        if C_SpellBook.IsSpellKnown(id) then
            local texture = C_Spell.GetSpellTexture(id)
            if texture then
                icons[#icons + 1] = texture
            end
        end
    end
    return icons
end

local BLACK = { 0, 0, 0, 1 }
local SAMPLE_BORDER = { mine = nil, cc = { 0.8, 0.2, 0.8, 1 }, purge = { 0.2, 0.6, 1, 1 }, important = { 1, 0.8, 0.2, 1 } }

local function FakeGroup(plate, key)
    plate.fakeAuras = plate.fakeAuras or {}
    local fake = plate.fakeAuras[key]
    if fake then return fake end
    fake = CreateFrame("Frame", nil, plate.overlay)
    fake:SetSize(1, 1)
    fake.icons = {}
    for i = 1, 6 do
        local icon = ns.CreateIcon(fake)
        icon.texture = icon.art
        icon.dispel = ns.CreateRing(icon, 1)
        icon.timer = icon:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        icon.timer:SetPoint("CENTER")
        icon.stacks = icon:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        icon.stacks:SetPoint("BOTTOMRIGHT", 2, -1)
        fake.icons[i] = icon
    end
    ns.RoundLayout(fake)
    plate.fakeAuras[key] = fake
    return fake
end

function Auras:Preview(plate, state)
    local config = configs[plate.state]
    for _, group in ipairs(GROUPS) do
        local key = group.key
        if plate.auras then
            SetOn(plate.auras[key], false)
        end
        local db = config[key]
        local count = state.auras and state.auras[key] or 0
        local others = count > 0 and key == "mine" and db.includeOthers == true
        if others then
            count = count + 1
        end
        count = math.min(count, db.maxIcons)
        local fake = FakeGroup(plate, key)
        fake:SetShown(db.enabled and count > 0)
        if db.enabled and count > 0 then
            local point, relative, horizontal, vertical, axis, anchor = Placement(db)
            local perRow = math.max(1, db.perRow)
            local height, top, bottom = Shape(db)
            local factor = ns.Scaling:AuraFactor()
            local size = ns.WholePixels(fake, db.size * factor, 1)
            local iconHeight = ns.WholePixels(fake, db.size * factor * height, 1)
            local spacing = ns.WholePixels(fake, db.spacing)
            local step = size + spacing
            local lineStep = iconHeight + spacing
            local across = math.min(count, perRow)
            local lines = math.ceil(count / perRow)
            if axis == VERTICAL then
                across, lines = lines, across
            end
            fake:SetSize(across * step - spacing, lines * lineStep - spacing)
            ns.PlaceAt(fake, plate, anchor, relative, db.offsetX, db.offsetY)
            local samples = SAMPLE_ICONS[key]
            local _, onlyText = SpecLists(key)
            local chosen = SpellSet(onlyText)
            if chosen then
                local ids, own = {}, {}
                for id in pairs(chosen) do
                    ids[#ids + 1] = id
                end
                table.sort(ids)
                for _, id in ipairs(ids) do
                    local texture = C_Spell.GetSpellTexture(id)
                    if texture then
                        own[#own + 1] = texture
                    end
                end
                if #own > 0 then
                    samples = own
                end
            elseif key == "mine" or key == "cc" then
                local class = CLASS_SAMPLES[UnitClassBase("player")]
                local own = KnownIcons(class and class[key])
                if #own > 0 then
                    samples = own
                end
            end
            for i, icon in ipairs(fake.icons) do
                if i <= count then
                    local column = (i - 1) % perRow
                    local row = math.floor((i - 1) / perRow)
                    if axis == VERTICAL then
                        column, row = row, column
                    end
                    ns.SizeIcon(icon, size, iconHeight)
                    icon.texture:SetTexCoord(0.08, 0.92, top, bottom)
                    icon:ClearAllPoints()
                    icon:SetPoint(point, fake, point, column * step * horizontal, row * lineStep * vertical)
                    if others and i == count then
                        icon.texture:SetTexture(OTHERS_SAMPLE)
                    else
                        icon.texture:SetTexture(samples[(i - 1) % #samples + 1])
                    end
                    ns.SetIconBorder(icon, db.borderSize or 1, db.borderColor or BLACK)
                    local dispel = SAMPLE_BORDER[key]
                    icon.dispel:Layout(db.borderSize or 1)
                    if dispel then
                        icon.dispel:SetColor(dispel[1], dispel[2], dispel[3], dispel[4])
                    end
                    icon.dispel:SetShown(db.dispelBorder and dispel ~= nil)
                    ns.ApplyFont(icon.timer, config.font, db.timerSize, config.outline)
                    ns.ApplyFont(icon.stacks, config.font, db.stackSize, config.outline)
                    ns.ApplyShadow(icon.timer, config.shadow)
                    ns.ApplyShadow(icon.stacks, config.shadow)
                    PlaceText(icon.timer, icon, db.timerPosition)
                    PlaceText(icon.stacks, icon, db.stackPosition)
                    icon.timer:SetText(tostring(4 + i * 3))
                    icon.timer:SetShown(db.showTimer)
                    icon.stacks:SetText(i == 2 and "3" or "")
                    icon.stacks:SetShown(db.showStacks)
                    icon:Show()
                else
                    icon:Hide()
                end
            end
        end
    end
end

local specWatcher = CreateFrame("Frame")
specWatcher:RegisterUnitEvent("PLAYER_SPECIALIZATION_CHANGED", "player")
specWatcher:SetScript("OnEvent", function()
    if ns.disabled then return end
    if configs.enemy then
        ns.Driver:RequestRestyle(true)
    end
end)

local dispelWatcher = CreateFrame("Frame")
dispelWatcher:RegisterEvent("PLAYER_LOGIN")
dispelWatcher:RegisterEvent("SPELLS_CHANGED")
dispelWatcher:RegisterUnitEvent("UNIT_PET", "player")
dispelWatcher:SetScript("OnEvent", function()
    if ns.disabled then return end
    if DetectDispels() and configs.enemy then
        ns.Driver:RequestRestyle(true)
    end
end)

ns.Driver:RegisterElement(Auras)
