--!strict
-- QuestConfig: every quest board and every notice pinned to one (vault "Quest Boards"). Replaced the random contract
-- board on 2026-11-24 (the user's Deepwoken-style brief). One board per island plus the Harbour board on the lagoon
-- fish market; each paper is one fixed quest, taken and handed in at the board it hangs on.
--   Boards[i]   { Id, Name, Anchor ("Market" = World.FishMarket, else World.Islands.<Anchor>), Offset (studs from the
--               anchor's pivot), Yaw (degrees: the side the notices face), Theme }
--   Quests[i]   { Id, Board, Title, From, Text, Goals, Reward = { Coins, XP, Baits? }, Req? (EconomyConfig.Check),
--               Every? (s until it is posted again after a claim; nil = once), Look (paper layout) }
--   Goal kinds  Catch { N, Sp?, Tier? (that rarity or rarer), Zone? (depth zone of the species), At? (where the player
--               stands: a Biomes id or an island id), Night?, Storm?, New? (a species not in the log) }
--               Deliver { N, Sp } (fish from the bag, handed over at the board; locked fish never count)
--               Visit { At } (be there after taking the quest)
--               Cook { N, Recipe?, Stars? } (dishes served at a FISH & DINE pass that were the recipe, at least Stars
--               stars; 2026-11-27, CookingServer -> Quests.OnCook)
-- Adding a quest = one entry here (the board makes a paper for it at server start; at most Slots per board).
local RS = game:GetService("ReplicatedStorage")
local CFG = require(RS:WaitForChild("FishConfig")) :: any
local F = require(RS:WaitForChild("FishingConfig")) :: any
local Gear = require(RS:WaitForChild("GearConfig")) :: any
local Rarity = require(RS:WaitForChild("Rarity")) :: any
local Econ = require(RS:WaitForChild("EconomyConfig")) :: any
local Waters = require(RS:WaitForChild("Waters")) :: any
local Cook = require(RS:WaitForChild("CookingConfig")) :: any

local M = {}

M.MaxActive = 3        -- quests a player carries at once (Deepwoken caps jobs per area; one cap keeps it simple)
M.Range = 18           -- studs from a board to take or hand in its notices (server-checked)
M.Slots = 6            -- papers one board can hold
M.BoardScale = 0.68    -- the board is built at full size (13 x 11.6 studs) and scaled down (the user: "the signs are too big")
M.Rustle = "rbxassetid://80163706284095"   -- the treasure map's paper rustle (TreasureMap.Rustle)

-- Placed 2026-11-24 by ray and overlap checks in Studio (flat ground, no prop or collider inside, beside the path
-- from each island's pier, next to its traders where it has some). Yaw turns the notices to face the arriving path.
M.Boards = {
	-- the lagoon fish market in the middle of the island ring: where the user pointed (2026-11-24), on the deck between
	-- the two frame posts east of Hemi's counter, its back to the barrels and the rail, notices facing into the market
	{ Id = "Harbour", Name = "Harbour Notices", Anchor = "Market", Offset = Vector3.new(17.7, 0, 16.6), Yaw = 0, Theme = "Harbour" },
	-- beside the worn path from the pier, next to Pike's fish stall
	{ Id = "Greywacke", Name = "Greywacke Light", Anchor = "Greywacke", Offset = Vector3.new(-150, 0, 14), Yaw = 49, Theme = "Stone" },
	-- no traders: at the top of the stone path up from the dock, on the path's north edge with its back to the bushes,
	-- turned to face down the path (the user: "angle it to the side of the road"; 106,20 put it inside a bush)
	{ Id = "Mosswood", Name = "Mosswood Isle", Anchor = "Mosswood", Offset = Vector3.new(104, 0, 28), Yaw = -150, Theme = "Forest" },
	-- between the pier landing and Tavi's fish stall
	{ Id = "PalmCay", Name = "Palm Cay", Anchor = "PalmCay", Offset = Vector3.new(132, 0, -14), Yaw = -125, Theme = "Palm" },
	-- no traders yet (empty shop plots): on the landing beside the path up to the plots, clear of the cavern tunnel
	{ Id = "Frostholm", Name = "Frostholm", Anchor = "Frostholm", Offset = Vector3.new(184, 0, -14), Yaw = -131, Theme = "Frost" },
	-- boats only: on the sand islet at the pier's end, the first ground a sailor steps on
	{ Id = "Sporehold", Name = "Sporehold", Anchor = "Sporehold", Offset = Vector3.new(-166, 0, 4), Yaw = 80, Theme = "Spore" },
	-- the rod trials (2026-12-04, the user: "the end game rods will have special quests"): one board beside each island's
	-- rod stall that sells endgame rods (EconomyConfig.RodStalls), 6 studs past the stall's right end, facing the same way.
	-- Each notice is a once-only trial; handing it in lets that rod be bought (EconomyConfig.Rods Req.Quest).
	-- Sporehold's one trial hangs on its island board.
	{ Id = "TrialsGreywacke", Name = "Rod Trials", Anchor = "Greywacke", Offset = Vector3.new(-73.2, 0, -18.8), Yaw = 75, Theme = "Stone" },
	{ Id = "TrialsMosswood", Name = "Rod Trials", Anchor = "Mosswood", Offset = Vector3.new(57.0, 0, -20.0), Yaw = 225, Theme = "Forest" },
	{ Id = "TrialsFrostholm", Name = "Rod Trials", Anchor = "Frostholm", Offset = Vector3.new(128.3, 0, 4.7), Yaw = 225, Theme = "Frost" },
	-- townsfolk who hand out their own job (2026-12-04, NpcConfig): no board is built (Npc), the job is taken and handed in by
	-- talking to them; NpcServer registers where they stand (Quests.Boards[Id]). Name = how the texts name them.
	{ Id = "Nessa", Name = "Nessa", Npc = true },
	{ Id = "Nori", Name = "Nori", Npc = true },
	{ Id = "Ysolde", Name = "Ysolde", Npc = true },
	{ Id = "Mott", Name = "Mott", Npc = true },
	-- (2026-12-28) the jobs in the named waters; Hemi, Pike, Jory and Odalys are keepers (EconomyServer registers them)
	{ Id = "Hemi", Name = "Hemi", Npc = true },
	{ Id = "Pike", Name = "Pike", Npc = true },
	{ Id = "Fenn", Name = "Fenn", Npc = true },
	{ Id = "Corwin", Name = "Corwin", Npc = true },
	{ Id = "Jory", Name = "Jory", Npc = true },
	{ Id = "Halla", Name = "Halla", Npc = true },
	{ Id = "Odalys", Name = "Odalys", Npc = true },
}

M.Quests = {
	{ Id = "N_FirstTide", Board = "Nori", Title = "A Taste of Palm Cay", From = "Nori, shore cook", Look = "Letter",
		Text = "Catch a fish near Palm Cay. Back in the kitchen, fry the catch with tomato and serve it with parsley.",
		Goals = { { Kind = "Catch", N = 1, At = "PalmCay" }, { Kind = "Cook", N = 1, Recipe = "PanFried" } },
		Reward = { Coins = 80, XP = 120 } },
	-- ============================================================ the Harbour (lagoon market, everyone's first board)
	{ Id = "H_Fire", Board = "Harbour", Title = "Fresh for the Fire", From = "Hemi, fishmonger", Look = "Order", Every = 900,
		Text = "Supper's at dusk and the pots are empty. Bring in whatever the Lagoon gives you. Small fry welcome, just don't dawdle.",
		Goals = { { Kind = "Catch", N = 5, At = "UltraShallow" } }, Reward = { Coins = 80, XP = 120 } },
	{ Id = "H_Clown", Board = "Harbour", Title = "Stripes for the Pot", From = "Hemi, fishmonger", Look = "Bounty", Every = 900,
		Text = "Clownfish stew is the one thing every crew agrees on. Three of them, fresh, handed over here at the board.",
		Goals = { { Kind = "Deliver", N = 3, Sp = "Clownfish" } }, Reward = { Coins = 150, XP = 150 } },
	{ Id = "H_Dark", Board = "Harbour", Title = "Bones After Dark", From = "the old net-mender", Look = "Letter", Every = 1200, Req = { Level = 2 },
		Text = "Fish the night tide for me. My hands shake too much now. And mind the rule: no bones in the water after dark.",
		Goals = { { Kind = "Catch", N = 3, Night = true } }, Reward = { Coins = 120, XP = 160, Baits = { SandShrimp = 5 } } },
	{ Id = "H_Kelp", Board = "Harbour", Title = "Past the Kelp", From = "the Harbourmaster", Look = "Letter",
		Text = "Every fisher here started in the Shallows. Row past the kelp line, wet a hook there, and come back with something to show for it.",
		Goals = { { Kind = "Visit", At = "Shallow" }, { Kind = "Catch", N = 2, At = "Shallow" } },
		Reward = { Coins = 200, XP = 250, Baits = { CutMullet = 5 } } },
	{ Id = "H_New", Board = "Harbour", Title = "New Faces in the Net", From = "the Bestiary keeper", Look = "List", Every = 1800,
		Text = "The book has blank pages and I hate blank pages. Land something you've never landed before.",
		Goals = { { Kind = "Catch", N = 1, New = true } }, Reward = { Coins = 150, XP = 220 } },
	{ Id = "H_Galley", Board = "Harbour", Title = "Hot Plates", From = "the galley cook", Look = "Order", Every = 1200,
		Text = "The crews come in cold and hungry. Cook three good plates in any FISH & DINE kitchen and carry them to the pass.",
		Goals = { { Kind = "Cook", N = 3, Stars = 3 } }, Reward = { Coins = 180, XP = 220 } },

	-- ============================================================ Greywacke Light (Shallows, early)
	{ Id = "G_Reef", Board = "Greywacke", Title = "Reef Count", From = "Pike, fish buyer", Look = "List", Every = 900, Req = { Level = 3 },
		Text = "I buy by the basket. Fill one from the kelp round the Light and I'll put the word out you're reliable.",
		Goals = { { Kind = "Catch", N = 8, At = "Greywacke" } }, Reward = { Coins = 220, XP = 300 } },
	{ Id = "G_Mack", Board = "Greywacke", Title = "Oil for a Lamp That Needs None", From = "Pike, fish buyer", Look = "Order", Every = 1200, Req = { Level = 3 },
		Text = "Old habit: we render mackerel oil for the Light. It never needs it. We do it anyway. Two mackerel, here.",
		Goals = { { Kind = "Deliver", N = 2, Sp = "Mackerel" } }, Reward = { Coins = 250, XP = 280 } },
	{ Id = "G_Pitch", Board = "Greywacke", Title = "Hull Pitch", From = "Odalys, shipwright", Look = "Order", Every = 1200, Req = { Level = 4 },
		Text = "Puffer glands boiled down make the best seam pitch on the rim. I need three puffers for the next hull.",
		Goals = { { Kind = "Deliver", N = 3, Sp = "Pufferfish" } }, Reward = { Coins = 300, XP = 300 } },
	{ Id = "G_Storm", Board = "Greywacke", Title = "Storm Watch", From = "the lamp keeper", Look = "Bounty", Every = 1800, Req = { Level = 5 },
		Text = "When the rain comes the fish rise under the Light. Most hide indoors. You won't.",
		Goals = { { Kind = "Catch", N = 3, Storm = true, At = "Greywacke" } }, Reward = { Coins = 400, XP = 450 } },
	{ Id = "G_Rings", Board = "Greywacke", Title = "Three Rings Around a Dot", From = "unsigned", Look = "Letter", Req = { Level = 6 },
		Text = "The mark over the door is carved again out past the shelf. Go into the Mid Shallows and bring back proof you fished there: a Rare or better.",
		Goals = { { Kind = "Visit", At = "MidShallow" }, { Kind = "Catch", N = 1, Tier = "Rare", At = "MidShallow" } },
		Reward = { Coins = 700, XP = 800 } },
	-- (2026-12-14 balance) late repeatables: nothing new was posted between L51 and L95, nor after L410
	{ Id = "G_Myth", Board = "Greywacke", Title = "Something for the Lamp Room", From = "the lamp keeper", Look = "Bounty", Every = 3600, Req = { Level = 95 },
		Text = "The keepers before me hung one fish of legend over the lamp each year. The hook is empty. Land a Mythical, anywhere.",
		Goals = { { Kind = "Catch", N = 1, Tier = "Mythical" } }, Reward = { Coins = 2500, XP = 6000 } },

	-- ============================================================ Mosswood Isle (Shallows, early-mid)
	{ Id = "M_Roots", Board = "Mosswood", Title = "Roots Under the Water", From = "a forager", Look = "List", Every = 900, Req = { Level = 5 },
		Text = "Half this forest drowned when the Dish filled. The fish live in its branches now. Six from Mosswood's water, please.",
		Goals = { { Kind = "Catch", N = 6, At = "Mosswood" } }, Reward = { Coins = 260, XP = 320 } },
	{ Id = "M_Parrot", Board = "Mosswood", Title = "Beak and Scale", From = "a forager", Look = "Order", Every = 1200, Req = { Level = 5 },
		Text = "Parrotfish grind the old coral down to the sand we walk on. Two of them, for the smoke rack.",
		Goals = { { Kind = "Deliver", N = 2, Sp = "Parrotfish" } }, Reward = { Coins = 300, XP = 330 } },
	{ Id = "M_Glint", Board = "Mosswood", Title = "Glint in the Green", From = "the moss-warden", Look = "Bounty", Every = 1800, Req = { Level = 6 },
		Text = "Something bright moves under the drowned trees. Land three fish of Uncommon or better near the isle.",
		Goals = { { Kind = "Catch", N = 3, Tier = "Uncommon", At = "Mosswood" } },
		Reward = { Coins = 450, XP = 500, Baits = { GlowGrub = 5 } } },
	{ Id = "M_Moth", Board = "Mosswood", Title = "Lantern Moths", From = "the moss-warden", Look = "Letter", Every = 1800, Req = { Level = 7 },
		Text = "At night the moths come down to the water and the fish come up to the moths. Fish Mosswood after dark.",
		Goals = { { Kind = "Catch", N = 4, Night = true, At = "Mosswood" } }, Reward = { Coins = 400, XP = 450 } },
	{ Id = "M_Rare", Board = "Mosswood", Title = "Worth the Wait", From = "a forager", Look = "Bounty", Every = 2400, Req = { Level = 8 },
		Text = "Patience is cheap out here. Land two Rare fish or better, anywhere you like, and the pay is yours.",
		Goals = { { Kind = "Catch", N = 2, Tier = "Rare" } }, Reward = { Coins = 650, XP = 700 } },
	{ Id = "M_Deepnight", Board = "Mosswood", Title = "What Wakes After Dark", From = "the moss-warden", Look = "Letter", Every = 3600, Req = { Level = 200 },   -- (2026-12-14 balance)
		Text = "The old wardens said the great fish only show themselves by moonlight. Prove it: two Legendary or better, landed at night.",
		Goals = { { Kind = "Catch", N = 2, Tier = "Legendary", Night = true } }, Reward = { Coins = 6000, XP = 19000 } },

	-- ============================================================ Palm Cay (Mid Shallows, mid)
	{ Id = "P_Galley", Board = "PalmCay", Title = "The Brinewife's Galley", From = "Tavi, fish buyer", Look = "Letter", Every = 1200, Req = { Level = 8 },
		Text = "Day one ashore, the cook fried snapper on driftwood coals. We still do it every year. Three snapper, here.",
		Goals = { { Kind = "Deliver", N = 3, Sp = "Snapper" } }, Reward = { Coins = 450, XP = 500 } },
	{ Id = "P_Supper", Board = "PalmCay", Title = "Supper Like the First", From = "Tavi, fish buyer", Look = "Letter", Every = 1800, Req = { Level = 8 },
		Text = "Fry it the way the Brinewife's cook did: golden both sides, tomato in the pan, parsley on top. Two of them, done properly.",
		Goals = { { Kind = "Cook", N = 2, Recipe = "PanFried", Stars = 4 } }, Reward = { Coins = 500, XP = 550 } },
	{ Id = "P_Open", Board = "PalmCay", Title = "Open Water", From = "Tavi, fish buyer", Look = "List", Every = 1200, Req = { Level = 10 },
		Text = "Out where the shelf drops, the storm wall comes when it comes. Fish the Mid Shallows while it's quiet.",
		Goals = { { Kind = "Catch", N = 6, At = "MidShallow" } }, Reward = { Coins = 600, XP = 700 } },
	{ Id = "P_Cuda", Board = "PalmCay", Title = "Barracuda Wanted", From = "Tavi, fish buyer", Look = "Bounty", Every = 1800, Req = { Level = 10 },
		Text = "Two barracuda, landed and handed over. They've been stealing off my lines all week.",
		Goals = { { Kind = "Deliver", N = 2, Sp = "Barracuda" } }, Reward = { Coins = 900, XP = 900 } },
	{ Id = "P_Teeth", Board = "PalmCay", Title = "Teeth in the Shallows", From = "the wreck watch", Look = "Bounty", Every = 2700, Req = { Level = 12 },
		Text = "Big shapes around the Brinewife's mast at dusk. Land two Epic fish or better and we'll all sleep easier.",
		Goals = { { Kind = "Catch", N = 2, Tier = "Epic" } }, Reward = { Coins = 1200, XP = 1300, Baits = { SquidStrip = 10 } } },
	{ Id = "P_Wall", Board = "PalmCay", Title = "Where the Storm Wall Breaks", From = "W.K. (copied out)", Look = "Letter", Req = { Level = 12 },
		Text = "\"The storm drives the fish inward. Fish the open water in the rain and you'll eat like a captain.\" Prove the old cook right.",
		Goals = { { Kind = "Catch", N = 3, Storm = true, At = "MidShallow" } }, Reward = { Coins = 1500, XP = 1800 } },

	-- ============================================================ Frostholm (Deep, mid-late)
	{ Id = "F_Cold", Board = "Frostholm", Title = "Cold Keeps", From = "a note at the cave mouth", Look = "Letter", Req = { Level = 17 },
		Text = "Whoever stored food in this mountain knew the Deep. Go out where the bowl falls away and land three fish of the Deep.",
		Goals = { { Kind = "Visit", At = "Deep" }, { Kind = "Catch", N = 3, Zone = "Deep" } }, Reward = { Coins = 2000, XP = 2200 } },
	{ Id = "F_Glow", Board = "Frostholm", Title = "Glow in the Ice", From = "the ice-cutters", Look = "List", Every = 1800, Req = { Level = 17 },
		Text = "The deep fish glow when you gut them. We hang them in the ice halls for light. Four Deep fish, please.",
		Goals = { { Kind = "Catch", N = 4, Zone = "Deep" } }, Reward = { Coins = 900, XP = 1000 } },
	{ Id = "F_Night", Board = "Frostholm", Title = "Night on the Ice", From = "the ice-cutters", Look = "List", Every = 1800, Req = { Level = 17 },
		Text = "Five fish from Frostholm's water after dark. Bring a lantern. Bring two.",
		Goals = { { Kind = "Catch", N = 5, Night = true, At = "Frostholm" } }, Reward = { Coins = 1000, XP = 1100 } },
	{ Id = "F_Conger", Board = "Frostholm", Title = "Smokehouse Order", From = "the smokehouse", Look = "Order", Every = 1800, Req = { Level = 19 },
		Text = "Conger keeps all winter once it's smoked. Two of them, delivered to this board.",
		Goals = { { Kind = "Deliver", N = 2, Sp = "Conger" } }, Reward = { Coins = 1000, XP = 1000 } },
	{ Id = "F_Hound", Board = "Frostholm", Title = "Hound of the Slope", From = "the ice-cutters", Look = "Bounty", Every = 3600, Req = { Level = 22 },
		Text = "A houndshark has been taking our catch off the lines on the deep slope. Land it.",
		Goals = { { Kind = "Catch", N = 1, Sp = "HoundShark" } }, Reward = { Coins = 1600, XP = 1700, Baits = { SquidChunk = 10 } } },
	-- (2026-12-14 balance) L95: before a 580-stud hook (Hexlight / Sandglass) only GhostRay, Barreleye and AbyssSerpent count
	{ Id = "F_Trench", Board = "Frostholm", Title = "Ice Over the Trench", From = "the ice-cutters", Look = "Bounty", Every = 3600, Req = { Level = 95 },
		Text = "Under the ice halls the bowl drops into the Trench. Nothing we cut keeps like what lives down there. Three Trench fish.",
		Goals = { { Kind = "Catch", N = 3, Zone = "SuperUltraDeep" } }, Reward = { Coins = 3000, XP = 5000 } },

	-- ============================================================ Sporehold (Ultra Deep, late)
	{ Id = "S_Lights", Board = "Sporehold", Title = "Lights Below", From = "the spore-tenders", Look = "List", Every = 3600, Req = { Level = 33 },
		Text = "The light under Sporehold comes from somewhere. Bring up four fish of the Ultra Deep and we'll read it in their scales.",
		Goals = { { Kind = "Catch", N = 4, Zone = "UltraDeep" } }, Reward = { Coins = 900, XP = 1400 } },   -- (2026-12-14 balance: was Every 2400, 2500 / 2600)
	{ Id = "S_Lantern", Board = "Sporehold", Title = "Spore-Fed", From = "the spore-tenders", Look = "Order", Every = 3600, Req = { Level = 33 },
		Text = "The caps grow fat on lanternfish. Three of them, handed over here.",
		Goals = { { Kind = "Deliver", N = 3, Sp = "Lanternfish" } }, Reward = { Coins = 1000, XP = 1500, Baits = { SporePaste = 5 } } },   -- (2026-12-14 balance: was Every 2400, 2200 / 2200)
	{ Id = "S_Gulper", Board = "Sporehold", Title = "The Gulper's Grin", From = "the spore-tenders", Look = "Bounty", Every = 3600, Req = { Level = 50 },   -- (2026-12-14 balance: was L37: no rod at L37 lands a gulper)
		Text = "A mouth bigger than its body, down in the Glow Abyss. Land a gulper eel.",
		Goals = { { Kind = "Catch", N = 1, Sp = "GulperEel" } }, Reward = { Coins = 1500, XP = 2500 } },   -- (2026-12-14 balance: was 3500 / 3500)
	{ Id = "S_Bridge", Board = "Sporehold", Title = "The Bridgewrights' Road", From = "unsigned", Look = "Letter", Req = { Level = 50 },   -- (2026-12-14 balance: was L33: no rod at L33 reaches an Ultra Deep Epic)
		Text = "Nobody built the bridge in the valley. Go down to the Ultra Deep and land something Epic or better where it stands.",
		Goals = { { Kind = "Visit", At = "UltraDeep" }, { Kind = "Catch", N = 1, Tier = "Epic", At = "UltraDeep" } },
		Reward = { Coins = 5000, XP = 5000, Baits = { AbyssChum = 10 } } },
	{ Id = "S_Bottom", Board = "Sporehold", Title = "Bottom of the Dish", From = "W.K. (half burnt)", Look = "Letter", Req = { Level = 51 },
		Text = "\"Every ingredient but one. The last one is at the bottom.\" Reach the Trench and land a fish there.",
		Goals = { { Kind = "Visit", At = "SuperUltraDeep" }, { Kind = "Catch", N = 1, At = "SuperUltraDeep" } },
		Reward = { Coins = 4000, XP = 8000 } },   -- (2026-12-14 balance: was 9000 coins)

	-- (2026-12-13, Fisch-scale F5) quest levels moved by play hours (GDD F.5 table); each trial opens at its rod's level
	-- lock (the Heartstar's at L95, the Cleaver's at L220); the trials paid x3 coins and XP
	-- (2026-12-14 balance) trial pay = about 1 h of income at that level + half the effort past 1 h: fewer coins, more XP
	-- ============================================================ rod trials (2026-12-04): once each; the hand-in unlocks
	-- the rod at the stall beside the board (EconomyConfig.Rods Req.Quest). Every fish a trial names is landed by a rod
	-- sold before that one (checked below).
	{ Id = "T_Nullspire", Board = "Sporehold", Title = "Into the Null", From = "the spore-tenders", Look = "Letter", Req = { Level = 290 },
		Text = "The Nullspire hums only for those who have held a Voidfish. Find one in the Ultra Deep, then fish its dark by night.",
		Goals = { { Kind = "Catch", N = 1, Sp = "Voidfish" }, { Kind = "Catch", N = 3, Night = true, At = "UltraDeep" } },
		Reward = { Coins = 45000, XP = 140000 } },   -- (2026-12-14 balance: was 39000 / 33000)
	{ Id = "T_Sunturner", Board = "TrialsGreywacke", Title = "Follow the Sun", From = "the lightkeeper", Look = "Letter", Req = { Level = 480 },
		Text = "The sunflower on my sill follows every boat east. Land a Solar Fish and five daylight catches off Greywacke. The Sunturner is yours.",
		Goals = { { Kind = "Catch", N = 1, Sp = "SolarFish" }, { Kind = "Catch", N = 5, Day = true, At = "Greywacke" } },
		Reward = { Rod = "Sunturner" } },
	{ Id = "T_Prismhorn", Board = "TrialsMosswood", Title = "After the Rain", From = "the wardens of the wood", Look = "Letter", Req = { Level = 550 },
		Text = "A horn glints between the trees each time it rains. Land five fish in wet weather off Mosswood and one Mythical anywhere to earn Prismhorn.",
		Goals = { { Kind = "Catch", N = 5, Storm = true, At = "Mosswood" }, { Kind = "Catch", N = 1, Tier = "Mythical" } },
		Reward = { Rod = "Prismhorn" } },
	{ Id = "T_Dawnbringer", Board = "TrialsGreywacke", Title = "First Light", From = "the lightkeeper", Look = "Letter", Req = { Level = 150 },
		Text = "The Dawnbringer was forged for a sunrise. Bring the morning in: a Solar Fish and a Phoenix Fish, landed by your own hand.",
		Goals = { { Kind = "Catch", N = 1, Sp = "SolarFish" }, { Kind = "Catch", N = 1, Sp = "PhoenixFish" } },
		Reward = { Coins = 22000, XP = 67000 } },   -- (2026-12-14 balance: was 54000 / 45000)
	{ Id = "T_Stormwall", Board = "TrialsGreywacke", Title = "Stand in the Storm", From = "the lightkeeper", Look = "Bounty", Req = { Level = 220 },
		Text = "Only an angler who stays out when the light is lit may hold the Stormwall. Land a Storm Eel, then fish Greywacke's waters through the weather.",
		Goals = { { Kind = "Catch", N = 1, Sp = "StormEel" }, { Kind = "Catch", N = 5, Storm = true, At = "Greywacke" } },
		Reward = { Coins = 25000, XP = 80000 } },   -- (2026-12-14 balance: was 66000 / 54000)
	{ Id = "T_GildedTide", Board = "TrialsGreywacke", Title = "The Gilded Tide", From = "the harbour assessor", Look = "List", Req = { Level = 360 },
		Text = "Gold follows gold. Show the assessor three Mythical catches and hand over an Ocean King.",
		Goals = { { Kind = "Catch", N = 3, Tier = "Mythical" }, { Kind = "Deliver", N = 1, Sp = "OceanKing" } },
		Reward = { Coins = 30000, XP = 93000 } },   -- (2026-12-14 balance: was 78000 / 63000)
	{ Id = "T_Bloomheart", Board = "TrialsMosswood", Title = "Under the Bloom", From = "the wardens of the wood", Look = "Letter", Req = { Level = 200 },
		Text = "The Bloomheart grows from the reef, not the shop. Bring us a Leafy Seadragon out of the Kelp Forest, then land five fish off our shore by night.",
		Goals = { { Kind = "Deliver", N = 1, Sp = "LeafySeadragon" }, { Kind = "Catch", N = 5, Night = true, At = "Mosswood" } },
		Reward = { Coins = 24000, XP = 76000 } },   -- (2026-12-14 balance: was 48000 / 39000)
	{ Id = "T_DreamKoi", Board = "TrialsMosswood", Title = "Koi That Dream", From = "the wardens of the wood", Look = "Letter", Req = { Level = 125 },
		Text = "One koi wears a crown, one swims in the stars. Land both and the Dreaming Koi will wake for you.",
		Goals = { { Kind = "Catch", N = 1, Sp = "RoyalKoi" }, { Kind = "Catch", N = 1, Sp = "CelestialKoi" } },
		Reward = { Coins = 31000, XP = 79000 } },   -- (2026-12-14 balance: was 60000 / 48000)
	{ Id = "T_HadalMaw", Board = "TrialsFrostholm", Title = "Mouth of the Trench", From = "a frost-bitten ledger", Look = "List", Req = { Level = 410 },
		Text = "The Hadal Maw is sold to divers, not dreamers. Go down to the Trench, land a Barreleye there and three more of its kind.",
		Goals = { { Kind = "Visit", At = "SuperUltraDeep" }, { Kind = "Catch", N = 1, Sp = "Barreleye" }, { Kind = "Catch", N = 3, Zone = "SuperUltraDeep" } },
		Reward = { Coins = 30000, XP = 93000 } },   -- (2026-12-14 balance: was 36000 / 30000)
	{ Id = "T_Cinderforge", Board = "TrialsFrostholm", Title = "Fire Under Ice", From = "a frost-bitten ledger", Look = "Order", Req = { Level = 145 },
		Text = "The Cinderforge wants a cook's hands as much as an angler's. Land a Sunfish, then serve three Grilled dishes worth four stars.",
		Goals = { { Kind = "Catch", N = 1, Sp = "Sunfish" }, { Kind = "Cook", N = 3, Recipe = "Grilled", Stars = 4 } },
		Reward = { Coins = 22000, XP = 67000 } },   -- (2026-12-14 balance: was 42000 / 33000)
	{ Id = "T_Heartstar", Board = "TrialsFrostholm", Title = "Heart of the Fallen Star", From = "W.K.", Look = "Letter", Req = { Level = 95 },
		Text = "\"The star fell into the Dish and its heart sank to the bottom.\" Land the Trench Horror that guards it, and two Mythical catches besides.",
		Goals = { { Kind = "Catch", N = 1, Sp = "TrenchHorror" }, { Kind = "Catch", N = 2, Tier = "Mythical" } },
		Reward = { Coins = 20000, XP = 50000 } },   -- (2026-12-14 balance: was 90000 / 75000)
	{ Id = "T_GalleyCleaver", Board = "TrialsFrostholm", Title = "Wenna's Last Order", From = "the Galley Book, last page", Look = "Order", Req = { Level = 220 },
		Text = "\"One Megalodon, three steaks off it, served right.\" Wenna's cleaver goes to whoever fills her last order.",
		Goals = { { Kind = "Catch", N = 1, Sp = "Megalodon" }, { Kind = "Cook", N = 3, Recipe = "SharkSteak", Stars = 4 } },
		Reward = { Coins = 56000, XP = 90000 } },   -- (2026-12-14 balance: was 120000 / 90000)

	-- ============================================================ townsfolk jobs (2026-12-04): once each, asked for in person
	-- (NpcConfig has what each one says about it). Ysolde's job is the one that unlocks a rod: the Squall (EconomyConfig.Rods).
	{ Id = "N_Nessa", Board = "Nessa", Title = "Knots That Hold", From = "Nessa, net-mender", Look = "Letter",
		Text = "My fingers still tie a knot, but they can't haul any more. Land six fish in the Lagoon so I know these nets hold.",
		Goals = { { Kind = "Catch", N = 6, At = "UltraShallow" } }, Reward = { Coins = 150, XP = 200, Baits = { SandShrimp = 10 } } },
	{ Id = "N_Squall", Board = "Ysolde", Title = "Weather Under the Light", From = "Ysolde, lamp keeper", Look = "Letter", Req = { Level = 28 },
		Text = "The Squall was cut from a mast that came back from the wall. It goes only to someone who fishes my water when the weather turns, and after dark.",
		Goals = { { Kind = "Catch", N = 3, Storm = true, At = "Greywacke" }, { Kind = "Catch", N = 3, Night = true, At = "Greywacke" } },
		Reward = { Coins = 1500, XP = 1800 } },
	{ Id = "N_Mott", Board = "Mott", Title = "Feeding the Caps", From = "Mott, spore-tender", Look = "Order", Req = { Level = 33 },
		Text = "The caps grow fat when the deep fish rise at night. Fish the dark of the Ultra Deep and land three for me.",
		Goals = { { Kind = "Catch", N = 3, Night = true, Zone = "UltraDeep" } }, Reward = { Coins = 2500, XP = 2600, Baits = { SporePaste = 10 } } },
	-- (2026-12-28) one job for every named water (shared/Waters)
	{ Id = "N_Hemi", Board = "Hemi", Title = "Reef to Counter", From = "Hemi, fishmonger", Look = "Order", Req = { Level = 3 },
		Text = "Folk keep asking for reef fish and I can't leave the counter. See what's biting on the Coral Reef, north of the piers.",
		Goals = { { Kind = "Catch", N = 3, At = "CoralReef" }, { Kind = "Catch", N = 1, Sp = "Butterflyfish" } },
		Reward = { Coins = 220, XP = 260, Baits = { SandShrimp = 8 } } },
	{ Id = "N_Pike", Board = "Pike", Title = "What Lives in the Kelp", From = "Pike, fish buyer", Look = "Letter", Req = { Level = 6 },
		Text = "The kelp's thick this year. I want to know what's living in it before I put my boat through.",
		Goals = { { Kind = "Catch", N = 4, At = "KelpForest" }, { Kind = "Catch", N = 1, Sp = "TobyPuffer" } },
		Reward = { Coins = 420, XP = 520 } },
	{ Id = "N_Fenn", Board = "Fenn", Title = "Between the Trunks", From = "Fenn, forager", Look = "Letter", Req = { Level = 8 },
		Text = "I know every tree on this island and none of the ones under it. Fish the drowned half for me, by night too.",
		Goals = { { Kind = "Catch", N = 3, At = "DrownedForest" }, { Kind = "Catch", N = 2, Night = true, At = "DrownedForest" } },
		Reward = { Coins = 600, XP = 750 } },
	{ Id = "N_Corwin", Board = "Corwin", Title = "A Hole in the Log", From = "Corwin, wreck watch", Look = "Letter", Req = { Level = 12 },
		Text = "I can see the Whale Road from here, but I can't see into it. Go over the bank and up there, and tell me what you find.",
		Goals = { { Kind = "Visit", At = "BrinewifeBank" }, { Kind = "Visit", At = "WhaleRoad" }, { Kind = "Catch", N = 3, At = "WhaleRoad" } },
		Reward = { Coins = 900, XP = 1100 } },
	{ Id = "N_Jory", Board = "Jory", Title = "Further Than Greywacke", From = "Jory, boat seller", Look = "Letter", Req = { Level = 17 },
		Text = "I sell all these boats and I never get anywhere. See the Fan Gardens for me, and the Light Wells. Remember the colours.",
		Goals = { { Kind = "Catch", N = 3, At = "FanGardens" }, { Kind = "Visit", At = "LightWells" } },
		Reward = { Coins = 1200, XP = 1500 } },
	{ Id = "N_Halla", Board = "Halla", Title = "Where the Ice Ends", From = "Halla, ice-cutter", Look = "Letter", Req = { Level = 20 },
		Text = "I need to know where the ice stops and the hole starts. Fish both sides of it and I'll have my line.",
		Goals = { { Kind = "Catch", N = 3, At = "Icewater" }, { Kind = "Catch", N = 1, At = "BlueHole" } },
		Reward = { Coins = 1600, XP = 1900 } },
	{ Id = "N_Odalys", Board = "Odalys", Title = "How She Rides", From = "Odalys, shipwright", Look = "Order", Req = { Level = 36 },
		Text = "I've never seen my own boats far south. Take one over the Sponge Fields, the Spore Banks and the Plain, and bring her back.",
		Goals = { { Kind = "Visit", At = "SpongeFields" }, { Kind = "Visit", At = "SporeBanks" }, { Kind = "Visit", At = "AbyssalPlain" } },
		Reward = { Coins = 2400, XP = 2600 } },
}

M.ById = {} :: { [string]: any }
M.ByBoard = {} :: { [string]: { any } }
M.BoardById = {} :: { [string]: any }
for _, b in M.Boards do
	M.BoardById[b.Id] = b
	M.ByBoard[b.Id] = {}
end
for _, q in M.Quests do
	M.ById[q.Id] = q
	table.insert(M.ByBoard[q.Board], q)
	-- a rod's quest line (EconomyConfig.Check): a trial at a board, or a townsperson's job
	local giver = M.BoardById[q.Board]
	Econ.QuestLines[q.Id] = giver.Npc and string.format("Do %s's job \"%s\"", giver.Name, q.Title) or ("Complete the trial \"" .. q.Title .. "\"")
end

-- ================================================================ text
local function placeName(at: string): string
	return Econ.PlaceName[at] or at
end
M.PlaceName = placeName

-- where a quest is taken and handed in, as words: "the Palm Cay board", or a townsperson's name
function M.Where(boardId: string): string
	local b = M.BoardById[boardId]
	return b.Npc and b.Name or ("the " .. b.Name .. " board")
end

-- one objective as a line ("Land 3 fish at night near Mosswood Isle"); q = its quest (a Deliver goal names who takes it)
function M.GoalText(g: any, q: any?): string
	if g.Kind == "Visit" then return "Reach " .. placeName(g.At) end
	if g.Kind == "Deliver" then
		local b = q and M.BoardById[q.Board]
		return string.format("Hand over %d %s %s", g.N, F.DisplayName(g.Sp), b and b.Npc and ("to " .. b.Name) or "at this board")
	end
	if g.Kind == "Cook" then
		local what = g.Recipe and Cook.RecipeById[g.Recipe].Name or (g.N == 1 and "dish" or "dishes")
		return string.format("Cook %d %s%s", g.N, what, g.Stars and string.format(" rated %d stars or more", g.Stars) or "")
	end
	local what
	if g.Sp then what = (g.N == 1 and "a " or g.N .. " ") .. F.DisplayName(g.Sp)
	elseif g.New then what = "a species you've never caught"
	else
		local kind = g.Tier and (g.Tier .. "-or-rarer ") or ""
		if g.Zone then
			for _, z in F.DepthZones do if z.Id == g.Zone then kind ..= z.Label .. " " end end
		end
		what = string.format("%d %sfish", g.N, kind)
		if g.N == 1 then what = "one " .. kind .. "fish" end
	end
	local s = "Land " .. what
	if g.Day then s ..= " by day" end
	if g.Night then s ..= " at night" end
	if g.Storm then s ..= " in rain or storm" end
	if g.At then s ..= (M.IslandRadius[g.At] and " near " or " in ") .. placeName(g.At) end
	return s
end

-- reward lines ("450 coins", "+500 XP", "5 Glow Grub")
function M.RewardLines(r: any): { string }
	if r.Rod then return { F.RodById[r.Rod].Name .. " rod" } end
	local out = { string.format("%d coins", r.Coins or 0), string.format("%d XP", r.XP or 0) }
	for id, n in r.Baits or {} do table.insert(out, string.format("%d %s", n, Gear.ById.Bait[id].Name)) end
	return out
end

-- the island waters a catch counts in: the island's discovery radius (EconomyConfig.Islands), a little wider
M.IslandRadius = {} :: { [string]: number }
for _, i in Econ.Islands do M.IslandRadius[i.Id] = i.Radius * 1.4 end

-- ================================================================ self-check
do
	local BIOMES = { UltraShallow = true, Shallow = true, MidShallow = true, Deep = true, MidDeep = true, UltraDeep = true, SuperUltraDeep = true }
	local ZONES = {}
	for _, z in F.DepthZones do ZONES[z.Id] = true end
	local seenBoard = {}
	for _, b in M.Boards do
		assert(not seenBoard[b.Id], "QuestConfig: board twice " .. b.Id)
		seenBoard[b.Id] = true
		assert(#M.ByBoard[b.Id] >= 1 and #M.ByBoard[b.Id] <= M.Slots, "QuestConfig: board needs 1.." .. M.Slots .. " notices: " .. b.Id)
	end
	local seen = {}
	for _, q in M.Quests do
		assert(not seen[q.Id], "QuestConfig: quest twice " .. q.Id)
		seen[q.Id] = true
		if q.Reward.Rod then assert(not q.Every and F.RodById[q.Reward.Rod].Trial and Econ.Rods[q.Reward.Rod].Price == 0, q.Id) end
		assert(M.BoardById[q.Board], "QuestConfig: unknown board " .. tostring(q.Board))
		assert(#q.Goals >= 1 and #q.Goals <= 3, "QuestConfig: 1-3 goals " .. q.Id)
		assert((q.Reward.Coins or 0) <= Econ.MaxPayout, "QuestConfig: pays over MaxPayout " .. q.Id)
		for id in q.Reward.Baits or {} do assert(Gear.ById.Bait[id], "QuestConfig: unknown bait " .. id) end
		for _, g in q.Goals do
			assert(g.Kind == "Catch" or g.Kind == "Deliver" or g.Kind == "Visit" or g.Kind == "Cook", "QuestConfig: goal kind " .. q.Id)
			if g.Recipe then assert(Cook.RecipeById[g.Recipe], "QuestConfig: unknown recipe " .. g.Recipe) end
			if g.Stars then assert(g.Stars >= 1 and g.Stars <= 5, "QuestConfig: stars 1-5 " .. q.Id) end
			if g.Kind ~= "Visit" then assert(type(g.N) == "number" and g.N >= 1, "QuestConfig: goal N " .. q.Id) end
			if g.Sp then assert(CFG.Species[g.Sp], "QuestConfig: unknown species " .. g.Sp) end
			if g.Kind == "Deliver" then assert(g.Sp, "QuestConfig: deliver needs Sp " .. q.Id) end
			if g.Tier then assert(Rarity.Info[g.Tier], "QuestConfig: unknown tier " .. g.Tier) end
			if g.Zone then assert(ZONES[g.Zone], "QuestConfig: unknown zone " .. g.Zone) end
			if g.At then assert(BIOMES[g.At] or M.IslandRadius[g.At] or Waters.ById[g.At], "QuestConfig: unknown place " .. g.At) end
			if g.Kind == "Visit" then assert(g.At, "QuestConfig: visit needs At " .. q.Id) end
		end
	end
	-- rod trials: the quest exists, is once-only, and every fish it names is landed by a rod sold before that rod
	for i, rod in F.Rods do
		local req = Econ.Rods[rod.Id] and Econ.Rods[rod.Id].Req
		if not (req and req.Quest) then continue end
		local q = M.ById[req.Quest]
		assert(q and not q.Every, "QuestConfig: " .. rod.Id .. "'s trial must be a once-only quest: " .. tostring(req.Quest))
		for _, g in q.Goals do
			if not g.Sp then continue end
			local spec, ok = CFG.Species[g.Sp], false
			for j = 1, i - 1 do
				local b = F.Rods[j]
				if not b.Admin and F.CanLand(b, g.Sp) and b.Stats.MaxDepth >= -(spec.Depth[2] + F.RiseTolerance) then ok = true end
			end
			assert(ok, "QuestConfig: no rod sold before " .. rod.Id .. " lands the " .. g.Sp .. " its trial asks for")
		end
	end
end

return M
