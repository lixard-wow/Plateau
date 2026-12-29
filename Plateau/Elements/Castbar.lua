local _, ns = ...

local CreateFrame = CreateFrame
local GetTime = GetTime
local UnitCastingInfo = UnitCastingInfo
local UnitChannelInfo = UnitChannelInfo
local UnitCastingDuration = UnitCastingDuration
local UnitChannelDuration = UnitChannelDuration
local UnitEmpoweredChannelDuration = UnitEmpoweredChannelDuration
local UnitShouldDisplaySpellTargetName = UnitShouldDisplaySpellTargetName
local UnitSpellTargetName = UnitSpellTargetName
local UnitSpellTargetClass = UnitSpellTargetClass
local UnitClassBase = UnitClassBase
local IsSpellImportant = C_Spell.IsSpellImportant
local EvaluateColorValueFromBoolean = C_CurveUtil.EvaluateColorValueFromBoolean
local FLAT = "Interface\\Buttons\\WHITE8X8"
local SPARK = "Interface\\CastingBar\\UI-CastingBar-Spark"
local issecretvalue = issecretvalue
local CreateDurationTextBinding = C_DurationUtil.CreateDurationTextBinding
local UnitNameFromGUID = UnitNameFromGUID
local UnitClassFromGUID = UnitClassFromGUID
local INTERRUPTED_TEXT = INTERRUPTED or ns.L["Interrupted"]
local INTERRUPTED_BY = SPELL_INTERRUPTED_BY or ns.L["Interrupted by %s"]
local InterruptReady = ns.InterruptReady

local FOREVER = ns.flavor == "forever"
local TIMER_WIDTH = 30
local READY_TICK = 0.1
local LENGTH_SLACK = 0.05
local STEP_LEVELS = 64
local KICK_ICONS = {
    { 136183, 136184 }, { 136147, 136147 }, { 136071, 136072 }, { 136090, 136090 }, { 136206, 136206 }, { 136209, 136209 },
    { 135920, 135920 }, { 135883, 135883 }, { 135907, 135907 }, { 135915, 135915 }, { 135943, 135943 }, { 135953, 135953 },
    { 136041, 136043 }, { 136052, 136052 }, { 136085, 136085 },
}
local SHADOW_BOLT_ICONS = { { 136197, 136197 } }

local settings = {}

local ELAPSED = Enum.StatusBarTimerDirection.ElapsedTime
local REMAINING = Enum.StatusBarTimerDirection.RemainingTime

local Castbar = {
    key = "castbar",
    sizeDependent = true,
    events = {
        "UNIT_SPELLCAST_START",
        "UNIT_SPELLCAST_STOP",
        "UNIT_SPELLCAST_FAILED",
        "UNIT_SPELLCAST_INTERRUPTED",
        "UNIT_SPELLCAST_DELAYED",
        "UNIT_SPELLCAST_CHANNEL_START",
        "UNIT_SPELLCAST_CHANNEL_UPDATE",
        "UNIT_SPELLCAST_CHANNEL_STOP",
        "UNIT_SPELLCAST_EMPOWER_START",
        "UNIT_SPELLCAST_EMPOWER_UPDATE",
        "UNIT_SPELLCAST_EMPOWER_STOP",
        "UNIT_SPELLCAST_INTERRUPTIBLE",
        "UNIT_SPELLCAST_NOT_INTERRUPTIBLE",
    },
}
ns.Elements = ns.Elements or {}
ns.Elements.Castbar = Castbar
local castingBars = {}
local ticker = CreateFrame("Frame")
ticker:Hide()

local function Readiness()
    return InterruptReady:IsTracking()
end

local function SetColor(texture, color)
    texture:SetVertexColor(color[1], color[2], color[3], color[4])
end

local function TargetShownChanged(plate)
    local highlight = ns.Elements.Highlight
    if highlight and highlight.RefreshCast then
        highlight:RefreshCast(plate)
    end
    local enemyTarget = ns.Elements.EnemyTarget
    if enemyTarget and ns.Runs(enemyTarget, plate) then
        enemyTarget:RefreshShown(plate)
    end
end

local function SyncCenteredPair(bar)
    local pair = bar.pair
    if not pair.on then return end
    pair.name:SetText(bar.text:GetText())
    local shown = bar.target:IsShown()
    if shown then
        pair.target:SetText(bar.target:GetText())
    else
        pair.target:SetText("")
    end
    local half = shown and pair.gap / 2 or 0
    if pair.half ~= half then
        pair.half = half
        bar.text:ClearAllPoints()
        bar.text:SetPoint("RIGHT", pair.span, "CENTER", -half, 0)
    end
end

local function TargetTextColor(s, unit)
    if s.targetClassColor then
        local color = ns.ClassColor(UnitSpellTargetClass(unit), true)
        if color then
            return color.r, color.g, color.b, s.targetColor[4]
        end
    end
    return s.targetColor[1], s.targetColor[2], s.targetColor[3], s.targetColor[4]
end

local function MeasureCast(bar)
    if not FOREVER then return end
    local s = settings[bar.plate.state]
    bar.measured = s.longCast and bar.castLength ~= nil
    bar.longAlpha = bar.measured and bar.castLength:EvaluateTotalDuration(s.longCurve) or nil
end

local function BuildSteps(color, shadowBolts)
    local isKick, steps = {}, {}
    local function Add(ranges)
        for _, range in ipairs(ranges) do
            for icon = range[1], range[2] do
                isKick[icon] = true
            end
        end
    end
    if color then
        Add(KICK_ICONS)
        if shadowBolts then
            Add(SHADOW_BOLT_ICONS)
        end
    end
    for icon in pairs(isKick) do
        if not isKick[icon - 1] then
            steps[#steps + 1] = { icon = icon, color = color }
        end
        if not isKick[icon + 1] then
            steps[#steps + 1] = { icon = icon + 1 }
        end
    end
    table.sort(steps, function(a, b) return a.icon < b.icon end)
    return steps
end

local function Layer(stack, icon)
    local index = stack.used + 1
    stack.used = index
    local layer = stack.layers[index]
    if not layer then
        layer = CreateFrame("StatusBar", nil, stack.clip)
        layer:SetAllPoints(stack.bar)
        stack.layers[index] = layer
    end
    layer:SetFrameLevel(stack.clip:GetFrameLevel() + index)
    layer:SetStatusBarTexture(FLAT)
    layer:SetMinMaxValues(icon - 1, icon)
    layer:SetValue(0)
    layer:SetAlpha(1)
    layer:Show()
    return layer
end

local function LiftLayers(bar)
    local base = bar:GetFrameLevel() + STEP_LEVELS
    bar:SetFlattensRenderLayers(true)
    bar.borderLayer:SetFrameLevel(base + 2)
    bar.shieldLayer:SetFrameLevel(base + 1)
    bar.mustStop:SetFrameLevel(base + 2)
    bar.kickClip:SetFrameLevel(base + 2)
    bar.interrupted:SetFrameLevel(base + 3)
    bar.textLayer:SetFrameLevel(base + 4)
end

local function StackSteps(bar, s)
    local stack = bar.stack
    if not stack then
        local clip = CreateFrame("Frame", nil, bar)
        clip:SetClipsChildren(true)
        stack = { bar = bar, clip = clip, layers = {}, plain = {}, standout = {} }
        bar.stack = stack
    end
    LiftLayers(bar)
    stack.clip:SetFrameLevel(bar:GetFrameLevel() + 2)
    stack.clip:ClearAllPoints()
    stack.clip:SetAllPoints(bar:GetStatusBarTexture())
    stack.steps, stack.used = s.steps, 0
    wipe(stack.plain)
    wipe(stack.standout)
    local tiled = bar.patternClip and bar.patternClip:IsShown()
    for _, step in ipairs(s.steps) do
        local layer = Layer(stack, step.icon)
        if step.color then
            layer:SetStatusBarColor(step.color[1], step.color[2], step.color[3], step.color[4] or 1)
        else
            if not tiled then
                ns.SetBarTexture(layer, s.texture)
            end
            stack.plain[#stack.plain + 1] = layer
            stack.standout[#stack.standout + 1] = Layer(stack, step.icon)
        end
    end
    for index = stack.used + 1, #stack.layers do
        stack.layers[index]:Hide()
    end
end

local function PaintKick(bar, icon)
    if not FOREVER then return end
    local s = settings[bar.plate.state]
    local stack = bar.stack
    if #s.steps == 0 or bar.plate.isFriendly then
        if stack then
            stack.active = false
            stack.clip:Hide()
        end
        return
    end
    if not stack or stack.steps ~= s.steps then
        StackSteps(bar, s)
        stack = bar.stack
    end
    if not issecretvalue(icon) and type(icon) ~= "number" then
        icon = 0
    end
    for index = 1, stack.used do
        stack.layers[index]:SetValue(icon)
    end
    stack.active = true
    stack.clip:Show()
end

local function PaintPlainSteps(bar, r, g, b)
    if not bar.stack or not bar.stack.active then return end
    for _, layer in ipairs(bar.stack.plain) do
        layer:SetStatusBarColor(r, g, b, 1)
    end
end

local function PaintStandoutSteps(bar, alpha, r, g, b)
    if not bar.stack or not bar.stack.active then return end
    for _, layer in ipairs(bar.stack.standout) do
        if r then
            layer:SetStatusBarColor(r, g, b, 1)
        end
        layer:SetAlpha(alpha)
    end
end

local function PaintStandout(bar, kind, alpha, glowAlpha)
    local s = settings[bar.plate.state]
    if not kind then
        bar.standout:SetAlpha(0)
        PaintStandoutSteps(bar, 0)
        bar.glow:SetAlpha(0)
        return
    end
    local plain = kind == "boss" and s.bossColor or s.longColor
    local color = Readiness() and InterruptReady:GetColor(bar.plate.state, kind)
    local r, g, b = plain[1], plain[2], plain[3]
    if color then
        r, g, b = color.r, color.g, color.b
    end
    bar.standout:SetVertexColor(r, g, b)
    bar.standout:SetAlpha(alpha)
    PaintStandoutSteps(bar, alpha, r, g, b)
    if s.castGlow then
        bar.glow:SetColor(plain[1], plain[2], plain[3], 1)
        bar.glow:SetAlpha(glowAlpha)
    else
        bar.glow:SetAlpha(0)
    end
end

local function ApplyStandout(bar)
    if not FOREVER then return end
    local plate = bar.plate
    local s = settings[plate.state]
    if bar.holding or plate.isFriendly then
        PaintStandout(bar)
    elseif s.bossCast and plate.mobType == "boss" then
        PaintStandout(bar, "boss", s.bossColor[4] or 1, s.bossColor[4] or 1)
    elseif bar.measured then
        PaintStandout(bar, "long", bar.longAlpha, bar.longAlpha)
    else
        PaintStandout(bar)
    end
end

local function ApplyFill(bar)
    local state = bar.plate.state
    local s = settings[state]
    local texture = bar:GetStatusBarTexture()
    local readiness = Readiness()
    local nr, ng, nb, na
    local color = readiness and InterruptReady:GetColor(state, "normal")
    if color then
        nr, ng, nb, na = color.r, color.g, color.b, color.a
    else
        local plain = s.ready
        nr, ng, nb, na = plain[1], plain[2], plain[3], plain[4] or 1
    end
    local flag = bar.isImportant
    if not issecretvalue(flag) and not flag then
        texture:SetVertexColor(nr, ng, nb, na)
        PaintPlainSteps(bar, nr, ng, nb)
    else
        local ir, ig, ib, ia
        local important = readiness and InterruptReady:GetColor(state, "important")
        if important then
            ir, ig, ib, ia = important.r, important.g, important.b, important.a
        else
            local plain = s.importantReady
            ir, ig, ib, ia = plain[1], plain[2], plain[3], plain[4] or 1
        end
        texture:SetVertexColor(ns.PickColor(flag, ir, ig, ib, ia, nr, ng, nb, na))
    end

    if not issecretvalue(flag) then
        flag = flag == true
    end
    local stop = bar.notInterruptible
    if not issecretvalue(stop) then
        stop = stop == true
    end

    bar.shield:SetAlphaFromBoolean(stop, s.uninterruptible[4] or 1, 0)
    bar.mustStop:SetAlphaFromBoolean(flag, 1, 0)
    bar.mustStop.fill:SetAlphaFromBoolean(stop, s.importantUninterruptible[4] or 1, 0)
    if s.shieldIcon then
        bar.shieldIcon:SetAlphaFromBoolean(stop, 1, 0)
    else
        bar.shieldIcon:SetAlpha(0)
    end
    if s.showCasts == "interruptible" then
        bar:SetAlphaFromBoolean(stop, 0, 1)
    elseif s.showCasts == "important" then
        bar:SetAlphaFromBoolean(flag, 1, 0)
    else
        bar:SetAlpha(1)
    end
    ApplyStandout(bar)
end

local function PointMarker(bar, channel)
    if bar.markerChannel == channel then return end
    bar.markerChannel = channel
    local positioner, marker, line = bar.kickPositioner, bar.kickMarker, bar.kickLine
    local reached = positioner:GetStatusBarTexture()
    local fill = marker:GetStatusBarTexture()
    positioner:SetReverseFill(channel)
    marker:SetReverseFill(channel)
    marker:ClearAllPoints()
    line:ClearAllPoints()
    if channel then
        marker:SetPoint("TOPRIGHT", reached, "TOPLEFT")
        marker:SetPoint("BOTTOMRIGHT", reached, "BOTTOMLEFT")
        line:SetPoint("TOP", fill, "TOPLEFT")
        line:SetPoint("BOTTOM", fill, "BOTTOMLEFT")
    else
        marker:SetPoint("TOPLEFT", reached, "TOPRIGHT")
        marker:SetPoint("BOTTOMLEFT", reached, "BOTTOMRIGHT")
        line:SetPoint("TOP", fill, "TOPRIGHT")
        line:SetPoint("BOTTOM", fill, "BOTTOMRIGHT")
    end
end

local function SizeKickLine(bar)
    local width = ns.SnapPixels(bar, bar.kickWidth or 1, 1)
    if bar.kickLineWidth ~= width then
        bar.kickLineWidth = width
        bar.kickLine:SetWidth(width)
    end
end

local function UpdateKickMarker(bar)
    local clip = bar.kickClip
    local duration = bar.duration
    local kick = settings[bar.plate.state].showKickMarker and duration and InterruptReady:GetCooldown()
    if not kick then
        clip:Hide()
        return
    end
    PointMarker(bar, bar.drains)
    local total = duration:GetTotalDuration()
    if issecretvalue(total) then
        bar.kickMarkerTotal = nil
        bar.kickPositioner:SetMinMaxValues(0, total)
        bar.kickMarker:SetMinMaxValues(0, total)
    elseif bar.kickMarkerTotal ~= total then
        bar.kickMarkerTotal = total
        bar.kickPositioner:SetMinMaxValues(0, total)
        bar.kickMarker:SetMinMaxValues(0, total)
    end
    bar.kickPositioner:SetValue(duration:GetElapsedDuration())
    bar.kickMarker:SetValue(kick:GetRemainingDuration())
    local alpha = EvaluateColorValueFromBoolean(bar.notInterruptible, 0, 1)
    alpha = EvaluateColorValueFromBoolean(kick:IsZero(), 0, alpha)
    bar.kickLine:SetAlpha(alpha)
    SizeKickLine(bar)
    clip:Show()
end

local elapsedSinceTick = 0
ticker:SetScript("OnUpdate", function(_, elapsed)
    elapsedSinceTick = elapsedSinceTick + elapsed
    if elapsedSinceTick < READY_TICK then return end
    elapsedSinceTick = 0
    for bar in pairs(castingBars) do
        ApplyFill(bar)
        UpdateKickMarker(bar)
    end
end)

local function TrackCasting(bar, isCasting)
    castingBars[bar] = isCasting or nil
    ticker:SetShown(InterruptReady:IsTracking() and next(castingBars) ~= nil)
end

local function FallbackOnUpdate(bar)
    bar:SetValue(GetTime() * 1000)
end

local HOLD_SLACK = 0.05

local function HoldExpired(bar)
    if bar.holding and bar.holdUntil and GetTime() >= bar.holdUntil - HOLD_SLACK then
        Castbar:Disable(bar.plate)
    end
end

function Castbar:Create(plate)
    local bar = CreateFrame("StatusBar", nil, plate)
    bar:Hide()
    bar.plate = plate

    bar.glow = ns.CreateBorder(bar, bar, "BACKGROUND", -8)
    local borderLayer = CreateFrame("Frame", nil, bar)
    borderLayer:SetAllPoints()
    borderLayer:SetFrameLevel(bar:GetFrameLevel() + (FOREVER and 2 or 1))
    bar.borderLayer = borderLayer
    bar.border = ns.CreateBorder(borderLayer, bar, "BACKGROUND", -7)
    bar.background = bar:CreateTexture(nil, "BACKGROUND")
    bar.background:SetAllPoints()


    local clip = CreateFrame("Frame", nil, bar)
    clip:SetAllPoints()
    clip:SetClipsChildren(true)
    clip:Hide()
    local positioner = CreateFrame("StatusBar", nil, clip)
    positioner:SetAllPoints()
    positioner:SetStatusBarTexture(FLAT)
    positioner:GetStatusBarTexture():SetAlpha(0)
    local marker = CreateFrame("StatusBar", nil, clip)
    marker:SetStatusBarTexture(FLAT)
    marker:GetStatusBarTexture():SetAlpha(0)
    local line = clip:CreateTexture(nil, "OVERLAY")
    bar.kickClip, bar.kickPositioner, bar.kickMarker, bar.kickLine = clip, positioner, marker, line

    local interrupted = CreateFrame("Frame", nil, bar)
    interrupted:SetAllPoints()
    interrupted:SetFrameLevel(bar:GetFrameLevel() + 3)
    interrupted.fill = interrupted:CreateTexture(nil, "ARTWORK")
    interrupted.fill:SetAllPoints()
    interrupted:Hide()
    bar.interrupted = interrupted
    local flash = interrupted:CreateTexture(nil, "ARTWORK", nil, 1)
    flash:SetAllPoints()
    flash:Hide()
    local flashAnim = flash:CreateAnimationGroup()
    local fade = flashAnim:CreateAnimation("Alpha")
    fade:SetFromAlpha(1)
    fade:SetToAlpha(0)
    fade:SetStartDelay(0.3)
    fade:SetDuration(0.5)
    fade:SetSmoothing("IN")
    flashAnim:SetScript("OnFinished", function() flash:Hide() end)
    flash.anim, flash.fade = flashAnim, fade
    bar.interruptFlash = flash
    bar.holdCallback = function() HoldExpired(bar) end

    local textLayer = CreateFrame("Frame", nil, bar)
    textLayer:SetAllPoints()
    textLayer:SetFrameLevel(bar:GetFrameLevel() + 4)
    bar.textLayer = textLayer

    bar.spark = textLayer:CreateTexture(nil, "OVERLAY", nil, 2)
    bar.spark:SetTexture(SPARK)
    bar.spark:SetBlendMode("ADD")
    bar.spark:Hide()

    if FOREVER then
        bar.standout = bar:CreateTexture(nil, "ARTWORK", nil, 6)
        bar.standout:SetTexture(FLAT)
        bar.standout:SetAllPoints(bar:GetStatusBarTexture() or bar)
        bar.standout:SetAlpha(0)
    end

    local shieldParent = bar
    if FOREVER then
        shieldParent = CreateFrame("Frame", nil, bar)
        shieldParent:SetAllPoints()
        shieldParent:SetFrameLevel(bar:GetFrameLevel() + 1)
        bar.shieldLayer = shieldParent
    end
    bar.shield = shieldParent:CreateTexture(nil, "ARTWORK", nil, 7)
    bar.shield:SetAllPoints(bar:GetStatusBarTexture() or bar)
    bar.shield:SetAlpha(0)

    local mustStop = CreateFrame("Frame", nil, bar)
    mustStop:SetFrameLevel(bar:GetFrameLevel() + 2)
    mustStop:SetAlpha(0)
    mustStop.fill = mustStop:CreateTexture(nil, "ARTWORK")
    mustStop.fill:SetAllPoints()
    mustStop.fill:SetAlpha(0)
    bar.mustStop = mustStop

    bar.icon = ns.CreateIcon(bar)
    ns.SetIconBorder(bar.icon, 0)

    bar.shieldIcon = textLayer:CreateTexture(nil, "OVERLAY", nil, 3)
    bar.shieldIcon:SetTexture("Interface\\CastingBar\\UI-CastingBar-Small-Shield")
    bar.shieldIcon:SetAlpha(0)
    bar.iconBorder = ns.CreateBorder(bar, bar.icon, "BACKGROUND", -7)

    bar.timer = textLayer:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    bar.timer:SetJustifyH("RIGHT")

    bar.text = textLayer:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    bar.text:SetJustifyH("LEFT")
    bar.text:SetWordWrap(false)

    bar.target = textLayer:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    bar.target:SetJustifyH("CENTER")
    bar.target:SetWordWrap(false)

    local pair = { span = textLayer:CreateTexture() }
    pair.span:SetHeight(1)
    pair.name = textLayer:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    pair.target = textLayer:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    for _, ghost in ipairs({ pair.name, pair.target }) do
        ghost:SetWordWrap(false)
        ghost:SetAlpha(0)
    end
    pair.span:SetPoint("LEFT", pair.target, "LEFT")
    pair.span:SetPoint("RIGHT", pair.name, "RIGHT")
    bar.pair = pair

    bar.interruptText = textLayer:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    bar.interruptText:SetWordWrap(false)
    bar.interruptText:Hide()

    local timerBinding = CreateDurationTextBinding()
    timerBinding:SetFontString(bar.timer)
    timerBinding:SetUpdateInterval(0.1)
    timerBinding:SetEnabled(false)
    bar.timerBinding = timerBinding

    plate.castbar = bar
end

function Castbar:Configure(db, state)
    local s = settings[state] or { formatter = ns.NewSecondsFormatter() }
    settings[state] = s
    s.formatter:SetMillisecondsThreshold(db.timerDecimalsBelow)
    s.showSpark = db.showSpark
    s.ready = db.readyColor
    s.notReady = db.notReadyColor
    s.importantReady = db.importantReadyColor
    s.importantNotReady = db.importantNotReadyColor
    s.uninterruptible = db.uninterruptible
    s.importantUninterruptible = db.importantUninterruptible
    s.showTimer = db.showTimer
    s.showTarget = db.showTarget
    s.targetColor = db.targetColor
    s.targetClassColor = db.targetClassColor
    s.showGlow = db.importantGlow and not FOREVER
    s.showKickMarker = db.kickMarker
    s.showInterrupter = db.showInterrupter
    s.interruptHold = db.interruptHold
    s.interruptFormat = db.interruptFormat
    s.interruptClassColor = db.interruptClassColor ~= false
    s.interruptTextColor = db.interruptTextColor
    s.interruptKeepName = db.interruptKeepName == true
    s.interruptFlash = db.interruptFlash == true
    s.showSpellName = db.showSpellName ~= false
    s.drain = db.drainCasts == true
    s.shieldIcon = db.shieldIcon == true
    s.showCasts = (FOREVER and db.showCasts == "important") and "all" or db.showCasts
    InterruptReady:SetColors(state, "normal", db.readyColor, db.notReadyColor)
    InterruptReady:SetColors(state, "important", db.importantReadyColor, db.importantNotReadyColor)
    if FOREVER then
        s.longCast = db.longCast == true
        s.longColor = db.longCastColor
        s.bossCast = db.bossCast == true
        s.bossColor = db.bossCastColor
        s.castGlow = db.castGlow ~= false
        s.texture = db.texture
        s.steps = BuildSteps(db.kickCast == true and db.kickCastColor or nil, db.kickShadowBolts == true)
        s.longCurve = s.longCurve or C_CurveUtil.CreateCurve()
        s.longCurve:SetType(Enum.LuaCurveType.Step)
        s.longCurve:ClearPoints()
        s.longCurve:AddPoint(0, 0)
        s.longCurve:AddPoint(db.longCastTime - LENGTH_SLACK, s.longColor[4] or 1)
        InterruptReady:SetColors(state, "long", s.longColor, db.notReadyColor)
        InterruptReady:SetColors(state, "boss", s.bossColor, db.notReadyColor)
    end
end

function Castbar:Style(plate, db)
    local bar = plate.castbar
    local look = ns.DB.views[plate.state]
    local height, gap, size = (db.height and db.height > 0) and db.height or plate.sizedHeight or plate.rawHeight or plate:GetHeight(), ns.CastbarGap(look, plate.castShift), db.borderSize
    local joined = ns.CastbarJoined(look, plate.castShift)
    plate.castJoined = joined
    if joined and ns.pixelPerfect then
        gap = math.floor(gap + 0.5) * ns.PixelUnit(plate)
    end
    local drop = gap + (plate.castShift or 0)
    local span = db.showIcon and db.iconSpan
    local iconOffset = (db.showIcon and not span) and (height + gap) or 0

    local iconRight = db.iconSide == "RIGHT"
    local total = (db.width and db.width > 0) and db.width or plate.sizedWidth or plate.rawWidth or plate:GetWidth()
    local barWidth = math.max(10, total - iconOffset)
    bar:ClearAllPoints()
    if db.width and db.width > 0 then
        bar:SetPoint("TOP", plate, "BOTTOM", (iconRight and -iconOffset or iconOffset) / 2, -drop)
        bar:SetWidth(barWidth)
    else
        bar:SetPoint("TOPLEFT", plate, "BOTTOMLEFT", iconRight and 0 or iconOffset, -drop)
        bar:SetPoint("TOPRIGHT", plate, "BOTTOMRIGHT", iconRight and -iconOffset or 0, -drop)
    end
    bar:SetHeight(height)
    local plateWidth = plate.sizedWidth or plate.rawWidth or plate:GetWidth()
    plate.castDrop = drop + height
    plate.castSide = (db.width and db.width > 0) and math.max(0, (db.width - plateWidth) / 2) or 0
    if ns.Elements.Highlight and ns.Elements.Highlight.RefreshCast then
        ns.Elements.Highlight:RefreshCast(plate)
    end
    ns.SetBarTexture(bar, db.texture)
    ns.SetBarOverlay(bar, db.overlayPattern ~= "" and db.overlayPattern or nil, db.overlayAlpha, db.overlayContrast)
    bar.timerBinding:SetFormatter(settings[plate.state].formatter)
    bar.kickMarker:SetWidth(barWidth)
    bar.kickClip:SetFrameLevel(bar:GetFrameLevel() + 2)
    bar.kickWidth, bar.kickLineWidth = db.kickMarkerWidth, nil
    SizeKickLine(bar)
    bar.kickLine:SetColorTexture(db.kickMarkerColor[1], db.kickMarkerColor[2], db.kickMarkerColor[3], db.kickMarkerColor[4])
    bar.markerChannel = nil
    if bar.standout then
        bar.standout:ClearAllPoints()
        bar.standout:SetAllPoints(bar:GetStatusBarTexture())
        if bar.stack then
            StackSteps(bar, settings[plate.state])
        end
    end
    bar.shield:ClearAllPoints()
    bar.shield:SetAllPoints(bar:GetStatusBarTexture())
    bar.shield:SetColorTexture(db.uninterruptible[1], db.uninterruptible[2], db.uninterruptible[3], 1)
    bar.mustStop:ClearAllPoints()
    bar.mustStop:SetAllPoints(bar:GetStatusBarTexture())
    bar.mustStop.fill:SetColorTexture(db.importantUninterruptible[1], db.importantUninterruptible[2], db.importantUninterruptible[3], 1)
    local hit = db.interruptedColor
    bar.interrupted.fill:SetColorTexture(hit[1], hit[2], hit[3], hit[4])
    local flashColor = db.interruptFlashColor
    bar.interruptFlash:SetColorTexture(flashColor[1], flashColor[2], flashColor[3], flashColor[4] or 1)
    bar.interruptFlash.key = table.concat({ flashColor[1], flashColor[2], flashColor[3], flashColor[4] or 1 }, ",")

    bar.border:SetStyle(db.borderStyle, bar)
    bar.border:SetColor(db.border[1], db.border[2], db.border[3], db.border[4])
    bar.border:Layout(size, 0, db.borderInside)
    bar.border:SetEdgeHidden(1, joined)
    bar.background:SetColorTexture(db.background[1], db.background[2], db.background[3], db.background[4])

    bar.glow:Layout(db.glowSize, db.borderInside and 0 or size)
    bar.glow:SetColor(db.importantColor[1], db.importantColor[2], db.importantColor[3], db.importantColor[4])
    bar.glow:SetAlpha(0)

    bar.icon:ClearAllPoints()
    if span then
        local tall = ns.DB.views[plate.state].plate.height + drop + height
        ns.SizeIcon(bar.icon, tall)
        if iconRight then
            bar.icon:SetPoint("TOPLEFT", plate, "TOPRIGHT", gap, 0)
        else
            bar.icon:SetPoint("TOPRIGHT", plate, "TOPLEFT", -gap, 0)
        end
    else
        ns.SizeIcon(bar.icon, height)
        if iconRight then
            bar.icon:SetPoint("LEFT", bar, "RIGHT", gap, 0)
        else
            bar.icon:SetPoint("RIGHT", bar, "LEFT", -gap, 0)
        end
    end
    bar.spark:ClearAllPoints()
    bar.spark:SetPoint("CENTER", bar:GetStatusBarTexture(), "RIGHT", 0, 0)
    bar.spark:SetSize(math.max(8, height), height * 2.2)
    local spark = db.sparkColor
    bar.spark:SetVertexColor(spark[1], spark[2], spark[3], spark[4])
    if db.cropIcon == false then
        bar.icon.art:SetTexCoord(0, 1, 0, 1)
    else
        bar.icon.art:SetTexCoord(0.08, 0.92, 0.08, 0.92)
    end
    local shieldSize = height + 8
    bar.shieldIcon:ClearAllPoints()
    bar.shieldIcon:SetSize(shieldSize, shieldSize)
    if db.showIcon then
        bar.shieldIcon:SetPoint("CENTER", bar.icon, "CENTER")
    else
        bar.shieldIcon:SetPoint("CENTER", bar, iconRight and "RIGHT" or "LEFT")
    end
    bar.icon:SetShown(db.showIcon)
    bar.iconBorder:Layout(size)
    bar.iconBorder:SetColor(db.border[1], db.border[2], db.border[3], db.border[4])
    bar.iconBorder:SetShown(db.showIcon)

    ns.ApplyFont(bar.timer, db.font, db.size, db.outline)
    ns.ApplyShadow(bar.timer, db.shadow)
    ns.ApplyShadow(bar.text, db.shadow)
    ns.ApplyShadow(bar.target, db.shadow)
    ns.PlaceIcon(bar.timer, bar, db.timerPosition, 3, db.timerOffsetX, db.timerOffsetY)

    ns.ApplyFont(bar.text, db.font, db.size, db.outline)
    bar.text:SetJustifyH(db.textJustify)
    bar.text:ClearAllPoints()
    local textRightInset = db.showTimer and TIMER_WIDTH or 3
    if db.targetPosition ~= "AFTERNAME" then
        bar.text:SetWordWrap(false)
        bar.text:SetPoint("LEFT", 3, 0)
        bar.text:SetPoint("RIGHT", -textRightInset, 0)
    elseif db.textJustify == "RIGHT" then
        bar.text:SetPoint("RIGHT", -textRightInset, 0)
    elseif db.textJustify == "CENTER" then
        bar.text:SetPoint("CENTER", (3 - textRightInset) / 2, 0)
    else
        bar.text:SetPoint("LEFT", 3, 0)
    end

    ns.ApplyFont(bar.target, db.font, db.targetSize, db.outline)
    bar.target:SetTextColor(db.targetColor[1], db.targetColor[2], db.targetColor[3], db.targetColor[4])
    local pair = bar.pair
    pair.on = db.targetPosition == "AFTERNAME" and db.textJustify == "CENTER"
    pair.half = nil
    if pair.on then
        local target = bar.target
        local x = (3 - textRightInset) / 2
        pair.gap = 4 + db.targetOffsetX
        ns.ApplyFont(pair.name, db.font, db.size, db.outline)
        ns.ApplyFont(pair.target, db.font, db.targetSize, db.outline)
        pair.name:ClearAllPoints()
        pair.name:SetPoint("LEFT", bar, "CENTER", x, 0)
        pair.target:ClearAllPoints()
        pair.target:SetPoint("RIGHT", bar, "CENTER", x, 0)
        target.plPlaceAnchor = nil
        target:ClearAllPoints()
        target:SetPoint("LEFT", pair.span, "CENTER", pair.gap / 2, db.targetOffsetY)
        target:SetJustifyH("LEFT")
        SyncCenteredPair(bar)
    elseif db.targetPosition == "AFTERNAME" then
        local target = bar.target
        target.plPlaceAnchor = nil
        target:ClearAllPoints()
        target:SetPoint("LEFT", bar.text, "RIGHT", 4 + db.targetOffsetX, db.targetOffsetY)
        target:SetJustifyH("LEFT")
    else
        bar.target:SetJustifyH("CENTER")
        ns.PlaceIcon(bar.target, bar, db.targetPosition, 2, db.targetOffsetX, db.targetOffsetY)
    end

    local interruptText = bar.interruptText
    ns.ApplyFont(interruptText, db.font, db.interruptSize, db.outline)
    ns.ApplyShadow(interruptText, db.shadow)
    local hit = db.interruptTextColor
    interruptText:SetTextColor(hit[1], hit[2], hit[3], hit[4])
    interruptText.plPlaceAnchor = nil
    interruptText:ClearAllPoints()
    local x, y = db.interruptOffsetX, db.interruptOffsetY
    if db.interruptPosition == "SPELL" then
        interruptText:SetJustifyH(db.textJustify)
        if db.textJustify == "RIGHT" then
            interruptText:SetPoint("RIGHT", bar, "RIGHT", -textRightInset + x, y)
        elseif db.textJustify == "CENTER" then
            interruptText:SetPoint("CENTER", bar, "CENTER", (3 - textRightInset) / 2 + x, y)
        else
            interruptText:SetPoint("LEFT", bar, "LEFT", 3 + x, y)
        end
    else
        interruptText:SetJustifyH("CENTER")
        ns.PlaceIcon(interruptText, bar, db.interruptPosition, 2, x, y)
    end

    if castingBars[bar] and plate.unit then
        local s = settings[plate.state]
        if s.showGlow then
            bar.glow:SetAlphaFromBoolean(bar.isImportant, 1, 0)
        end
        bar.target:SetTextColor(TargetTextColor(s, plate.unit))
        PaintKick(bar, bar.castIcon)
    end
    MeasureCast(bar)
    ApplyFill(bar)
end

function Castbar:RefreshBoss(plate)
    local bar = plate.castbar
    if FOREVER and bar and castingBars[bar] then
        ApplyStandout(bar)
    end
end

function Castbar:Reposition(plate)
    if not plate.castbar then return end
    local db = ns.DB.views[plate.state].castbar
    self:Style(plate, db)
end

function Castbar:Enable(plate, unit)
    self:Refresh(plate, unit)
end

local function SetCasting(plate, casting)
    plate.casting = casting
    ns.Driver:CastChanged(plate)
    ns.Scaling:Apply(plate)
    ns.Elements.Name:RefreshShown(plate)
    if plate.rangeAlpha ~= 1 then
        ns.Driver:RefreshAlpha(plate)
    end
end

function Castbar:Disable(plate)
    local bar = plate.castbar
    if not bar:IsShown() and not bar.holding and bar.duration == nil then
        return
    end
    bar.holdUntil = nil
    if bar:IsShown() and not bar.holding then
        bar.stoppedAt = GetTime()
    end
    bar.holding = false
    bar.interruptFlash.anim:Stop()
    bar.interruptFlash:Hide()
    bar.interrupted:Hide()
    bar.interruptText:Hide()
    bar:SetScript("OnUpdate", nil)
    bar.timerBinding:SetEnabled(false)
    bar.duration = nil
    bar.castLength = nil
    bar.castIcon = nil
    bar.kickClip:Hide()
    bar.mustStop:SetAlpha(0)
    TrackCasting(bar, false)
    if plate.casting then
        SetCasting(plate, false)
    end
    bar:Hide()
    TargetShownChanged(plate)
end

local function NameFromGUID(guid)
    if UnitNameFromGUID then
        return UnitNameFromGUID(guid)
    end
    if GetPlayerInfoByGUID then
        return (select(6, GetPlayerInfoByGUID(guid)))
    end
end

local function ClassFromGUID(guid)
    if UnitClassFromGUID then
        return (select(2, UnitClassFromGUID(guid)))
    end
    if GetPlayerInfoByGUID then
        return (select(2, GetPlayerInfoByGUID(guid)))
    end
end

local function ColoredName(name, class, s)
    local color = s.interruptClassColor and ns.ClassColor(class)
    if color then
        return color:WrapTextInColorCode(name)
    end
    return name
end

local function WriteInterrupter(text, s, name)
    if s.interruptFormat == "name" then
        text:SetText(name)
    else
        text:SetFormattedText(INTERRUPTED_BY, name)
    end
end

local function SecretClassColor(guid)
    local ok, class = pcall(ClassFromGUID, guid)
    if not ok then return nil end
    return ns.ClassColor(class, true)
end

local function WriteSecretInterrupter(text, s, name, guid)
    local color = s.interruptClassColor and SecretClassColor(guid)
    if not color then
        WriteInterrupter(text, s, name)
        return
    end
    local ok, wrapped = pcall(color.WrapTextInColorCode, color, name)
    if ok then
        WriteInterrupter(text, s, wrapped)
        return
    end
    WriteInterrupter(text, s, name)
    text:SetTextColor(color.r, color.g, color.b, 1)
end

local function InterruptText(text, interruptedBy, s)
    local hit = s.interruptTextColor
    text:SetTextColor(hit[1], hit[2], hit[3], hit[4])
    if s.interruptFormat == "label" or (not issecretvalue(interruptedBy) and interruptedBy == nil) then
        text:SetText(INTERRUPTED_TEXT)
        return
    end
    local name = NameFromGUID(interruptedBy)
    if issecretvalue(name) or issecretvalue(interruptedBy) then
        WriteSecretInterrupter(text, s, name, interruptedBy)
        return
    end
    if not name or name == "" then
        text:SetText(INTERRUPTED_TEXT)
        return
    end
    WriteInterrupter(text, s, ColoredName(name, ClassFromGUID(interruptedBy), s))
end

function Castbar:ShowInterrupted(plate, interruptedBy)
    local bar = plate.castbar
    local s = settings[plate.state]
    TrackCasting(bar, false)
    bar:SetScript("OnUpdate", nil)
    bar.timerBinding:SetEnabled(false)
    bar.timer:Hide()
    bar.target:Hide()
    bar.spark:Hide()
    bar.kickClip:Hide()
    bar.glow:SetAlpha(0)
    bar.interrupted:Show()
    bar:Show()
    TargetShownChanged(plate)
    local flash = bar.interruptFlash
    flash.anim:Stop()
    if s.interruptFlash then
        flash:Show()
        flash.anim:Play()
    else
        flash:Hide()
    end
    if not s.interruptKeepName then
        bar.text:SetText("")
    end
    SyncCenteredPair(bar)
    if not pcall(InterruptText, bar.interruptText, interruptedBy, s) then
        bar.interruptText:SetText(INTERRUPTED_TEXT)
    end
    bar.interruptText:Show()
    bar.holding = true
    if plate.casting then
        SetCasting(plate, false)
    end
    bar.holdUntil = GetTime() + s.interruptHold
    C_Timer.After(s.interruptHold, bar.holdCallback)
end

local HOLD_BREAKERS = {
    UNIT_SPELLCAST_START = true,
    UNIT_SPELLCAST_CHANNEL_START = true,
    UNIT_SPELLCAST_EMPOWER_START = true,
}

function Castbar:OnEvent(plate, event, unit, _, _, _, interruptedBy)
    local s = settings[plate.state]
    local bar = plate.castbar
    local recent = bar:IsShown() or (bar.stoppedAt ~= nil and GetTime() - bar.stoppedAt < 0.3)
    if s.showInterrupter and recent then
        local named = issecretvalue(interruptedBy) or interruptedBy ~= nil
        if bar.holding and not named and (event == "UNIT_SPELLCAST_INTERRUPTED" or event == "UNIT_SPELLCAST_CHANNEL_STOP") then
            return
        end
        if event == "UNIT_SPELLCAST_INTERRUPTED" then
            self:ShowInterrupted(plate, interruptedBy)
            return
        elseif event == "UNIT_SPELLCAST_CHANNEL_STOP" and (issecretvalue(interruptedBy) or interruptedBy ~= nil) then
            self:ShowInterrupted(plate, interruptedBy)
            return
        end
    end
    if plate.castbar.holding and not HOLD_BREAKERS[event] then
        return
    end
    if event == "UNIT_SPELLCAST_INTERRUPTIBLE" then
        plate.castbar.notInterruptible = false
        ApplyFill(plate.castbar)
        UpdateKickMarker(plate.castbar)
    elseif event == "UNIT_SPELLCAST_NOT_INTERRUPTIBLE" then
        plate.castbar.notInterruptible = true
        ApplyFill(plate.castbar)
        UpdateKickMarker(plate.castbar)
    else
        self:Refresh(plate, unit, event == "UNIT_SPELLCAST_STOP" or event == "UNIT_SPELLCAST_FAILED")
    end
end

function Castbar:Refresh(plate, unit, ending)
    local bar = plate.castbar
    if bar.holding then
        bar.holding = false
        bar.holdUntil = nil
        bar.interruptFlash.anim:Stop()
        bar.interruptFlash:Hide()
        bar.interrupted:Hide()
        bar.interruptText:Hide()
    end
    local s = settings[plate.state]
    local name, _, texture, startMs, endMs, isTradeskill, _, notInterruptible, spellID = UnitCastingInfo(unit)
    local duration, direction
    local normalCast = isTradeskill ~= nil

    if isTradeskill ~= nil then
        duration = UnitCastingDuration(unit)
        direction = ELAPSED
    else
        if ending and not bar.channel then
            self:Disable(plate)
            return
        end
        local isEmpowered
        name, _, texture, startMs, endMs, isTradeskill, notInterruptible, spellID, isEmpowered = UnitChannelInfo(unit)
        if isTradeskill == nil then
            self:Disable(plate)
            return
        end
        if isEmpowered then
            duration = UnitEmpoweredChannelDuration(unit, true)
            direction = ELAPSED
        else
            duration = UnitChannelDuration(unit)
            direction = REMAINING
        end
    end
    local channel = direction == REMAINING
    if s.drain and normalCast then
        direction = REMAINING
    end

    if not issecretvalue(notInterruptible) and not notInterruptible then
        notInterruptible = false
    end
    bar.notInterruptible = notInterruptible
    bar.channel = channel
    bar.drains = direction == REMAINING
    local important = not FOREVER and IsSpellImportant(spellID)
    bar.isImportant = important
    bar.castIcon = texture
    PaintKick(bar, texture)
    bar.castLength = normalCast and not issecretvalue(duration) and duration or nil
    MeasureCast(bar)
    ApplyFill(bar)

    if s.showGlow then
        bar.glow:SetAlphaFromBoolean(important, 1, 0)
    elseif not FOREVER then
        bar.glow:SetAlpha(0)
    end

    if s.showTarget and UnitShouldDisplaySpellTargetName(unit) then
        bar.target:SetText(UnitSpellTargetName(unit))
        bar.target:SetTextColor(TargetTextColor(s, unit))
        bar.target:Show()
    else
        bar.target:Hide()
    end

    bar.icon.art:SetTexture(texture)
    if s.showSpellName then
        bar.text:SetText(name)
    else
        bar.text:SetText("")
    end
    SyncCenteredPair(bar)

    if not issecretvalue(duration) and duration then
        bar:SetScript("OnUpdate", nil)
        bar:SetTimerDuration(duration, nil, direction)
        bar.duration = duration
        bar.timerBinding:SetDuration(duration)
        bar.timerBinding:SetEnabled(s.showTimer)
        bar.timer:SetShown(s.showTimer)
    else
        bar:SetMinMaxValues(startMs, endMs)
        bar:SetValue(GetTime() * 1000)
        bar:SetScript("OnUpdate", FallbackOnUpdate)
        bar.duration = nil
        bar.timerBinding:SetEnabled(false)
        bar.timer:Hide()
    end

    bar.spark:SetShown(s.showSpark)
    TrackCasting(bar, true)
    if not plate.casting then
        ns.Fire("CAST_START", unit, plate)
        SetCasting(plate, true)
    end
    UpdateKickMarker(bar)
    bar:Show()
    TargetShownChanged(plate)
end

function Castbar:Preview(plate, state)
    local bar = plate.castbar
    local cast = state.cast
    local s = settings[plate.state]
    if not cast then
        self:Disable(plate)
        return
    end

    bar:SetScript("OnUpdate", nil)
    bar.timerBinding:SetEnabled(false)
    bar:SetMinMaxValues(0, 1)
    bar:SetValue((s.drain and not cast.channel) and (1 - cast.progress) or cast.progress)
    local interrupted = cast.interrupted and s.showInterrupter
    bar.shieldIcon:SetAlpha((s.shieldIcon and cast.notInterruptible) and 1 or 0)
    if s.showCasts == "interruptible" then
        bar:SetAlpha(cast.notInterruptible and 0 or 1)
    elseif s.showCasts == "important" then
        bar:SetAlpha(cast.important and 1 or 0)
    else
        bar:SetAlpha(1)
    end
    bar.interrupted:SetShown(interrupted)

    PaintKick(bar, cast.kickIcon)
    local texture = bar:GetStatusBarTexture()
    local fill
    if cast.important then
        fill = cast.onCooldown and s.importantNotReady or s.importantReady
    else
        fill = cast.onCooldown and s.notReady or s.ready
    end
    SetColor(texture, fill)
    PaintPlainSteps(bar, fill[1], fill[2], fill[3])
    bar.shield:SetColorTexture(s.uninterruptible[1], s.uninterruptible[2], s.uninterruptible[3], 1)
    bar.shield:SetAlpha(cast.notInterruptible and (s.uninterruptible[4] or 1) or 0)
    bar.mustStop:SetAlpha(cast.important and 1 or 0)
    bar.mustStop.fill:SetColorTexture(s.importantUninterruptible[1], s.importantUninterruptible[2], s.importantUninterruptible[3], 1)
    bar.mustStop.fill:SetAlpha(cast.notInterruptible and (s.importantUninterruptible[4] or 1) or 0)
    if s.showKickMarker and not cast.notInterruptible then
        bar.kickClip:Show()
        bar.kickLine:SetAlpha(1)
        SizeKickLine(bar)
        PointMarker(bar, false)
        bar.kickPositioner:SetMinMaxValues(0, 1)
        bar.kickPositioner:SetValue(cast.progress)
        bar.kickMarker:SetMinMaxValues(0, 1)
        bar.kickMarker:SetValue(0.25)
    else
        bar.kickClip:Hide()
    end
    bar.glow:SetAlpha((s.showGlow and cast.important) and 1 or 0)
    if FOREVER then
        local boss = s.bossCast and state.mobType == "boss" and not state.isFriendly
        local kind = boss and "boss" or (s.longCast and cast.long and "long") or nil
        local color = kind == "boss" and s.bossColor or s.longColor
        PaintStandout(bar, kind, color[4] or 1, color[4] or 1)
        if kind then
            local shown = cast.onCooldown and s.notReady or color
            SetColor(bar.standout, shown)
            PaintStandoutSteps(bar, color[4] or 1, shown[1], shown[2], shown[3])
        end
    end

    plate.casting = true
    ns.Scaling:Apply(plate)
    bar.spark:SetShown(s.showSpark)
    bar.icon.art:SetTexture(cast.kickIcon or cast.icon)
    bar.text:SetText(s.showSpellName and cast.name or "")
    bar.timer:SetText(cast.timer)
    bar.timer:SetShown(s.showTimer and not interrupted)
    bar.interruptText:SetShown(interrupted)
    if interrupted then
        if not s.interruptKeepName then
            bar.text:SetText("")
        end
        if s.interruptFormat == "label" then
            bar.interruptText:SetText(INTERRUPTED_TEXT)
        else
            WriteInterrupter(bar.interruptText, s, ColoredName(UnitName("player") or "", UnitClassBase("player"), s))
        end
        bar.kickClip:Hide()
        bar.glow:SetAlpha(0)
        bar.spark:Hide()
    end
    local flash = bar.interruptFlash
    local flashKey = interrupted and s.interruptFlash and flash.key or nil
    if flashKey ~= bar.previewFlashKey then
        bar.previewFlashKey = flashKey
        flash.anim:Stop()
        if flashKey then
            flash:Show()
            flash.anim:Play()
        else
            flash:Hide()
        end
    end

    if s.showTarget and cast.target and not interrupted then
        bar.target:SetText(cast.target)
        local color = s.targetClassColor and RAID_CLASS_COLORS and RAID_CLASS_COLORS[cast.targetClass or UnitClassBase("player")]
        if color then
            bar.target:SetTextColor(color.r, color.g, color.b, s.targetColor[4])
        else
            bar.target:SetTextColor(s.targetColor[1], s.targetColor[2], s.targetColor[3], s.targetColor[4])
        end
        bar.target:Show()
    else
        bar.target:Hide()
    end
    SyncCenteredPair(bar)

    bar:Show()
    TargetShownChanged(plate)
end

if ns.OnRepixel then
    ns.OnRepixel(function(plate)
        if plate.castJoined and plate.built and plate.built[Castbar] then
            local look = ns.DB.views[plate.state]
            if look then
                Castbar:Style(plate, look.castbar)
            end
        end
    end)
end

ns.Driver:RegisterElement(Castbar)
