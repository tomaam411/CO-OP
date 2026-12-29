-- R6 dialogue poses for the person you are talking to, in the world itself (2026-12-29: no portrait any more).
local Run = game:GetService("RunService")
local Gui = game:GetService("GuiService")
local CF, A, sin = CFrame.new, CFrame.Angles, math.sin
local Portrait = {}
Portrait.__index = Portrait

-- someone sitting stays down on their seat, hands in the lap, and talks from there (the numbers are MerchantLife's Sit)
local SIT = {CF(0,-1.5,0)*A(-0.12,0,0), CFrame.identity, A(0.75,0,-0.22), A(0.75,0,0.22)}

-- root, neck, right and left shoulder; a joint the model lacks stays nil and is skipped
local function joints(model)
	local found = {}
	for i, path in {{"HumanoidRootPart","RootJoint"},{"Torso","Neck"},{"Torso","Right Shoulder"},{"Torso","Left Shoulder"}} do
		local part = model:FindFirstChild(path[1])
		local joint = part and part:FindFirstChild(path[2])
		if joint and joint:IsA("Motor6D") then found[i] = joint end
	end
	return found
end

function Portrait.new(actor)
	local self = setmetatable({actor=actor, live=joints(actor), rest={}, poses={}, index=0, beat=-10, start=-10}, Portrait)
	for i, joint in self.live do
		local turn = joint.C0.Rotation
		self.rest[i] = if actor:GetAttribute("Pose") == "Sit" then turn:Inverse()*SIT[i]*turn else CFrame.identity
	end
	actor:SetAttribute("DialoguePose",true)
	self.connection = Run.PreSimulation:Connect(function(dt) self:Step(dt) end)
	return self
end

-- Optional cues override punctuation for authored scenes.
function Portrait:Speak(text, gesture, expression)
	self.index += 1
	self.start, self.beat = os.clock(), os.clock()
	self.gesture = gesture or (if self.index%3 == 1 then "offer" elseif self.index%3 == 2 then "explain" else "nod")
	self.expression = expression or (if text:find("?",1,true) then "curious" elseif text:find("!",1,true) then "bright" else "calm")
	self.speaking = true
end

function Portrait:Step(dt)
	if not self.actor.Parent then return end
	local now = os.clock()
	local t = now-self.start
	local breath = sin(now*1.72)
	local pulse = sin(math.pi * math.clamp((now-self.beat)/0.67,0,1))^2
	local beat = if self.speaking then pulse else 0
	local wave = if self.gesture == "wave" then math.clamp(math.min(t/0.32,(1.94-t)/0.52),0,1) else 0
	local offer = if self.gesture == "offer" then beat else 0
	local explain = if self.gesture == "explain" then beat else 0
	local tilt = if self.expression == "curious" then -0.21 elseif self.expression == "bright" then 0.14 else 0.06
	local lean = explain-offer+wave
	local gain = if Gui.ReducedMotionEnabled or game.Players.LocalPlayer:GetAttribute("Set_ReduceMotion") then 0.22 else 1
	local function apply(i, offset)
		local joint = self.live[i]
		if not (joint and joint.Parent) then return end
		local target = joint.C0.Rotation:Inverse()*offset*joint.C0.Rotation
		local pose = (self.poses[i] or self.rest[i]:Inverse()*joint.Transform):Lerp(CFrame.identity:Lerp(target,gain),1-math.exp(-dt*15))
		self.poses[i] = pose
		if not self.actor:GetAttribute("CastingLesson") then joint.Transform = self.rest[i]*pose end
	end
	apply(1, CF(0,0.024*breath,0)*A(-0.06*beat,0.14*lean,0.04*lean+0.009*breath))
	apply(2, A(-0.16*beat+0.06*wave, -0.085*lean, tilt*math.max(wave,beat)+0.018*breath))
	apply(3, A(0.06+0.95*offer+0.16*wave,0,0.045+0.21*offer-0.05*wave))
	-- Shift the R6 pivot from the torso edge to the middle of the shoulder as the hand rises.
	local lift = 0.5*wave
	apply(4, CF(-lift,0,-0.18*wave)*A(0.07+1.09*explain+0.33*offer,0,-0.08-0.42*explain-wave*(2.42+0.24*sin(13*t)))*CF(lift,0,0))
end

function Portrait:Destroy()
	self.connection:Disconnect()
	self.actor:SetAttribute("DialoguePose",nil)
	for i,joint in self.live do
		if joint.Parent then joint.Transform = self.rest[i] end
	end
end

return Portrait
