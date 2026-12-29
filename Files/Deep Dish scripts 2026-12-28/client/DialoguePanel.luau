-- The talk, floating over the person you speak to (2026-12-29, the user: "like in fisch"): their name with a small
-- marker, what they say, and numbered replies on a soft shade. No board and no portrait: the person themselves is right
-- there. Dialogue.client drives it.
local Gui = game:GetService("GuiService")
local Tween = game:GetService("TweenService")
local Run = game:GetService("RunService")
local Input = game:GetService("UserInputService")
local Portrait = require(script.Parent.DialoguePortrait)
local UI = require(game.ReplicatedStorage.UITheme)
local new, C = UI.New, UI.Color
local px = UDim2.fromOffset
local PALE = Color3.fromRGB(246,236,165)   -- numbers, prices, the marker
local WHITE = Color3.new(1,1,1)
local function face(italic)
	return Font.new("rbxasset://fonts/families/SourceSansPro.json",Enum.FontWeight.Bold,if italic then Enum.FontStyle.Italic else Enum.FontStyle.Normal)
end
local function text(parent,name,order,font,color)
	return new("TextLabel",parent,{Name=name,LayoutOrder=order,FontFace=font,TextColor3=color,TextWrapped=true,Text="",
		BackgroundTransparency=1,AutomaticSize=Enum.AutomaticSize.Y,Size=UDim2.fromScale(1,0),
		TextStrokeColor3=C.well,TextStrokeTransparency=0.35})
end
-- "Weigh it. (1,250)" -> escaped for RichText, its numbers bold and pale
local function marked(s)
	s = s:gsub("&","&amp;"):gsub("<","&lt;"):gsub(">","&gt;")
	return (s:gsub("%d[%d,]*",'<font color="#'..PALE:ToHex()..'"><b>%0</b></font>'))
end
assert(marked("Pay 1,250 & go"):find("<b>1,250</b></font> &amp; go",1,true),"[DialoguePanel] marked")

local Panel = {}
Panel.__index = Panel

function Panel.new(gui)
	local self = setmetatable({gui=gui},Panel)
	-- a point on the screen, kept over the person's head; everything hangs from it
	local root = new("Frame",gui,{Name="DialogueFrame",BackgroundTransparency=1,SelectionGroup=true})
	self.root = root
	self.said = new("Frame",root,{Name="Said",AnchorPoint=Vector2.new(0.5,1),BackgroundTransparency=1})
	self.name = text(self.said,"Speaker",1,face(true),C.cream)
	local mark = new("Frame",self.said,{Name="Marker",AnchorPoint=Vector2.new(0.5,1),BackgroundTransparency=1,Size=px(20,16)})
	self.mark = mark
	for i = 0,8 do   -- a small triangle pointing down
		new("Frame",mark,{AnchorPoint=Vector2.new(0.5,0),Position=UDim2.new(0.5,0,0,i),Size=px(18-i*2,1),BackgroundColor3=PALE})
	end
	self.line = text(self.said,"Line",3,Font.fromEnum(UI.Font.Body),WHITE)
	-- the words fill a tall box from its bottom; Follow measures them (an automatic height left out the second row)
	self.line.AutomaticSize, self.line.Size, self.line.TextYAlignment = Enum.AutomaticSize.None, UDim2.fromScale(1,1), Enum.TextYAlignment.Bottom
	self.name.AnchorPoint = Vector2.new(0,1)
	self.tap = new("ImageButton",root,{Name="Reveal",Image="",BackgroundTransparency=1,Selectable=false,AnchorPoint=Vector2.new(0.5,1)})
	self.shade = new("Frame",root,{Name="Shade",BackgroundColor3=Color3.new(),Visible=false,ZIndex=0})
	new("UIGradient",self.shade,{Transparency=NumberSequence.new({NumberSequenceKeypoint.new(0,1),
		NumberSequenceKeypoint.new(0.3,0.5),NumberSequenceKeypoint.new(0.6,0.55),NumberSequenceKeypoint.new(1,1)})})
	self.list = new("ScrollingFrame",root,{Name="Replies",Visible=false,AutomaticCanvasSize=Enum.AutomaticSize.Y,CanvasSize=UDim2.new(),
		BackgroundTransparency=1,BorderSizePixel=0,ScrollBarThickness=4,ScrollBarImageColor3=PALE})
	self.rows = new("UIListLayout",self.list,{SortOrder=Enum.SortOrder.LayoutOrder})
	gui:GetPropertyChangedSignal("AbsoluteSize"):Connect(function() self:Layout() end)
	return self
end

function Panel:Layout()
	local screen = self.gui.AbsoluteSize
	local t = math.clamp(math.round(screen.Y*0.031),17,30)
	self.size = t
	self.width = math.min(screen.X*0.62,t*26)
	self.said.Size = px(self.width,t*12)
	self.name.TextSize, self.line.TextSize = t+2, t
	self.left = -math.min(self.width*0.5,t*12.5)
	self.list.Position = px(self.left,8)
end

-- keeps the talk over the person, and all of it on the screen
function Panel:Follow()
	local screen, camera = self.gui.AbsoluteSize, workspace.CurrentCamera
	local root = self.actor:FindFirstChild("HumanoidRootPart")
	if not root then return end
	local words = self.line.TextBounds.Y
	self.mark.Position = UDim2.new(0.5,0,1,-words-2)
	self.name.Position = UDim2.new(0,0,1,-words-22)
	local said = words+24+self.size
	local rows = math.min(self.rows.AbsoluteContentSize.Y,screen.Y*0.5)
	self.tap.Size = px(self.width,said)
	self.list.Size = px(self.width,rows)
	self.shade.Position, self.shade.Size = px(self.left-self.width*0.15,4), px(self.width*1.1,rows+8)
	local v = camera:WorldToViewportPoint(root.Position+Vector3.yAxis*self.top)
	if v.Z <= 0 then return end   -- behind you: it stays where it was
	local at = Vector2.new(v.X,v.Y)-Gui:GetGuiInset()-self.gui.AbsolutePosition
	local below = (if self.list.Visible then rows else 0)+100   -- the hotbar's room
	self.root.Position = px(math.round(math.clamp(at.X,self.width*0.5+12,math.max(self.width*0.5+12,screen.X-self.width-self.left-12))),
		math.round(math.clamp(at.Y,said+8,math.max(said+8,screen.Y-below))))
end

function Panel:Clear()
	self.list.Visible, self.shade.Visible = false,false
	self.tap.Visible = true
	if self.demo then self.demo:Destroy() self.demo=nil end
	for _,item in self.list:GetChildren() do
		if item:IsA("TextButton") then item:Destroy() end
	end
end

function Panel:Replies(replies,pick)
	self.tap.Visible = false
	self.list.Visible, self.shade.Visible = true,true
	self.list.CanvasPosition = Vector2.zero
	local t = self.size
	local rowH = if UI.IsPhone() then 40 else math.round(t*1.32)
	for i,reply in replies do
		local item = new("TextButton",self.list,{Name="Reply"..i,LayoutOrder=i,Size=UDim2.new(1,-8,0,rowH),Text="",
			BackgroundTransparency=1,AutoButtonColor=false})
		local number = text(item,"Number",1,face(),PALE)
		number.Text, number.TextSize, number.AutomaticSize = i..".",math.round(t*0.8),Enum.AutomaticSize.None
		number.Size, number.TextXAlignment = px(t*1.3,rowH), Enum.TextXAlignment.Right
		local says = text(item,"Text",2,Font.fromEnum(UI.Font.Body),WHITE)
		says.RichText, says.TextSize, says.TextXAlignment = true,t,Enum.TextXAlignment.Left
		says.Text = '["'..marked(reply.text)..'"]'
		says.AutomaticSize = Enum.AutomaticSize.None
		says.Size = px(self.width-t*2.8,rowH*4)
		local h = math.max(rowH,says.TextBounds.Y+rowH-t*1.2)
		says.Size, item.Size = px(self.width-t*2.8,h), UDim2.new(1,-8,0,h)
		local rest, out = px(t*1.55,0), px(t*2.4,0)
		says.Position = rest
		local function lit(on)
			Tween:Create(says,TweenInfo.new(0.12,Enum.EasingStyle.Quad),{Position=if on then out else rest}):Play()
		end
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
	if self.portrait then self:Close() end
	self.actor = actor
	-- over the hat of someone standing or sitting; taken once, so a nod does not shake the words
	local root, head = actor:FindFirstChild("HumanoidRootPart"), actor:FindFirstChild("Head")
	self.top = (if root and head then head.Position.Y-root.Position.Y else 1.5)+1.5
	self:Layout()
	self.root.Position = UDim2.fromScale(0.5,0.4)
	self.portrait = Portrait.new(actor)
	self.following = Run.RenderStepped:Connect(function() self:Follow() end)
	self.gui.Enabled = true
end

function Panel:Close()
	self.gui.Enabled = false
	if not self.portrait then return end
	self.following:Disconnect()
	self.portrait:Destroy()
	self.portrait = nil
end

return Panel
