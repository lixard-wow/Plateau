local source = assert(io.open("tests/longcast_test.lua")):read("*a"):gsub("\r\n", "\n")
local cut = assert(source:find('local Castbar = Load("forever")', 1, true))
local harness = source:sub(1, cut - 1)
harness = harness:gsub("UnitCastingInfo%(%)\n.-\nend", [[UnitCastingInfo()
    if casting then return Secret("Spell"), nil, Secret(castIcon), Secret(1), Secret(2), false, nil, Secret(false), Secret(5) end
end]], 1)
harness = harness:gsub("function object:Hide%(%)", "function object:SetShown(shown) self.shown = shown end\n    %0", 1)
harness = harness:gsub("        flavor = flavor,", "        flavor = flavor,\n        SetBarTexture = function() end,", 1)
harness = "local castIcon = 1\n" .. harness .. "\nreturn check, Load, Settings, Cast, function(icon) castIcon = icon end, Alpha, function(ready) kickReady = ready end, function(mob) end"
local check, Load, Settings, Cast, SetIcon, Alpha, SetKick = assert(loadstring(harness))()

function wipe(t) for key in pairs(t) do t[key] = nil end return t end

local ICONS = {}
for _, icon in ipairs({ 136183, 136184, 136147, 136071, 136072, 136090, 136206, 136209, 135920, 135883, 135907, 135915, 135943, 135953, 136041, 136042, 136043, 136052, 136085 }) do
    ICONS[icon] = "kick"
end

local plainObject = CreateFrame
function CreateFrame(...)
    local frame = plainObject(...)
    function frame:SetMinMaxValues(low, high) self.low, self.high = low, high end
    function frame:SetValue(value) self.value = value end
    function frame:SetFrameLevel(level) self.level = level end
    function frame:GetFrameLevel() return self.level or 1 end
    function frame:SetStatusBarColor(r, g, b, a) self.barColor = { r, g, b, a } end
    return frame
end

local NAMES = { [0.1] = "kick" }
local function Shown(bar)
    local stack = bar.stack
    if not stack or not stack.clip.shown then return nil end
    local top
    for index = 1, stack.used do
        local layer = stack.layers[index]
        local value = issecretvalue(layer.value) and layer.value.value or layer.value
        if value >= layer.high and Alpha(layer) > 0 and (not top or layer.level > top.level) then top = layer end
    end
    return top and NAMES[top.barColor[1]], top
end

local function All(on)
    return { kickCast = on, kickCastColor = { 0.1, 0, 0, 1 } }
end

local Castbar = Load("forever")
Castbar:Configure(Settings(All(true)), "enemy")
SetIcon(136183)
local bar, plate = Cast(Castbar, 2, "caster")
check(Shown(bar) == "kick", "a hidden fear icon shows the kick color")
check(issecretvalue(bar.stack.layers[1].value), "the hidden icon is only handed to the bars")
check(select(2, Shown(bar)).barColor[1] == 0.1, "the color is the one picked in the options")

local wrong = 0
for icon = 135800, 136300 do
    SetIcon(icon)
    Castbar:Refresh(plate, "nameplate1")
    local key = Shown(bar)
    if key ~= ICONS[icon] then wrong = wrong + 1 end
end
check(wrong == 0, "501 icons in a row each show the kick color or none")

local faded = All(true)
faded.kickCastColor = { 0.1, 0, 0, 0.4 }
Castbar:Configure(Settings(faded), "enemy")
SetIcon(136183)
bar = Cast(Castbar, 2, "caster")
check(select(2, Shown(bar)).barColor[4] == 0.4, "the opacity picked in the options is used")
Castbar:Configure(Settings(All(true)), "enemy")

SetIcon(136183)
bar = Cast(Castbar, 2, "caster", { isFriendly = true })
check(Shown(bar) == nil, "friendly casts are left alone")
bar, plate = Cast(Castbar, 2, "caster")
Castbar:Configure(Settings(All(false)), "enemy")
Castbar:Refresh(plate, "nameplate1")
check(Shown(bar) == nil, "turning it off removes the color")
bar = Cast(Castbar, 2, "caster")
check(bar.stack == nil, "nothing extra is built while it is off")

local bolts = All(true)
SetIcon(136197)
Castbar:Configure(Settings(bolts), "enemy")
bar = Cast(Castbar, 2, "caster")
check(Shown(bar) == nil, "a Shadow Bolt looks normal at first")
bolts.kickShadowBolts = true
Castbar:Configure(Settings(bolts), "enemy")
bar = Cast(Castbar, 2, "caster")
check(Shown(bar) == "kick", "Include Shadow Bolts gives it the kick color")

Castbar:Configure(Settings(All(true)), "enemy")
SetIcon(136300)
bar = Cast(Castbar, 1.5, "caster")
local _, top = Shown(bar)
check(top.barColor[1] == 0 and top.barColor[2] == 1, "a cast that is not a kick keeps the normal cast color")
SetKick(false)
bar = Cast(Castbar, 1.5, "caster")
_, top = Shown(bar)
check(top.barColor[1] == 1 and top.barColor[2] == 0, "a cast that is not a kick still shows the interrupt on cooldown color")
SetKick(true)
bar = Cast(Castbar, 3, "caster")
_, top = Shown(bar)
check(top.barColor[1] == 1 and top.barColor[2] == 0.5, "a long cast that is not a kick keeps the long cast color")
bar = Cast(Castbar, 1.5, "boss")
_, top = Shown(bar)
check(top.barColor[1] == 1 and top.barColor[3] == 1, "a boss cast that is not a kick keeps the boss color")
SetIcon(135920)
bar = Cast(Castbar, 3, "boss")
check(Shown(bar) == "kick", "a long boss heal shows the kick color")
local highest = 0
for index = 1, bar.stack.used do highest = math.max(highest, bar.stack.layers[index].level) end
check(highest < bar.shieldLayer:GetFrameLevel() and highest < bar.textLayer:GetFrameLevel(), "the uninterruptible color and the spell name stay on top")

local Retail = Load("mainline")
Retail:Configure(Settings(All(true)), "enemy")
bar = Cast(Retail, 2, "caster")
check(rawget(bar, "stack") == nil, "retail cast bars are unchanged")
