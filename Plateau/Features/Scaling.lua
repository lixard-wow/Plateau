local _, ns = ...

local issecretvalue = issecretvalue
local min, abs = math.min, math.abs
local UnitAffectingCombat = UnitAffectingCombat

local settings = {}
local targetScale = 1
local selectedScale = 1
local follow = false
local sizeFactor, auraFactor = 1, 1

local FALLBACK_SCALES = { 0.8, 1, 1.25, 1.4, 1.6 }

local function PlateScale(index)
    local scales = NamePlateConstants and NamePlateConstants.NAME_PLATE_SCALES
    local entry = scales and scales[index]
    return entry and entry.vertical or FALLBACK_SCALES[index] or 1
end

local function ReadBlizzardSizes()
    local size = tonumber(C_CVar.GetCVar("nameplateSize")) or 1
    local defaultSize = tonumber(C_CVar.GetCVarDefault("nameplateSize")) or 1
    local aura = tonumber(C_CVar.GetCVar("nameplateAuraScale")) or 1
    local defaultAura = tonumber(C_CVar.GetCVarDefault("nameplateAuraScale")) or 1
    return PlateScale(size) / PlateScale(defaultSize), aura / (defaultAura > 0 and defaultAura or 1)
end

local function PlaceLevel(plate)
    local baseLevel, current = plate.base:GetFrameLevel(), plate:GetFrameLevel()
    if issecretvalue(baseLevel) or issecretvalue(current) then return end
    local level = baseLevel + 1
    if current ~= level then
        plate:SetFrameLevel(level)
    end
end

local Scaling = {
    key = "scaling",
    nameOnly = true,
}
ns.Scaling = Scaling

function Scaling:AuraFactor()
    return follow and auraFactor or 1
end

function Scaling:SetTargetScale(scale)
    targetScale = scale
end

local function ReadSelected()
    return tonumber(C_CVar.GetCVar("nameplateSelectedScale")) or 1
end

function Scaling:RefreshBlizzardScale()
    selectedScale = ReadSelected()
end

local smoothScale = false

local animating = {}
local animator = CreateFrame("Frame")
animator:Hide()
animator:SetScript("OnUpdate", function(self, elapsed)
    local step = min(1, elapsed * 12)
    local any = false
    for plate in pairs(animating) do
        local goal = plate.appliedScale
        if not goal then
            animating[plate] = nil
        else
            local current = plate.shownScale or goal
            current = current + (goal - current) * step
            local done = abs(goal - current) < 0.002 or not plate.active
            if done then
                current = goal
                animating[plate] = nil
            else
                any = true
            end
            plate.shownScale = current
            plate:SetScale(current)
            if done and ns.RepixelPlate then
                ns.RepixelPlate(plate)
            end
        end
    end
    if not any then
        self:Hide()
    end
end)

local function SetPlateScale(plate, net)
    if smoothScale and not plate.preview and plate.shownScale then
        animating[plate] = true
        animator:Show()
        return
    end
    animating[plate] = nil
    plate.shownScale = net
    plate:SetScale(net)
    if not plate.preview and ns.RepixelPlate then
        ns.RepixelPlate(plate)
    end
end

function Scaling:Apply(plate)
    local scale = 1
    local s = settings[plate.state]
    if s and not plate.isFriendly and not plate.isPlayer and self.enabledIn[plate.state] then
        scale = s[plate.mobType or "trivial"] or 1
    end
    if s and s.combatEnabled and not plate.isFriendly and not plate.isPlayer and plate.unit then
        scale = scale * (UnitAffectingCombat(plate.unit) and s.combatScale or s.idleScale)
    end
    local steady = scale
    local blizzard = 1
    if plate.isTarget then
        blizzard = selectedScale > 0 and selectedScale or 1
        local target = targetScale * blizzard
        if not plate.isFriendly and target > scale then
            scale = target
        end
    end
    if s and plate.isFocus and s.focusGrow and s.focusScale > scale then
        scale = s.focusScale
    end
    if s and plate.casting and s.castPop and s.castScale > scale then
        scale = s.castScale
    end
    if s and plate.isMouseover and s.mouseoverGrow and not plate.isFriendly and s.mouseoverScale > scale then
        scale = s.mouseoverScale
    end
    local size = 1
    if follow or plate.isFriendly then
        size = sizeFactor
    end
    if s and plate.isFriendly then
        size = size * (s.friendlyScale or 1)
    end
    scale = scale * size
    local net = plate.preview and 1 or scale / blizzard
    local stack = steady * size / blizzard
    if plate.appliedScale ~= net then
        plate.appliedScale = net
        SetPlateScale(plate, net)
    end
    if not plate.preview and plate.appliedStack ~= stack then
        plate.appliedStack = stack
        plate.stackRegion:SetScale(stack)
    end

    if plate.preview or not plate.base then
        return
    end
    PlaceLevel(plate)
end

function Scaling:Attach(plate)
    PlaceLevel(plate)
end

function Scaling:Reset(plate)
    animating[plate] = nil
    plate.appliedScale, plate.appliedStack, plate.shownScale = nil, nil, nil
end

function Scaling:Create()
end

function Scaling:Configure(db, state)
    local s = settings[state] or {}
    settings[state] = s
    s.boss = db.boss
    s.lieutenant = db.lieutenant
    s.higher = db.higher
    s.caster = db.caster
    s.elite = db.elite
    s.trivial = db.trivial
    s.focusGrow = db.focusGrow
    s.focusScale = db.focusScale
    s.castPop = db.castPop
    s.castScale = db.castScale
    s.combatEnabled = db.combatEnabled
    s.combatScale = db.combatScale
    s.idleScale = db.idleScale
    s.mouseoverGrow = db.mouseoverGrow == true
    s.mouseoverScale = db.mouseoverScale
    s.friendlyScale = db.friendlyScale
    if state == "enemy" then
        smoothScale = db.smooth == true
    end
end

function Scaling:Style()
end

function Scaling:Enable(plate)
    self:Apply(plate)
end

function Scaling:UsesCombat(state)
    local s = settings[state]
    return s ~= nil and s.combatEnabled == true
end

function Scaling:Disable(plate)
    self:Apply(plate)
end

function Scaling:Preview(plate)
    self:Apply(plate)
end

local MOB_TYPES = { "boss", "lieutenant", "higher", "caster", "elite", "trivial" }

function Scaling:Largest()
    local largest = 1
    for _, s in pairs(settings) do
        local scale = 1
        for _, key in ipairs(MOB_TYPES) do
            if (s[key] or 1) > scale then scale = s[key] end
        end
        if s.combatEnabled then
            scale = scale * math.max(s.combatScale or 1, s.idleScale or 1)
        end
        scale = math.max(scale, targetScale)
        if s.focusGrow then scale = math.max(scale, s.focusScale or 1) end
        if s.castPop then scale = math.max(scale, s.castScale or 1) end
        if s.mouseoverGrow then scale = math.max(scale, s.mouseoverScale or 1) end
        largest = math.max(largest, scale * (follow and sizeFactor or 1), sizeFactor * (s.friendlyScale or 1))
    end
    return largest
end

function ns.FriendlySizeRatio(plate)
    if plate.preview or plate.state ~= "friendly" then return 1 end
    local s = settings[plate.state]
    local friendly = sizeFactor * (s and s.friendlyScale or 1)
    local base = follow and sizeFactor or 1
    if friendly <= 0 or base <= 0 then return 1 end
    return friendly / base
end

function Scaling:Configured()
    follow = ns.DB.views.enemy.plate.followBlizzardSize == true
end

local watcher = CreateFrame("Frame")
watcher:RegisterEvent("PLAYER_LOGIN")
watcher:RegisterEvent("CVAR_UPDATE")
watcher:SetScript("OnEvent", function(_, event, name)
    if ns.disabled then return end
    if event == "CVAR_UPDATE" and name ~= "nameplateSize" and name ~= "nameplateAuraScale" and name ~= "nameplateSelectedScale" then return end
    local plate, aura = ReadBlizzardSizes()
    local selected = ReadSelected()
    if plate ~= sizeFactor or aura ~= auraFactor or selected ~= selectedScale then
        sizeFactor, auraFactor = plate, aura
        selectedScale = selected
        if ns.DB.views then
            ns.Driver:RequestRestyle(false)
        end
    end
end)

ns.Driver:RegisterElement(Scaling)
