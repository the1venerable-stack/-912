--[[
	🌊 NEXUS GATE — بوابة الدخول السريع (v1.2)
	▶ مخصص لمعالجة تعليق شاشة: "Checking last sea | Receiving the game"
	▶ تحديث v1.2:
	  • عرض الواجهة في gethui / CoreGui بأعلى أولوية (DisplayOrder = 2e9) لتظهر دائماً فوق شاشة التحميل
	  • عدم الخروج أبداً قبل جاهزية PlayerGui
	  • أزرار انتقال مباشر إلى البحر 1 / 2 / 3 أو سيرفر خفيف إذا بقي السيرفر معلقاً
--]]

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local TeleportService = game:GetService("TeleportService")
local HttpService = game:GetService("HttpService")
local TweenService = game:GetService("TweenService")
local UserInputService = game:GetService("UserInputService")
local Lighting = game:GetService("Lighting")
local Workspace = game:GetService("Workspace")
local CoreGui = game:GetService("CoreGui")

while not Players.LocalPlayer do
	task.wait(0.1)
end
local localPlayer = Players.LocalPlayer

-- تحديد أفضل حاوية تظهر فوق شاشة التحميل
local function getGuiParent()
	if type(gethui) == "function" then
		local ok, hui = pcall(gethui)
		if ok and hui then return hui end
	end
	local okCore = pcall(function() return CoreGui:GetChildren() end)
	if okCore then return CoreGui end
	return localPlayer:FindFirstChild("PlayerGui") or localPlayer:WaitForChild("PlayerGui", 30)
end

local guiParent = getGuiParent()
if not guiParent then return end

-- تنظيف أي نسخة سابقة
local env = (getgenv and getgenv()) or _G
if type(env.__NexusGateCleanup) == "function" then
	pcall(env.__NexusGateCleanup)
end

local CONFIG_FILE = "NexusGate_Settings.json"

local state = {
	running = true,
	startTime = os.clock(),
	team = "Pirates",
	autoTeam = true,
	autoHideLoading = true,
	liteModeOnStart = true,
	autoRejoinTimeout = false,
	timeoutSeconds = 35,
	enteredGame = false,
	statusText = "بانتظار استجابة السيرفر...",
}

local function loadSavedSettings()
	if type(readfile) ~= "function" or type(isfile) ~= "function" or not isfile(CONFIG_FILE) then
		return
	end
	pcall(function()
		local raw = HttpService:JSONDecode(readfile(CONFIG_FILE))
		if type(raw) == "table" then
			if raw.team == "Pirates" or raw.team == "Marines" then state.team = raw.team end
			if type(raw.autoTeam) == "boolean" then state.autoTeam = raw.autoTeam end
			if type(raw.autoHideLoading) == "boolean" then state.autoHideLoading = raw.autoHideLoading end
			if type(raw.liteModeOnStart) == "boolean" then state.liteModeOnStart = raw.liteModeOnStart end
			if type(raw.autoRejoinTimeout) == "boolean" then state.autoRejoinTimeout = raw.autoRejoinTimeout end
			if type(raw.timeoutSeconds) == "number" then
				state.timeoutSeconds = math.clamp(math.floor(raw.timeoutSeconds), 15, 120)
			end
		end
	end)
end

local function saveSettings()
	if type(writefile) ~= "function" then return end
	pcall(function()
		writefile(CONFIG_FILE, HttpService:JSONEncode({
			team = state.team,
			autoTeam = state.autoTeam,
			autoHideLoading = state.autoHideLoading,
			liteModeOnStart = state.liteModeOnStart,
			autoRejoinTimeout = state.autoRejoinTimeout,
			timeoutSeconds = state.timeoutSeconds,
		}))
	end)
end

loadSavedSettings()

local activeConnections = {}
local function bind(signal, fn)
	local c = signal:Connect(function(...)
		if state.running then fn(...) end
	end)
	activeConnections[#activeConnections + 1] = c
	return c
end

-- ===================== وظائف المعالجة والتسريع =====================
local function applyLiteGraphics()
	pcall(function()
		Lighting.GlobalShadows = false
		Lighting.FogEnd = 9e9
		settings().Rendering.QualityLevel = Enum.QualityLevel.Level01
	end)
	pcall(function()
		local list = Workspace:GetDescendants()
		for i, obj in ipairs(list) do
			if not state.running then break end
			if obj:IsA("ParticleEmitter") or obj:IsA("Trail") or obj:IsA("Smoke") or obj:IsA("Fire") or obj:IsA("Sparkles") then
				obj.Enabled = false
			elseif obj:IsA("Decal") or obj:IsA("Texture") then
				obj.Transparency = 1
			end
			if i % 250 == 0 then task.wait() end
		end
	end)
end

local function getCommRemote()
	local remotes = ReplicatedStorage:FindFirstChild("Remotes")
	if not remotes then return nil end
	local comm = remotes:FindFirstChild("CommF_")
	if comm and comm:IsA("RemoteFunction") then
		return comm
	end
	return nil
end

local function hasSpawned()
	local ch = localPlayer.Character
	local hrp = ch and ch:FindFirstChild("HumanoidRootPart")
	local hum = ch and ch:FindFirstChildOfClass("Humanoid")
	return hrp ~= nil and hum ~= nil and hum.Health > 0
end

local function tryJoinTeam(teamName)
	local comm = getCommRemote()
	if not comm then return false end
	local ok = pcall(function()
		comm:InvokeServer("SetTeam", teamName or state.team)
	end)
	return ok
end

local function hideStuckLoadingGuis()
	local pg = localPlayer:FindFirstChild("PlayerGui")
	if not pg then return 0 end
	local hiddenCount = 0
	for _, gui in ipairs(pg:GetChildren()) do
		if gui:IsA("ScreenGui") and gui.Name ~= "NexusGateUI" then
			local n = gui.Name:lower()
			local matched = n:find("loading", 1, true) ~= nil
			if not matched then
				for _, d in ipairs(gui:GetDescendants()) do
					if d:IsA("TextLabel") and d.Visible then
						local txt = d.Text:lower()
						if txt:find("checking last sea", 1, true)
							or txt:find("receiving the game", 1, true)
							or txt:find("loading blox fruits", 1, true) then
							matched = true
							break
						end
					end
				end
			end
			if matched and gui.Enabled then
				gui.Enabled = false
				hiddenCount = hiddenCount + 1
			end
		end
	end
	return hiddenCount
end

local function fetchUrl(url)
	if type(game.HttpGet) == "function" then
		return game:HttpGet(url)
	end
	local req = (type(request) == "function" and request)
		or (type(http_request) == "function" and http_request)
		or (syn and type(syn.request) == "function" and syn.request)
	if req then
		local res = req({Url = url, Method = "GET"})
		return res and res.Body
	end
	return nil
end

local hopping = false
local function switchLowServer(targetPlaceId)
	if hopping then return end
	hopping = true
	local placeId = targetPlaceId or game.PlaceId
	state.statusText = "جاري الانتقال لسيرفر أسرع..."
	local ok = pcall(function()
		local url = "https://games.roblox.com/v1/games/" .. tostring(placeId) .. "/servers/Public?sortOrder=Asc&limit=50"
		local body = fetchUrl(url)
		if body then
			local parsed = HttpService:JSONDecode(body)
			if parsed and type(parsed.data) == "table" then
				for _, srv in ipairs(parsed.data) do
					if srv.id ~= game.JobId and srv.playing and srv.maxPlayers and srv.playing > 0 and srv.playing < srv.maxPlayers then
						TeleportService:TeleportToPlaceInstance(placeId, srv.id, localPlayer)
						return
					end
				end
			end
		end
		TeleportService:Teleport(placeId, localPlayer)
	end)
	if not ok then
		pcall(function() TeleportService:Teleport(placeId, localPlayer) end)
	end
	task.delay(6, function() hopping = false end)
end

-- ===================== بناء الواجهة =====================
local PALETTE = {
	bg = Color3.fromRGB(13, 24, 36),
	header = Color3.fromRGB(19, 36, 54),
	card = Color3.fromRGB(24, 44, 66),
	accent = Color3.fromRGB(0, 210, 211),
	accentText = Color3.fromRGB(8, 24, 30),
	text = Color3.fromRGB(235, 245, 250),
	sub = Color3.fromRGB(145, 175, 195),
	ok = Color3.fromRGB(46, 213, 115),
	warn = Color3.fromRGB(255, 165, 2),
	danger = Color3.fromRGB(255, 71, 87),
}

local function create(cls, props, parent)
	local inst = Instance.new(cls)
	for k, v in pairs(props) do inst[k] = v end
	if parent then inst.Parent = parent end
	return inst
end

local rootGui = create("ScreenGui", {
	Name = "NexusGateUI",
	ResetOnSpawn = false,
	DisplayOrder = 2147483647,
	IgnoreGuiInset = true,
}, guiParent)

local panel = create("Frame", {
	Name = "MainPanel",
	AnchorPoint = Vector2.new(0.5, 0.5),
	Position = UDim2.new(0.5, 0, 0.5, 0),
	Size = UDim2.fromOffset(312, 430),
	BackgroundColor3 = PALETTE.bg,
	BorderSizePixel = 0,
	ClipsDescendants = true,
}, rootGui)
create("UICorner", {CornerRadius = UDim.new(0, 14)}, panel)
create("UIStroke", {Color = PALETTE.accent, Thickness = 1.5, Transparency = 0.35}, panel)

local uiScale = create("UIScale", {Scale = 1}, panel)
local function fitViewport()
	local cam = Workspace.CurrentCamera
	local vp = cam and cam.ViewportSize or Vector2.new(400, 800)
	local sx = (vp.X - 24) / 312
	local sy = (vp.Y - 40) / 430
	uiScale.Scale = math.clamp(math.min(sx, sy), 0.72, 1.15)
end
fitViewport()

local topBar = create("Frame", {
	Size = UDim2.new(1, 0, 0, 44),
	BackgroundColor3 = PALETTE.header,
	BorderSizePixel = 0,
}, panel)
create("Frame", {
	Size = UDim2.new(1, 0, 0, 2),
	Position = UDim2.new(0, 0, 1, -2),
	BackgroundColor3 = PALETTE.accent,
	BorderSizePixel = 0,
}, topBar)

create("TextLabel", {
	BackgroundTransparency = 1,
	Position = UDim2.new(0, 74, 0, 0),
	Size = UDim2.new(1, -86, 1, 0),
	Text = "🌊 NexusGate • فتح اللعبة",
	Font = Enum.Font.GothamBold,
	TextSize = 14,
	TextColor3 = PALETTE.accent,
	TextXAlignment = Enum.TextXAlignment.Right,
}, topBar)

local btnMin = create("TextButton", {
	Position = UDim2.new(0, 10, 0, 9),
	Size = UDim2.fromOffset(26, 26),
	BackgroundColor3 = PALETTE.card,
	BorderSizePixel = 0,
	Text = "—",
	Font = Enum.Font.GothamBold,
	TextSize = 14,
	TextColor3 = PALETTE.text,
	AutoButtonColor = false,
}, topBar)
create("UICorner", {CornerRadius = UDim.new(0, 7)}, btnMin)

local btnClose = create("TextButton", {
	Position = UDim2.new(0, 40, 0, 9),
	Size = UDim2.fromOffset(26, 26),
	BackgroundColor3 = PALETTE.card,
	BorderSizePixel = 0,
	Text = "✕",
	Font = Enum.Font.GothamBold,
	TextSize = 13,
	TextColor3 = PALETTE.danger,
	AutoButtonColor = false,
}, topBar)
create("UICorner", {CornerRadius = UDim.new(0, 7)}, btnClose)

local miniChip = create("TextButton", {
	Position = UDim2.new(1, -92, 0.22, 0),
	Size = UDim2.fromOffset(78, 34),
	BackgroundColor3 = PALETTE.header,
	BorderSizePixel = 0,
	Text = "🌊 فتح",
	Font = Enum.Font.GothamBold,
	TextSize = 13,
	TextColor3 = PALETTE.accent,
	AutoButtonColor = false,
	Visible = false,
}, rootGui)
create("UICorner", {CornerRadius = UDim.new(0, 17)}, miniChip)
create("UIStroke", {Color = PALETTE.accent, Thickness = 1.5, Transparency = 0.25}, miniChip)

local function setPanelOpen(open)
	panel.Visible = open
	miniChip.Visible = not open
end
btnMin.MouseButton1Click:Connect(function() setPanelOpen(false) end)

local function makeDraggable(handle, target, onTapOnly)
	local dragging, activeInput, startPos, origPos, moved = false, nil, nil, nil, false
	handle.InputBegan:Connect(function(inp)
		if inp.UserInputType == Enum.UserInputType.MouseButton1 or inp.UserInputType == Enum.UserInputType.Touch then
			dragging = true
			activeInput = inp
			startPos = inp.Position
			origPos = target.Position
			moved = false
		end
	end)
	bind(UserInputService.InputChanged, function(inp)
		if dragging and inp == activeInput then
			local delta = inp.Position - startPos
			if delta.Magnitude > 6 then moved = true end
			local sc = (target == panel) and uiScale.Scale or 1
			target.Position = UDim2.new(origPos.X.Scale, origPos.X.Offset + delta.X / sc, origPos.Y.Scale, origPos.Y.Offset + delta.Y / sc)
		end
	end)
	bind(UserInputService.InputEnded, function(inp)
		if dragging and inp == activeInput then
			dragging = false
			activeInput = nil
			if not moved and onTapOnly then onTapOnly() end
		end
	end)
end

makeDraggable(topBar, panel)
makeDraggable(miniChip, miniChip, function() setPanelOpen(true) end)

local content = create("ScrollingFrame", {
	Position = UDim2.new(0, 0, 0, 44),
	Size = UDim2.new(1, 0, 1, -44),
	BackgroundTransparency = 1,
	BorderSizePixel = 0,
	ScrollBarThickness = 3,
	CanvasSize = UDim2.new(0, 0, 0, 0),
	AutomaticCanvasSize = Enum.AutomaticSize.Y,
}, panel)
create("UIListLayout", {Padding = UDim.new(0, 7), SortOrder = Enum.SortOrder.LayoutOrder}, content)
create("UIPadding", {
	PaddingTop = UDim.new(0, 10), PaddingBottom = UDim.new(0, 14),
	PaddingLeft = UDim.new(0, 12), PaddingRight = UDim.new(0, 12),
}, content)

local orderCounter = 0
local function nextOrder()
	orderCounter = orderCounter + 1
	return orderCounter
end

local statusCard = create("Frame", {
	Size = UDim2.new(1, 0, 0, 62),
	BackgroundColor3 = PALETTE.card,
	BorderSizePixel = 0,
	LayoutOrder = nextOrder(),
}, content)
create("UICorner", {CornerRadius = UDim.new(0, 10)}, statusCard)
create("UIStroke", {Color = PALETTE.accent, Thickness = 1, Transparency = 0.72}, statusCard)

local lblStatus = create("TextLabel", {
	BackgroundTransparency = 1,
	Position = UDim2.new(0, 10, 0, 6),
	Size = UDim2.new(1, -20, 0, 22),
	Text = state.statusText,
	Font = Enum.Font.GothamBold,
	TextSize = 12,
	TextColor3 = PALETTE.text,
	TextXAlignment = Enum.TextXAlignment.Right,
}, statusCard)

local lblStats = create("TextLabel", {
	BackgroundTransparency = 1,
	Position = UDim2.new(0, 10, 0, 31),
	Size = UDim2.new(1, -20, 0, 22),
	Text = "⏱️ الانتظار: 0ث  |  السيرفر: جاري الفحص",
	Font = Enum.Font.Gotham,
	TextSize = 11,
	TextColor3 = PALETTE.sub,
	TextXAlignment = Enum.TextXAlignment.Right,
}, statusCard)

local function addToggle(title, initial, onChanged)
	local btn = create("TextButton", {
		Size = UDim2.new(1, 0, 0, 36),
		BackgroundColor3 = PALETTE.card,
		BorderSizePixel = 0,
		Text = "",
		AutoButtonColor = false,
		LayoutOrder = nextOrder(),
	}, content)
	create("UICorner", {CornerRadius = UDim.new(0, 9)}, btn)

	create("TextLabel", {
		BackgroundTransparency = 1,
		Position = UDim2.new(0, 54, 0, 0),
		Size = UDim2.new(1, -64, 1, 0),
		Text = title,
		Font = Enum.Font.GothamMedium,
		TextSize = 12,
		TextColor3 = PALETTE.text,
		TextXAlignment = Enum.TextXAlignment.Right,
	}, btn)

	local track = create("Frame", {
		Position = UDim2.new(0, 10, 0.5, -10),
		Size = UDim2.fromOffset(38, 20),
		BackgroundColor3 = initial and PALETTE.ok or Color3.fromRGB(45, 65, 85),
		BorderSizePixel = 0,
	}, btn)
	create("UICorner", {CornerRadius = UDim.new(0, 10)}, track)

	local knob = create("Frame", {
		Size = UDim2.fromOffset(14, 14),
		Position = initial and UDim2.new(1, -17, 0.5, -7) or UDim2.new(0, 3, 0.5, -7),
		BackgroundColor3 = Color3.new(1, 1, 1),
		BorderSizePixel = 0,
	}, track)
	create("UICorner", {CornerRadius = UDim.new(0, 7)}, knob)

	local val = initial
	btn.MouseButton1Click:Connect(function()
		val = not val
		TweenService:Create(track, TweenInfo.new(0.14), {
			BackgroundColor3 = val and PALETTE.ok or Color3.fromRGB(45, 65, 85),
		}):Play()
		TweenService:Create(knob, TweenInfo.new(0.14), {
			Position = val and UDim2.new(1, -17, 0.5, -7) or UDim2.new(0, 3, 0.5, -7),
		}):Play()
		onChanged(val)
		saveSettings()
	end)
end

local function addActionButton(text, colorBg, colorText, onClick)
	local b = create("TextButton", {
		Size = UDim2.new(1, 0, 0, 35),
		BackgroundColor3 = colorBg or PALETTE.card,
		BorderSizePixel = 0,
		Text = text,
		Font = Enum.Font.GothamBold,
		TextSize = 12,
		TextColor3 = colorText or PALETTE.accent,
		AutoButtonColor = false,
		LayoutOrder = nextOrder(),
	}, content)
	create("UICorner", {CornerRadius = UDim.new(0, 9)}, b)
	if not colorBg then
		create("UIStroke", {Color = PALETTE.accent, Thickness = 1, Transparency = 0.72}, b)
	end
	b.MouseButton1Click:Connect(function()
		task.spawn(onClick)
	end)
	return b
end

addActionButton("⚡ إخفاء شاشة التحميل الآن + دخول", PALETTE.accent, PALETTE.accentText, function()
	local n = hideStuckLoadingGuis()
	tryJoinTeam(state.team)
	state.statusText = n > 0 and ("تم إخفاء " .. n .. " واجهة تحميل") or "تم إرسال طلب الدخول ✅"
end)

local teamRow = create("Frame", {
	Size = UDim2.new(1, 0, 0, 34),
	BackgroundTransparency = 1,
	LayoutOrder = nextOrder(),
}, content)

local btnPirates = create("TextButton", {
	Size = UDim2.new(0.48, 0, 1, 0),
	Position = UDim2.new(0.52, 0, 0, 0),
	BackgroundColor3 = PALETTE.card,
	BorderSizePixel = 0,
	Text = "🏴‍☠️ القراصنة",
	Font = Enum.Font.GothamBold,
	TextSize = 12,
	TextColor3 = PALETTE.text,
	AutoButtonColor = false,
}, teamRow)
create("UICorner", {CornerRadius = UDim.new(0, 8)}, btnPirates)

local btnMarines = create("TextButton", {
	Size = UDim2.new(0.48, 0, 1, 0),
	Position = UDim2.new(0, 0, 0, 0),
	BackgroundColor3 = PALETTE.card,
	BorderSizePixel = 0,
	Text = "⚓ البحرية",
	Font = Enum.Font.GothamBold,
	TextSize = 12,
	TextColor3 = PALETTE.text,
	AutoButtonColor = false,
}, teamRow)
create("UICorner", {CornerRadius = UDim.new(0, 8)}, btnMarines)

local function paintTeamButtons()
	local isP = (state.team == "Pirates")
	btnPirates.BackgroundColor3 = isP and PALETTE.accent or PALETTE.card
	btnPirates.TextColor3 = isP and PALETTE.accentText or PALETTE.text
	btnMarines.BackgroundColor3 = (not isP) and PALETTE.accent or PALETTE.card
	btnMarines.TextColor3 = (not isP) and PALETTE.accentText or PALETTE.text
end
paintTeamButtons()

btnPirates.MouseButton1Click:Connect(function()
	state.team = "Pirates"
	paintTeamButtons()
	saveSettings()
	tryJoinTeam("Pirates")
end)

btnMarines.MouseButton1Click:Connect(function()
	state.team = "Marines"
	paintTeamButtons()
	saveSettings()
	tryJoinTeam("Marines")
end)

-- أزرار الانتقال المباشر للبحار لتجاوز تعليق Checking last sea
local seaRow = create("Frame", {
	Size = UDim2.new(1, 0, 0, 34),
	BackgroundTransparency = 1,
	LayoutOrder = nextOrder(),
}, content)

local function addSeaBtn(txt, xScale, placeId)
	local b = create("TextButton", {
		Size = UDim2.new(0.31, 0, 1, 0),
		Position = UDim2.new(xScale, 0, 0, 0),
		BackgroundColor3 = PALETTE.card,
		BorderSizePixel = 0,
		Text = txt,
		Font = Enum.Font.GothamBold,
		TextSize = 11,
		TextColor3 = PALETTE.text,
		AutoButtonColor = false,
	}, seaRow)
	create("UICorner", {CornerRadius = UDim.new(0, 8)}, b)
	b.MouseButton1Click:Connect(function()
		task.spawn(function() switchLowServer(placeId) end)
	end)
end
addSeaBtn("🌊 بحر 1", 0.69, 2753915549)
addSeaBtn("🌊 بحر 2", 0.345, 4442272183)
addSeaBtn("🌊 بحر 3", 0, 7449423635)

addToggle("دخول الفريق تلقائياً عند جاهزية السيرفر", state.autoTeam, function(v)
	state.autoTeam = v
end)

addToggle("تخطي واجهة التحميل العالقة تلقائياً", state.autoHideLoading, function(v)
	state.autoHideLoading = v
end)

addToggle("تخفيف الرسوميات لتسريع الفتح", state.liteModeOnStart, function(v)
	state.liteModeOnStart = v
	if v then task.spawn(applyLiteGraphics) end
end)

addToggle("تبديل سيرفر تلقائي إذا علق (" .. state.timeoutSeconds .. "ث)", state.autoRejoinTimeout, function(v)
	state.autoRejoinTimeout = v
end)

addActionButton("🌐 انتقال لسيرفر أقل ضغطاً (Low Players)", nil, PALETTE.warn, function()
	switchLowServer()
end)

addActionButton("🔄 إعادة الدخول للسيرفر (Rejoin)", nil, PALETTE.text, function()
	state.statusText = "جاري إعادة الدخول..."
	TeleportService:Teleport(game.PlaceId, localPlayer)
end)

local function cleanupAll()
	state.running = false
	for _, conn in ipairs(activeConnections) do
		pcall(function() conn:Disconnect() end)
	end
	table.clear(activeConnections)
	if rootGui and rootGui.Parent then
		pcall(function() rootGui:Destroy() end)
	end
end
env.__NexusGateCleanup = cleanupAll
btnClose.MouseButton1Click:Connect(cleanupAll)

-- ===================== الحلقة الرئيسية =====================
if state.liteModeOnStart then
	task.spawn(applyLiteGraphics)
end

task.spawn(function()
	local lastTeamTry = 0
	while state.running do
		local elapsed = math.floor(os.clock() - state.startTime)
		local loaded = game:IsLoaded()
		local commReady = getCommRemote() ~= nil
		local spawned = hasSpawned()

		if spawned then
			state.enteredGame = true
			state.statusText = "تم فتح اللعبة والدخول بنجاح ✅"
			lblStatus.TextColor3 = PALETTE.ok
			if state.autoHideLoading then
				hideStuckLoadingGuis()
			end
		else
			lblStatus.TextColor3 = commReady and PALETTE.accent or PALETTE.warn
			if commReady then
				state.statusText = "السيرفر جاهز — جاري إدخالك للعبة..."
				if state.autoTeam and os.clock() - lastTeamTry >= 2 then
					lastTeamTry = os.clock()
					tryJoinTeam(state.team)
				end
				if state.autoHideLoading and elapsed >= 8 then
					hideStuckLoadingGuis()
				end
			else
				state.statusText = loaded and "السيرفر يرسل بيانات البحر..." or "جاري تحميل ملفات اللعبة..."
			end

			if state.autoRejoinTimeout and not state.enteredGame and elapsed >= state.timeoutSeconds then
				switchLowServer()
			end
		end

		lblStatus.Text = state.statusText
		lblStats.Text = string.format(
			"⏱️ %dث  |  %s  |  الشخصية: %s",
			elapsed,
			commReady and "متصل ✅" or "جاري الربط...",
			spawned and "جاهزة" or "تنتظر"
		)

		pcall(fitViewport)
		task.wait(0.8)
	end
end)
