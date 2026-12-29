--!strict
-- Waters: the named places inside the depth biomes (a coral reef in the Lagoon, a kelp forest round Greywacke...).
-- The biome (shared/Biomes) still decides depth, odds, quests and saves; a water only adds a name, a hue and its own fish.
--   Waters.At(x, z, biome?) -> the water's id, or nil in plain biome water
-- One entry:
--   Biome    the biome it lies in: outside that biome it does not count, even inside the circle, unless
--   Island   = true: the water round an island, whatever biome its docks reach over
--   X, Z, R  a circle, or FromZ / ToZ = a strip right across the biome
--   Home     species that live only in the waters that name them, no longer in the whole biome
--   Also     species added to this water on top of the biome they already have
--   More     { species = x } comes that much more often here
--   XP       for finding it (EconomyConfig.Discoveries);  Fog = hue of the water
-- FishConfig writes Home and Also into each species' Biomes, so the spawner, the rod and the Bestiary agree.
local Biomes = require(script.Parent:WaitForChild("Biomes")) :: any
local VoidZone = require(script.Parent:WaitForChild("VoidZone")) :: any
local M = {}

local rgb = Color3.fromRGB

M.List = {
	{ Id = "CoralReef", Name = "the Coral Reef", Label = "Coral Reef", Biome = "UltraShallow", X = -60, Z = -590, R = 260, XP = 60, Fog = rgb(30, 122, 146),
		Home = { "Butterflyfish", "Lionfish" }, Also = {},
		More = { Mandarinfish = 2, MoorishIdol = 1.6, Parrotfish = 1.6, RoyalKoi = 1.5, UnityFish = 2 } },
	{ Id = "KelpForest", Name = "the Kelp Forest", Label = "Kelp Forest", Island = true, Biome = "Shallow", X = 950, Z = -820, R = 420, XP = 100, Fog = rgb(34, 98, 62),
		Home = { "TobyPuffer", "Cuttlefish", "LeafySeadragon" }, Also = {},
		More = { Garibaldi = 2, SeaTurtle = 1.6, Mackerel = 1.4 } },
	{ Id = "DrownedForest", Name = "the Drowned Forest", Label = "Drowned Forest", Island = true, Biome = "Shallow", X = -1068, Z = 985, R = 420, XP = 100, Fog = rgb(52, 84, 54),
		Home = { "Lionfish", "RadiantLionfish", "Cuttlefish" }, Also = { "Parrotfish", "Snapper", "Mullet" },   -- the dock stands over the Mid Deep
		More = { Snapper = 1.5, MorayEel = 2, CelestialKoi = 2 } },
	{ Id = "BrinewifeBank", Name = "the Brinewife Bank", Label = "Brinewife Bank", Island = true, Biome = "MidShallow", X = -1260, Z = -305, R = 420, XP = 120, Fog = rgb(28, 98, 138),
		Home = { "Grouper" }, Also = { "Snapper" },
		More = { Triggerfish = 1.5, Barracuda = 1.8, Hammerhead = 1.5 } },
	{ Id = "WhaleRoad", Name = "the Whale Road", Label = "Whale Road", Biome = "MidShallow", X = -1060, Z = -1010, R = 360, XP = 150, Fog = rgb(18, 66, 150),
		Home = { "HumpbackWhale", "WhaleShark", "SpectralWhale" }, Also = {},
		More = { Orca = 2.5, MantaRay = 1.8, Sardine = 1.5 } },
	-- the flats round Frostholm are only about 40 studs deep: no fish of the Deep fits there, so cold shallow water fish do
	{ Id = "Icewater", Name = "the Icewater", Label = "Icewater", Island = true, Biome = "Deep", X = -2310, Z = -1045, R = 520, XP = 200, Fog = rgb(66, 118, 142),
		Home = { "Cuttlefish" }, Also = { "Mackerel", "Mullet", "SeaTurtle" }, More = { Conger = 1.6 } },
	{ Id = "BlueHole", Name = "the Blue Hole", Label = "Blue Hole", Biome = "Deep", X = -2160, Z = 120, R = 330, XP = 250, Fog = rgb(4, 26, 84),
		Home = { "CrystalFish", "AstralShark" }, Also = {}, More = { HoundShark = 1.6, Viperfish = 1.5 } },
	{ Id = "FanGardens", Name = "the Fan Gardens", Label = "Fan Gardens", Biome = "Deep", X = 900, Z = 560, R = 460, XP = 250, Fog = rgb(36, 26, 62),
		Home = { "Scorpionfish", "Coelacanth", "GuardianRay" }, Also = {}, More = { Tilefish = 1.4, Sunfish = 1.5 } },
	{ Id = "LightWells", Name = "the Light Wells", Label = "Light Wells", Biome = "MidDeep", X = -350, Z = 1300, R = 340, XP = 400, Fog = rgb(16, 54, 58),
		Home = { "AbyssalStagfish", "EtherealEel" }, Also = {}, More = { Hatchetfish = 1.5, Lanternfish = 1.4 } },
	{ Id = "SporeBanks", Name = "the Spore Banks", Label = "Spore Banks", Island = true, Biome = "UltraDeep", X = 1648, Z = 1724, R = 480, XP = 600, Fog = rgb(34, 14, 48),
		Home = { "CosmicFish", "DreamerAngler", "EtherealEel" }, Also = { "Mandarinfish", "Mackerel" }, More = { GhostRay = 1.4 } },
	-- the Sill (seabed 80 to 280): too shallow for the fish of the Ultra Deep, so slope fish come over the edge
	{ Id = "SpongeFields", Name = "the Sponge Fields", Label = "Sponge Fields", Biome = "UltraDeep", FromZ = 2000, XP = 600, Fog = rgb(26, 30, 44),
		Home = { "Scorpionfish" }, Also = { "Rockfish", "Tilefish", "Conger", "HoundShark" }, More = { Oarfish = 1.5 } },
	{ Id = "AbyssalPlain", Name = "the Abyssal Plain", Label = "Abyssal Plain", Biome = "SuperUltraDeep", ToZ = 2720, XP = 1000, Fog = rgb(8, 9, 18),
		Home = {}, Also = { "GhostRay", "Hatchetfish", "Barreleye" }, More = { GulperEel = 1.6, FrilledShark = 1.6 } },
} :: { any }

M.ById = {} :: { [string]: any }
for _, w in M.List do M.ById[w.Id] = w end

function M.At(x: number, z: number, biome: string?): string?
	local b = biome or Biomes.At(x, z)
	if VoidZone.Region(x, z) then return nil end   -- an island's circle may reach over the map's edge
	for _, w in M.List do
		if w.Biome ~= b and not w.Island then continue end
		if w.R then
			if (x - w.X) ^ 2 + (z - w.Z) ^ 2 <= w.R ^ 2 then return w.Id end
		elseif z >= (w.FromZ or -math.huge) and z < (w.ToZ or math.huge) then
			return w.Id
		end
	end
	return nil
end

-- the water (its hue) or else the biome's own look, for the client's fog
function M.Fog(x: number, z: number): Color3
	if VoidZone.Region(x, z) then return VoidZone.Info.Fog end
	local b = Biomes.At(x, z)
	local w = M.At(x, z, b)
	return (w and M.ById[w] or Biomes.Info[b] or Biomes.Info.UltraShallow).Fog
end

-- self-check: every circle's middle really lies in its biome, and plain water stays plain
for _, w in M.List do
	assert(not Biomes.Info[w.Id], "Waters: " .. w.Id .. " has a biome's id")
	if w.R then assert(M.At(w.X, w.Z) == w.Id, "Waters: " .. w.Id .. " is not where its biome is") end
end
assert(M.At(0, 0) == nil and M.At(0, 2100) == "SpongeFields" and M.At(0, 2600) == "AbyssalPlain" and M.At(0, 2900) == nil, "Waters: strips")

return M
