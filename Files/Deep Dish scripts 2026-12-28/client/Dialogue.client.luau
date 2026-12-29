--!strict
-- Shared local dialogue controller. Keeper prompts use NpcConfig, scripted encounters fire
-- Dialogue.StartSequence with an R6 actor, lines (strings or cues) and optional replies.
local Players = game:GetService("Players")
local RS = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local CAS = game:GetService("ContextActionService")
local PPS = game:GetService("ProximityPromptService")
local CollectionService = game:GetService("CollectionService")
local Lighting = game:GetService("Lighting")

local UI = require(RS:WaitForChild("UITheme")) :: any
local Npc = require(RS:WaitForChild("NpcConfig")) :: any
local Econ = require(RS:WaitForChild("EconomyConfig")) :: any
local FishingConfig = require(RS:WaitForChild("FishingConfig")) :: any
local Mutations = require(RS:WaitForChild("Mutations")) :: any
local Appraisal = require(RS:WaitForChild("Appraisal")) :: any
local FishSizes = require(RS:WaitForChild("FishSizes")) :: any
local CatchFX = require(RS:WaitForChild("CatchFX")) :: any
local Sfx = require(RS:WaitForChild("Sfx")) :: any
local request = RS:WaitForChild(Econ.Remote) :: RemoteFunction
local push = RS:WaitForChild(Econ.Push) :: RemoteEvent

local player = Players.LocalPlayer
local new = UI.New
local PHONE = UI.IsPhone()
local GO_ON = { Enum.KeyCode.Space, Enum.KeyCode.Return, Enum.KeyCode.KeypadEnter, Enum.KeyCode.ButtonA }
local DIGITS = { Enum.KeyCode.One, Enum.KeyCode.Two, Enum.KeyCode.Three, Enum.KeyCode.Four, Enum.KeyCode.Five, Enum.KeyCode.Six,
	Enum.KeyCode.Seven, Enum.KeyCode.Eight, Enum.KeyCode.Nine }
local MUT_JINGLE = { Uncommon = "Uncommon", Rare = "Rare", VeryRare = "Legendary", Ultra = "Mythical" }   -- (as Appraiser.client)

local states: { [string]: any } = {}   -- questId -> { S, Have, Lines } (Quests.State, pushed like the boards')
local found: { [string]: any } = {}    -- places you have been (Economy.State)
push.OnClientEvent:Connect(function(kind: string, data: any)
	if kind == "Quests" and typeof(data) == "table" and typeof(data.Quests) == "table" then states = data.Quests end
	if kind == "State" and typeof(data) == "table" and typeof(data.Found) == "table" then found = data.Found end
end)
task.spawn(function()   -- (the first push may have come before this script listened)
	local ok, res, _, state = pcall(function() return request:InvokeServer("State") end)
	if ok and res and typeof(state) == "table" and typeof(state.Found) == "table" then found = state.Found end
end)

local gui = new("ScreenGui", nil, { Name = "Dialogue", ResetOnSpawn = false, DisplayOrder = 6,
	ScreenInsets = Enum.ScreenInsets.CoreUISafeInsets, SafeAreaCompatibility = Enum.SafeAreaCompatibility.None,
	ZIndexBehavior = Enum.ZIndexBehavior.Sibling, Enabled = false })
local panel = require(script.Parent:WaitForChild("DialoguePanel")).new(gui) :: any
local lesson = require(script.Parent:WaitForChild("FishingLesson"))
local voice = require(script.Parent:WaitForChild("PipVoice"))
type Line = string | { text: string, gesture: string?, expression: string?, demo: string?, gift: boolean? }
local function fmt(n: number): string
	local s = tostring(math.floor(n + 0.5))
	local k
	repeat s, k = s:gsub("^(-?%d+)(%d%d%d)", "%1,%2") until k == 0
	return s
end

-- ================================================================ the talk
type Reply = { text: string, go: () -> () }
local talk: { rig: Model, prompt: ProximityPrompt?, id: string, spec: any, quest: string?, shop: boolean }? = nil
local shown: { Reply } = {}          -- the replies on screen
local pick: (i: number) -> () = function() end   -- answers with reply i
local queue: { Line } = {}         -- lines still to come after the one on screen
local after: { Reply } = {}          -- the replies under the last line
local typing = 0                     -- graphemes still to type (0 = the line is out)
local typeAt, typeLen, typeDelay = 0, 0, {} :: { number }
local byeText = Npc.Bye[1]
local rebuild: (() -> { Reply })? = nil   -- the replies of the stage on screen (the main replies, a branch), built anew when the fish in hand changes
local met: { [string]: number } = {}     -- talks had with each of them this session
local heard: { [any]: boolean } = {}     -- topics asked in this talk: nobody asks twice
local lastHello: { [string]: string } = {}
local last: any = nil                    -- Orrin's last appraisal in this talk (the server's result)
local close: () -> ()
local menu: (line: string?) -> ()

local function clearReplies()
	panel:Clear()
	shown = {}
end

local function finishLine()
	typing, typeAt = 0, os.clock()
	panel.line.MaxVisibleGraphemes = -1
	panel.portrait.speaking = false
end

local function showLine(cue: Line)
	if not talk then return end
	voice.Stop()
	clearReplies()
	local line = if type(cue)=="string" then cue else cue.text

	panel.line.Text = line
	if talk.rig.Name == "Pip" then voice.Play(line) end
	panel.line.MaxVisibleGraphemes = 0
	if type(cue)=="table" then
		if cue.demo then panel.demo = lesson(talk.rig,cue.demo) end
		if cue.gift then
			local seen = RS:FindFirstChild("StorySeen")
			if seen and seen:IsA("RemoteEvent") then seen:FireServer("StarterRod") end
		end
	end
	panel.portrait:Speak(line, if type(cue)=="table" then cue.gesture else nil, if type(cue)=="table" then cue.expression else nil)
	-- a beat after commas and a longer one after a full stop, so it reads like speech
	typeDelay = {}
	local n = 0
	for first, lastByte in utf8.graphemes(line) do
		n += 1
		local ch = line:sub(first,lastByte)
		typeDelay[n] = (ch == "," and 0.12) or ((ch == "." or ch == "?" or ch == "!") and 0.22) or 0
	end
	typeLen, typing, typeAt = n, n, os.clock()

	talk.rig:SetAttribute("Spoke", os.clock())
end

-- the person says it all in one go, then `replies` come up under it (2026-12-29, the user: "write fully, no continue").
-- Only a line with its own gesture or lesson stays apart; the next one follows by itself after a moment to read it
local function say(lines: { Line }, replies: { Reply })
	if not talk then return end
	rebuild = nil
	queue = {}
	for _, line in lines do
		local before = queue[#queue]
		if type(line) == "string" and type(before) == "string" then queue[#queue] = before .. " " .. line
		else table.insert(queue, line) end
	end
	after = replies
	showLine(table.remove(queue, 1) or "")
end

-- Space, Return or a tap on the words: finish the typing line, else straight on to the next one
local function goOn()
	if not talk then return end
	if typing > 0 then finishLine() return end
	if #queue > 0 then
		Sfx.Play("UiHover", nil, 0.8)
		showLine(table.remove(queue, 1) :: Line)
	end
end

local function showReplies(replies: { Reply })
	clearReplies()
	shown = replies
	local current = talk
	pick = function(i: number)
		if not current or talk ~= current or shown ~= replies or not shown[i] then return end
		local choice = shown[i]
		clearReplies()
		Sfx.Play("UiClick")
		choice.go()
	end
	panel:Replies(replies, pick)
end

panel.tap.Activated:Connect(goOn)

-- what the person knows about you right now (NpcConfig's If / Say / Ask functions read it)
local function ctx(): any
	local held = nil
	local rec = Appraisal.RecOf(player.Character and player.Character:FindFirstChildOfClass("Tool"))
	if rec then
		local mu = rec.Va ~= "Shiny" and Mutations.Get(rec.Va)
		local words = Appraisal.Name(rec)
		held = { Id = rec.Id, Name = (words ~= "" and (words .. " ") or "") .. FishingConfig.DisplayName(rec.Sp), Mut = mu and mu.Name or nil,
			Value = Econ.Value(rec), Price = Appraisal.Price(rec) }
	end
	local res = nil
	if last then   -- what came off Orrin's scale, in words for NpcConfig
		local b, a = last.Before, last.After
		local mu, lost = Mutations.Get(a.Va), b.Va and b.Va ~= a.Va and Mutations.Get(b.Va)
		res = { Kg = FishSizes.FormatKg(a.Kg), Value = a.Value, Up = a.Kg > b.Kg * 1.001, Down = a.Kg < b.Kg * 0.999,
			Mut = mu and mu.Name or nil, Lost = lost and lost.Name or nil, Shiny = last.NewShiny == true }
	end
	local clock = Lighting.ClockTime
	local weather = RS:FindFirstChild("Weather")
	return { Level = tonumber(player:GetAttribute("Level")) or 1, Coins = tonumber(player:GetAttribute("Money")) or 0, Held = held,
		Last = res, Night = clock < 6 or clock > 18.5, Npc = talk and talk.id, Fmt = fmt,
		Rain = weather ~= nil and Econ.StormStates[weather:GetAttribute("State")] == true,
		Met = talk and (met[talk.id] or 1) - 1 or 0, Found = function(id: string): boolean return found[id] == true end,
		Quest = function(id: string): string? local st = states[id]; return st and st.S or nil end }
end
-- a config function that throws must not break the talk: warn and treat it as nil
local function call(f: any, c: any): any
	if typeof(f) ~= "function" then return f end
	local ok, v = pcall(f, c)
	if not ok then warn("[Dialogue] " .. tostring(v)) return nil end
	return v
end

-- the actions a choice can run (NpcConfig.Actions)
local function windowOf(tk: any, fallback: string): BindableEvent?
	local w = tk.prompt:GetAttribute("Window")
	local m = player.PlayerGui:FindFirstChild(typeof(w) == "string" and w or fallback)
	local ev = m and m:FindFirstChild("SetOpen")
	return ev and ev:IsA("BindableEvent") and ev or nil
end
local branch: (name: string) -> ()
local ACTIONS: { [string]: (c: any) -> () } = {   -- c = the ctx the choice was shown on
	Window = function()   -- the keeper's own window: the shop, the boatyard
		local tk = talk
		close()
		local ev = tk and windowOf(tk, "Merchant")
		if tk and ev then ev:Fire(true, tk.prompt) end
	end,
	-- Orrin weighs the fish in your hand at once, here in the talk (2026-12-11, the user: no window, then "Again?"); the
	-- server rolls and pays (Economy "Appraise"), the fish in hand is rebuilt, and his "Appraised" branch says the result
	AppraiseHeld = function(c)
		local tk = talk
		local now = ctx().Held
		if not (tk and c.Held and now and now.Id == c.Held.Id) then menu() return end   -- (another fish in hand since the reply came up)
		local id = c.Held.Id
		rebuild = nil   -- (the rebuilt fish must not bring the old replies back mid-weigh)
		showLine(tk.spec.Talk.Weighing or "...")   -- (clears the replies: one click, one appraisal)
		Sfx.Play("Clack", nil, 0.6, 0.8)
		-- sure = it had a mutation when the reply was decided on (its warning was given): a stale view is refused by the server
		local ok, res, msg, out = pcall(function() return request:InvokeServer("Appraise", id, c.Held.Mut ~= nil) end)
		if talk ~= tk then return end
		if not ok or not res or typeof(out) ~= "table" then
			Sfx.Play("Snag", nil, 0.5)
			menu(ok and tostring(msg or "...") or "Hm? Say that again.")
			return
		end
		-- the rebuilt Tool (its Appraised count is the new one) before "Again?" reads the fish and its new fee
		local t0 = os.clock()
		while os.clock() - t0 < 3 do
			local tl = player.Character and player.Character:FindFirstChildOfClass("Tool")
			if tl and tl:GetAttribute("FishId") == id and tl:GetAttribute("Appraised") == out.After.Ap then break end
			task.wait(0.05)
		end
		if talk ~= tk then return end
		last = out
		local mu = Mutations.Get(out.After.Va)
		if out.NewShiny then CatchFX.Jingle("Legendary")
		elseif mu and out.After.Va ~= out.Before.Va then CatchFX.Jingle(MUT_JINGLE[mu.Tier] or "Rare")
		else Sfx.Play("Coin", nil, 0.6) end
		branch("Appraised")
	end,
	Close = function() close() end,
}
for name in Npc.Actions do assert(ACTIONS[name], "Dialogue: NpcConfig.Actions." .. name .. " has no code here") end

local tell: (b: any, otherwise: () -> { Reply }) -> ()
local mainReplies: () -> { Reply }

local function choices(from: { any }?, out: { Reply }, c: any)
	for _, ch in from or {} do
		if not heard[ch] and (ch.If == nil or call(ch.If, c)) then
			local text = call(ch.Ask, c)
			if typeof(text) == "string" then
				table.insert(out, { text = text, go = function()
					if ch.Do then ACTIONS[ch.Do](c)
					elseif ch.Say then
						heard[ch] = true
						tell(ch, mainReplies)
					elseif ch.Go == "Menu" then menu()
					else branch(ch.Go) end
				end })
			end
		end
	end
end
-- they say b.Say, then b.Choices come up (`otherwise` when there are none to show)
tell = function(b: any, otherwise: () -> { Reply })
	local function replies(): { Reply }
		local out = {}
		choices(b.Choices, out, ctx())
		return #out > 0 and out or otherwise()
	end
	local lines = call(b.Say, ctx())
	say(typeof(lines) == "table" and #lines > 0 and lines or { "..." }, replies())
	rebuild = replies
end
branch = function(name: string)
	local t = talk and talk.spec.Talk
	local b = t and t.Branches and t.Branches[name]
	if not b then menu() return end
	tell(b, function() return { { text = byeText, go = function() close() end } } end)   -- (never stuck)
end

local function ask(action: string): (boolean, string)
	local q = talk and talk.quest
	if not q then return false, "" end
	local ok, res, msg = pcall(function() return request:InvokeServer(action, q) end)
	if not ok then return false, "Hm? Say that again." end
	return res == true, tostring(msg or "")
end

local function jobReplies(out: { Reply })
	local q = talk and talk.quest
	local job = talk and talk.spec.Talk.Job
	if not (q and job) then return end
	local st = states[q]
	if not st then return end
	if st.S == "Open" then
		table.insert(out, { text = Npc.JobAsk, go = function()
			local offer: { Reply } = {
				{ text = Npc.JobAccept, go = function()
					local ok, msg = ask("QAccept")
					if ok then states[q] = { S = "Active" } end   -- (the server's push follows a moment later)
					menu(ok and Npc.JobTaken or msg)
				end },
				{ text = Npc.JobDecline, go = function() menu() end },
			}
			local first = table.clone(offer)
			if job.Why then table.insert(first, 2, { text = job.Why.Ask, go = function() say(job.Why.Say, offer) end }) end
			say({ job.Offer }, first)
		end })
	elseif st.S == "Locked" then
		table.insert(out, { text = Npc.JobAsk, go = function()
			local why = st.Lines and #st.Lines > 0 and (" (" .. table.concat(st.Lines, ", ") .. ")") or ""
			menu(Npc.JobLocked .. why)
		end })
	elseif st.S == "Ready" then
		table.insert(out, { text = Npc.JobDone, go = function()
			local ok, msg = ask("QClaim")
			if ok then states[q] = { S = "Done" } end
			menu(ok and job.Thanks or msg)   -- the pay itself shows as a corner notice (EconomyHUD)
		end })
	elseif st.S == "Active" then
		table.insert(out, { text = Npc.JobBusy, go = function() menu(Npc.JobWait) end })
	end
end

-- the main replies: the NPC's Menu choices, its shop, its job, its topics, goodbye
mainReplies = function(): { Reply }
	if not talk then return {} end
	local t = talk.spec.Talk
	local out: { Reply } = {}
	choices(t.Menu, out, ctx())
	if talk.shop and t.Shop then table.insert(out, { text = t.Shop, go = ACTIONS.Window }) end
	jobReplies(out)
	choices(t.Topics, out, ctx())
	table.insert(out, { text = byeText, go = function() close() end })
	return out
end

-- a greeting: mostly one that fits the moment (Greet), never the same one twice running
local function greeting(id: string, t: any, done: boolean): string
	local c, fits, plain = ctx(), {}, table.clone(t.Hello)
	for _, g in t.Greet or {} do
		local line = call(g.If, c) and call(g.Say, c)
		if typeof(line) == "string" and line ~= lastHello[id] then table.insert(fits, line) end
	end
	if done then table.insert(plain, t.Job.After) end
	local was = table.find(plain, lastHello[id])
	if was and #plain > 1 then table.remove(plain, was) end
	local from = #fits > 0 and math.random() < 0.65 and fits or plain
	lastHello[id] = from[math.random(1, #from)]
	return lastHello[id]
end

-- the main replies under `line` (nil = a greeting, or what the job still wants)
menu = function(line: string?)
	if not talk then return end
	local t = talk.spec.Talk
	if not line then
		local st = talk.quest and states[talk.quest]
		local job = t.Job
		if job and st and (st.S == "Active") then line = job.Active
		else line = greeting(talk.id, t, job ~= nil and st ~= nil and st.S == "Done") end
	end
	say({ line :: string }, mainReplies())
	rebuild = mainReplies
end

-- the fish in your hand changed mid-talk (the hotbar works while you talk): the replies of the stage on screen follow it
local refreshing = false
local function heldChanged(c: Instance)
	if refreshing or not (c:IsA("Tool") and talk and rebuild) then return end
	refreshing = true
	task.defer(function()   -- (a swap is a remove and an add: one rebuild for both)
		refreshing = false
		local rb = rebuild
		if not (talk and rb) then return end
		local r = rb()
		if typing == 0 and #queue == 0 and #after == 0 then showReplies(r) else after = r end
	end)
end
local function watchHand(ch: Model)
	ch.ChildAdded:Connect(heldChanged)
	ch.ChildRemoved:Connect(heldChanged)
end
player.CharacterAdded:Connect(watchHand)
if player.Character then watchHand(player.Character) end

-- ================================================================ open / close
local function keys(_: string, s: Enum.UserInputState, input: InputObject): Enum.ContextActionResult
	if not talk or s ~= Enum.UserInputState.Begin then return Enum.ContextActionResult.Pass end
	local digit = table.find(DIGITS, input.KeyCode)
	if #shown > 0 or digit then   -- a reply's own number answers; the other keys stay the hotbar's and the jump's
		if not (digit and shown[digit]) then return Enum.ContextActionResult.Pass end
		pick(digit)
		return Enum.ContextActionResult.Sink
	end
	goOn()
	return Enum.ContextActionResult.Sink   -- (Space's jump belongs to the talk while it lasts)
end

-- every keeper's floating name off while you talk (a neighbour's showed through the talk)
local function nameTags(on: boolean)
	for _, r in CollectionService:GetTagged("Keeper") do
		local h = r:FindFirstChild("Head")
		local tag = h and h:FindFirstChild("NameTag")
		if tag and tag:IsA("BillboardGui") then tag.Enabled = on end
	end
end

local token = 0
local restoreShot: (() -> ())? = nil

local function arrivalShot(actor: Model)
	local camera = workspace.CurrentCamera
	local root = player.Character and player.Character:FindFirstChild("HumanoidRootPart")
	if not camera or camera.CameraType ~= Enum.CameraType.Custom or not root or not root:IsA("BasePart") then return end
	local a, b = root.Position, (actor:FindFirstChild("HumanoidRootPart") :: BasePart).Position
	if (b-a).Magnitude < 1 then return end
	local axis = (b-a).Unit
	local eye = a-axis*4 + axis:Cross(Vector3.yAxis)*5 + Vector3.yAxis*2.15
	local original, fov = camera.CFrame, camera.FieldOfView
	local hidden: {ScreenGui} = {}
	for _,name in {"FishBag","TopBarButtons","EconomyHUD","FishingUI","AdminPanel","QuestTracker"} do
		local hud = player.PlayerGui:FindFirstChild(name)
		if hud and hud:IsA("ScreenGui") and hud.Enabled then
			table.insert(hidden,hud)
			hud.Enabled = false
		end
	end
	camera.CameraType = Enum.CameraType.Scriptable
	camera.CFrame = CFrame.lookAt(eye,a:Lerp(b,0.57)+Vector3.yAxis*2.85)
	camera.FieldOfView = 47
	restoreShot = function()
		if camera == workspace.CurrentCamera then
			if camera.FieldOfView == 47 then camera.FieldOfView = fov end
			if camera.CameraType == Enum.CameraType.Scriptable then
				camera.CFrame, camera.CameraType = original, Enum.CameraType.Custom
			end
		end
		for _,hud in hidden do if hud.Parent then hud.Enabled = true end end
	end
end

close = function()
	local t = talk
	if not t then return end
	talk = nil
	queue, after = {}, {}
	CAS:UnbindAction("DialogueReply")
	voice.Stop()
	clearReplies()
	if restoreShot then restoreShot() restoreShot = nil end
	t.rig:SetAttribute("Talking", nil)
	nameTags(true)
	if t.prompt then t.prompt.Enabled = true end
	if PHONE then UI.MenuShown("Dialogue", false) end
	token += 1
	typing, rebuild = 0, nil
	panel:Close()
end

local function rigFor(name: string): Model?
	for _, r in CollectionService:GetTagged("Keeper") do
		if r.Name == name and r:IsA("Model") then return r end
	end
	return nil
end

-- The first conversation gets a short push along the existing sight line. Never take over another scripted camera.
local function meetNori(rig: Model)
	local camera = workspace.CurrentCamera
	local head = rig:FindFirstChild("Head")
	if not camera or camera.CameraType ~= Enum.CameraType.Custom or not head or not head:IsA("BasePart") then return end
	local start = camera.CFrame
	local aim = head.Position - Vector3.yAxis * 0.6
	local toward = aim - start.Position
	if toward.Magnitude < 5 or start.LookVector:Dot(toward.Unit) < 0.55 then return end
	local portrait = CFrame.lookAt(start.Position + toward.Unit * math.clamp(toward.Magnitude - 9, 0, 3), aim)
	local t0 = os.clock()
	camera.CameraType = Enum.CameraType.Scriptable
	local conn: RBXScriptConnection
	conn = RunService.RenderStepped:Connect(function()
		if camera ~= workspace.CurrentCamera or camera.CameraType ~= Enum.CameraType.Scriptable then conn:Disconnect() return end
		local t = os.clock() - t0
		if t >= 3 or not talk or talk.rig ~= rig or not rig.Parent then
			conn:Disconnect()
			camera.CFrame, camera.CameraType = start, Enum.CameraType.Custom
			return
		end
		local u = math.clamp(math.min(t, 3 - t) / 1.15, 0, 1)
		camera.CFrame = start:Lerp(portrait, u * u * (3 - 2 * u))
	end)
end

local function begin(rig: Model, id: string, spec: any, prompt: ProximityPrompt?, lines: { Line }?, replies: { Reply }?)
	if talk then close() end
	UI.CloseOthers("Dialogue")
	talk = { rig = rig, prompt = prompt, id = id, spec = spec, quest = spec.Quest, shop = prompt ~= nil and prompt:GetAttribute("Merchant") ~= nil }
	byeText = Npc.Bye[math.random(1, #Npc.Bye)]
	last = nil
	heard = {}
	met[id] = (met[id] or 0) + 1
	if prompt then prompt.Enabled = false end
	nameTags(false)
	rig:SetAttribute("Talking", true)
	if id == "Nori" and player:GetAttribute("StoryStep") == "Island" and player:GetAttribute("Set_FirstShift") then meetNori(rig) end

	clearReplies()
	token += 1
	local mine = token
	panel:Open(rig,id)
	Sfx.Play("UiTab")
	-- a phone: the touch buttons and the HUD step aside (UITheme), they sat on the replies; the last reply says goodbye
	if PHONE then UI.MenuShown("Dialogue", true) end
	CAS:BindActionAtPriority("DialogueReply", keys, false, Enum.ContextActionPriority.High.Value + 100,
		table.unpack(table.move(DIGITS, 1, #DIGITS, #GO_ON + 1, table.clone(GO_ON))))
	task.delay(0.18, function()
		if token ~= mine or not talk then return end
		if lines then say(lines, replies or {{text="Goodbye.", go=close}}) else menu() end
	end)
end

new("BindableEvent", gui, {Name="StartSequence"}).Event:Connect(function(scene: any)
	if talk or not scene.rig.Parent then return end
	local replies = {}
	for _, choice in scene.choices or {} do
		table.insert(replies, {text=choice.text, go=function()
			if choice.lines then say(choice.lines, {{text=choice.finish or "Thanks!",go=close}})
			else close() end
		end})
	end
	begin(scene.rig, scene.name or scene.rig.Name, {}, nil, scene.lines, if #replies>0 then replies else nil)
	if scene.arrival then arrivalShot(scene.rig) end
end)

local function open(prompt: ProximityPrompt)
	local id = prompt:GetAttribute("Npc")
	if typeof(id) ~= "string" then return end
	local spec = Npc.Keepers[id] or Npc.ById[id]
	local rig = rigFor(id)
	if spec and rig then begin(rig,id,spec,prompt,nil,nil) end
end

new("BindableEvent", gui, { Name = "SetOpen" }).Event:Connect(function(v: any)   -- (UI.CloseOthers: another menu opened)
	if v ~= true then close() end
end)

PPS.PromptTriggered:Connect(function(p: ProximityPrompt)
	if p:GetAttribute("Npc") then open(p) end
end)

RunService.RenderStepped:Connect(function()
	local t = talk
	if not t then return end
	local cam = workspace.CurrentCamera
	local h = t.rig:FindFirstChild("Head") :: BasePart?   -- lihfolk-ignore: findfirstchild-chain (nil-checked below)
	local torso = t.rig:FindFirstChild("Torso") :: BasePart?   -- lihfolk-ignore: findfirstchild-chain (nil-checked below)
	local root = player.Character and player.Character:FindFirstChild("HumanoidRootPart") :: BasePart?   -- lihfolk-ignore: findfirstchild-chain (nil-checked below)
	local npcRoot = t.rig:FindFirstChild("HumanoidRootPart") :: BasePart?   -- lihfolk-ignore: findfirstchild-chain (nil-checked below)
	if not (cam and h and torso and root and npcRoot) or not t.rig.Parent
		or (not t.rig:GetAttribute("CastingLesson") and (root.Position - npcRoot.Position).Magnitude > Npc.Range) then
		close()
		return
	end
	if typing > 0 then
		local shownN = typeLen - typing
		local due = typeAt + 1 / Npc.TypeSpeed + (typeDelay[shownN] or 0)
		local now = os.clock()
		while typing > 0 and now >= due do
			typing -= 1
			shownN += 1
			if typeDelay[shownN-1] and typeDelay[shownN-1] > 0 then panel.portrait.beat = now end
			typeAt = due
			due = typeAt + 1 / Npc.TypeSpeed + (typeDelay[shownN] or 0)
		end

	end
	if typing == 0 then
		if panel.demo and t.rig:GetAttribute("CastingLesson") then
			-- (a lesson plays to its end; a tap skips it)
		elseif #queue > 0 then
			if os.clock() > typeAt + 1 + typeLen * 0.045 then showLine(table.remove(queue, 1) :: Line) end
		elseif #after > 0 then
			local r = after
			after = {}
			showReplies(r)
		end
	end
	panel.line.MaxVisibleGraphemes = if typing > 0 then typeLen-typing else -1
	panel.portrait.speaking = typing > 0
end)

gui.Parent = player:WaitForChild("PlayerGui")
