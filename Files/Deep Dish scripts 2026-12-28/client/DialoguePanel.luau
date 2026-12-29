-- Carved dialogue. All artwork shares a single aspect ratio inside the safe area.
local Gui = game:GetService("GuiService")
local Tween = game:GetService("TweenService")
local Portrait = require(script.Parent.DialoguePortrait)
local drawWood = require(script.Parent.DialogueWood)
local UI = require(game.ReplicatedStorage.UITheme)
local new, C = UI.New, UI.Color
local size, px, rgb = UDim2.fromScale, UDim2.fromOffset, Color3.fromRGB
local Input = game:GetService("UserInputService")
local WOOD, WOOD_LIT = rgb(72,39,24), rgb(100,56,34)
local TRIM = rgb(150,92,56)   -- the carved board's own edge, round the replies
local SEE, SEE_REPLY = 0.08, 0.2   -- how see-through the board and the replies are
local function text(parent,name,font,x,y,w,h)
	return new("TextLabel",parent,{Name=name,Position=size(x,y),Size=size(w,h),Font=font,TextColor3=C.cream,
		TextWrapped=true,TextScaled=true,Text="",BackgroundTransparency=1,TextXAlignment=Enum.TextXAlignment.Left})
end
local Panel = {}
Panel.__index = Panel

function Panel.new(gui)
	local self = setmetatable({gui=gui},Panel)
	local root = new("Frame",gui,{Name="DialogueFrame",AnchorPoint=Vector2.new(0.5,0),BackgroundTransparency=1,SelectionGroup=true})
	self.root = root
	self.wood = new("ImageLabel",root,{Name="CarvedWood",Size=size(1,1),BackgroundTransparency=1})
	drawWood(self.wood)
	self.view = new("ViewportFrame",root,{Name="Portrait",AnchorPoint=Vector2.new(0.5,1),
		Position=size(765/960,302/380),Size=size(0.60,0.98),BackgroundTransparency=1,
		Ambient=rgb(153,143,141),LightColor=rgb(255,235,210),LightDirection=Vector3.new(0.8,-1,0.75)})
	self.advance = new("ImageButton",root,{Name="Advance",AnchorPoint=Vector2.one/2,
		Position=size(154/960,325/380),BackgroundTransparency=1,Image="",AutoButtonColor=false})
	self.name = text(root,"Speaker",UI.Font.Title,0.112,0.19,0.134,0.12)
	self.line = text(root,"Line",UI.Font.Body,0.068,0.357,0.497,0.408)
	self.cap = new("UITextSizeConstraint",self.line,{MinTextSize=14,MaxTextSize=32})
	self.action = text(self.advance,"Caption",UI.Font.Label,0.18,0.05,0.76,0.89)
	self.action.TextXAlignment = Enum.TextXAlignment.Center
	self.actionCap = new("UITextSizeConstraint",self.action,{MaxTextSize=20})
	self.tap = new("ImageButton",root,{Name="Reveal",Image="",BackgroundTransparency=1,Selectable=false,
		Position=size(0.05,0.34),Size=size(0.52,0.42)})
	self.list = new("ScrollingFrame",root,{Name="Replies",Visible=false,Position=size(0.06,1.015),
		AutomaticCanvasSize=Enum.AutomaticSize.Y,CanvasSize=UDim2.new(),BackgroundTransparency=1,
		BorderSizePixel=0,ScrollBarThickness=4,ScrollBarImageColor3=C.soft})
	new("UIListLayout",self.list,{SortOrder=Enum.SortOrder.LayoutOrder,Padding=UDim.new(0,8)})
	local function lit(on) self.action.TextColor3 = if on then C.lamp else C.cream end
	self.advance.MouseEnter:Connect(function() lit(true) end)
	self.advance.MouseLeave:Connect(function() lit(false) end)
	self.advance.SelectionGained:Connect(function() lit(true) end)
	self.advance.SelectionLost:Connect(function() lit(false) end)
	self.lit = lit
	gui:GetPropertyChangedSignal("AbsoluteSize"):Connect(function() self:Layout() end)
	return self
end

function Panel:Layout()
	local screen = self.gui.AbsoluteSize
	local w = math.min(860,screen.X*0.78,math.max(495,screen.Y*0.92))
	self.root.Size = px(w,w*380/960)
	self.advance.Size = px(w*0.21,math.max(44,w*0.052))
	self.cap.MaxTextSize = math.clamp(math.round(w/28),18,29)
	self.actionCap.MaxTextSize = math.clamp(math.round(w/42),15,25)
	self.list.Size = px(w*0.68,math.max(44,screen.Y*0.93-w*386/960))
end

function Panel:Move(open)
	if self.motion then self.motion:Cancel() end
	if Gui.ReducedMotionEnabled or game.Players.LocalPlayer:GetAttribute("Set_ReduceMotion") then
		self.root.Position = size(0.5,0.035)
		self.motion = Tween:Create(self.wood,TweenInfo.new(0.14),{ImageTransparency=if open then SEE else 0.3})
		self.motion:Play()
		return
	end
	self.wood.ImageTransparency = SEE
	local hidden = UDim2.new(0.5,0,0,-self.root.Size.Y.Offset*1.25)
	local visible = size(0.5,0.035)
	if open then self.root.Position = hidden end
	self.motion = Tween:Create(self.root,TweenInfo.new(if open then 0.32 else 0.18,Enum.EasingStyle.Quart,
		if open then Enum.EasingDirection.Out else Enum.EasingDirection.In),{Position=if open then visible else hidden})
	self.motion:Play()
end

function Panel:Clear()
	self.list.Visible = false
	self.action.Text = "Continue"
	self.advance.Visible = true
	self.tap.Visible = true
	if self.demo then self.demo:Destroy() self.demo=nil end
	for _,item in self.list:GetChildren() do
		if item:IsA("TextButton") then item:Destroy() end
	end
end

function Panel:Replies(replies,pick)
	self.action.Text = ""
	self.advance.Visible, self.tap.Visible = false,false
	self.list.Visible = true
	self.list.CanvasPosition = Vector2.zero
	for i,reply in replies do
		local item = new("TextButton",self.list,{Name="Reply"..i,LayoutOrder=i,Size=UDim2.new(1,-8,0,44),
			AutomaticSize=Enum.AutomaticSize.Y,BackgroundColor3=WOOD,BackgroundTransparency=SEE_REPLY,AutoButtonColor=false,Font=UI.Font.Label,TextWrapped=true,
			TextSize=math.clamp(self.cap.MaxTextSize*0.7,16,20),TextColor3=C.cream,
			TextXAlignment=Enum.TextXAlignment.Left,Text=reply.text})
		new("UICorner",item,{CornerRadius=UDim.new(0,5)})
		local edge = UI.Stroke(item,TRIM,0,2)
		edge.BorderStrokePosition = Enum.BorderStrokePosition.Inner   -- the list clips at the row's edge
		local function lit(on)
			item.BackgroundColor3, edge.Color = if on then WOOD_LIT else WOOD, if on then C.cream else TRIM
		end
		new("UIPadding",item,{PaddingLeft=UDim.new(0,16),PaddingRight=UDim.new(0,16)})
		item.MouseEnter:Connect(function() lit(true) end)
		item.MouseLeave:Connect(function() lit(false) end)
		item.SelectionGained:Connect(function() lit(true) end)
		item.SelectionLost:Connect(function() lit(false) end)
		item.Activated:Connect(function() pick(i) end)
		if i==1 and Input:GetLastInputType().Name:match("Gamepad") then Gui.SelectedObject=item end
	end
end

function Panel:Open(actor,name)
	self.name.Text = name
	self.line.Text = ""
	if self.portrait then self.portrait:Destroy() end
	self.lit(false)
	self.gui.Enabled = true
	self:Layout()
	self.portrait = Portrait.new(self.view,actor)
	self:Move(true)
end

function Panel:Close()
	self:Move(false)
	self.motion.Completed:Once(function(state)
		if state ~= Enum.PlaybackState.Completed then return end
		self.gui.Enabled = false
		self.portrait:Destroy()
		self.portrait = nil
	end)
end

return Panel
