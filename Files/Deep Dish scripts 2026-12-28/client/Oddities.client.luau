local rs = game:GetService("ReplicatedStorage")
local ui = require(rs:WaitForChild("UITheme"))
local gui = ui.New("ScreenGui", game.Players.LocalPlayer:WaitForChild("PlayerGui"), {
	Name = "Oddities", ResetOnSpawn = false, DisplayOrder = 7,
})
local C, F = ui.Color, ui.Font
local win = ui.Window(gui, 480, 466, "Oddities", "", "Journal")
local note = ui.Label(win.Body, "", 18, C.cream, F.Body, {
	Size = UDim2.new(1,0,0,94), TextWrapped = true, TextYAlignment = Enum.TextYAlignment.Top,
})
local ledger = ui.New("Frame", win.Body, { BackgroundTransparency = 1, Position = UDim2.fromOffset(0,100), Size = UDim2.new(1,0,0,274) })
ui.New("UIListLayout", ledger, { SortOrder = Enum.SortOrder.LayoutOrder })
local function line(order, name, value, found)
	local l = ui.Label(ledger, name, 18, found and C.cream or C.mute, F.Body, { Size = UDim2.new(1,0,0,27), LayoutOrder = order })
	ui.Label(l, value, 18, found and C.cream or C.mute, F.Label, { Size = UDim2.fromScale(1,1), TextXAlignment = Enum.TextXAlignment.Right })
end
ui.New("BindableEvent",gui,{Name="SetOpen"}).Event:Connect(win.SetOpen)
rs:WaitForChild("Oddities").OnClientEvent:Connect(function(message, rows, timbers)
	ui.CloseOthers("Oddities")
	note.Text = message
	for _, l in ledger:GetChildren() do if l:IsA("TextLabel") then l:Destroy() end end
	for i, row in rows do   -- "1   Palm Cay     •••": the dots are a clue, a dash means the mark is not found yet
		local name, marks = row:match("^%d+%s+(.-)%s%s+(%S+)$")
		local found = name ~= nil and marks ~= "—"
		line(i, name or row, found and marks or "Not found", found)
	end
	line(#rows + 1, "Brinewife oak", timbers .. " of 4", timbers > 0)
	win.SetOpen(true)
end)
