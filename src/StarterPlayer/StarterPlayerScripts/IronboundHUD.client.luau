--!strict
--[[
	IRONBOUND · IronboundHUD (LocalScript)
	StarterPlayer.StarterPlayerScripts.IronboundHUD

	Interface do jogador. Só mostra e pede: classe, modo, dano e prêmios quem decide é o servidor.
	  • Status: classe, modo, ouro e pontos (com "+N"), vida, postura e estamina.
	  • Topo: onda e contagem (PvE) ou placar da rodada (PvP); barra do chefe logo abaixo.
	  • Avisos (toasts), faixas grandes (onda, chefe, rodada) e tela de queda com contagem.
	  • Menu do Lobby: as 4 classes (SelectClass) e os modos (SelectMode), mais "Como jogar".

	Lê os atributos do jogador (PlayerDataService, CombatService, PvPAndRewardsManager), a pasta
	ReplicatedStorage.IronboundState (WaveManager, PvPAndRewardsManager) e o RemoteEvent HudMessage
	(só servidor → cliente). Tudo por eventos; o único laço roda só durante contagens.
	Medidas em pixels de uma tela de referência 1100×620, escaladas por UIScale (celular a monitor).
	Visual igual ao quadro de treino do Lobby: fundo grafite, borda dourada, títulos em Antique.
]]

local ContextActionService = game:GetService("ContextActionService")
local GuiService = game:GetService("GuiService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local StarterGui = game:GetService("StarterGui")
local TextService = game:GetService("TextService")
local TweenService = game:GetService("TweenService")
local UserInputService = game:GetService("UserInputService")
local Workspace = game:GetService("Workspace")

local player = Players.LocalPlayer :: Player -- num LocalScript nunca é nil
local playerGui = player:WaitForChild("PlayerGui") :: PlayerGui

local GameConfig = require(ReplicatedStorage:WaitForChild("Modules"):WaitForChild("GameConfig"))
local remotes = ReplicatedStorage:WaitForChild("IronboundRemotes")
local selectClassRemote = remotes:WaitForChild("SelectClass") :: RemoteEvent
local selectModeRemote = remotes:WaitForChild("SelectMode") :: RemoteEvent
local hudMessage = remotes:WaitForChild("HudMessage") :: RemoteEvent
local state = ReplicatedStorage:WaitForChild("IronboundState")

type ClassConfig = GameConfig.ClassConfig

---------------------------------------------------------------- tema

local THEME = {
	Panel = Color3.fromRGB(24, 26, 32), -- fundo do quadro de treino do Lobby
	PanelDeep = Color3.fromRGB(16, 17, 22),
	PanelTransparency = 0.12,
	Border = Color3.fromRGB(214, 170, 84), -- borda dourada do quadro
	Title = Color3.fromRGB(255, 215, 138),
	Text = Color3.fromRGB(240, 236, 222),
	Muted = Color3.fromRGB(168, 164, 154),
	Dark = Color3.fromRGB(20, 20, 24),
	BarBack = Color3.fromRGB(10, 10, 14),
	Health = Color3.fromRGB(206, 62, 62), -- mesma cor da barrinha dos inimigos
	HealthGhost = Color3.fromRGB(255, 232, 196),
	Posture = Color3.fromRGB(232, 168, 64),
	Danger = Color3.fromRGB(255, 84, 60),
	Stamina = Color3.fromRGB(96, 196, 150),
	Boss = Color3.fromRGB(255, 90, 45),
	BossEnraged = Color3.fromRGB(255, 200, 80),
	TitleFont = Enum.Font.Antique,
	BodyFont = Enum.Font.GothamMedium,
	StrongFont = Enum.Font.GothamBold,
}

-- Cor de cada tipo de aviso do HudMessage (as mesmas do texto flutuante do CombatClient).
local KIND_COLORS: { [string]: Color3 } = {
	Info = Color3.fromRGB(190, 200, 220),
	Warn = Color3.fromRGB(255, 170, 90),
	Reward = Color3.fromRGB(255, 215, 110),
	Feed = Color3.fromRGB(205, 210, 225),
	Wave = THEME.Title,
	Boss = Color3.fromRGB(255, 110, 70),
	Round = GameConfig.ModeColors.PvP,
	Death = Color3.fromRGB(255, 80, 80),
}

local REFERENCE = Vector2.new(1100, 620)
local MAX_TOASTS = 4
local MAX_MESSAGE_CHARS = 120
local TOUCH_ACTIONS = { "IronboundLight", "IronboundHeavy", "IronboundDash", "IronboundSkill", "IronboundBlock" }

local FAST = TweenInfo.new(0.18, Enum.EasingStyle.Quad, Enum.EasingDirection.Out)
local POP = TweenInfo.new(0.28, Enum.EasingStyle.Back, Enum.EasingDirection.Out)
local BAR = TweenInfo.new(0.2, Enum.EasingStyle.Quad, Enum.EasingDirection.Out)
local GHOST = TweenInfo.new(0.45, Enum.EasingStyle.Quad, Enum.EasingDirection.Out, 0, false, 0.35)
local FLOAT = TweenInfo.new(1.1, Enum.EasingStyle.Quad, Enum.EasingDirection.Out)
local FADE_LATE = TweenInfo.new(1.1, Enum.EasingStyle.Quint, Enum.EasingDirection.In)
local FADE_IN = TweenInfo.new(0.35, Enum.EasingStyle.Quad, Enum.EasingDirection.Out)
local FADE_OUT = TweenInfo.new(0.35, Enum.EasingStyle.Quad, Enum.EasingDirection.In)

---------------------------------------------------------------- tweens (um por canal de cada instância)

local liveTweens: { [Instance]: { [string]: Tween } } = {}

local function tween(inst: Instance, info: TweenInfo, goals: { [string]: any }, channel: string?): Tween
	local key = channel or "main"
	local byChannel = liveTweens[inst]
	if not byChannel then
		byChannel = {}
		liveTweens[inst] = byChannel
	end
	local previous = byChannel[key]
	if previous then
		previous:Cancel()
	end
	local t = TweenService:Create(inst, info, goals)
	byChannel[key] = t
	t.Completed:Once(function()
		local current = liveTweens[inst]
		if current and current[key] == t then
			current[key] = nil
			if next(current) == nil then
				liveTweens[inst] = nil
			end
		end
	end)
	t:Play()
	return t
end

local function dropTweens(inst: Instance)
	local byChannel = liveTweens[inst]
	if byChannel then
		liveTweens[inst] = nil
		for _, t in byChannel do
			t:Cancel()
		end
	end
end

---------------------------------------------------------------- construtores

local function corner(parent: Instance, radius: number)
	local c = Instance.new("UICorner")
	c.CornerRadius = UDim.new(0, radius)
	c.Parent = parent
end

local function pill(parent: Instance)
	local c = Instance.new("UICorner")
	c.CornerRadius = UDim.new(1, 0)
	c.Parent = parent
end

local function stroke(parent: Instance, color: Color3, thickness: number, transparency: number): UIStroke
	local s = Instance.new("UIStroke")
	s.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
	s.Color = color
	s.Thickness = thickness
	s.Transparency = transparency
	s.Parent = parent
	return s
end

local function frame(parent: Instance, name: string, size: UDim2, position: UDim2, color: Color3, transparency: number): Frame
	local f = Instance.new("Frame")
	f.Name = name
	f.Size = size
	f.Position = position
	f.BackgroundColor3 = color
	f.BackgroundTransparency = transparency
	f.BorderSizePixel = 0
	f.Parent = parent
	return f
end

local function panel(parent: Instance, name: string, size: UDim2): Frame
	local f = frame(parent, name, size, UDim2.new(), THEME.Panel, THEME.PanelTransparency)
	corner(f, 10)
	stroke(f, THEME.Border, 1.5, 0.4)
	return f
end

local function label(
	parent: Instance,
	name: string,
	text: string,
	font: Enum.Font,
	size: number,
	color: Color3,
	box: UDim2,
	position: UDim2
): TextLabel
	local l = Instance.new("TextLabel")
	l.Name = name
	l.BackgroundTransparency = 1
	l.Size = box
	l.Position = position
	l.Font = font
	l.TextSize = size
	l.TextColor3 = color
	l.Text = text
	l.TextXAlignment = Enum.TextXAlignment.Left
	l.TextYAlignment = Enum.TextYAlignment.Center
	l.Parent = parent
	return l
end

local function centered(l: TextLabel): TextLabel
	l.TextXAlignment = Enum.TextXAlignment.Center
	return l
end

local function button(parent: Instance, name: string, text: string, size: UDim2, color: Color3, textColor: Color3): TextButton
	local b = Instance.new("TextButton")
	b.Name = name
	b.Size = size
	b.BackgroundColor3 = color
	b.BorderSizePixel = 0
	b.AutoButtonColor = true
	b.Font = THEME.StrongFont
	b.TextSize = 15
	b.TextColor3 = textColor
	b.Text = text
	corner(b, 8)
	b.Parent = parent
	return b
end

local function list(parent: Instance, direction: Enum.FillDirection, padding: number): UIListLayout
	local l = Instance.new("UIListLayout")
	l.FillDirection = direction
	l.SortOrder = Enum.SortOrder.LayoutOrder
	l.Padding = UDim.new(0, padding)
	l.HorizontalAlignment = Enum.HorizontalAlignment.Center
	l.VerticalAlignment = Enum.VerticalAlignment.Center
	l.Parent = parent
	return l
end

type Bar = { Fill: Frame, Ghost: Frame?, Value: TextLabel? }

-- Barra com rótulo à esquerda (coluna de 60 px) dentro do painel de status.
local function makeBar(parent: Instance, name: string, title: string, y: number, height: number, color: Color3, withValue: boolean): Bar
	label(parent, name .. "Title", title, THEME.StrongFont, 11, THEME.Muted, UDim2.fromOffset(62, height + 4), UDim2.fromOffset(12, y - 2))
	local back = frame(parent, name .. "Back", UDim2.fromOffset(270, height), UDim2.fromOffset(78, y), THEME.BarBack, 0.1)
	pill(back)
	local ghost: Frame? = nil
	if withValue then
		local g = frame(back, "Ghost", UDim2.fromScale(1, 1), UDim2.new(), THEME.HealthGhost, 0.15)
		g.ZIndex = 1
		pill(g)
		ghost = g
	end
	local fill = frame(back, "Fill", UDim2.fromScale(1, 1), UDim2.new(), color, 0)
	fill.ZIndex = 2
	pill(fill)
	local value: TextLabel? = nil
	if withValue then
		local v = label(back, "Value", "", THEME.StrongFont, 11, THEME.Text, UDim2.new(1, -12, 1, 0), UDim2.fromOffset(6, 0))
		v.TextXAlignment = Enum.TextXAlignment.Right
		v.TextStrokeTransparency = 0.55
		v.ZIndex = 3
		value = v
	end
	return { Fill = fill, Ghost = ghost, Value = value }
end

---------------------------------------------------------------- utilidades

local function num(inst: Instance, name: string, default: number): number
	local v = inst:GetAttribute(name)
	return if type(v) == "number" and v == v then v else default
end

local function str(inst: Instance, name: string, default: string): string
	local v = inst:GetAttribute(name)
	return if type(v) == "string" then v else default
end

local function bool(inst: Instance, name: string): boolean
	return inst:GetAttribute(name) == true
end

-- 12345 → "12.345"
local function fmt(n: number): string
	local digits = tostring(math.floor(math.abs(n) + 0.5))
	local grouped = string.reverse((string.gsub(string.reverse(digits), "(%d%d%d)", "%1.")))
	if string.sub(grouped, 1, 1) == "." then
		grouped = string.sub(grouped, 2)
	end
	return if n < 0 then "-" .. grouped else grouped
end

-- Corta em `maxChars` caracteres sem quebrar acentos (UTF-8).
local function clip(text: string, maxChars: number): string
	local length = utf8.len(text)
	if length == nil then
		return ""
	end
	if length <= maxChars then
		return text
	end
	local cut = utf8.offset(text, maxChars + 1)
	if cut == nil then
		return text
	end
	return string.sub(text, 1, cut - 1) .. "..."
end

local function usingGamepad(): boolean
	return string.find(UserInputService:GetLastInputType().Name, "Gamepad", 1, true) ~= nil
end

local function clearSelectionInside(container: Instance)
	local selected = GuiService.SelectedObject
	if selected and selected:IsDescendantOf(container) then
		GuiService.SelectedObject = nil
	end
end

-- Esconde os botões de toque do combate (CombatClient) enquanto um menu cobre a tela.
local function setTouchButtonsHidden(hidden: boolean)
	if not UserInputService.TouchEnabled then
		return
	end
	for _, actionName in TOUCH_ACTIONS do
		local b = ContextActionService:GetButton(actionName)
		if b and b:IsA("GuiObject") then
			b.Visible = not hidden
		end
	end
end

---------------------------------------------------------------- raiz e escala

local gui = Instance.new("ScreenGui")
gui.Name = "IronboundHUD"
gui.ResetOnSpawn = false
gui.IgnoreGuiInset = false
gui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
gui.DisplayOrder = 10
gui.Parent = playerGui

local root = frame(gui, "Root", UDim2.fromScale(1, 1), UDim2.new(), THEME.Panel, 1)
local uiScale = Instance.new("UIScale")
uiScale.Parent = root

local function rescale()
	local size = gui.AbsoluteSize
	if size.X < 1 or size.Y < 1 then
		return
	end
	local s = math.clamp(math.min(size.X / REFERENCE.X, size.Y / REFERENCE.Y), 0.62, 1.15)
	uiScale.Scale = s
	root.Size = UDim2.fromScale(1 / s, 1 / s)
end
gui:GetPropertyChangedSignal("AbsoluteSize"):Connect(rescale)
rescale()

-- No celular o polegar esquerdo e os botões de ação ocupam a parte de baixo: o status vai para o topo.
local touchLayout = UserInputService.TouchEnabled and not UserInputService.KeyboardEnabled

---------------------------------------------------------------- status (classe, modo, ouro, barras)

local cluster = frame(root, "StatusCluster", UDim2.fromOffset(360, 140), UDim2.new(), THEME.Panel, 1)
local clusterList = list(cluster, Enum.FillDirection.Vertical, 8)
if touchLayout then
	cluster.Position = UDim2.fromOffset(10, 8)
	clusterList.HorizontalAlignment = Enum.HorizontalAlignment.Left
	clusterList.VerticalAlignment = Enum.VerticalAlignment.Top
else
	cluster.AnchorPoint = Vector2.new(0.5, 1)
	cluster.Position = UDim2.new(0.5, 0, 1, -12)
	clusterList.VerticalAlignment = Enum.VerticalAlignment.Bottom
end

local statusPanel = panel(cluster, "Status", UDim2.fromOffset(360, 100))
statusPanel.LayoutOrder = if touchLayout then 1 else 2

local buttonRow = frame(cluster, "Buttons", UDim2.fromOffset(360, 32), UDim2.new(), THEME.Panel, 1)
buttonRow.LayoutOrder = if touchLayout then 2 else 1
local rowList = list(buttonRow, Enum.FillDirection.Horizontal, 8)
if touchLayout then
	rowList.HorizontalAlignment = Enum.HorizontalAlignment.Left
end

local function smallButton(name: string, text: string, width: number, order: number): TextButton
	local b = button(buttonRow, name, text, UDim2.fromOffset(width, 30), THEME.Panel, THEME.Text)
	b.BackgroundTransparency = THEME.PanelTransparency
	b.TextSize = 13
	b.LayoutOrder = order
	stroke(b, THEME.Border, 1, 0.45)
	return b
end

local hudButtons = {
	Lobby = smallButton("VoltarLobby", "Voltar ao Lobby", 140, 1),
	Menu = smallButton("AbrirMenu", "Menu", 90, 2),
	Help = smallButton("ComoJogar", "Como jogar", 110, 3),
}

local status = {
	ClassName = label(statusPanel, "ClassLabel", "", THEME.TitleFont, 20, THEME.Title, UDim2.fromOffset(220, 24), UDim2.fromOffset(12, 6)),
	ModeChip = centered(label(statusPanel, "ModeChip", "LOBBY", THEME.StrongFont, 12, THEME.Dark, UDim2.fromOffset(64, 20), UDim2.new(1, -76, 0, 8))),
	Gold = label(statusPanel, "Gold", "Ouro 0", THEME.BodyFont, 13, THEME.Text, UDim2.fromOffset(150, 16), UDim2.fromOffset(12, 32)),
	Score = label(statusPanel, "Score", "Pontos 0", THEME.BodyFont, 13, THEME.Text, UDim2.fromOffset(170, 16), UDim2.fromOffset(170, 32)),
	Health = makeBar(statusPanel, "Health", "Vida", 54, 14, THEME.Health, true),
	Posture = makeBar(statusPanel, "Posture", "Postura", 74, 8, THEME.Posture, false),
	Stamina = makeBar(statusPanel, "Stamina", "Estamina", 86, 8, THEME.Stamina, false),
}
status.ModeChip.BackgroundTransparency = 0
pill(status.ModeChip)

type Pop = { Label: TextLabel, Home: UDim2, Amount: number, Until: number }

local function makePop(name: string, x: number): Pop
	local home = UDim2.fromOffset(x, 32)
	local l = label(statusPanel, name, "", THEME.StrongFont, 13, KIND_COLORS.Reward, UDim2.fromOffset(70, 16), home)
	l.TextTransparency = 1
	l.TextStrokeTransparency = 0.7
	l.ZIndex = 3
	return { Label = l, Home = home, Amount = 0, Until = 0 }
end

local pops = { Gold = makePop("GoldPop", 108), Score = makePop("ScorePop", 280) }

---------------------------------------------------------------- topo: onda / rodada e barra do chefe

local topPanel = panel(root, "TopPanel", UDim2.fromOffset(340, 58))
topPanel.AnchorPoint = Vector2.new(0.5, 0)
topPanel.Position = UDim2.new(0.5, 0, 0, 8)
topPanel.Visible = false

local top = {
	Title = centered(label(topPanel, "Title", "", THEME.TitleFont, 26, THEME.Title, UDim2.new(1, -16, 0, 28), UDim2.fromOffset(8, 4))),
	Subtitle = centered(label(topPanel, "Subtitle", "", THEME.BodyFont, 14, THEME.Text, UDim2.new(1, -16, 0, 20), UDim2.fromOffset(8, 32))),
}

local bossPanel = panel(root, "BossBar", UDim2.fromOffset(460, 40))
bossPanel.AnchorPoint = Vector2.new(0.5, 0)
bossPanel.Position = UDim2.new(0.5, 0, 0, 72)
bossPanel.Visible = false

local bossBack = frame(bossPanel, "Back", UDim2.new(1, -24, 0, 10), UDim2.fromOffset(12, 24), THEME.BarBack, 0.1)
pill(bossBack)
local boss = {
	Name = centered(label(bossPanel, "Name", "", THEME.TitleFont, 18, THEME.Title, UDim2.new(1, -16, 0, 20), UDim2.fromOffset(8, 2))),
	Fill = frame(bossBack, "Fill", UDim2.fromScale(1, 1), UDim2.new(), THEME.Boss, 0),
}
pill(boss.Fill)

---------------------------------------------------------------- avisos, faixa e tela de queda

local toastArea = frame(root, "Toasts", UDim2.fromOffset(380, 170), UDim2.new(0.5, 0, 0, 120), THEME.Panel, 1)
toastArea.AnchorPoint = Vector2.new(0.5, 0)
toastArea.ZIndex = 3
local toastList = list(toastArea, Enum.FillDirection.Vertical, 6)
toastList.VerticalAlignment = Enum.VerticalAlignment.Top

local banner = centered(label(root, "Banner", "", THEME.TitleFont, 40, THEME.Title, UDim2.fromOffset(760, 56), UDim2.fromScale(0.5, 0.3)))
banner.AnchorPoint = Vector2.new(0.5, 0.5)
banner.TextScaled = true
banner.TextStrokeColor3 = Color3.new(0, 0, 0)
banner.TextTransparency = 1
banner.TextStrokeTransparency = 1
banner.Visible = false
banner.ZIndex = 4
do
	local limit = Instance.new("UITextSizeConstraint")
	limit.MaxTextSize = 40
	limit.MinTextSize = 18
	limit.Parent = banner
end
local bannerScale = Instance.new("UIScale")
bannerScale.Parent = banner

-- Sobe DEATH_BLEED além do topo para escurecer também a faixa sob a barra do Roblox.
local DEATH_BLEED = 100
local deathFrame = frame(root, "Death", UDim2.new(1, 0, 1, DEATH_BLEED), UDim2.fromOffset(0, -DEATH_BLEED), Color3.new(0, 0, 0), 1)
deathFrame.Visible = false
deathFrame.ZIndex = 2
local death = {
	Title = centered(label(deathFrame, "Title", "", THEME.TitleFont, 44, KIND_COLORS.Death, UDim2.new(1, 0, 0, 50), UDim2.new(0, 0, 0.38, 0))),
	Subtitle = centered(label(deathFrame, "Subtitle", "", THEME.BodyFont, 18, THEME.Text, UDim2.new(1, 0, 0, 24), UDim2.new(0, 0, 0.38, 54))),
}

---------------------------------------------------------------- menu do Lobby

-- Janela com fundo, borda dourada e entrada animada (CanvasGroup para o fade de uma vez só).
local function modal(name: string, size: UDim2, zIndex: number): (CanvasGroup, Frame, UIScale)
	local group = Instance.new("CanvasGroup")
	group.Name = name
	group.Size = size
	group.AnchorPoint = Vector2.new(0.5, 0.5)
	group.Position = UDim2.fromScale(0.5, 0.5)
	group.BackgroundTransparency = 1
	group.BorderSizePixel = 0
	group.GroupTransparency = 1
	group.Visible = false
	group.ZIndex = zIndex
	group.Parent = root
	local scale = Instance.new("UIScale")
	scale.Parent = group
	-- o contorno fica num quadro 3 px para dentro: o CanvasGroup corta o que passa da borda
	local body = frame(group, "Body", UDim2.new(1, -6, 1, -6), UDim2.fromOffset(3, 3), THEME.Panel, 0.04)
	corner(body, 12)
	stroke(body, THEME.Border, 2, 0.2)
	return group, body, scale
end

type Card = { Button: TextButton, Stroke: UIStroke, Tag: TextLabel, Scale: UIScale }
type Stat = { Name: string, Value: number }
type MenuRefs = {
	Group: CanvasGroup,
	Scale: UIScale,
	Close: TextButton,
	Cards: { [string]: Card },
	PvE: TextButton,
	PvP: TextButton,
	Help: TextButton,
	Records: TextLabel,
}

-- Barras de atributos das classes, comparadas entre si: a pior fica em 25%, a melhor em 100%.
local function classStats(cfg: ClassConfig): { Stat }
	local lo = { Health = math.huge, Damage = math.huge, Speed = math.huge }
	local hi = { Health = -math.huge, Damage = -math.huge, Speed = -math.huge }
	for _, id in GameConfig.ClassOrder do
		local other = GameConfig.GetClass(id)
		lo.Health, hi.Health = math.min(lo.Health, other.MaxHealth), math.max(hi.Health, other.MaxHealth)
		lo.Damage, hi.Damage = math.min(lo.Damage, other.HeavyDamage), math.max(hi.Damage, other.HeavyDamage)
		lo.Speed, hi.Speed = math.min(lo.Speed, other.WalkSpeed), math.max(hi.Speed, other.WalkSpeed)
	end
	local function ratio(value: number, low: number, high: number): number
		if high - low < 1e-6 then
			return 1
		end
		return 0.25 + 0.75 * (value - low) / (high - low)
	end
	return {
		{ Name = "Vida", Value = ratio(cfg.MaxHealth, lo.Health, hi.Health) },
		{ Name = "Dano", Value = ratio(cfg.HeavyDamage, lo.Damage, hi.Damage) },
		{ Name = "Agilidade", Value = ratio(cfg.WalkSpeed, lo.Speed, hi.Speed) },
	}
end

local function makeCard(row: Instance, cfg: ClassConfig, order: number): Card
	local b = Instance.new("TextButton")
	b.Name = cfg.Id
	b.Size = UDim2.fromOffset(168, 206)
	b.BackgroundColor3 = THEME.PanelDeep
	b.BorderSizePixel = 0
	b.AutoButtonColor = false
	b.Text = ""
	b.LayoutOrder = order
	b.Parent = row
	corner(b, 10)
	local cardStroke = stroke(b, cfg.Color, 1.5, 0.4)
	local cardScale = Instance.new("UIScale")
	cardScale.Parent = b

	corner(frame(b, "Strip", UDim2.new(1, -16, 0, 5), UDim2.fromOffset(8, 6), cfg.Color, 0), 3)
	centered(label(b, "Name", cfg.DisplayName, THEME.TitleFont, 22, THEME.Title, UDim2.new(1, -12, 0, 24), UDim2.fromOffset(6, 14)))
	centered(label(b, "Role", cfg.Role, THEME.StrongFont, 12, cfg.Color:Lerp(Color3.new(1, 1, 1), 0.4), UDim2.new(1, -12, 0, 14), UDim2.fromOffset(6, 38)))
	centered(label(b, "Weapon", cfg.WeaponName, THEME.BodyFont, 12, THEME.Text, UDim2.new(1, -12, 0, 14), UDim2.fromOffset(6, 56)))
	local skill = centered(label(b, "Skill", "Habilidade: " .. cfg.SkillName, THEME.BodyFont, 11, THEME.Muted, UDim2.new(1, -16, 0, 30), UDim2.fromOffset(8, 72)))
	skill.TextWrapped = true

	for i, stat in classStats(cfg) do
		local y = 106 + (i - 1) * 22
		label(b, "Stat" .. tostring(i), stat.Name, THEME.StrongFont, 11, THEME.Muted, UDim2.fromOffset(62, 14), UDim2.fromOffset(10, y))
		local back = frame(b, "StatBack" .. tostring(i), UDim2.fromOffset(84, 8), UDim2.fromOffset(74, y + 3), THEME.BarBack, 0.1)
		pill(back)
		pill(frame(back, "Fill", UDim2.fromScale(math.clamp(stat.Value, 0, 1), 1), UDim2.new(), cfg.Color, 0))
	end

	local tag = centered(label(b, "Tag", "Escolher", THEME.StrongFont, 12, THEME.Muted, UDim2.new(1, -12, 0, 18), UDim2.fromOffset(6, 178)))
	return { Button = b, Stroke = cardStroke, Tag = tag, Scale = cardScale }
end

local function buildMenu(): MenuRefs
	local group, body, scale = modal("LobbyMenu", UDim2.fromOffset(744, 384), 5)
	centered(label(body, "Title", "IRONBOUND", THEME.TitleFont, 34, THEME.Title, UDim2.new(1, 0, 0, 36), UDim2.fromOffset(0, 8)))
	local subtitle = if touchLayout
		then "Escolha a classe e o modo de jogo"
		else "Escolha a classe e o modo de jogo  ·  M abre e fecha este menu"
	centered(label(body, "Subtitle", subtitle, THEME.BodyFont, 14, THEME.Muted, UDim2.new(1, 0, 0, 18), UDim2.fromOffset(0, 46)))

	local close = button(body, "Fechar", "X", UDim2.fromOffset(30, 30), THEME.PanelDeep, THEME.Text)
	close.Position = UDim2.new(1, -40, 0, 10)

	local row = frame(body, "Classes", UDim2.new(1, -24, 0, 208), UDim2.fromOffset(12, 74), THEME.Panel, 1)
	list(row, Enum.FillDirection.Horizontal, 10)
	local cards: { [string]: Card } = {}
	for i, id in GameConfig.ClassOrder do
		cards[id] = makeCard(row, GameConfig.GetClass(id), i)
	end

	local actions = frame(body, "Modes", UDim2.new(1, -24, 0, 46), UDim2.fromOffset(12, 294), THEME.Panel, 1)
	list(actions, Enum.FillDirection.Horizontal, 12)
	local pve = button(actions, "EntrarPvE", "Entrar PvE", UDim2.fromOffset(220, 44), GameConfig.ModeColors.PvE, THEME.Dark)
	pve.LayoutOrder = 1
	pve.Modal = true -- solta o mouse da câmera enquanto o menu está aberto
	local pvp = button(actions, "EntrarPvP", "Entrar PvP", UDim2.fromOffset(220, 44), GameConfig.ModeColors.PvP, THEME.Dark)
	pvp.LayoutOrder = 2
	local help = button(actions, "ComoJogar", "Como jogar", UDim2.fromOffset(180, 44), THEME.PanelDeep, THEME.Text)
	help.LayoutOrder = 3
	stroke(help, THEME.Border, 1, 0.35)

	local records = centered(label(body, "Records", "", THEME.BodyFont, 12, THEME.Muted, UDim2.new(1, -24, 0, 18), UDim2.fromOffset(12, 350)))
	return {
		Group = group,
		Scale = scale,
		Close = close,
		Cards = cards,
		PvE = pve,
		PvP = pvp,
		Help = help,
		Records = records,
	}
end

local menu = buildMenu()

---------------------------------------------------------------- tutorial

local CONTROLS = {
	{
		Header = "TECLADO E MOUSE",
		Lines = "Clique esquerdo: combo leve (4 golpes)\nClique direito ou R: golpe pesado\nF (segurar): defender\nQ ou Shift: dash\nE: habilidade da classe\nM: menu do Lobby",
	},
	{
		Header = "CONTROLE",
		Lines = "X: combo leve (4 golpes)\nY: golpe pesado\nB (segurar): defender\nR1: dash\nA: habilidade da classe\nL1: pular",
	},
	{
		Header = "TOQUE",
		Lines = "Atq: combo leve (4 golpes)\nPes: golpe pesado\nDef (segurar): defender\nDash: dash\nHab: habilidade da classe",
	},
}

local TIPS = "Defender só segura golpes de frente e enche a sua postura; postura cheia quebra a guarda. "
	.. "Parry Perfeito: comece a defender logo antes do golpe acertar e o atacante fica atordoado. "
	.. "O dash dá um instante de invencibilidade."

type TutorialRefs = { Group: CanvasGroup, Scale: UIScale, Ok: TextButton, Scrim: Frame }

local SCRIM_DARK = 0.45 -- transparência do véu escuro atrás do "Como jogar"

local function buildTutorial(): TutorialRefs
	-- Véu escuro atrás da janela: apaga o menu do Lobby (que fica embaixo) e segura os cliques,
	-- para o X e os cartões do menu não ficarem ativos com o tutorial aberto.
	-- (passa das bordas da tela para cobrir também a faixa da barra do topo do Roblox)
	local scrim = frame(root, "TutorialScrim", UDim2.new(1, 200, 1, 400), UDim2.fromOffset(-100, -200), THEME.Dark, 1)
	scrim.ZIndex = 6
	scrim.Active = true
	scrim.Visible = false
	local group, body, scale = modal("Tutorial", UDim2.fromOffset(660, 356), 7)
	centered(label(body, "Title", "COMO JOGAR", THEME.TitleFont, 28, THEME.Title, UDim2.new(1, 0, 0, 32), UDim2.fromOffset(0, 10)))
	local columns = frame(body, "Columns", UDim2.new(1, -24, 0, 140), UDim2.fromOffset(12, 50), THEME.Panel, 1)
	list(columns, Enum.FillDirection.Horizontal, 10)
	for i, column in CONTROLS do
		local col = frame(columns, "Column" .. tostring(i), UDim2.fromOffset(200, 140), UDim2.new(), THEME.PanelDeep, 0.2)
		col.LayoutOrder = i
		corner(col, 8)
		centered(label(col, "Header", column.Header, THEME.StrongFont, 13, THEME.Title, UDim2.new(1, -12, 0, 20), UDim2.fromOffset(6, 6)))
		local lines = label(col, "Lines", column.Lines, THEME.BodyFont, 12, THEME.Text, UDim2.new(1, -20, 1, -34), UDim2.fromOffset(10, 28))
		lines.TextYAlignment = Enum.TextYAlignment.Top
		lines.TextWrapped = true
		lines.LineHeight = 1.15
	end
	local tips = label(body, "Tips", TIPS, THEME.BodyFont, 13, THEME.Muted, UDim2.new(1, -40, 0, 64), UDim2.fromOffset(20, 198))
	tips.TextWrapped = true
	tips.TextYAlignment = Enum.TextYAlignment.Top
	local ok = button(body, "Entendi", "Entendi", UDim2.fromOffset(160, 42), THEME.Border, THEME.Dark)
	ok.AnchorPoint = Vector2.new(0.5, 0)
	ok.Position = UDim2.new(0.5, 0, 0, 290)
	return { Group = group, Scale = scale, Ok = ok, Scrim = scrim }
end

local tutorial = buildTutorial()

---------------------------------------------------------------- estado do HUD

local current = {
	mode = "Lobby",
	class = GameConfig.DefaultClass,
	menuWanted = true, -- o jogador quer o menu aberto quando estiver no Lobby
	menuShown = false,
	tutorialShown = false,
	tutorialSeen = false,
	popsArmed = false, -- só mostra "+N" depois que os dados salvos chegaram
	gold = 0,
	score = 0,
	healthRatio = 1,
	deathVisible = false,
	deathUntil = 0,
	deathMode = "Lobby",
	ticking = false,
	toastCounter = 0,
	bannerToken = 0,
	charToken = 0,
}

type Toast = { Frame: CanvasGroup, Dying: boolean }
local toasts: { Toast } = {}
local charConnections: { RBXScriptConnection } = {}
local lastRequest: { [string]: number } = {}

---------------------------------------------------------------- status

local function setFill(fill: Frame, ratio: number, animate: boolean)
	local r = if ratio == ratio then math.clamp(ratio, 0, 1) else 0
	if animate then
		tween(fill, BAR, { Size = UDim2.fromScale(r, 1) })
	else
		dropTweens(fill)
		fill.Size = UDim2.fromScale(r, 1)
	end
end

local function updateHealth(hum: Humanoid, instant: boolean)
	local max = math.max(1, hum.MaxHealth)
	local health = math.clamp(hum.Health, 0, max)
	local ratio = health / max
	local value = status.Health.Value
	if value then
		value.Text = `{math.ceil(health)} / {math.floor(max + 0.5)}`
	end
	setFill(status.Health.Fill, ratio, false)
	local ghost = status.Health.Ghost
	if ghost then
		if instant or ratio >= current.healthRatio then
			setFill(ghost, ratio, false)
		else
			tween(ghost, GHOST, { Size = UDim2.fromScale(ratio, 1) })
		end
	end
	current.healthRatio = ratio
end

local function updateStamina()
	local max = math.max(1, num(player, "MaxStamina", 100))
	setFill(status.Stamina.Fill, num(player, "Stamina", max) / max, true)
end

local function updatePosture()
	local max = math.max(1, num(player, "MaxPosture", 100))
	local ratio = num(player, "Posture", 0) / max
	status.Posture.Fill.BackgroundColor3 = if ratio >= 0.75 then THEME.Danger else THEME.Posture
	setFill(status.Posture.Fill, ratio, true)
end

local function popAmount(p: Pop, delta: number)
	local now = os.clock()
	p.Amount = if now < p.Until then p.Amount + delta else delta
	p.Until = now + 1.1
	p.Label.Text = "+" .. fmt(p.Amount)
	dropTweens(p.Label)
	p.Label.Position = p.Home
	p.Label.TextTransparency = 0
	tween(p.Label, FLOAT, { Position = p.Home - UDim2.fromOffset(0, 12) }, "move")
	tween(p.Label, FADE_LATE, { TextTransparency = 1 }, "fade")
end

local function onGold()
	local gold = num(player, "Gold", 0)
	status.Gold.Text = `Ouro {fmt(gold)}`
	if current.popsArmed and gold > current.gold then
		popAmount(pops.Gold, gold - current.gold)
	end
	current.gold = gold
end

local function onScore()
	local score = num(player, "Score", 0)
	status.Score.Text = `Pontos {fmt(score)}`
	if current.popsArmed and score > current.score then
		popAmount(pops.Score, score - current.score)
	end
	current.score = score
end

local function updateRecords()
	if bool(player, "DataOffline") then
		menu.Records.Text = "Modo offline: o progresso desta sessão não será salvo."
		menu.Records.TextColor3 = KIND_COLORS.Warn
	else
		local bestWave = fmt(num(player, "HighestWave", 0))
		local kills = fmt(num(player, "PvPKills", 0))
		local wins = fmt(num(player, "PvPWins", 0))
		menu.Records.Text = `Melhor onda: {bestWave}  ·  Abates PvP: {kills}  ·  Vitórias PvP: {wins}`
		menu.Records.TextColor3 = THEME.Muted
	end
end

local function highlightCards()
	for id, card in menu.Cards do
		local selected = id == current.class
		card.Stroke.Color = if selected then THEME.Border else GameConfig.GetClass(id).Color
		card.Stroke.Thickness = if selected then 2.5 else 1.5
		card.Stroke.Transparency = if selected then 0 else 0.4
		card.Tag.Text = if selected then "SELECIONADA" else "Escolher"
		card.Tag.TextColor3 = if selected then THEME.Title else THEME.Muted
		card.Button.BackgroundColor3 = if selected then THEME.Panel else THEME.PanelDeep
	end
end

local function applyClass()
	local cfg = GameConfig.GetClass(player:GetAttribute("SelectedClass"))
	current.class = cfg.Id
	status.ClassName.Text = cfg.DisplayName
	highlightCards()
end

---------------------------------------------------------------- menu e tutorial

local function refreshButtons()
	local inLobby = current.mode == "Lobby"
	hudButtons.Lobby.Visible = not inLobby
	hudButtons.Menu.Visible = inLobby and not current.menuShown
	hudButtons.Help.Visible = not current.menuShown and not current.tutorialShown
	setTouchButtonsHidden(current.menuShown or current.tutorialShown)
end

local function openModal(group: CanvasGroup, scale: UIScale)
	dropTweens(group)
	group.Visible = true
	group.GroupTransparency = 1
	scale.Scale = 0.96
	tween(group, FAST, { GroupTransparency = 0 })
	tween(scale, POP, { Scale = 1 })
end

local function closeModal(group: CanvasGroup, stillHidden: () -> boolean)
	clearSelectionInside(group)
	local t = tween(group, FAST, { GroupTransparency = 1 })
	t.Completed:Once(function(playback: Enum.PlaybackState)
		if playback == Enum.PlaybackState.Completed and stillHidden() then
			group.Visible = false
		end
	end)
end

local function selectedCardButton(): TextButton?
	local card = menu.Cards[current.class]
	return if card then card.Button else nil
end

local function setMenuVisible(visible: boolean)
	if current.menuShown == visible then
		return
	end
	current.menuShown = visible
	if visible then
		openModal(menu.Group, menu.Scale)
		if usingGamepad() and not current.tutorialShown then
			GuiService.SelectedObject = selectedCardButton()
		end
	else
		closeModal(menu.Group, function()
			return not current.menuShown
		end)
	end
	refreshButtons()
end

local function refreshMenu()
	setMenuVisible(current.mode == "Lobby" and current.menuWanted and bool(player, "DataLoaded"))
end

local function setTutorialVisible(visible: boolean)
	if current.tutorialShown == visible then
		return
	end
	current.tutorialShown = visible
	if visible then
		current.tutorialSeen = true
		tutorial.Scrim.Visible = true
		tween(tutorial.Scrim, FAST, { BackgroundTransparency = SCRIM_DARK })
		openModal(tutorial.Group, tutorial.Scale)
		if usingGamepad() then
			GuiService.SelectedObject = tutorial.Ok
		end
	else
		local fade = tween(tutorial.Scrim, FAST, { BackgroundTransparency = 1 })
		fade.Completed:Once(function(playback: Enum.PlaybackState)
			if playback == Enum.PlaybackState.Completed and not current.tutorialShown then
				tutorial.Scrim.Visible = false
			end
		end)
		closeModal(tutorial.Group, function()
			return not current.tutorialShown
		end)
		if current.menuShown and usingGamepad() then
			GuiService.SelectedObject = selectedCardButton()
		end
	end
	refreshButtons()
end

-- Na primeira vez no Lobby (por sessão) o "Como jogar" abre sozinho.
local function maybeFirstTutorial()
	if not current.tutorialSeen and current.mode == "Lobby" and bool(player, "DataLoaded") then
		setTutorialVisible(true)
	end
end

---------------------------------------------------------------- contagens (único laço, só quando preciso)

local function hideDeath()
	if not current.deathVisible then
		return
	end
	current.deathVisible = false
	tween(death.Title, FAST, { TextTransparency = 1 })
	tween(death.Subtitle, FAST, { TextTransparency = 1 })
	local t = tween(deathFrame, FAST, { BackgroundTransparency = 1 })
	t.Completed:Once(function(playback: Enum.PlaybackState)
		if playback == Enum.PlaybackState.Completed and not current.deathVisible then
			deathFrame.Visible = false
		end
	end)
end

local function tickTop()
	if current.mode ~= "PvE" or str(state, "Phase", "Idle") ~= "Countdown" then
		return
	end
	local wave = num(state, "Wave", 0)
	local seconds = math.max(0, math.ceil(num(state, "NextWaveAt", 0) - Workspace:GetServerTimeNow()))
	local bossWave = wave > 0 and wave % GameConfig.ArenaPositions.BossEveryNWaves == 0
	top.Subtitle.Text = if bossWave then `O chefe vem aí · começa em {seconds}` else `Começa em {seconds}`
end

local function tickDeath()
	if not current.deathVisible then
		return
	end
	local now = os.clock()
	local left = math.max(0, math.ceil(current.deathUntil - now))
	death.Subtitle.Text = if current.deathMode == "PvE" then `Voltando ao Lobby em {left}` else `Renascendo em {left}`
	if now > current.deathUntil + 3 then
		hideDeath() -- garantia caso o personagem novo demore a chegar
	end
end

local function needsTick(): boolean
	return current.deathVisible or (current.mode == "PvE" and str(state, "Phase", "Idle") == "Countdown")
end

local function ensureTicker()
	if current.ticking then
		return
	end
	current.ticking = true
	task.spawn(function()
		while needsTick() do
			tickTop()
			tickDeath()
			task.wait(0.1)
		end
		current.ticking = false
	end)
end

---------------------------------------------------------------- topo e chefe

local function updateTopPanel()
	local mode = current.mode
	if mode == "PvE" then
		topPanel.Visible = true
		local phase = str(state, "Phase", "Idle")
		local wave = num(state, "Wave", 0)
		if phase == "Fighting" then
			top.Title.Text = `ONDA {wave}`
			top.Subtitle.Text = `Inimigos restantes: {num(state, "Remaining", 0)} de {num(state, "Total", 0)}`
		elseif phase == "Countdown" then
			top.Title.Text = `ONDA {wave}`
			tickTop()
			ensureTicker()
		else
			top.Title.Text = "ARENA DAS RUÍNAS"
			top.Subtitle.Text = "Preparando a primeira onda..."
		end
	elseif mode == "PvP" then
		topPanel.Visible = true
		top.Title.Text = "RODADA PvP"
		local mine = num(player, "PvPRoundKills", 0)
		local leaderName = str(state, "PvPLeaderName", "")
		local leaderKills = num(state, "PvPLeaderKills", 0)
		local tail: string
		if leaderKills <= 0 then
			tail = "ninguém pontuou ainda"
		elseif mine >= leaderKills then
			tail = if leaderName == player.DisplayName then "você lidera!" else "empate na liderança"
		else
			tail = `líder: {leaderName} ({leaderKills})`
		end
		top.Subtitle.Text = `Seus abates: {mine}/{GameConfig.PvP.KillsToWin} · {tail}`
	else
		topPanel.Visible = false
	end
end

local function updateBoss()
	local name = str(state, "BossName", "")
	local visible = current.mode == "PvE" and name ~= ""
	bossPanel.Visible = visible
	if not visible then
		return
	end
	local enraged = bool(state, "BossEnraged")
	boss.Name.Text = if enraged then `{name} · ENFURECIDO` else name
	boss.Name.TextColor3 = if enraged then THEME.BossEnraged else THEME.Title
	boss.Fill.BackgroundColor3 = if enraged then THEME.BossEnraged else THEME.Boss
	setFill(boss.Fill, num(state, "BossHealth", 0), true)
end

---------------------------------------------------------------- mensagens do servidor

local function showBanner(kind: string, text: string, duration: number)
	current.bannerToken += 1
	local token = current.bannerToken
	dropTweens(banner)
	banner.Text = text
	banner.TextColor3 = KIND_COLORS[kind] or THEME.Title
	banner.TextTransparency = 0
	banner.TextStrokeTransparency = 0.35
	banner.Visible = true
	bannerScale.Scale = 1.25
	tween(bannerScale, POP, { Scale = 1 })
	task.delay(math.max(0.6, duration - 0.35), function()
		if token ~= current.bannerToken then
			return
		end
		local t = tween(banner, FADE_OUT, { TextTransparency = 1, TextStrokeTransparency = 1 })
		t.Completed:Once(function(playback: Enum.PlaybackState)
			if playback == Enum.PlaybackState.Completed and token == current.bannerToken then
				banner.Visible = false
			end
		end)
	end)
end

local function removeToast(toast: Toast, quick: boolean)
	if toast.Dying then
		return
	end
	toast.Dying = true
	local t = tween(toast.Frame, if quick then FAST else FADE_OUT, { GroupTransparency = 1 })
	t.Completed:Once(function()
		local i = table.find(toasts, toast)
		if i then
			table.remove(toasts, i)
		end
		dropTweens(toast.Frame)
		toast.Frame:Destroy()
	end)
end

local function pushToast(kind: string, text: string, duration: number)
	local alive = 0
	for _, t in toasts do
		if not t.Dying then
			alive += 1
		end
	end
	if alive >= MAX_TOASTS then
		for _, t in toasts do
			if not t.Dying then
				removeToast(t, true)
				break
			end
		end
	end

	current.toastCounter += 1
	local accentColor = KIND_COLORS[kind] or THEME.Text
	local height = math.clamp(TextService:GetTextSize(text, 14, THEME.BodyFont, Vector2.new(340, 200)).Y + 14, 30, 64)
	local group = Instance.new("CanvasGroup")
	group.Name = "Toast"
	group.Size = UDim2.fromOffset(380, height)
	group.BackgroundColor3 = THEME.PanelDeep
	group.BackgroundTransparency = 0.08
	group.BorderSizePixel = 0
	group.GroupTransparency = 1
	group.LayoutOrder = current.toastCounter
	corner(group, 8)
	frame(group, "Accent", UDim2.new(0, 4, 1, 0), UDim2.new(), accentColor, 0)
	local message = label(group, "Text", text, THEME.BodyFont, 14, THEME.Text, UDim2.new(1, -28, 1, 0), UDim2.fromOffset(16, 0))
	message.TextWrapped = true
	if kind == "Reward" or kind == "Warn" then
		message.TextColor3 = accentColor
	end
	group.Parent = toastArea

	local toast: Toast = { Frame = group, Dying = false }
	table.insert(toasts, toast)
	tween(group, FAST, { GroupTransparency = 0 })
	task.delay(duration, function()
		removeToast(toast, false)
	end)
end

local function showDeath(text: string, duration: number)
	current.deathVisible = true
	current.deathUntil = os.clock() + duration
	current.deathMode = current.mode
	death.Title.Text = text
	deathFrame.Visible = true
	tween(deathFrame, FADE_IN, { BackgroundTransparency = 0.45 })
	tween(death.Title, FADE_IN, { TextTransparency = 0 })
	tween(death.Subtitle, FADE_IN, { TextTransparency = 0 })
	tickDeath()
	ensureTicker()
end

hudMessage.OnClientEvent:Connect(function(kind: unknown, message: unknown, duration: unknown)
	if type(message) ~= "string" or message == "" then
		return
	end
	local k = if type(kind) == "string" and KIND_COLORS[kind] ~= nil then kind else "Info"
	local d = if type(duration) == "number" and duration == duration then math.clamp(duration, 1, 15) else 4
	local text = clip(message, MAX_MESSAGE_CHARS)
	if k == "Death" then
		showDeath(text, d)
	elseif k == "Wave" or k == "Boss" or k == "Round" then
		showBanner(k, text, d)
	else
		pushToast(k, text, d)
	end
end)

---------------------------------------------------------------- modo, dados e personagem

local function applyMode()
	local mode = str(player, "SelectedMode", "Lobby")
	local previous = current.mode
	current.mode = mode
	status.ModeChip.Text = if mode == "Lobby" then "LOBBY" else mode
	status.ModeChip.BackgroundColor3 = GameConfig.ModeColors[mode] or THEME.Muted
	if mode == "Lobby" and previous ~= "Lobby" then
		current.menuWanted = true -- voltou ao Lobby: o menu reabre
	end
	refreshMenu()
	updateTopPanel()
	updateBoss()
	refreshButtons()
	maybeFirstTutorial()
end

local function onDataLoaded()
	if not bool(player, "DataLoaded") then
		return
	end
	current.gold = num(player, "Gold", 0)
	current.score = num(player, "Score", 0)
	current.popsArmed = true
	refreshMenu()
	maybeFirstTutorial()
end

local function requestOnce(key: string, gap: number): boolean
	local now = os.clock()
	if now - (lastRequest[key] or -math.huge) < gap then
		return false
	end
	lastRequest[key] = now
	return true
end

local function requestMode(mode: string)
	if requestOnce("mode", 0.6) then
		selectModeRemote:FireServer(mode)
	end
end

local function bindCharacter(char: Model)
	current.charToken += 1
	local token = current.charToken
	for _, connection in charConnections do
		connection:Disconnect()
	end
	table.clear(charConnections)
	hideDeath()

	local found = char:WaitForChild("Humanoid", 10)
	if token ~= current.charToken or not found or not found:IsA("Humanoid") then
		return
	end
	local hum = found :: Humanoid
	table.insert(
		charConnections,
		hum.HealthChanged:Connect(function()
			updateHealth(hum, false)
		end)
	)
	table.insert(
		charConnections,
		hum:GetPropertyChangedSignal("MaxHealth"):Connect(function()
			updateHealth(hum, true)
		end)
	)
	updateHealth(hum, true)
end

---------------------------------------------------------------- ligações

local ATTRIBUTE_HANDLERS: { [string]: () -> () } = {
	SelectedClass = applyClass,
	SelectedMode = applyMode,
	Gold = onGold,
	Score = onScore,
	Stamina = updateStamina,
	MaxStamina = updateStamina,
	Posture = updatePosture,
	MaxPosture = updatePosture,
	PvPRoundKills = updateTopPanel,
	HighestWave = updateRecords,
	PvPKills = updateRecords,
	PvPWins = updateRecords,
	DataOffline = updateRecords,
	DataLoaded = onDataLoaded,
}

player.AttributeChanged:Connect(function(name: string)
	local handler = ATTRIBUTE_HANDLERS[name]
	if handler then
		handler()
	end
end)

state.AttributeChanged:Connect(function(name: string)
	if name == "BossName" or name == "BossHealth" or name == "BossEnraged" then
		updateBoss()
	else
		updateTopPanel()
	end
end)

for id, card in menu.Cards do
	card.Button.Activated:Connect(function()
		card.Scale.Scale = 0.95
		tween(card.Scale, POP, { Scale = 1 })
		if current.mode == "Lobby" and current.class ~= id and requestOnce("class", 0.3) then
			selectClassRemote:FireServer(id)
		end
	end)
end

menu.PvE.Activated:Connect(function()
	requestMode("PvE")
end)
menu.PvP.Activated:Connect(function()
	requestMode("PvP")
end)
menu.Help.Activated:Connect(function()
	setTutorialVisible(true)
end)
menu.Close.Activated:Connect(function()
	current.menuWanted = false
	refreshMenu()
end)
tutorial.Ok.Activated:Connect(function()
	setTutorialVisible(false)
end)
hudButtons.Lobby.Activated:Connect(function()
	requestMode("Lobby")
end)
hudButtons.Menu.Activated:Connect(function()
	current.menuWanted = true
	refreshMenu()
end)
hudButtons.Help.Activated:Connect(function()
	setTutorialVisible(true)
end)

UserInputService.InputBegan:Connect(function(input: InputObject, processed: boolean)
	if processed or input.KeyCode ~= Enum.KeyCode.M or current.mode ~= "Lobby" then
		return
	end
	current.menuWanted = not current.menuShown
	refreshMenu()
end)

player.CharacterAdded:Connect(bindCharacter)
if player.Character then
	task.spawn(bindCharacter, player.Character)
end

-- A barra de vida e a mochila padrão do Roblox dão lugar ao HUD (o IRONBOUND não usa ferramentas).
task.spawn(function()
	for _ = 1, 10 do
		local ok = pcall(function()
			StarterGui:SetCoreGuiEnabled(Enum.CoreGuiType.Health, false)
			StarterGui:SetCoreGuiEnabled(Enum.CoreGuiType.Backpack, false)
		end)
		if ok then
			return
		end
		task.wait(0.5)
	end
end)

applyClass()
onGold()
onScore()
updateStamina()
updatePosture()
updateRecords()
applyMode()
onDataLoaded()
