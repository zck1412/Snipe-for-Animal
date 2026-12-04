-- Zck Hub | Snipe For Animals Studio (macOS Translucent Glass UI, Filters, Caught Banner & Adaptive Loop)
-- PlaceId: 134649509355224

if type(_G.__SFA_SHUTDOWN) == "function" then
	pcall(_G.__SFA_SHUTDOWN)
end

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local CoreGui = game:GetService("CoreGui")
local VirtualUser = game:GetService("VirtualUser")
local UserInputService = game:GetService("UserInputService")
local TweenService = game:GetService("TweenService")

local LocalPlayer = Players.LocalPlayer
local PlayerGui = LocalPlayer:WaitForChild("PlayerGui")
local Remotes = ReplicatedStorage:WaitForChild("Remotes")
local Shared = ReplicatedStorage:WaitForChild("Shared")

local function safeRequire(m)
	if not m then return nil end
	local ok, res = pcall(require, m)
	return ok and res or nil
end

local GunShop = safeRequire(Shared:FindFirstChild("GunShop"))
local FarmConfig = safeRequire(Shared:FindFirstChild("Farm"))
local AfkStationCfg = safeRequire(Shared:FindFirstChild("AfkStation"))
local CreatureIndex = safeRequire(Shared:FindFirstChild("Creatures") and Shared.Creatures:FindFirstChild("Data") and Shared.Creatures.Data:FindFirstChild("Index"))

local TIER_RANK = {
	Common = 1, Uncommon = 2, Rare = 3, Epic = 4, Legendary = 5, Mythic = 6, Secret = 7, Cosmic = 7
}
local TIER_BY_NAME = {}
if type(CreatureIndex) == "table" then
	for _, entry in pairs(CreatureIndex) do
		if type(entry) == "table" and entry.name and entry.tier then
			TIER_BY_NAME[entry.name] = entry.tier
		end
	end
end

local SIZE_OPTIONS = {
	{ label = "Any Size", min = 0 },
	{ label = "Big (2+)", min = 2 },
	{ label = "Large (3+)", min = 3 },
	{ label = "Huge (5+)", min = 5 },
	{ label = "Massive (10+)", min = 10 },
	{ label = "Gigantic (20+)", min = 20 },
	{ label = "Colossal (30+)", min = 30 },
}
local PRIORITY_OPTIONS = { "Best Tier+Mut", "Mutated First", "Highest Size", "Nearest" }

local THEME = {
	bg = Color3.fromRGB(18, 20, 27),
	panel = Color3.fromRGB(24, 27, 36),
	card = Color3.fromRGB(30, 34, 46),
	control = Color3.fromRGB(44, 49, 64),
	controlHover = Color3.fromRGB(56, 63, 82),
	text = Color3.fromRGB(244, 246, 252),
	subtext = Color3.fromRGB(152, 162, 182),
	border = Color3.fromRGB(255, 255, 255),
	accent = Color3.fromRGB(10, 132, 255),
	accentSoft = Color3.fromRGB(45, 156, 255),
	green = Color3.fromRGB(40, 200, 64),
	red = Color3.fromRGB(255, 95, 87),
	amber = Color3.fromRGB(254, 188, 46),
	purple = Color3.fromRGB(175, 122, 255),
}

local state = {
	running = true,
	minimized = false,
	activeTab = "Farm",
	autoSnipe = false,
	snipeDelay = 0.25,
	autoAfkTrain = false,
	autoAfkUpgrade = false,
	autoBuyGun = false,
	autoUpgradeFarm = false,
	autoEquipBest = false,
	autoSellAll = false,
	autoClaimBounty = true,
	autoFreeChest = true,
	antiAfk = true,
	-- Filters
	filterTiers = {}, -- empty = All
	filterMutations = {}, -- empty = All
	filterMinSizeIdx = 1,
	filterPriorityIdx = 1,
	filterFallbackAny = true,
	-- Runtime tracking
	lastShotInfo = nil,
	lastCaughtText = "None yet",
	lastAfkBoost = 0,
	lastUpgradeCheck = 0,
	lastPetCheck = 0,
	lastChestCheck = 0,
	lastGunFailAt = 0,
	loopPhase = "snipe",
	loopPhaseStart = os.clock(),
	loopCycles = 0,
	connections = {},
}

_G.__SFA_SHUTDOWN = function()
	state.running = false
	for _, c in ipairs(state.connections) do
		pcall(function() c:Disconnect() end)
	end
	table.clear(state.connections)
	for _, parent in ipairs({ PlayerGui, CoreGui }) do
		local g = parent:FindFirstChild("SnipeForAnimalsUI")
		if g then pcall(function() g:Destroy() end) end
	end
end

table.insert(state.connections, LocalPlayer.Idled:Connect(function()
	if state.antiAfk then
		pcall(function()
			VirtualUser:CaptureController()
			VirtualUser:ClickButton2(Vector2.new())
		end)
	end
end))

local function fmtNum(n)
	n = tonumber(n) or 0
	if n >= 1e15 then return string.format("%.2fQa", n / 1e15)
	elseif n >= 1e12 then return string.format("%.2fT", n / 1e12)
	elseif n >= 1e9 then return string.format("%.2fB", n / 1e9)
	elseif n >= 1e6 then return string.format("%.2fM", n / 1e6)
	elseif n >= 1e3 then return string.format("%.1fK", n / 1e3) end
	return tostring(math.floor(n))
end

local function getHRP()
	local ch = LocalPlayer.Character
	return ch and ch:FindFirstChild("HumanoidRootPart")
end

local function moveTo(pos)
	local hrp = getHRP()
	if hrp and pos then
		hrp.CFrame = CFrame.new(pos)
	end
end

local function getMaxReachZ()
	local rw = workspace:FindFirstChild("ReachWall")
	if rw and rw:IsA("BasePart") then
		return rw.Position.Z
	end
	return 300
end

local function getOptimalCycleDurations(stage)
	local stg = tonumber(stage) or 1
	if stg <= 4 then
		return 10, 12
	elseif stg <= 8 then
		return 12, 15
	else
		return 15, 20
	end
end

local function matchesFilters(m)
	local tier = TIER_BY_NAME[m.Name] or "Common"
	if next(state.filterTiers) ~= nil and not state.filterTiers[tier] then
		return false
	end
	local mut = m:GetAttribute("Mutation")
	local mutKey = (mut and mut ~= "" and mut ~= "None") and tostring(mut) or "Normal"
	if next(state.filterMutations) ~= nil and not state.filterMutations[mutKey] then
		return false
	end
	local minSz = SIZE_OPTIONS[state.filterMinSizeIdx].min or 0
	local sz = tonumber(m:GetAttribute("Size")) or tonumber(m:GetAttribute("Scale")) or 1
	if minSz > 0 and sz < minSz then
		return false
	end
	return true
end

local function scoreTarget(m, piv, hrpPos)
	local prio = PRIORITY_OPTIONS[state.filterPriorityIdx]
	local tier = TIER_BY_NAME[m.Name] or "Common"
	local tRank = TIER_RANK[tier] or 1
	local mut = m:GetAttribute("Mutation")
	local hasMut = (mut and mut ~= "" and mut ~= "None") and 1 or 0
	local sz = tonumber(m:GetAttribute("Size")) or tonumber(m:GetAttribute("Scale")) or 1
	local stud = tonumber(m:GetAttribute("Stud")) or 0
	if prio == "Mutated First" then
		return hasMut * 1000 + tRank * 50 + sz * 5 + stud
	elseif prio == "Highest Size" then
		return sz * 1000 + hasMut * 50 + tRank * 10 + stud
	elseif prio == "Nearest" then
		local dist = hrpPos and (piv - hrpPos).Magnitude or piv.Z
		return 100000 - dist
	else -- Best Tier+Mut
		return tRank * 1000 + hasMut * 200 + sz * 10 + stud
	end
end

local function stepAutoSnipe(statusLbl)
	if LocalPlayer:GetAttribute("OnScopeLine") ~= true then
		local sp = workspace:FindFirstChild("Spawn")
		local sl = sp and sp:FindFirstChild("ScopeLine")
		if sl then
			local p = sl:IsA("Model") and sl:GetPivot().Position or (sl:IsA("BasePart") and sl.Position)
			if p then
				moveTo(p + Vector3.new(0, 4, 2))
				task.wait(0.25)
			end
		end
	end
	if LocalPlayer:GetAttribute("OnScopeLine") ~= true then
		if statusLbl then statusLbl.Text = "  Moving to ScopeLine..." end
		return
	end
	local hv = workspace:FindFirstChild("HerdView")
	local hs = Remotes:FindFirstChild("HerdShoot")
	if not hv or not hs then return end

	local maxZ = getMaxReachZ()
	local hrp = getHRP()
	local hrpPos = hrp and hrp.Position
	local bestM, bestScore = nil, -math.huge
	local fbM, fbScore = nil, -math.huge

	for _, m in ipairs(hv:GetChildren()) do
		if m:IsA("Model") then
			local hid = m:GetAttribute("HerdId")
			if hid then
				local okP, piv = pcall(function() return m:GetPivot().Position end)
				if okP and piv and piv.Z <= maxZ then
					local sc = scoreTarget(m, piv, hrpPos)
					if matchesFilters(m) then
						if sc > bestScore then bestScore = sc bestM = m end
					elseif state.filterFallbackAny then
						if sc > fbScore then fbScore = sc fbM = m end
					end
				end
			end
		end
	end

	local chosen = bestM or fbM
	if chosen then
		local hid = chosen:GetAttribute("HerdId")
		local mut = chosen:GetAttribute("Mutation")
		local tier = TIER_BY_NAME[chosen.Name] or "?"
		state.lastShotInfo = {
			name = chosen.Name,
			tier = tier,
			mut = (mut and mut ~= "" and mut ~= "None") and tostring(mut) or nil,
		}
		if statusLbl then
			statusLbl.Text = string.format("  Sniping [%s]: %s", tier, chosen.Name)
		end
		pcall(function() hs:FireServer(hid) end)
	elseif statusLbl then
		statusLbl.Text = "  Waiting for matching animals..."
	end
end

local function stepAutoAfk(statusLbl)
	local uidStr = tostring(LocalPlayer.UserId)
	local stFolder = workspace:FindFirstChild("AfkStations")
	local mySt = stFolder and stFolder:FindFirstChild(uidStr)
	if mySt then
		local hrp = getHRP()
		local stPos = mySt:IsA("Model") and mySt:GetPivot().Position or (mySt:IsA("BasePart") and mySt.Position)
		if hrp and stPos and (hrp.Position - stPos).Magnitude > 14 then
			moveTo(stPos + Vector3.new(0, 4, 0))
			task.wait(0.25)
		end
	end
	if (os.clock() - state.lastAfkBoost) >= 2.6 then
		state.lastAfkBoost = os.clock()
		local ab = Remotes:FindFirstChild("AfkBoost")
		if ab then pcall(function() ab:FireServer() end) end
		if statusLbl and not state.autoSnipe then
			statusLbl.Text = "  AFK Training + 2x Boost"
		end
	end
end

local function tryTeleportBuyBestGun(statusLbl)
	if not state.autoBuyGun or not GunShop or not GunShop.Guns then return end
	if (os.clock() - state.lastGunFailAt) < 30 then return end
	local money = tonumber(LocalPlayer:GetAttribute("Money")) or 0
	local owned = (GunShop.owned and GunShop.owned(LocalPlayer)) or {}
	local curGun = tonumber(LocalPlayer:GetAttribute("GunId")) or 1
	local buyR = Remotes:FindFirstChild("GunShopBuy")
	local eqR = Remotes:FindFirstChild("GunShopEquip")
	local bestOwned, bestBuy, bestBuyPrice = curGun, nil, -1

	for _, g in pairs(GunShop.Guns) do
		local gid, price = tonumber(g[1]), tonumber(g[4]) or 0
		if gid then
			if owned[gid] and gid > bestOwned then
				bestOwned = gid
			elseif not owned[gid] and money >= price and price >= bestBuyPrice then
				bestBuyPrice = price
				bestBuy = gid
			end
		end
	end

	if bestOwned > curGun and eqR then
		pcall(function() eqR:FireServer(bestOwned) end)
	end
	if not bestBuy or not buyR then return end

	local sp = workspace:FindFirstChild("Spawn")
	local gs = sp and sp:FindFirstChild("GunShop")
	local pad = gs and gs:FindFirstChild("GunShopPad")
	if pad then
		local p = pad:IsA("BasePart") and pad.Position or pad:GetPivot().Position
		moveTo(p + Vector3.new(0, 3, 0))
		task.wait(0.35)
	end

	local bought = false
	for attempt = 1, 5 do
		if statusLbl then statusLbl.Text = string.format("  Buying Gun #%d (%d/5)...", bestBuy, attempt) end
		pcall(function() buyR:FireServer(bestBuy) end)
		task.wait(0.25)
		local ownedNow = (GunShop.owned and GunShop.owned(LocalPlayer)) or {}
		if ownedNow[bestBuy] then
			bought = true
			if eqR then pcall(function() eqR:FireServer(bestBuy) end) end
			break
		end
	end
	if not bought then
		state.lastGunFailAt = os.clock()
	end
end

local function stepUpgrades()
	local money = tonumber(LocalPlayer:GetAttribute("Money")) or 0
	if state.autoUpgradeFarm and FarmConfig and FarmConfig.Prices then
		local fLv = tonumber(LocalPlayer:GetAttribute("FarmLevel")) or 1
		local nextPrice = FarmConfig.Prices[fLv + 1] or FarmConfig.Prices[tostring(fLv + 1)]
		if nextPrice and money >= nextPrice then
			local fu = Remotes:FindFirstChild("FarmUpgrade")
			if fu then pcall(function() fu:FireServer() end) end
		end
	end

	if state.autoAfkUpgrade and AfkStationCfg and AfkStationCfg.Levels then
		local aLv = tonumber(LocalPlayer:GetAttribute("AfkTargetLevel")) or 1
		local nextCfg = AfkStationCfg.Levels[aLv + 1] or AfkStationCfg.Levels[tostring(aLv + 1)]
		if nextCfg and nextCfg.Price and money >= nextCfg.Price then
			local au = Remotes:FindFirstChild("AfkUpgrade")
			if au then pcall(function() au:FireServer() end) end
		end
	end
end

-- UI Helpers (Zck Hub macOS Translucent Glass)
local function addCorner(inst, r)
	local c = Instance.new("UICorner", inst)
	c.CornerRadius = UDim.new(0, r or 8)
	return c
end

local function addStroke(inst, col, th, trans)
	local s = Instance.new("UIStroke", inst)
	s.Color = col or THEME.border
	s.Thickness = th or 1
	s.Transparency = trans ~= nil and trans or 0.88
	s.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
	return s
end

local function uiTween(inst, dur, props)
	local tw = TweenService:Create(inst, TweenInfo.new(dur or 0.14, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), props)
	tw:Play()
	return tw
end

local function mkLbl(parent, pos, size, text, col, sz, wrap, font)
	local l = Instance.new("TextLabel", parent)
	l.Position, l.Size = pos, size
	l.BackgroundTransparency = 1
	l.Text = text or ""
	l.TextColor3 = col or THEME.text
	l.TextSize = sz or 12
	l.Font = font or Enum.Font.GothamMedium
	l.TextWrapped = wrap == true
	l.TextXAlignment = Enum.TextXAlignment.Left
	return l
end

local function createCard(parent, pos, size)
	local f = Instance.new("Frame", parent)
	f.Position, f.Size = pos, size
	f.BackgroundColor3 = THEME.card
	f.BackgroundTransparency = 0.30
	f.BorderSizePixel = 0
	addCorner(f, 10)
	addStroke(f, THEME.border, 1, 0.88)
	return f
end

local function createToggleRow(parent, titleText, pos, size, initVal, accentCol, onChange)
	local row = Instance.new("TextButton", parent)
	row.Position, row.Size = pos, size
	row.BackgroundColor3 = THEME.control
	row.BackgroundTransparency = 0.24
	row.BorderSizePixel = 0
	row.Text = ""
	row.AutoButtonColor = false
	addCorner(row, 7)
	addStroke(row, THEME.border, 1, 0.91)

	local dot = Instance.new("Frame", row)
	dot.Size = UDim2.fromOffset(7, 7)
	dot.Position = UDim2.new(0, 10, 0.5, -3)
	dot.BorderSizePixel = 0
	addCorner(dot, 99)

	local lbl = mkLbl(row, UDim2.fromOffset(22, 0), UDim2.new(1, -68, 1, 0), titleText, THEME.text, 11, false, Enum.Font.GothamSemibold)
	lbl.TextTruncate = Enum.TextTruncate.AtEnd

	local pill = Instance.new("Frame", row)
	pill.Size = UDim2.fromOffset(36, 18)
	pill.Position = UDim2.new(1, -44, 0.5, -9)
	pill.BorderSizePixel = 0
	addCorner(pill, 99)

	local knob = Instance.new("Frame", pill)
	knob.Size = UDim2.fromOffset(14, 14)
	knob.BackgroundColor3 = Color3.fromRGB(250, 252, 255)
	knob.BorderSizePixel = 0
	addCorner(knob, 99)

	local val = initVal
	local function refresh(anim)
		local col = val and (accentCol or THEME.green) or Color3.fromRGB(70, 76, 94)
		local kPos = val and UDim2.fromOffset(20, 2) or UDim2.fromOffset(2, 2)
		dot.BackgroundColor3 = val and (accentCol or THEME.green) or THEME.subtext
		lbl.TextColor3 = val and THEME.text or THEME.subtext
		if anim then
			uiTween(pill, 0.14, { BackgroundColor3 = col })
			uiTween(knob, 0.14, { Position = kPos })
		else
			pill.BackgroundColor3 = col
			knob.Position = kPos
		end
	end
	refresh(false)

	row.MouseEnter:Connect(function() uiTween(row, 0.12, { BackgroundColor3 = THEME.controlHover }) end)
	row.MouseLeave:Connect(function() uiTween(row, 0.12, { BackgroundColor3 = THEME.control }) end)
	row.MouseButton1Click:Connect(function()
		val = not val
		refresh(true)
		onChange(val)
	end)
	return row, function() refresh(true) end
end

local function createChip(parent, text, pos, size, isActiveFn, onClick)
	local btn = Instance.new("TextButton", parent)
	btn.Position, btn.Size = pos, size
	btn.BorderSizePixel = 0
	btn.Text = text
	btn.Font = Enum.Font.GothamBold
	btn.TextSize = 10
	btn.AutoButtonColor = false
	addCorner(btn, 7)
	local st = addStroke(btn, THEME.border, 1, 0.90)
	local function paint()
		local on = isActiveFn()
		uiTween(btn, 0.12, {
			BackgroundColor3 = on and THEME.accent or THEME.control,
			BackgroundTransparency = on and 0.18 or 0.28,
		})
		btn.TextColor3 = on and Color3.new(1, 1, 1) or THEME.subtext
		st.Color = on and THEME.accentSoft or THEME.border
		st.Transparency = on and 0.55 or 0.90
	end
	paint()
	btn.MouseButton1Click:Connect(function()
		onClick()
		paint()
	end)
	return btn, paint
end

-- Build Zck Hub macOS Translucent Window
local gui = Instance.new("ScreenGui")
gui.Name = "SnipeForAnimalsUI"
gui.ResetOnSpawn = false
gui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
pcall(function() gui.Parent = CoreGui end)
if not gui.Parent then gui.Parent = PlayerGui end

local win = Instance.new("Frame", gui)
win.Size = UDim2.fromOffset(548, 396)
win.Position = UDim2.new(0.03, 0, 0.2, 0)
win.BackgroundColor3 = THEME.bg
win.BackgroundTransparency = 0.16
win.BorderSizePixel = 0
win.ClipsDescendants = true
addCorner(win, 14)
addStroke(win, THEME.border, 1, 0.84)
do
	local grad = Instance.new("UIGradient", win)
	grad.Color = ColorSequence.new(Color3.fromRGB(32, 36, 48), Color3.fromRGB(14, 16, 22))
	grad.Rotation = 135
end

local header = Instance.new("Frame", win)
header.Size = UDim2.new(1, 0, 0, 38)
header.BackgroundColor3 = Color3.fromRGB(255, 255, 255)
header.BackgroundTransparency = 0.96
header.BorderSizePixel = 0
local headerDiv = Instance.new("Frame", header)
headerDiv.Position, headerDiv.Size = UDim2.new(0, 0, 1, -1), UDim2.new(1, 0, 0, 1)
headerDiv.BackgroundColor3, headerDiv.BackgroundTransparency, headerDiv.BorderSizePixel = THEME.border, 0.90, 0

local function mkTrafficDot(xPos, col, glyph)
	local d = Instance.new("TextButton", header)
	d.Size, d.Position = UDim2.fromOffset(12, 12), UDim2.fromOffset(xPos, 13)
	d.BackgroundColor3, d.Text, d.TextColor3 = col, "", Color3.fromRGB(30, 18, 18)
	d.Font, d.TextSize, d.AutoButtonColor = Enum.Font.GothamBold, 9, false
	addCorner(d, 99)
	addStroke(d, Color3.fromRGB(0, 0, 0), 1, 0.78)
	d.MouseEnter:Connect(function() d.Text = glyph end)
	d.MouseLeave:Connect(function() d.Text = "" end)
	return d
end
local closeBtn = mkTrafficDot(14, THEME.red, "x")
local minBtn = mkTrafficDot(34, THEME.amber, "-")
local glassBtn = mkTrafficDot(54, THEME.green, "+")

mkLbl(header, UDim2.fromOffset(76, 0), UDim2.new(1, -150, 1, 0), "Zck Hub | Snipe For Animals", THEME.text, 13, false, Enum.Font.GothamBold)
mkLbl(header, UDim2.new(1, -86, 0, 0), UDim2.fromOffset(76, 38), "RightShift", THEME.subtext, 10, false, Enum.Font.GothamMedium).TextXAlignment = Enum.TextXAlignment.Right

local sidebar
local highGlass = false
closeBtn.MouseButton1Click:Connect(function() _G.__SFA_SHUTDOWN() end)
minBtn.MouseButton1Click:Connect(function()
	state.minimized = not state.minimized
	uiTween(win, 0.16, { Size = state.minimized and UDim2.fromOffset(548, 38) or UDim2.fromOffset(548, 396) })
end)
glassBtn.MouseButton1Click:Connect(function()
	highGlass = not highGlass
	uiTween(win, 0.16, { BackgroundTransparency = highGlass and 0.30 or 0.16 })
	if sidebar then uiTween(sidebar, 0.16, { BackgroundTransparency = highGlass and 0.42 or 0.28 }) end
end)

table.insert(state.connections, UserInputService.InputBegan:Connect(function(inp, gpe)
	if not gpe and inp.KeyCode == Enum.KeyCode.RightShift then
		gui.Enabled = not gui.Enabled
	end
end))

do
	local dragging, dragStart, startPos
	table.insert(state.connections, header.InputBegan:Connect(function(inp)
		if inp.UserInputType == Enum.UserInputType.MouseButton1 then
			dragging = true
			dragStart = inp.Position
			startPos = win.Position
		end
	end))
	table.insert(state.connections, UserInputService.InputChanged:Connect(function(inp)
		if dragging and inp.UserInputType == Enum.UserInputType.MouseMovement then
			local d = inp.Position - dragStart
			win.Position = UDim2.new(startPos.X.Scale, startPos.X.Offset + d.X, startPos.Y.Scale, startPos.Y.Offset + d.Y)
		end
	end))
	table.insert(state.connections, UserInputService.InputEnded:Connect(function(inp)
		if inp.UserInputType == Enum.UserInputType.MouseButton1 then dragging = false end
	end))
end

-- Prominent Live Caught Banner (frosted emerald glass right below header)
local caughtBanner = mkLbl(win, UDim2.fromOffset(10, 44), UDim2.new(1, -20, 0, 32), "  LAST CAUGHT: Ready (Total: " .. tostring(LocalPlayer:GetAttribute("Caught") or 0) .. ")", Color3.fromRGB(115, 240, 160), 13, false, Enum.Font.GothamBold)
caughtBanner.BackgroundTransparency = 0.26
caughtBanner.BackgroundColor3 = Color3.fromRGB(20, 54, 36)
addCorner(caughtBanner, 8)
addStroke(caughtBanner, THEME.green, 1, 0.55)

table.insert(state.connections, LocalPlayer:GetAttributeChangedSignal("Caught"):Connect(function()
	local total = LocalPlayer:GetAttribute("Caught") or 0
	local info = state.lastShotInfo
	if info then
		local mutStr = info.mut and ("[" .. info.mut .. "] ") or ""
		state.lastCaughtText = string.format("  CAUGHT: %s%s (%s) | Total: %s", mutStr, info.name, info.tier, tostring(total))
	else
		state.lastCaughtText = "  CAUGHT! Total: " .. tostring(total)
	end
	caughtBanner.Text = state.lastCaughtText
end))

-- Left Sidebar
sidebar = Instance.new("Frame", win)
sidebar.Position = UDim2.fromOffset(10, 82)
sidebar.Size = UDim2.new(0, 108, 1, -120)
sidebar.BackgroundColor3 = THEME.panel
sidebar.BackgroundTransparency = 0.28
sidebar.BorderSizePixel = 0
addCorner(sidebar, 10)
addStroke(sidebar, THEME.border, 1, 0.88)

-- Content Area
local content = Instance.new("Frame", win)
content.Position = UDim2.fromOffset(126, 82)
content.Size = UDim2.new(1, -136, 1, -120)
content.BackgroundTransparency = 1

-- Bottom Status Capsule
local statusBadge = mkLbl(win, UDim2.new(0, 10, 1, -30), UDim2.new(1, -20, 0, 22), "  Status: Idle", THEME.text, 11, false, Enum.Font.GothamSemibold)
statusBadge.BackgroundTransparency = 0.30
statusBadge.BackgroundColor3 = THEME.control
statusBadge.TextTruncate = Enum.TextTruncate.AtEnd
addCorner(statusBadge, 8)
addStroke(statusBadge, THEME.border, 1, 0.88)

local pages, tabBtns, tabStrokes = {}, {}, {}
local function makeTab(name, order)
	local btn = Instance.new("TextButton", sidebar)
	btn.Position = UDim2.fromOffset(6, 8 + (order - 1) * 35)
	btn.Size = UDim2.new(1, -12, 0, 30)
	btn.BackgroundColor3 = THEME.control
	btn.BackgroundTransparency = 0.58
	btn.BorderSizePixel = 0
	btn.Text = name
	btn.Font = Enum.Font.GothamSemibold
	btn.TextSize = 11
	btn.TextColor3 = THEME.subtext
	btn.AutoButtonColor = false
	addCorner(btn, 7)
	tabStrokes[name] = addStroke(btn, THEME.border, 1, 1)

	local page = Instance.new("Frame", content)
	page.Size = UDim2.fromScale(1, 1)
	page.BackgroundTransparency = 1
	page.Visible = false

	pages[name] = page
	tabBtns[name] = btn
	btn.MouseButton1Click:Connect(function()
		state.activeTab = name
		for k, p in pairs(pages) do
			local on = (k == name)
			p.Visible = on
			uiTween(tabBtns[k], 0.14, {
				BackgroundColor3 = on and THEME.accent or THEME.control,
				BackgroundTransparency = on and 0.18 or 0.58,
			})
			tabBtns[k].TextColor3 = on and THEME.text or THEME.subtext
			tabBtns[k].Font = on and Enum.Font.GothamBold or Enum.Font.GothamSemibold
			tabStrokes[k].Color = on and THEME.accentSoft or THEME.border
			tabStrokes[k].Transparency = on and 0.55 or 1
		end
	end)
	return page
end

local farmPage = makeTab("Farm", 1)
local filterPage = makeTab("Filter", 2)
local upgPage = makeTab("Upgrades", 3)
local statsPage = makeTab("Stats", 4)

pages.Farm.Visible = true
tabBtns.Farm.BackgroundColor3 = THEME.accent
tabBtns.Farm.BackgroundTransparency = 0.18
tabBtns.Farm.TextColor3 = THEME.text
tabBtns.Farm.Font = Enum.Font.GothamBold
tabStrokes.Farm.Color = THEME.accentSoft
tabStrokes.Farm.Transparency = 0.55

-- FARM TAB
local fL = createCard(farmPage, UDim2.fromOffset(0, 0), UDim2.new(0.5, -4, 1, 0))
local fR = createCard(farmPage, UDim2.new(0.5, 4, 0, 0), UDim2.new(0.5, -4, 1, 0))

mkLbl(fL, UDim2.fromOffset(10, 6), UDim2.new(1, -20, 0, 18), "Combat & Training", THEME.accent, 11, false, Enum.Font.GothamBold)
createToggleRow(fL, "Auto Snipe", UDim2.fromOffset(8, 28), UDim2.new(1, -16, 0, 32), state.autoSnipe, THEME.green, function(v)
	state.autoSnipe = v
	state.loopPhase = "snipe"
	state.loopPhaseStart = os.clock()
end)
createToggleRow(fL, "AFK Train + Boost", UDim2.fromOffset(8, 66), UDim2.new(1, -16, 0, 32), state.autoAfkTrain, THEME.purple, function(v)
	state.autoAfkTrain = v
	if not state.autoSnipe then state.loopPhase = "afk" end
	state.loopPhaseStart = os.clock()
end)
createToggleRow(fL, "Anti-AFK", UDim2.fromOffset(8, 104), UDim2.new(1, -16, 0, 32), state.antiAfk, THEME.green, function(v) state.antiAfk = v end)

mkLbl(fR, UDim2.fromOffset(10, 6), UDim2.new(1, -20, 0, 18), "Pets & Rewards", THEME.amber, 11, false, Enum.Font.GothamBold)
createToggleRow(fR, "Equip Best Pets", UDim2.fromOffset(8, 28), UDim2.new(1, -16, 0, 32), state.autoEquipBest, THEME.green, function(v) state.autoEquipBest = v end)
createToggleRow(fR, "Sell Surplus", UDim2.fromOffset(8, 66), UDim2.new(1, -16, 0, 32), state.autoSellAll, THEME.red, function(v) state.autoSellAll = v end)
createToggleRow(fR, "Claim Bounties", UDim2.fromOffset(8, 104), UDim2.new(1, -16, 0, 32), state.autoClaimBounty, THEME.amber, function(v) state.autoClaimBounty = v end)
createToggleRow(fR, "Free Chest", UDim2.fromOffset(8, 142), UDim2.new(1, -16, 0, 32), state.autoFreeChest, THEME.green, function(v) state.autoFreeChest = v end)

-- FILTER TAB
local flCard = createCard(filterPage, UDim2.fromOffset(0, 0), UDim2.fromScale(1, 1))
mkLbl(flCard, UDim2.fromOffset(10, 6), UDim2.new(1, -20, 0, 16), "Rarity / Tier Filter (Empty = All)", THEME.accent, 11, false, Enum.Font.GothamBold)
local tierList = { "Common", "Uncommon", "Rare", "Epic", "Legendary", "Mythic", "Cosmic" }
for idx, tName in ipairs(tierList) do
	local col = (idx - 1) % 4
	local row = math.floor((idx - 1) / 4)
	createChip(flCard, tName, UDim2.fromOffset(8 + col * 88, 26 + row * 28), UDim2.fromOffset(84, 24),
		function() return state.filterTiers[tName] == true end,
		function() state.filterTiers[tName] = not state.filterTiers[tName] and true or nil end
	)
end

mkLbl(flCard, UDim2.fromOffset(10, 86), UDim2.new(1, -20, 0, 16), "Mutation Filter (Empty = All)", THEME.amber, 11, false, Enum.Font.GothamBold)
local mutList = { "Normal", "Silver", "Gold", "Ruby", "Rainbow" }
for idx, mName in ipairs(mutList) do
	createChip(flCard, mName, UDim2.fromOffset(8 + (idx - 1) * 70, 106), UDim2.fromOffset(66, 24),
		function() return state.filterMutations[mName] == true end,
		function() state.filterMutations[mName] = not state.filterMutations[mName] and true or nil end
	)
end

-- Min Size & Priority cycle buttons
local sizeBtn = Instance.new("TextButton", flCard)
sizeBtn.Position = UDim2.fromOffset(8, 140)
sizeBtn.Size = UDim2.new(0.5, -12, 0, 28)
sizeBtn.BackgroundColor3 = THEME.control
sizeBtn.BackgroundTransparency = 0.24
sizeBtn.TextColor3 = THEME.text
sizeBtn.Font = Enum.Font.GothamBold
sizeBtn.TextSize = 11
sizeBtn.Text = "Min Size: " .. SIZE_OPTIONS[state.filterMinSizeIdx].label
addCorner(sizeBtn, 7)
addStroke(sizeBtn, THEME.border, 1, 0.90)
sizeBtn.MouseButton1Click:Connect(function()
	state.filterMinSizeIdx = (state.filterMinSizeIdx % #SIZE_OPTIONS) + 1
	sizeBtn.Text = "Min Size: " .. SIZE_OPTIONS[state.filterMinSizeIdx].label
end)

local prioBtn = Instance.new("TextButton", flCard)
prioBtn.Position = UDim2.new(0.5, 4, 0, 140)
prioBtn.Size = UDim2.new(0.5, -12, 0, 28)
prioBtn.BackgroundColor3 = THEME.control
prioBtn.BackgroundTransparency = 0.24
prioBtn.TextColor3 = THEME.text
prioBtn.Font = Enum.Font.GothamBold
prioBtn.TextSize = 11
prioBtn.Text = "Priority: " .. PRIORITY_OPTIONS[state.filterPriorityIdx]
addCorner(prioBtn, 7)
addStroke(prioBtn, THEME.border, 1, 0.90)
prioBtn.MouseButton1Click:Connect(function()
	state.filterPriorityIdx = (state.filterPriorityIdx % #PRIORITY_OPTIONS) + 1
	prioBtn.Text = "Priority: " .. PRIORITY_OPTIONS[state.filterPriorityIdx]
end)

createToggleRow(flCard, "Fallback to Any if No Match", UDim2.fromOffset(8, 176), UDim2.new(1, -16, 0, 30), state.filterFallbackAny, THEME.green, function(v)
	state.filterFallbackAny = v
end)

-- UPGRADES TAB
local uCard = createCard(upgPage, UDim2.fromOffset(0, 0), UDim2.fromScale(1, 1))
mkLbl(uCard, UDim2.fromOffset(10, 8), UDim2.new(1, -20, 0, 18), "Auto Progression", THEME.accent, 11, false, Enum.Font.GothamBold)
createToggleRow(uCard, "Auto Buy Gun (TP every 5 loops, 5 tries)", UDim2.fromOffset(8, 32), UDim2.new(1, -16, 0, 34), state.autoBuyGun, THEME.green, function(v) state.autoBuyGun = v end)
createToggleRow(uCard, "Auto update pet slot", UDim2.fromOffset(8, 74), UDim2.new(1, -16, 0, 34), state.autoUpgradeFarm, THEME.green, function(v) state.autoUpgradeFarm = v end)
createToggleRow(uCard, "Auto upgrade dummy", UDim2.fromOffset(8, 116), UDim2.new(1, -16, 0, 34), state.autoAfkUpgrade, THEME.purple, function(v) state.autoAfkUpgrade = v end)

-- STATS TAB
local sCard = createCard(statsPage, UDim2.fromOffset(0, 0), UDim2.fromScale(1, 1))
mkLbl(sCard, UDim2.fromOffset(10, 8), UDim2.new(1, -20, 0, 18), "Live Account Telemetry", THEME.accent, 11, false, Enum.Font.GothamBold)
local liveStatsLbl = mkLbl(sCard, UDim2.fromOffset(12, 32), UDim2.new(1, -24, 1, -40), "Loading...", THEME.text, 12, true, Enum.Font.GothamMedium)
liveStatsLbl.TextYAlignment = Enum.TextYAlignment.Top

-- Main Loop
task.spawn(function()
	while state.running do
		pcall(function()
			local m = LocalPlayer:GetAttribute("Money") or 0
			local sp = LocalPlayer:GetAttribute("ScopePoints") or 0
			local cg = LocalPlayer:GetAttribute("Caught") or 0
			local rs = LocalPlayer:GetAttribute("ReachStage") or 1
			local pi = LocalPlayer:GetAttribute("PetIncome") or 0
			local gun = LocalPlayer:GetAttribute("GunId") or 1
			local fLv = LocalPlayer:GetAttribute("FarmLevel") or 1
			local aLv = LocalPlayer:GetAttribute("AfkTargetLevel") or 1

			liveStatsLbl.Text = string.format(
				"Money: %s\nPet Income: %s /s\nScopePoints: %s (Stage %s)\nCaught: %s\nGun ID: %s | Pet Slot Lv: %s | Dummy Lv: %s\nLoop Cycles: %d",
				fmtNum(m), fmtNum(pi), fmtNum(sp), tostring(rs), tostring(cg), tostring(gun), tostring(fLv), tostring(aLv), state.loopCycles
			)

			if state.autoSnipe and state.autoAfkTrain then
				local snipeSec, afkSec = getOptimalCycleDurations(rs)
				local elapsed = os.clock() - state.loopPhaseStart
				if state.loopPhase == "snipe" then
					if elapsed >= snipeSec then
						state.loopPhase = "afk"
						state.loopPhaseStart = os.clock()
					else
						stepAutoSnipe(statusBadge)
						statusBadge.Text = string.format("  [Loop Stg %s | Snipe %ds]%s", tostring(rs), math.ceil(snipeSec - elapsed), statusBadge.Text)
					end
				else
					if elapsed >= afkSec then
						state.loopPhase = "snipe"
						state.loopPhaseStart = os.clock()
						state.loopCycles = state.loopCycles + 1
						if state.autoBuyGun and (state.loopCycles % 5 == 0) then
							tryTeleportBuyBestGun(statusBadge)
						end
					else
						stepAutoAfk(statusBadge)
						statusBadge.Text = string.format("  [Loop Stg %s | AFK %ds] +Scope & 2x Boost", tostring(rs), math.ceil(afkSec - elapsed))
					end
				end
			elseif state.autoSnipe then
				stepAutoSnipe(statusBadge)
			elseif state.autoAfkTrain then
				stepAutoAfk(statusBadge)
			else
				statusBadge.Text = "  Status: Idle"
			end

			if (os.clock() - state.lastUpgradeCheck) >= 3 then
				state.lastUpgradeCheck = os.clock()
				stepUpgrades()
			end

			if (state.autoEquipBest or state.autoSellAll) and (os.clock() - state.lastPetCheck) >= 6 then
				state.lastPetCheck = os.clock()
				local ea = Remotes:FindFirstChild("EggAction")
				if ea then
					if state.autoEquipBest then pcall(function() ea:FireServer("EquipBest") end) task.wait(0.2) end
					if state.autoSellAll then pcall(function() ea:FireServer("SellAll") end) end
				end
			end

			if (state.autoFreeChest or state.autoClaimBounty) and (os.clock() - state.lastChestCheck) >= 25 then
				state.lastChestCheck = os.clock()
				if state.autoFreeChest and LocalPlayer:GetAttribute("FreeChestClaimed") ~= true then
					local fc = Remotes:FindFirstChild("FreeChestClaim")
					if fc then pcall(function() fc:FireServer() end) end
				end
				if state.autoClaimBounty and (tonumber(rs) or 1) >= 5 then
					local b = Remotes:FindFirstChild("Bounty")
					if b then
						for i = 1, 3 do pcall(function() b:FireServer("Reward", i) end) end
					end
				end
			end
		end)
		task.wait(state.autoSnipe and state.snipeDelay or 0.25)
	end
end)
