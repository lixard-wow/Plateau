local _, ns = ...

local issecretvalue = issecretvalue
local CreateFrame = CreateFrame
local UnitHealthPercent = ns.HealthPercent or UnitHealthPercent
local UnitHealth = UnitHealth
local UnitHealthMax = UnitHealthMax
local UnitSelectionColor = UnitSelectionColor
local UnitAffectingCombat = UnitAffectingCombat
local UnitThreatSituation = UnitThreatSituation
local ZeroToOne = CurveConstants.ZeroToOne
local UnitColors = ns.UnitColors
local UnitIsRelatedToActiveQuest = C_QuestLog and C_QuestLog.UnitIsRelatedToActiveQuest
local FOREVER = ns.flavor == "forever"
local THREAT_TICK = 0.2

local targetColor, focusColor
local targetTexture, focusTexture
local baseTexture = {}
local targetOverlay, targetOverlayAlpha, targetOverlayContrast
local focusOverlay, focusOverlayAlpha, focusOverlayContrast
local baseOverlay, baseOverlayAlpha, baseOverlayContrast = {}, {}, {}
local smooth, spark = {}, {}
local fades = {}

local function FadeCurve(fade, r, g, b, a)
    local key = ("%.3f %.3f %.3f %.3f"):format(r, g, b, a)
    local curve = fade.curves[key]
    if curve then
        return curve
    end
    local low, amount = fade.low, fade.amount
    curve = C_CurveUtil.CreateColorCurve()
    curve:SetType(Enum.LuaCurveType.Linear)
    curve:AddPoint(0, CreateColor(r + (low[1] - r) * amount, g + (low[2] - g) * amount, b + (low[3] - b) * amount, a))
    curve:AddPoint(1, CreateColor(r, g, b, a))
    fade.curves[key] = curve
    return curve
end
local function PlateCurve(plate, fade, r, g, b, a)
    if plate.fadeCurve and plate.fadeFor == fade and plate.fadeR == r and plate.fadeG == g and plate.fadeB == b and plate.fadeA == a then
        return plate.fadeCurve
    end
    plate.fadeFor, plate.fadeR, plate.fadeG, plate.fadeB, plate.fadeA = fade, r, g, b, a
    return FadeCurve(fade, r, g, b, a)
end

local SMOOTH = Enum.StatusBarInterpolation and Enum.StatusBarInterpolation.ExponentialEaseOut

local sparkCurve = ns.StepCurve(0, 0, 0.005, 1, 0.995, 0)

local Health = {
    key = "health",
    events = {
        "UNIT_HEALTH",
        "UNIT_MAXHEALTH",
        "UNIT_FACTION",
        "UNIT_FLAGS",
        "UNIT_CLASSIFICATION_CHANGED",
        "UNIT_DISPLAYPOWER",
        "UNIT_THREAT_LIST_UPDATE",
        "UNIT_THREAT_SITUATION_UPDATE",
        "UNIT_TARGET",
    },
    gatedEvents = { UNIT_THREAT_LIST_UPDATE = "threat", UNIT_THREAT_SITUATION_UPDATE = "threat", UNIT_TARGET = "threat" },
    globalEvents = { "INSTANCE_ENCOUNTER_ENGAGE_UNIT", "QUEST_LOG_UPDATE" },
}
ns.Elements = ns.Elements or {}
ns.Elements.Health = Health

function Health:Create(plate)
    local bar = CreateFrame("StatusBar", nil, plate)
    bar:SetAllPoints()
    bar:SetMinMaxValues(0, 1)
    local borderLayer = CreateFrame("Frame", nil, plate)
    borderLayer:SetAllPoints()
    borderLayer:SetFrameLevel(bar:GetFrameLevel() + 3)
    bar.borderLayer = borderLayer
    bar.border = ns.CreateBorder(borderLayer, plate, "BACKGROUND", -7)
    bar.background = bar:CreateTexture(nil, "BACKGROUND")
    bar.background:SetAllPoints()
    plate.health = bar
    bar.spark = ns.MarkerLayer(plate):CreateTexture(nil, "OVERLAY", nil, 3)
    bar.spark:SetTexture("Interface\\Buttons\\WHITE8X8")
    bar.spark:SetBlendMode("ADD")
    bar.spark:Hide()
    plate.mobFlags = {}
end

function Health:Configure(db, state)
    baseTexture[state] = db.texture
    baseOverlay[state] = db.overlayPattern ~= "" and db.overlayPattern or nil
    baseOverlayAlpha[state] = db.overlayAlpha
    baseOverlayContrast[state] = db.overlayContrast
    smooth[state] = db.smooth == true and SMOOTH or nil
    spark[state] = db.spark == true
    local colors = ns.DB.views[state] and ns.DB.views[state].colors
    if colors and colors.healthGradient and C_CurveUtil and C_CurveUtil.CreateColorCurve then
        local low, amount, fade = colors.healthLow, colors.healthFade or 0.75, fades[state]
        if not (fade and fade.amount == amount and fade.low[1] == low[1] and fade.low[2] == low[2] and fade.low[3] == low[3]) then
            fades[state] = { low = { low[1], low[2], low[3] }, amount = amount, curves = {} }
        end
    else
        fades[state] = nil
    end
    if state ~= "enemy" then return end
    local look = ns.DB.views.enemy
    targetColor = look.target.colorBar and look.target.barColor or nil
    focusColor = look.focus.colorBar and look.focus.barColor or nil
    targetTexture = look.target.texture ~= "" and look.target.texture or nil
    focusTexture = look.focus.texture ~= "" and look.focus.texture or nil
    targetOverlay = look.target.overlayPattern ~= "" and look.target.overlayPattern or nil
    targetOverlayAlpha = look.target.overlayAlpha
    targetOverlayContrast = look.target.overlayContrast
    focusOverlay = look.focus.overlayPattern ~= "" and look.focus.overlayPattern or nil
    focusOverlayAlpha = look.focus.overlayAlpha
    focusOverlayContrast = look.focus.overlayContrast
end

local function ResolveOverlay(plate)
    if plate.isTarget and targetOverlay then
        return targetOverlay, targetOverlayAlpha, targetOverlayContrast
    end
    if plate.isFocus and focusOverlay then
        return focusOverlay, focusOverlayAlpha, focusOverlayContrast
    end
    return baseOverlay[plate.state], baseOverlayAlpha[plate.state], baseOverlayContrast[plate.state]
end

local function ApplyTexture(plate)
    local texture = (plate.isTarget and targetTexture) or (plate.isFocus and focusTexture) or baseTexture[plate.state]
    local bar = plate.health
    if bar.texture ~= texture then
        bar.texture = texture
        ns.SetBarTexture(bar, texture)
    end
    local overlay, overlayAlpha, overlayContrast = ResolveOverlay(plate)
    if bar.overlay ~= overlay or bar.overlayAlphaValue ~= overlayAlpha or bar.overlayContrastValue ~= overlayContrast then
        bar.overlay, bar.overlayAlphaValue, bar.overlayContrastValue = overlay, overlayAlpha, overlayContrast
        ns.SetBarOverlay(bar, overlay, overlayAlpha, overlayContrast)
    end
end

function Health:Style(plate, db)
    local bar = plate.health
    local size = db.borderSize
    bar.texture = nil
    ApplyTexture(plate)
    bar.border:SetStyle(db.borderStyle, bar.borderLayer)
    bar.border:SetColor(db.border[1], db.border[2], db.border[3], db.border[4])
    bar.border:Layout(size, 0, db.borderInside)
    ns.SetBackgroundTexture(bar.background, db.backgroundTexture, db.background)
    local reverse = db.fillDirection == "right"
    bar:SetReverseFill(reverse)
    local fill = bar:GetStatusBarTexture()
    local edge = reverse and "LEFT" or "RIGHT"
    local sparkTexture = bar.spark
    sparkTexture:ClearAllPoints()
    sparkTexture:SetPoint("TOP", fill, "TOP" .. edge)
    sparkTexture:SetPoint("BOTTOM", fill, "BOTTOM" .. edge)
    sparkTexture:SetWidth(db.sparkWidth)
    sparkTexture:SetVertexColor(db.sparkColor[1], db.sparkColor[2], db.sparkColor[3], db.sparkColor[4])
    sparkTexture:SetShown(db.spark == true)
end

function Health:Enable(plate, unit)
    plate.health:Show()
    plate.health.border:Show()
    plate.threatTick = nil
    self:UpdateMobType(plate, unit)
    ns.Scaling:Apply(plate)
    self:UpdateColor(plate, unit)
    self:Update(plate, unit, true)
end

function Health:UpdateMobType(plate, unit)
    if plate.isFriendly then
        plate.mobType = nil
        UnitColors:ClearMobType(plate.mobFlags)
    else
        plate.mobType = UnitColors:MobType(unit, plate.mobFlags)
    end
    local auras = ns.Elements.Auras
    if auras and auras.UpdateBoss then auras:UpdateBoss(plate) end
    local castbar = ns.Elements.Castbar
    if castbar and castbar.RefreshBoss then castbar:RefreshBoss(plate) end
end

function Health:Disable(plate)
    plate.mobType = nil
    UnitColors:ClearMobType(plate.mobFlags)
    plate.health:Hide()
    plate.health.border:Hide()
    plate.healthGradient, plate.fadeCurve = nil, nil
end

function Health:OnOtherEvent(plate, event, unit)
    if event == "QUEST_LOG_UPDATE" then
        if not ns.DB.views[plate.state].colors.quest then return end
        self:UpdateColor(plate, unit)
        return
    end
    if event == "UNIT_CLASSIFICATION_CHANGED" or event == "UNIT_DISPLAYPOWER" or event == "INSTANCE_ENCOUNTER_ENGAGE_UNIT" then
        self:UpdateMobType(plate, unit)
        ns.Scaling:Apply(plate)
        local quest = ns.Elements.Quest
        if quest and ns.Runs(quest, plate) then
            quest:Update(plate, unit)
        end
    end
    if (event == "UNIT_THREAT_LIST_UPDATE" or event == "UNIT_THREAT_SITUATION_UPDATE") and not plate.isFriendly then
        local status = UnitThreatSituation("player", unit)
        if not issecretvalue(status) then
            local seen = status == nil and false or status
            ns.Debug("threat event", event, unit, status, plate.threatSeen == seen and "same" or "changed")
            if not FOREVER and plate.threatSeen == seen then return end
            self:UpdateColor(plate, unit)
            plate.threatSeen = seen
            return
        end
    end
    if event == "UNIT_FLAGS" and ns.Scaling:UsesCombat(plate.state) then
        ns.Scaling:Apply(plate)
    end
    self:UpdateColor(plate, unit)
end

function Health:Update(plate, unit, snap)
    local bar = plate.health
    local interpolation = not snap and smooth[plate.state]
    if FOREVER then
        bar:SetMinMaxValues(0, UnitHealthMax(unit))
        if interpolation then
            bar:SetValue(UnitHealth(unit), interpolation)
        else
            bar:SetValue(UnitHealth(unit))
        end
    elseif interpolation then
        bar:SetValue(UnitHealthPercent(unit, false, ZeroToOne), interpolation)
    else
        bar:SetValue(UnitHealthPercent(unit, false, ZeroToOne))
    end
    if spark[plate.state] then
        bar.spark:SetAlpha(UnitHealthPercent(unit, false, sparkCurve))
    end
end

function Health:UpdateEmphasis(plate)
    if plate.unit then
        self:UpdateColor(plate, plate.unit)
    end
end

local Paint

function Health:OnEvent(plate, event, unit)
    if event == "UNIT_HEALTH" or event == "UNIT_MAXHEALTH" then
        self:Update(plate, unit)
        local curve = plate.healthGradient and plate.fadeCurve
        if curve then
            local color = UnitHealthPercent(unit, false, curve)
            Paint(plate, color.r, color.g, color.b, color.a)
        end
        return
    end
    self:OnOtherEvent(plate, event, unit)
end

function Paint(plate, r, g, b, a)
    plate.health:SetStatusBarColor(r, g, b, a)
    local name = ns.Elements.Name
    if name then
        name:BarColor(plate, r, g, b, a)
    end
end

local function Finish(plate, unit, r, g, b, a)
    local fade = fades[plate.state]
    a = a or 1
    if fade and not plate.isFriendly and not issecretvalue(r) and not issecretvalue(g) and not issecretvalue(b) and not issecretvalue(a) then
        local curve = PlateCurve(plate, fade, r, g, b, a)
        local color = UnitHealthPercent(unit, false, curve)
        plate.healthGradient, plate.fadeCurve = true, curve
        Paint(plate, color.r, color.g, color.b, color.a)
        return
    end
    plate.healthGradient, plate.fadeCurve = nil, nil
    Paint(plate, r, g, b, a)
end

local function UpdateBorder(plate, unit)
    local look = ns.DB.views[plate.state]
    local colors = look.colors
    if not colors.threat or colors.threatDisplay == "bar" then return end
    local border = plate.health.border
    local r, g, b, a
    if not plate.isFriendly and UnitAffectingCombat(unit) then
        r, g, b, a = UnitColors:Threat(colors, unit)
    end
    if r then
        border:SetColor(r, g, b, a)
    else
        local base = look.health.border
        border:SetColor(base[1], base[2], base[3], base[4])
    end
end

function Health:UpdateColor(plate, unit)
    plate.threatSeen = nil
    if FOREVER and unit and not plate.isFriendly then
        plate.threatTick = UnitColors:ThreatFor(plate, unit)
    end
    ApplyTexture(plate)
    UpdateBorder(plate, unit)
    local override = (plate.isTarget and targetColor) or (plate.isFocus and focusColor) or ns.Idle:Color(plate)
    if override then
        Finish(plate, unit, override[1], override[2], override[3], override[4])
        return
    end
    local r, g, b, a, soft, hidden = UnitColors:Resolve(plate, unit)
    if hidden or r then
        local colors = ns.DB.views[plate.state].colors
        if not hidden and soft and colors.quest and UnitIsRelatedToActiveQuest and not (colors.questExcludeBoss and plate.mobType == "boss") then
            local isQuest = UnitIsRelatedToActiveQuest(unit)
            local quest = colors.questColor
            r, g, b = ns.PickColor(isQuest, quest[1], quest[2], quest[3], a, r, g, b, a)
        end
        Finish(plate, unit, r, g, b, a)
    else
        Finish(plate, unit, UnitSelectionColor(unit, false))
    end
end

function Health:Preview(plate, state)
    local bar = plate.health
    bar:Show()
    bar.border:Show()
    plate.mobType = state.mobType
    ApplyTexture(plate)
    bar:SetMinMaxValues(0, 1)
    bar:SetValue(state.health)
    if spark[plate.state] then
        local health = state.health or 1
        bar.spark:SetAlpha((health > 0.005 and health < 0.995) and 1 or 0)
    end
    local override = (plate.isTarget and targetColor) or (plate.isFocus and focusColor)
    local r, g, b, a
    if override then
        r, g, b, a = override[1], override[2], override[3], override[4]
    else
        r, g, b, a = UnitColors:ResolvePreview(state, plate.state)
    end
    local fade = fades[plate.state]
    if fade and not state.isFriendly then
        local t = (1 - (state.health or 1)) * fade.amount
        local low = fade.low
        r, g, b = r + (low[1] - r) * t, g + (low[2] - g) * t, b + (low[3] - b) * t
    end
    Paint(plate, r, g, b, a)
    local colors = ns.DB.views[plate.state].colors
    local threat = UnitColors:PreviewThreat(state, colors)
    if threat and colors.threatDisplay ~= "bar" then
        bar.border:SetColor(threat[1], threat[2], threat[3], threat[4])
    end
end

local threatTicker

local function TickPlate(plate)
    local unit = plate.unit
    if not unit or plate.isFriendly or not ns.Runs(Health, plate) then return end
    local color = UnitColors:ThreatFor(plate, unit)
    if color == plate.threatTick then return end
    plate.threatTick = color
    ns.Debug("threat tick repaint", unit)
    Health:UpdateColor(plate, unit)
end

local function ThreatTick()
    if ns.disabled then return end
    ns.Driver:ForEachActive(TickPlate)
end

if FOREVER then
    local combatWatcher = CreateFrame("Frame")
    combatWatcher:RegisterEvent("PLAYER_REGEN_DISABLED")
    combatWatcher:RegisterEvent("PLAYER_REGEN_ENABLED")
    combatWatcher:SetScript("OnEvent", function(_, event)
        if threatTicker then
            threatTicker:Cancel()
            threatTicker = nil
        end
        if event == "PLAYER_REGEN_DISABLED" and not ns.disabled then
            threatTicker = C_Timer.NewTicker(THREAT_TICK, ThreatTick)
        end
    end)
end

ns.Driver:RegisterElement(Health)
