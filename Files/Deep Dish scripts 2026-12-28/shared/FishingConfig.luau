--!strict
-- FishingConfig: rod fishing V2 (vault "Fishing System"). Server rules: FishingServer + FishingData; client: FishingClient,
-- FishBag (hotbar), FishLog (catalogue). Species, biomes, depths, rarity and sizes come from FishConfig / Biomes.
--
-- How a catch is chosen: the hook's biome (Biomes.At) and depth pick which FishConfig species swim in around the
-- bait (same weather / night / rarity odds as the wild schools). Special zones add species or boost rarity on top.
--
-- Per-species fishing stats: FishConfig.Species[x].Fishing = { Behaviour = "Runner", Stamina = 20, Resist = 1.1,
-- Detect = 24, Aggression = 1.4, Caution = 0.3, Bait = { Worm = 1, Fish = 0.5 } } (every field optional).
-- Missing fields come from the species' Behaviour (below); a missing Behaviour is derived (M.BehaviourOf).
local Biomes = require(script.Parent:WaitForChild("Biomes")) :: any
local Ocean = require(script.Parent:WaitForChild("OceanCore")) :: any
local CaveWater = require(script.Parent:WaitForChild("CaveWater")) :: any   -- the cavern's swamp water (bobber only)

local M = {}

M.Remote = "FishingAction"
M.Bait = "Worm"           -- every rod's bait for now (future: bait items)

-- Rod defaults. Every rod Tool carries its stats as attributes (RodId, MaxDepth, LineStrength, ...).
-- The five stats a player compares rods by (2026-12-01 rework, vault "Fishing Rods v2"): Lure (lure speed), Luck, Control,
-- Resilience and MaxKg. MaxDepth is our own axis (how deep the hook goes); LineStrength and ReelSpeed are the fight's
-- own numbers, shown on the cards as Line and Reel.
M.Rod = {
	MaxDepth = 28,         -- studs under the surface the hook can go (the rod's depth range)
	LineStrength = 1,      -- divides the tension: 1.5 = a line that holds 50 % more. Sold rods stay at or under 2.1:
	                       -- past that even a Megalodon's runs no longer strain the line and the reel simply hauls it in
	                       -- (play test 2026-12-01: 2.35 and 2.5 landed one in 17-24 s without easing off once)
	LineLength = 200,      -- studs of line on the spool (caps cast + depth; a rod without one gets MaxDepth + 150)
	ReelSpeed = 9,         -- studs/s the reel takes in
	Control = 0,           -- 0..1: tension builds slower and the line survives longer at critical. Sold rods stay at or
	                       -- under 0.7: past that a burst (F.Burst.Time, up to 2.2 s) can no longer outlast the snap grace
	                       -- (SnapGrace x (1 + Control)) and reeling through anything is safe (play test 2026-12-01, 0.85)
	Lure = 1,              -- fish arrive more often and bite more readily (x)
	Luck = 1,              -- the rarer tiers arrive more often (x; FishingServer LUCK_POW per tier)
	Resilience = 0,        -- 0..1 (HookHold until 2026-12-01): how long a fish needs on a slack line to throw the hook
	                       -- (1.2 s .. 4.8 s), and how much of a thrash or a shock the rod soaks up (M.Soak of it at 1)
	MaxKg = 5,             -- kg the rod is built for: a heavier fish overloads the line (M.Overload)
}
M.Soak = 0.5
-- A fish over the rod's MaxKg: the line holds (kg / MaxKg) ^ Pow times less, the ratio capped at Max. 1.5x over = 25 %
-- weaker, 2x = 38 %, 3x and more = 54 %: a little over is a hard fight, well over snaps. The player is told at the bite
-- ("FishOn" Over), never stopped from trying.
M.Overload = { Pow = 0.7, Max = 3 }
function M.OverloadOf(kg: number, maxKg: number): number   -- 1 = within the rod's weight
	return math.clamp(kg / math.max(maxKg, 0.01), 1, M.Overload.Max) ^ M.Overload.Pow
end

-- ================================================================ the rods (2026-12-02: 29 sold + the admin rod; 2026-12-03: + the ultra, 30 sold)
-- (2026-12-01 rework, vault "Fishing Rods v2"; 2026-12-02 pass, vault "Fishing Rods v3": ten new rods, heavier models,
-- effects moved to RodFX.)
-- Tiers by price and look: Starter / Early = plain rods, NO effects and NO passive (asserted below); Mid = a shape of its
-- own, quiet effects, a mild passive; Late = a decorated head, layered effects, a strong passive; Endgame = an artefact,
-- a full effect composition, a passive that changes how you fish. The first rod is free, the rest are bought (prices and
-- requirements: EconomyConfig.Rods; Economy calls FishingData.GrantRod). Ids are never renamed: saved profiles own them.
-- No rod is best at everything: each leans on one or two stats (Desc says which), so a cheaper rod can be the right one.
--   Stats    see M.Rod above
--   Cast     the throw (FishingClient STYLES); Release = s after letting go when the hook leaves the tip, a key time of
--            that style: take both from CAST, never one alone
--   CanLand  the giants (M.NotOnRod) this rod holds; Giants = true holds every one (the admin rod only: it is what lets
--            the event Abyssal Leviathan onto a line)
--   Passive  { Name, Desc, effects }. Effects (FishingServer; every key optional):
--            Luck, Lure, DeepLure, NightLure, Big, Strength, Zones, Modes, Behaviours ...   as a bait's (GearConfig effects)
--            NightLuck / DayLuck / StormLuck   x luck at night / by day / in rain and storms (EconomyConfig.StormStates)
--            DepthLuck    + this much luck per 100 studs of hook depth
--            Streak = { Per, Max }   + Per luck for each fish landed in a row, up to Max; a lost fish resets it
--            Mutation     x the chance of every catch mutation (shared/Mutations: Shiny ... Stormbound)
--            Special      x the chance of a Secret or Divine fish where one can come
--            BaitSave     chance a bite does not use up the bait
--            Calm         0..1: thrashes and shocks strain the line this much less (on top of Resilience)
--            Tire         x how fast a hooked fish tires
--            Opening      share of its stamina a fish has already lost when the fight starts
--            Freeze = { Every, Time }   every so many seconds of a fight the fish freezes: no pull, no run
--            Bolt = { Every, Drain, Storm }   lightning strikes the fish: Drain of its stamina, x Storm in rain and storms
--            Collapse = { Below, Reel }   under this share of stamina the fish cannot run and comes in Reel times as fast
--            Mercy        line snaps forgiven per fight (the strain falls back instead)
--            Twin         chance a landed fish goes into the bag twice
--            (2026-12-02)
--            XP           x the experience of every catch
--            NoSnag       the line cannot snag;  NoThrow   a slack line never frees the fish
--            Lull         a hooked fish's tricks (abilities) and bursts come this many times less often
--            NoRecover    a hooked fish never regains stamina;  Daze   s at the hook-up when it cannot pull or run
--            Sear         share of its stamina every ability a fish starts costs it
--            Bloom = { Chance, Luck }   after a catch: this chance that the next cast has x Luck
--            Spirit = { Chance, Below }   a snapped line or a thrown hook lands the fish anyway, this often, if its stamina
--                         was under Below (a fish lost at once is lost: no snapping lines on purpose)
--            Fee          share of a landed fish's worth paid in coins at once (the fish is kept)
--            ChainPay     escalating share paid immediately on consecutive landings
--            GiftEvery    one extra Tiny fish per N eligible stored catches
--            Signature    minimum mutation probability, subject to Mutations.MaxTotal
--            ReelBoost / SurgeReel   positive line gain only, permanent / timed
--   FX       { Level, Color, Color2 }: the tier of its effects (1 Mid, 2 Late, 3 Endgame) and its two colours. The effects
--            themselves are RodFX recipes (ReplicatedStorage.RodFX.Recipes, by rod id), built and culled by each client.
--   Colors   the part-built stand-in if a mesh fails to load
local rgb, v3 = Color3.fromRGB, Vector3.new
local CAST = { Lob = { Style = "Lob", Release = 0.3 }, Flick = { Style = "Flick", Release = 0.15 }, Snap = { Style = "Snap", Release = 0.11 },
	Pendulum = { Style = "Pendulum", Release = 0.34 }, Whirl = { Style = "Whirl", Release = 0.42 }, Sunburst = { Style = "Sunburst", Release = 0.36 } }
local function set(...: string): { [string]: boolean }
	local out = {}
	for _, k in { ... } do out[k] = true end
	return out
end
-- every giant but the event fish
local GIANTS = set("MantaRay", "Sunfish", "GreatWhite", "Leviathan", "TitanShark", "Orca", "SpectralWhale", "WhaleShark", "HumpbackWhale",
	"Megalodon", "AbyssSerpent", "ObsidianKing")
M.TierLabel = { Starter = "Starter rod", Early = "Early-game rod", Mid = "Mid-game rod", Late = "Late-game rod", Endgame = "Endgame rod", Admin = "Admin rod" }

M.Rods = {
	-- ---------------------------------------------------------------- starter + early: plain, no effects, no passive
	-- (the starter's numbers are the 2026-11-17 ones the fights were tuned on)
	{ Id = "Driftwood", Name = "Driftwood Rod", Tier = "Starter",
		Desc = "A bleached stick, twine and a whittled spool. Forgiving under strain, but it only reaches 8 m down.",
		Stats = { MaxDepth = 28, LineLength = 170, LineStrength = 0.92, ReelSpeed = 8.5, Control = 0.1, Lure = 0.9, Luck = 1, Resilience = 0.15, MaxKg = 6 },
		Cast = CAST.Lob,
		Colors = { Blank = rgb(196, 180, 150), Grip = rgb(170, 152, 122), Reel = rgb(104, 80, 54), Trim = rgb(138, 106, 68) } },
	{ Id = "Copperline", Name = "Copperline Rod", Tier = "Early",
		Desc = "Straight ash and three copper bands. An honest first upgrade: a little more of everything.",
		Stats = { MaxDepth = 60, LineLength = 210, LineStrength = 1, ReelSpeed = 9, Control = 0.15, Lure = 1, Luck = 1.1, Resilience = 0.25, MaxKg = 12 },
		Cast = CAST.Flick,
		Colors = { Blank = rgb(214, 180, 134), Grip = rgb(62, 42, 30), Reel = rgb(190, 108, 56), Trim = rgb(150, 80, 40) } },
	{ Id = "Reefrunner", Name = "Reefrunner Rod", Tier = "Early",
		Desc = "A slim carbon blank and a quick reel. Bites come fast and line comes in faster, but it is a light rod: big fish overload it.",
		Stats = { MaxDepth = 100, LineLength = 250, LineStrength = 1.2, ReelSpeed = 11.5, Control = 0.2, Lure = 1.35, Luck = 1.15, Resilience = 0.35, MaxKg = 20 },
		Cast = CAST.Snap,
		Colors = { Blank = rgb(38, 40, 44), Grip = rgb(70, 72, 78), Reel = rgb(22, 22, 24), Trim = rgb(40, 150, 150) } },
	{ Id = "Ironwood", Name = "Ironwood Rod", Tier = "Early",
		Desc = "Thick hardwood, iron bands, a reel like a winch. It holds fish three times the Reefrunner's weight, and you wait longer for each one.",
		Stats = { MaxDepth = 110, LineLength = 260, LineStrength = 1.4, ReelSpeed = 8.5, Control = 0.35, Lure = 0.85, Luck = 1.05, Resilience = 0.6, MaxKg = 70 },
		Cast = CAST.Lob,
		Colors = { Blank = rgb(84, 56, 38), Grip = rgb(110, 70, 44), Reel = rgb(120, 122, 128), Trim = rgb(84, 86, 92) } },
	{ Id = "Brassbound", Name = "Brassbound Rod", Tier = "Early",
		Desc = "Polished mahogany and brass, the harbourmaster's own. The best a plain rod gets: nothing it is bad at, nothing it does for you.",
		Stats = { MaxDepth = 135, LineLength = 285, LineStrength = 1.4, ReelSpeed = 10.5, Control = 0.3, Lure = 1.15, Luck = 1.25, Resilience = 0.5, MaxKg = 40 },
		Cast = CAST.Flick,
		Colors = { Blank = rgb(122, 62, 40), Grip = rgb(196, 160, 116), Reel = rgb(214, 170, 84), Trim = rgb(160, 120, 56) } },

	-- ---------------------------------------------------------------- mid game: a shape of its own, quiet effects, a mild passive
	{ Id = "Lanternfish", Name = "Lanternfish Rod", Tier = "Mid",
		Desc = "Its tip curves into an angler's stalk with a small light on the end. A rod for the dark: nights, and the deep.",
		Stats = { MaxDepth = 160, LineLength = 300, LineStrength = 1.45, ReelSpeed = 10, Control = 0.3, Lure = 1.35, Luck = 1.45, Resilience = 0.55, MaxKg = 45 },
		Cast = CAST.Pendulum,
		Passive = { Name = "Lure Light", Desc = "Bites come 30% faster at night and 15% faster in Deep mode.", NightLure = 1.3, DeepLure = 1.15 },
		FX = { Level = 1, Color = rgb(255, 96, 70) },
		Colors = { Blank = rgb(60, 62, 72), Grip = rgb(28, 28, 34), Reel = rgb(82, 84, 94), Trim = rgb(255, 96, 70) } },
	{ Id = "Emberwick", Name = "Emberwick Rod", Tier = "Mid",
		Desc = "Blackened iron with a caged ember for a head. A steady working rod that teaches as it goes: every catch is worth more experience.",
		Stats = { MaxDepth = 150, LineStrength = 1.4, ReelSpeed = 11, Control = 0.4, Lure = 1.25, Luck = 1.35, Resilience = 0.6, MaxKg = 60 },
		Cast = CAST.Lob,
		Passive = { Name = "Kindled", Desc = "Every catch gives 20% more experience.", XP = 1.2 },
		FX = { Level = 1, Color = rgb(255, 150, 60) },
		Colors = { Blank = rgb(28, 26, 30), Grip = rgb(92, 58, 40), Reel = rgb(58, 56, 62), Trim = rgb(255, 150, 60) } },
	{ Id = "Coralbloom", Name = "Coralbloom Rod", Tier = "Mid",
		Desc = "A pearl blank that flowers into a coral fan. Very lucky and very light: it finds rare fish it can barely hold.",
		Stats = { MaxDepth = 140, LineStrength = 1.45, ReelSpeed = 10, Control = 0.2, Lure = 1.15, Luck = 1.95, Resilience = 0.4, MaxKg = 30 },   -- (2026-12-14 balance: was LineStrength 1.3)
		Cast = CAST.Flick,
		Passive = { Name = "Reef's Favour", Desc = "Mutations (including Shiny and Golden) are 60% more likely.", Mutation = 1.6 },
		FX = { Level = 1, Color = rgb(255, 190, 205) },
		Colors = { Blank = rgb(238, 220, 214), Grip = rgb(60, 150, 130), Reel = rgb(250, 236, 214), Trim = rgb(240, 112, 110) } },
	{ Id = "Sporecap", Name = "Sporecap Rod", Tier = "Mid",
		Desc = "Grown on Sporehold, not built. Its spores draw fish quicker than any rod of its price, and they stretch your bait.",
		Stats = { MaxDepth = 190, LineStrength = 1.5, ReelSpeed = 10.5, Control = 0.35, Lure = 1.65, Luck = 1.35, Resilience = 0.5, MaxKg = 55 },
		Cast = CAST.Pendulum,
		Passive = { Name = "Spore Drift", Desc = "25% chance a bite does not use up your bait.", BaitSave = 0.25 },
		FX = { Level = 1, Color = rgb(150, 255, 214) },
		Colors = { Blank = rgb(226, 214, 190), Grip = rgb(120, 96, 70), Reel = rgb(200, 186, 160), Trim = rgb(64, 132, 140) } },
	{ Id = "Glasswing", Name = "Glasswing Rod", Tier = "Mid",
		Desc = "Pale glass, a silver dragonfly asleep on its tip. The steadiest hands of the mid game and a line that forgives, on a rod that cannot take weight.",
		Stats = { MaxDepth = 200, LineStrength = 1.35, ReelSpeed = 12.5, Control = 0.6, Lure = 1.3, Luck = 1.6, Resilience = 0.35, MaxKg = 40 },
		Cast = CAST.Flick,
		Passive = { Name = "Featherlight", Desc = "The line holds 15% more strain.", Strength = 1.15 },
		FX = { Level = 1, Color = rgb(140, 240, 255) },
		Colors = { Blank = rgb(196, 232, 236), Grip = rgb(70, 96, 120), Reel = rgb(206, 212, 222), Trim = rgb(140, 240, 255) } },
	{ Id = "Squall", Name = "Squall Rod", Tier = "Mid",
		Desc = "A brass weather vane on a rod, its cups always turning. The fastest reel of the mid game, and it loves bad weather.",
		Stats = { MaxDepth = 220, LineStrength = 1.55, ReelSpeed = 13, Control = 0.25, Lure = 1.5, Luck = 1.55, Resilience = 0.45, MaxKg = 80 },
		Cast = CAST.Snap,
		Passive = { Name = "Foul-Weather Friend", Desc = "+40% luck in rain and storms.", StormLuck = 1.4 },
		FX = { Level = 1, Color = rgb(170, 226, 255) },
		Colors = { Blank = rgb(52, 66, 78), Grip = rgb(30, 40, 66), Reel = rgb(206, 164, 84), Trim = rgb(86, 160, 140) } },
	{ Id = "Tidecaller", Name = "Tidecaller Rod", Tier = "Mid",
		Desc = "Glowing tide-veins, a nautilus reel, a trident over two waves. The calmest rod of the mid game, built for fish that fight.",
		Stats = { MaxDepth = 260, LineLength = 380, LineStrength = 1.75, ReelSpeed = 12, Control = 0.5, Lure = 1.4, Luck = 1.7, Resilience = 0.8, MaxKg = 150 },
		Cast = CAST.Whirl,
		CanLand = set("MantaRay", "Sunfish"),
		Passive = { Name = "Steady Tide", Desc = "Thrashes and shocks strain the line 35% less. Holds Manta Rays and Sunfish.", Calm = 0.35 },
		FX = { Level = 1, Color = rgb(70, 225, 255) },
		Colors = { Blank = rgb(26, 34, 54), Grip = rgb(54, 44, 72), Reel = rgb(232, 220, 196), Trim = rgb(70, 225, 255) } },

	-- ---------------------------------------------------------------- late game: layered effects, a strong passive
	{ Id = "Mosswood", Name = "Mosswood Warden", Tier = "Late",
		Desc = "A branch from the forest older than the sea, a firefly lantern in its crook. Each fish you bring home grows your next payout.",
		Stats = { MaxDepth = 320, LineStrength = 1.6, ReelSpeed = 12, Control = 0.35, Lure = 1.5, Luck = 2.3, Resilience = 0.6, MaxKg = 120 },
		Cast = CAST.Lob,
		Passive = { Name = "Overgrowth", Desc = "Earn 5% of each catch in coins, growing by 5% per catch up to 30%. Losing a fish resets it.",
			ChainPay = { Per = 0.05, Max = 0.30 } },
		FX = { Level = 2, Color = rgb(214, 255, 130), Color2 = rgb(96, 160, 70) },
		Colors = { Blank = rgb(74, 54, 38), Grip = rgb(56, 40, 30), Reel = rgb(66, 104, 50), Trim = rgb(214, 255, 130) } },
	{ Id = "Relic", Name = "Bridgewright Relic", Tier = "Late",
		Desc = "Three rings round a dot, cut by whoever built the bridge. Slow to draw a bite, but nothing sold holds more weight short of the trench.",
		Stats = { MaxDepth = 380, LineStrength = 1.95, ReelSpeed = 10.5, Control = 0.5, Lure = 1.05, Luck = 1.6, Resilience = 0.9, MaxKg = 1200 },
		Cast = CAST.Sunburst,
		CanLand = set("MantaRay", "Sunfish", "GreatWhite", "Leviathan", "TitanShark", "Orca", "SpectralWhale"),
		Passive = { Name = "Old Stone", Desc = "Draws bigger, heavier fish. Holds the great sharks, Orcas, rays and the Spectral Whale.", Big = 1.5 },
		FX = { Level = 2, Color = rgb(120, 255, 220), Color2 = rgb(150, 150, 144) },
		Colors = { Blank = rgb(156, 114, 60), Grip = rgb(150, 128, 92), Reel = rgb(132, 132, 126), Trim = rgb(120, 255, 220) } },
	{ Id = "Gravewake", Name = "Gravewake Anchor", Tier = "Late",
		Desc = "A drowned ship's anchor on a rod, its chain still wound round it. Slow to draw a bite, but what it hooks stays hooked: no snag, no thrown hook.",
		Stats = { MaxDepth = 420, LineStrength = 1.9, ReelSpeed = 11, Control = 0.45, Lure = 1.2, Luck = 1.9, Resilience = 1, MaxKg = 500 },
		Cast = CAST.Lob,
		CanLand = set("MantaRay", "Sunfish", "GreatWhite", "TitanShark"),
		Passive = { Name = "Dead Man's Grip", Desc = "The line cannot snag and a fish cannot throw the hook. Holds rays, Sunfish and the great sharks.",
			NoSnag = true, NoThrow = true },
		FX = { Level = 2, Color = rgb(120, 255, 214), Color2 = rgb(56, 124, 118) },
		Colors = { Blank = rgb(40, 46, 54), Grip = rgb(140, 120, 88), Reel = rgb(120, 78, 56), Trim = rgb(120, 255, 214) } },
	{ Id = "Frostfang", Name = "Frostholm Fang", Tier = "Late",
		Desc = "A fang of ice from the mountain's cave in a silver claw. The steadiest line of the late game, and its cold stops a fish dead.",
		Stats = { MaxDepth = 440, LineStrength = 1.8, ReelSpeed = 12, Control = 0.62, Lure = 1.35, Luck = 1.85, Resilience = 0.85, MaxKg = 350 },
		Cast = CAST.Snap,
		Passive = { Name = "Deep Freeze", Desc = "Every 9 s of a fight the fish freezes solid for 1.6 s: no pull, no run.", Freeze = { Every = 9, Time = 1.6 } },
		FX = { Level = 2, Color = rgb(180, 244, 255), Color2 = rgb(255, 255, 255) },
		Colors = { Blank = rgb(112, 172, 216), Grip = rgb(210, 206, 196), Reel = rgb(190, 198, 206), Trim = rgb(180, 244, 255) } },
	{ Id = "SirenLyre", Name = "Siren's Lyre", Tier = "Late",
		Desc = "A golden lyre strung with light. Its song draws fish faster than any rod of the late game, and a fish that hears it forgets to fight.",
		Stats = { MaxDepth = 460, LineStrength = 1.6, ReelSpeed = 13.5, Control = 0.5, Lure = 2.1, Luck = 1.9, Resilience = 0.55, MaxKg = 180 },
		Cast = CAST.Whirl,
		CanLand = set("MantaRay", "Sunfish"),
		Passive = { Name = "Lullaby", Desc = "A hooked fish uses its tricks half as often and bursts half as often. Holds Manta Rays and Sunfish.", Lull = 2 },
		FX = { Level = 2, Color = rgb(170, 255, 236), Color2 = rgb(236, 196, 96) },
		Colors = { Blank = rgb(52, 150, 150), Grip = rgb(36, 112, 122), Reel = rgb(236, 196, 96), Trim = rgb(170, 255, 236) } },
	{ Id = "Starcharter", Name = "Starcharter Rod", Tier = "Late",
		Desc = "A brass telescope with an armillary on the end, its planets still turning. Quick to draw a bite, and at night there is no luckier rod this side of the endgame.",
		Stats = { MaxDepth = 500, LineStrength = 1.65, ReelSpeed = 13, Control = 0.4, Lure = 1.9, Luck = 2.5, Resilience = 0.6, MaxKg = 220 },
		Cast = CAST.Whirl,
		Passive = { Name = "Night Sky", Desc = "+50% luck at night. Secret and Divine fish come 50% more often.", NightLuck = 1.5, Special = 1.5 },
		FX = { Level = 2, Color = rgb(255, 236, 170), Color2 = rgb(110, 230, 220) },
		Colors = { Blank = rgb(24, 34, 72), Grip = rgb(36, 50, 98), Reel = rgb(214, 172, 88), Trim = rgb(255, 236, 170) } },
	{ Id = "Sandglass", Name = "Sandglass Rod", Tier = "Late",
		Desc = "An hourglass in a brass frame, a toothed ring turning round it. The quickest reel of the late game, and for the fish time runs only one way.",
		Stats = { MaxDepth = 580, LineStrength = 1.7, ReelSpeed = 14.5, Control = 0.55, Lure = 1.5, Luck = 2.0, Resilience = 0.65, MaxKg = 260 },   -- (2026-12-14 balance: was MaxDepth 540)
		Cast = CAST.Snap,
		CanLand = set("MantaRay", "Sunfish"),
		Passive = { Name = "Borrowed Time", Desc = "Every 5 seconds, reel twice as fast for 2 seconds. Holds Manta Rays and Sunfish.",
			SurgeReel = { Every = 5, Time = 2, Speed = 2 } },
		FX = { Level = 2, Color = rgb(255, 214, 120), Color2 = rgb(214, 168, 84) },
		Colors = { Blank = rgb(86, 58, 44), Grip = rgb(64, 44, 36), Reel = rgb(214, 168, 84), Trim = rgb(255, 214, 120) } },
	{ Id = "Hexlight", Name = "Hexlight Rod", Tier = "Late",
		Desc = "Silver talons round a spell-orb, rune tablets circling it. Even numbers all round: you buy it for what it does to the fish.",
		Stats = { MaxDepth = 580, LineStrength = 1.75, ReelSpeed = 13, Control = 0.45, Lure = 1.7, Luck = 2.1, Resilience = 0.7, MaxKg = 300 },
		Cast = CAST.Whirl,
		Passive = { Name = "Transmutation", Desc = "Mutations are 3 times as likely, and every fish starts the fight 15% tired.", Mutation = 3, Opening = 0.15 },
		FX = { Level = 2, Color = rgb(255, 110, 220), Color2 = rgb(190, 120, 255) },
		Colors = { Blank = rgb(34, 24, 52), Grip = rgb(96, 56, 150), Reel = rgb(206, 206, 220), Trim = rgb(255, 110, 220) } },

	-- ---------------------------------------------------------------- endgame: artefacts
	-- (2026-12-13, Fisch-scale F4) in income order (EconomyConfig asserts prices rise along this list): the Heartstar last, the best rod
	{ Id = "DreamKoi", Name = "Dreaming Koi", Tier = "Endgame",
		Desc = "White lacquer, a crescent moon with a koi curled through it, and a second koi made of light that never stops circling. Quick to draw a bite, and the spirit brings home a little extra catch.",
		Stats = { MaxDepth = 600, LineStrength = 1.85, ReelSpeed = 14, Control = 0.55, Lure = 2.4, Luck = 2.9, Resilience = 0.8, MaxKg = 500 },
		Cast = CAST.Whirl,
		CanLand = set("MantaRay", "Sunfish", "SpectralWhale"),
		Passive = { Name = "Carried Home", Desc = "Every fifth catch brings a tiny companion fish. Keep a second bag slot free. Event fish do not count.",
			GiftEvery = 5 },
		FX = { Level = 3, Color = rgb(170, 240, 255), Color2 = rgb(255, 176, 200) },
		Colors = { Blank = rgb(244, 240, 232), Grip = rgb(160, 40, 44), Reel = rgb(232, 190, 96), Trim = rgb(170, 240, 255) } },
	{ Id = "Cinderforge", Name = "Cinderforge", Tier = "Endgame",
		Desc = "Obsidian split by veins of lava, a claw of black glass shut round a molten core. A brawler: its hook never comes out, and every trick a fish tries burns it.",
		Stats = { MaxDepth = 640, LineStrength = 1.95, ReelSpeed = 13, Control = 0.55, Lure = 1.6, Luck = 2.4, Resilience = 0.85, MaxKg = 2000 },
		Cast = CAST.Sunburst,
		CanLand = set("MantaRay", "Sunfish", "GreatWhite", "Leviathan", "TitanShark", "Orca"),
		Passive = { Name = "Molten Hook", Desc = "The hook cannot be thrown, and every trick a fish uses burns 8% of its stamina. Holds the great sharks, Orcas, rays and Sunfish.",
			NoThrow = true, Sear = 0.08 },
		FX = { Level = 3, Color = rgb(255, 140, 50), Color2 = rgb(255, 80, 30) },
		Colors = { Blank = rgb(26, 22, 28), Grip = rgb(46, 34, 40), Reel = rgb(84, 78, 84), Trim = rgb(255, 140, 50) } },
	{ Id = "Dawnbringer", Name = "Dawnbringer", Tier = "Endgame",
		Desc = "White wings behind a turning sun. The surest hands of any rod, luck to match, and one mistake forgiven in every fight.",
		Stats = { MaxDepth = 620, LineStrength = 1.9, ReelSpeed = 14, Control = 0.7, Lure = 1.8, Luck = 3.2, Resilience = 0.9, MaxKg = 600 },
		Cast = CAST.Sunburst,
		CanLand = set("MantaRay", "Sunfish", "SpectralWhale", "WhaleShark"),
		Passive = { Name = "Benediction", Desc = "+50% luck by day. Once a fight, a line that would snap holds instead.", DayLuck = 1.5, Mercy = 1 },
		FX = { Level = 3, Color = rgb(255, 228, 140), Color2 = rgb(255, 255, 255) },
		Colors = { Blank = rgb(244, 238, 222), Grip = rgb(222, 212, 190), Reel = rgb(240, 196, 90), Trim = rgb(255, 228, 140) } },
	{ Id = "Bloomheart", Name = "Bloomheart", Tier = "Endgame",
		Desc = "A living branch crowned by a great lotus. Lucky, and now and then it flowers: the cast after a bloom is twice as lucky again.",
		Stats = { MaxDepth = 660, LineStrength = 1.85, ReelSpeed = 14, Control = 0.5, Lure = 2.0, Luck = 2.8, Resilience = 0.75, MaxKg = 300 },
		Cast = CAST.Pendulum,
		CanLand = set("MantaRay", "Sunfish"),
		Passive = { Name = "Full Bloom", Desc = "12% Blossom chance. Blossom fish are worth 50% more in dishes. A catch can double your next cast's luck.",
			Bloom = { Chance = 0.3, Luck = 2 }, Signature = { Id = "Blossom", Chance = 0.12 } },
		FX = { Level = 3, Color = rgb(255, 150, 190), Color2 = rgb(255, 224, 120) },
		Colors = { Blank = rgb(98, 70, 48), Grip = rgb(74, 52, 38), Reel = rgb(150, 112, 70), Trim = rgb(255, 150, 190) } },
	{ Id = "Stormwall", Name = "Stormwall Sovereign", Tier = "Endgame",
		Desc = "A steel fork with a standing bolt, the storm wall itself turning round it. Nothing draws a bite faster, and its lightning does half the fighting.",
		Stats = { MaxDepth = 760, LineStrength = 1.95, ReelSpeed = 15, Control = 0.5, Lure = 2.6, Luck = 2.5, Resilience = 0.8, MaxKg = 1500 },
		Cast = CAST.Sunburst,
		CanLand = set("MantaRay", "Sunfish", "GreatWhite", "Leviathan", "TitanShark", "Orca", "Megalodon"),
		Passive = { Name = "Eye of the Storm", Desc = "Lightning drains 10% stamina every 6s. 8% chance of Electric fish. Storms double both effects and luck.",
			Bolt = { Every = 6, Drain = 0.1, Storm = 2 }, StormLuck = 2, Signature = { Id = "Electric", Chance = 0.08, Storm = 0.16 } },
		FX = { Level = 3, Color = rgb(150, 240, 255), Color2 = rgb(90, 160, 255) },
		Colors = { Blank = rgb(40, 48, 66), Grip = rgb(44, 40, 48), Reel = rgb(172, 180, 194), Trim = rgb(150, 240, 255) } },
	{ Id = "Nullspire", Name = "Nullspire", Tier = "Endgame",
		Desc = "A spire split round a hole in the world. The quickest reel there is and a light line: it wins fights by ending them early.",
		Stats = { MaxDepth = 800, LineStrength = 1.8, ReelSpeed = 15.5, Control = 0.45, Lure = 2.3, Luck = 2.7, Resilience = 0.7, MaxKg = 400 },   -- (2026-12-14 balance: was MaxDepth 700)
		Cast = CAST.Flick,
		CanLand = set("MantaRay", "Sunfish", "ObsidianKing"),
		Passive = { Name = "Collapse", Desc = "Below 35% stamina a fish cannot run and comes in 3 times as fast. 12% of catches come back twice.",
			Collapse = { Below = 0.35, Reel = 3 }, Twin = 0.12 },
		FX = { Level = 3, Color = rgb(176, 96, 255), Color2 = rgb(40, 10, 70) },
		Colors = { Blank = rgb(14, 12, 20), Grip = rgb(28, 24, 42), Reel = rgb(74, 52, 126), Trim = rgb(176, 96, 255) } },
	{ Id = "GildedTide", Name = "Gilded Tide", Tier = "Endgame",
		Desc = "Royal blue and gold, a crowned spear with a sapphire at its heart. Not the luckiest rod and not the fastest: it simply pays. Every fish it lands is paid for twice.",
		Stats = { MaxDepth = 800, LineStrength = 1.9, ReelSpeed = 14, Control = 0.6, Lure = 1.9, Luck = 2.6, Resilience = 0.85, MaxKg = 1200 },   -- (2026-12-14 balance: was MaxDepth 700)
		Cast = CAST.Sunburst,
		CanLand = set("MantaRay", "Sunfish", "GreatWhite", "Orca", "WhaleShark"),
		Passive = { Name = "King's Share", Desc = "Every fish you land pays 30% of its worth in coins at once, and you keep the fish. Holds Great Whites, Orcas, Whale Sharks, rays and Sunfish.",
			Fee = 0.3 },
		FX = { Level = 3, Color = rgb(90, 170, 255), Color2 = rgb(244, 200, 88) },
		Colors = { Blank = rgb(30, 46, 120), Grip = rgb(22, 32, 86), Reel = rgb(244, 200, 88), Trim = rgb(90, 170, 255) } },
	{ Id = "HadalMaw", Name = "Hadal Maw", Tier = "Endgame",
		Desc = "A spine for a rod, a trench hunter's jaws for a head. It reaches the very bottom and holds anything that lives there. The deeper the hook, the luckier.",
		Stats = { MaxDepth = 920, LineLength = 1080, LineStrength = 2.1, ReelSpeed = 12.5, Control = 0.55, Lure = 1.4, Luck = 2.2, Resilience = 0.95, MaxKg = 6000 },
		Cast = CAST.Sunburst,
		CanLand = GIANTS,
		Passive = { Name = "Crushing Depths", Desc = "+10% luck for every 30 m of hook depth. Fish tire 20% faster. Holds every giant of the sea.", DepthLuck = 0.1, Tire = 1.2 },
		FX = { Level = 3, Color = rgb(90, 255, 220), Color2 = rgb(255, 60, 50) },
		Colors = { Blank = rgb(18, 16, 20), Grip = rgb(34, 28, 36), Reel = rgb(222, 210, 184), Trim = rgb(90, 255, 220) } },
	-- ultra endgame (2026-12-03 night, vault "Fishing Rods v5"): just under the Heartstar (Fisch-scale 2026-12-13: the Heartstar is the best rod) and Tier "Endgame" (its card label
	-- and FX level). Every stat stays under the one another rod's Desc calls the best (Heartstar's luck, Nullspire's reel,
	-- Stormwall's lure, Dawnbringer's control); it leads only in weight.
	{ Id = "GalleyCleaver", Name = "Wenna's Cleaver", Tier = "Endgame",
		Desc = "Wenna Kettle's own cleaver: Trench star-metal, a fish's bones in the blade, blue fire on the edge. The heaviest rod there is: it holds every giant, and what it lands comes bigger.",
		Stats = { MaxDepth = 920, LineLength = 1080, LineStrength = 2.05, ReelSpeed = 14.5, Control = 0.6, Lure = 2.2, Luck = 3.3, Resilience = 1, MaxKg = 8000 },
		Cast = CAST.Snap,
		CanLand = GIANTS,
		Passive = { Name = "The Galley's Cut", Desc = "Big and Huge fish come 60% more often and fish tire 5% faster. Holds every giant of the sea.",
			Big = 1.6, Twin = 0, Tire = 1.05 },   -- (Fisch-scale F13, 2026-12-13: was Twin 0.15, Tire 1.25; it out-earned the Heartstar)
		FX = { Level = 3, Color = rgb(80, 160, 255), Color2 = rgb(255, 226, 150) },
		Colors = { Blank = rgb(64, 74, 92), Grip = rgb(98, 44, 40), Reel = rgb(198, 112, 66), Trim = rgb(80, 160, 255) } },
	{ Id = "Heartstar", Name = "Heartstar Rod", Tier = "Endgame",
		Wings = true,   -- frost wings and a hover while it is in hand (HeartstarFlight, FishingClient "winged rods"; 2026-12-06)
		Desc = "A shard of the star that made the Dish, held in a golden cradle. The luckiest rod there is, and the only one the rarest fish come looking for.",
		Stats = { MaxDepth = 920, LineLength = 1080, LineStrength = 2.0, ReelSpeed = 15, Control = 0.65, Lure = 2.2, Luck = 3.6, Resilience = 1, MaxKg = 3000 },
		Cast = CAST.Sunburst,
		CanLand = GIANTS,
		Passive = { Name = "Starlight", Desc = "Reel 15% faster. 0.1% Celestial chance, 4x other mutation odds and 2.5x Secret and Divine odds. Holds every giant.",
			Special = 2.5, Mutation = 4, ReelBoost = 1.15, Signature = { Id = "Celestial", Chance = 0.001 } },
		FX = { Level = 3, Color = rgb(255, 240, 200), Color2 = rgb(130, 236, 255) },
		Colors = { Blank = rgb(20, 22, 44), Grip = rgb(52, 46, 104), Reel = rgb(238, 192, 84), Trim = rgb(255, 240, 200) } },

	{ Id = "Plumb", Name = "Bridgewright's Plumb", Tier = "Late", Trial = "ODDITIES",
		Desc = "A sounding weight cut from the dry stone below the harbour.",
		Stats = { MaxDepth = 480, LineStrength = 1.7, ReelSpeed = 12, Control = 0.5, Lure = 1.6, Luck = 2, Resilience = 0.6, MaxKg = 200 },
		Cast = CAST.Whirl,
		Passive = { Name = "Three Rings", Desc = "See secret signs by day. Secret and Divine fish appear 30% more often where conditions allow.", Special = 1.3 },
		FX = { Level = 2, Color = rgb(255, 202, 111), Color2 = rgb(92, 192, 179) },
		Colors = { Blank = rgb(53, 81, 76), Grip = rgb(63, 39, 29), Reel = rgb(115, 108, 87), Trim = rgb(229, 174, 76) } },
	{ Id = "Prismhorn", Name = "Prismhorn", Tier = "Endgame", Trial = "MOSSWOOD",
		Companion = "Unicorn",
		Passive = { Name = "After the Rain", Desc = "Your unicorn helps reel 18% faster. 2% Rainbow chance.",
			ReelBoost = 1.18, Signature = { Id = "Rainbow", Chance = 0.02 } },
		Desc = "A whole foal in one rod: a pink hoof for a pommel, a rainbow plait for a grip and a twisted horn for a tip. A little winged unicorn comes with it.",
		Stats = { MaxDepth = 920, LineLength = 1080, LineStrength = 2.0, ReelSpeed = 14.5, Control = 0.62, Lure = 2.0, Luck = 3.2, Resilience = 1, MaxKg = 3000 },
		Cast = CAST.Sunburst,
		CanLand = GIANTS,
		FX = { Level = 3, Color = rgb(255, 150, 195), Color2 = rgb(150, 215, 255) },   -- Level >= 2 plays its Fly (RodFX recipe)
		Colors = { Blank = rgb(255, 244, 228), Grip = rgb(255, 150, 195), Reel = rgb(250, 205, 95), Trim = rgb(180, 145, 240) } },

	{ Id = "Sunturner", Name = "Sunturner", Tier = "Endgame", Trial = "GREYWACKE",
		Passive = { Name = "Sun's Favour", Desc = "Daylight gives a 20% chance of Sunblessed fish worth twice as much. Day luck peaks at +50% in clear skies.",
			Solar = { Horizon = 0.2, Noon = 0.5, Cloud = 0.5 }, Signature = { Id = "Sunblessed", Chance = 0.20, Day = true } },
		Desc = "A whole sunflower in one rod: a striped seed for a pommel, a bud for a reel, heart leaves up the stalk and the great bloom turned to the sun, a fallen-star ember at its heart.",
		Stats = { MaxDepth = 920, LineLength = 1080, LineStrength = 2.0, ReelSpeed = 14.5, Control = 0.62, Lure = 2.0, Luck = 2.35, Resilience = 1, MaxKg = 3000 },
		Cast = CAST.Sunburst,
		CanLand = GIANTS,
		FX = { Level = 3, Color = rgb(255, 196, 30), Color2 = rgb(255, 104, 0) },   -- Level >= 2 plays its Fly (RodFX recipe)
		Colors = { Blank = rgb(90, 132, 55), Grip = rgb(190, 150, 90), Reel = rgb(232, 182, 70), Trim = rgb(255, 190, 30) } },

	-- ---------------------------------------------------------------- the admin rod (user, 2026-11-24): owners only, never
	-- sold; its line never snaps, snags or goes slack enough to throw. Its 2026-11-17 model and glow are kept.
	{ Id = "Leviathan", Name = "Leviathan Rod", Tier = "Admin",
		Admin = true,
		Desc = "Sun-gold and black, warm to the touch. An admin rod: its line never breaks, and it reels in anything.",
		Stats = { MaxDepth = 920, LineLength = 1080, LineStrength = math.huge, ReelSpeed = 14, Control = 0.6, Lure = 1.6, Luck = 2.4, Resilience = 1, MaxKg = math.huge },
		Cast = CAST.Sunburst,
		Glow = { Range = 10, Brightness = 1.5, Sparkle = 8 },
		Giants = true,
		Colors = { Blank = rgb(26, 22, 18), Grip = rgb(40, 30, 20), Reel = rgb(230, 176, 60), Trim = rgb(255, 200, 70) } },
}
-- rod companions (FishingConfig Rods[].Companion): the model is loaded by server/Companions into
-- ReplicatedStorage.Companions.<Kind>; the client that flies it is client/UnicornPet
M.Companions = {
	Unicorn = { Asset = 75729796810652, Scale = 1.15 },   -- assets/blender/unicorn_pet_gen.py, joints in UnicornPetData
}
M.RodById = {}
for i, r in M.Rods do
	r.Order = i
	M.RodById[r.Id] = r
	r.Stats.LineLength = r.Stats.LineLength or r.Stats.MaxDepth + 150
end

-- does this rod hold that species? (the giants: M.NotOnRod below)
function M.CanLand(rod: any, species: string): boolean
	return not M.NotOnRod[species] or rod.Giants == true or (rod.CanLand ~= nil and rod.CanLand[species] == true)
end

-- how the stats read on a card: Lure and Luck as a bonus over the plain rod, the rest as they are
function M.StatText(key: string, v: number): string
	if key == "Lure" or key == "Luck" then
		local pct = math.floor((v - 1) * 100 + 0.5)
		return (pct >= 0 and "+" or "") .. pct .. "%"
	elseif key == "Control" or key == "Resilience" then
		return math.floor(v * 100 + 0.5) .. "%"
	elseif key == "MaxKg" then
		return v == math.huge and "any" or (v >= 1000 and string.format("%.1f t", v / 1000) or string.format("%d kg", v))
	elseif key == "MaxDepth" then
		return M.Metres(v) .. " m"
	elseif key == "LineStrength" then
		return v == math.huge and "unbreakable" or string.format("%.2fx", v)
	elseif key == "ReelSpeed" then
		return string.format("%.1f m/s", v * 0.3)   -- 0.3 m per stud, as M.Metres
	end
	return tostring(v)
end

function M.SolarLuck(solar: any, clock: number, dawn: number, dusk: number, state: string): number
	if clock < dawn or clock >= dusk then return 1 end
	local height = if clock <= 12 then (clock - dawn) / (12 - dawn) else (dusk - clock) / (dusk - 12)
	local bonus = solar.Horizon + (solar.Noon - solar.Horizon) * math.sin(height * math.pi / 2)
	return 1 + bonus * (if state == "Sunny" or state == "Calm" or state == "Windy" then 1 else solar.Cloud)
end

-- self-check: the tiers keep their promises, and every passive / effect key is one the server knows
do
	local KEYS = set("Name", "Desc", "Luck", "Lure", "DeepLure", "NightLure", "Big", "Strength", "Zones", "DayZones", "Modes", "Behaviours", "NightLuck",
		"DayLuck", "StormLuck", "DepthLuck", "Streak", "Mutation", "Special", "BaitSave", "Calm", "Tire", "Opening", "Freeze", "Bolt", "Collapse", "Mercy",
		"Twin", "XP", "NoSnag", "NoThrow", "Lull", "NoRecover", "Daze", "Sear", "Bloom", "Spirit", "Fee", "Solar", "ChainPay", "GiftEvery", "ReelBoost", "SurgeReel", "Signature")
	for _, r in M.Rods do
		assert(M.TierLabel[r.Tier], "FishingConfig: unknown tier on " .. r.Id)
		for k in M.Rod do assert(r.Stats[k] ~= nil, "FishingConfig: " .. r.Id .. " lacks the stat " .. k) end
		assert(r.Cast and r.Cast.Style and r.Cast.Release, "FishingConfig: " .. r.Id .. " needs a cast from CAST")
		assert(r.Admin or r.Stats.Control <= 0.7, "FishingConfig: " .. r.Id .. " has more Control than a burst can beat (see M.Rod.Control)")
		assert(r.Admin or r.Stats.LineStrength <= 2.1, "FishingConfig: " .. r.Id .. " has a line no fish can strain (see M.Rod.LineStrength)")
		if r.Tier == "Starter" or r.Tier == "Early" then
			assert(not r.Passive and not r.FX and not r.Glow and not r.CanLand, "FishingConfig: early rods are plain (" .. r.Id .. ")")
		elseif not r.Admin then
			assert(r.Passive and r.Passive.Name and r.Passive.Desc and r.FX, "FishingConfig: " .. r.Id .. " needs a Passive and FX")
			assert(r.FX.Level == ({ Mid = 1, Late = 2, Endgame = 3 })[r.Tier] and r.FX.Color, "FishingConfig: " .. r.Id .. " FX level does not match its tier")
		end
		if r.Passive then
			for k in r.Passive do assert(KEYS[k], "FishingConfig: " .. r.Id .. " passive has an unknown effect " .. k) end
		end
	end
end
M.StarterRod = "Driftwood"
M.RodName = "Driftwood Rod"   -- legacy name of the old single rod

-- a rod Tool (any rod): the RodId attribute marks it
function M.IsRod(inst: Instance?): boolean
	return inst ~= nil and inst:IsA("Tool") and inst:GetAttribute("RodId") ~= nil
end

-- casting
-- 2026-11-17 (user: "a lot bigger, more realistic, Deep more fun"): 8-42 -> 10-100 studs for every rod. Every rod's
-- LineLength went +60 on every rod, so a fish on a full cast keeps the same run room as before (Driftwood 170 - 100 = 70,
-- was 110 - 42 = 68) before the spool runs out.
M.MinCast = 10
M.MaxCast = 100
M.ChargeTime = 1.1        -- s from empty to full power; holding on swings it back down
M.Release = 0.16          -- s after release when the hook leaves the rod tip (matches the swing animation)
M.FlightBase = 0.35       -- hook flight = FlightBase + distance / FlightSpeed
-- long casts (the user, 2026-11-17): short casts keep each rod's own throw; past half power the cast gets a longer
-- wind-up (up to LongWind s more before the throw, so the line leaves the tip that much later) and the caster leans far
-- back (FishingClient). CastLong(power) = 0 up to half power, 1 at full.
M.LongWind = 0.4
function M.CastLong(power: number): number
	local k = math.clamp((power - 0.45) / 0.55, 0, 1)
	return k * k * (3 - 2 * k)
end
M.FlightSpeed = 75        -- (was 55 with the 42-stud range) a full cast flies ~1.7 s
M.MinWaterDepth = 3       -- seabed at least this far under the landing spot
M.Cooldown = 0.8

-- the hook in the water. Reeling draws it toward the rod tip; let go and it glides (sinking eases back in over
-- SinkGlide s), so short taps hold it at a depth. Fish are not scared by reeling: a moving bait draws them from
-- farther (LivelyDetect), predators chase it, and only cautious fish wait for it to stop before they bite.
M.SinkSpeed = 6           -- studs/s, plain
M.EmptyReel = 2.5         -- reeling with no fish on runs at ReelSpeed x this (a 100-stud cast comes back in ~5 s, not 12)
M.SinkFast = 15           -- giving line in the upper water
-- Accelerate only on a deliberate plunge. Letting go still gives precision at every depth.
local function plunge(biome: string?): (number, number, number)
	if biome == "SuperUltraDeep" then return 75, 350, 52 end
	return 150, 450, 22.5
end
function M.GiveLineSpeed(depth: number, biome: string?): number
	local start, finish, top = plunge(biome)
	return M.SinkFast + (top - M.SinkFast) * math.clamp((depth - start) / (finish - start), 0, 1)
end

-- Base travel time for RodBalance, integrating 1 / speed through the ramp.
function M.GiveLineTime(depth: number, biome: string?): number
	local rampStart, rampEnd, topSpeed = plunge(biome)
	local slope = (topSpeed - M.SinkFast) / (rampEnd - rampStart)
	local upper = math.clamp(depth, 0, rampStart) / M.SinkFast
	local ramp = math.log(M.GiveLineSpeed(depth, biome) / M.SinkFast) / slope
	return upper + ramp + math.max(0, depth - rampEnd) / topSpeed
end
M.SinkGlide = 0.7
M.LivelyDetect = 1.4
M.FloorGap = 1.5          -- the hook stops this far above the seabed
M.ReeledIn = 5            -- hook this close to the rod tip = out of the water, session over

-- Depth modes (every rod; Player attribute FishMode, set by the server, key Q / D-pad up / the HUD plaque):
--   Shallow: a bobber rides the waves and holds the bait Leader studs under the surface. Small surface and reef fish.
--   Deep:    a sinker takes the bait down to the rod's MaxDepth (Driftwood 28 studs = 8 m). Bigger, rarer, deeper fish.
-- Each species belongs to one mode (ModeOf); Sizes skews the size roll (x weight per size name).
M.Modes = {
	Default = "Shallow",
	Leader = 2.2,
	-- (2026-12-14) with a bobber out (Shallow, Sink / Fight) you may shuffle a little: x your walk speed, within CreepR
	-- studs of where you cast (FishingClient lockMove). Deep keeps you still.
	Creep = 0.25, CreepR = 6,
	-- Sizes: x the size class weights (shared/FishSizes classes, 2026-12-10; were Mini / Small / Big / Huge)
	Shallow = { Label = "SHALLOW", Sizes = { Tiny = 1.5, Small = 1.3, Large = 0.6, Huge = 0.35, Colossal = 0.35 } },
	Deep = { Label = "DEEP SEA", Sizes = { Tiny = 0.4, Small = 0.7, Large = 1.4, Huge = 1.8, Colossal = 1.8 } },
}
-- small fish (the default size table) living within 15 studs of the surface, off the seabed = Shallow; the rest Deep
function M.ModeOf(spec: any): string
	if spec.Cave then return "Shallow" end   -- Gloamfen cave fish: the cave is bobber only, whatever their Depth says
	return (spec.Sizes == nil and not spec.Bottom and spec.Depth[2] >= -15) and "Shallow" or "Deep"
end

-- fish around the hook
M.SpawnDist = { 42, 54 }  -- studs from the hook: fish swim in from beyond what the camera sees and leave the same way
M.DespawnDist = 58
M.RiseTolerance = 25      -- a fish leaves its depth band by at most this much to reach bait above it
M.SinkTolerance = 10

-- fight
-- Lock the assistance at bite depth so the reel never stalls halfway back up.
function M.TrenchAssist(biome: string?, depth: number): number
	return if biome == "SuperUltraDeep" then math.clamp((depth - 350) / 350, 0, 1) else 0
end
M.TrenchReel = 3.8
M.TrenchFatigue = 1.8
M.FightSpeed = 1.6        -- times the species' cruising speed at full effort
M.LandDist = 6            -- line this short = fish at the boat, caught
M.LandLift = 1.4          -- s the caught fish takes to rise from the water to the rod tip
M.LandTime = 2.4          -- s of the whole landing: the lift, then the fish hangs on the line before it goes in the bag
M.Tension = { Yellow = 0.45, Orange = 0.7, Critical = 0.88 }
-- difficulty (scalar sim, perfect-reaction player on a matching rod: commons ~6-35 s, rares ~40-55 s, legendaries
-- ~1-3 min, giant exotics ~4 min; fresh hold tension on the starter rod 0.4-0.6 for commons, never critical; the
-- 2026-11-17 starter buff (strength 0.8 -> 0.92) lowers that a little. Live: a Medium Clownfish on Driftwood, Shallow
-- mode, landed in ~5 s at 0.70 peak tension)
-- (2026-11-17: size scale replaced by the fish's weight, M.Heavy below; times unchanged for starter commons)
M.StaminaScale = 2        -- every hooked fish's stamina x this (on top of weight and rarity)
M.ResistScale = 1.25      -- every hooked fish's pull x this
M.Hold = { 0.25, 0.4 }    -- effort of a "resting" fish: it never stops pulling, it only eases to this
-- power burst: an all-out pull long enough (> SnapGrace) that reeling through it snaps the line. Fresher fish burst
-- more often (Chance x stamina share) and never below MinStamina; effort^2 makes bursts eat stamina, holding barely.
M.Burst = { Chance = 0.35, Effort = 1.7, Time = { 1.4, 2.2 }, MinStamina = 0.3 }
-- stamina as a tug-of-war (2026-11-17, user brief "Phase 4"). Spend = one-off cost of each manoeuvre (a share of the
-- pool, but of at most SpendCap stamina, so a giant's run costs what a common's does) on top of the continuous drain; Recover = share per second regained while the line is slack (tension < 0.1,
-- the same test that lets a fish throw the hook) or while it rests on a loose line. Tier (by the species' swimming
-- layer, FishConfig.Layers) scales burst chance and recovery, and the pool by its square root; never the pull (a pull
-- past 0.85 x line strength makes a fish unlandable). TiredBelow = stamina share under which a fish shows it (rolls
-- onto its side, slower tail beat, weaker head-shakes).
M.Fatigue = {
	Spend = { Dash = 0.03, Run = 0.035, Dive = 0.03, Resist = 0.01, Burst = 0.06, Final = 0.05, Turn = 0.015,
		Thrash = 0.012, Surge = 0.05, Leap = 0.05, Shock = 0.02 },
	SpendCap = 20,   -- costs are a share of at most this much stamina (about a common's pool): big pools pay the same
	Recover = 0.05,
	Tier = { Shallow = 0.85, Mid = 1, Deep = 1.2, Abyssal = 1.35 },
	TiredBelow = 0.5,
}
function M.TierOf(spec: any): number
	return M.Fatigue.Tier[spec.Bottom and "Mid" or (spec.Layer or "Mid")] or 1
end
-- snag: a hooked fish's runs head straight for the nearest cover (seabed, rock, ledge, wreck; Reef decor is not
-- queryable so coral does not count) within Search studs. Touching it while the player is NOT reeling for Touch s breaks
-- the line ("Snagged"). Grace s after the hook it cannot snag (bait rests on the seabed). Live (Reefrunner, a bot that
-- reels on every FishSnag warning): a rare Barracuda near the bottom was landed once and lost once; idle = snagged.
M.Snag = { Search = 40, Every = 0.5, Touch = 1.0, Grace = 2.0 }
M.SnapGrace = 1.1         -- s of critical tension while reeling before the line snaps (time to react)
-- Shallow mode strike (the user, 2026-11-18): when the bobber's "!" mark goes up, you have this long to start reeling
-- or the fish spits the hook ("Thrown"); rarer fish give you less time. Deep mode keeps the slack-line rule only.
-- Rarer fish are warier at the bait (the user, 2026-11-18), per rarity rank above Common (Uncommon 1 .. Unique 6):
-- Caution + 0.08 per rank (capped 0.95: bites less, waits out a moving bait above 0.5, more often swims off after a
-- look) and the circling time x (1 + 0.3 per rank). Common fish are unchanged.
M.RareWary = { Caution = 0.08, Inspect = 0.3 }
M.ShallowReact ={ Common = 1.6, Uncommon = 1.4, Rare = 1.2, Epic = 1.05, Legendary = 0.9, Mythical = 0.75, Unique = 0.65 }
M.MaxBag = 40             -- fish carried; more are released after counting in the log

-- input (configurable): Reel = the Tool's activation (left mouse / tap / R2); these are extra actions
M.Controls = {
	GiveLine = { Enum.KeyCode.LeftControl, Enum.KeyCode.RightControl, Enum.KeyCode.ButtonL2 },   -- hold: the sinker drops fast (Deep) / ease a fish; right mouse stays free to turn the camera
	CutLine = { Enum.KeyCode.X, Enum.KeyCode.ButtonB },
	Mode = { Enum.KeyCode.Q, Enum.KeyCode.DPadUp },   -- Shallow <-> Deep while a rod is in hand
}

-- licensed sounds (Roblox Creator Store, Roblox-licensed partner catalogue, Pro Sound Effects; found 2026-11-17)
M.Sounds = {
	Reel = "rbxassetid://9114454025",   -- Pro Sound Effects "Fishing Reel 2": soft clicks, weight on the line (looped, faded)
	Zip = "rbxassetid://9114449412",    -- Pro Sound Effects "Fishing Reel 19": drag buzz while a fish takes line (looped, faded)
	Creak = "rbxassetid://9125406760",  -- Bow Stretches Wood Creaking: rod under high tension
	Cast = "rbxassetid://9114156616",   -- Doppler Whooshes Crackly Airy Bursts 1
	-- 2026-11-21 cast pass (Pro Sound Effects, Roblox audio library): the rod's swish at the throw and the line peeling off
	-- the spool while the bait flies
	Swish = "rbxassetid://9113942267",  -- Cord Swishes Singles Fast 8 (1.4 s)
	LineOut = "rbxassetid://9114452629", -- Fishing Reel 6: hi-pitched zuzz, accelerating, then a constant buzz (1.3 s)
	-- no licensed line-snap was found: Snap = the creak pitched up (stand-in until a library sound is uploaded)
}

-- behaviour types. Stamina / Resist are scaled per fish by size and rarity. Moves = weights of fight manoeuvres:
-- Dash (short burst), Run (long run), Resist (thrashing in place), Dive (down and away); Final = one last run when spent.
M.Behaviours = {
	Darter = { Stamina = 5, Resist = 0.45, Detect = 16, Aggression = 1.4, Caution = 0.2, Inspect = { 0.6, 1.5 },
		Moves = { Dash = 5, Resist = 2, Run = 1 }, Rest = { 0.5, 1.2 }, Final = false, Bait = { Worm = 1, Fish = 0.4 } },
	Cautious = { Stamina = 7, Resist = 0.55, Detect = 13, Aggression = 0.8, Caution = 0.7, Inspect = { 2.5, 5 },
		Moves = { Dash = 3, Run = 2, Resist = 1 }, Rest = { 0.8, 1.6 }, Final = false, Bait = { Worm = 1, Fish = 0.5 } },
	Bottom = { Stamina = 9, Resist = 0.7, Detect = 11, Aggression = 0.7, Caution = 0.4, Inspect = { 1.2, 3 },
		Moves = { Dive = 4, Resist = 4, Dash = 1 }, Rest = { 0.8, 1.8 }, Final = true, Bait = { Worm = 1, Fish = 0.6 } },
	Predator = { Stamina = 12, Resist = 0.85, Detect = 26, Aggression = 1.8, Caution = 0.1, Inspect = { 0.2, 0.8 }, ChaseLure = true,
		Moves = { Run = 3, Dash = 3, Resist = 2 }, Rest = { 0.6, 1.4 }, Final = true, Bait = { Worm = 0.6, Fish = 1 } },
	Runner = { Stamina = 16, Resist = 0.8, Detect = 20, Aggression = 1.5, Caution = 0.35, Inspect = { 0.8, 2 },
		Moves = { Run = 6, Dash = 2 }, Rest = { 0.5, 1.0 }, Final = true, Bait = { Worm = 0.8, Fish = 1 } },
	Bruiser = { Stamina = 20, Resist = 1.05, Detect = 18, Aggression = 0.9, Caution = 0.45, Inspect = { 1.5, 3.5 },
		Moves = { Resist = 5, Dive = 3, Run = 1 }, Rest = { 1.0, 2.0 }, Final = true, Bait = { Worm = 0.8, Fish = 1 } },
}

-- giants: only a rod whose CanLand names them holds these (M.CanLand; Giants = true, the admin rod, holds all)
M.NotOnRod = { HumpbackWhale = true, Megalodon = true, AbyssSerpent = true, GreatWhite = true, MantaRay = true, Sunfish = true,
	-- v5 giants (16+ studs, 2026-11-18)
	Orca = true, WhaleShark = true, SpectralWhale = true, AbyssalLeviathan = true, TitanShark = true, Leviathan = true,
	ObsidianKing = true }

-- Fight abilities (server: FishingServer.stepFight; clients see the fish's "Act" attribute and FX attributes):
--   Leap   near the surface the fish jumps clear of the water; reeling through the leap spikes the line (ease off!)
--   Shock  an electric jolt: the tension jumps and the reel slips for a moment (sparks)
--   Thrash violent head-shakes: three quick tension spikes
--   Surge  a sudden all-out run that ignores rest
--   Ink    the first dash clouds the water with ink and the fish breaks hard to one side
-- A fish gets its species' abilities plus its rarity's and variant's. Rarer fish also throw the hook more readily.
M.Abilities = {
	BySpecies = {
		Sailfish = { "Leap" }, FlyingFish = { "Leap" }, Tuna = { "Leap" }, Barracuda = { "Leap" }, Mullet = { "Leap" },
		MantaRay = { "Leap" }, HumpbackWhale = { "Leap" }, StormEel = { "Shock" }, AbyssSerpent = { "Shock", "Surge" },
		Cuttlefish = { "Ink" }, ReefShark = { "Thrash" }, Hammerhead = { "Thrash" }, GreatWhite = { "Thrash", "Surge" },
		Megalodon = { "Thrash", "Surge" }, GoblinShark = { "Thrash" }, Angler = { "Thrash" },
	},
	ByRarity = { Legendary = { "Thrash" }, Mythical = { "Surge", "Thrash" }, Unique = { "Surge", "Thrash" }, Secret = { "Surge", "Thrash" },
		Divine = { "Surge", "Thrash" } },
	ByVariant = { Shadow = { "Surge" }, Prismatic = { "Surge", "Thrash" },   -- (variant = the mutation, shared/Mutations)
		Electric = { "Shock" }, Magma = { "Thrash" }, Rainbow = { "Surge", "Thrash" }, Corrupted = { "Surge", "Thrash" },
		Celestial = { "Surge" }, Starfallen = { "Surge", "Thrash" }, Stormbound = { "Shock", "Surge", "Thrash" } },
	Every = { 3.5, 6.5 },   -- s between abilities
	ThrowRarity = { Common = 1, Uncommon = 1.07, Rare = 1.15, Epic = 1.25, Legendary = 1.35, Mythical = 1.6, Unique = 1.75, Secret = 1.8, Divine = 1.9 },   -- slack-line hook throws come sooner
}

function M.AbilitiesOf(species: string, rarity: string?, variant: string?): { [string]: boolean }
	local A, out = M.Abilities, {}
	for _, list in { A.BySpecies[species], A.ByRarity[rarity or ""], A.ByVariant[variant or ""] } do
		for _, a in list or {} do out[a] = true end
	end
	return out
end

-- biome characteristics (keys = Biomes names): Label shown to the player, MaxFish = fish around one hook,
-- SpawnEvery = s between arrivals, Rarity = extra multiplier per odds class (Rarity.Odds: Rare covers Rare + Epic,
-- Legendary, Exotic covers Mythical + Unique) on top of the weather odds
M.Biomes = {
	UltraShallow = { Label = "Lagoon", MaxFish = 4, SpawnEvery = { 1.2, 2.5 } },
	Shallow = { Label = "Kelp Coast", MaxFish = 4, SpawnEvery = { 1.5, 3 } },
	MidShallow = { Label = "Open Ocean", MaxFish = 3, SpawnEvery = { 2, 4 }, Rarity = { Rare = 1.3 } },
	Deep = { Label = "Deep Ocean", MaxFish = 3, SpawnEvery = { 2.5, 5 }, Rarity = { Rare = 1.5, Legendary = 1.5 } },
	-- (C7, 2026-12-13) "the Trench" is SuperUltraDeep only
	MidDeep = { Label = "Wreck Slope", MaxFish = 2, SpawnEvery = { 3, 6 }, Rarity = { Rare = 1.6, Legendary = 2 } },
	UltraDeep = { Label = "Glow Abyss", MaxFish = 2, SpawnEvery = { 3, 6 }, Rarity = { Rare = 1.8, Legendary = 2.5 } },
	SuperUltraDeep = { Label = "Hadal Trench", MaxFish = 2, SpawnEvery = { 4, 7 }, Rarity = { Rare = 2, Legendary = 3 } },
	-- (2026-12-14) the swamp in the cavern under Frostholm: never from Biomes.At, FishingServer sets it for a hook in CaveWater
	Gloamfen = { Label = "Gloamfen Cave", MaxFish = 3, SpawnEvery = { 2, 4.5 }, Rarity = { Rare = 1.2 } },
	-- (2026-12-29) the fog round the map (VoidZone.Region): which fish come depends on how far out the hook is (spec.Void)
	Void = { Label = "The Wall", MaxFish = 2, SpawnEvery = { 3, 6 } },
}

-- Special zones: only for occasions (rare encounters, legendary fish, events, secrets). Normal fishing ignores them.
--   Center Vector3 + Radius (horizontal), Species = { name = percent of arrivals } (these ignore the biome and depth
--   rules), Rarity = multipliers for the rest, Event = only while ReplicatedStorage attribute "FishingEvent" equals
--   this, Secret = its name appears only in the catch toast ("Secret spot found: ..."), never before.
M.Zones = {
	{ Name = "Galleon Graveyard", Center = Vector3.new(-1354, -83, -483), Radius = 110,
		Species = { Grouper = 20, Hammerhead = 10, Sailfish = 5 }, Rarity = { Rare = 2, Legendary = 2 } },
	{ Name = "Sunken Hulk", Center = Vector3.new(-72, -31, -966), Radius = 90, Secret = true,
		Species = { LeafySeadragon = 10, Lionfish = 20 }, Rarity = { Legendary = 3 } },
	{ Name = "Capsized Abyss", Center = Vector3.new(1849, -174, -327), Radius = 110,
		Species = { Coelacanth = 15, Angler = 15 }, Rarity = { Legendary = 2.5 } },
	{ Name = "Derby Waters", Center = Vector3.new(0, 0, 0), Radius = 450, Event = "Derby",   -- fishing competition (event)
		Species = { Snapper = 30, Mullet = 20 }, Rarity = { Rare = 2 } },
	-- R4 Starfall (2026-12-06, Starfall.server): a moving zone. Live = the ReplicatedStorage attribute holding its centre
	-- (absent = off): the glowing slick where the fallen star hit, 4 minutes. The star fish come to it.
	-- One catcher: the first star fish landed from it ends the slick (FishingServer). Center is a far placeholder (unused).
	{ Name = "Starfall Slick", Live = "StarfallPos", Center = Vector3.new(1e6, 0, 1e6), Radius = 24,
		Species = { CelestialKoi = 6, StarwingRay = 4 }, Rarity = { Legendary = 1.5 } },
}

function M.ZoneAt(pos: Vector3): { [string]: any }?
	local event = game:GetService("ReplicatedStorage"):GetAttribute("FishingEvent")
	for _, z in M.Zones do
		local c = z.Center
		if z.Live then   -- a moving zone: its centre is a ReplicatedStorage attribute, none = off
			local v = game:GetService("ReplicatedStorage"):GetAttribute(z.Live)
			if typeof(v) ~= "Vector3" then continue end
			c = v
		end
		local d = Vector2.new(pos.X - c.X, pos.Z - c.Z).Magnitude
		if d <= z.Radius and (z.Event == nil or z.Event == event) then return z end
	end
	return nil
end

function M.BiomeAt(x: number, z: number): (string, { [string]: any })
	local b = (require(game:GetService("ReplicatedStorage"):WaitForChild("VoidZone")) :: any).Region(x, z) or Biomes.At(x, z)   -- "Void" once it is open
	return b, M.Biomes[b] or M.Biomes.UltraShallow
end

-- default behaviour from what FishConfig already says about the species
function M.BehaviourOf(spec: any): string
	local own = spec.Fishing and spec.Fishing.Behaviour
	if own and M.Behaviours[own] then return own end
	if spec.Aggressive then return "Predator" end
	if spec.Bottom then return "Bottom" end
	if spec.Sizes then return (spec.Speed or 0) >= 6 and "Runner" or "Bruiser" end
	if (spec.Fear or 1) >= 1.4 then return "Cautious" end
	return "Darter"
end

-- one table with every fishing stat of a species (Behaviour defaults + the species' own Fishing overrides)
function M.Profile(spec: any): { [string]: any }
	local name = M.BehaviourOf(spec)
	local p = table.clone(M.Behaviours[name])
	p.Behaviour = name
	for k, v in spec.Fishing or {} do p[k] = v end
	return p
end

-- Fishing position: nil = may fish, otherwise why not. Anywhere above the water (boat, pier, rock, shore) or in a
-- passenger seat; not while swimming (silently: "" = blocked, no text) and not on the oars (W/S/A/D row).
function M.Spot(char: Model): string?
	local hum = char:FindFirstChildOfClass("Humanoid")
	local root = char:FindFirstChild("HumanoidRootPart")
	if not hum or hum.Health <= 0 or not root or not root:IsA("BasePart") then return "" end
	local seat = hum.SeatPart
	if seat and seat:IsA("VehicleSeat") then return "" end   -- silent too (the user, 2026-12-28)
	if seat then return nil end
	local rp = root.Position
	if rp.Y < CaveWater.Height(rp.X, rp.Z, rp.Y) + 1.2 then return "" end   -- swimming: no cast, no message (the user, 2026-11-17)
	return nil
end

-- Landing spot: nil = open water at least MinWaterDepth deep, otherwise the height of what is there (island, rock,
-- shallow seabed, a boat; anything solid between 60 studs above the sea and MinWaterDepth below it). A cast may land
-- there: the hook lies on it for a moment and nothing bites (no message; the user, 2026-11-17).
local landRay = RaycastParams.new()
landRay.FilterType = Enum.RaycastFilterType.Exclude
landRay.RespectCanCollide = true   -- the sea surface, reef decor and FX are not solid
local caveProbe = Instance.new("Part")   -- (never parented: GetPartsInPart works on it outside workspace)
caveProbe.Anchored, caveProbe.CanCollide, caveProbe.CanQuery, caveProbe.CanTouch = true, false, false, false
caveProbe.Size = Vector3.new(0.8, 1, 0.8)   -- -0.1..+0.9 over the cave water: banks, stones, stems; not the wading floor 1.4 under
local caveOverlap = OverlapParams.new()
caveOverlap.FilterType = Enum.RaycastFilterType.Exclude
caveOverlap.RespectCanCollide = true
-- fromY: the caster's height. In the cavern (CaveWater) only what stands out of the swamp is land: its invisible wading
-- floor 1.4 under the film is water to a bobber.
function M.LandAt(x: number, z: number, ignore: { Instance }, fromY: number?): number?
	landRay.FilterDescendantsInstances = ignore
	local cave = fromY and CaveWater.At(Vector3.new(x, fromY, z))
	if cave then
		local hit = workspace:Raycast(Vector3.new(x, cave + 25, z), Vector3.new(0, -25.5, 0), landRay)
		local y = hit and hit.Position.Y
		if not y then   -- a ray that starts inside a tall bank or rock misses it (8 % of the swamp): test the spot itself
			caveProbe.CFrame = CFrame.new(x, cave + 0.4, z)
			caveOverlap.FilterDescendantsInstances = ignore
			if #workspace:GetPartsInPart(caveProbe, caveOverlap) > 0 then y = cave end
		end
		return y and math.max(y, cave + 0.7) or nil   -- (+0.7: the client draws a target above its water + 0.6 as land)
	end
	local sea = Ocean.GetHeight(x, z)
	local hit = workspace:Raycast(Vector3.new(x, sea + 60, z), Vector3.new(0, -60 - M.MinWaterDepth, 0), landRay)
	return hit and hit.Position.Y or nil
end

-- "YellowTang" -> "Yellow Tang" (FishConfig names are Czech; the UI is English)
function M.DisplayName(species: string): string
	return (species:gsub("(%l)(%u)", "%1 %2"))
end

-- weight drives the fight (2026-11-17). Each fish's kg is rolled when it spawns: its size class, times a log-normal roll
-- (Spread, clamped to Roll). rel = kg over its species' kg at scale 1 (= scale^3 x roll); heft = its absolute kg on a
-- log scale (0.06 kg clownfish 0.85, 5 kg 1.08, 50 kg 1.2, giants 1.32-1.4). Stamina takes most of it: rel^0.45 (~ the
-- old scale^1.3) x heft. The pull only rel^0.13 (~ the old scale^0.4): a pull past the reel's limits (gain <= 0 at
-- pull >= 0.85 x strength, critical at hold) would make a fish unlandable at any skill. Sim (scratchpad weightsim.py,
-- 0.33 s reactions): every case still 100 % landed on its rod; starter commons 5.4-7.4 s (were 5.9-7.6); a Barracuda on
-- Copperline 30 -> 46 s from the lightest to the heaviest roll; giants on the Leviathan +20-35 %.
M.Heavy = { Spread = 0.18, Roll = { 0.65, 1.7 }, Stamina = 0.45, Pull = 0.13, Heft = 0.12, HeftRange = { 0.8, 1.4 } }

function M.WeightRoll(rnd: Random): number
	local z = math.sqrt(-2 * math.log(1 - rnd:NextNumber())) * math.cos(2 * math.pi * rnd:NextNumber())
	return math.clamp(math.exp(M.Heavy.Spread * z), M.Heavy.Roll[1], M.Heavy.Roll[2])
end

-- specimen weight (kg): about 0.1 m per stud of drawn fish length, fish-shaped density, times the roll
function M.Weight(lengthStuds: number, rnd: Random, roll: number?): number
	local m = lengthStuds * 0.1
	return math.max(0.01, math.floor(11 * m * m * m * (roll or M.WeightRoll(rnd)) * 100 + 0.5) / 100)
end

-- stamina and pull multipliers of a hooked fish from its weight (see M.Heavy)
function M.FightWeight(rel: number, kg: number): (number, number)
	local H = M.Heavy
	local heft = math.clamp(1 + H.Heft * math.log10(math.max(kg, 1e-3)), H.HeftRange[1], H.HeftRange[2])
	return rel ^ H.Stamina * heft, rel ^ H.Pull
end

-- studs -> metres for the HUD (characters are ~5 studs tall)
function M.Metres(studs: number): number
	return math.floor(studs * 0.3 + 0.5)
end

-- catalogue depth zones (2026-11-18). Each species sits in exactly one: the zone holding the middle of its Depth range.
-- To = studs below the surface where the zone ends (110 / 400 / 600 = 33 / 120 / 180 m).
-- R2 (2026-12-06, plan §6 default: Mythical and up): a catch of these rarities is told to the whole server (a corner notice + a light pillar)
M.ServerNotice = { Mythical = true, Unique = true, Secret = true, Divine = true }
M.DepthZones = {
	{ Id = "Shallow", Label = "Shallow", To = 110 },
	{ Id = "Deep", Label = "Deep", To = 400 },
	{ Id = "UltraDeep", Label = "Ultra-Deep", To = 600 },
	{ Id = "SuperUltraDeep", Label = "Super Ultra-Deep", To = math.huge },
}
function M.ZoneOf(spec: any): string
	if spec.Cave then return "Shallow" end   -- the Gloamfen swamp sits right under its own film
	local mid = -(spec.Depth[1] + spec.Depth[2]) / 2
	for _, z in M.DepthZones do
		if mid < z.To then return z.Id end
	end
	return M.DepthZones[#M.DepthZones].Id
end

-- fish length for the catalogue: about 0.1 m per stud of drawn fish (the scale M.Weight uses), in cm
function M.LengthCm(studs: number): number
	return math.floor(studs * 10 + 0.5)
end

return M
