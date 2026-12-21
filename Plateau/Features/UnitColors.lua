local _, ns = ...

local L = ns.L

local UnitIsTapDenied = UnitIsTapDenied
local UnitIsPlayer = UnitIsPlayer
local UnitClassBase = UnitClassBase
local UnitIsBossMob = UnitIsBossMob
local UnitIsLieutenant = UnitIsLieutenant
local UnitClassification = UnitClassification
local UnitPowerType = UnitPowerType
local UnitReaction = UnitReaction
local UnitAffectingCombat = UnitAffectingCombat
local UnitThreatSituation = UnitThreatSituation
local issecretvalue = issecretvalue
local UnitGroupRolesAssigned, GetPartyAssignment = UnitGroupRolesAssigned, GetPartyAssignment
local UnitInParty, UnitInRaid, pcall = UnitInParty, UnitInRaid, pcall

local MANA = Enum.PowerType.Mana
local FOREVER = ns.flavor == "forever"

local UnitColors = CreateFrame("Frame")
ns.UnitColors = UnitColors

local cfgs = {}
local isTank = false
local inInstance = false
local inRaid = false

local function Unpack(color)
    return color[1], color[2], color[3], color[4]
end

function UnitColors:Configure(db, state)
    cfgs[state] = db
end

local ORDER = { "boss", "lieutenant", "higher", "trivial", "caster", "elite" }
local BOSS_UNITS = { "boss1", "boss2", "boss3", "boss4", "boss5" }
local UnitIsUnit = UnitIsUnit
local UnitExists = UnitExists

local function IsBossUnit(unit)
    for i = 1, #BOSS_UNITS do
        local boss = BOSS_UNITS[i]
        local exists = UnitExists(boss)
        if not issecretvalue(exists) and exists then
            local ok, same = pcall(UnitIsUnit, unit, boss)
            if ok and not issecretvalue(same) and same then
                return true
            end
        end
    end
    return false
end

local UnitEffectiveLevel = UnitEffectiveLevel

local function Levels(unit)
    local level = UnitEffectiveLevel(unit)
    if issecretvalue(level) or not level then
        return false, false, false
    end
    if level <= 0 then
        return true, true, false
    end
    local mine = UnitEffectiveLevel("player")
    if issecretvalue(mine) or mine == nil then
        return false, false, false
    end
    return false, level > mine, level >= mine + 2
end

function UnitColors:MobType(unit, flags)
    local classification = UnitClassification(unit)
    local powerType = UnitPowerType(unit)
    local elite = classification == "elite" or classification == "rareelite"
    local skull, above, twoAbove = Levels(unit)
    local bossByLevel = elite and inInstance and (skull or (not inRaid and twoAbove))
    flags.boss = UnitIsBossMob(unit) == true or classification == "worldboss" or bossByLevel or IsBossUnit(unit)
    local openWorld = FOREVER and not inInstance
    flags.lieutenant = not openWorld and ((UnitIsLieutenant and UnitIsLieutenant(unit) == true and above) or (elite and twoAbove))
    flags.higher = not openWorld and elite and above
    flags.trivial = classification == "minus" or classification == "trivial"
    flags.caster = not issecretvalue(powerType) and powerType == MANA
    flags.elite = elite
    for i = 1, #ORDER do
        if flags[ORDER[i]] then
            return ORDER[i]
        end
    end
    if openWorld then
        return nil
    end
    flags.trivial = true
    return "trivial"
end

function UnitColors:ClearMobType(flags)
    for i = 1, #ORDER do
        flags[ORDER[i]] = false
    end
end

local targetTokens = setmetatable({}, { __index = function(tokens, unit)
    local token = unit .. "target"
    tokens[unit] = token
    return token
end })

local otherTanks = {}
local TANK_CLASSES = { WARRIOR = true, DRUID = true, PALADIN = true }
local UnitClass = UnitClass

local function TankClass(token)
    local _, class = UnitClass(token)
    return not issecretvalue(class) and TANK_CLASSES[class] == true
end

local tankedBefore = {}
local rosterGuid = {}
local playerAura
local OWN_TANK_FORMS = { [5] = true, [8] = true, [18] = true }
local OWN_FORM_CLASSES = { WARRIOR = true, DRUID = true }

local function TankKey(token)
    local guid = UnitGUID(token)
    if issecretvalue(guid) then return rosterGuid[token] end
    return guid or rosterGuid[token]
end

local function OwnStance()
    local _, class = UnitClass("player")
    if issecretvalue(class) then return nil end
    if OWN_FORM_CLASSES[class] and GetShapeshiftFormID then
        local form = GetShapeshiftFormID()
        if issecretvalue(form) then return nil end
        return OWN_TANK_FORMS[form] == true
    end
    if class == "PALADIN" and C_UnitAuras and C_UnitAuras.GetPlayerAuraBySpellID then
        local ok, aura = pcall(C_UnitAuras.GetPlayerAuraBySpellID, 25780)
        if not ok or issecretvalue(aura) then return nil end
        return aura ~= nil
    end
    return nil
end

local function ReadTankAura(token)
    if not UnitHasEffectivelyTankAura then return nil end
    local ok, has = pcall(UnitHasEffectivelyTankAura, token)
    if not ok or issecretvalue(has) then return nil end
    return has == true
end

local function TankAura(token)
    if not UnitHasEffectivelyTankAura then return nil end
    local has = ReadTankAura(token)
    local mine = UnitIsUnit(token, "player")
    if not issecretvalue(mine) and mine then
        if has == nil then
            local own = OwnStance()
            if own ~= nil then playerAura = own end
            return playerAura
        end
        playerAura = has
        return has
    end
    if has then
        local key = TankKey(token)
        if key then tankedBefore[key] = true end
    end
    return has
end

local function ForeverTank(token)
    return TankClass(token) and TankAura(token) == true
end

local function AssignedTank(token)
    local role = UnitGroupRolesAssigned(token)
    if issecretvalue(role) then return nil end
    if role == "TANK" then return true end
    if role == "DAMAGER" or role == "HEALER" then return false end
    if GetPartyAssignment then
        local assigned = GetPartyAssignment("MAINTANK", token)
        if not issecretvalue(assigned) and assigned == true then return true end
    end
    return nil
end

local function ForeverOtherTank(token)
    if not TankClass(token) then return false end
    local assigned = AssignedTank(token)
    if assigned ~= nil then return assigned end
    local aura = TankAura(token)
    if aura ~= nil then return aura end
    local key = TankKey(token)
    return key ~= nil and tankedBefore[key] == true
end

local function IsTank(token)
    if ns.flavor == "forever" then
        return ForeverTank(token)
    end
    local role = UnitGroupRolesAssigned(token)
    if not issecretvalue(role) and role == "TANK" then return true end
    if GetPartyAssignment then
        local assigned = GetPartyAssignment("MAINTANK", token)
        return not issecretvalue(assigned) and assigned == true
    end
    return false
end

local function TankCandidate(token)
    if ns.flavor == "forever" then
        return TankClass(token)
    end
    return IsTank(token)
end

local function UpdateTanks()
    wipe(otherTanks)
    wipe(rosterGuid)
    if not IsInGroup() then wipe(tankedBefore) end
    local prefix = IsInRaid() and "raid" or "party"
    for i = 1, GetNumGroupMembers() do
        local token = prefix .. i
        local exists, mine = UnitExists(token), UnitIsUnit(token, "player")
        if not issecretvalue(exists) and exists and not issecretvalue(mine) and not mine and TankCandidate(token) then
            otherTanks[#otherTanks + 1] = token
            local guid = UnitGUID(token)
            if not issecretvalue(guid) then rosterGuid[token] = guid end
            if ns.flavor == "forever" then TankAura(token) end
        end
    end
end

local function HeldByOtherTank(unit)
    local live = ns.flavor == "forever"
    for i = 1, #otherTanks do
        local token = otherTanks[i]
        local status = UnitThreatSituation(token, unit)
        if not issecretvalue(status) and status == 3 and (not live or ForeverOtherTank(token)) then
            return true
        end
    end
    local target = targetTokens[unit]
    if live then
        local exists = UnitExists(target)
        if issecretvalue(exists) or not exists then return false end
        for i = 1, #otherTanks do
            local token = otherTanks[i]
            local same = UnitIsUnit(target, token)
            if not issecretvalue(same) and same then
                return ForeverOtherTank(token)
            end
        end
        return false
    end
    if not IsTank(target) then return false end
    local mine = UnitIsUnit(target, "player")
    return not issecretvalue(mine) and not mine
end

local function LooseOnGroupMember(unit)
    local target = targetTokens[unit]
    local exists = UnitExists(target)
    if issecretvalue(exists) or not exists then return false end
    local mine = UnitIsUnit(target, "player")
    if issecretvalue(mine) or mine then return false end
    local inParty, inRaid = UnitInParty(target), UnitInRaid(target)
    if issecretvalue(inParty) or issecretvalue(inRaid) then return false end
    return inParty == true or inRaid ~= nil
end

local function OffTankColor(cfg)
    if cfg.showOffTank then
        return cfg.offTankColor
    end
    return cfg.showThreatGood and cfg.threatGood or nil
end

local function TargetColor(cfg, unit)
    local target = targetTokens[unit]
    local exists = UnitExists(target)
    if issecretvalue(exists) or not exists then return nil end
    local mine = UnitIsUnit(target, "player")
    if issecretvalue(mine) then
        if isTank and HeldByOtherTank(unit) then return OffTankColor(cfg) end
        return nil
    end
    if isTank then
        if mine then return cfg.showThreatGood and cfg.threatGood or nil end
        if HeldByOtherTank(unit) then return OffTankColor(cfg) end
        if LooseOnGroupMember(unit) then return cfg.threatBad end
        return nil
    end
    if mine then return cfg.threatBad end
    return cfg.showThreatGood and cfg.threatGood or nil
end

local function ThreatColor(cfg, unit)
    local status = UnitThreatSituation("player", unit)
    if issecretvalue(status) then return TargetColor(cfg, unit) end
    if isTank then
        if status == nil then
            if HeldByOtherTank(unit) then
                return OffTankColor(cfg)
            end
            if LooseOnGroupMember(unit) then
                return cfg.threatBad
            end
            return nil
        end
        if status == 3 then
            return cfg.showThreatGood and cfg.threatGood or nil
        end
        if HeldByOtherTank(unit) then
            return OffTankColor(cfg)
        end
        if status == 1 or status == 2 then
            return cfg.showThreatWarning and cfg.threatWarning or nil
        end
        return cfg.threatBad
    end
    if status == 3 then
        return cfg.threatBad
    elseif status == 1 or status == 2 then
        return cfg.showThreatWarning and cfg.threatWarning or nil
    end
    return cfg.showThreatGood and cfg.threatGood or nil
end

local COLOR_KEYS = {}
for i = 1, #ORDER do
    COLOR_KEYS[ORDER[i]] = ORDER[i] .. "Color"
end

local function MobTypeColor(cfg, flags, previewing)
    if FOREVER or not cfg.mobTypes or not flags then return nil end
    if cfg.mobTypesInstancesOnly and not inInstance and not previewing then return nil end
    for i = 1, #ORDER do
        local mobType = ORDER[i]
        if flags[mobType] and cfg[mobType] then
            return cfg[COLOR_KEYS[mobType]]
        end
    end
end

local previewFlags = {}

local function PreviewFlags(state)
    for i = 1, #ORDER do
        previewFlags[ORDER[i]] = false
    end
    if state.mobType then
        previewFlags[state.mobType] = true
        previewFlags.elite = state.classification == "elite" or state.classification == "rareelite"
    end
    return previewFlags
end

local function ReactionColor(cfg, reaction)
    if issecretvalue(reaction) or not cfg.customReaction or not reaction then return nil end
    if reaction <= 3 then
        return cfg.hostile
    elseif reaction == 4 then
        return cfg.neutral
    end
    return cfg.friendly
end

function UnitColors:IsCompanion(unit)
    if UnitIsPlayer(unit) then return false end
    local inParty = UnitInParty(unit)
    return not issecretvalue(inParty) and inParty == true
end

local UnitGUID = UnitGUID
local UnitClassFromGUID = UnitClassFromGUID

function UnitColors:PlayerClass(unit)
    local class = UnitClassBase(unit)
    if not issecretvalue(class) and class then
        return class
    end
    if not (UnitGUID and UnitClassFromGUID) then return nil end
    local ok, guid = pcall(UnitGUID, unit)
    if not ok or issecretvalue(guid) then return nil end
    local found, _, file = pcall(UnitClassFromGUID, guid)
    if found and not issecretvalue(file) and file then
        return file
    end
    return nil
end

function UnitColors:SecretClassColor(unit)
    if not (C_ClassColor and C_ClassColor.GetClassColor) then return nil end
    local class = UnitClassBase(unit)
    if not issecretvalue(class) then return nil end
    local ok, color = pcall(C_ClassColor.GetClassColor, class)
    if ok and color then
        return color.r, color.g, color.b, true
    end
    return nil
end

function UnitColors:ClassColor(cfg, unit, soft)
    if not cfg.classColors or not RAID_CLASS_COLORS then return nil end
    local class = self:PlayerClass(unit)
    if not class then
        local r, g, b, ok = self:SecretClassColor(unit)
        if ok then
            return r, g, b, 1, nil, true
        end
        return nil
    end
    local color = RAID_CLASS_COLORS[class]
    if color then
        return color.r, color.g, color.b, 1, soft
    end
end

function UnitColors:ThreatFor(plate, unit)
    local cfg = cfgs[plate.state]
    if not cfg or not cfg.threat or plate.isFriendly then return false end
    local fighting = UnitAffectingCombat(unit)
    if issecretvalue(fighting) or not fighting then return false end
    return ThreatColor(cfg, unit) or false
end

function UnitColors:IsTank()
    return isTank
end

function UnitColors:TankAura()
    return TankAura("player")
end

function UnitColors:Threat(cfg, unit)
    local color = ThreatColor(cfg, unit)
    if color then
        return color[1], color[2], color[3], color[4]
    end
end

function UnitColors:Resolve(plate, unit)
    local cfg = cfgs[plate.state]
    if cfg.showTapped and UnitIsTapDenied(unit) then
        return Unpack(cfg.tapped)
    end

    if plate.isFriendly then
        if UnitIsPlayer(unit) then
            return self:ClassColor(cfg, unit)
        end
        if self:IsCompanion(unit) then
            local r, g, b, a, soft, hidden = self:ClassColor(cfg, unit)
            if hidden or r then
                return r, g, b, a, soft, hidden
            end
        end
        local color = ReactionColor(cfg, UnitReaction(unit, "player"))
        if color then
            return Unpack(color)
        end
        return nil
    end

    if cfg.threat and cfg.threatDisplay ~= "border" and UnitAffectingCombat(unit) then
        local color = ThreatColor(cfg, unit)
        if color then
            return Unpack(color)
        end
    end

    if UnitIsPlayer(unit) then
        local r, g, b, a, soft, hidden = self:ClassColor(cfg, unit, true)
        if hidden or r then
            return r, g, b, a, soft, hidden
        end
    else
        local color = MobTypeColor(cfg, plate.mobFlags)
        if color then
            return color[1], color[2], color[3], color[4], true
        end
    end

    local color = ReactionColor(cfg, UnitReaction(unit, "player"))
    if color then
        return color[1], color[2], color[3], color[4], true
    end
end

local MOB_LABELS = {
    boss = { label = "Bosses" },
    lieutenant = { label = "Lieutenants" },
    higher = { label = "Higher-level elites" },
    trivial = { label = "Other enemies" },
    caster = { label = "Casters" },
    elite = { label = "Other elites" },
}

function UnitColors:Explain(plate, unit)
    local cfg = cfgs[plate.state]
    if cfg.showTapped and UnitIsTapDenied(unit) then
        return L["tapped by another player (Colors: Tapped by another player)"]
    end
    local reaction = UnitReaction(unit, "player")
    local function Reaction()
        if issecretvalue(reaction) then
            return L["game reaction color (reaction hidden)"]
        end
        if cfg.customReaction then
            local kind = (reaction or 0) <= 3 and L["Hostile"] or reaction == 4 and L["Neutral"] or L["Friendly"]
            return L["reaction %s: your %s color (Colors: Reaction colors)"]:format(tostring(reaction), kind)
        end
        local kind = (reaction or 0) <= 3 and L["hostile"] or reaction == 4 and L["neutral"] or L["friendly"]
        return L["reaction %s: the game's %s color (Colors: Custom reaction colors is off)"]:format(tostring(reaction), kind)
    end
    if plate.isFriendly then
        return L["friendly plate: %s"]:format(Reaction())
    end
    if cfg.threat and cfg.threatDisplay ~= "border" and UnitAffectingCombat(unit) and ThreatColor(cfg, unit) then
        return L["threat color (Threat: Threat colors)"]
    end
    if UnitIsPlayer(unit) then
        if cfg.classColors then
            if self:PlayerClass(unit) then
                return L["enemy player: class color"]
            end
            local _, _, _, hidden = self:SecretClassColor(unit)
            if hidden then
                return L["enemy player: class color (class hidden by the game, passed straight to the bar)"]
            end
            return L["enemy player: class unavailable, so %s"]:format(Reaction())
        end
        return Reaction()
    end
    if FOREVER then
        return Reaction()
    end
    if cfg.mobTypes and not (cfg.mobTypesInstancesOnly and not inInstance) then
        for i = 1, #ORDER do
            local mobType = ORDER[i]
            if plate.mobFlags and plate.mobFlags[mobType] and cfg[mobType] then
                local label = L[MOB_LABELS[mobType].label]
                return L["enemy type %s (Colors: %s)"]:format(label, label)
            end
        end
        local found = plate.mobType and MOB_LABELS[plate.mobType]
        if found then
            return L["enemy type %s, but its box is off on the Colors page, so: %s"]:format(L[found.label], Reaction())
        end
    elseif not cfg.mobTypes then
        return L["Enemy type colors is off, so: %s"]:format(Reaction())
    else
        return L["enemy type colors are set to instances only, so: %s"]:format(Reaction())
    end
    return Reaction()
end

function UnitColors:PreviewThreat(state, cfg)
    local kind = state.threat
    if not kind or not cfg.threat or state.isPlayer then return nil end
    if kind == "warning" then
        return cfg.showThreatWarning and cfg.threatWarning or nil
    elseif kind == "good" then
        return cfg.showThreatGood and cfg.threatGood or nil
    end
    return cfg.threatBad
end

function UnitColors:ResolvePreview(state, plateState)
    local cfg = cfgs[plateState]
    if state.tapped and cfg.showTapped then
        return Unpack(cfg.tapped)
    end
    if state.isFriendly and not (state.class and cfg.classColors) then
        if cfg.customReaction then
            return Unpack(cfg.friendly)
        end
        return 0, 1, 0, 1
    end
    if state.class and cfg.classColors and RAID_CLASS_COLORS then
        local color = RAID_CLASS_COLORS[state.class]
        if color then
            return color.r, color.g, color.b, 1
        end
    end
    local threat = self:PreviewThreat(state, cfg)
    if threat and cfg.threatDisplay ~= "border" then
        return Unpack(threat)
    end
    if state.questColor and cfg.quest and not (cfg.questExcludeBoss and state.mobType == "boss") then
        return Unpack(cfg.questColor)
    end
    local color = MobTypeColor(cfg, PreviewFlags(state), true)
    if color then
        return Unpack(color)
    end
    color = ReactionColor(cfg, state.neutral and 4 or 2)
    if color then
        return Unpack(color)
    end
    return 1, 0, 0, 1
end

local TANK_FORMS = { [5] = true, [8] = true, [18] = true }
local RIGHTEOUS_FURY = 25780
local playerClass = UnitClass and select(2, UnitClass("player"))
local hasSpecRole = false

local function TankStance()
    local form = GetShapeshiftFormID and GetShapeshiftFormID()
    if form and not issecretvalue(form) and TANK_FORMS[form] then return true end
    if playerClass == "PALADIN" and C_UnitAuras and C_UnitAuras.GetPlayerAuraBySpellID then
        local ok, aura = pcall(C_UnitAuras.GetPlayerAuraBySpellID, RIGHTEOUS_FURY)
        if ok and issecretvalue(aura) then return isTank end
        if ok and aura ~= nil then return true end
    end
    local role = UnitGroupRolesAssigned("player")
    return not issecretvalue(role) and role == "TANK"
end

local function UpdateRole()
    if ns.flavor == "forever" then
        hasSpecRole = false
        isTank = ForeverTank("player")
        return
    end
    local specIndex = C_SpecializationInfo.GetSpecialization()
    local role = specIndex and specIndex > 0 and select(5, C_SpecializationInfo.GetSpecializationInfo(specIndex))
    hasSpecRole = role == "TANK" or role == "HEALER" or role == "DAMAGER"
    if hasSpecRole then
        isTank = role == "TANK"
    else
        isTank = TankStance()
    end
end

local function StanceChanged()
    if hasSpecRole then return end
    local wasTank = isTank
    if ns.flavor == "forever" then
        isTank = ForeverTank("player")
    else
        isTank = TankStance()
    end
    if cfgs.enemy and wasTank ~= isTank then
        ns.Driver:RequestRestyle(true)
    end
end

local function ReadInstance()
    local zone = ns.Zone.Read()
    inInstance = (zone.inInstance and zone.type ~= "pvp" and zone.type ~= "arena") or zone.inDelve
    inRaid = zone.inInstance and zone.type == "raid"
end

local function Refresh()
    local wasTank, wasInInstance, wasInRaid = isTank, inInstance, inRaid
    UpdateRole()
    ReadInstance()
    if cfgs.enemy and (wasTank ~= isTank or wasInInstance ~= inInstance or wasInRaid ~= inRaid) then
        ns.Driver:RequestRestyle(true)
    end
end

local LATE_CHECKS = { 1, 4 }

UnitColors:RegisterEvent("PLAYER_ENTERING_WORLD")
UnitColors:RegisterEvent("ZONE_CHANGED_NEW_AREA")
if not C_EventUtils or not C_EventUtils.IsEventValid or C_EventUtils.IsEventValid("SCENARIO_UPDATE") then
    UnitColors:RegisterEvent("SCENARIO_UPDATE")
end
UnitColors:RegisterEvent("PLAYER_LEVEL_UP")
UnitColors:RegisterEvent("GROUP_ROSTER_UPDATE")
UnitColors:RegisterEvent("UPDATE_SHAPESHIFT_FORM")
if ns.flavor ~= "forever" then
    UnitColors:RegisterUnitEvent("PLAYER_SPECIALIZATION_CHANGED", "player")
    UnitColors:RegisterEvent("PLAYER_ROLES_ASSIGNED")
end
if playerClass == "PALADIN" or (ns.flavor == "forever" and TANK_CLASSES[playerClass]) then
    UnitColors:RegisterUnitEvent("UNIT_AURA", "player")
end
UnitColors:SetScript("OnEvent", function(_, event)
    if ns.disabled then return end
    if event == "UPDATE_SHAPESHIFT_FORM" or event == "UNIT_AURA" then
        StanceChanged()
        return
    end
    if event == "GROUP_ROSTER_UPDATE" or event == "PLAYER_ROLES_ASSIGNED" then
        UpdateTanks()
        StanceChanged()
        return
    end
    if event == "PLAYER_LEVEL_UP" then
        if cfgs.enemy then
            ns.Driver:RequestRestyle(true)
        end
        return
    end
    Refresh()
    if event == "PLAYER_ENTERING_WORLD" then
        UpdateTanks()
    end
    if event == "PLAYER_ENTERING_WORLD" or event == "ZONE_CHANGED_NEW_AREA" then
        for i = 1, #LATE_CHECKS do
            C_Timer.After(LATE_CHECKS[i], Refresh)
        end
    end
end)
