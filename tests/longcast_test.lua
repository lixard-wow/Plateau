local function check(ok, label) print((ok and "PASS " or "FAIL ") .. label) end

local SECRET = {}
local function Secret(value) return setmetatable({ value = value }, SECRET) end
function issecretvalue(value) return type(value) == "table" and getmetatable(value) == SECRET end

local function Object()
    local object = { alpha = 1, shown = true }
    function object:SetAlpha(alpha) self.alpha = alpha end
    function object:SetVertexColor(r, g, b) self.color = { r, g, b } end
    function object:Show() self.shown = true end
    function object:Hide() self.shown = false end
    function object:IsShown() return self.shown end
    return setmetatable(object, { __index = function(self, key)
        if type(key) ~= "string" or not key:match("^%u") then return nil end
        if key:match("^Create") then return Object end
        if key == "GetStatusBarTexture" then
            return function()
                local fill = rawget(self, "fill") or Object()
                rawset(self, "fill", fill)
                return fill
            end
        end
        if key == "GetFrameLevel" then return function() return 1 end end
        return function() end
    end })
end

CreateFrame = Object
function GetTime() return 100 end
Enum = {
    StatusBarTimerDirection = { ElapsedTime = 0, RemainingTime = 1 },
    LuaCurveType = { Step = 1 },
}
C_Spell = { IsSpellImportant = function() return false end }
C_DurationUtil = { CreateDurationTextBinding = Object }
C_Timer = { After = function() end }

local function Curve()
    local curve = { points = {} }
    function curve:SetType() end
    function curve:ClearPoints() self.points = {} end
    function curve:AddPoint(x, y) self.points[#self.points + 1] = { x, y } end
    function curve:At(x)
        local y = self.points[1][2]
        for _, point in ipairs(self.points) do
            if x >= point[1] then y = point[2] end
        end
        return y
    end
    return curve
end
C_CurveUtil = { CreateCurve = Curve, EvaluateColorValueFromBoolean = function(_, a) return a end }

local casting, channel
local function Duration(seconds)
    return {
        EvaluateTotalDuration = function(_, curve) return Secret(curve:At(seconds)) end,
        GetTotalDuration = function() return Secret(seconds) end,
    }
end
function UnitCastingInfo()
    if casting then return Secret("Spell"), nil, Secret(1), Secret(1), Secret(2), false, nil, Secret(false), Secret(5) end
end
function UnitChannelInfo()
    if channel then return Secret("Spell"), nil, Secret(1), Secret(1), Secret(2), false, Secret(false), Secret(5), false end
end
function UnitCastingDuration() return Duration(casting) end
function UnitChannelDuration() return Duration(channel) end
function UnitShouldDisplaySpellTargetName() return false end

local tracking, kickReady = true, true
local kickColors = {}
local function Load(flavor)
    local Castbar
    local ns = {
        flavor = flavor,
        L = setmetatable({}, { __index = function(_, key) return key end }),
        Elements = { Name = Object() },
        Scaling = Object(),
        Driver = Object(),
        NewSecondsFormatter = Object,
        CreateBorder = Object,
        CreateIcon = function() local icon = Object() icon.art = Object() return icon end,
        SetIconBorder = function() end,
        Fire = function() end,
        PickColor = function() return 1, 1, 1, 1 end,
        InterruptReady = {
            IsTracking = function() return tracking end,
            GetCooldown = function() end,
            SetColors = function(_, _, kind, ready, notReady) kickColors[kind] = { ready, notReady } end,
            GetColor = function(_, _, kind)
                local color = kickColors[kind][kickReady and 1 or 2]
                return { r = color[1], g = color[2], b = color[3], a = color[4] }
            end,
        },
    }
    rawset(ns.Driver, "RegisterElement", function(_, element) Castbar = element end)
    assert(loadfile("Plateau/Elements/Castbar.lua"))("Plateau", ns)
    return Castbar
end

local GREEN, RED, LONG, BOSS = { 0, 1, 0, 1 }, { 1, 0, 0, 1 }, { 1, 0.5, 0, 0.8 }, { 1, 0, 1, 1 }
local function Settings(changes)
    local db = {
        timerDecimalsBelow = 10, readyColor = GREEN, notReadyColor = RED, importantReadyColor = GREEN,
        importantNotReadyColor = RED, uninterruptible = { 0.5, 0.5, 0.5, 1 }, importantUninterruptible = { 1, 1, 1, 1 },
        showCasts = "all", interruptHold = 1, longCast = true, longCastTime = 2.5, longCastColor = LONG,
        bossCast = true, bossCastColor = BOSS, castGlow = true, interruptTextColor = { 1, 1, 1, 1 }, targetColor = { 1, 1, 1, 1 },
    }
    for key, value in pairs(changes or {}) do db[key] = value end
    return db
end

local function Cast(Castbar, seconds, mobType, options)
    options = options or {}
    casting, channel = not options.channel and seconds or nil, options.channel and seconds or nil
    local plate = Object()
    plate.state, plate.mobType, plate.isFriendly, plate.unit = "enemy", mobType, options.isFriendly, "nameplate1"
    Castbar:Create(plate)
    Castbar:Refresh(plate, "nameplate1")
    return plate.castbar, plate
end

local function Alpha(object)
    local alpha = object.alpha
    return issecretvalue(alpha) and alpha.value or alpha
end
local function Is(object, color)
    return object.color and object.color[1] == color[1] and object.color[2] == color[2] and object.color[3] == color[3]
end

local Castbar = Load("forever")
Castbar:Configure(Settings(), "enemy")

local bar = Cast(Castbar, 3, "caster")
check(Alpha(bar.standout) == 0.8 and Is(bar.standout, LONG), "a 3 second cast gets the long cast color at its own opacity")
check(Alpha(bar.glow) == 0.8, "a long cast glows")
check(issecretvalue(bar.standout.alpha), "the hidden cast length only reaches the bar as an opacity")
bar = Cast(Castbar, 1.5, "caster")
check(Alpha(bar.standout) == 0 and Alpha(bar.glow) == 0, "a 1.5 second cast looks normal")
bar = Cast(Castbar, 2.499, "caster")
check(Alpha(bar.standout) == 0.8, "a cast reported a hair under the set time still counts")
bar = Cast(Castbar, 8, "caster", { channel = true })
check(Alpha(bar.standout) == 0 and Alpha(bar.glow) == 0, "a long channel is not a long cast")

bar = Cast(Castbar, 1.5, "boss")
check(Alpha(bar.standout) == 1 and Is(bar.standout, BOSS) and Alpha(bar.glow) == 1, "any boss cast gets the boss color and glow")
bar = Cast(Castbar, 4, "boss")
check(Is(bar.standout, BOSS), "a long boss cast uses the boss color")
bar = Cast(Castbar, 4, "boss", { channel = true })
check(Is(bar.standout, BOSS) and Alpha(bar.standout) == 1, "a boss channel gets the boss color")
bar = Cast(Castbar, 4, "boss", { isFriendly = true })
check(Alpha(bar.standout) == 0 and Alpha(bar.glow) == 0, "friendly casts are left alone")

kickReady = false
bar = Cast(Castbar, 3, "caster")
check(Is(bar.standout, RED) and Alpha(bar.glow) == 0.8, "with the interrupt on cooldown the bar shows that color and still glows")
kickReady, tracking = true, false
bar = Cast(Castbar, 3, "caster")
check(Is(bar.standout, LONG), "without an interrupt the long cast color still shows")
tracking = true

local plate
bar, plate = Cast(Castbar, 1.5, "elite")
plate.mobType = "boss"
Castbar:RefreshBoss(plate)
check(Is(bar.standout, BOSS) and Alpha(bar.standout) == 1, "a mob found to be a boss mid-cast changes color")
bar, plate = Cast(Castbar, 3, "caster")
casting = 1.5
Castbar:Refresh(plate, "nameplate1")
check(Alpha(bar.standout) == 0, "the color does not carry over to the next short cast")
casting = 3
Castbar:Refresh(plate, "nameplate1")
casting = nil
Castbar:Disable(plate)
plate.mobType = "boss"
bar.standout:SetAlpha(0)
Castbar:RefreshBoss(plate)
check(Alpha(bar.standout) == 0, "a plate that is not casting is not touched")

Castbar:Configure(Settings({ castGlow = false }), "enemy")
bar = Cast(Castbar, 3, "caster")
check(Alpha(bar.standout) == 0.8 and Alpha(bar.glow) == 0, "the glow can be off")
Castbar:Configure(Settings({ longCastTime = 1.5 }), "enemy")
bar = Cast(Castbar, 1.5, "caster")
check(Alpha(bar.standout) == 0.8, "changing the time changes what counts as long")
Castbar:Configure(Settings({ longCast = false, bossCast = false }), "enemy")
bar = Cast(Castbar, 3, "boss")
check(Alpha(bar.standout) == 0 and Alpha(bar.glow) == 0, "both off looks like before")

local Retail = Load("mainline")
Retail:Configure(Settings(), "enemy")
bar = Cast(Retail, 3, "boss")
check(rawget(bar, "standout") == nil and Alpha(bar.glow) == 0, "retail cast bars are unchanged")
