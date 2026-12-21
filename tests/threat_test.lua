function IsInGroup() return GetNumGroupMembers() > 0 end
local secretGuid = false
function UnitGUID(unit) if secretGuid then return "secret" end return "guid-" .. tostring(unit) end
function issecretvalue(v) return v == "secret" end
function wipe(t) for k in pairs(t) do t[k] = nil end return t end
function UnitIsTapDenied() return false end
function UnitIsPlayer() return false end
function UnitAffectingCombat() return true end
function UnitReaction() return 2 end
function IsInInstance() return true, "party" end
function IsInRaid() return false end
function GetNumGroupMembers() return 3 end
local formID = "secret"
function GetShapeshiftFormID() return formID end
local roles = {}
function UnitGroupRolesAssigned(unit) return roles[unit] or "NONE" end
Enum = { PowerType = { Mana = 0 } }
C_SpecializationInfo = {
    GetSpecialization = function() return 1 end,
    GetSpecializationInfo = function() return nil, nil, nil, nil, "TANK" end,
}

local classes = { player = "WARRIOR", party1 = "WARRIOR", party2 = "ROGUE", party3 = "WARRIOR" }
local auras = { player = true, party1 = true }
local threat = {}
local mobTarget = nil
function UnitClass(unit)
    if unit == "nameplate1target" then unit = mobTarget end
    local class = unit and classes[unit]
    return class, class
end
function UnitHasEffectivelyTankAura(unit)
    if unit == "nameplate1target" then unit = mobTarget end
    return unit ~= nil and auras[unit] == true
end
function UnitThreatSituation(who) return threat[who] end
function UnitExists(unit)
    if unit == "nameplate1target" then return mobTarget ~= nil end
    return classes[unit] ~= nil
end
local secretSame = false
function UnitIsUnit(a, b)
    if a == "nameplate1target" then
        if secretSame then return "secret" end
        a = mobTarget
    end
    return a == b
end
function UnitInParty(unit)
    if unit == "nameplate1target" then unit = mobTarget end
    return unit == "party1" or unit == "party2" or unit == "party3"
end
function UnitInRaid() return nil end

local script
function CreateFrame()
    local f = {}
    function f:RegisterEvent() end
    function f:RegisterUnitEvent() end
    function f:SetScript(_, fn) script = fn end
    return f
end

local function check(c, m) print((c and "PASS " or "FAIL ") .. m) end

local restyles = 0
local ns = { flavor = "forever", Driver = { RequestRestyle = function() restyles = restyles + 1 end } }
assert(loadfile("Plateau/Core/Locale.lua"))("Plateau", ns)
C_EventUtils = C_EventUtils or { IsEventValid = function() return true end }
assert(loadfile("Plateau/Core/Zone.lua"))("Plateau", ns)
assert(loadfile("Plateau/Features/UnitColors.lua"))("Plateau", ns)
local cfg = {
    threat = true, threatDisplay = "bar", showThreatGood = true, showThreatWarning = true, showOffTank = true,
    threatGood = { 0, 1, 0, 1 }, threatWarning = { 0, 0, 1, 1 }, threatBad = { 1, 0, 0, 1 }, offTankColor = { 0.5, 0, 1, 1 },
}
ns.UnitColors:Configure(cfg, "enemy")
C_Timer = { After = function() end }
script(nil, "PLAYER_ENTERING_WORLD")

local function Threat()
    local r, g, b = ns.UnitColors:Threat(cfg, "nameplate1")
    if r == nil then return "none" end
    if r == 0.5 then return "offtank" end
    if r == 1 then return "bad" end
    if b == 1 then return "warning" end
    if g == 1 then return "good" end
    return "?"
end

check(ns.UnitColors:IsTank() == true, "a warrior with a tank aura is a tank")
check(ns.UnitColors:TankAura() == true, "the debug line can read the tank aura")
threat, mobTarget = { player = 3 }, "player"
check(Threat() == "good", "tank holding the mob: safe color")
threat, mobTarget = { player = 2, party1 = 3 }, "party1"
check(Threat() == "offtank", "the other warrior with a tank aura holds the mob: off-tank color")
threat, mobTarget = { party1 = 3 }, "party1"
check(Threat() == "offtank", "the other tank holds a mob you are not on: off-tank color")

auras.party1 = false
threat, mobTarget = { player = 2, party1 = 3 }, "party1"
check(Threat() == "warning", "a warrior without a tank aura is not the other tank")
auras.party1 = true

threat, mobTarget = { player = 1, party2 = 3 }, "party2"
check(Threat() == "warning", "a mob that left for the rogue: warning, not off-tank")

local secretAura = false
local realAura = UnitHasEffectivelyTankAura
UnitHasEffectivelyTankAura = function(unit)
    if secretAura and unit ~= "player" then return "secret" end
    return realAura(unit)
end
threat, mobTarget = { player = 2, party1 = 3 }, "party1"
check(Threat() == "offtank", "off-tank seen in stance before combat")
secretAura = true
check(Threat() == "offtank", "off-tank stance unreadable in combat: last seen stance keeps the off-tank color")
threat, mobTarget = { player = 2, party1 = "secret" }, "party1"
check(Threat() == "offtank", "off-tank threat unreadable: the mob's target still gives the off-tank color")
auras.party1 = false
secretAura = false
check(Threat() == "warning", "off-tank seen out of stance: no off-tank color")
secretAura = true
check(Threat() == "offtank", "seen tanking earlier in the group, stance hidden now: still the other tank")
auras.party1 = true
secretAura = false
UnitHasEffectivelyTankAura = realAura

threat, mobTarget = { player = "secret" }, "player"
check(Threat() == "good", "your own threat unreadable, the mob is on you: safe color")
threat, mobTarget = { player = "secret", party1 = 3 }, "party1"
check(Threat() == "offtank", "your own threat unreadable, the mob is on the other tank: off-tank color")
threat, mobTarget = { player = "secret", party2 = 3 }, "party2"
check(Threat() == "bad", "your own threat unreadable, the mob is on the rogue: lost-aggro color")

local realAura2 = UnitHasEffectivelyTankAura
UnitHasEffectivelyTankAura = function(unit) if unit == "player" then return "secret" end return realAura2(unit) end
script(nil, "UNIT_AURA")
check(ns.UnitColors:IsTank() == true, "your own stance unreadable for a moment: you stay a tank")
threat, mobTarget = { player = 3 }, "player"
check(Threat() == "good", "and mobs on you keep the safe color")
UnitHasEffectivelyTankAura = realAura2

local realAura3 = UnitHasEffectivelyTankAura
local hidden = false
UnitHasEffectivelyTankAura = function(unit) if hidden and unit ~= "player" then return "secret" end return realAura3(unit) end
threat, mobTarget = { player = 0, party3 = 3 }, "party3"
hidden = true
check(Threat() == "bad", "a warrior never seen in a tank stance who holds the mob is not the other tank")
roles.party3 = "TANK"
check(Threat() == "offtank", "a warrior who picked the tank role counts as the other tank with his stance hidden")
roles.party3 = nil
auras.party3 = true
hidden = false
check(Threat() == "offtank", "seen in a tank stance between pulls: off-tank")
auras.party3 = false
hidden = true
check(Threat() == "offtank", "seen tanking earlier, stance hidden now: still the other tank")
hidden = false
check(Threat() == "bad", "readable out of stance: not the other tank")
roles.party1 = "DAMAGER"
hidden = true
threat, mobTarget = { player = 0, party1 = 3 }, "party1"
check(Threat() == "bad", "a warrior who picked the damage role is not the other tank")
roles.party1 = nil
hidden = false
UnitHasEffectivelyTankAura = realAura3


local realAura4 = UnitHasEffectivelyTankAura
UnitHasEffectivelyTankAura = function(unit) if unit ~= "player" then return "secret" end return realAura4(unit) end
auras.party3 = true
UnitHasEffectivelyTankAura = realAura4
script(nil, "GROUP_ROSTER_UPDATE")
check(Threat() ~= nil, "roster update reads the group")
UnitHasEffectivelyTankAura = function(unit) return "secret" end
secretGuid = true
threat, mobTarget = { player = 0, party3 = 3 }, "party3"
check(Threat() == "offtank", "tank seen in stance, then stance and GUID both hidden: still the other tank, no error")
secretGuid = false
auras.party3 = false

formID = 18
script(nil, "UPDATE_SHAPESHIFT_FORM")
check(ns.UnitColors:IsTank() == true, "stance hidden, Defensive Stance form readable: tank")
formID = 17
script(nil, "UPDATE_SHAPESHIFT_FORM")
check(ns.UnitColors:IsTank() == false, "stance hidden, swap to Battle Stance: no longer a tank")
threat, mobTarget = { player = 3 }, "player"
check(Threat() == "bad", "and a mob on you shows the threat color for a damage dealer")
formID = 18
script(nil, "UPDATE_SHAPESHIFT_FORM")
check(ns.UnitColors:IsTank() == true, "back to Defensive Stance while hidden: tank again")
formID = "secret"
UnitHasEffectivelyTankAura = realAura4

secretSame = true
threat, mobTarget = { player = "secret", party1 = 3 }, "party1"
check(Threat() == "offtank", "your threat and the mob's target both hidden: the other tank's readable threat still gives off-tank")
secretSame = false

threat, mobTarget = { player = "secret", party1 = 3 }, "party1"
classes.player = "ROGUE"
script(nil, "UNIT_AURA")
check(Threat() == "good", "damage dealer, threat hidden, mob on the tank: safe color")
classes.player = "WARRIOR"
script(nil, "UNIT_AURA")

auras.player = false
restyles = 0
script(nil, "UNIT_AURA")
check(ns.UnitColors:IsTank() == false, "leaving the tank stance makes you a damage dealer")
check(restyles == 1, "losing the tank aura restyles the plates once")
threat, mobTarget = { player = 3 }, "player"
check(Threat() == "bad", "damage dealer with aggro: threat color")
threat, mobTarget = { player = 0, party1 = 3 }, "party1"
check(Threat() == "good", "damage dealer while the tank holds the mob: safe color")

classes.player = "ROGUE"
auras.player = true
script(nil, "UNIT_AURA")
check(ns.UnitColors:IsTank() == false, "only warriors, druids and paladins can be tanks")

classes.player = "WARRIOR"
UnitHasEffectivelyTankAura = nil
script(nil, "UNIT_AURA")
check(ns.UnitColors:IsTank() == false and ns.UnitColors:TankAura() == nil, "without the tank aura function nobody is a tank")
