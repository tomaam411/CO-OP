-- Nastavení ryb. Všechno se dá ladit tady.
--
-- Druhy (Species):
--   Weight      jak často se hejno druhu objeví (relativně; počasí násobí podle Rarity)
--   Rarity      Common / Uncommon / Rare / Epic / Legendary / Mythical / Unique (shared/Rarity.luau). Spawn odds by the
--               tier's Odds class (Common, Rare, Legendary, Exotic): WeatherConfig.Fish.{Rare,Legendary,Exotic} násobí šanci
--               podle počasí. Tiers 2026-11-17 by rule: old Common with spawn Weight < 22 -> Uncommon; old Rare with
--               Weight <= 6 or weather-only -> Epic; old Exotic -> Mythical, the apex biters (Damage >= 40) -> Unique.
--   Weather     {Thunder = 4, Rain = 2} extra násobek šance v daném počasí; {..., Only = true} = druh se objeví JEN v uvedeném
--               počasí (názvy stavů z WeatherConfig: Sunny Calm Cloudy Mist Windy Gale Overcast Drizzle Rain Thunder UltraStorm)
--   Night       true = jen v noci
--   Fear        násobek poloměru strachu (1 = běžná ryba, 1.5 = plachá, 0.5 = odvážná, 0 = nikdy neuteče = pasivní/útočník)
--   Biomes      ve kterých biomech druh žije (shared/Biomes.luau), výchozí {"UltraShallow"}; pojmenované vody viz shared/Waters
--   Roam        jak daleko od místa vzniku se hejno toulá (výchozí RoamRadius)
--   Deep        true = hlubinný druh (počítá se do MaxDeepSchools)
--   Sizes       vlastní velikosti druhu (jinak Sizes níže)
--   Aggressive  druh útočí na hráče (hodnoty přepisují AggressiveDefaults)
--   Event       true = event fish: on one player's line at a time per server (FishingServer: from the moment it swims in
--               at a hook until it is caught or gone; the server hears when it is hooked / landed / lost)
--   Fishing     parametry pro budoucí rybaření (viz FishingDefaults), Harpoon pro budoucí harpunu (HarpoonDefaults)
--   Model       tvar je ve shared/FishDesigns.luau (procedurální low-poly) nebo ve FishTemplates (ručně dělaný)
local SIZES_MID = {   -- větší predátoři: užší rozptyl velikostí
	{ Name = "Small",  Scale = 0.75, Weight = 30, Health = 30,  Value = 12 },
	{ Name = "Medium", Scale = 1.0,  Weight = 40, Health = 55,  Value = 20 },
	{ Name = "Big",    Scale = 1.3,  Weight = 25, Health = 90,  Value = 38 },
	{ Name = "Huge",   Scale = 1.6,  Weight = 5,  Health = 150, Value = 80 },
}
local SIZES_GIANT = {
	{ Name = "Medium", Scale = 0.85, Weight = 45, Health = 140, Value = 90 },
	{ Name = "Big",    Scale = 1.1,  Weight = 40, Health = 220, Value = 160 },
	{ Name = "Huge",   Scale = 1.4,  Weight = 15, Health = 380, Value = 320 },
}

local M = {
	Species = {
		-- ===== běžné rifové ryby (ručně dělané modely ve FishTemplates)
		Clownfish    = { Name = "Klaun očkatý",        Weight = 35, SchoolSize = {5, 9},  Speed = 4.0, Depth = {-28, -8}, Rarity = "Common", Fear = 0.6 },
		YellowTang   = { Name = "Chirurg žlutý",       Weight = 30, SchoolSize = {4, 8},  Speed = 4.5, Depth = {-34, -8}, Rarity = "Common", Fear = 1.2 },
		MoorishIdol  = { Name = "Klipka modrožlutá",   Weight = 20, SchoolSize = {3, 6},  Speed = 4.2, Depth = {-38, -10}, Rarity = "Uncommon", Fear = 1.5 },
		Mandarinfish = { Name = "Pestřec mandarínský", Weight = 15, SchoolSize = {1, 2},  Speed = 3.2, Depth = {-42, -15}, Rarity = "Uncommon", Fear = 1.0, Bottom = 4 },
		-- ===== pasivní / plaché (FishDesigns)
		Pufferfish   = { Name = "Čtverzubec",          Weight = 22, SchoolSize = {1, 2},  Speed = 2.6, Depth = {-26, -8},  Rarity = "Common", Fear = 0,
			Puff = { Radius = 11, Time = 5, Damage = 3 } },   -- neutika, nafoukne se   -- skoro se nebojí
		Parrotfish   = { Name = "Papouščí ryba",       Weight = 22, SchoolSize = {4, 7},  Speed = 4.4, Depth = {-30, -9},  Rarity = "Common", Fear = 1.4 },    -- plachá, hejna
		FlyingFish   = { Name = "Létající ryba",       Weight = 14, SchoolSize = {5, 9},  Speed = 6.0, Depth = {-7, -1.8}, Rarity = "Epic",   Fear = 2.2,
			Weather = { Sunny = 2, Windy = 4, Gale = 4, Only = true } },                                                         -- jen za jasna a větru, hodně plachá
		-- ===== útočníci na útesu
		Barracuda    = { Name = "Barakuda",            Weight = 8,  SchoolSize = {2, 4},  Speed = 5.2, Depth = {-70, -10}, Rarity = "Rare",   Fear = 0, Sizes = SIZES_MID,
			Biomes = {"UltraShallow", "Shallow", "MidShallow"},   -- 2026-11-17: open water too, rare in the starter reef (Starter)
			Weather = { Cloudy = 2, Overcast = 3, Windy = 2 },
			Aggressive = { Damage = 8, AggroRadius = 22, GiveUpRadius = 45, ChaseSpeed = 11, Cooldown = 1.8 } },
		MorayEel     = { Name = "Muréna",              Weight = 10, SchoolSize = {1, 1},  Speed = 2.2, Depth = {-65, -14}, Rarity = "Epic",   Fear = 0, Sizes = SIZES_MID,
			Biomes = {"UltraShallow", "Shallow"},
			Weather = { Overcast = 3, Drizzle = 2, Mist = 3, Rain = 2, Only = true },
			Aggressive = { Damage = 12, AggroRadius = 8, GiveUpRadius = 18, ChaseSpeed = 9, BiteRange = 4, Windup = 0.25, Cooldown = 2.5 } },   -- číhá, kousne jen zblízka
		ReefShark    = { Name = "Útesový žralok",      Weight = 3,  SchoolSize = {1, 1},  Speed = 4.0, Depth = {-110, -16}, Rarity = "Legendary", Fear = 0, Sizes = SIZES_GIANT,
			Biomes = {"UltraShallow", "MidShallow", "Deep"},
			Weather = { Overcast = 2, Rain = 3, Thunder = 4 },
			Aggressive = { Damage = 20, AggroRadius = 32, GiveUpRadius = 60, ChaseSpeed = 10.5, BiteRange = 6, Windup = 0.5, Cooldown = 3, Circle = 14 } },
		-- ===== hlubina (jen kolem hráčů v hluboké vodě)
		Angler = {
			Name = "Hlubinný ďas", Weight = 10, SchoolSize = {1, 1}, Speed = 3.0, Depth = {-900, -110}, Biomes = {"Deep", "MidDeep", "UltraDeep", "SuperUltraDeep"},
			Rarity = "Rare", Deep = true, Fear = 0,
			Sizes = {
				{ Name = "Small",  Scale = 0.8, Weight = 40, Health = 30,  Value = 12 },
				{ Name = "Medium", Scale = 1.1, Weight = 35, Health = 60,  Value = 25 },
				{ Name = "Big",    Scale = 1.6, Weight = 20, Health = 110, Value = 50 },
				{ Name = "Huge",   Scale = 2.3, Weight = 5,  Health = 200, Value = 120 },
			},
			Aggressive = { Damage = 12, AggroRadius = 26, GiveUpRadius = 55, ChaseSpeed = 8.5 },
		},
		Viperfish = { Name = "Hadozubec", Weight = 4, SchoolSize = {1, 3}, Speed = 4.2, Depth = {-330, -150}, Biomes = {"Deep", "MidDeep"},
			Rarity = "Legendary", Deep = true, Fear = 0, Sizes = SIZES_MID,
			Weather = { Rain = 2, Thunder = 4, UltraStorm = 4, Only = true },
			Aggressive = { Damage = 16, AggroRadius = 30, GiveUpRadius = 60, ChaseSpeed = 10, BiteRange = 5, Windup = 0.35 } },
		-- ===== exotické (velmi vzácné, vázané na počasí / noc)
		StormEel = { Name = "Bouřkový úhoř", Weight = 2, SchoolSize = {1, 1}, Speed = 4.8, Depth = {-900, -200}, Biomes = {"MidDeep", "UltraDeep", "SuperUltraDeep"},
			Rarity = "Mythical", Deep = true, Fear = 0, Sizes = SIZES_GIANT,
			Weather = { Thunder = 1, UltraStorm = 3, Only = true },
			Aggressive = { Damage = 28, AggroRadius = 34, GiveUpRadius = 70, ChaseSpeed = 12, BiteRange = 6, Windup = 0.3, Cooldown = 3 } },
		-- ===== Phase 3 biomes (vault: "Depth Biomes - World Map v2"); Depth = absolute studs, floor bands per biome:
		-- Shallow 35-70, MidShallow 60-110, Deep 140-220, MidDeep 240-320, UltraDeep 340-450
		-- Shallow (kelp forest)
		Mullet      = { Name = "Parmice",            Weight = 30, SchoolSize = {5, 10}, Speed = 4.6, Depth = {-60, -6},   Biomes = {"Shallow"}, Rarity = "Common", Fear = 1.3 },
		Snapper     = { Name = "Chňapal",            Weight = 28, SchoolSize = {4, 8},  Speed = 4.2, Depth = {-65, -12},  Biomes = {"Shallow"}, Rarity = "Common", Fear = 1.0 },
		TobyPuffer  = { Name = "Čtverzubec pásovaný", Weight = 18, SchoolSize = {1, 2}, Speed = 2.4, Depth = {-60, -10},  Biomes = {"Shallow"}, Rarity = "Uncommon", Fear = 0,
			Puff = { Radius = 10, Time = 5, Damage = 2 } },
		Cuttlefish  = { Name = "Sépie",              Weight = 10, SchoolSize = {1, 1},  Speed = 2.4, Depth = {-65, -15},  Biomes = {"Shallow"}, Rarity = "Rare", Fear = 1.6, Ink = true },
		SeaTurtle   = { Name = "Kareta",             Weight = 6,  SchoolSize = {1, 1},  Speed = 2.8, Depth = {-60, -4},   Biomes = {"Shallow", "UltraShallow"}, Rarity = "Epic", Fear = 0.6, Sizes = SIZES_MID, Roam = 260 },
		-- Mid Shallow (rock arches)
		Triggerfish = { Name = "Ostenec",            Weight = 22, SchoolSize = {1, 2},  Speed = 3.6, Depth = {-100, -20}, Biomes = {"MidShallow"}, Rarity = "Common", Fear = 0,
			Aggressive = { Damage = 4, AggroRadius = 12, GiveUpRadius = 22, ChaseSpeed = 7, BiteRange = 3, Cooldown = 1.6 } },   -- territorial nipper
		Grouper     = { Name = "Kanic",              Weight = 14, SchoolSize = {1, 1},  Speed = 3.0, Depth = {-105, -30}, Biomes = {"MidShallow"}, Rarity = "Rare", Fear = 0, Sizes = SIZES_MID, Bottom = 8,
			Aggressive = { Damage = 8, AggroRadius = 10, GiveUpRadius = 20, ChaseSpeed = 8, BiteRange = 4.5, Windup = 0.3 } },
		Tuna        = { Name = "Tuňák",              Weight = 12, SchoolSize = {4, 8},  Speed = 7.5, Depth = {-100, -15}, Biomes = {"MidShallow"}, Rarity = "Rare", Fear = 1.5, Sizes = SIZES_MID, Roam = 260 },
		MantaRay    = { Name = "Manta",              Weight = 4,  SchoolSize = {1, 2},  Speed = 3.4, Depth = {-95, -15},  Biomes = {"MidShallow", "Shallow"}, Rarity = "Legendary", Fear = 0.4, Sizes = SIZES_GIANT, Roam = 300 },
		GreatWhite  = { Name = "Žralok bílý",        Weight = 3,  SchoolSize = {1, 1},  Speed = 4.5, Depth = {-105, -20}, Biomes = {"MidShallow", "Deep"}, Rarity = "Legendary", Fear = 0, Sizes = SIZES_GIANT, Roam = 300,
			Weather = { Overcast = 2, Rain = 2, Thunder = 3 },
			Aggressive = { Damage = 30, AggroRadius = 40, GiveUpRadius = 80, ChaseSpeed = 12, BiteRange = 9, Windup = 0.55, Cooldown = 3.2, Circle = 22 } },
		HumpbackWhale = { Name = "Keporkak",         Weight = 1.5, SchoolSize = {1, 1}, Speed = 3.2, Depth = {-100, -22}, Biomes = {"MidShallow"}, Rarity = "Mythical", Fear = 0, Sizes = SIZES_GIANT, Roam = 450 },
		-- Deep (gorgonian garden)
		Rockfish    = { Name = "Ostnatec",           Weight = 26, SchoolSize = {3, 6},  Speed = 2.8, Depth = {-215, -120}, Biomes = {"Deep"}, Rarity = "Common", Fear = 0.9, Bottom = 10 },
		Tilefish    = { Name = "Vlnatec",            Weight = 22, SchoolSize = {1, 3},  Speed = 3.0, Depth = {-215, -120}, Biomes = {"Deep"}, Rarity = "Common", Fear = 1.1, Bottom = 6 },
		Scorpionfish = { Name = "Ropušnice",         Weight = 12, SchoolSize = {1, 1},  Speed = 1.6, Depth = {-215, -140}, Biomes = {"Deep"}, Rarity = "Rare", Fear = 0, Bottom = 3,
			Aggressive = { Damage = 10, AggroRadius = 7, GiveUpRadius = 14, ChaseSpeed = 6, BiteRange = 4, Windup = 0.2 } },   -- venomous ambusher
		HoundShark  = { Name = "Hladkoun",           Weight = 9,  SchoolSize = {1, 3},  Speed = 4.0, Depth = {-215, -120}, Biomes = {"Deep"}, Rarity = "Rare", Fear = 0, Sizes = SIZES_MID,
			Aggressive = { Damage = 14, AggroRadius = 26, GiveUpRadius = 50, ChaseSpeed = 9.5, BiteRange = 5, Circle = 12 } },
		Sunfish     = { Name = "Měsíčník",           Weight = 3,  SchoolSize = {1, 1},  Speed = 1.8, Depth = {-200, -40},  Biomes = {"Deep", "MidShallow"}, Rarity = "Legendary", Fear = 0.3, Sizes = SIZES_GIANT, Roam = 260 },
		-- Mid Deep (trench)
		Conger      = { Name = "Úhoř mořský",        Weight = 20, SchoolSize = {1, 1},  Speed = 2.6, Depth = {-320, -60}, Biomes = {"MidDeep", "Deep"}, Rarity = "Uncommon", Fear = 0, Sizes = SIZES_MID,
			Aggressive = { Damage = 12, AggroRadius = 9, GiveUpRadius = 18, ChaseSpeed = 8, BiteRange = 4.5, Windup = 0.25 } },
		-- Ultra Deep (glow forest)
		GhostRay    = { Name = "Přízračný rejnok",   Weight = 22, SchoolSize = {3, 7},  Speed = 2.8, Depth = {-900, -300}, Biomes = {"UltraDeep"}, Rarity = "Rare", Fear = 1.2 },
		AbyssSerpent = { Name = "Hlubinný had",      Weight = 2,  SchoolSize = {1, 1},  Speed = 5.0, Depth = {-900, -320}, Biomes = {"UltraDeep", "SuperUltraDeep"}, Rarity = "Unique", Fear = 0, Deep = true, Sizes = SIZES_GIANT, Roam = 320,
			Aggressive = { Damage = 40, AggroRadius = 45, GiveUpRadius = 90, ChaseSpeed = 13, BiteRange = 10, Windup = 0.6, Cooldown = 3.5 } },
		Oarfish = { Name = "Páskovec obří", Weight = 1.5, SchoolSize = {1, 1}, Speed = 2.4, Depth = {-900, -200}, Biomes = {"MidDeep", "UltraDeep"},
			Rarity = "Mythical", Deep = true, Fear = 0.5, Night = true, Sizes = SIZES_GIANT },   -- pasivní obr, jen v noci
		-- ===== v3 (2026-11-16): rare / legendary / exotic species with their own silhouettes (assets/blender/fish_species.py)
		Lionfish     = { Name = "Perutýn ohnivý",     Weight = 6,  SchoolSize = {1, 1}, Speed = 1.8, Depth = {-60, -10},  Biomes = {"UltraShallow", "Shallow"}, Rarity = "Epic", Fear = 0.3, Bottom = 8 },
		LeafySeadragon = { Name = "Mořský drak listový", Weight = 2.5, SchoolSize = {1, 1}, Speed = 1.1, Depth = {-60, -12}, Biomes = {"Shallow"}, Rarity = "Legendary", Fear = 0.8,
			Sizes = { { Name = "Small", Scale = 0.8, Weight = 50, Health = 8, Value = 30 }, { Name = "Medium", Scale = 1.0, Weight = 40, Health = 12, Value = 45 },
				{ Name = "Big", Scale = 1.3, Weight = 10, Health = 18, Value = 80 } } },
		Hammerhead   = { Name = "Kladivoun",          Weight = 5,  SchoolSize = {1, 2}, Speed = 4.2, Depth = {-105, -20}, Biomes = {"MidShallow"}, Rarity = "Epic", Fear = 0, Sizes = SIZES_MID, Roam = 260,
			Aggressive = { Damage = 18, AggroRadius = 30, GiveUpRadius = 60, ChaseSpeed = 11, BiteRange = 7, Windup = 0.45, Cooldown = 3, Circle = 16 } },
		Sailfish     = { Name = "Plachetník",         Weight = 2,  SchoolSize = {1, 1}, Speed = 8.0, Depth = {-100, -15}, Biomes = {"MidShallow"}, Rarity = "Legendary", Fear = 1.6, Sizes = SIZES_MID, Roam = 320 },
		Coelacanth   = { Name = "Latimérie",          Weight = 2,  SchoolSize = {1, 1}, Speed = 1.7, Depth = {-215, -140}, Biomes = {"Deep"}, Rarity = "Legendary", Fear = 0.6, Sizes = SIZES_MID, Bottom = 14 },
		GoblinShark  = { Name = "Žralok šotek",       Weight = 6,  SchoolSize = {1, 1}, Speed = 3.0, Depth = {-320, -180}, Biomes = {"MidDeep"}, Rarity = "Epic", Fear = 0, Deep = true, Sizes = SIZES_MID,
			Aggressive = { Damage = 16, AggroRadius = 24, GiveUpRadius = 50, ChaseSpeed = 10, BiteRange = 6, Windup = 0.3, Cooldown = 2.6, Circle = 12 } },
		Megalodon    = { Name = "Megalodon",          Weight = 0.6, SchoolSize = {1, 1}, Speed = 4.0, Depth = {-320, -150}, Biomes = {"MidDeep", "Deep"}, Rarity = "Unique", Fear = 0, Deep = true,
			Sizes = SIZES_GIANT, Roam = 420,
			Aggressive = { Damage = 45, AggroRadius = 60, GiveUpRadius = 110, ChaseSpeed = 13, BiteRange = 16, Windup = 0.7, Cooldown = 4, Circle = 34 } },
		Barreleye    = { Name = "Průhledohlavec",     Weight = 3,  SchoolSize = {1, 2}, Speed = 1.6, Depth = {-900, -320}, Biomes = {"UltraDeep"}, Rarity = "Mythical", Fear = 1.2, Deep = true },
		-- ===== v5 (2026-11-18): the reference roster (assets/blender/fish_species_v5.py; vault "Fish System" v5)
		BlueTang     = { Name = "Blue Tang",          Weight = 26, SchoolSize = {4, 8}, Speed = 4.4, Depth = {-32, -8},   Rarity = "Common", Fear = 1.2 },
		Garibaldi = { Name = "Garibaldi", Weight = 20, SchoolSize = {1, 3}, Speed = 3.6, Depth = {-40, -8}, Biomes = {"UltraShallow", "Shallow"}, Rarity = "Common", Fear = 0.8 },
		Butterflyfish = { Name = "Butterflyfish", Weight = 16, SchoolSize = {2, 4}, Speed = 3.8, Depth = {-30, -8}, Rarity = "Uncommon", Fear = 1.3 },
		Sardine = { Name = "Sardine", Weight = 30, SchoolSize = {8, 14}, Speed = 5.2, Depth = {-60, -4}, Biomes = {"Shallow", "MidShallow"}, Rarity = "Common", Fear = 1.6 },
		Mackerel = { Name = "Mackerel", Weight = 24, SchoolSize = {5, 9}, Speed = 6.0, Depth = {-80, -6}, Biomes = {"Shallow", "MidShallow"}, Rarity = "Common", Fear = 1.4 },
		BlueShark = { Name = "Blue Shark", Weight = 4, SchoolSize = {1, 2}, Speed = 4.6, Depth = {-120, -20}, Biomes = {"MidShallow", "Deep"}, Rarity = "Rare", Fear = 0, Sizes = SIZES_MID,
			Aggressive = { Damage = 14, AggroRadius = 28, GiveUpRadius = 55, ChaseSpeed = 11, BiteRange = 6, Windup = 0.45, Cooldown = 3, Circle = 14 } },
		TigerShark = { Name = "Tiger Shark", Weight = 2.5, SchoolSize = {1, 1}, Speed = 4.2, Depth = {-130, -20}, Biomes = {"MidShallow", "Deep"}, Rarity = "Epic", Fear = 0, Sizes = SIZES_GIANT, Roam = 300,
			Aggressive = { Damage = 24, AggroRadius = 34, GiveUpRadius = 70, ChaseSpeed = 11.5, BiteRange = 8, Windup = 0.5, Cooldown = 3.2, Circle = 18 } },
		Wahoo = { Name = "Wahoo", Weight = 10, SchoolSize = {2, 4}, Speed = 7.8, Depth = {-100, -12}, Biomes = {"MidShallow", "Deep"}, Rarity = "Uncommon", Fear = 1.5, Sizes = SIZES_MID },
		Orca = { Name = "Orca", Weight = 1.0, SchoolSize = {1, 3}, Speed = 4.6, Depth = {-120, -8}, Biomes = {"MidShallow", "Deep"}, Rarity = "Legendary", Fear = 0, Sizes = SIZES_GIANT, Roam = 420 },
		GiantSquid = { Name = "Giant Squid", Weight = 1.0, SchoolSize = {1, 1}, Speed = 3.2, Depth = {-320, -150}, Biomes = {"Deep", "MidDeep"}, Rarity = "Legendary", Deep = true, Fear = 0, Sizes = SIZES_GIANT, Ink = true,
			Aggressive = { Damage = 20, AggroRadius = 30, GiveUpRadius = 60, ChaseSpeed = 10, BiteRange = 8, Windup = 0.5, Cooldown = 3.5 } },
		Swordfish = { Name = "Swordfish", Weight = 3, SchoolSize = {1, 1}, Speed = 8.5, Depth = {-110, -15}, Biomes = {"MidShallow", "Deep"}, Rarity = "Epic", Fear = 1.4, Sizes = SIZES_MID, Roam = 320 },
		WhaleShark = { Name = "Whale Shark", Weight = 0.8, SchoolSize = {1, 1}, Speed = 2.6, Depth = {-100, -10}, Biomes = {"MidShallow"}, Rarity = "Mythical", Glow = false, Fear = 0, Sizes = SIZES_GIANT, Roam = 450 },
		Dragonfish = { Name = "Dragonfish", Weight = 10, SchoolSize = {1, 2}, Speed = 3.6, Depth = {-560, -220}, Biomes = {"MidDeep", "UltraDeep"}, Rarity = "Rare", Deep = true, Fear = 0,
			Aggressive = { Damage = 10, AggroRadius = 20, GiveUpRadius = 40, ChaseSpeed = 9, BiteRange = 4, Windup = 0.3 } },
		Lanternfish = { Name = "Lanternfish", Weight = 30, SchoolSize = {6, 12}, Speed = 4.2, Depth = {-560, -240}, Biomes = {"MidDeep", "UltraDeep"}, Rarity = "Common", Fear = 1.4 },
		FrilledShark = { Name = "Frilled Shark", Weight = 4, SchoolSize = {1, 1}, Speed = 3.2, Depth = {-760, -330}, Biomes = {"UltraDeep", "SuperUltraDeep"}, Rarity = "Epic", Deep = true, Fear = 0, Sizes = SIZES_MID,
			Aggressive = { Damage = 14, AggroRadius = 22, GiveUpRadius = 45, ChaseSpeed = 9.5, BiteRange = 5, Windup = 0.3 } },
		GulperEel = { Name = "Gulper Eel", Weight = 8, SchoolSize = {1, 1}, Speed = 2.6, Depth = {-760, -340}, Biomes = {"UltraDeep", "SuperUltraDeep"}, Rarity = "Rare", Deep = true, Fear = 0.4 },
		Loosejaw = { Name = "Stoplight Loosejaw", Weight = 5, SchoolSize = {1, 2}, Speed = 3.8, Depth = {-570, -330}, Biomes = {"UltraDeep"}, Rarity = "Epic", Deep = true, Fear = 0,
			Aggressive = { Damage = 12, AggroRadius = 18, GiveUpRadius = 36, ChaseSpeed = 10, BiteRange = 4, Windup = 0.25 } },
		Hatchetfish = { Name = "Hatchetfish", Weight = 18, SchoolSize = {4, 8}, Speed = 3.4, Depth = {-560, -240}, Biomes = {"MidDeep", "UltraDeep"}, Rarity = "Uncommon", Fear = 1.3 },
		AbyssalLeviathan = { Name = "Abyssal Leviathan", Weight = 0.5, SchoolSize = {1, 1}, Speed = 5.2, Depth = {-880, -600}, Biomes = {"SuperUltraDeep"}, Rarity = "Unique", Glow = false, Deep = true, Fear = 0, Sizes = SIZES_GIANT, Roam = 380, Event = true,
			Weather = { UltraStorm = 0 },   -- the event: any weather but an Ultra Storm (user, 2026-11-24; it was storm-only first)
			Aggressive = { Damage = 48, AggroRadius = 55, GiveUpRadius = 110, ChaseSpeed = 13.5, BiteRange = 14, Windup = 0.65, Cooldown = 4, Circle = 30 } },
		TrenchHorror = { Name = "Trench Horror", Weight = 2, SchoolSize = {1, 1}, Speed = 3.6, Depth = {-880, -600}, Biomes = {"SuperUltraDeep"}, Rarity = "Mythical", Glow = false, Deep = true, Fear = 0, Sizes = SIZES_MID,
			Aggressive = { Damage = 22, AggroRadius = 26, GiveUpRadius = 50, ChaseSpeed = 11, BiteRange = 6, Windup = 0.35, Cooldown = 2.8 } },
		ObsidianViperfish = { Name = "Obsidian Viperfish", Weight = 3, SchoolSize = {1, 2}, Speed = 4.6, Depth = {-880, -600}, Biomes = {"SuperUltraDeep"}, Rarity = "Legendary", Deep = true, Fear = 0, Sizes = SIZES_MID,
			Aggressive = { Damage = 18, AggroRadius = 30, GiveUpRadius = 60, ChaseSpeed = 11.5, BiteRange = 5, Windup = 0.3 } },
		DeepReaper = { Name = "Deep Reaper", Weight = 0.6, SchoolSize = {1, 1}, Speed = 3.8, Depth = {-880, -620}, Biomes = {"SuperUltraDeep"}, Rarity = "Unique", Glow = false, Deep = true, Fear = 0, Sizes = SIZES_GIANT,
			Aggressive = { Damage = 34, AggroRadius = 40, GiveUpRadius = 80, ChaseSpeed = 12, BiteRange = 10, Windup = 0.5, Cooldown = 3.5 } },
		CelestialKoi = { Name = "Celestial Koi", Weight = 0.5, SchoolSize = {1, 2}, Speed = 3.4, Depth = {-40, -6}, Biomes = {"UltraShallow", "Shallow"}, Rarity = "Mythical", Fear = 0.8, Night = true },
		AbyssalStagfish = { Name = "Abyssal Stagfish", Weight = 0.4, SchoolSize = {1, 1}, Speed = 3.2, Depth = {-320, -200}, Biomes = {"MidDeep"}, Rarity = "Mythical", Deep = true, Fear = 1.0 },
		CrystalFish = { Name = "Crystal Fish", Weight = 0.5, SchoolSize = {1, 2}, Speed = 3.6, Depth = {-220, -130}, Biomes = {"Deep"}, Rarity = "Mythical", Fear = 1.0 },
		Voidfish = { Name = "Voidfish", Weight = 0.5, SchoolSize = {1, 1}, Speed = 3.0, Depth = {-570, -340}, Biomes = {"UltraDeep"}, Rarity = "Mythical", Deep = true, Fear = 1.1 },
		SpectralFish = { Name = "Spectral Fish", Weight = 0.5, SchoolSize = {1, 2}, Speed = 3.4, Depth = {-140, -30}, Biomes = {"MidShallow", "Deep"}, Rarity = "Mythical", Fear = 1.2,
			Weather = { Overcast = 3, Drizzle = 2, Mist = 4, Rain = 2, Only = true } },
		SolarFish = { Name = "Solar Fish", Weight = 0.5, SchoolSize = {1, 1}, Speed = 4.4, Depth = {-70, -6}, Biomes = {"Shallow", "MidShallow"}, Rarity = "Mythical", Fear = 1.4,
			Weather = { Sunny = 3, Calm = 4, Only = true } },
		DreamerAngler = { Name = "Dreamer Angler", Weight = 0.4, SchoolSize = {1, 1}, Speed = 3.0, Depth = {-570, -330}, Biomes = {"UltraDeep"}, Rarity = "Mythical", Deep = true, Fear = 0,
			Aggressive = { Damage = 14, AggroRadius = 24, GiveUpRadius = 50, ChaseSpeed = 8.5 } },
		RadiantLionfish = { Name = "Radiant Lionfish", Weight = 0.4, SchoolSize = {1, 1}, Speed = 1.8, Depth = {-65, -12}, Biomes = {"Shallow"}, Rarity = "Mythical", Fear = 0.3, Bottom = 8 },
		EtherealEel = { Name = "Ethereal Eel", Weight = 0.4, SchoolSize = {1, 1}, Speed = 3.0, Depth = {-560, -220}, Biomes = {"MidDeep", "UltraDeep"}, Rarity = "Mythical", Deep = true, Fear = 1.0, Night = true },
		StarwingRay = { Name = "Starwing Ray", Weight = 0.4, SchoolSize = {1, 1}, Speed = 3.2, Depth = {-110, -20}, Biomes = {"MidShallow"}, Rarity = "Mythical", Fear = 0.6, Night = true },
		AstralShark = { Name = "Astral Shark", Weight = 0.3, SchoolSize = {1, 1}, Speed = 4.4, Depth = {-220, -120}, Biomes = {"Deep"}, Rarity = "Mythical", Fear = 0, Night = true, Sizes = SIZES_MID,
			Aggressive = { Damage = 18, AggroRadius = 30, GiveUpRadius = 60, ChaseSpeed = 11, BiteRange = 6, Windup = 0.45, Cooldown = 3, Circle = 14 } },
		UnityFish = { Name = "Unity Fish", Weight = 0.4, SchoolSize = {1, 1}, Speed = 3.4, Depth = {-60, -8}, Biomes = {"UltraShallow", "Shallow"}, Rarity = "Mythical", Fear = 0.6,
			Weather = { Rain = 3, Thunder = 3, Only = true } },
		SeaDragon = { Name = "Sea Dragon", Weight = 1.2, SchoolSize = {1, 1}, Speed = 5.0, Depth = {-130, -20}, Biomes = {"MidShallow", "Deep"}, Rarity = "Legendary", Glow = true, Fear = 0, Sizes = SIZES_GIANT, Roam = 360,
			Weather = { Thunder = 3, UltraStorm = 4, Only = true },
			Aggressive = { Damage = 20, AggroRadius = 34, GiveUpRadius = 70, ChaseSpeed = 12, BiteRange = 8, Windup = 0.5, Cooldown = 3, Circle = 18 } },
		Leviathan = { Name = "Leviathan", Weight = 1.0, SchoolSize = {1, 1}, Speed = 4.6, Depth = {-320, -200}, Biomes = {"MidDeep"}, Rarity = "Legendary", Glow = true, Deep = true, Fear = 0, Sizes = SIZES_GIANT, Roam = 380,
			Aggressive = { Damage = 26, AggroRadius = 38, GiveUpRadius = 80, ChaseSpeed = 12, BiteRange = 10, Windup = 0.55, Cooldown = 3.5 } },
		RoyalKoi = { Name = "Royal Koi", Weight = 1.0, SchoolSize = {1, 1}, Speed = 3.2, Depth = {-36, -6}, Rarity = "Legendary", Glow = true, Fear = 1.0,
			Weather = { Sunny = 2 } },
		GuardianRay = { Name = "Guardian Ray", Weight = 1.0, SchoolSize = {1, 1}, Speed = 3.0, Depth = {-220, -120}, Biomes = {"Deep"}, Rarity = "Legendary", Glow = true, Fear = 0.3, Sizes = SIZES_GIANT, Roam = 300 },
		TitanShark = { Name = "Titan Shark", Weight = 0.8, SchoolSize = {1, 1}, Speed = 4.4, Depth = {-220, -120}, Biomes = {"Deep"}, Rarity = "Legendary", Glow = true, Fear = 0, Sizes = SIZES_GIANT, Roam = 400,
			Aggressive = { Damage = 32, AggroRadius = 40, GiveUpRadius = 80, ChaseSpeed = 12.5, BiteRange = 10, Windup = 0.6, Cooldown = 3.4, Circle = 24 } },
		OceanKing = { Name = "Ocean King", Weight = 1.0, SchoolSize = {1, 1}, Speed = 3.4, Depth = {-110, -30}, Biomes = {"MidShallow"}, Rarity = "Legendary", Glow = true, Fear = 0.4, Sizes = SIZES_MID },
		AncientSquid = { Name = "Ancient Squid", Weight = 0.9, SchoolSize = {1, 1}, Speed = 3.0, Depth = {-320, -220}, Biomes = {"MidDeep"}, Rarity = "Legendary", Glow = true, Deep = true, Fear = 0, Sizes = SIZES_GIANT, Ink = true,
			Aggressive = { Damage = 22, AggroRadius = 30, GiveUpRadius = 60, ChaseSpeed = 10, BiteRange = 8, Windup = 0.5, Cooldown = 3.5 } },
		SpectralWhale = { Name = "Spectral Whale", Weight = 0.6, SchoolSize = {1, 1}, Speed = 3.0, Depth = {-110, -15}, Biomes = {"MidShallow"}, Rarity = "Legendary", Glow = true, Fear = 0, Night = true, Sizes = SIZES_GIANT, Roam = 450 },
		CosmicFish = { Name = "Cosmic Fish", Weight = 1.0, SchoolSize = {1, 1}, Speed = 3.8, Depth = {-570, -330}, Biomes = {"UltraDeep"}, Rarity = "Legendary", Glow = true, Deep = true, Fear = 0.8, Night = true },
		PhoenixFish = { Name = "Phoenix Fish", Weight = 1.0, SchoolSize = {1, 1}, Speed = 5.0, Depth = {-60, -4}, Biomes = {"Shallow"}, Rarity = "Legendary", Glow = true, Fear = 1.6,
			Weather = { Sunny = 2, Windy = 2 } },
		PrismLeviathan = { Name = "Prism Leviathan", Weight = 0.8, SchoolSize = {1, 1}, Speed = 4.4, Depth = {-880, -600}, Biomes = {"SuperUltraDeep"}, Rarity = "Legendary", Glow = true, Deep = true, Fear = 0, Sizes = SIZES_GIANT,
			Aggressive = { Damage = 30, AggroRadius = 36, GiveUpRadius = 72, ChaseSpeed = 12, BiteRange = 9, Windup = 0.5, Cooldown = 3.4 } },
	},
	-- výchozí hodnoty útoku (spec.Aggressive je přepisuje)
	AggressiveDefaults = {
		Damage = 10,        -- životů za kousnutí
		AggroRadius = 24,   -- od kolika studs si hráče všimne
		GiveUpRadius = 50,  -- od kolika studs ho přestane honit
		ChaseSpeed = 8,     -- rychlost při honění
		BiteRange = 4.5,    -- na kolik studs kousne
		Windup = 0.4,       -- zpoždění před kousnutím (s) – čas ucuknout
		Cooldown = 2.2,     -- pauza mezi kousnutími (s)
		Retreat = 0.9,      -- po kousnutí chvíli couvá (s)
		Reach = 10,         -- jak vysoko nad svou nejmělčí hloubkou ještě dosáhne na hráče
		-- the grab (2026-11-17): a bite of GrabDamage or more from a fish in the water does not let go. The fish drags
		-- the diver down and away until they break free (GrabMinigame) or the grip times out. Aggressive.Grab = false
		-- switches it off for a species.
		GrabDamage = 16,    -- bites this strong (sharks, the serpent, the megalodon) grab
		GrabTime = 7,       -- s the grip lasts if the diver does not break free
		GrabSpeed = 8,      -- studs/s of the drag
		GrabDepth = 45,     -- studs below where it took hold, at most (and never into the seabed)
		GrabCooldown = 6,   -- s before the same fish may grab again
	},
	-- připraveno pro rybaření (FishService.Hook / Reel / Land): Strength = síla tahu ryby, Stamina = výdrž ryby,
	-- BiteDelay = za jak dlouho (s) se ryba chytí na návnadu, Escape = šance že se při tahu utrhne (za sekundu při slabém navijáku)
	FishingDefaults = {
		Strength = 1, Stamina = 6, BiteDelay = {2, 8}, Escape = 0.05,
		RarityStrength = { Common = 1, Uncommon = 1.2, Rare = 1.6, Epic = 2, Legendary = 2.6, Mythical = 4, Unique = 4.6, Secret = 3.4, Divine = 3.8 },   -- specials: hard, but landable on the best rod (tested 2026-11-18)   -- násobí Strength podle vzácnosti
	},
	-- připraveno pro harpunu (FishService.HarpoonHit): Pierce = zbraň se zasekne a ryba se dá vytáhnout lanem, když Health <= 0
	HarpoonDefaults = {
		Damage = 5, Headshot = 2, StunTime = 0.8, FleeOnHit = true,
	},
	-- velikosti v hejnu: Scale = měřítko modelu, Weight = jak častá, Health = životy (harpuna dává 5)
	Sizes = {
		{ Name = "Mini",   Scale = 0.5,  Weight = 35, Health = 5,  Value = 1 },
		{ Name = "Small",  Scale = 0.75, Weight = 30, Health = 10, Value = 2 },
		{ Name = "Medium", Scale = 1.0,  Weight = 20, Health = 20, Value = 4 },
		{ Name = "Big",    Scale = 1.5,  Weight = 11, Health = 40, Value = 8 },
		{ Name = "Huge",   Scale = 2.2,  Weight = 4,  Health = 80, Value = 18 },
	},
	-- ekonomika (az bude): Value ryby = Value velikosti x RarityValue x Variant.Value
	RarityValue = { Common = 1, Uncommon = 1.6, Rare = 2.5, Epic = 4, Legendary = 6, Mythical = 15, Unique = 30, Secret = 50, Divine = 120 },
	-- colour variants = the mutations (2026-12-10): shared/Mutations is the table; Variants below is derived from it for
	-- the old readers (wild schools' forced variant, RodBalance, the EconomyConfig self-check). Chance = base odds.
	Variants = {},
	-- Species.Puff = {Radius, Time, Damage}: nafoukne se, kdyz je hrac bliz nez Radius; dotek ostnu ubere Damage
	-- Species.Bottom = studs: drzi se nejvys tolik nad dnem;  Species.Ink = true: pri uleku vypusti inkoust (FishClient)
	-- Aggressive.Circle = studs: zralok nejdriv krouzi kolem hrace v tomto polomeru (varovani), pak zautoci
	CircleTime = {2.5, 5},     -- jak dlouho krouzi pred utokem (s)
	BaseLength = 2.5,          -- délka ryby v měřítku 1 (studs)
	MaxSchools = 34,           -- schools alive at once with one player; every further player adds SchoolsPerPlayer (cap MaxSchoolsTotal)
	SchoolsPerPlayer = 14,
	MaxSchoolsTotal = 110,
	MaxDeepSchools = 8,        -- z toho nejvýš tolik hlubinných
	SpawnInterval = 2.5,         -- každých kolik sekund se zkusí přidat nové hejno
	DespawnDistance = 420,     -- hejno daleko od všech hráčů zmizí (šetří výkon)
	SpawnMinPlayerDist = 45,   -- hejno se neobjeví hráči přímo před nosem
	SpawnDist = {60, 260},     -- nové hejno vznikne v takové vzdálenosti od náhodného hráče
	RoamRadius = 160,          -- jak daleko od místa vzniku se hejno toulá (Species.Roam přepisuje)
	AvoidStrength = 2.2,       -- jak silně hejno uhýbá skalám (whiskery ve FishSpawner)
	NightFrom = 19.5,          -- od kdy do kdy (ClockTime) je noc pro druhy s Night = true
	NightTo = 5,
	FleeRadius = 16,           -- odkud se ryby začnou bát (studs od hráče); násobí se Fear druhu
	CalmRadius = 34,           -- od jaké vzdálenosti se zase uklidní
	FleeSpeedMult = 3.2,       -- jak rychle prchají
	FearMemory = {8, 14},      -- jak dlouho (s) se po útěku ještě vyhýbají místu, kde jsi byl
	PanicScatter = 5,          -- jak daleko (studs) se jednotlivé ryby při splašení rozprsknou
	TurnRate = 2.2,            -- jak rychle hejno zatáčí
	Accel = 6,                 -- jak rychle hejno zrychluje / brzdí
	ServerRate = 15,           -- kolikrát za sekundu server počítá ryby
	-- ryby se nezdržují pořád na stejném místě
	SchoolLife = {90, 220},    -- po této době (s) hejno zmizí, jakmile ho nikdo nevidí, a jinde vznikne nové
	SwapEvery = {5, 12},       -- jak často si dvě ryby v hejnu vymění místo
	SlotReshuffle = 0.3,       -- šance, že si ryba při výměně vybere úplně nové místo v hejnu
}

-- Swimming layers (2026-11-17, user brief "realistic 3D swimming & depth-band patrol"): where in the local water
-- column a species cruises, as a share of it (0 = the surface, 1 = the seabed). Species.Layer picks one (default Mid);
-- Species.Bottom species hug the seabed instead. Species.Depth stays the hard limit (and sets fishing modes and bites).
M.Layers = { Shallow = { 0.06, 0.4 }, Mid = { 0.3, 0.65 }, Deep = { 0.55, 0.88 }, Abyssal = { 0.62, 0.94 } }
local LAYER = {
	Shallow = { "FlyingFish", "Mullet", "Tuna", "Sailfish", "SeaTurtle", "HumpbackWhale", "Sunfish", "MantaRay" },
	Deep = { "MorayEel", "Conger", "Viperfish", "GoblinShark", "Megalodon", "Oarfish", "GhostRay", "Barreleye" },
	Abyssal = { "Angler", "StormEel", "AbyssSerpent" },
}
-- v5 (2026-11-18) species
for layer, names in { Shallow = { "Sardine", "Mackerel", "Wahoo", "Orca", "WhaleShark", "Swordfish", "SolarFish", "PhoenixFish", "SpectralWhale" }, Deep = { "Dragonfish", "FrilledShark", "GulperEel", "Loosejaw", "ObsidianViperfish", "TrenchHorror", "GiantSquid", "AncientSquid" }, Abyssal = { "AbyssalLeviathan", "DeepReaper", "PrismLeviathan" } } do
	for _, n in names do table.insert(LAYER[layer], n) end
end
for layer, names in LAYER do
	for _, name in names do
		if M.Species[name] then M.Species[name].Layer = layer end
	end
end
-- the starter reef (biome UltraShallow round the spawn island): wild schools of hunters are rare there, the calm reef
-- fish common (FishSpawner; rod catches keep their own odds)
M.Starter = { Biome = "UltraShallow", PredatorMult = 0.05, CalmMult = 1.5 }

-- Gloamfen cave fish (2026-12-14): only in the swamp water of the cavern under Frostholm (biome "Gloamfen", which
-- FishingServer sets for a hook in CaveWater; no sea biome has that name, so no wild schools). Cave = bobber fish
-- (F.ModeOf), catalogue Shallow (F.ZoneOf), no depth rod needed; Depth only brackets the cave film at -168.
-- The Secret HollowlightLamprey is in SpecialFish. Prices come from the rarity (EconomyConfig.RarityBase).
for name, s in {
	PaleNewtling = { Name = "Pale Newtling", Weight = 30, Rarity = "Common", Speed = 2.2, Fear = 0.9 },
	CapbackLoach = { Name = "Capback Loach", Weight = 26, Rarity = "Common", Speed = 2.4, Fear = 0.8, Fishing = { Behaviour = "Bottom" } },
	GlintfinMinnow = { Name = "Glintfin Minnow", Weight = 28, Rarity = "Common", Speed = 3.4, Fear = 1.5 },
	WhiskerblindCatfish = { Name = "Whiskerblind Catfish", Weight = 16, Rarity = "Uncommon", Speed = 2, Fear = 0.5, Fishing = { Behaviour = "Bottom" } },
	DripstoneShiner = { Name = "Dripstone Shiner", Weight = 14, Rarity = "Uncommon", Speed = 3.2, Fear = 1.2 },
	MirrormereCarp = { Name = "Mirrormere Carp", Weight = 9, Rarity = "Rare", Speed = 2.6, Fear = 1 },
	SporebackGar = { Name = "Sporeback Gar", Weight = 7, Rarity = "Rare", Speed = 3.4, Fear = 0.4, Fishing = { Behaviour = "Predator" } },
	StalactiteEel = { Name = "Stalactite Eel", Weight = 1.5, Rarity = "Legendary", Speed = 2.6, Fear = 0.5, Fishing = { Behaviour = "Predator" } },
	RingcapWyrm = { Name = "Ringcap Wyrm", Weight = 0.5, Rarity = "Mythical", Speed = 2.4, Fear = 0.6, Fishing = { Behaviour = "Predator" } },
} do
	s.SchoolSize, s.Depth, s.Biomes, s.Cave = { 1, 1 }, { -175, -160 }, { "Gloamfen" }, true
	assert(M.Species[name] == nil, "FishConfig: cave fish already defined " .. name)
	M.Species[name] = s
end

-- Void fish (2026-12-29): only in the fog outside the map (VoidZone, biome "Void"). Void = {from, to}: the band of studs
-- past the map's edge they live in, so the better the boat's lantern, the more of them (GearConfig Reach checks it).
-- Their bodies are recoloured rigs of other species (FishRigs), without a light of their own but the Lamp Widow's.
for name, s in {
	FogSprat = { Name = "Fog Sprat", Void = { 136, 320 }, Weight = 26, Rarity = "Uncommon", SchoolSize = { 4, 7 }, Speed = 3.6, Depth = { -60, -6 }, Fear = 1.5, Layer = "Shallow" },
	WickEel = { Name = "Wick Eel", Void = { 190, 400 }, Weight = 14, Rarity = "Rare", Speed = 2.4, Depth = { -190, -40 }, Fear = 0.3, Sizes = SIZES_MID, Layer = "Shallow", Fishing = { Behaviour = "Predator" } },
	BlindPilot = { Name = "Blind Pilot", Void = { 240, 460 }, Weight = 13, Rarity = "Rare", SchoolSize = { 1, 3 }, Speed = 3.2, Depth = { -260, -60 }, Fear = 0.8, Layer = "Shallow" },
	MournerRay = { Name = "Mourner Ray", Void = { 295, 520 }, Weight = 7, Rarity = "Epic", Speed = 2.8, Depth = { -330, -90 }, Fear = 0.4, Sizes = SIZES_MID, Layer = "Mid", Roam = 200 },
	SnuffShark = { Name = "Snuff Shark", Void = { 350, 600 }, Weight = 6, Rarity = "Epic", Speed = 4, Depth = { -380, -110 }, Fear = 0, Deep = true, Sizes = SIZES_MID, Layer = "Mid", Roam = 200, Fishing = { Behaviour = "Predator" } },
	LampWidow = { Name = "Lamp Widow", Void = { 420, 600 }, Weight = 3, Rarity = "Legendary", Speed = 1.8, Depth = { -420, -170 }, Fear = 0, Deep = true, Sizes = SIZES_MID, Layer = "Mid", Fishing = { Behaviour = "Predator" } },
	Shroudribbon = { Name = "Shroudribbon", Void = { 470, 600 }, Weight = 1.4, Rarity = "Mythical", Glow = false, Speed = 3, Depth = { -480, -200 }, Fear = 0.5, Deep = true, Sizes = SIZES_MID, Layer = "Mid", Roam = 220 },
	Wallkeeper = { Name = "Wallkeeper", Void = { 505, 600 }, Weight = 0.6, Rarity = "Unique", Glow = false, Speed = 1.6, Depth = { -560, -260 }, Fear = 0, Deep = true, Sizes = SIZES_GIANT, Layer = "Deep" },
} do
	s.SchoolSize, s.Biomes = s.SchoolSize or { 1, 1 }, { "Void" }
	assert(M.Species[name] == nil and s.Void[1] < s.Void[2], "FishConfig: void fish " .. name)
	M.Species[name] = s
end

-- the named waters (2026-12-28, shared/Waters): Home species leave the biome round the water and live only in it, Also
-- species come on top. A species' Biomes may therefore hold a biome id or a water id.
do
	local Waters = require(script.Parent:WaitForChild("Waters")) :: any
	for _, w in Waters.List do
		for name in w.More do assert(M.Species[name], "FishConfig: " .. w.Id .. " names no such fish " .. name) end
		for _, name in w.Home do
			local s = M.Species[name]
			s.Biomes = table.clone(s.Biomes or { "UltraShallow" })
			local i = table.find(s.Biomes, w.Biome)
			if i then table.remove(s.Biomes, i) end
			table.insert(s.Biomes, w.Id)
		end
		for _, name in w.Also do
			local s = M.Species[name]
			s.Biomes = table.clone(s.Biomes or { "UltraShallow" })
			table.insert(s.Biomes, w.Id)
		end
	end
end

-- Secret / Divine fish (2026-11-18, shared/SpecialFish): normal species to every system (catch, bag, log, value, AI),
-- but Weight 0 and Special = true, so they only ever come from SpecialFish.Roll under their own conditions.
local SPECIAL_SIZES = {
	{ Name = "Small",  Scale = 0.85, Weight = 35, Health = 60,  Value = 14 },
	{ Name = "Medium", Scale = 1.0,  Weight = 45, Health = 90,  Value = 22 },
	{ Name = "Big",    Scale = 1.25, Weight = 20, Health = 140, Value = 40 },
}
for name, sf in require(script.Parent:WaitForChild("SpecialFish")).Fish do
	M.Species[name] = {
		Name = sf.Name, Weight = 0, Special = true, Rarity = sf.Rarity, SchoolSize = { 1, 1 }, Speed = sf.Speed, Depth = sf.Depth,
		Biomes = sf.Biomes, Fear = sf.Fear, Layer = sf.Layer, Sizes = SPECIAL_SIZES, Deep = sf.Depth[2] < -150 or nil,
		Roam = sf.Giant and 380 or 200, Cave = sf.Cave,
	}
end

for _, mu in require(script.Parent:WaitForChild("Mutations")).List do
	table.insert(M.Variants, { Name = mu.Id, Chance = 1 / mu.N, Value = 1 })   -- (Value: the economy's is EconomyConfig.Mutation)
end

-- Curious divers' companions (2026-11-17, fishing V2 brief "fish react to the player: curiosity, fear or aggression"):
-- these swim over to a diver and circle at about this many studs (FishSpawner), only bolting if you come much closer.
local CURIOUS = { Grouper = 6, SeaTurtle = 7, MantaRay = 10, Cuttlefish = 5, Triggerfish = 4, Sunfish = 9, HumpbackWhale = 18,
	Snapper = 5, Parrotfish = 4, Coelacanth = 6,
	Orca = 14, WhaleShark = 18, GuardianRay = 10, SpectralWhale = 18, Garibaldi = 4 }
for name, studs in CURIOUS do
	local spec = M.Species and M.Species[name]
	if spec then spec.Curious = studs end
end

return M
