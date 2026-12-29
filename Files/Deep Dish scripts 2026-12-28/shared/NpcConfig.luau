--!strict
-- NpcConfig: who you can talk to and what they say (vault "NPCs & Dialogue"). 2026-12-04, the user: shop and normal
-- dialogues in the world (name and line over the NPC, numbered replies beside them), better-dressed shopkeepers, and a
-- few townsfolk who tell lore, just talk, or give a special job; "subtle, they shouldn't clutter islands".
--   Keepers[name]   the merchants EconomyServer builds (Hemi, Tavi, Pike, Odalys, Jory, Orrin): what they say before the shop opens
--   Npcs[i]         the townsfolk NpcServer builds: { Id, Label, Anchor ("Market" = World.FishMarket, else
--                   World.Islands.<Anchor>), Offset (studs from the anchor's pivot), Yaw (degrees: where the face looks,
--                   0 = -Z), Look (body colours), Pose (MerchantLife idle), Talk, Quest? (QuestConfig id, given in person) }
--   Talk            { Hello = { lines, one picked }, Greet? = { { If, Say } } (greetings for the night, the rain, the fish in
--                   your hand, meeting again), Topics = { choices with a Say; one asked is gone until the next talk },
--                   Shop? (the reply that opens the shop), Job? = { Offer, Active, Thanks, After, Why? = { Ask, Say } (a
--                   question about the offer) } (what they say around their Quest; keepers can have one too),
--                   Menu? = { choices put first in the main replies }, Branches? = { [name] = { Say, Choices } } }
--   (2026-12-10, dialogue v2) stages and conditions for any NPC, no code per NPC:
--     a choice  { Ask = text or fn(ctx), If? = fn(ctx) -> shown?, and one of: Go = a branch name or "Menu", Do = an action,
--                 Say = the answer right here { lines }, with its own Choices? (none -> back to the main replies) }
--     a branch  { Say = { lines } or fn(ctx) -> { lines }, Choices = { choices } }   (no choice shown -> a goodbye)
--     ctx       { Level, Coins, Night, Rain, Met (talks with them before this one, this session), Found(id) -> been there?, Npc, Fmt(n) -> "1,234", Quest(id) -> "Open"/"Locked"/"Active"/"Ready"/"Done"/nil,
--                 Held = the fish in your hand or nil: { Id, Name ("Shiny Golden Tuna"), Mut (its mutation's name, not
--                 Shiny, or nil), Value (coins it sells for), Price (Orrin's fee) },
--                 Last = Orrin's last weighing in this talk or nil: { Kg ("4.21 kg"), Value, Up, Down, Mut (its mutation
--                 now, or nil), Lost (the mutation it lost, or nil), Shiny (it just became Shiny) } }
--     actions   M.Actions (Dialogue.client runs them): Window = the keeper's own window (shop, boatyard),
--               AppraiseHeld = Orrin weighs the fish in your hand at once, in the talk, then his branch "Appraised", Close
--     (the replies on screen are built anew when the fish in your hand changes, so If / Ask always read the fish you hold)
-- Text rules (vault "Lore - The Deep Dish" §10): short sailor's lines; Wenna only as "W.K."; the Bridgewrights only as
-- their mark; the thing at the bottom never named.
local M = {}

M.Range = 15        -- studs: walking further than this from the one you talk to ends the talk
M.TypeSpeed = 48    -- characters a second as a line types on
M.Bye = { "Nevermind.", "See you around.", "I'll be going." }   -- the last reply, one picked per talk

M.Actions = { Window = true, AppraiseHeld = true, Close = true }

local rgb = Color3.fromRGB

-- Orrin's ask for the fish in your hand (Fisch's "Can you appraise this fish? [450C$]"), and after a weighing, "Again?"
local function askAppraise(c: any): string return "Can you appraise this fish? [" .. c.Fmt(c.Held.Price) .. " coins]" end
local function askAgain(c: any): string return "Again? [" .. c.Fmt(c.Held.Price) .. " coins]" end
-- the fish in your hand goes straight on the scale; a mutated one gets a warning first, too few coins a no; `...` = more
-- choices after these (2026-12-10; in the talk itself since 2026-12-11)
local function appraiseChoices(ask: (any) -> string, ...: any): { any }
	return {
		{ If = function(c) return c.Held ~= nil and c.Coins >= c.Held.Price and not c.Held.Mut end, Ask = ask, Do = "AppraiseHeld" },
		{ If = function(c) return c.Held ~= nil and c.Coins >= c.Held.Price and c.Held.Mut ~= nil end, Ask = ask, Go = "Mutated" },
		{ If = function(c) return c.Held ~= nil and c.Coins < c.Held.Price end, Ask = ask, Go = "Broke" },
		...
	}
end

-- (2026-12-28) what a greeting or a topic can hang on
local function night(c: any): boolean return c.Night end
local function rain(c: any): boolean return c.Rain end
local function again(c: any): boolean return c.Met > 0 end
local function found(id: string): (any) -> boolean return function(c) return c.Found(id) end end
local function holding(c: any): boolean return c.Held ~= nil end
local function a(name: string): string return (name:match("^[AEIO]") and "An " or "A ") .. name end

M.Keepers = {
	Hemi = { Quest = "N_Hemi", Talk = {
		Hello = { "Sell it or cook it, just don't waste it. Waste brings things up from the bottom.",
			"Fresh off the boat? Let's see what the Lagoon gave you." },
		Greet = {
			{ If = again, Say = "You again. Good. I was starting to talk to the ice." },
			{ If = night, Say = "Late one. I was about to scrub the counter. Come on, then." },
			{ If = rain, Say = "You're dripping on my deck. Never mind. Fish don't care, so nor do I." },
		},
		-- a fish in your hand: he prices it (2026-12-10)
		Menu = { { If = holding, Ask = "What's this one worth?", Go = "Worth" } },
		Branches = {
			Worth = { Say = function(c)
				if not c.Held then return { "Which one? You've put it away." } end
				return { a(c.Held.Name) .. "? " .. c.Fmt(c.Held.Value) .. " coins at my counter, fair and square.",
					c.Held.Mut and "That colour's worth the trip. Keep it clear of Orrin's scale, mind." or "Or cook it on your pier. A good fish feeds a full room." }
			end, Choices = { { Ask = "Show me your wares.", Do = "Window" }, { Ask = "I'll hold on to it.", Go = "Menu" } } },
		},
		Shop = "Show me your wares.",
		Topics = {
			{ Ask = "What comes up from the bottom?", Say = { "Ask the old net-mender. She's the one who made the rule.",
				"All I know is the water by the dock goes very still on nights we waste fish." }, Choices = {
				{ Ask = "Still how?", Say = { "You know when a room stops talking because you walked in? Like that. But wet." } },
				{ Ask = "You believe that?", Say = { "I believe in a clean counter.", "...And I take the bones home with me. Every night. So, yes." } },
			} },
			{ Ask = "Where should I fish next?", Say = { "The Coral Reef, just north of the piers. Lionfish, if you can stand the spines.",
				"Then past the kelp line and out to the islands. Every one keeps fish the others don't." }, Choices = {
				{ If = found("CoralReef"), Ask = "I've been to the reef.", Say = { "Have you? Then you've seen it at noon, when the whole floor lights up.",
					"Try the islands. Greywacke has kelp, and Pike, who's better company than he sounds." } },
				{ Ask = "Any trick to the reef?", Say = { "Don't drag your hook. The coral keeps what it grabs. I've lost more lead there than fish." } },
			} },
			{ Ask = "How's trade?", Say = { "Slow, then all at once. Same as fishing." }, Choices = {
				{ Ask = "What sells best?", Say = { "Whatever I haven't got. Yesterday that was grouper. Tomorrow, who knows.", "Bring me something odd and I'll make room." } },
				{ Ask = "Ever fish yourself?", Say = { "Every day until my back went. Now I stand here and hear about everyone else's.",
					"It's not so bad. The fish get bigger when they're told over a counter." } },
			} },
		},
		Job = {
			Offer = "Folk keep asking for reef fish and I can't leave the counter. Go and see what's biting there for me?",
			Why = { Ask = "Why not send the others?", Say = { "They come back with stories. You look like you come back with fish." } },
			Active = "Three from the Coral Reef, and one Butterflyfish. North of the piers, where the water turns bright.",
			Thanks = "So they're back on the reef. I'll tell the kitchen. Here, that's yours.",
			After = "Sold out of reef fish by noon, thanks to you.",
		} } },
	Tavi = { Talk = {
		Hello = { "Pay's fair. Mind the bones: don't toss them in after dark.", "Shoes full of sand? Means you're doing it right." },
		Greet = {
			{ If = again, Say = "Back already? The fish must like you." },
			{ If = night, Say = "Dark's down. Bones in the bucket, please. Not the sea." },
			{ If = holding, Say = function(c) return a(c.Held.Name) .. ". Is that for me, or are you showing off?" end },
		},
		Shop = "I've got fish to sell.",
		Topics = {
			{ Ask = "Why not after dark?", Say = { "Because something listens after dark. That's all anyone will tell you.",
				"Toss them in daylight. Better yet, cook them." }, Choices = {
				{ Ask = "Have you heard it?", Say = { "I heard nothing, once. No waves, no wind, no gulls. Went on for a whole minute.",
					"I'd sooner have heard something." } },
				{ Ask = "And if I forget?", Say = { "Then you'll be the first to find out, and I'd like you not to tell me." } },
			} },
			{ Ask = "What's that old mast?", Say = { "The Brinewife's. First ship ever through the storm wall.",
				"Her crew built the Harbour out of what was left of her." }, Choices = {
				{ Ask = "Nobody took the mast?", Say = { "They tried. Saw wouldn't bite. So they said it was out of respect." } },
				{ Ask = "Who'd know more?", Say = { "Corwin, on the beach with the glass. Ask about the ship and he'll even look at you." } },
			} },
			{ Ask = "What should I bring you?", Say = { "Grouper. They sit on the Brinewife Bank, all round this cay, and nowhere else.",
				"Go north for the big ones. That's the Whale Road. I don't buy whales by the pound." }, Choices = {
				{ Ask = "How do I land a grouper?", Say = { "Get the hook near the bottom and wait. They're lazy, so you be lazier.",
					"When it runs, let it. It'll get bored before you do." } },
				{ Ask = "You eat them yourself?", Say = { "Never. Look one in the face some time. My uncle to the life." } },
			} },
		} } },
	Pike = { Quest = "N_Pike", Talk = {
		Hello = { "The lamp up there? Been burning since before my granddad. Don't ask who trims the wick.", "If you're buying, wrong stall. If you're selling, sit down." },
		Greet = {
			{ If = again, Say = "Hm. You." },
			{ If = rain, Say = "Good weather, this. Keeps the talkers indoors." },
			{ If = night, Say = "See how the lamp doesn't flicker? Forty years I've waited for it to flicker." },
		},
		Shop = "I've got fish to sell.",
		Topics = {
			{ Ask = "Who trims the wick?", Say = { "Told you not to ask.", "...Nobody. Nobody ever has." }, Choices = {
				{ Ask = "Has anyone looked?", Say = { "Granddad went up once with a can of oil, to be helpful.",
					"Came back down with a full can. Never said a word about it. He was a talker, too." } },
				{ Ask = "Doesn't that bother you?", Say = { "It's a light. It's on. There's worse things to live under." } },
			} },
			{ Ask = "You always this cheerful?", Say = { "This is my good side. The other one faces the wind." }, Choices = {
				{ Ask = "I like you, Pike.", Say = { "...Your price is still the same.", "But mind the third step down. It's loose. I don't tell everyone." } },
				{ Ask = "I'll leave you to it.", Say = { "No, no. Stay if you want. Just don't narrate." } },
			} },
			{ If = found("KelpForest"), Ask = "That's a lot of kelp out there.", Say = { "It wasn't always. When I was small you could see the bottom.",
				"Now it reaches for the boats. Fish love it. I row round." } },
		},
		Job = {
			Offer = "The kelp's thick this year. I want to know what's living in it before I put my boat through. Fish it for me.",
			Why = { Ask = "What are you worried about?", Say = { "I put my hand on a weed once and it swam off. I'd like some warning next time." } },
			Active = "Four out of the Kelp Forest, and one of those striped puffers. All round the island. You can't miss it.",
			Thanks = "So it's just fish. Hm. Good. Don't tell anyone I asked.",
			After = "Took the boat through the kelp. Only screamed once.",
		} } },
	Odalys = { Quest = "N_Odalys", Talk = {
		Hello = { "I build hulls for the storm. Nobody's built one that comes back from the wall.", "Knock on that plank. Hear it? That's a good plank." },
		Greet = {
			{ If = again, Say = "Still afloat, then. I like a customer who comes back." },
			{ If = rain, Say = "Listen to it on the hulls. That's how you find a leak. Free of charge." },
			{ If = night, Say = "I do my best work at night. Nobody asks me questions. Go on, ask." },
		},
		Shop = "I'd like to see the boats.",
		Topics = {
			{ Ask = "Has anyone tried?", Say = { "Every few years somebody does. I sell them the boat.", "I don't sell them a second one." }, Choices = {
				{ Ask = "Did any come back?", Say = { "One mast. No ship, just the mast, standing up in the water like it was still sailing.",
					"There's a rod cut from it. Ysolde decides who gets one." } },
				{ Ask = "And you still sell them?", Say = { "If I don't, they go in something worse. At least mine float for the first part." } },
			} },
			{ Ask = "How far south can I go?", Say = { "Past the Light Wells and the Sponge Fields the floor drops away. That's the Abyssal Plain.",
				"The hull will get you there. Whether your line reaches is your problem." }, Choices = {
				{ Ask = "What are the Light Wells?", Say = { "Patches where the glow comes up in columns. Pretty. You can read by it.",
					"Eels like it too, so read quickly." } },
				{ If = found("AbyssalPlain"), Ask = "I've been over the Plain.", Say = { "And? Did she creak? Mine shouldn't creak.",
					"...You went quiet out there, didn't you. Everyone does." } },
			} },
			{ Ask = "How did you learn to build?", Say = { "Took wrecks apart. You learn more from the ones that sank." }, Choices = {
				{ Ask = "What do they teach you?", Say = { "That it's never the big wave. It's the small nail somebody was too tired to check." } },
				{ Ask = "Any favourite?", Say = { "There's a hulk down there scorched from the inside. No fire does that to wet oak.",
					"I've drawn her a hundred times. Still can't make her sink the right way." } },
			} },
		},
		Job = {
			Offer = "I've never seen my own boats far south. Take one over the Sponge Fields, the Spore Banks and the Plain. Tell me how she rides.",
			Why = { Ask = "Why not go yourself?", Say = { "Because I know exactly what's holding them together." } },
			Active = "Sponge Fields, Spore Banks, Abyssal Plain. Bring her back in one piece. You too, ideally.",
			Thanks = "Not a seam out of place. Sit down, you're grey. This is for you.",
			After = "I sleep better knowing they hold out there. Don't let it go to your head.",
		} } },
	-- (2026-12-10) the appraiser at his kiosk by the fish market: re-weighs the fish in your hand for coins, in the talk
	-- (2026-12-11, the user: only "Can you appraise this fish?", appraised at once, then "Again?"; the Appraiser window
	-- and its "Appraise a fish." reply are gone from the talk)
	Orrin = { Talk = {
		Hello = { "Every fish lies about its weight. I'm the one who checks.", "Put it on the scale. The scale doesn't care what you hoped." },
		Greet = {
			{ If = again, Say = "Back to argue with the scale? It never loses." },
			{ If = night, Say = "Fish weigh the same at night. People ask. I checked." },
		},
		Weighing = "On the scale it goes...",
		Menu = appraiseChoices(askAppraise,
			{ If = function(c) return c.Held == nil end, Ask = "Can you appraise this fish?", Go = "NoFish" }),
		Branches = {
			NoFish = { Say = { "Which one? Take it in your hand, where I can see it." },
				Choices = appraiseChoices(askAppraise, { Ask = "Never mind.", Go = "Menu" }) },
			-- what came off the scale (ctx Last), then the same ask again on the fish as it is now
			Appraised = { Say = function(c)
				local r = c.Last
				local head = r.Shiny and "Shiny! The light got into it, and it stays."
					or r.Mut and (r.Mut .. "! The scale found colour.")
					or r.Up and "Heavier than you hoped."
					or r.Down and "Lighter. The scale doesn't care what you hoped."
					or "Same as it came in."
				return { head .. " " .. r.Kg .. ", worth " .. c.Fmt(r.Value) .. " coins."
					.. (r.Lost and (" The " .. r.Lost .. " didn't survive it.") or "") }
			end, Choices = appraiseChoices(askAgain, { Ask = "That'll do.", Do = "Close" }) },
			Mutated = { Say = function(c)
				return { a(c.Held.Name) .. "? That " .. c.Held.Mut .. " rarely survives the scale.", "I weigh it again, colour and all. Still want it?" }
			end, Choices = {
				{ If = function(c) return c.Held ~= nil and c.Held.Mut ~= nil end,
					Ask = function(c) return "Weigh it anyway. [" .. c.Fmt(c.Held.Price) .. " coins]" end, Do = "AppraiseHeld" },
				{ Ask = "No. I'll keep it as it is.", Go = "Menu" },
			} },
			Worth = { Say = function(c)
				if not c.Held then return { "Which one? You've put it away." } end
				return { a(c.Held.Name) .. "? " .. c.Fmt(c.Held.Value) .. " coins, as it lies there.",
					c.Held.Mut and "Most of that is the " .. c.Held.Mut .. ". I'd leave it off the scale." or "The scale might say more. It might say less." }
			end, Choices = appraiseChoices(askAppraise, { Ask = "Good to know.", Go = "Menu" }) },
			Broke = { Say = function(c)
				return { "Weighing that one costs " .. c.Fmt(c.Held.Price) .. " coins. Your purse says " .. c.Fmt(c.Coins) .. "." }
			end, Choices = { { Ask = "I'll come back.", Go = "Menu" } } },
		},
		Topics = {
			{ If = holding, Ask = "How much is this fish worth?", Go = "Worth" },
			{ Ask = "How does appraising work?", Say = { "I weigh it again against the day you caught it. It may come off the scale bigger. Or smaller.",
				"Then I look for colour. Most days I find none. Some days I find something you'll want to keep." }, Choices = {
				{ Ask = "Couldn't you just be wrong?", Say = { "I've been wrong twice. Both times the fish was lying." } },
				{ Ask = "Who made the scale?", Say = { "It came up in a net. Brass, not a spot on it. There's a little mark underneath, three rings.",
					"I don't look at the mark. I look at the needle." } },
			} },
			{ Ask = "What's a Shiny?", Say = { "A fish the light got into and never left. Once I've written Shiny in the ledger, it stays written.",
				"Appraise it a hundred times. It stays Shiny." }, Choices = {
				{ Ask = "What light?", Say = { "You've seen it. Look over the side at night, out past the slope. That one." } },
				{ Ask = "Do you own any?", Say = { "One. A sardine. Worth nothing. It's not for sale." } },
			} },
		} } },
	-- the start area's boat seller, on the FarHut islet's jetty (far_hut_gen.py, 2026-12-08)
	Jory = { Quest = "N_Jory", Talk = {
		Hello = { "First boat? Half the lagoon bought theirs off this jetty.", "Swam all the way out here? You've earned a hull." },
		Greet = {
			{ If = again, Say = "There you are! I told the gull you'd be back. It owes me a fish." },
			{ If = rain, Say = "Lovely day for it! No? Well, the boats don't mind." },
			{ If = night, Say = "Can't sleep either? It's the ropes. They creak in tune if you wait." },
		},
		Shop = "Show me the boats.",
		Topics = {
			{ Ask = "Why sell boats out here?", Say = { "Close enough to the piers that new sailors find me.", "Far enough that they have to swim for it first. Builds character." }, Choices = {
				{ Ask = "Doesn't it get lonely?", Say = { "I've got the gull. And the hut, which talks when it's windy.", "And you, now and then. It's plenty." } },
				{ Ask = "Does it work?", Say = { "Everyone arrives wet and tired and very sure they want a boat. So, yes." } },
			} },
			{ Ask = "Who builds them?", Say = { "Odalys on Greywacke. I just row them over.", "Mostly upright." }, Choices = {
				{ Ask = "Mostly?", Say = { "One went for a swim. We don't talk about it. It's the one on the left." } },
				{ Ask = "What's she like?", Say = { "Taps every plank like she's knocking to be let in. Never sold a bad one, though." } },
			} },
			{ Ask = "Where would you take her first?", Say = { "South-east, over the Fan Gardens. Purple all the way down, and old ruins in the middle.",
				"Bring a long line. The good ones stay on the bottom." }, Choices = {
				{ Ask = "Ruins? Whose?", Say = { "Nobody's. Older than us. They say the Greywacke mark is on one of the stones.",
					"I waved at them once. Felt polite." } },
				{ If = found("FanGardens"), Ask = "I've seen them.", Say = { "Aren't they something? I stopped rowing the first time. Just drifted.", "Lost an oar. Worth it." } },
			} },
		},
		Job = {
			Offer = "I sell all these boats and I never get further than Greywacke. Go and see the Fan Gardens for me? And the Light Wells?",
			Why = { Ask = "Why don't you go?", Say = { "Who'd mind the jetty? The gull's hopeless with money." } },
			Active = "Three fish from the Fan Gardens, and a look at the Light Wells. Remember what colour they were!",
			Thanks = "Green? I always pictured them gold. Green's better. Here, you've earned this twice.",
			After = "I've been telling everyone about the Light Wells. I say I know someone.",
		} } },
}

-- Placed 2026-12-04 by ray + overlap checks in Studio (flat, no collider within a 3x5x3 box): on the ground beside a
-- path or landing, where that person would be, one per island, never on a path, a stair or a door.
--   Corwin: Palm Cay beach between the two piers, looking out to sea   Ysolde: beside the Greywacke lighthouse door
--   Fenn: Mosswood landing, at the foot of the stone stairs             Mott: by the red caps on the Sporehold plank islet
--   Halla: Frostholm plaza, by the lamp right of the tunnel steps
M.Npcs = {
	-- Nessa (2026-12-11, the user: "move Nessa onto the bench"): on the east half of the bench by the market's south stairs
	-- (collider top 4.25, so Sit puts her on the seat), facing into the hall; the west half stays free beside the lobster trap
	{ Id = "Nessa", Label = "Net-mender", Anchor = "Market", Offset = Vector3.new(-7.2, 0, -12.2), Yaw = 180, Pose = "Sit",
		Look = { Skin = rgb(214, 170, 140), Shirt = rgb(96, 70, 92), Pants = rgb(58, 52, 60), Arms = rgb(214, 170, 140) },
		Quest = "N_Nessa",
		Talk = {
			Hello = { "Mind your feet, dear. That net's older than you are.", "Sit, if your knees still bend." },
			Greet = {
				{ If = again, Say = "Back again? Good. You can hold this end." },
				{ If = night, Say = "Shh. Hear the water? No. Exactly." },
				{ If = rain, Say = "My hands told me about this rain yesterday. Nobody listens to hands." },
				{ If = holding, Say = function(c) return a(c.Held.Name) .. ". Went through somebody's net, that did. Look at its side." end },
			},
			Topics = {
				{ Ask = "Why no bones in the water after dark?", Say = { "Because the water by the dock goes still when we cook.",
					"Still like a dog with its ears up. I made the rule. Everyone keeps it." }, Choices = {
					{ Ask = "What made you make it?", Say = { "One night I threw in a whole bucket. Lazy. I was young.",
						"In the morning the bones were back on the dock. Clean. In a row." } },
					{ Ask = "What if someone breaks it?", Say = { "Then I tell them about the bucket, dear, and they don't do it twice." } },
				} },
				{ Ask = "How long have you been here?", Say = { "Long enough to mend every net in the Harbour twice.",
					"The storm let me through when I was younger than you. It hasn't let me out." }, Choices = {
					{ Ask = "Would you leave if it did?", Say = { "I used to keep a bag packed. Then I needed the bag for floats.", "So there's your answer." } },
					{ Ask = "Do you miss anyone?", Say = { "A brother. He'd be old now. He never could tie a bowline.",
						"I tie one for him now and then. That's this one, here." } },
				} },
				{ Ask = "Can you teach me a knot?", Say = { "Over, under, and back the way you came. Then pull like you mean it." }, Choices = {
					{ Ask = "Like this?", Say = { "No, dear.", "...No. But I've seen worse hold a boat." } },
					{ Ask = "Maybe another day.", Say = { "The rope's not going anywhere. That's rather the point of it." } },
				} },
			},
			Job = {
				Offer = "My fingers still tie a knot, but they can't haul. Land six fish in the Lagoon so I know these nets hold.",
				Why = { Ask = "Aren't these good enough?", Say = { "They look good. So did my first husband. Go and test them." } },
				Active = "Six from the Lagoon, dear. The nets won't test themselves.",
				Thanks = "Not one knot slipped. Here, for your trouble, and some shrimp for your hook.",
				After = "The nets hold. So do you, it seems.",
			},
		} },
	{ Id = "Nori", Label = "Shore cook", Anchor = "PalmCay", Offset = Vector3.new(160, 0, 15), Yaw = 250, Pose = "Stand",
		Look = { Skin = rgb(180, 122, 85), Shirt = rgb(46, 105, 97), Pants = rgb(62, 51, 42) },
		Quest = "N_FirstTide",
		Talk = {
			Hello = { "You made it! The otter said to look out for a chef in a very small boat.", "Taste this. No? More for me, then." },
			Greet = {
				{ If = again, Say = "There's my chef! Have you eaten? Properly, I mean." },
				{ If = rain, Say = "Rain in the pot again. I'm calling it soup." },
				{ If = holding, Say = function(c) return "Ooh, " .. a(c.Held.Name):lower() .. ". Butter, low heat, and leave it alone. That's the secret." end },
			},
			Topics = {
				{ Ask = "What's good here?", Say = { "The catch changes with the tide. Cast just beyond the pilings." }, Choices = {
					{ Ask = "And to cook?", Say = { "Snapper forgives you everything. Start there.", "Grouper doesn't. Look away and it's a boot." } },
					{ Ask = "What do you make for yourself?", Say = { "Toast. Don't tell anyone." } },
				} },
				{ Ask = "Why cook out on a beach?", Say = { "Nobody complains about sand in the food if they're already sitting in it." }, Choices = {
					{ Ask = "Who do you cook for?", Say = { "Corwin, mostly. He never leaves that spot, so somebody has to.",
						"He says thank you to the bowl. He means me." } },
					{ Ask = "Ever want your own place?", Say = { "One day. You go first, make all the mistakes, and I'll come and take notes." } },
				} },
			},
			Job = {
				Offer = "Wenna once fed a whole crew from this shore. Catch a fish here and take it home. Fry it with tomato and finish with parsley.",
				Active = "One fish off Palm Cay, one plate of Pan-Fried Fish at the pass. Save me a bite!",
				Thanks = "Smells just like the old galley. Take this for your pantry. Ask Corwin what happened to Wenna's ship.",
				After = "Corwin still keeps watch by the wreck. He remembers the Brinewife.",
			},
		} },
	{ Id = "Corwin", Label = "Wreck watch", Anchor = "PalmCay", Offset = Vector3.new(160, 0, 27), Yaw = 250, Pose = "Spyglass",
		Look = { Skin = rgb(150, 104, 76), Shirt = rgb(58, 74, 96), Pants = rgb(82, 70, 56) },
		Quest = "N_Corwin",
		Talk = {
			Hello = { "Easy there. I watch the wall, not the visitors.", "Storm's quiet today. Doesn't mean it isn't watching." },
			Greet = {
				{ If = again, Say = "I heard you coming. You walk like someone with a full bag." },
				{ If = night, Say = "Can't see the wall at night. You can hear where it is, though." },
				{ If = rain, Say = "Lens is wet. If you see a sail, shout." },
			},
			Topics = {
				{ Ask = "What are you watching for?", Say = { "Boats. Every few years the wall lets one through.", "Last time it was you." }, Choices = {
					{ Ask = "You saw me arrive?", Say = { "Small light, going up and down. I counted the seconds between. It kept coming back up.",
						"I don't usually stand up for a boat. I stood up for that one." } },
					{ Ask = "Why does it let them in?", Say = { "I've filled nine books with dates and wind. There's no pattern.",
						"Or there is, and I'm not the one it's for." } },
				} },
				{ Ask = "Tell me about the Brinewife.", Say = { "First ship through the storm. She struck right here and her mast still stands.",
					"Somebody carved into it: 'we made it, W.K.' The cook's initials, they say. She wrote everything down." }, Choices = {
					{ Ask = "What happened to the cook?", Say = { "Took a lantern and a small boat, and rowed out over the deep part. That's the story.",
						"Some nights I look that way instead of at the wall. Just for a minute." } },
					{ Ask = "What did she write?", Say = { "Recipes. Can you believe it? First people ever to live through that, and she wrote down lunch.",
						"I think about that a lot, actually." } },
				} },
				{ Ask = "Seen any whales?", Say = { "North of the cay. We call it the Whale Road.",
					"Humpbacks, mostly. After dark there's one you can see through. I don't log that one." }, Choices = {
					{ Ask = "Why not?", Say = { "Because then I'd have to write what it was." } },
					{ If = found("WhaleRoad"), Ask = "I've been out there.", Say = { "Did you lift your oars? You should. Let them go by.",
						"One looked at me once. Big slow eye. I felt very well behaved afterwards." } },
				} },
			},
			Job = {
				Offer = "My log's got a hole in it. I can see the Whale Road from here, but I can't see into it. Would you go?",
				Why = { Ask = "What goes in the log?", Say = { "What's there, and when. That's all a log is. You'd be surprised how few people can do it." } },
				Active = "Over the Brinewife Bank, up to the Whale Road, and land three fish while you're there. I'll be here. I'm always here.",
				Thanks = "Slower. Three, you said. And the wind? ...Good. That's a proper entry. This is yours.",
				After = "You're in the log, you know. Page and everything.",
			},
		} },
	{ Id = "Ysolde", Label = "Lamp keeper", Anchor = "Greywacke", Offset = Vector3.new(64, 0, 88), Yaw = 110, Pose = "Lantern",
		Look = { Skin = rgb(232, 196, 160), Shirt = rgb(70, 78, 70), Pants = rgb(50, 46, 42) },
		Quest = "N_Squall",
		Talk = {
			Hello = { "The Light doesn't need me. I keep it anyway.", "Mind the steps. They were cut for longer legs than ours." },
			Greet = {
				{ If = again, Say = "I saw your boat round the point. I put the kettle on, then I drank it. Sorry." },
				{ If = night, Say = "This is the hour it earns its keep. Look how far it reaches." },
				{ If = rain, Say = "Rain's good for the kelp. Come under the lamp, you'll dry faster than you'd think." },
			},
			Topics = {
				{ Ask = "Who lit the lamp?", Say = { "Nobody. It was burning when the first boats came.",
					"There's a mark over the door. Three rings round a dot. Make of it what you will." }, Choices = {
					{ Ask = "What do you make of it?", Say = { "On a good day, a target. On a bad day, an eye.", "Today? Ripples. Something small, dropped into something big." } },
					{ Ask = "Then what does a keeper do?", Say = { "I clean the glass. I wind a clock that isn't connected to anything.",
						"And I'm here, in case it ever goes out. Somebody ought to be here for that." } },
				} },
				{ Ask = "What lives under the Light?", Say = { "Kelp, all the way round. Cuttlefish and banded puffers hide in it.",
					"Watch for a leaf that swims. You'll take it for weed until it looks back at you." }, Choices = {
					{ Ask = "Have you caught one?", Say = { "Once. I held it in a bucket and it went on pretending to be a leaf.",
						"I respected that. I put it back." } },
					{ Ask = "Do you fish much?", Say = { "From the rocks, in bad weather. It's quieter company than Pike." } },
				} },
			},
			Job = {
				Offer = "The Squall was cut from a mast that came back from the wall. It goes only to someone who fishes my water when the weather turns, and after dark.",
				Why = { Ask = "Why the bad weather?", Say = { "Because that's when it's worth holding. In sunshine it's only a stick." } },
				Active = "Rain or dark, the fish rise under the Light. Go on.",
				Thanks = "You stayed out. Good. Tell the tackle stall I sent you: the Squall is yours to buy.",
				After = "The Light's still burning. It always is.",
			},
		} },
	{ Id = "Fenn", Label = "Forager", Anchor = "Mosswood", Offset = Vector3.new(153, 0, 21), Yaw = 250, Pose = "Sit",
		Look = { Skin = rgb(176, 128, 92), Shirt = rgb(84, 98, 58), Pants = rgb(92, 72, 50) },
		Quest = "N_Fenn",
		Talk = {
			Hello = { "Shh. Hear that? The trees are still growing toward the light.", "Moss, mushrooms, the odd crab. The forest feeds you if you ask nicely." },
			Greet = {
				{ If = again, Say = "Oh, it's you. The birds didn't even stop. They must know you." },
				{ If = night, Say = "Don't mind the glow between the roots. It's only mushrooms. I think." },
				{ If = rain, Say = "Smell that? Wet moss. Tomorrow there'll be food everywhere." },
			},
			Topics = {
				{ Ask = "Growing toward what light?", Say = { "Not the sun. Down there.",
					"Half this forest drowned when the Dish filled. The drowned half still leans toward the bottom." }, Choices = {
					{ Ask = "Drowned trees still grow?", Say = { "About a finger a year. I tie ribbons on. The ribbons go down, not up." } },
					{ Ask = "Doesn't that scare you?", Say = { "A bit. But they're very patient about it, and it's hard to be scared of something patient.", "...Now I've said it out loud, it's worse." } },
				} },
				{ Ask = "What swims in the drowned half?", Say = { "Lionfish, down between the trunks. Snapper wherever there's shade.",
					"The old wardens spoke of a lionfish lit from inside. I've seen it once. Once was plenty." }, Choices = {
					{ Ask = "What was it like?", Say = { "Like someone carrying a candle through a house. Room to room. Not in a hurry.", "I sat very still until it was gone." } },
					{ If = found("DrownedForest"), Ask = "I've fished between the trunks.", Say = { "Then you've snagged on a branch and thought it was a fish. Everybody does.",
						"Some of them do pull back, though." } },
				} },
				{ Ask = "What's in the basket?", Say = { "Lunch. Probably." }, Choices = {
					{ Ask = "Probably?", Say = { "The brown ones are lovely. The other brown ones, you see your grandmother for an hour.", "She was nice about it." } },
					{ Ask = "Can I try one?", Say = { "Not off me, you can't. Halla still won't look me in the eye." } },
				} },
			},
			Job = {
				Offer = "I know every tree on this island and none of the ones under it. Would you fish down there for me? By night, too?",
				Why = { Ask = "What does night change?", Say = { "Up here, everything. I'd like to know if it's the same for them." } },
				Active = "Three from the Drowned Forest, and two more after dark. Go gently. They were here first.",
				Thanks = "So they do come out at night. Same as up here. I like that. Here, take this.",
				After = "I told the trees what you found. Don't laugh. They're half of it.",
			},
		} },
	{ Id = "Mott", Label = "Spore-tender", Anchor = "Sporehold", Offset = Vector3.new(-133, 0, 21), Yaw = 215, Pose = "Crouch",
		Look = { Skin = rgb(196, 160, 132), Shirt = rgb(90, 62, 96), Pants = rgb(60, 50, 64) },
		Quest = "N_Mott",
		Talk = {
			Hello = { "Careful. The caps bruise if you breathe on them.", "They're bigger every year. So am I, apparently." },
			Greet = {
				{ If = again, Say = "That cap turned when you landed. It's never done that for me." },
				{ If = night, Say = "Oh, good timing. They open at night. Whisper, though." },
				{ If = rain, Say = "Don't shelter under that one. It's shy." },
			},
			Topics = {
				{ Ask = "What do the caps eat?", Say = { "Star-dust. It drifts up out of the Glow Abyss.",
					"Fall asleep down here and you'll dream in colours you don't have names for." }, Choices = {
					{ Ask = "What do you dream about?", Say = { "A kitchen. Big one, warm. Somebody's cooking with their back to me.", "I always wake up before they turn round. Hungry." } },
					{ Ask = "Is the dust safe?", Say = { "I've breathed it for years and I'm perfectly...", "What was the question?" } },
				} },
				{ Ask = "What bites off the Spore Banks?", Say = { "Little bright ones by the shore. Go off the edge at night and they've got stars on them.",
					"There's an angler down there whose lamp shows you things. Don't follow it." }, Choices = {
					{ Ask = "What did it show you?", Say = { "My own front door. Open.", "I haven't got a front door." } },
					{ Ask = "Stars on them? Really?", Say = { "I matched one to the sky once. It was out by a little. As if it knew an older one." } },
				} },
				{ Ask = "Do they have names?", Say = { "The caps? Of course. That's Agnes." }, Choices = {
					{ Ask = "Hello, Agnes.", Say = { "She likes you. She's not usually this red." } },
					{ Ask = "And the small one?", Say = { "Too soon to say. You name them early and you only get attached." } },
				} },
			},
			Job = {
				Offer = "The caps grow fat when the deep fish rise at night. Fish the dark of the Ultra Deep and land three for me.",
				Why = { Ask = "How does that feed them?", Say = { "You stir things up down there. Dust rises. They're not fussy how." } },
				Active = "Three from the dark of the Ultra Deep. The caps are hungry.",
				Thanks = "Listen to them hum. Take this, and paste for your hook.",
				After = "The caps remember you. That's a compliment.",
			},
		} },
	{ Id = "Halla", Label = "Ice-cutter", Anchor = "Frostholm", Offset = Vector3.new(99, 0, -19), Yaw = 250, Pose = "Shoulder",
		Look = { Skin = rgb(238, 206, 182), Shirt = rgb(120, 52, 44), Pants = rgb(62, 58, 66) },
		Quest = "N_Halla",
		Talk = {
			Hello = { "Cold keeps. Fish, meat, secrets. Everything keeps up here.", "Don't lick the ice. I mean it." },
			Greet = {
				{ If = again, Say = "Still got all your fingers? Show me. Good." },
				{ If = night, Say = "Mountain groans at night. It's only the ice settling. Mostly." },
				{ If = holding, Say = function(c) return a(c.Held.Name) .. "? Give it an hour up here and you could knock nails in with it." end },
			},
			Topics = {
				{ Ask = "Who carved the note at the cave?", Say = { "'Cold keeps. W.K.' Same hand as on the Brinewife's mast.",
					"Whoever it was stored something deep in this mountain. We cut around it." }, Choices = {
					{ Ask = "You've never looked?", Say = { "My mother told me: if someone climbs all this way to put a thing down, leave it down.", "I've walked up to it, though. Smells of pepper." } },
					{ Ask = "Cut around what, exactly?", Say = { "A patch of ice that won't take a pick. Warm to the hand. Don't go telling people." } },
				} },
				{ Ask = "Is anything biting?", Say = { "Mackerel and cuttlefish, here in the Icewater. It's shallower than it looks.",
					"South of us the floor just goes. That's the Blue Hole. Crystal fish, if your line's long enough." }, Choices = {
					{ Ask = "How deep is it?", Say = { "We lowered a rope once. Ran out of rope. Tied on more rope.", "Then we ran out of people who wanted to hold it." } },
					{ If = found("BlueHole"), Ask = "I've looked down it.", Say = { "And it looked straight back up. I know. Have something hot." } },
				} },
				{ Ask = "Why cut ice for a living?", Say = { "Every fish Hemi sells sits on my ice. Nobody thinks about the ice." }, Choices = {
					{ Ask = "I'll tell Hemi you said so.", Say = { "Do. And say the last bill's still out. He'll go very quiet." } },
					{ Ask = "It's good ice.", Say = { "...It is, isn't it. Nobody says that." } },
				} },
			},
			Job = {
				Offer = "I need to know where the ice ends and the hole starts. Fish both sides of it and I'll have my line.",
				Why = { Ask = "What's the line for?", Say = { "So I know where to stop walking when it freezes over. I've been guessing." } },
				Active = "Three from the Icewater, then south, and one out of the Blue Hole. Long line. Warm socks.",
				Thanks = "That close? I had my shed on the wrong side of it. Here. You've saved me a shed.",
				After = "Moved the shed. It's a better view, anyway.",
			},
		} },
}

-- What everyone wears (2026-12-05, the user: "a variety of faces from roblox faces, also dress them up", catalog clothes
-- picked over Blender outfits). Read by Keepers.Build by name, for merchants and townsfolk alike. Ids are Roblox catalog
-- assets: Face = a classic face (asset type 18), Shirt / Pants = classic clothing, the rest accessory id strings.
-- Body colours: all Skin (from the Look), except Torso where a shirt leaves the chest open on purpose (Pike's bib).
-- Props = the Blender pieces (NpcWearData) still welded on; their old Blender hats, hoods, aprons and the islands' Wear go.
-- A dead or moderated id just loads nothing; if the whole figure fails, Keepers.Build falls back to the plain look.
M.Outfits = {
	Nori = { Face = 12145366, Shirt = 6575384433, Pants = 7189083561, Hair = "93650855450887", Hat = "74670030751561", Props = {} },
	Hemi = { Face = 26424808, Shirt = 92307920275620, Pants = 7189083561, Hat = "81994311100010", FaceAcc = "90919239001891", Props = {} },
	Tavi = { Face = 22828351, Shirt = 6575384433, Pants = 5280612505, Hat = "5063815350", Hair = "14852631216", FaceAcc = "13895692779", Props = { "Creel" } },
	Pike = { Face = 31117267, Shirt = 13027578728, Pants = 382537569, Hat = "8741696706", FaceAcc = "6351049364", Torso = rgb(58, 54, 48), Props = { "Belt" } },
	Odalys = { Face = 7074764, Shirt = 6718006408, Pants = 8060244626, Hat = "13946087843", Hair = "13251161977", Props = { "Belt" } },
	Nessa = { Face = 21635565, Shirt = 6533459794, Pants = 12194402258, Hair = "93650855450887", FaceAcc = "107180219010431", Props = { "Net" } },
	Corwin = { Face = 20418658, Shirt = 2095348570, Pants = 382537569, Hat = "114853461863747", FaceAcc = "17378127401", Props = { "Glass" } },
	Ysolde = { Face = 8560971, Shirt = 4197103429, Pants = 7189083561, Hat = "127224057911235", Hair = "7062039086", Props = { "Lantern" } },
	Fenn = { Face = 22877700, Shirt = 136545552441692, Pants = 144076760, Hat = "123685174614955", Hair = "136056088509605", Props = { "Basket" } },
	Mott = { Face = 162068415, Shirt = 9083111532, Pants = 93328619285975, Hat = "4875714918", FaceAcc = "14035404927", Props = { "Trowel" } },
	Halla = { Face = 7131886, Shirt = 11564687341, Pants = 7189083561, Hat = "16728048088", Hair = "11293159373", Neck = "78418138769722", Props = { "Pick" } },
	-- 2026-12-08 (the user: "Yes, dress him"): Friendly Grin, navy peacoat, brown work pants, teal beanie (his stall's teal), trimmed brown beard
	-- 2026-12-10: the appraiser: Nouveau George (a free face from the vault's checked list), Ysolde's dark coat, black pants,
	-- Tavi's brown hair, round glasses like Nessa's (ids the others already wear)
	Orrin = { Face = 398675764, Shirt = 4197103429, Pants = 7189083561, Hair = "14852631216", FaceAcc = "107180219010431", Props = {} },
	Jory = { Face = 25321961, Shirt = 5294199593, Pants = 94121084467657, Hat = "74670030751561", FaceAcc = "13631062181", Props = {} },
}

-- generic lines around a job (the job's own words are in Talk.Job)
M.JobAsk = "Need a hand with anything?"
M.JobAccept, M.JobDecline = "I'll do it.", "Not right now."
M.JobBusy, M.JobDone = "Still working on it.", "It's done."
M.JobWait = "No rush. The sea's not going anywhere."
M.JobTaken = "Good. Come back to me when it's done."
M.JobLocked = "Not yet, I think. Come back when you've seen a bit more of the Dish."

M.ById = {} :: { [string]: any }
for _, n in M.Npcs do M.ById[n.Id] = n end

-- ================================================================ self-check
do
	local POSES = { Stand = true, Sit = true, Crouch = true, Lantern = true, Spyglass = true, Shoulder = true }
	for _, n in M.Npcs do
		assert(not M.Keepers[n.Id], "NpcConfig: " .. n.Id .. " is both a keeper and a townsperson")
		assert(POSES[n.Pose], "NpcConfig: unknown pose " .. tostring(n.Pose))
		assert(n.Look.Skin and n.Look.Shirt and n.Look.Pants, "NpcConfig: look needs Skin, Shirt, Pants " .. n.Id)
		assert(#n.Talk.Hello >= 1, "NpcConfig: " .. n.Id .. " says nothing")
	end
	-- dialogue v2: every choice goes somewhere that exists
	local function checkTalk(who: string, spec: any)
		local t = spec.Talk
		local job = t.Job
		assert((spec.Quest == nil) == (job == nil), "NpcConfig: " .. who .. " needs both a Quest and its Job lines")
		assert(job == nil or (job.Offer and job.Active and job.Thanks and job.After), "NpcConfig: " .. who .. "'s job lines")
		for _, g in t.Greet or {} do
			assert(typeof(g.If) == "function" and (typeof(g.Say) == "string" or typeof(g.Say) == "function"), "NpcConfig: " .. who .. "'s Greet needs If and Say")
		end
		local function choice(ch: any, where: string)
			assert(typeof(ch.Ask) == "string" or typeof(ch.Ask) == "function", "NpcConfig: " .. who .. " " .. where .. ": a choice needs Ask")
			assert(ch.If == nil or typeof(ch.If) == "function", "NpcConfig: " .. who .. " " .. where .. ": If must be a function")
			assert((ch.Go and 1 or 0) + (ch.Do and 1 or 0) + (ch.Say and 1 or 0) == 1, "NpcConfig: " .. who .. " " .. where .. ": a choice needs one of Go / Do / Say")
			assert(typeof(ch.Say) ~= "table" or #ch.Say >= 1, "NpcConfig: " .. who .. " " .. where .. ": an empty answer")
			for _, sub in ch.Choices or {} do choice(sub, where) end
			assert(ch.Do == nil or M.Actions[ch.Do], "NpcConfig: " .. who .. ": unknown action " .. tostring(ch.Do))
			assert(ch.Go == nil or ch.Go == "Menu" or (t.Branches and t.Branches[ch.Go]), "NpcConfig: " .. who .. ": no branch " .. tostring(ch.Go))
		end
		for _, ch in t.Menu or {} do choice(ch, "Menu") end
		for _, ch in t.Topics or {} do choice(ch, "Topics") end
		for name, b in t.Branches or {} do
			assert(typeof(b.Say) == "function" or (typeof(b.Say) == "table" and #b.Say >= 1), "NpcConfig: " .. who .. " branch " .. name .. " says nothing")
			for _, ch in b.Choices or {} do choice(ch, name) end
		end
	end
	for who, k in M.Keepers do checkTalk(who, k) end
	for _, n in M.Npcs do checkTalk(n.Id, n) end
	local faces = {}
	for who, o in M.Outfits do
		assert(M.Keepers[who] or M.ById[who], "NpcConfig: outfit for nobody: " .. who)
		assert(typeof(o.Face) == "number" and typeof(o.Shirt) == "number" and typeof(o.Pants) == "number", "NpcConfig: outfit needs Face, Shirt, Pants ids " .. who)
		assert(not faces[o.Face], "NpcConfig: " .. who .. " has " .. tostring(faces[o.Face]) .. "'s face")
		faces[o.Face] = who
		for _, k in { "Hat", "Hair", "FaceAcc", "Neck" } do
			assert(o[k] == nil or (typeof(o[k]) == "string" and o[k]:match("^[%d,]+$")), "NpcConfig: " .. who .. "." .. k .. " must be an id string")
		end
		assert(typeof(o.Props) == "table", "NpcConfig: " .. who .. " needs Props (the Blender pieces kept, maybe none)")
	end
end

return M
