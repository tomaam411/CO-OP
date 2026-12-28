--!strict
-- NpcConfig: who you can talk to and what they say (vault "NPCs & Dialogue"). 2026-12-04, the user: shop and normal
-- dialogues in the world (name and line over the NPC, numbered replies beside them), better-dressed shopkeepers, and a
-- few townsfolk who tell lore, just talk, or give a special job; "subtle, they shouldn't clutter islands".
--   Keepers[name]   the merchants EconomyServer builds (Hemi, Tavi, Pike, Odalys, Jory, Orrin): what they say before the shop opens
--   Npcs[i]         the townsfolk NpcServer builds: { Id, Label, Anchor ("Market" = World.FishMarket, else
--                   World.Islands.<Anchor>), Offset (studs from the anchor's pivot), Yaw (degrees: where the face looks,
--                   0 = -Z), Look (body colours), Pose (MerchantLife idle), Talk, Quest? (QuestConfig id, given in person) }
--   Talk            { Hello = { lines, one picked }, Topics = { { Ask, Say = { lines in turn } } }, Shop? (the reply that
--                   opens the shop), Job? = { Offer, Active, Thanks, After } (what they say around their Quest),
--                   Menu? = { choices put first in the main replies }, Branches? = { [name] = { Say, Choices } } }
--   (2026-12-10, dialogue v2) stages and conditions for any NPC, no code per NPC:
--     a choice  { Ask = text or fn(ctx), If? = fn(ctx) -> shown?, and one of: Go = a branch name or "Menu", Do = an action }
--     a branch  { Say = { lines } or fn(ctx) -> { lines }, Choices = { choices } }   (no choice shown -> a goodbye)
--     ctx       { Level, Coins, Night, Npc, Fmt(n) -> "1,234", Quest(id) -> "Open"/"Locked"/"Active"/"Ready"/"Done"/nil,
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

M.Keepers = {
	Hemi = { Talk = {
		Hello = { "Sell it or cook it, just don't waste it. Waste brings things up from the bottom.",
			"Fresh off the boat? Let's see what the Lagoon gave you." },
		-- a fish in your hand: he prices it (2026-12-10)
		Menu = { { If = function(c) return c.Held ~= nil end, Ask = "What's this one worth?", Go = "Worth" } },
		Branches = {
			Worth = { Say = function(c)
				return { "A " .. c.Held.Name .. "? " .. c.Fmt(c.Held.Value) .. " coins at my counter, fair and square.",
					c.Held.Mut and "That colour's worth the trip. Keep it clear of Orrin's scale, mind." or "Or cook it on your pier. A good fish feeds a full room." }
			end, Choices = { { Ask = "Show me your wares.", Do = "Window" }, { Ask = "I'll hold on to it.", Go = "Menu" } } },
		},
		Shop = "Show me your wares.",
		Topics = {
			{ Ask = "What comes up from the bottom?", Say = { "Ask the old net-mender. She's the one who made the rule.",
				"All I know is the water by the dock goes very still on nights we waste fish." } },
			{ Ask = "Where should I fish next?", Say = { "The Coral Reef, just north of the piers. Lionfish, if you can stand the spines.",
				"Then past the kelp line and out to the islands. Every one keeps fish the others don't." } },
		} } },
	Tavi = { Talk = {
		Hello = { "Pay's fair. Mind the bones: don't toss them in after dark." },
		Shop = "I've got fish to sell.",
		Topics = {
			{ Ask = "Why not after dark?", Say = { "Because something listens after dark. That's all anyone will tell you.",
				"Toss them in daylight. Better yet, cook them." } },
			{ Ask = "What's that old mast?", Say = { "The Brinewife's. First ship ever through the storm wall.",
				"Her crew built the Harbour out of what was left of her." } },
			{ Ask = "What should I bring you?", Say = { "Grouper. They sit on the Brinewife Bank, all round this cay, and nowhere else.",
				"Go north for the big ones. That's the Whale Road. I don't buy whales by the pound." } },
		} } },
	Pike = { Talk = {
		Hello = { "The lamp up there? Been burning since before my granddad. Don't ask who trims the wick." },
		Shop = "I've got fish to sell.",
		Topics = {
			{ Ask = "Who trims the wick?", Say = { "Told you not to ask.", "...Nobody. Nobody ever has." } },
		} } },
	Odalys = { Talk = {
		Hello = { "I build hulls for the storm. Nobody's built one that comes back from the wall." },
		Shop = "I'd like to see the boats.",
		Topics = {
			{ Ask = "Has anyone tried?", Say = { "Every few years somebody does. I sell them the boat.", "I don't sell them a second one." } },
			{ Ask = "How far south can I go?", Say = { "Past the Light Wells and the Sponge Fields the floor drops away. That's the Abyssal Plain.",
				"The hull will get you there. Whether your line reaches is your problem." } },
		} } },
	-- (2026-12-10) the appraiser at his kiosk by the fish market: re-weighs the fish in your hand for coins, in the talk
	-- (2026-12-11, the user: only "Can you appraise this fish?", appraised at once, then "Again?"; the Appraiser window
	-- and its "Appraise a fish." reply are gone from the talk)
	Orrin = { Talk = {
		Hello = { "Every fish lies about its weight. I'm the one who checks.", "Put it on the scale. The scale doesn't care what you hoped." },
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
				return { "A " .. c.Held.Name .. "? That " .. c.Held.Mut .. " rarely survives the scale.", "I weigh it again, colour and all. Still want it?" }
			end, Choices = {
				{ If = function(c) return c.Held ~= nil and c.Held.Mut ~= nil end,
					Ask = function(c) return "Weigh it anyway. [" .. c.Fmt(c.Held.Price) .. " coins]" end, Do = "AppraiseHeld" },
				{ Ask = "No. I'll keep it as it is.", Go = "Menu" },
			} },
			Broke = { Say = function(c)
				return { "Weighing that one costs " .. c.Fmt(c.Held.Price) .. " coins. Your purse says " .. c.Fmt(c.Coins) .. "." }
			end, Choices = { { Ask = "I'll come back.", Go = "Menu" } } },
		},
		Topics = {
			{ Ask = "How does appraising work?", Say = { "I weigh it again against the day you caught it. It may come off the scale bigger. Or smaller.",
				"Then I look for colour. Most days I find none. Some days I find something you'll want to keep." } },
			{ Ask = "What's a Shiny?", Say = { "A fish the light got into and never left. Once I've written Shiny in the ledger, it stays written.",
				"Appraise it a hundred times. It stays Shiny." } },
		} } },
	-- the start area's boat seller, on the FarHut islet's jetty (far_hut_gen.py, 2026-12-08)
	Jory = { Talk = {
		Hello = { "First boat? Half the lagoon bought theirs off this jetty.", "Swam all the way out here? You've earned a hull." },
		Shop = "Show me the boats.",
		Topics = {
			{ Ask = "Why sell boats out here?", Say = { "Close enough to the piers that new sailors find me.", "Far enough that they have to swim for it first. Builds character." } },
			{ Ask = "Who builds them?", Say = { "Odalys on Greywacke. I just row them over.", "Mostly upright." } },
			{ Ask = "Where would you take her first?", Say = { "South-east, over the Fan Gardens. Purple all the way down, and old ruins in the middle.",
				"Bring a long line. The good ones stay on the bottom." } },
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
			Hello = { "Mind your feet, dear. That net's older than you are.", "Back again? Good. Sit, if your knees still bend." },
			Topics = {
				{ Ask = "Why no bones in the water after dark?", Say = { "Because the water by the dock goes still when we cook.",
					"Still like a dog with its ears up. I made the rule. Everyone keeps it." } },
				{ Ask = "How long have you been here?", Say = { "Long enough to mend every net in the Harbour twice.",
					"The storm let me through when I was younger than you. It hasn't let me out." } },
			},
			Job = {
				Offer = "My fingers still tie a knot, but they can't haul. Land six fish in the Lagoon so I know these nets hold.",
				Active = "Six from the Lagoon, dear. The nets won't test themselves.",
				Thanks = "Not one knot slipped. Here, for your trouble, and some shrimp for your hook.",
				After = "The nets hold. So do you, it seems.",
			},
		} },
	{ Id = "Nori", Label = "Shore cook", Anchor = "PalmCay", Offset = Vector3.new(160, 0, 15), Yaw = 250, Pose = "Stand",
		Look = { Skin = rgb(180, 122, 85), Shirt = rgb(46, 105, 97), Pants = rgb(62, 51, 42) },
		Quest = "N_FirstTide",
		Talk = {
			Hello = { "You made it! The otter said to look out for a chef in a very small boat." },
			Topics = { { Ask = "What's good here?", Say = { "The catch changes with the tide. Cast just beyond the pilings." } } },
			Job = {
				Offer = "Wenna once fed a whole crew from this shore. Catch a fish here and take it home. Fry it with tomato and finish with parsley.",
				Active = "One fish off Palm Cay, one plate of Pan-Fried Fish at the pass. Save me a bite!",
				Thanks = "Smells just like the old galley. Take this for your pantry. Ask Corwin what happened to Wenna's ship.",
				After = "Corwin still keeps watch by the wreck. He remembers the Brinewife.",
			},
		} },
	{ Id = "Corwin", Label = "Wreck watch", Anchor = "PalmCay", Offset = Vector3.new(160, 0, 27), Yaw = 250, Pose = "Spyglass",
		Look = { Skin = rgb(150, 104, 76), Shirt = rgb(58, 74, 96), Pants = rgb(82, 70, 56) },
		Talk = {
			Hello = { "Easy there. I watch the wall, not the visitors.", "Storm's quiet today. Doesn't mean it isn't watching." },
			Topics = {
				{ Ask = "What are you watching for?", Say = { "Boats. Every few years the wall lets one through.", "Last time it was you." } },
				{ Ask = "Tell me about the Brinewife.", Say = { "First ship through the storm. She struck right here and her mast still stands.",
					"Somebody carved into it: 'we made it, W.K.' The cook's initials, they say. She wrote everything down." } },
				{ Ask = "Seen any whales?", Say = { "North of the cay. We call it the Whale Road.",
					"Humpbacks, mostly. After dark there's one you can see through. I don't log that one." } },
			},
		} },
	{ Id = "Ysolde", Label = "Lamp keeper", Anchor = "Greywacke", Offset = Vector3.new(64, 0, 88), Yaw = 110, Pose = "Lantern",
		Look = { Skin = rgb(232, 196, 160), Shirt = rgb(70, 78, 70), Pants = rgb(50, 46, 42) },
		Quest = "N_Squall",
		Talk = {
			Hello = { "The Light doesn't need me. I keep it anyway.", "Mind the steps. They were cut for longer legs than ours." },
			Topics = {
				{ Ask = "Who lit the lamp?", Say = { "Nobody. It was burning when the first boats came.",
					"There's a mark over the door. Three rings round a dot. Make of it what you will." } },
				{ Ask = "What lives under the Light?", Say = { "Kelp, all the way round. Cuttlefish and banded puffers hide in it.",
					"Watch for a leaf that swims. You'll take it for weed until it looks back at you." } },
			},
			Job = {
				Offer = "The Squall was cut from a mast that came back from the wall. It goes only to someone who fishes my water when the weather turns, and after dark.",
				Active = "Rain or dark, the fish rise under the Light. Go on.",
				Thanks = "You stayed out. Good. Tell the tackle stall I sent you: the Squall is yours to buy.",
				After = "The Light's still burning. It always is.",
			},
		} },
	{ Id = "Fenn", Label = "Forager", Anchor = "Mosswood", Offset = Vector3.new(153, 0, 21), Yaw = 250, Pose = "Sit",
		Look = { Skin = rgb(176, 128, 92), Shirt = rgb(84, 98, 58), Pants = rgb(92, 72, 50) },
		Talk = {
			Hello = { "Shh. Hear that? The trees are still growing toward the light.", "Moss, mushrooms, the odd crab. The forest feeds you if you ask nicely." },
			Topics = {
				{ Ask = "Growing toward what light?", Say = { "Not the sun. Down there.",
					"Half this forest drowned when the Dish filled. The drowned half still leans toward the bottom." } },
				{ Ask = "What swims in the drowned half?", Say = { "Lionfish, down between the trunks. Snapper wherever there's shade.",
					"The old wardens spoke of a lionfish lit from inside. I've seen it once. Once was plenty." } },
			},
		} },
	{ Id = "Mott", Label = "Spore-tender", Anchor = "Sporehold", Offset = Vector3.new(-133, 0, 21), Yaw = 215, Pose = "Crouch",
		Look = { Skin = rgb(196, 160, 132), Shirt = rgb(90, 62, 96), Pants = rgb(60, 50, 64) },
		Quest = "N_Mott",
		Talk = {
			Hello = { "Careful. The caps bruise if you breathe on them.", "They're bigger every year. So am I, apparently." },
			Topics = {
				{ Ask = "What do the caps eat?", Say = { "Star-dust. It drifts up out of the Glow Abyss.",
					"Fall asleep down here and you'll dream in colours you don't have names for." } },
				{ Ask = "What bites off the Spore Banks?", Say = { "Little bright ones by the shore. Go off the edge at night and they've got stars on them.",
					"There's an angler down there whose lamp shows you things. Don't follow it." } },
			},
			Job = {
				Offer = "The caps grow fat when the deep fish rise at night. Fish the dark of the Ultra Deep and land three for me.",
				Active = "Three from the dark of the Ultra Deep. The caps are hungry.",
				Thanks = "Listen to them hum. Take this, and paste for your hook.",
				After = "The caps remember you. That's a compliment.",
			},
		} },
	{ Id = "Halla", Label = "Ice-cutter", Anchor = "Frostholm", Offset = Vector3.new(99, 0, -19), Yaw = 250, Pose = "Shoulder",
		Look = { Skin = rgb(238, 206, 182), Shirt = rgb(120, 52, 44), Pants = rgb(62, 58, 66) },
		Talk = {
			Hello = { "Cold keeps. Fish, meat, secrets. Everything keeps up here.", "Don't lick the ice. I mean it." },
			Topics = {
				{ Ask = "Who carved the note at the cave?", Say = { "'Cold keeps. W.K.' Same hand as on the Brinewife's mast.",
					"Whoever it was stored something deep in this mountain. We cut around it." } },
				{ Ask = "Is anything biting?", Say = { "Mackerel and cuttlefish, here in the Icewater. It's shallower than it looks.",
					"South of us the floor just goes. That's the Blue Hole. Crystal fish, if your line's long enough." } },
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
		assert((n.Quest == nil) == (n.Talk.Job == nil), "NpcConfig: " .. n.Id .. " needs both a Quest and its Job lines")
		for _, t in n.Talk.Topics or {} do assert(t.Ask and #t.Say >= 1, "NpcConfig: empty topic " .. n.Id) end
	end
	-- dialogue v2: every choice goes somewhere that exists
	local function checkTalk(who: string, t: any)
		local function choice(ch: any, where: string)
			assert(typeof(ch.Ask) == "string" or typeof(ch.Ask) == "function", "NpcConfig: " .. who .. " " .. where .. ": a choice needs Ask")
			assert(ch.If == nil or typeof(ch.If) == "function", "NpcConfig: " .. who .. " " .. where .. ": If must be a function")
			assert((ch.Go == nil) ~= (ch.Do == nil), "NpcConfig: " .. who .. " " .. where .. ": a choice needs one of Go / Do")
			assert(ch.Do == nil or M.Actions[ch.Do], "NpcConfig: " .. who .. ": unknown action " .. tostring(ch.Do))
			assert(ch.Go == nil or ch.Go == "Menu" or (t.Branches and t.Branches[ch.Go]), "NpcConfig: " .. who .. ": no branch " .. tostring(ch.Go))
		end
		for _, ch in t.Menu or {} do choice(ch, "Menu") end
		for name, b in t.Branches or {} do
			assert(typeof(b.Say) == "function" or (typeof(b.Say) == "table" and #b.Say >= 1), "NpcConfig: " .. who .. " branch " .. name .. " says nothing")
			for _, ch in b.Choices or {} do choice(ch, name) end
		end
	end
	for who, k in M.Keepers do checkTalk(who, k.Talk) end
	for _, n in M.Npcs do checkTalk(n.Id, n.Talk) end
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
