-- WeatherConfig: všechna nastavení počasí na jednom místě (čte WeatherSystem na serveru, FishSpawner, klientské efekty).
-- Chance   = šance (%) že po skončení počasí přijde tohle (součet nemusí být přesně 100, přepočítá se)
-- Duration = jak dlouho vydrží (minuty, náhodně min..max; kratší jsou častější, dlouhé občas)
-- Wind     = rychlost větru (studs/s), Waves = násobek výšky vln, Clouds = {Cover, Density}
-- Gloom    = pochmurnost 0..1, Rain = déšť 0..1, Thunder = blesky
-- Fog      = air fog above water 0..1 (Atmosphere Density/Haze scale; 0 = none, 1 = the full old haze), 2026-11-25
-- Fish     = vliv na ryby: Spawn = rychlost spawnu, Rare/Legendary/Exotic = násobek šance daného stupně vzácnosti
-- After    = násobky šance podle toho, jaké počasí bylo předtím (bouřka spíš po dešti)
-- Swell    = obří vzdálené vlny (0..1), na kterých se dá v budoucnu jezdit lodí (OceanCore.SWELL_WAVES)
-- LightningRate = jak často bijí blesky (1 = normální bouřka)
return {
	Start = "Cloudy",
	TransitionSeconds = {30, 90},     -- jak dlouho trvá přechod (náhodně)
	WindTurnMax = 70,                 -- o kolik stupňů se může stočit vítr při změně
	-- vzácné události (server: StormEvents)
	Events = {
		Hurricane = {
			RollEvery = 300,            -- každých X sekund se hodí kostkou
			Chance = 0.02,              -- šance při hodu (2 %)
			StormMult = 4,              -- při Rain/Thunder/UltraStorm je šance x4
			Duration = {240, 480},      -- jak dlouho trvá (s)
			Radius = {220, 320},        -- poloměr bouře (studs)
			SpawnRing = {520, 900},     -- jak daleko od středu mapy vzniká (hluboké moře)
			MinIslandDist = 380,        -- nikdy blíž k ostrovům (studs)
			MinDepth = 50,              -- jen nad hlubokou vodou
			MoveSpeed = {3, 6},         -- jak rychle se posouvá (studs/s)
			Wind = 70,                  -- vítr v oku bouře (studs/s, krouží)
			WaveMult = 1.5,             -- o kolik zesílí běžné vlny (+150 % uprostřed)
			Swell = 1.4,                -- obří vlny uprostřed bouře
			LightningEvery = {4, 10},   -- blesky kolem bouře (s)
			Waterspout = true,          -- tornádo (vodní smršť) uprostřed
		},
		-- tornado: admin-spawned only (StormEvents ForceTornado). A lone waterspout: the hurricane with these overrides.
		Tornado = {
			Duration = {150, 240},
			Radius = {70, 100},
			MoveSpeed = {5, 9},
			Wind = 55,
			WaveMult = 0.6,
			Swell = 0.2,
		},
	},
	-- náhodné stáčení větru i během počasí
	WindShift = {
		Every = {60, 240},            -- jak často (s, náhodně)
		Angle = {15, 55},             -- o kolik stupňů (náhodně doleva/doprava)
		Time = {8, 25},               -- jak dlouho stáčení trvá (s)
		WaveFollowAngle = 30,         -- při větším stočení se pomalu stočí i vlny
		WaveFollowTime = 40,          -- jak dlouho se vlny stáčí (s)
	},
	States = {
		Calm = {   -- glassy sea, hardly a breath: a sail hangs, oars and engines win
			Chance = 7, Duration = {3, 9}, Wind = {1.5, 3}, Waves = 0.4, Clouds = {0.4, 0.25},
			Gloom = 0.0, Fog = 0, Rain = 0, Thunder = false,
			Fish = {Spawn = 1.2, Rare = 1.0, Legendary = 1.0, Exotic = 0.6},
			After = {Mist = 2},
		},
		Mist = {
			Chance = 6, Duration = {3, 9}, Wind = {2, 5}, Waves = 0.5, Clouds = {0.9, 0.62},
			Gloom = 0.4, Fog = 1.6, Rain = 0, Thunder = false,
			Fish = {Spawn = 1.1, Rare = 1.5, Legendary = 1.3, Exotic = 1.6},
			After = {Drizzle = 2, Gale = 0.2, Windy = 0.3},
		},
		Drizzle = {
			Chance = 8, Duration = {3, 10}, Wind = {6, 11}, Waves = 0.9, Clouds = {0.9, 0.62},
			Gloom = 0.85, Fog = 0.6, Rain = 0.28, Thunder = false,
			Fish = {Spawn = 1.1, Rare = 1.5, Legendary = 1.3, Exotic = 1.4},
			After = {Overcast = 2, Rain = 1.5},
		},
		Gale = {   -- a dry storm: hard wind and big seas, no rain
			Chance = 4, Duration = {3, 7}, Wind = {24, 32}, Waves = 1.9, Clouds = {0.9, 0.62},
			Gloom = 0.85, Fog = 0.3, Rain = 0, Thunder = false, Swell = 0.4,
			Fish = {Spawn = 0.9, Rare = 2.0, Legendary = 2.0, Exotic = 2.0},
			After = {Windy = 2.5, Calm = 0, Mist = 0},
		},
		Sunny = {
			Chance = 32, Duration = {4, 22}, Wind = {5, 9}, Waves = 0.7, Clouds = {0.4, 0.25},
			Gloom = 0.0, Fog = 0, Rain = 0, Thunder = false,
			Fish = {Spawn = 1.0, Rare = 1.0, Legendary = 1.0, Exotic = 0.6},
		},
		Cloudy = {
			Chance = 30, Duration = {4, 20}, Wind = {8, 13}, Waves = 1.0, Clouds = {0.72, 0.45},
			Gloom = 0.45, Fog = 0, Rain = 0, Thunder = false,
			Fish = {Spawn = 1.0, Rare = 1.1, Legendary = 1.0, Exotic = 0.8},
		},
		Windy = {
			Chance = 13, Duration = {3, 12}, Wind = {15, 22}, Waves = 1.6, Clouds = {0.58, 0.35},
			Gloom = 0.3, Fog = 0, Rain = 0, Thunder = false,
			Fish = {Spawn = 0.9, Rare = 1.2, Legendary = 1.0, Exotic = 1.0},
		},
		Overcast = {
			Chance = 10, Duration = {4, 15}, Wind = {9, 14}, Waves = 1.2, Clouds = {0.9, 0.62},
			Gloom = 0.85, Fog = 0.35, Rain = 0, Thunder = false,
			Fish = {Spawn = 1.0, Rare = 1.4, Legendary = 1.2, Exotic = 1.3},
			After = {Rain = 1.5},
		},
		Rain = {
			Chance = 10, Duration = {3, 12}, Wind = {11, 17}, Waves = 1.35, Clouds = {0.95, 0.72},
			Gloom = 0.9, Fog = 0.75, Rain = 0.7, Thunder = false,
			Fish = {Spawn = 1.2, Rare = 1.8, Legendary = 1.5, Exotic = 2.0},
			After = {Overcast = 1.5, Thunder = 1.3},
		},
		Thunder = {
			Chance = 5, Duration = {3, 8}, Wind = {18, 27}, Waves = 1.9, Clouds = {1.0, 0.85},
			Gloom = 1.0, Fog = 0.9, Rain = 1.0, Thunder = true,
			Fish = {Spawn = 1.3, Rare = 3.0, Legendary = 4.0, Exotic = 5.0},
			After = {Rain = 1.0, UltraStorm = 2.0},
		},
		UltraStorm = {   -- ultra bouřka: obří vlny daleko od sebe, vichr, blesky
			Chance = 2, Duration = {3, 7}, Wind = {26, 38}, Waves = 2.0, Clouds = {1.0, 0.95},
			Gloom = 1.0, Fog = 1.0, Rain = 1.0, Thunder = true, LightningRate = 2.5, Swell = 1.0,
			Fish = {Spawn = 1.4, Rare = 4.0, Legendary = 6.0, Exotic = 9.0},
			After = {Thunder = 2.0, Rain = 1.5},
		},
	},
}
