--!strict
-- VoidZone: the water outside the map, and the heavy fog that closes it (vault "Void Zone & Edge Fog"; lore: the
-- wall that hides the Dish from every map). Shared, pure maths, so server and clients always agree:
--   VoidServer      wraps boats and swimmers to the far side of the map, sets the player attribute InVoid
--   AtmosphereClient the everyday horizon haze (Horizon) and the edge fog's air (Thick)
--   VoidFog         the fog bank, the mist on the horizon, the wisps and the veil over the screen
--   FishSpawner     void fish, once Open is true
-- DEPTH = studs outside Rect (negative inside the map). Everything the player sees depends on depth only, and a wrap
-- lands at the same kind of depth on the other side, so the fog looks the same before and after the jump.
--   0 .............. the map's edge
--   VeilFrom ....... the screen starts to cloud over
--   VeilFull ....... nothing but fog
--   LandAt ......... where you come out on the far side (still nothing but fog)
--   WrapAt ......... where you are taken across
-- REACH (2026-12-29) = the depth where the fog takes you: WrapAt for a swimmer, a dark boat and the starter lantern, more
-- for a boat with a better lantern lit (GearConfig Lantern Reach). The veil keeps its distance from it. VoidServer decides
-- it and tells each player (attributes FogReach, FogSight); boats carry their lantern's (LanternReach, LanternSight).
local VoidZone = {}

-- outside every island, plate and seabed mesh (measured 2026-12-28: X -2611..2538, Z -1326..3267)
VoidZone.Rect = {MinX = -2640, MaxX = 2640, MinZ = -1350, MaxZ = 3310}
VoidZone.FogFrom = -60         -- the air starts to thicken a little inside the edge
VoidZone.FogFull = 70
VoidZone.VeilFrom = 60
VoidZone.VeilFull = 108
VoidZone.LandAt = 118
VoidZone.WrapAt = 135

-- the haze of an ordinary day above water. Haze stays the weather's: any Haze here drew a dark stripe along the horizon.
-- Offset fades far things toward the sky behind them; above about 0.6 it greys the painted clouds.
VoidZone.Horizon = {Density = 0.34, Offset = 0.55}
-- the air inside the edge fog. Thin on purpose: thick Atmosphere turned the smoke grey navy; VoidFog's shroud is the fog
VoidZone.Thick = {Density = 0.15, Offset = 0, Haze = 0, Light = 0.65}
local FOG_DAY, FOG_NIGHT = Color3.fromRGB(140, 137, 147), Color3.fromRGB(30, 33, 46)   -- murky smoke grey (the user's reference)

-- ===== the lanterns =====
VoidZone.DarkSight = 95        -- studs to the closed fog with no lantern
VoidZone.LightRadius = 60      -- studs round a lit boat where its lantern still keeps the fog off a swimmer
VoidZone.ReachFall = 25        -- studs a second the reach shrinks after the light is gone: time to light it again

-- ===== void fish (FishConfig, Biomes = {"Void"}, open since 2026-12-29) =====
-- Each has a band of depth, spec.Void = {from, to}. While Open is false the void has no wild fish and the rod keeps
-- using the biome under it.
VoidZone.Open = true
VoidZone.Name = "Void"
VoidZone.Info = {Floor = {400, 600}, Fog = Color3.fromRGB(16, 12, 34), Glow = 0.4, Snow = 4}   -- same shape as Biomes.Info

local R = VoidZone.Rect
local function smooth(x: number): number
	x = math.clamp(x, 0, 1)
	return x * x * (3 - 2 * x)
end

function VoidZone.Depth(x: number, z: number): number
	return math.max(R.MinX - x, x - R.MaxX, R.MinZ - z, z - R.MaxZ)
end
function VoidZone.Contains(x: number, z: number): boolean
	return VoidZone.Depth(x, z) > 0
end
-- how thick the fog's air is (0..1), and how much of the screen it covers (0..1), at a depth
function VoidZone.FogK(depth: number): number
	return smooth((depth - VoidZone.FogFrom) / (VoidZone.FogFull - VoidZone.FogFrom))
end
-- how misty the weather is (0..1): Weather.Fog up to 1 is only haze, above that (Mist, 1.6) the edge's fog comes over the map
function VoidZone.MistK(fog: number?): number
	return smooth(((fog or 0) - 1) / 0.6)
end
function VoidZone.VeilK(depth: number, reach: number?): number
	return smooth((depth - (reach or VoidZone.WrapAt) + VoidZone.WrapAt - VoidZone.VeilFrom) / (VoidZone.VeilFull - VoidZone.VeilFrom))
end
-- how far the flame has guttered (0..1): the warning, over the last 60 studs before the veil starts to close
function VoidZone.GutterK(depth: number, reach: number): number
	return smooth((depth - (reach - VoidZone.WrapAt + VoidZone.VeilFrom - 45)) / 60)
end
-- what a boat's own lantern gives it
function VoidZone.BoatReach(boat: Instance): number
	return boat:GetAttribute("LanternOn") and tonumber(boat:GetAttribute("LanternReach")) or VoidZone.WrapAt
end
-- does a species of this band (spec.Void) swim at this depth?
function VoidZone.InBand(band: {number}, depth: number?): boolean
	return depth ~= nil and depth >= band[1] and depth <= band[2]
end
-- one after the other, so nothing pops: the sky and the horizon turn into the fog's grey, then the shroud closes
function VoidZone.TintK(depth: number): number
	return smooth((depth + 70) / 90)
end
function VoidZone.ShroudK(depth: number): number
	return smooth(depth / 58)
end
function VoidZone.FogColor(daylight: number): Color3
	return FOG_NIGHT:Lerp(FOG_DAY, math.clamp(daylight, 0, 1))
end

local function axis(v: number, lo: number, hi: number, past: number): number
	if v > hi + past then return lo - VoidZone.LandAt end
	if v < lo - past then return hi + VoidZone.LandAt end
	return v
end
-- where the fog lets you out if you are deeper than past (default WrapAt); nil = not that deep
function VoidZone.Wrap(x: number, z: number, past: number?): (number?, number?)
	local p = past or VoidZone.WrapAt
	if VoidZone.Depth(x, z) <= p then return nil, nil end
	return axis(x, R.MinX, R.MaxX, p), axis(z, R.MinZ, R.MaxZ, p)
end

-- the void's fish region at (x, z), or nil. It begins where the plain lantern turns back: nearer in, the rod keeps using
-- the biome under the fog.
function VoidZone.Region(x: number, z: number): string?
	return VoidZone.Open and VoidZone.Depth(x, z) > VoidZone.WrapAt and VoidZone.Name or nil
end

-- self-check: the landing is inside the full veil and never wraps straight back; the two sides mirror each other
do
	assert(VoidZone.VeilFull < VoidZone.LandAt and VoidZone.LandAt < VoidZone.WrapAt, "VoidZone: land inside the full veil, short of the wrap")
	for _, p in {Vector2.new(R.MaxX + 140, 100), Vector2.new(R.MinX - 140, 100), Vector2.new(0, R.MaxZ + 140), Vector2.new(0, R.MinZ - 140), Vector2.new(R.MaxX + 140, R.MaxZ + 140)} do
		local x, z = VoidZone.Wrap(p.X, p.Y)
		assert(x and z and math.abs(VoidZone.Depth(x, z) - VoidZone.LandAt) < 1e-3, "VoidZone: landing depth")
		assert(VoidZone.Wrap(x, z) == nil, "VoidZone: a landing must not wrap again")
	end
	for _, r in {VoidZone.WrapAt, 300, 600} do   -- shut before the fog takes you, warned before it shuts, clear before that
		assert(VoidZone.VeilK(r - 1, r) == 1 and VoidZone.GutterK(r - 80, r) > 0.5 and VoidZone.VeilK(r - 80, r) == 0
			and VoidZone.GutterK(r - 125, r) == 0, "VoidZone: the veil and the warning follow the reach")
		assert(VoidZone.Wrap(R.MaxX + r - 1, 0, r) == nil, "VoidZone: a reach carries you all the way")
		local x, z = VoidZone.Wrap(R.MaxX + r + 1, 0, r)
		assert(x and z and math.abs(VoidZone.Depth(x, z) - VoidZone.LandAt) < 1e-3, "VoidZone: landing after a long reach")
	end
	assert(VoidZone.InBand({140, 300}, 140) and not VoidZone.InBand({140, 300}, 301) and not VoidZone.InBand({140, 300}, nil), "VoidZone: bands")
	assert(VoidZone.MistK(1) == 0 and VoidZone.MistK(1.6) == 1, "VoidZone: only Mist brings the fog in")
	assert(VoidZone.Wrap(0, 0) == nil and not VoidZone.Contains(0, 0), "VoidZone: the lagoon is not the void")
end

return VoidZone
