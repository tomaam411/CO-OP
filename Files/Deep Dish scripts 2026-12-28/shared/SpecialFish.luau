--!strict
-- SpecialFish: the Secret and Divine fish (2026-11-18; vault "Fish System" → "Special fish"). Endgame collectibles
-- above Mythical / Unique, each with its own biome + weather (+ time + depth) requirement.
--
-- How they are kept rare (and why nothing stacks):
--   * FishConfig registers them as normal species with Weight = 0 and Special = true. The normal rolls (wild schools
--     and rod arrivals: FishSpawner weatherWeights, FishingServer candidates) never include them, so the weather
--     rarity multipliers, rod Luck, bait, biome and zone tables never touch them.
--   * They come only from M.Roll: one flat chance per eligible fish per roll (M.Chance), and only when M.Allowed says
--     the biome, the CURRENT weather state, the hour and the depth all match. Nothing multiplies that chance.
--   * Wild schools: at most M.MaxWild special schools at once on the server; a school whose conditions end leaves.
-- Adding a fish: one entry in M.Fish (conditions, stats, motion, FX, lore) + a hero model in
-- assets/blender/fish_hero_special.py (make, bake, export_fbx, upload, ServerStorage.FishRigImporter).
-- Studio tests: Workspace attribute SpecialChanceTest = 1 forces the roll (the conditions still apply).
local M = {}

M.Tiers = { Secret = true, Divine = true }
-- chance per eligible fish per roll. Rod: a roll per fish arrival at the hook (every 1-7 s per biome). Wild: per school
-- spawn attempt at a spot that meets the conditions. A Secret is about 1 in 300 arrivals once you are in the right
-- place and weather (a Mythical is 1 in 7-20 in the deep), a Divine 1 in 1200.
M.Chance = { Rod = { Secret = 1 / 300, Divine = 1 / 1200 }, Wild = { Secret = 1 / 700, Divine = 1 / 3000 } }
M.MaxWild = 1

local C = Color3.fromRGB
type Window = { number }
export type Spec = { [string]: any }

-- the hour windows (Lighting.ClockTime; wraps past midnight)
M.Time = {
	Night = { 19.5, 5 }, DeepNight = { 21, 3 }, Midday = { 11, 14 }, Day = { 7, 17 }, Dusk = { 17.3, 19.6 },
}

-- Motion.Kind (client SpecialFX): drift, phantom, dart, blink, spiral, glide, hover, pulse, majestic, comet, eclipse
-- Fx: Light (two lights beside the body), Emit (particles), Trail, Arcs (electric flicker), Hooked = the reaction while
-- it fights the line. Halos, rings, shards and stars are part of each model (assets/blender/fish_hero_special.py).
M.Fish = {
	PhantomKoi = {
		Name = "Phantom Koi", Rarity = "Secret", Biomes = { "UltraShallow" }, Weather = { "Overcast", "Mist", "Drizzle", "Rain" }, Time = M.Time.Night,
		Depth = { -32, -4 }, Speed = 2.6, Fear = 1.2, Layer = "Mid", Length = 3.2,
		Motion = { Kind = "phantom", ClipRate = 0.65, Bob = 0.12, Fade = { 0.25, 0.7 } },
		Fx = {
			Light = { Color = C(190, 120, 255), Range = 10, Brightness = 0.9 },
			Emit = { { Tex = "Smoke", Color = { C(170, 110, 255), C(90, 60, 160) }, Rate = 4, Life = { 1.6, 2.4 }, Size = { 0.25, 0.7 },
				Speed = { 0.2, 0.6 }, Transparency = 0.75, LightEmission = 0.5 },
				{ Tex = "Glint", Color = { C(230, 200, 255) }, Rate = 3, Life = { 0.8, 1.4 }, Size = { 0.05, 0.1 }, Speed = { 0.1, 0.3 } } },
			Trail = { Color = C(200, 150, 255), Life = 0.9, Width = 0.25, Transparency = 0.55 },
			Hooked = "blink",
		},
		Lore = "A koi made of fog and moonlight. It drifts through the reef on wet nights and is gone if you look straight at it.",
	},
	SolarSeraph = {
		Name = "Solar Seraph", Rarity = "Divine", Biomes = { "Shallow", "MidShallow" }, Weather = { "Sunny" }, Time = M.Time.Midday,
		Depth = { -50, -4 }, Speed = 3.2, Fear = 0.6, Layer = "Shallow", Length = 4.2,
		Motion = { Kind = "hover", ClipRate = 0.55, Bob = 0.2, Spin = 0.35 },
		Fx = {
			Light = { Color = C(255, 210, 110), Range = 18, Brightness = 1.6 },
			Emit = { { Tex = "Sparkle", Color = { C(255, 230, 140), C(255, 170, 60) }, Rate = 8, Life = { 0.8, 1.4 }, Size = { 0.08, 0.18 },
				Speed = { 0.6, 1.4 }, LightEmission = 1 } },
			Hooked = "flare",
		},
		Lore = "Only seen at high noon on the brightest days, wings spread like a second sun under the water. Sailors call it an angel.",
	},
	Stormcaller = {
		Name = "Stormcaller", Rarity = "Secret", Biomes = { "MidShallow" }, Weather = { "UltraStorm" }, Time = nil,
		Depth = { -110, -10 }, Speed = 6.5, Fear = 1.4, Layer = "Shallow", Length = 4.6,
		Motion = { Kind = "dart", ClipRate = 1.45, Every = { 1.2, 2.6 }, Reach = 0.9 },
		Fx = {
			Light = { Color = C(110, 200, 255), Range = 14, Brightness = 1.2, Flicker = true },
			Emit = { { Tex = "Sparkle", Color = { C(170, 230, 255), C(80, 150, 255) }, Rate = 10, Life = { 0.2, 0.45 }, Size = { 0.06, 0.14 },
				Speed = { 2, 5 }, Spread = 180, LightEmission = 1 } },
			Arcs = { Every = { 0.4, 1.2 }, Color = C(190, 235, 255), Count = 2 },
			Trail = { Color = C(120, 200, 255), Life = 0.35, Width = 0.12, Transparency = 0.3 },
			Hooked = "arcs",
		},
		Lore = "Rides the swell only when an ultra storm tears the sky open. Its fins crackle; nets come up scorched.",
	},
	NebulaDrifter = {
		Name = "Nebula Drifter", Rarity = "Secret", Biomes = { "MidShallow", "Deep" }, Weather = { "Rain" }, Time = M.Time.Night,
		Depth = { -170, -20 }, Speed = 2.2, Fear = 0.8, Layer = "Mid", Length = 3.8,
		Motion = { Kind = "spiral", ClipRate = 0.5, Roll = 0.45, Radius = 0.15 },
		Fx = {
			Light = { Color = C(150, 110, 255), Range = 12, Brightness = 1 },
			Emit = { { Tex = "Sparkle", Color = { C(200, 160, 255), C(110, 170, 255) }, Rate = 6, Life = { 1.5, 2.5 }, Size = { 0.05, 0.12 },
				Speed = { 0.1, 0.4 }, LightEmission = 1 },
				{ Tex = "Smoke", Color = { C(120, 70, 200), C(60, 90, 200) }, Rate = 2, Life = { 2, 3 }, Size = { 0.4, 0.9 }, Speed = { 0.1, 0.3 },
					Transparency = 0.82, LightEmission = 0.6 } },
			Hooked = "burst",
		},
		Lore = "A drifting scrap of night sky, galaxies turning under its scales. Rises from the deep only in the rain, after dark.",
	},
	-- (2026-12-14) the Gloamfen cave's Secret: biome "Gloamfen" exists only for a hook in the cave water (FishingServer),
	-- so it never swims in the sea; any weather, any hour (the cave has neither)
	HollowlightLamprey = {
		Name = "Hollowlight Lamprey", Rarity = "Secret", Biomes = { "Gloamfen" }, Cave = true,
		Weather = { "Sunny", "Calm", "Cloudy", "Mist", "Windy", "Gale", "Overcast", "Drizzle", "Rain", "Thunder", "UltraStorm" }, Time = nil,
		Depth = { -175, -160 }, Speed = 2.4, Fear = 0.7, Layer = "Mid", Length = 6,
		Motion = { Kind = "glide", ClipRate = 0.7, Sway = 0.2 },
		Fx = {
			Light = { Color = C(70, 228, 255), Range = 10, Brightness = 0.9 },
			Emit = { { Tex = "Glint", Color = { C(150, 240, 255) }, Rate = 4, Life = { 1, 1.6 }, Size = { 0.04, 0.08 }, Speed = { 0.1, 0.3 } } },
			Hooked = "burst",
		},
		Lore = "Rings of cold light run down its sides like portholes on a drowned ship. Only the Gloamfen swamp has ever given one up.",
	},
	GlacialWraith = {
		Name = "Glacial Wraith", Rarity = "Secret", Biomes = { "Deep" }, Weather = { "Windy" }, Time = M.Time.Night,
		Depth = { -220, -120 }, Speed = 2.6, Fear = 0.9, Layer = "Deep", Length = 7,
		Motion = { Kind = "glide", ClipRate = 0.6, Sway = 0.18 },
		Fx = {
			Light = { Color = C(150, 230, 255), Range = 12, Brightness = 0.9 },
			Emit = { { Tex = "Glint", Color = { C(230, 250, 255) }, Rate = 6, Life = { 1, 1.8 }, Size = { 0.04, 0.09 }, Speed = { 0.2, 0.5 }, Accel = Vector3.new(0, -0.3, 0) } },
			Trail = { Color = C(170, 235, 255), Life = 1.2, Width = 0.18, Transparency = 0.5 },
			Hooked = "burst",
		},
		Lore = "Ice in the deep garden where no ice can be. It glides out on windy nights, and the water around it goes cold.",
	},
	CrimsonEclipse = {
		Name = "Crimson Eclipse", Rarity = "Secret", Biomes = { "Deep", "MidDeep" }, Weather = { "Overcast" }, Time = M.Time.Dusk,
		Depth = { -320, -120 }, Speed = 3, Fear = 0.5, Layer = "Deep", Length = 4,
		Motion = { Kind = "eclipse", ClipRate = 0.8, Pause = { 5, 9 } },
		Fx = {
			Light = { Color = C(255, 40, 40), Range = 12, Brightness = 1.1 },
			Emit = { { Tex = "Fire", Color = { C(255, 60, 40), C(120, 0, 10) }, Rate = 5, Life = { 0.6, 1.1 }, Size = { 0.12, 0.3 }, Speed = { 0.3, 0.8 },
				LightEmission = 0.8, Transparency = 0.4 } },
			Hooked = "flare",
		},
		Lore = "When the sun goes down behind grey cloud, a red ring rises in the deep. What swims inside it has never been drawn.",
	},
	ToxicBloom = {
		Name = "Toxic Bloom", Rarity = "Secret", Biomes = { "MidDeep" }, Weather = { "Cloudy" }, Time = M.Time.Day,
		Depth = { -320, -200 }, Speed = 2.4, Fear = 0.4, Layer = "Mid", Length = 3.4,
		Motion = { Kind = "pulse", ClipRate = 0.9, Bob = 0.15, Breath = 2.2 },
		Fx = {
			Light = { Color = C(120, 255, 80), Range = 12, Brightness = 1.2, Pulse = 1.6 },
			Emit = { { Tex = "Bubble", Color = { C(170, 255, 120) }, Rate = 6, Life = { 1.2, 2 }, Size = { 0.06, 0.14 }, Speed = { 0.6, 1.2 },
				Accel = Vector3.new(0, 1.2, 0), LightEmission = 0.6 },
				{ Tex = "Sparkle", Color = { C(120, 255, 60) }, Rate = 4, Life = { 1, 1.6 }, Size = { 0.05, 0.1 }, Speed = { 0.2, 0.5 }, LightEmission = 1 } },
			Hooked = "burst",
		},
		Lore = "Crystals grow out of it like mould. It feeds at the trench vents by day, and everything near it glows a sick green.",
	},
	AbyssalRift = {
		Name = "Abyssal Rift", Rarity = "Secret", Biomes = { "SuperUltraDeep" }, Weather = { "Thunder", "UltraStorm" }, Time = nil,
		Depth = { -880, -600 }, Speed = 3.6, Fear = 0.3, Layer = "Abyssal", Length = 5,
		Motion = { Kind = "blink", ClipRate = 0.9, Every = { 3.5, 6.5 } },
		Fx = {
			Light = { Color = C(150, 60, 255), Range = 10, Brightness = 0.7 },
			Emit = { { Tex = "Smoke", Color = { C(40, 10, 60), C(10, 0, 20) }, Rate = 5, Life = { 1, 1.8 }, Size = { 0.3, 0.8 }, Speed = { 0.2, 0.6 },
				Transparency = 0.5, LightEmission = 0 },
				{ Tex = "Sparkle", Color = { C(170, 80, 255) }, Rate = 3, Life = { 0.5, 1 }, Size = { 0.04, 0.08 }, Speed = { 0.5, 1 }, LightEmission = 1 } },
			Hooked = "blink",
		},
		Lore = "Space breaks around it. Seen in the hadal trench only while a storm rages a mile above, flickering from place to place.",
	},
	ObsidianKing = {
		Name = "Obsidian King", Rarity = "Secret", Biomes = { "SuperUltraDeep" }, Weather = { "Sunny", "Cloudy", "Windy" }, Time = M.Time.Night,
		Depth = { -880, -650 }, Speed = 2.4, Fear = 0, Layer = "Abyssal", Length = 14, Giant = true,
		Motion = { Kind = "majestic", ClipRate = 0.55, Roll = 0.08 },
		Fx = {
			Light = { Color = C(255, 60, 20), Range = 22, Brightness = 0.8, Pulse = 0.5 },
			Emit = { { Tex = "Smoke", Color = { C(30, 26, 26), C(10, 8, 8) }, Rate = 4, Life = { 2, 3.5 }, Size = { 0.2, 0.5 }, Speed = { 0.2, 0.5 },
				Transparency = 0.45, LightEmission = 0 },
				{ Tex = "Fire", Color = { C(255, 70, 20), C(120, 20, 0) }, Rate = 3, Life = { 0.5, 0.9 }, Size = { 0.03, 0.07 }, Speed = { 0.2, 0.4 }, LightEmission = 1 } },
			Hooked = "flare",
		},
		Lore = "A king of volcanic glass, cracked with fire, as long as a longboat. It rules the trench on calm nights.",
	},
	DivineComet = {
		Name = "Divine Comet", Rarity = "Divine", Biomes = { "Shallow", "MidShallow" }, Weather = { "Sunny" }, Time = M.Time.DeepNight,
		Depth = { -60, -4 }, Speed = 7.5, Fear = 1.6, Layer = "Shallow", Length = 4.4,
		Motion = { Kind = "comet", ClipRate = 1.25, Arc = 0.35 },
		Fx = {
			Light = { Color = C(200, 235, 255), Range = 20, Brightness = 1.8 },
			Emit = { { Tex = "Sparkle", Color = { C(255, 255, 255), C(170, 220, 255) }, Rate = 12, Life = { 0.6, 1.2 }, Size = { 0.06, 0.16 },
				Speed = { 0.2, 0.8 }, LightEmission = 1 },
				{ Tex = "Glint", Color = { C(255, 245, 200) }, Rate = 5, Life = { 0.4, 0.8 }, Size = { 0.1, 0.2 }, Speed = { 0, 0.2 }, LightEmission = 1 } },
			Trail = { Color = C(220, 240, 255), Life = 1.4, Width = 0.32, Transparency = 0.2 },
			Hooked = "flare",
		},
		Lore = "A falling star that never hit the bottom. It streaks across the shallows on clear nights, rings of light spinning round it.",
	},
}

-- the hour is inside a window (it may wrap past midnight)
local function inWindow(w: Window?, clock: number): boolean
	if not w then return true end
	if w[1] <= w[2] then return clock >= w[1] and clock < w[2] end
	return clock >= w[1] or clock < w[2]
end
M.InWindow = inWindow

-- ctx = { biome: string, state: string (Weather.State, the CURRENT state), clock: number, y: number? (depth; nil =
-- not checked yet), tol: {below, above}? (the rod's band tolerance) }
function M.Allowed(name: string, ctx: { [string]: any }): boolean
	local f = M.Fish[name]
	if not f then return false end
	if not table.find(f.Biomes, ctx.biome) then return false end
	if not table.find(f.Weather, ctx.state) then return false end
	if not inWindow(f.Time, ctx.clock) then return false end
	if ctx.y then
		local tol = ctx.tol or { 0, 0 }
		if ctx.y < f.Depth[1] - tol[1] or ctx.y > f.Depth[2] + tol[2] then return false end
	end
	return true
end

local order: { string } = {}
for name in M.Fish do table.insert(order, name) end
table.sort(order)
M.Order = order

-- one roll: every fish whose conditions hold gets its own flat chance; the first that hits is returned
function M.Roll(rnd: Random, ctx: { [string]: any }, kind: string, mult: number?): string?   -- mult: x every chance (a rod's Special passive)
	local table_ = M.Chance[kind]
	local test = game:GetService("RunService"):IsStudio() and workspace:GetAttribute("SpecialChanceTest") or nil
	for _, name in order do
		if M.Allowed(name, ctx) then
			local p = typeof(test) == "number" and test or table_[M.Fish[name].Rarity]
			if rnd:NextNumber() < p * (mult or 1) then return name end
		end
	end
	return nil
end

-- (2026-12-10, CatchOdds) the chance M.Roll returns each fish: same order, gates and test override, { [name] = p }
function M.Probabilities(ctx: { [string]: any }, kind: string, mult: number?): { [string]: number }
	local table_ = M.Chance[kind]
	local test = game:GetService("RunService"):IsStudio() and workspace:GetAttribute("SpecialChanceTest") or nil
	local out, left = {}, 1
	for _, name in order do
		if M.Allowed(name, ctx) then
			local p = math.min(1, (typeof(test) == "number" and test or table_[M.Fish[name].Rarity]) * (mult or 1))
			out[name] = left * p
			left *= 1 - p
		end
	end
	return out
end

-- self-check: every fish has a tier, a biome, a weather, a depth band and a known motion; the windows work
do
	local kinds = { drift = 1, phantom = 1, dart = 1, blink = 1, spiral = 1, glide = 1, hover = 1, pulse = 1, majestic = 1, comet = 1, eclipse = 1 }
	for name, f in M.Fish do
		assert(M.Tiers[f.Rarity] and #f.Biomes > 0 and #f.Weather > 0 and f.Depth[1] < f.Depth[2], "SpecialFish: bad entry " .. name)
		assert(kinds[f.Motion.Kind], "SpecialFish: unknown motion on " .. name)
	end
	assert(inWindow({ 19.5, 5 }, 23) and inWindow({ 19.5, 5 }, 2) and not inWindow({ 19.5, 5 }, 12), "SpecialFish: window wrap")
	assert(not M.Allowed("PhantomKoi", { biome = "UltraShallow", state = "Sunny", clock = 23 }), "SpecialFish: weather gate")
	assert(M.Allowed("PhantomKoi", { biome = "UltraShallow", state = "Rain", clock = 23, y = -10 }), "SpecialFish: allowed case")
	assert(not M.Allowed("PhantomKoi", { biome = "Shallow", state = "Rain", clock = 23 }), "SpecialFish: biome gate")
	assert(not M.Allowed("PhantomKoi", { biome = "UltraShallow", state = "Rain", clock = 12 }), "SpecialFish: time gate")
	assert(not M.Allowed("PhantomKoi", { biome = "UltraShallow", state = "Rain", clock = 23, y = -60 }), "SpecialFish: depth gate")
end

return M
