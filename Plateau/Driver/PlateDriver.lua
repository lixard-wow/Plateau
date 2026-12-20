local _, ns = ...

local CreateFrame = CreateFrame
local GetNamePlateForUnit = C_NamePlate.GetNamePlateForUnit
local UnitCanAttack = UnitCanAttack
local UnitIsPlayer = UnitIsPlayer
local UnitIsUnit = UnitIsUnit
local UnitPlayerControlled = UnitPlayerControlled
local issecretvalue = issecretvalue

local OVERLAY_LEVEL = 20

local SIMPLIFIED_CVAR = "nameplateSimplifiedTypes"
local SIMPLIFIED_SIZE = 0.6
local SIMPLIFIED_HIDE = { auras = true, healthText = true, name = true }
local SIMPLIFIED_HIDE_TARGET = { auras = true }
local simplifyPlayers, simplifyNpcs = false, false

local Driver = CreateFrame("Frame")
ns.Driver = Driver

local function AddOverlay(plate)
    local overlay = CreateFrame("Frame", nil, plate)
    overlay:SetAllPoints()
    overlay:SetFrameLevel(plate:GetFrameLevel() + OVERLAY_LEVEL)
    plate.overlay = overlay
    local stackRegion = CreateFrame("Frame", nil, plate.base or plate)
    local fill = stackRegion:CreateTexture()
    fill:SetColorTexture(0, 0, 0, 0)
    fill:SetAllPoints()
    stackRegion.fill = fill
    plate.stackRegion = stackRegion

    local click = CreateFrame("Frame", nil, plate)
    click:SetFrameLevel(overlay:GetFrameLevel() + 30)
    local reach = CreateFrame("StatusBar", nil, click)
    reach:SetAllPoints()
    reach:SetOrientation("VERTICAL")
    reach:SetReverseFill(true)
    reach:SetStatusBarTexture("Interface\\Buttons\\WHITE8X8")
    reach:SetStatusBarColor(0, 0, 0, 0)
    reach:SetMinMaxValues(0, 1)
    reach:SetValue(1)
    click.reach = reach
    click.edge = reach:GetStatusBarTexture()
    local shown = CreateFrame("Frame", nil, click)
    shown:SetPoint("TOPLEFT", click, "TOPLEFT")
    shown:SetPoint("BOTTOMRIGHT", click.edge, "BOTTOMRIGHT")
    click.fill = shown:CreateTexture(nil, "BACKGROUND")
    click.fill:SetAllPoints()
    click.fill:SetColorTexture(0.27, 0.82, 0.76, 0.18)
    click.fill:Hide()
    click.border = ns.CreateBorder(shown, shown, "OVERLAY")
    click.border:Hide()
    plate.clickArea = click
    plate.state = "enemy"
end

local elements = {}
local emphasisElements = {}
local mouseoverElements = {}
local mouseoverPlate
local configuredElements = {}
local platesByBase = {}
local platesByUnit = {}
local targetPlate, focusPlate
local dimAlpha = 1
local views
local plateOffsetY = 0
local previews = {}
local restyleListeners = {}
local styleOf = {}
local sampleLooks = {}
local sampleStale = {}
local registered = {}
local unitEvents = {}
local globalEvents = {}
local eventsDirty = true
local styleVersion = 0
local gates = {}
local showClickPreview = false
local showWorldClickAreas = false

local function UpdateClickArea(plate)
    local visible = plate.preview ~= nil and showClickPreview or plate.preview == nil and plate.active == true and showWorldClickAreas
    plate.clickArea.fill:SetShown(visible)
    plate.clickArea.border:SetShown(visible)
end

local hitTestPending = false
local clickThroughFriendly = false
local applyingHit = false
local hitHooked = setmetatable({}, { __mode = "k" })

local function GameHitChanged(base)
    if applyingHit then return end
    local plate = platesByBase[base]
    ns.Debug("hit test replaced", plate and plate.unit, (debugstack(3, 2, 0):gsub("Interface/AddOns/", ""):gsub("\n", " | ")))
end

local function WatchHit(base)
    if hitHooked[base] or not base.SetHitTestPoints then return end
    hitHooked[base] = true
    hooksecurefunc(base, "SetHitTestPoints", GameHitChanged)
    if base.ClearAllHitTestPoints then
        hooksecurefunc(base, "ClearAllHitTestPoints", GameHitChanged)
    end
end

local function ApplyHitTest(plate)
    local base = plate.base
    if not base or not base.CanChangeHitTestPoints then return end
    if base:CanChangeHitTestPoints() then
        applyingHit = true
        if clickThroughFriendly and plate.isFriendly and base.ClearAllHitTestPoints then
            base:ClearAllHitTestPoints()
            ns.Debug("hit test cleared", plate.unit)
        else
            local click = plate.clickArea
            click.hitPoints = click.hitPoints or {
                { point = "TOPLEFT", relativeTo = click, relativePoint = "TOPLEFT", offsetX = 0, offsetY = 0 },
                { point = "BOTTOMRIGHT", relativeTo = click.edge, relativePoint = "BOTTOMRIGHT", offsetX = 0, offsetY = 0 },
            }
            base:SetHitTestPoints(click.hitPoints)
            ns.Debug("hit test set", plate.unit)
        end
        applyingHit = false
        plate.clickArea.changed = false
    else
        hitTestPending = true
        ns.Debug("hit test waits for combat end", plate.unit)
    end
end

local NO_EVENTS = {}

local function Runs(element, plate)
    local key = element.key
    return plate.built[element] and element.enabledIn[plate.state] and (element.nameOnly or not plate.nameOnly)
        and not (plate.hidden and plate.hidden[key]) and not (plate.simplifiedHidden and plate.simplifiedHidden[key])
end
ns.Runs = Runs

local PET_TOKENS = { "pet", "partypet1", "partypet2", "partypet3", "partypet4" }

local function IsPartyPet(unit)
    for i = 1, #PET_TOKENS do
        local same = UnitIsUnit(unit, PET_TOKENS[i])
        if not issecretvalue(same) and same then
            return true
        end
    end
    local owned = UnitPlayerControlled(unit)
    return not issecretvalue(owned) and owned == true
end

local function IsMinion(unit)
    return not UnitIsPlayer(unit) and not ns.UnitColors:IsCompanion(unit) and IsPartyPet(unit)
end

local function IsSelf(unit)
    local same = UnitIsUnit(unit, "player")
    if not issecretvalue(same) then return same == true end
    local own = GetNamePlateForUnit("player")
    return own ~= nil and own == GetNamePlateForUnit(unit)
end

local function Claimable(unit)
    local dead = UnitIsDead(unit)
    if not issecretvalue(dead) and dead then
        return false, true
    end
    if UnitCanAttack("player", unit) then
        return true
    end
    local friendly = views and views.enemy.friendly
    if not friendly or not friendly.enabled then
        return false
    end
    if IsSelf(unit) then
        return false
    end
    if UnitIsPlayer(unit) then
        return friendly.players
    end
    local friend = UnitIsFriend("player", unit)
    if not issecretvalue(friend) and not friend then
        return false
    end
    if IsMinion(unit) then
        if not friendly.minions then
            return false, true
        end
        return friendly.players or friendly.npcs
    end
    local owned = UnitPlayerControlled(unit)
    if not issecretvalue(owned) and owned then
        return friendly.players or friendly.npcs
    end
    return friendly.npcs
end

local hider = CreateFrame("Frame")
hider:Hide()

local StockEvents = ns.StockEvents

local function CastBarOf(unitFrame)
    return unitFrame.castBar or (unitFrame.CastBarsContainer and unitFrame.CastBarsContainer.castBar)
end

local function RestoreBlizzardPlate(base)
    local unitFrame = base.UnitFrame
    if not (unitFrame and unitFrame.plateauStripped) then return end
    unitFrame.plateauStripped = nil
    unitFrame:SetParent(base)
    StockEvents.Replay(unitFrame, unitFrame.plateauEvents, StockEvents.FALLBACK)
    unitFrame.plateauEvents = nil
    local castBar = CastBarOf(unitFrame)
    if castBar then
        StockEvents.Replay(castBar, castBar.plateauEvents)
        castBar.plateauEvents = nil
    end
end

local function HideBlizzardPlate(base)
    local unitFrame = base.UnitFrame
    if not unitFrame then return end

    local castBar = CastBarOf(unitFrame)
    if not unitFrame.plateauStripped then
        unitFrame.plateauEvents = StockEvents.Snapshot(unitFrame)
        if castBar then
            castBar.plateauEvents = StockEvents.Snapshot(castBar)
        end
    end
    unitFrame:SetParent(hider)
    unitFrame:UnregisterAllEvents()
    unitFrame.plateauStripped = true

    if castBar then
        castBar:UnregisterAllEvents()
    end
end

local function UpdateOnEvent(element, plate, _, unit)
    element:Update(plate, unit)
end

function Driver:RegisterElement(element)
    elements[#elements + 1] = element
    eventsDirty = true
    element.enabledIn = {}
    if element.Update then
        element.Enable = element.Enable or element.Update
        element.OnEvent = element.OnEvent or UpdateOnEvent
    end
    if element.UpdateEmphasis then
        emphasisElements[#emphasisElements + 1] = element
    end
    if element.SetMouseover then
        mouseoverElements[#mouseoverElements + 1] = element
    end
    if element.Configured then
        configuredElements[#configuredElements + 1] = element
    end
end

local AURA_GROUPS = { "mine", "cc", "purge", "important" }

local function AurasAbove(look)
    local auras = look.auras
    if not auras.enabled then return 0 end
    local top = 0
    for i = 1, #AURA_GROUPS do
        local group = auras[AURA_GROUPS[i]]
        if group and group.enabled and group.side == "TOP" then
            local rows = math.ceil(group.maxIcons / math.max(group.perRow, 1))
            local extent = group.offsetY + rows * group.size + (rows - 1) * group.spacing
            if extent > top then
                top = extent
            end
        end
    end
    return top
end

local function StackSpace(look, space)
    local above, below = 0, 0
    if space ~= "bar" and space ~= "barcast" and look.name.enabled then
        if look.name.position == "TOP" then
            above = look.name.size + look.name.gap
        elseif look.name.position == "BOTTOM" then
            below = look.name.size + look.name.gap
        end
    end
    if space == "cast" or space == "barcast" or space == "all" then
        local cast = look.castbar
        local height = (cast.height and cast.height > 0) and cast.height or look.plate.height
        below = below + height + ns.CastbarGap(look) + cast.borderSize * 2
    end
    if space == "all" then
        above = math.max(above, AurasAbove(look))
    end
    return above, below
end

local function SizePlate(plate, look)
    local simplified = plate.simplifiedSize or 1
    local width, height = look.plate.width * (plate.idleW or 1) * simplified, look.plate.height * (plate.idleH or 1) * simplified
    plate.rawWidth, plate.rawHeight = width, height
    ns.SnapPlateSize(plate)
    local size = views.enemy.plate
    local above, below = StackSpace(look, size.stackSpace)
    local padX, padY = size.stackX, size.stackY
    local stackRegion = plate.stackRegion
    local stackWidth = math.max(4, width + padX * 2)
    local stackHeight = math.max(4, height + above + below + padY * 2)
    local bottom = -height / 2 - below - padY + size.stackOffsetY
    width = stackWidth
    if stackRegion.width ~= width or stackRegion.height ~= stackHeight or stackRegion.base ~= bottom then
        stackRegion.width, stackRegion.height, stackRegion.base = width, stackHeight, bottom
        stackRegion:ClearAllPoints()
        stackRegion:SetSize(width, stackHeight)
        stackRegion:SetPoint("BOTTOMLEFT", stackRegion:GetParent(), "CENTER", -width / 2, bottom)
    end
end

local function DisableElement(element, plate)
    if plate.built[element] then
        element:Disable(plate)
    end
end

local AddHandlers

local function Build(plate, element)
    element:Create(plate)
    AddHandlers(plate, element, element.events)
    AddHandlers(plate, element, element.globalEvents)
    plate.built[element] = true
end

local function BuildMissing(plate)
    for i = 1, #elements do
        local element = elements[i]
        if element.enabled ~= false and not plate.built[element] then
            Build(plate, element)
        end
    end
end

local function UpdateReach(plate)
    local click = plate.clickArea
    local casting = plate.casting == true and plate.preview == nil
    click.reach:SetValue(casting and 1 or 1 - (click.castShare or 0))
end

local function NameReach(size, look)
    if not size.clickName or not look.name.enabled then return 0, 0 end
    local reach = look.name.size + look.name.gap
    if look.name.position == "TOP" then return reach, 0 end
    if look.name.position == "BOTTOM" then return 0, reach end
    return 0, 0
end

local function PlaceClick(plate)
    local click, size, look = plate.clickArea, views.enemy.plate, views[plate.state]
    local shift = size.clickOffsetY
    local above, below = 0, 0
    if plate.nameOnly then
        shift = shift + (views.enemy.friendly.nameOffsetY or 0)
    else
        above, below = NameReach(size, look)
    end
    local cast = look.castbar
    local castHeight = (cast.height and cast.height > 0) and cast.height or look.plate.height
    local extra = size.clickCastBar and (castHeight + ns.CastbarGap(look) + cast.borderSize * 2) or 0
    local total = (plate:GetHeight() or look.plate.height) + size.clickY * 2 + extra + above + below
    click.castShare = (size.clickCastBar and size.clickCastOnly and total > 0) and math.min(0.9, extra / total) or 0
    UpdateReach(plate)
    if click.x == size.clickX and click.y == size.clickY and click.shift == shift and click.extra == extra
        and click.above == above and click.below == below then return false end
    if InCombatLockdown() and click.IsAnchoringRestricted and click:IsAnchoringRestricted() then
        hitTestPending = true
        return false
    end
    click.x, click.y, click.shift, click.extra, click.above, click.below = size.clickX, size.clickY, shift, extra, above, below
    click.changed = true
    click:ClearAllPoints()
    click:SetPoint("TOPLEFT", plate, "TOPLEFT", -size.clickX, size.clickY + shift + above)
    click:SetPoint("BOTTOMRIGHT", plate, "BOTTOMRIGHT", size.clickX, -size.clickY + shift - extra - below)
    return true
end

function Driver:ClickReach()
    if not views then return 0, 0, 0 end
    local size, look = views.enemy.plate, views.enemy
    local cast = look.castbar
    local castHeight = (cast.height and cast.height > 0) and cast.height or look.plate.height
    local extra = size.clickCastBar and (castHeight + ns.CastbarGap(look) + cast.borderSize * 2) or 0
    local half = look.plate.height / 2 + size.clickY
    local shift = size.clickOffsetY + plateOffsetY
    local above, below = NameReach(size, look)
    return look.plate.width / 2 + size.clickX, half + shift + above, half - shift + extra + below
end

function Driver:CastChanged(plate)
    local size = views.enemy.plate
    if not plate.active or not (size.clickCastBar and size.clickCastOnly) then return end
    UpdateReach(plate)
end

local function BeginPixel(plate)
    local wasPixel, wasPlate = ns.pixelBorders, ns.pixelPlate
    if ns.pixelPerfect then
        ns.pixelBorders, ns.pixelPlate = true, plate
    end
    return wasPixel, wasPlate
end

local function EndPixel(wasPixel, wasPlate)
    ns.pixelBorders, ns.pixelPlate = wasPixel, wasPlate
end

local function StylePlate(plate)
    BuildMissing(plate)
    local look = views[plate.state]
    plate.styledAs = styleOf[plate.state]
    plate.styleVersion = styleVersion
    plate.nameOnly = plate.state == "friendly" and views.enemy.friendly.nameOnly == true
    SizePlate(plate, look)
    local click = plate.clickArea
    PlaceClick(plate)
    click.border:Layout(1)
    click.border:SetColor(0.27, 0.82, 0.76, 0.9)
    UpdateClickArea(plate)
    local wasPixel, wasPlate = BeginPixel(plate)
    for i = 1, #elements do
        local element = elements[i]
        if plate.built[element] and element.enabledIn[plate.state] then
            element:Style(plate, look[element.key])
        end
    end
    EndPixel(wasPixel, wasPlate)
    if ns.pixelPerfect then
        plate.pixelScale = plate:GetEffectiveScale()
    end
end

local function SyncElement(element, plate, unit)
    if Runs(element, plate) then
        element:Enable(plate, unit)
    else
        DisableElement(element, plate)
    end
end

local function EnableElements(plate, unit)
    for i = 1, #elements do
        SyncElement(elements[i], plate, unit)
    end
end

local function StateFor(plate)
    return plate.isFriendly and "friendly" or "enemy"
end

local UpdateSimplified

local function ApplyEmphasis(plate)
    if not plate then return end
    plate.isTarget = plate.active and plate == targetPlate
    plate.isFocus = plate.active and plate == focusPlate
    if not plate.active then return end
    plate.emphasized = true

    local state = StateFor(plate)
    if plate.state ~= state then
        plate.state = state
        if plate.styledAs ~= styleOf[state] or plate.styleVersion ~= styleVersion then
            StylePlate(plate)
        end
        EnableElements(plate, plate.unit)
        ns.Scaling:Apply(plate)
    end
    UpdateSimplified(plate)

    for i = 1, #emphasisElements do
        local element = emphasisElements[i]
        if Runs(element, plate) then
            element:UpdateEmphasis(plate)
        end
    end
    Driver:RefreshAlpha(plate)
end

function Driver:StyleNow(plate)
    StylePlate(plate)
end

function Driver:ResizeNow(plate)
    local look = views[plate.state]
    SizePlate(plate, look)
    local wasPixel, wasPlate = BeginPixel(plate)
    for i = 1, #elements do
        local element = elements[i]
        if element.sizeDependent and plate.built[element] and element.enabledIn[plate.state] then
            element:Style(plate, look[element.key])
        end
    end
    EndPixel(wasPixel, wasPlate)
end

local function ApplyHidden(plate, field, hide)
    local old = plate[field]
    plate[field] = hide
    local unit = plate.unit
    if not (plate.active and unit) then return end
    for i = 1, #elements do
        local element = elements[i]
        local key = element.key
        if ((old and old[key]) or false) ~= ((hide and hide[key]) or false) then
            SyncElement(element, plate, unit)
        end
    end
end

function Driver:SetHidden(plate, hide)
    ApplyHidden(plate, "hidden", hide)
end

function UpdateSimplified(plate)
    local simplified = plate.isFriendly and (plate.isPlayer and simplifyPlayers or not plate.isPlayer and simplifyNpcs)
    local size = simplified and SIMPLIFIED_SIZE or nil
    if plate.simplifiedSize ~= size then
        plate.simplifiedSize = size
        Driver:ResizeNow(plate)
    end
    local hide = simplified and (plate.isTarget and SIMPLIFIED_HIDE_TARGET or SIMPLIFIED_HIDE) or nil
    if plate.simplifiedHidden ~= hide then
        ApplyHidden(plate, "simplifiedHidden", hide)
    end
end

local dimCombatOnly, dimSkipFriendly, mouseoverFull = false, false, false
local gameFadeEnemy, gameFadeFriendly = true, true
local hideFriendlyCombat = false
local inCombat = false

local function Dims(plate)
    if dimSkipFriendly and plate.isFriendly then return false end
    if dimCombatOnly and not inCombat then return false end
    if mouseoverFull and plate.isMouseover then return false end
    return true
end

function Driver:RefreshAlpha(plate)
    local range = ((mouseoverFull and plate.isMouseover) or plate.casting == true) and 1 or (plate.rangeAlpha or 1)
    local alpha = range * (plate.idleAlpha or 1)
    if not plate.preview then
        if targetPlate and not plate.isTarget and Dims(plate) then
            alpha = alpha * dimAlpha
        end
        if hideFriendlyCombat and inCombat and plate.isFriendly then
            alpha = 0
        end
        local ignoreGame = not (plate.isFriendly and gameFadeFriendly or not plate.isFriendly and gameFadeEnemy)
        if plate.ignoresGameFade ~= ignoreGame and plate.SetIgnoreParentAlpha then
            plate.ignoresGameFade = ignoreGame
            plate:SetIgnoreParentAlpha(ignoreGame)
        end
    end
    if plate.appliedAlpha ~= alpha then
        plate.appliedAlpha = alpha
        plate:SetAlpha(alpha)
    end
end

function Driver:ForEachActive(callback)
    for _, plate in pairs(platesByUnit) do
        if plate.active then
            callback(plate)
        end
    end
end

local function FindPlate(unit)
    local base = GetNamePlateForUnit(unit)
    local plate = base and platesByBase[base]
    if plate and plate.active then
        return plate
    end
end

local function NotifyMouseover(plate, hovered)
    plate.isMouseover = hovered
    if not plate.active then return end
    ns.Scaling:Apply(plate)
    Driver:RefreshAlpha(plate)
    for i = 1, #mouseoverElements do
        local element = mouseoverElements[i]
        if Runs(element, plate) then
            element:SetMouseover(plate, hovered)
        end
    end
end

local mouseWatcher = CreateFrame("Frame")
mouseWatcher:Hide()

local function OverOwnFrames(plate)
    local foci = GetMouseFoci and GetMouseFoci()
    if type(foci) ~= "table" then return false end
    for _, focus in ipairs(foci) do
        local frame, depth = focus, 0
        while frame and depth < 8 do
            if frame.IsForbidden and frame:IsForbidden() then
                break
            end
            if frame == plate then
                return true
            end
            frame = frame.GetParent and frame:GetParent()
            depth = depth + 1
        end
    end
    return false
end

local HOVER_GRACE = 0.25
local hoverLostAt

local function SetMouseover(plate)
    if plate then
        hoverLostAt = nil
    end
    if plate == mouseoverPlate then return end
    if not plate and mouseoverPlate and mouseoverPlate.active then
        if OverOwnFrames(mouseoverPlate) then
            hoverLostAt = nil
            mouseWatcher:Show()
            return
        end
        local now = GetTime()
        hoverLostAt = hoverLostAt or now
        if now - hoverLostAt < HOVER_GRACE then
            mouseWatcher:Show()
            return
        end
    end
    hoverLostAt = nil
    if mouseoverPlate then
        NotifyMouseover(mouseoverPlate, false)
    end
    mouseoverPlate = plate
    if plate then
        NotifyMouseover(plate, true)
    end
    mouseWatcher:SetShown(plate ~= nil)
end

local cursorLeft = false
local CURSOR_NONE = Enum.WorldCursorAnchorType and Enum.WorldCursorAnchorType.None or 0

local function CurrentHover()
    if cursorLeft then return nil end
    return FindPlate("mouseover")
end

local function OnWorldCursor(anchorType)
    if issecretvalue(anchorType) then return end
    cursorLeft = anchorType == CURSOR_NONE
    if not cursorLeft then
        SetMouseover(FindPlate("mouseover"))
        return
    end
    hoverLostAt = nil
    if mouseoverPlate then
        NotifyMouseover(mouseoverPlate, false)
        mouseoverPlate = nil
    end
    mouseWatcher:Hide()
end

local sinceCheck = 0
mouseWatcher:SetScript("OnUpdate", function(_, elapsed)
    sinceCheck = sinceCheck + elapsed
    if sinceCheck < 0.1 and not hoverLostAt then return end
    sinceCheck = 0
    SetMouseover(CurrentHover())
end)

local function ApplyIfChanged(plate, oldTarget, oldFocus)
    if plate and ((plate == oldTarget) ~= (plate == targetPlate) or (plate == oldFocus) ~= (plate == focusPlate)) then
        ApplyEmphasis(plate)
    end
end

local function UpdateEmphasis()
    local oldTarget, oldFocus = targetPlate, focusPlate
    targetPlate, focusPlate = FindPlate("target"), FindPlate("focus")

    if dimAlpha < 1 and (oldTarget == nil) ~= (targetPlate == nil) then
        for _, plate in pairs(platesByUnit) do
            if plate.active and plate ~= oldTarget and plate ~= oldFocus and plate ~= targetPlate and plate ~= focusPlate then
                Driver:RefreshAlpha(plate)
            end
        end
    end

    ApplyIfChanged(oldTarget, oldTarget, oldFocus)
    if oldFocus ~= oldTarget then
        ApplyIfChanged(oldFocus, oldTarget, oldFocus)
    end
    if targetPlate ~= oldTarget and targetPlate ~= oldFocus then
        ApplyIfChanged(targetPlate, oldTarget, oldFocus)
    end
    if focusPlate ~= oldTarget and focusPlate ~= oldFocus and focusPlate ~= targetPlate then
        ApplyIfChanged(focusPlate, oldTarget, oldFocus)
    end
end

local function BuildEventLists()
    for k in pairs(registered) do
        registered[k] = nil
    end
    for i = #unitEvents, 1, -1 do
        unitEvents[i] = nil
    end
    for i = #globalEvents, 1, -1 do
        globalEvents[i] = nil
    end
    for i = 1, #elements do
        local element = elements[i]
        if element.enabled then
            local events, gated = element.events or NO_EVENTS, element.gatedEvents
            for j = 1, #events do
                local event = events[j]
                if not registered[event] and not (gated and gated[event] and not gates[gated[event]]) then
                    unitEvents[#unitEvents + 1] = event
                    registered[event] = true
                end
            end
            local own = element.globalEvents
            if own then
                for j = 1, #own do
                    local event = own[j]
                    if not registered[event] then
                        globalEvents[#globalEvents + 1] = event
                        registered[event] = true
                    end
                end
            end
        end
    end
    if not registered.UNIT_FACTION then
        unitEvents[#unitEvents + 1] = "UNIT_FACTION"
    end
    eventsDirty = false
end

local function Claim(plate, unit)
    local base = plate.base
    HideBlizzardPlate(base)
    if base.SetStackingBoundsFrame then
        base:SetStackingBoundsFrame(plate.stackRegion)
    end
    plate:UnregisterAllEvents()
    plate.active = true

    if eventsDirty then
        BuildEventLists()
    end
    for i = 1, #unitEvents do
        plate:RegisterUnitEvent(unitEvents[i], unit)
    end
    for i = 1, #globalEvents do
        plate:RegisterEvent(globalEvents[i])
    end
    plate.isPlayer = UnitIsPlayer(unit) == true
    plate.isFriendly = not UnitCanAttack("player", unit)
    ApplyHitTest(plate)
    plate.state = StateFor(plate)
    if plate.styledAs ~= styleOf[plate.state] or plate.styleVersion ~= styleVersion then
        StylePlate(plate)
    end
    EnableElements(plate, unit)
    ns.Scaling:Apply(plate)
    UpdateClickArea(plate)
    plate:Show()
    plate.emphasized = false
    UpdateEmphasis()
    if not plate.emphasized then
        ApplyEmphasis(plate)
    end
    ns.Fire("PLATE_ADDED", unit, plate)
end

local watched = {}

local function Watch(plate)
    plate.active = false
    plate:Hide()
    ns.Scaling:Reset(plate)
    plate.stackRegion:SetScale(1)
end

local OnUnitAdded, OnUnitRemoved

local function RecheckWatched()
    for unit in pairs(watched) do
        if Claimable(unit) then
            OnUnitAdded(unit)
        end
    end
end

local watcher = CreateFrame("Frame")
watcher:RegisterEvent("UNIT_FACTION")
watcher:RegisterEvent("UNIT_FLAGS")
watcher:RegisterEvent("UNIT_HEALTH")
watcher:SetScript("OnEvent", function(_, event, unit)
    if ns.disabled or not unit then return end
    local plate = platesByUnit[unit]
    if plate and plate.active then
        local dead = UnitIsDead(unit)
        if not issecretvalue(dead) and dead then
            OnUnitRemoved(unit)
            OnUnitAdded(unit)
        end
        return
    end
    if event ~= "UNIT_HEALTH" and watched[unit] and Claimable(unit) then
        OnUnitAdded(unit)
    end
end)

function AddHandlers(plate, element, events)
    if not events then return end
    for j = 1, #events do
        local event = events[j]
        local handlers = plate.handlers[event]
        if not handlers then
            handlers = {}
            plate.handlers[event] = handlers
        end
        handlers[#handlers + 1] = element
    end
end

local function OnPlateEvent(plate, event, ...)
    local unit = plate.unit
    if not plate.active then
        if Claimable(unit) then
            Claim(plate, unit)
        end
        return
    end

    if event == "UNIT_FACTION" then
        local isFriendly = not UnitCanAttack("player", unit)
        if isFriendly ~= plate.isFriendly then
            OnUnitRemoved(unit)
            OnUnitAdded(unit)
            return
        end
    end

    local handlers = plate.handlers[event]
    if handlers then
        for i = 1, #handlers do
            local element = handlers[i]
            if Runs(element, plate) then
                element:OnEvent(plate, event, unit, ...)
            end
        end
    end
end

local pools = { enemy = {}, friendly = {} }
local POOL_TARGET = { enemy = 24, friendly = 4 }
local POOL_BUFFER = { enemy = 8, friendly = 2 }
local built = { enemy = 0, friendly = 0 }

local function PoolSize(state)
    if state == "friendly" and not (views and views.enemy.friendly.enabled) then
        return 0, 0
    end
    return POOL_TARGET[state], POOL_BUFFER[state]
end

local function PoolWanted(state)
    local target, buffer = PoolSize(state)
    local want = built[state] < target and target or buffer
    return #pools[state] < want
end
local POOL_ORDER = { "enemy", "friendly" }
local BUILD_BUDGET_MS = 3
local WARM_DELAY = 2
local building
local stale = {}

local function StartBuild(state)
    built[state] = built[state] + 1
    local plate = CreateFrame("Frame", nil, hider)
    plate:Hide()
    plate.handlers = {}
    plate.built = {}
    AddOverlay(plate)
    plate.state = state
    return { plate = plate, state = state, index = 1 }
end

local function RunBuild(job, deadline)
    local plate = job.plate
    while job.index <= #elements do
        local element = elements[job.index]
        if element.enabled ~= false then
            Build(plate, element)
        end
        job.index = job.index + 1
        if deadline and debugprofilestop() > deadline then
            return false
        end
    end
    if not job.wired then
        job.wired = true
        plate:SetScript("OnEvent", OnPlateEvent)
        if deadline and debugprofilestop() > deadline then
            return false
        end
    end
    StylePlate(plate)
    ns.RoundLayout(plate)
    return true
end

local function BuildPlate(state)
    local job = StartBuild(state)
    RunBuild(job)
    return job.plate
end

local showStackBoxes = false

local function ApplyStackBox(plate)
    local region = plate.stackRegion
    if showStackBoxes then
        region.fill:SetColorTexture(1, 0.55, 0.1, 0.22)
        if not region.border then
            region.border = ns.CreateBorder(region, region, "OVERLAY")
            region.border:Layout(1)
            region.border:SetColor(1, 0.55, 0.1, 0.9)
        end
        region.border:SetShown(true)
    else
        region.fill:SetColorTexture(0, 0, 0, 0)
        if region.border then
            region.border:SetShown(false)
        end
    end
end

function Driver:SetStackBoxes(on)
    showStackBoxes = on == true
    for _, plate in pairs(platesByBase) do
        ApplyStackBox(plate)
    end
end

local function AnchorPlate(plate, base)
    plate:ClearAllPoints()
    plate:SetPoint("CENTER", base, "CENTER", 0, plateOffsetY)
end

local SETTLE_FRAMES = 5
local settling = {}
local settler = CreateFrame("Frame")
settler:Hide()
settler:SetScript("OnUpdate", function(self)
    local any = false
    for plate, frames in pairs(settling) do
        if plate.active then
            ns.RepixelPlate(plate)
        end
        if frames <= 1 or not plate.active then
            settling[plate] = nil
        else
            settling[plate] = frames - 1
            any = true
        end
    end
    if not any then
        self:Hide()
    end
end)

local function SyncHiderScale()
    local scale = UIParent:GetEffectiveScale()
    if issecretvalue(scale) or not scale or scale < 0.2 then return end
    if hider.matched ~= scale then
        hider.matched = scale
        hider:SetScale(scale)
    end
    if not ns.RepixelPlate then return end
    for _, list in pairs(pools) do
        for i = 1, #list do
            ns.RepixelPlate(list[i])
        end
    end
    for _, plate in pairs(platesByBase) do
        ns.RepixelPlate(plate)
        if plate.active then
            settling[plate] = SETTLE_FRAMES
            settler:Show()
        end
    end
end
SyncHiderScale()
local scaleWatcher = CreateFrame("Frame")
scaleWatcher:RegisterEvent("PLAYER_ENTERING_WORLD")
scaleWatcher:RegisterEvent("UI_SCALE_CHANGED")
scaleWatcher:RegisterEvent("DISPLAY_SIZE_CHANGED")
scaleWatcher:SetScript("OnEvent", SyncHiderScale)

local function AssignBase(plate, base)
    plate:SetParent(base)
    AnchorPlate(plate, base)
    plate.base = base
    WatchHit(base)
    ns.Scaling:Attach(plate)
    if ns.RepixelPlate and not plate.preview then
        ns.RepixelPlate(plate)
        settling[plate] = SETTLE_FRAMES
        settler:Show()
    end
    local stackRegion = plate.stackRegion
    stackRegion:SetParent(base)
    if stackRegion.width then
        stackRegion:ClearAllPoints()
        stackRegion:SetPoint("BOTTOMLEFT", base, "CENTER", -stackRegion.width / 2, stackRegion.base)
    end
    platesByBase[base] = plate
    ApplyStackBox(plate)
end

local function CreatePlate(base, unit)
    local preferred = (unit and not UnitCanAttack("player", unit)) and "friendly" or "enemy"
    local fallback = preferred == "enemy" and "friendly" or "enemy"
    local plate = table.remove(pools[preferred]) or table.remove(pools[fallback]) or BuildPlate(preferred)
    AssignBase(plate, base)
    return plate
end

local poolWarmer = CreateFrame("Frame")
poolWarmer:Hide()
poolWarmer:SetScript("OnUpdate", function(self)
    if InCombatLockdown() then return end
    local started = debugprofilestop()
    local plate = next(stale)
    while plate do
        stale[plate] = nil
        if not plate.active and plate.styleVersion ~= styleVersion then
            StylePlate(plate)
            ns.RoundLayout(plate)
        end
        if debugprofilestop() > started + BUILD_BUDGET_MS then
            return
        end
        plate = next(stale)
    end
    if not building then
        for _, state in ipairs(POOL_ORDER) do
            if PoolWanted(state) then
                building = StartBuild(state)
                break
            end
        end
        if not building then
            for i = 1, #elements do
                local element = elements[i]
                if element.WarmStep and element.enabled and element:WarmStep(started + BUILD_BUDGET_MS) then
                    return
                end
            end
            self:Hide()
            return
        end
    end
    if RunBuild(building, started + BUILD_BUDGET_MS) then
        local list = pools[building.state]
        list[#list + 1] = building.plate
        building = nil
    end
end)
poolWarmer:RegisterEvent("PLAYER_ENTERING_WORLD")
poolWarmer:SetScript("OnEvent", function(self)
    if ns.disabled then return end
    C_Timer.After(WARM_DELAY, function()
        self:Show()
    end)
end)

local function SpareStyledFor(state)
    local list = pools[state]
    for i = #list, 1, -1 do
        local spare = list[i]
        if spare.styledAs == styleOf[state] and spare.styleVersion == styleVersion then
            return table.remove(list, i)
        end
    end
end

local function SwapToStyled(plate, base, state)
    if plate.styledAs == styleOf[state] and plate.styleVersion == styleVersion then
        return plate
    end
    local spare = SpareStyledFor(state)
    if not spare then
        return plate
    end
    ns.Scaling:Reset(plate)
    platesByBase[base] = nil
    plate.base = nil
    plate:Hide()
    plate:SetParent(hider)
    plate:ClearAllPoints()
    plate.stackRegion:SetParent(plate)
    if plate.styleVersion ~= styleVersion then
        stale[plate] = true
        poolWarmer:Show()
    end
    local list = pools[plate.state]
    list[#list + 1] = plate
    AssignBase(spare, base)
    return spare
end

function OnUnitAdded(unit)
    local base = GetNamePlateForUnit(unit)
    if not base then return end

    local claimable, hiddenMinion = Claimable(unit)
    local plate = platesByBase[base]
    if claimable then
        watched[unit] = nil
        if not plate then
            plate = CreatePlate(base, unit)
            if not InCombatLockdown() then
                poolWarmer:Show()
            end
        else
            plate = SwapToStyled(plate, base, UnitCanAttack("player", unit) and "enemy" or "friendly")
        end
        plate.unit = unit
        platesByUnit[unit] = plate
        Claim(plate, unit)
        return
    end

    watched[unit] = true
    if plate then
        plate.unit = unit
        platesByUnit[unit] = plate
        Watch(plate)
    end
    if hiddenMinion then
        HideBlizzardPlate(base)
    else
        RestoreBlizzardPlate(base)
    end
end

function OnUnitRemoved(unit)
    watched[unit] = nil
    local plate = platesByUnit[unit]
    if not plate then return end
    platesByUnit[unit] = nil

    plate:UnregisterAllEvents()
    plate.active = false
    plate.isTarget, plate.isFocus, plate.isPlayer, plate.isFriendly = false, false, false, false
    for i = 1, #elements do
        DisableElement(elements[i], plate)
    end
    if plate.simplifiedSize then
        plate.styledAs = nil
    end
    plate.simplifiedSize, plate.simplifiedHidden = nil, nil
    plate.unit = nil
    plate.clickArea.fill:Hide()
    plate.clickArea.border:Hide()
    plate:SetAlpha(1)
    plate.appliedAlpha = 1
    ns.Scaling:Reset(plate)
    plate:Hide()

    if plate == targetPlate or plate == focusPlate then
        UpdateEmphasis()
    end
    if plate == mouseoverPlate then
        SetMouseover(nil)
    end
    plate.isMouseover = false
    ns.Fire("PLATE_REMOVED", unit, plate)
end

local function RenderPreview(plate)
    local state = plate.preview
    plate.isTarget, plate.isFocus, plate.isFriendly = state.isTarget, state.isFocus, state.isFriendly
    for i = 1, #elements do
        local element = elements[i]
        if Runs(element, plate) and element.Preview then
            element:Preview(plate, state)
        else
            DisableElement(element, plate)
        end
    end
    local range = ns.DB.views[plate.state].range
    plate.rangeAlpha = state.outOfRange and range and range.alpha or nil
    Driver:RefreshAlpha(plate)
    plate:Show()
end

local ConfigureState

local function DrawPreview(plate)
    local wasPixel, wasPlate = BeginPixel(plate)
    local state = plate.state
    if sampleStale[state] and sampleLooks[state] then
        sampleStale[state] = nil
        ConfigureState(state, sampleLooks[state])
    end
    StylePlate(plate)
    RenderPreview(plate)
    ns.RoundLayout(plate)
    EndPixel(wasPixel, wasPlate)
end

function Driver:CreatePreview(parent, state, sample)
    local plate = CreateFrame("Frame", nil, parent)
    plate.handlers = {}
    plate.built = {}
    plate.preview = state
    plate.sample = sample
    AddOverlay(plate)
    plate.state = sample or StateFor(state)
    for i = 1, #elements do
        elements[i]:Create(plate)
        plate.built[elements[i]] = true
    end
    previews[#previews + 1] = plate
    DrawPreview(plate)
    return plate
end

function Driver:RefreshDirtyPreviews()
    for i = 1, #previews do
        local plate = previews[i]
        if plate.previewDirty and plate:IsVisible() then
            plate.previewDirty = false
            DrawPreview(plate)
        end
    end
end

function Driver:SetPreviewState(plate, state)
    plate.preview = state
    plate.state = plate.sample or StateFor(state)
    DrawPreview(plate)
end

function ConfigureState(state, look)
    ns.UnitColors:Configure(look.colors, state)
    for i = 1, #elements do
        local element = elements[i]
        local config = look[element.key]
        element.enabledIn[state] = config.enabled ~= false
        if element.Configure then
            element:Configure(config, state)
        end
    end
end

function Driver:SetSampleLook(name, look)
    sampleLooks[name] = look
    sampleStale[name] = nil
    if views then
        views[name] = look
        ConfigureState(name, look)
    end
end

function Driver:OnRestyle(callback)
    restyleListeners[#restyleListeners + 1] = callback
end

local restyleQueue = CreateFrame("Frame")
restyleQueue:Hide()
restyleQueue:SetScript("OnUpdate", function(self)
    self:Hide()
    Driver:Restyle()
end)

local restyleAfterCombat = false

function Driver:WaitingForCombat()
    return restyleAfterCombat, hitTestPending
end

function Driver:RequestRestyle(background)
    if background and InCombatLockdown() then
        restyleAfterCombat = true
        return
    end
    restyleQueue:Show()
end

local function RestyleActive(plate)
    StylePlate(plate)
    ns.RoundLayout(plate)
end

function Driver:Restyle()
    restyleQueue:Hide()
    views = ns.DB.views
    dimAlpha = views.enemy.target.dimOthers
    ns.pixelPerfect = views.enemy.plate.pixelPerfect ~= false
    dimCombatOnly = views.enemy.target.dimCombatOnly == true
    local offsetY = views.enemy.plate.offsetY or 0
    local offsetMoved = offsetY ~= plateOffsetY
    if offsetMoved then
        plateOffsetY = offsetY
        for base, plate in pairs(platesByBase) do
            AnchorPlate(plate, base)
        end
    end
    hideFriendlyCombat = views.enemy.friendly.hideInCombat == true
    inCombat = InCombatLockdown() == true
    dimSkipFriendly = views.enemy.target.dimSkipFriendly == true
    mouseoverFull = views.enemy.range.mouseoverFull == true
    local gameFade = views.enemy.range.gameFade or "both"
    gameFadeEnemy = gameFade ~= "friendly"
    gameFadeFriendly = gameFade ~= "enemy"
    local clickThrough = views.enemy.plate.clickThroughFriendly == true
    local hitTestChanged = clickThrough ~= clickThroughFriendly or offsetMoved
    clickThroughFriendly = clickThrough
    local types = Enum.NamePlateSimplifiedType
    local hasSimplified = types ~= nil and C_CVar.GetCVar(SIMPLIFIED_CVAR) ~= nil
    simplifyPlayers = hasSimplified and types.FriendlyPlayer ~= nil and C_CVar.GetCVarBitfield(SIMPLIFIED_CVAR, types.FriendlyPlayer) == true
    simplifyNpcs = hasSimplified and types.FriendlyNpc ~= nil and C_CVar.GetCVarBitfield(SIMPLIFIED_CVAR, types.FriendlyNpc) == true
    local toggled = false

    local threat = false
    for _, state in ipairs(ns.STATES) do
        local look = views[state]
        threat = threat or look.colors.threat == true
        local distinct = state == "enemy" or (state == "friendly" and (views.enemy.friendly.nameOnly == true or views.enemy.friendly.raidMarker.own == true))
        styleOf[state] = distinct and state or "enemy"
        ConfigureState(state, look)
    end
    for name, sampleLook in pairs(sampleLooks) do
        views[name] = sampleLook
        sampleStale[name] = true
    end

    for i = 1, #elements do
        local element = elements[i]
        local enabled = false
        for _, state in ipairs(ns.STATES) do
            enabled = enabled or element.enabledIn[state]
        end
        if element.enabled ~= enabled then
            toggled = true
        end
        element.enabled = enabled
    end
    if gates.threat ~= threat then
        gates.threat = threat
        toggled = true
    end
    eventsDirty = true
    for i = 1, #configuredElements do
        configuredElements[i]:Configured()
    end

    styleVersion = styleVersion + 1
    Driver:ForEachActive(RestyleActive)
    for _, plate in pairs(platesByBase) do
        if not plate.active then
            stale[plate] = true
        end
    end
    for _, list in pairs(pools) do
        for i = 1, #list do
            stale[list[i]] = true
        end
    end
    if next(stale) then
        poolWarmer:Show()
    end
    local dropped
    for unit, plate in pairs(platesByUnit) do
        if plate.active and not Claimable(unit) then
            dropped = dropped or {}
            dropped[#dropped + 1] = unit
        elseif plate.active then
            if plate.clickArea.changed or hitTestChanged then
                ApplyHitTest(plate)
            end
            if toggled then
                Claim(plate, unit)
            else
                EnableElements(plate, unit)
                ns.Scaling:Apply(plate)
                ApplyEmphasis(plate)
            end
        elseif Claimable(unit) then
            watched[unit] = nil
            Claim(plate, unit)
        end
    end
    if dropped then
        for i = 1, #dropped do
            OnUnitRemoved(dropped[i])
            OnUnitAdded(dropped[i])
        end
    end
    RecheckWatched()

    for i = 1, #previews do
        local plate = previews[i]
        if plate:IsVisible() then
            DrawPreview(plate)
        else
            plate.previewDirty = true
        end
    end
    for i = 1, #restyleListeners do
        restyleListeners[i]()
    end
end

function Driver:SetClickAreas(preview, world)
    showClickPreview = preview == true
    showWorldClickAreas = world == true
    for i = 1, #previews do
        UpdateClickArea(previews[i])
    end
    for _, plate in pairs(platesByUnit) do
        UpdateClickArea(plate)
    end
end

function Driver:GetPlate(unit)
    local plate = platesByUnit[unit]
    if plate and plate.active then
        return plate
    end
    return FindPlate(unit)
end

function Driver:CountActive()
    local total, claimed = 0, 0
    for _, plate in pairs(platesByUnit) do
        if plate.active then
            total = total + 1
            claimed = claimed + 1
        end
    end
    for _ in pairs(watched) do
        total = total + 1
    end
    return total, claimed
end

function Driver:WarmPools()
    poolWarmer:Show()
end

Driver:RegisterEvent("NAME_PLATE_UNIT_ADDED")
Driver:RegisterEvent("NAME_PLATE_UNIT_REMOVED")
Driver:RegisterEvent("PLAYER_TARGET_CHANGED")
Driver:RegisterEvent("PLAYER_FOCUS_CHANGED")
Driver:RegisterEvent("UPDATE_MOUSEOVER_UNIT")
if C_EventUtils and C_EventUtils.IsEventValid and C_EventUtils.IsEventValid("WORLD_CURSOR_TOOLTIP_UPDATE") then
    Driver:RegisterEvent("WORLD_CURSOR_TOOLTIP_UPDATE")
end
Driver:RegisterEvent("PLAYER_REGEN_ENABLED")
Driver:RegisterEvent("PLAYER_REGEN_DISABLED")
Driver:RegisterEvent("CVAR_UPDATE")
Driver:RegisterEvent("ENCOUNTER_START")
Driver:RegisterEvent("INSTANCE_ENCOUNTER_ENGAGE_UNIT")
local function RefreshAlphaOf(plate)
    Driver:RefreshAlpha(plate)
end

local function RehitActive(plate)
    PlaceClick(plate)
    ApplyHitTest(plate)
end

local function CombatChanged(entering)
    inCombat = entering
    if not inCombat then
        poolWarmer:Show()
    end
    if (dimCombatOnly and targetPlate) or hideFriendlyCombat then
        Driver:ForEachActive(RefreshAlphaOf)
    end
end

local events = {
    PLAYER_REGEN_ENABLED = function()
        if restyleAfterCombat then
            restyleAfterCombat = false
            restyleQueue:Show()
        end
        CombatChanged(false)
        if hitTestPending then
            hitTestPending = false
            Driver:ForEachActive(RehitActive)
        end
    end,
    PLAYER_REGEN_DISABLED = function()
        CombatChanged(true)
        RecheckWatched()
    end,
    ENCOUNTER_START = RecheckWatched,
    INSTANCE_ENCOUNTER_ENGAGE_UNIT = RecheckWatched,
    CVAR_UPDATE = function(name)
        if name == SIMPLIFIED_CVAR then
            Driver:RequestRestyle(false)
        end
    end,
    PLAYER_TARGET_CHANGED = UpdateEmphasis,
    PLAYER_FOCUS_CHANGED = UpdateEmphasis,
    UPDATE_MOUSEOVER_UNIT = function()
        SetMouseover(CurrentHover())
    end,
    WORLD_CURSOR_TOOLTIP_UPDATE = OnWorldCursor,
    NAME_PLATE_UNIT_ADDED = OnUnitAdded,
    NAME_PLATE_UNIT_REMOVED = OnUnitRemoved,
}

Driver:SetScript("OnEvent", function(_, event, arg)
    if ns.disabled then return end
    local handler = events[event]
    if handler then
        handler(arg)
    end
end)
