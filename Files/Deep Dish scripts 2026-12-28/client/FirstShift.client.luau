--!strict
-- Rebuild the next objective from actual tools and room state, including after a respawn.
local player = game:GetService("Players").LocalPlayer
local storage = game:GetService("ReplicatedStorage")
local first = game:GetService("ReplicatedFirst")
local tags = game:GetService("CollectionService")
local input = game:GetService("UserInputService")
local UI = require(storage:WaitForChild("UITheme")) :: any
local settings = require(storage:WaitForChild("GameSettings")) :: any
local guide = require(script.Parent:WaitForChild("HarborGuide")) :: any
local pg = player:WaitForChild("PlayerGui")
local menu = require(storage:WaitForChild("MenuConfig")) :: any
local C, new = UI.Color, UI.New
local gui = new("ScreenGui", player:WaitForChild("PlayerGui"), { ZIndexBehavior = Enum.ZIndexBehavior.Sibling,
	Name = "FirstShift", ResetOnSpawn = false, DisplayOrder = 4, ScreenInsets = Enum.ScreenInsets.CoreUISafeInsets,
})
local PHONE = UI.IsPhone()
-- one line of text on the world with a quiet Skip beside it
local function world(l: any): any
	l.TextStrokeColor3, l.TextStrokeTransparency = C.lip, 0.45
	return l
end
local CENTER = Enum.TextXAlignment.Center
local card = new("Frame", gui, { Name = "Guide", Visible = false, AnchorPoint = Vector2.new(0.5, 0),
	Position = UDim2.new(0.5, 0, 0, 6), BackgroundTransparency = 1 })
local GOAL_H = PHONE and 40 or 28
local goal = world(UI.Label(card, "", 20, C.cream, UI.Font.Label, { Name = "Goal", AnchorPoint = Vector2.new(0.5, 0),
	Position = UDim2.fromScale(0.5, 0), Size = UDim2.new(1, -120, 0, GOAL_H), TextScaled = true, TextXAlignment = CENTER }))
new("UITextSizeConstraint", goal, { MaxTextSize = PHONE and 18 or 21, MinTextSize = 14 })
local tip = world(UI.Label(card, "", 16, C.soft, UI.Font.Body, { Name = "Tip", Position = UDim2.fromOffset(0, GOAL_H), Size = UDim2.new(1, 0, 0, 20),
	TextXAlignment = CENTER }))
local skip = world(new("TextButton", card, { Name = "Skip", Text = "Skip", Font = UI.Font.Label, TextSize = 16, TextColor3 = C.soft,
	BackgroundTransparency = 1, AutoButtonColor = false, AnchorPoint = Vector2.new(1, 0.5), Size = UDim2.fromOffset(56, 44),
	Position = UDim2.new(1, 0, 0, GOAL_H / 2) }))
skip.MouseEnter:Connect(function() skip.TextColor3 = C.cream end)
skip.MouseLeave:Connect(function() skip.TextColor3 = C.soft end)
skip.Activated:Connect(function()
	card.Visible = false
	settings.Set("FirstShift", false)
end)

local marker = new("BillboardGui", gui, { Name = "Destination", AlwaysOnTop = true, Enabled = false,
	Size = UDim2.fromOffset(32, 32), StudsOffsetWorldSpace = Vector3.new(0, 2.4, 0) })
local dot = new("Frame", marker, { Size = UDim2.fromOffset(12, 12), Position = UDim2.fromOffset(10, 10), BackgroundColor3 = C.lamp })
new("UICorner", dot, { CornerRadius = UDim.new(1, 0) })
UI.Stroke(dot, C.lip, 0, 2)

local function children(parent: Instance?, name: string): {Instance}
	local folder = parent and parent:FindFirstChild(name)
	return if folder then folder:GetChildren() else {}
end

local function counter(char: Model, marketOnly: boolean): (Attachment?, string?, string?)
	local here = char:GetPivot().Position
	local nearest, name, pages = nil, nil, nil
	local distance = math.huge
	for _, prompt in tags:GetTagged("MerchantPrompt") do
		local at = prompt.Parent
		local merchant = prompt:GetAttribute("Merchant")
		local offers = prompt:GetAttribute("Pages")
		if not prompt:IsA("ProximityPrompt") or not at or not at:IsA("Attachment") or not prompt.Enabled then continue end
		if type(merchant) ~= "string" or type(offers) ~= "string" or offers == "" then continue end
		local d = (at.WorldPosition - here).Magnitude
		if marketOnly then
			if merchant ~= "Hemi" then continue end
		elseif d > prompt.MaxActivationDistance then continue end
		if d < distance then
			nearest, name, pages, distance = at, merchant, offers, d
		end
	end
	return nearest, name, pages
end

local function hasCatch(char: Model): boolean
	local held = char:FindFirstChildOfClass("Tool")
	if held and held:GetAttribute("FishId") then return true end
	local backpack = player:FindFirstChildOfClass("Backpack")
	if backpack then
		for _, tool in backpack:GetChildren() do
			if tool:GetAttribute("FishId") then return true end
		end
	end
	return false
end

local function objective(char: Model, room: Instance?, paid: boolean): (string, Instance?, string?)
	local held = char:FindFirstChildOfClass("Tool")
	local fish = hasCatch(char)
	if paid then
		local destination = if room then room:FindFirstChild("LeaveAt", true) else counter(char, true)
		return if fish then "Sell spare fish to Hemi at the market" else "Visit Hemi for bait and gear", destination, nil
	end
	local touch = UI.TouchOnly()
	local pad = input:GetLastInputType().Name:find("Gamepad") ~= nil
	if room then
		local step = player:GetAttribute("StoryStep")
		if step == "Serve" then
			for _, diner in children(room, "Customers") do
				if diner:GetAttribute("ServedBy") ~= player.UserId then continue end
				local mode = diner:GetAttribute("Mode")
				if mode == "React" then
					local mood = diner:GetAttribute("Mood")
					local happy = mood == "Happy" or mood == "Delighted"
					return if happy then "They loved it! Watch for your tip" else "Watch for the bill on the table", diner, nil
				elseif mode == "Eat" or mode == "Drink" or mode == "Smell" or mode == "Evaluate" then
					return "Watch your guest try the first dish", diner, nil
				end
			end
		end
		for _, pile in children(room, "CustomerDishes") do
			if pile:GetAttribute("Payee") == player.UserId and not pile:GetAttribute("Collected")
				and (step ~= "Payment" or pile:GetAttribute("FirstService")) then
				return "Collect your coins at table " .. tostring(pile:GetAttribute("Table")), pile, nil
			end
		end
		local tickets = children(room, "Tickets")
		local ticket = tickets[1]
		if step == "Dish" or step == "Serve" or step == "Quest" then
			for _, t in tickets do
				if t:GetAttribute("Recipe") == "PanFried" then ticket = t break end
			end
		end
		if held and held:GetAttribute("Dish") then return "Bring the plate to the pass", nil, nil end
		if held and held:GetAttribute("CustDish") then
			for _, t in tickets do
				if t:GetAttribute("Recipe") == held:GetAttribute("Recipe") then
					local diners = room:FindFirstChild("Customers")
					return "Serve table " .. tostring(t:GetAttribute("Table")), diners and diners:FindFirstChild("C" .. tostring(t:GetAttribute("Cust"))), nil
				end
			end
			return "Serve a waiting diner", nil, nil
		end
		for _, dish in children(room, "Dishes") do
			for _, t in tickets do
				if dish:GetAttribute("Recipe") == t:GetAttribute("Recipe") then
					return "Take the dish from the dining side", dish, "Walk round the counter"
				end
			end
		end
		if ticket and not fish and ticket:GetAttribute("Recipe") == "PanFried" then
			return "Catch another fish out on the pier", room:FindFirstChild("LeaveAt", true), nil
		end
		if ticket then
			return "Cook " .. tostring(ticket:GetAttribute("Name")) .. " at the counter", room:FindFirstChild("CookPrompt", true), nil
		end
		for _, diner in children(room, "Customers") do
			local mode = diner:GetAttribute("Mode")
			if mode == "Signal" then return "Take the order at table " .. tostring(diner:GetAttribute("Table")), diner, nil end
			if diner:GetAttribute("Dish") then return "Wait for the diner to finish", diner, nil end
		end
		if not fish and not room:GetAttribute("Open") then
			return "Leave through the door to go fishing", room:FindFirstChild("LeaveAt", true), nil
		end
		if not room:GetAttribute("Open") then return "Flip the door sign to Open", room:FindFirstChild("OpenSign"), nil end
		return "Watch for a diner calling you", nil, nil
	end
	local hum = char:FindFirstChildOfClass("Humanoid")
	if hum and hum.SeatPart and hum.SeatPart:IsA("VehicleSeat") then
		local boat = hum.SeatPart:FindFirstAncestorOfClass("Model")
		if boat and boat:GetAttribute("Anchored") then
			return if touch then "Tap anchor to sail again" elseif pad then "Press X to raise anchor" else "Press R to raise anchor", nil, nil
		end
		return if touch then "Steer with the stick. Tap anchor to stop" elseif pad then "Steer with the stick. X drops anchor" else "Steer with WASD. R drops anchor", nil, nil
	end
	local state = player:GetAttribute("FishState")
	if state == "Charge" then return "Release to cast into open water", nil, nil end
	if state == "Cast" then return "Watch where your hook lands", nil, nil end
	if state == "Sink" then
		if player:GetAttribute("FishSnag") then return "Reel up from the bottom", nil, nil end
		return "Wait for a bite", nil, nil
	end
	if state == "Fight" then
		if (player:GetAttribute("FishTension") or 0) >= 0.7 then return "Release to ease the tension", nil, nil end
		return if touch then "Hold Reel while tension is low" elseif pad then "Hold RT to reel" else "Hold left click to reel", nil, nil
	end
	if state == "Snap" then return "Cast again when you're ready", nil, nil end
	if state == "Land" then return "Catch landed! Keep one for dinner", nil, nil end
	local at, merchant, pages = counter(char, false)
	if at and merchant and pages == "Boats" then
		return "Talk to " .. merchant .. " to compare boats", at, nil
	end
	if held and held:GetAttribute("BoatBell") then
		for _, boat in children(workspace, "Boats") do
			if boat:GetAttribute("Owner") ~= player.UserId or boat:GetAttribute("Recalling") then continue end
			local seat = boat:FindFirstChildWhichIsA("VehicleSeat", true)
			if seat then
				return if touch then "Tap the helm to board" elseif pad then "Select the helm to board" else "Click the helm to board", seat, nil
			end
		end
		return "Ring the Boat Bell by open water", nil, nil
	end
	if at and merchant and pages and pages:find("Sell") then
		if held and held:GetAttribute("FishId") then return "Put away your fish before selling", at, nil end
		if fish then return "Pick spare fish, then press Sell", at, nil end
		if pages:find("Gear") then return "Talk to " .. merchant .. " for bait and gear", at, nil end
	end
	if fish then
		for _, door in tags:GetTagged("HouseDoor") do
			if door:GetAttribute("Island") == player:GetAttribute("Pier") then return "Return to your restaurant", door, nil end
		end
		return "Enter your restaurant on the pier", nil, nil
	end
	if not held or not held:GetAttribute("RodId") then return "Equip your rod from the hotbar", nil, nil end
	return if touch then "Hold over water to aim" elseif pad then "Face the water and hold RT" else "Aim at water and hold left click", nil, nil
end

-- These are the existing windows' UITheme identifiers. Never award progress on a hover or a shortcut press.
local windows = {
	Bestiary = {"FishLog", "FishLog", "Open the Bestiary"},
	Map = {"TreasureMap", "Map", "Open the compass map"},
	Boats = {"BoatMenu", "Boats", "Find your rowboat in Boats"},
	Inventory = {"FishBag", "BagTile", "Open your bag by the hotbar"},
}
local highlight: UIStroke? = nil
local function control(screen: string, key: string): Instance?
	local root = pg:FindFirstChild(screen)
	if not root then return nil end
	if key == "Rod" or key == "Bell" then
		for _, tile in children(root, "Bar") do
			if tile:GetAttribute("GuideTool") == key then return tile end
		end
		return root:FindFirstChild("BagTile", true)
	end
	return root:FindFirstChild(key, true)
end
local function nori(): Instance?
	for _, rig in tags:GetTagged("Keeper") do
		if rig.Name == "Nori" then return rig end
	end
	local world = workspace:FindFirstChild("World")
	local islands = world and world:FindFirstChild("Islands")
	return islands and islands:FindFirstChild("PalmCay")
end
local function chapter(step: string, char: Model, room: Instance?): (string, Instance?, string?, Instance?)
	local held = char:FindFirstChildOfClass("Tool")
	local pad = input:GetLastInputType().Name:find("Gamepad") ~= nil
	local touch = UI.TouchOnly()
	local page = windows[step]
	if page then
		return page[3], nil, nil, control(if step == "Inventory" then "FishBag" else "TopBarButtons", page[2])
	end
	local outside = step == "Shallow" or step == "Deep" or step == "Launch" or step == "Board"
		or step == "Sail" or step == "Island" or (step == "Quest" and (not player:GetAttribute("StoryCatch") or player:GetAttribute("StoryCook")))
	if room and (outside or room.Name ~= player:GetAttribute("Pier")) then
		return "Head outside through the front door", room:FindFirstChild("LeaveAt", true), nil, nil
	end
	if step == "Shallow" or step == "Deep" then
		if not held or not held:GetAttribute("RodId") then
			return "Equip your rod for a " .. step .. " catch", nil, nil, control("FishBag", "Rod")
		end
		local state = player:GetAttribute("FishState")
		local label = if step=="Deep" then "Deep Sea" else "Shallow"
		if (not state or state == "Idle") and player:GetAttribute("FishMode") ~= step then
			return if touch then "Tap the depth switch for " .. label elseif pad then "D-pad up to switch to " .. label else "Press Q to switch to " .. label,
				nil, nil, control("FishingUI", "DepthMode")
		end
		if state == "Sink" and player:GetAttribute("FishNone") then
			return "Reel in and cast farther from the pier", nil, nil, nil
		end
		if state == "Sink" and not player:GetAttribute("FishSnag") then
			return if step == "Shallow" then "Reel as soon as the bobber dips!" else "Let the sinker fall. Reel at the bite.", nil, nil, nil
		end
		if not state or state == "Idle" then
			return "", nil, nil, nil
		end
		local text, target, hint = objective(char, nil, false)
		return text, target, hint, if touch and state == "Fight" then control("FishingUI", "Reel") else nil
	end
	if step == "Launch" or step == "Board" or step == "Sail" then
		local hum = char:FindFirstChildOfClass("Humanoid")
		if step ~= "Sail" and player:GetAttribute("ActiveBoat") ~= "StarterRowboat"
			and player:GetAttribute("EquippedBoat") ~= "StarterRowboat" then
			return "Choose Rowboat in Boats, then Launch", nil, nil, control("TopBarButtons", "Boats")
		end
		for _, boat in children(workspace, "Boats") do
			if boat:GetAttribute("Owner") ~= player.UserId or boat:GetAttribute("Recalling") then continue end
			if step ~= "Sail" and boat:GetAttribute("BoatType") ~= "StarterRowboat" then continue end
			local seat = boat:FindFirstChildWhichIsA("VehicleSeat", true)
			if not seat then continue end
			if not hum or hum.SeatPart ~= seat then return "Board your boat at the helm", seat, nil, nil end
			local text = objective(char, nil, false)
			return text, nori(), "The compass map shows the way to Palm Cay", control("TopBarButtons", "Map")
		end
		if held and held:GetAttribute("BoatBell") then return "Ring the Boat Bell beside open water", nil, nil, nil end
		return "Equip the Boat Bell on the pier", nil, nil, control("FishBag", "Bell")
	end
	if step == "Quest" and not room then
		local hum = char:FindFirstChildOfClass("Humanoid")
		if hum and hum.SeatPart and hum.SeatPart:IsA("VehicleSeat") then
			local homeward = player:GetAttribute("StoryCatch") and not player:GetAttribute("StoryCook")
			if homeward then
				return "Sail home to fry your catch", menu.Door(player:GetAttribute("Pier")), "Your pier is marked on the chart", control("TopBarButtons", "Map")
			elseif player:GetAttribute("StoryCook") then
				return "Sail back to Nori on Palm Cay", nori(), nil, control("TopBarButtons", "Map")
			end
		end
	end
	if step == "Island" or (step == "Quest" and player:GetAttribute("StoryCook") and player:GetAttribute("StoryCatch")) then
		return if step == "Island" then "Ask Nori about work on Palm Cay" else "Return to Nori with news of your dish", nori(), nil, nil
	end
	if step == "Quest" and not player:GetAttribute("StoryCatch") then
		return "Catch a fish off Palm Cay", nori(), nil, nil
	end
	if not room then
		if (step == "Dish" or step == "Quest") and not hasCatch(char) then
			if held and held:GetAttribute("RodId") then
				if player:GetAttribute("FishState") then
					local text, target, hint = objective(char, nil, false)
					return text, target, hint, nil
				end
				return "Cast into open water for a fresh fish", nil, nil, nil
			end
			return "Equip your rod to restock the kitchen", nil, nil, control("FishBag", "Rod")
		end
		return "Enter your restaurant", menu.Door(player:GetAttribute("Pier")), nil, nil
	end
	local text, target, hint = objective(char, room, false)
	return text, target, hint, nil
end

local paidUntil = 0
-- Each lesson can be replayed independently of the server checkpoint.
local taught: {[string]: boolean} = {}
local lessons = {
	Shallow = "Show me the bobber",
	Deep = "Show me the sinker",
	Dish = "How do I start cooking?",
	Kitchen = "Show me the knife",
}

local function teach(step: string, pip: Model, arrival: boolean)
	local touch = UI.TouchOnly()
	local pad = input:GetLastInputType().Name:find("Gamepad") ~= nil
	local reel = if touch then "hold Reel" elseif pad then "hold RT" else "hold left click"
	local switch = if touch then "Tap the depth switch" elseif pad then "Press D-pad up" else "Press Q"
	local scriptLines: {any} = {}
	local choices: {any}
	if step=="Kitchen" then
		scriptLines = {
			{text="See those shining scales? The Heartstar fell into the sea and made the Deep Dish. Its light still glows in our fish.",demo="Kitchen",gesture="explain"},
			"Cut behind the head and above the tail. Tap the scrap bin for each end. Keep the fillet for the pan.",
		}
		choices = {{text="I'll try it."},{text="Show me the cuts again.",lines={scriptLines[1],scriptLines[2]},finish="I'll try it."}}
	elseif step=="Dish" then
		scriptLines = {
			{text="Time to open the doors! Flip the sign to Open. Take the order when a guest calls.",gesture="offer"},
			"At the counter, find Pan-Fried Fish. Drag a catch from My Fish and use the knife to fillet it.",
			"Fry it with tomato. Save the parsley for the plate. I'll talk you through each step.",
		}
		choices = {{text="Let's open up!"},{text="What if I run out?",lines={"Head back to the pier. Either fishing mode can supply our kitchen."}}}
	else
		local shallow = step=="Shallow"
		if arrival then
			table.insert(scriptLines,{text="Ahoy! I'm Pip. Take my Driftwood Rod. Our first guest will want fresh fish!",gesture="wave",expression="bright",gift=true})
		end
		local cast = if touch then "hold over water" elseif pad then "face the water and hold RT" else "aim at water and hold left click"
		table.insert(scriptLines, if shallow then "Equip your rod in Shallow mode. Watch me wind up. You can "..cast..", then release."
			else "Let's find a fish below the shoal. "..switch.." with your rod out to select Deep Sea before casting.")
		local demo = {demo=step,gesture="explain",text=if shallow then "Watch my cast. The moment that bobber dips, "..reel.." to set the hook."
			else "Let the sinker fall. Watch the bait underwater. When a fish bites, "..reel.."."}
		table.insert(scriptLines,demo)
		local fight = "Reel while tension is low. Release before the line snaps, then pull again."
		table.insert(scriptLines,fight)
		choices = {{text=if shallow then "I'll try Shallow." else "I'll try Deep Sea."},
			{text="Show me again.",lines={demo,fight},finish="Ready to cast."}}
	end
	return {rig=pip,arrival=arrival,lines=scriptLines,choices=choices}
end

local ask = UI.DarkButton(card, "")
ask.Name, ask.Visible, ask.AnchorPoint = "AskPip", false, Vector2.new(0.5, 0)
ask.Size, ask.Position = UDim2.fromOffset(240, 44), UDim2.new(0.5, 0, 0, GOAL_H + 24)
ask.Activated:Connect(function()
	local step = player:GetAttribute("StoryStep")
	if lessons[step] and ask.Visible then
		taught[if step=="Dish" and player:GetAttribute("Interior") then "Kitchen" else step] = nil
	end
end)
local wake = Instance.new("BindableEvent")
player:GetAttributeChangedSignal("Set_FirstShift"):Connect(function() wake:Fire() end)
player:GetAttributeChangedSignal("StoryStep"):Connect(function() wake:Fire() end)
local lastGoal, since = "", 0
player:GetAttributeChangedSignal("FirstShiftPaid"):Connect(function()
	paidUntil = os.clock() + 8
	wake:Fire()
end)
local lastSeen, retryAt = "", 0
while true do
	local step = player:GetAttribute("StoryStep")
	local story = type(step) == "string" and step ~= "Done" and step ~= "Intro"
	local paid = not story and os.clock() < paidUntil
	local active = paid or player:GetAttribute("Set_FirstShift") == true
	local open = player:GetAttribute("OpenMenu")
	local bag = pg:FindFirstChild("FishBag")
	local panel = bag and bag:FindFirstChild("Bag")
	local bagOpen = panel and panel:IsA("GuiObject") and panel.Visible and (bag :: ScreenGui).Enabled
	local page = story and windows[step]
	if active and page and (open == page[1] or (step == "Inventory" and bagOpen))
		and (lastSeen ~= step or os.clock() >= retryAt) then
		local seen = storage:FindFirstChild("StorySeen")
		if seen and seen:IsA("RemoteEvent") then
			lastSeen, retryAt = step, os.clock() + 2
			seen:FireServer(step)
		end
	end
	local char = player.Character
	local inside = player:GetAttribute("Interior")
	local rooms = workspace:FindFirstChild("Interiors")
	local room = if type(inside) == "string" and rooms then rooms:FindFirstChild(inside) else nil
	local dialogue = pg:FindFirstChild("Dialogue")
	local show = active and step ~= "Intro" and gui.Enabled and first:GetAttribute("LoadingDone") and not player:GetAttribute("InMenu")
		and not (dialogue and dialogue:IsA("ScreenGui") and dialogue.Enabled)
		and not player:GetAttribute("MenuWalking") and not open and not bagOpen and (not inside or room)
	local button = nil
	if show and char and char:FindFirstChild("HumanoidRootPart") then
		local text, target, hint
		if story then
			text, target, hint, button = chapter(step, char, room)
		else
			text, target, hint = objective(char, room, paid)
		end
		if text ~= lastGoal then lastGoal, since = text, os.clock() end
		if story then guide.Update(step, target, step) end
		local pip = workspace:FindFirstChild("Pip")
		local start = dialogue and dialogue:FindFirstChild("StartSequence")
		local root = char:FindFirstChild("HumanoidRootPart")
		local near = pip and pip:IsA("Model") and root and root:IsA("BasePart")
			and (root.Position-pip:GetPivot().Position).Magnitude < 14
		local idle = not player:GetAttribute("FishState") or player:GetAttribute("FishState") == "Idle"
		local key = if step=="Dish" and room and room.Name==player:GetAttribute("Pier") then "Kitchen" else step
		local preload = pg:FindFirstChild("CookPreload")
		local ready = lessons[key] and near and idle and (not room or (key=="Kitchen" and preload and preload:FindFirstChildWhichIsA("Model")~=nil))
		local trip = char:GetAttribute("TripT")
		local settled = not trip or workspace:GetServerTimeNow()-trip > (char:GetAttribute("TripCover") or 0)+1.2
		if ready and settled and not taught[key] and pip and pip:IsA("Model") and start and start:IsA("BindableEvent") then
			local arrival = step=="Shallow" and player:GetAttribute("ArrivalGreeting")==true
			player:SetAttribute("ArrivalGreeting",nil)
			taught[key] = true
			start:Fire(teach(key,pip,arrival))
			card.Visible,marker.Enabled = false,false
			task.wait(0.2)
			continue
		end
		ask.Visible = ready == true
		if ask.Visible then ask.Text = lessons[key] end
		card.Size = UDim2.fromOffset(math.min(if PHONE then 340 else 480, gui.AbsoluteSize.X - 12), GOAL_H + (if ask.Visible then 68 else 20))
		goal.Text = text
		tip.Text = if hint and os.clock() - since > 5 then hint else ""
		skip.Visible = not paid
		card.Visible = text ~= "" and not ((step=="Shallow" or step=="Deep") and player:GetAttribute("FishState")=="Charge")
		if target then
			marker.Adornee = if target:IsA("Model") then target.PrimaryPart or target:FindFirstChildWhichIsA("BasePart", true)
				elseif target:IsA("ProximityPrompt") then target.Parent else target
		else
			marker.Adornee = nil
		end
		marker.Enabled = marker.Adornee ~= nil
	else
		marker.Enabled = false
		card.Visible = false
	end
	if not active or step == "Done" then guide.Update(nil) end
	if highlight and highlight.Parent ~= button then highlight:Destroy() highlight = nil end
	if button and not highlight then
		local rim = Instance.new("UIStroke")
		rim.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
		rim.Color, rim.Thickness, rim.Parent = C.lamp, 2, button
		highlight = rim
	end
	if active then task.wait(0.2) else wake.Event:Wait() end
end
