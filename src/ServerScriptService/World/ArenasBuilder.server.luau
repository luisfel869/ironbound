--!strict
--[[
	IRONBOUND · ArenasBuilder (Script)
	ServerScriptService.World.ArenasBuilder

	Monta as três áreas do jogo no Workspace, uma vez, quando o servidor sobe:
	  • LobbyArea  — pátio de entrada com a placa de treino rápido e os estandartes das classes.
	  • ArenaPvE   — ruínas de pedra para as ondas (pontos de nascimento dos inimigos e do chefe).
	  • ArenaPvP   — arena fechada de masmorra, com oito pontos de nascimento na borda.

	O jogo inteiro é de blocos de propósito: os modelos finais vêm do Blender na Fase 4, e quem
	quiser montar uma arena à mão no Studio só precisa marcar os pontos de nascimento com as
	tags de GameConfig.Tags. Se a pasta de uma área já existe no Workspace, ela não é refeita.

	Quando termina, liga o combate e o nascimento e avisa o mundo: atributo IronboundWorldReady
	no Workspace (o WaveManager espera por ele).
]]

local CollectionService = game:GetService("CollectionService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local ServerScriptService = game:GetService("ServerScriptService")
local Workspace = game:GetService("Workspace")

local GameConfig = require(ReplicatedStorage:WaitForChild("Modules"):WaitForChild("GameConfig"))
local CombatService = require(ServerScriptService:WaitForChild("Combat"):WaitForChild("CombatService"))
local SpawnService = require(script.Parent:WaitForChild("SpawnService"))

local GROUND = GameConfig.Arenas.GroundY -- altura do topo dos pisos
local TAGS = GameConfig.Tags
local rng = Random.new(20261204) -- mesma sorte em todo servidor: as arenas saem sempre iguais

local COLORS = {
	LobbyStone = Color3.fromRGB(52, 50, 58),
	LobbyWall = Color3.fromRGB(70, 66, 76),
	RuinStone = Color3.fromRGB(72, 78, 70),
	RuinWall = Color3.fromRGB(88, 92, 86),
	RuinPillar = Color3.fromRGB(104, 108, 100),
	Moss = Color3.fromRGB(62, 92, 56),
	DungeonStone = Color3.fromRGB(42, 38, 44),
	DungeonWall = Color3.fromRGB(62, 54, 64),
	Crate = Color3.fromRGB(110, 80, 52),
	Rune = Color3.fromRGB(70, 155, 225),
	RuneDark = Color3.fromRGB(26, 52, 80),
	Ember = Color3.fromRGB(255, 160, 70),
	Wood = Color3.fromRGB(70, 48, 32),
	Iron = Color3.fromRGB(45, 42, 46),
	LobbyPad = GameConfig.ModeColors.Lobby,
	PvEPad = GameConfig.ModeColors.PvE,
	PvPPad = GameConfig.ModeColors.PvP,
	EnemyPad = Color3.fromRGB(160, 70, 70),
}

type PartOptions = {
	Shape: Enum.PartType?,
	Transparency: number?,
	Decor: boolean?, -- sem colisão, sem toque e fora das consultas (raios ignoram)
	Collide: boolean?,
}

---------------------------------------------------------------- peças

local function part(
	parent: Instance,
	name: string,
	size: Vector3,
	cframe: CFrame,
	color: Color3,
	material: Enum.Material,
	options: PartOptions?
): Part
	local p = Instance.new("Part")
	p.Name = name
	p.Anchored = true
	p.Size = size
	p.CFrame = cframe
	p.Color = color
	p.Material = material
	p.TopSurface = Enum.SurfaceType.Smooth
	p.BottomSurface = Enum.SurfaceType.Smooth
	if options then
		if options.Shape then
			p.Shape = options.Shape
		end
		if options.Transparency then
			p.Transparency = options.Transparency
		end
		if options.Collide == false then
			p.CanCollide = false
		end
		if options.Decor then
			p.CanCollide = false
			p.CanTouch = false
			p.CanQuery = false
			p.CastShadow = false
		end
	end
	p.Parent = parent
	return p
end

-- Disco em pé (cilindro de eixo vertical). `position` é o centro do disco.
local function disc(
	parent: Instance,
	name: string,
	diameter: number,
	height: number,
	position: Vector3,
	color: Color3,
	material: Enum.Material,
	options: PartOptions?
): Part
	local opts: PartOptions = options or {}
	opts.Shape = Enum.PartType.Cylinder
	return part(
		parent,
		name,
		Vector3.new(height, diameter, diameter),
		CFrame.new(position) * CFrame.Angles(0, 0, math.rad(90)),
		color,
		material,
		opts
	)
end

-- Ponto no chão da área: `x` e `z` relativos ao centro, `h` acima do topo do piso.
local function at(center: Vector3, x: number, h: number, z: number): Vector3
	return Vector3.new(center.X + x, GROUND + h, center.Z + z)
end

local function areaCenter(position: Vector3): Vector3
	return Vector3.new(position.X, 0, position.Z)
end

local function floorSlab(parent: Instance, name: string, center: Vector3, size: number, color: Color3, material: Enum.Material)
	part(parent, name, Vector3.new(size, 2, size), CFrame.new(center.X, GROUND - 1, center.Z), color, material)
end

-- Quatro muros por fora do piso, com beiral em cima e uma torre em cada canto.
local function walls(
	parent: Instance,
	center: Vector3,
	size: number,
	height: number,
	thickness: number,
	color: Color3,
	material: Enum.Material
)
	local folder = Instance.new("Folder")
	folder.Name = "Walls"
	local offset = size * 0.5 + thickness * 0.5
	local wallHeight = height + 2 -- desce 2 abaixo do topo do piso, sem frestas
	local midY = GROUND - 2 + wallHeight * 0.5
	local longLength = size + 2 * thickness

	part(folder, "WallNorth", Vector3.new(longLength, wallHeight, thickness), CFrame.new(center.X, midY, center.Z - offset), color, material)
	part(folder, "WallSouth", Vector3.new(longLength, wallHeight, thickness), CFrame.new(center.X, midY, center.Z + offset), color, material)
	part(folder, "WallWest", Vector3.new(thickness, wallHeight, size), CFrame.new(center.X - offset, midY, center.Z), color, material)
	part(folder, "WallEast", Vector3.new(thickness, wallHeight, size), CFrame.new(center.X + offset, midY, center.Z), color, material)

	local capY = GROUND + height + 0.5
	local capColor = color:Lerp(Color3.new(0, 0, 0), 0.18)
	part(folder, "CapNorth", Vector3.new(longLength, 1, thickness + 1), CFrame.new(center.X, capY, center.Z - offset), capColor, material)
	part(folder, "CapSouth", Vector3.new(longLength, 1, thickness + 1), CFrame.new(center.X, capY, center.Z + offset), capColor, material)
	part(folder, "CapWest", Vector3.new(thickness + 1, 1, size), CFrame.new(center.X - offset, capY, center.Z), capColor, material)
	part(folder, "CapEast", Vector3.new(thickness + 1, 1, size), CFrame.new(center.X + offset, capY, center.Z), capColor, material)

	local towerSide = thickness + 3
	local towerHeight = height + 5
	local towerY = GROUND - 2 + (towerHeight + 2) * 0.5
	for _, sx in { -1, 1 } do
		for _, sz in { -1, 1 } do
			part(
				folder,
				"Tower",
				Vector3.new(towerSide, towerHeight + 2, towerSide),
				CFrame.new(center.X + sx * offset, towerY, center.Z + sz * offset),
				capColor,
				material
			)
		end
	end
	folder.Parent = parent
end

local function torch(parent: Instance, index: number, base: Vector3)
	local model = Instance.new("Model")
	model.Name = "Torch_" .. tostring(index)
	part(model, "Pole", Vector3.new(0.6, 5, 0.6), CFrame.new(base + Vector3.new(0, 2.5, 0)), COLORS.Wood, Enum.Material.Wood)
	part(model, "Bowl", Vector3.new(1.8, 0.6, 1.8), CFrame.new(base + Vector3.new(0, 5.2, 0)), COLORS.Iron, Enum.Material.Metal)
	local flame = part(
		model,
		"Flame",
		Vector3.new(1, 1, 1),
		CFrame.new(base + Vector3.new(0, 5.9, 0)),
		COLORS.Ember,
		Enum.Material.SmoothPlastic,
		{ Transparency = 1, Decor = true }
	)
	local fire = Instance.new("Fire")
	fire.Heat = 6
	fire.Size = 4
	fire.Color = Color3.fromRGB(255, 140, 40)
	fire.SecondaryColor = Color3.fromRGB(255, 60, 20)
	fire.Parent = flame
	local light = Instance.new("PointLight")
	light.Color = Color3.fromRGB(255, 170, 90)
	light.Brightness = 1.6
	light.Range = 18
	light.Shadows = false
	light.Parent = flame
	model.Parent = parent
end

local function torches(parent: Instance, center: Vector3, offsets: { Vector2 })
	local folder = Instance.new("Folder")
	folder.Name = "Torches"
	for i, offset in offsets do
		torch(folder, i, at(center, offset.X, 0, offset.Y))
	end
	folder.Parent = parent
end

-- Ponto de nascimento do jogador, marcado com a tag do modo. Fica de frente para `lookAt`.
local function spawnPad(parent: Instance, name: string, position: Vector3, lookAt: Vector3, tag: string, color: Color3)
	local pad = Instance.new("SpawnLocation")
	pad.Name = name
	pad.Anchored = true
	pad.Size = Vector3.new(6, 0.4, 6)
	pad.CFrame = CFrame.lookAt(position, Vector3.new(lookAt.X, position.Y, lookAt.Z))
	pad.Color = color
	pad.Material = Enum.Material.Neon
	pad.Transparency = 0.35
	pad.TopSurface = Enum.SurfaceType.Smooth
	pad.BottomSurface = Enum.SurfaceType.Smooth
	pad.Neutral = true
	pad.Duration = 0 -- sem campo de força: a invulnerabilidade de nascimento é do CombatService
	pad.AllowTeamChangeOnTouch = false
	CollectionService:AddTag(pad, tag)
	pad.Parent = parent
end

-- Ponto invisível dos inimigos (e do chefe): só marca o lugar.
local function markerPart(parent: Instance, name: string, position: Vector3, tag: string?): Part
	local marker = part(
		parent,
		name,
		Vector3.new(4, 1, 4),
		CFrame.new(position),
		COLORS.EnemyPad,
		Enum.Material.SmoothPlastic,
		{ Transparency = 1, Decor = true }
	)
	if tag then
		CollectionService:AddTag(marker, tag)
	end
	return marker
end

-- Arco de pedra: duas pernas e uma verga, no referencial de `base` (a frente é o -Z de `base`).
local function arch(parent: Instance, name: string, base: CFrame, span: number, height: number, color: Color3)
	local model = Instance.new("Model")
	model.Name = name
	part(model, "LegLeft", Vector3.new(4, height, 4), base * CFrame.new(-span * 0.5, height * 0.5, 0), color, Enum.Material.Rock)
	part(model, "LegRight", Vector3.new(4, height, 4), base * CFrame.new(span * 0.5, height * 0.5, 0), color, Enum.Material.Rock)
	part(model, "Lintel", Vector3.new(span + 6, 3, 4), base * CFrame.new(0, height + 1.5, 0), color, Enum.Material.Rock)
	model.Parent = parent
end

local function newTextLabel(parent: Instance, name: string, text: string, size: UDim2, position: UDim2): TextLabel
	local label = Instance.new("TextLabel")
	label.Name = name
	label.BackgroundTransparency = 1
	label.Size = size
	label.Position = position
	label.Text = text
	label.TextColor3 = Color3.fromRGB(240, 236, 222)
	label.Parent = parent
	return label
end

---------------------------------------------------------------- Lobby

local function tutorialBoard(parent: Instance, position: Vector3)
	-- Frente voltada para +Z (o centro do Lobby): giro de 180° em Y.
	local base = CFrame.new(position) * CFrame.Angles(0, math.pi, 0)
	local board = part(parent, "TutorialBoard", Vector3.new(20, 8, 0.8), base, Color3.fromRGB(34, 36, 44), Enum.Material.Slate)
	part(parent, "BoardPostLeft", Vector3.new(0.8, 11, 0.8), CFrame.new(position + Vector3.new(-10.4, -1.5, 0)), COLORS.Wood, Enum.Material.Wood)
	part(parent, "BoardPostRight", Vector3.new(0.8, 11, 0.8), CFrame.new(position + Vector3.new(10.4, -1.5, 0)), COLORS.Wood, Enum.Material.Wood)

	local gui = Instance.new("SurfaceGui")
	gui.Name = "TutorialGui"
	gui.Face = Enum.NormalId.Front
	gui.SizingMode = Enum.SurfaceGuiSizingMode.FixedSize
	gui.CanvasSize = Vector2.new(1000, 400)
	gui.LightInfluence = 0
	gui.Parent = board

	local backdrop = Instance.new("Frame")
	backdrop.Name = "Backdrop"
	backdrop.Size = UDim2.fromScale(1, 1)
	backdrop.BackgroundColor3 = Color3.fromRGB(24, 26, 32)
	backdrop.BorderSizePixel = 0
	backdrop.Parent = gui

	local border = Instance.new("UIStroke")
	border.Color = Color3.fromRGB(214, 170, 84)
	border.Thickness = 6
	border.Parent = backdrop

	local title = newTextLabel(backdrop, "Title", "TREINO RÁPIDO", UDim2.fromScale(1, 0.24), UDim2.fromScale(0, 0.04))
	title.Font = Enum.Font.Antique
	title.TextSize = 72
	title.TextColor3 = Color3.fromRGB(255, 215, 138)

	local key = '<b><font color="#FFD78A">%s</font></b>'
	local lines = {
		string.format(key, "M1 / X") .. "   Combo leve de 4 golpes",
		string.format(key, "M2 / Y") .. "   Golpe pesado",
		string.format(key, "F / B") .. "   Bloquear — no instante do golpe é Parry perfeito",
		string.format(key, "Q / Shift") .. "   Dash        " .. string.format(key, "E / A") .. "   Habilidade",
	}
	local body = newTextLabel(backdrop, "Body", table.concat(lines, "\n"), UDim2.new(1, -60, 0.68, 0), UDim2.new(0, 30, 0.28, 0))
	body.Font = Enum.Font.GothamMedium
	body.TextSize = 38
	body.RichText = true
	body.TextXAlignment = Enum.TextXAlignment.Left
	body.TextYAlignment = Enum.TextYAlignment.Top
	body.TextWrapped = true
end

-- string.upper trabalha byte a byte e não conhece acentos ("Bárbaro" viraria "BáRBARO").
local ACCENT_UPPER: { [string]: string } = {
	["á"] = "Á",
	["à"] = "À",
	["â"] = "Â",
	["ã"] = "Ã",
	["é"] = "É",
	["ê"] = "Ê",
	["í"] = "Í",
	["ó"] = "Ó",
	["ô"] = "Ô",
	["õ"] = "Õ",
	["ú"] = "Ú",
	["ç"] = "Ç",
}

local function upper(text: string): string
	local result = string.upper(text)
	for lower, capital in ACCENT_UPPER do
		result = string.gsub(result, lower, capital)
	end
	return result
end

local function classBanner(parent: Instance, classId: string, base: CFrame)
	local cfg = GameConfig.GetClass(classId)
	local cloth = part(
		parent,
		"Banner_" .. classId,
		Vector3.new(5, 8, 0.3),
		base,
		cfg.Color,
		Enum.Material.Fabric
	)
	local gui = Instance.new("SurfaceGui")
	gui.Face = Enum.NormalId.Front
	gui.SizingMode = Enum.SurfaceGuiSizingMode.FixedSize
	gui.CanvasSize = Vector2.new(250, 400)
	gui.LightInfluence = 0.3
	gui.Parent = cloth

	local name = newTextLabel(gui, "ClassName", upper(cfg.DisplayName), UDim2.new(1, -16, 0.2, 0), UDim2.fromScale(0.03, 0.12))
	name.Font = Enum.Font.Antique
	name.TextScaled = true
	name.TextColor3 = Color3.fromRGB(255, 226, 160)
	local weapon = newTextLabel(gui, "WeaponName", cfg.WeaponName, UDim2.new(1, -24, 0.3, 0), UDim2.new(0, 12, 0.58, 0))
	weapon.Font = Enum.Font.GothamMedium
	weapon.TextScaled = true
	weapon.TextWrapped = true
	weapon.TextColor3 = Color3.fromRGB(240, 236, 222)
end

local function buildLobby()
	if Workspace:FindFirstChild("LobbyArea") then
		return
	end
	local A = GameConfig.Arenas.Lobby
	local center = areaCenter(GameConfig.ArenaPositions.LobbySpawn)
	local folder = Instance.new("Folder")
	folder.Name = "LobbyArea"

	floorSlab(folder, "LobbyFloor", center, A.Size, COLORS.LobbyStone, Enum.Material.Cobblestone)
	walls(folder, center, A.Size, A.WallHeight, 2, COLORS.LobbyWall, Enum.Material.Brick)

	-- Pedestal central com anel de runa.
	disc(folder, "Dais", 22, 0.6, at(center, 0, 0.3, 0), Color3.fromRGB(78, 74, 86), Enum.Material.Slate)
	disc(folder, "DaisRune", 17, 0.12, at(center, 0, 0.66, 0), COLORS.LobbyPad, Enum.Material.Neon, { Decor = true })
	disc(folder, "DaisInner", 13, 0.16, at(center, 0, 0.68, 0), Color3.fromRGB(78, 74, 86), Enum.Material.Slate, { Decor = true })

	-- Três pontos de nascimento no lado sul, olhando para o norte (onde fica a placa).
	local spawns = Instance.new("Folder")
	spawns.Name = "LobbySpawns"
	for i, x in { -7, 0, 7 } do
		local z = if x == 0 then 24 else 22
		spawnPad(spawns, "LobbySpawn_" .. tostring(i), at(center, x, 0.2, z), at(center, x, 0.2, z - 10), TAGS.LobbySpawn, COLORS.LobbyPad)
	end
	spawns.Parent = folder

	tutorialBoard(folder, at(center, 0, 7, -20))

	-- Estandartes das classes nas paredes laterais (voltados para o centro).
	local order = GameConfig.ClassOrder
	local bannerSpots = {
		{ x = -(A.Size * 0.5) + 0.35, z = -10, yaw = -math.pi * 0.5 },
		{ x = -(A.Size * 0.5) + 0.35, z = 10, yaw = -math.pi * 0.5 },
		{ x = A.Size * 0.5 - 0.35, z = -10, yaw = math.pi * 0.5 },
		{ x = A.Size * 0.5 - 0.35, z = 10, yaw = math.pi * 0.5 },
	}
	for i, classId in order do
		local spot = bannerSpots[i]
		if spot then
			local position = at(center, spot.x, 7.5, spot.z)
			classBanner(folder, classId, CFrame.new(position) * CFrame.Angles(0, spot.yaw, 0))
		end
	end

	local half = A.Size * 0.5 - 5
	torches(folder, center, {
		Vector2.new(-half, -half),
		Vector2.new(half, -half),
		Vector2.new(-half, half),
		Vector2.new(half, half),
		Vector2.new(-half, 0),
		Vector2.new(half, 0),
	})

	folder.Parent = Workspace
end

---------------------------------------------------------------- Arena PvE

local function buildPvE()
	if Workspace:FindFirstChild("ArenaPvE") then
		return
	end
	local A = GameConfig.Arenas.PvE
	local center = areaCenter(GameConfig.ArenaPositions.PvESpawn)
	local folder = Instance.new("Folder")
	folder.Name = "ArenaPvE"

	floorSlab(folder, "RuinsFloor", center, A.Size, COLORS.RuinStone, Enum.Material.Cobblestone)
	walls(folder, center, A.Size, A.WallHeight, 2, COLORS.RuinWall, Enum.Material.Slate)

	local decor = Instance.new("Folder")
	decor.Name = "Decor"

	-- Musgo no chão (lajes finas, cada uma um pouco mais alta que a anterior: sem briga de textura).
	for i = 1, 7 do
		local w = rng:NextNumber(8, 16)
		local d = rng:NextNumber(8, 16)
		local x = rng:NextNumber(-48, 48)
		local z = rng:NextNumber(-48, 48)
		part(
			decor,
			"Moss_" .. tostring(i),
			Vector3.new(w, 0.12, d),
			CFrame.new(at(center, x, 0.06 + i * 0.005, z)) * CFrame.Angles(0, rng:NextNumber(0, math.pi), 0),
			COLORS.Moss,
			Enum.Material.Grass,
			{ Decor = true }
		)
	end

	-- Círculo de runas no centro.
	disc(decor, "RuneCircle", 26, 0.3, at(center, 0, 0.15, 0), COLORS.Rune, Enum.Material.Neon, { Decor = true })
	disc(decor, "RuneRing", 21, 0.34, at(center, 0, 0.17, 0), COLORS.RuneDark, Enum.Material.Slate, { Decor = true })
	disc(decor, "RuneCore", 8, 0.38, at(center, 0, 0.19, 0), COLORS.Rune, Enum.Material.Neon, { Decor = true })

	-- Pilares quebrados (alturas diferentes) com um pedaço caído ao lado.
	local pillarHeights = { 12, 9, 12, 6 }
	local pillarSpots = { Vector2.new(-22, -18), Vector2.new(22, -18), Vector2.new(-22, 18), Vector2.new(22, 18) }
	for i, spot in pillarSpots do
		local h = pillarHeights[i]
		part(decor, "RuinedPillar_" .. tostring(i), Vector3.new(5, h, 5), CFrame.new(at(center, spot.X, h * 0.5, spot.Y)), COLORS.RuinPillar, Enum.Material.Rock)
		if h < 12 then
			part(
				decor,
				"FallenChunk_" .. tostring(i),
				Vector3.new(4, 2.5, 3),
				CFrame.new(at(center, spot.X + 5, 1.25, spot.Y + 2)) * CFrame.Angles(0, 0.6, 0.2),
				COLORS.RuinPillar,
				Enum.Material.Rock
			)
		end
	end

	-- Arcos: um sobre o portão norte (por onde o chefe entra) e um em cada lado.
	arch(decor, "ArchNorth", CFrame.new(at(center, 0, 0, -47)), 18, 11, COLORS.RuinPillar)
	arch(decor, "ArchWest", CFrame.new(at(center, -48, 0, 0)) * CFrame.Angles(0, math.pi * 0.5, 0), 18, 10, COLORS.RuinPillar)
	arch(decor, "ArchEast", CFrame.new(at(center, 48, 0, 0)) * CFrame.Angles(0, math.pi * 0.5, 0), 18, 10, COLORS.RuinPillar)

	-- Colunas caídas e muretas baixas (cobertura que dá para pular).
	local fallen = { { x = -30, z = 34, yaw = 0.5 }, { x = 28, z = -34, yaw = -0.9 } }
	for i, c in fallen do
		part(
			decor,
			"FallenColumn_" .. tostring(i),
			Vector3.new(14, 3.6, 3.6),
			CFrame.new(at(center, c.x, 1.8, c.z)) * CFrame.Angles(0, c.yaw, 0),
			COLORS.RuinPillar,
			Enum.Material.Rock,
			{ Shape = Enum.PartType.Cylinder }
		)
	end
	local lowWalls = {
		{ x = -38, z = 14, yaw = 0.35 },
		{ x = 38, z = 14, yaw = -0.35 },
		{ x = -16, z = -24, yaw = 0 },
		{ x = 16, z = -24, yaw = 0 },
	}
	for i, w in lowWalls do
		part(
			decor,
			"LowWall_" .. tostring(i),
			Vector3.new(14, 3, 2.5),
			CFrame.new(at(center, w.x, 1.5, w.z)) * CFrame.Angles(0, w.yaw, 0),
			COLORS.RuinWall,
			Enum.Material.Slate
		)
	end

	-- Entulho solto: só enfeite, não atrapalha ninguém.
	for i = 1, 16 do
		local s = rng:NextNumber(1, 2.4)
		part(
			decor,
			"Rubble_" .. tostring(i),
			Vector3.new(s, s * 0.7, s * rng:NextNumber(0.8, 1.3)),
			CFrame.new(at(center, rng:NextNumber(-55, 55), s * 0.25, rng:NextNumber(-55, 55)))
				* CFrame.Angles(rng:NextNumber(0, 1), rng:NextNumber(0, 6), rng:NextNumber(0, 1)),
			COLORS.RuinPillar:Lerp(Color3.new(0, 0, 0), rng:NextNumber(0, 0.3)),
			Enum.Material.Rock,
			{ Decor = true }
		)
	end
	decor.Parent = folder

	-- Pontos dos inimigos: três ao norte e quatro nas laterais. O chefe tem o seu, fora da tag.
	local enemySpawns = Instance.new("Folder")
	enemySpawns.Name = "EnemySpawns"
	local enemySpots = {
		Vector2.new(-26, -52),
		Vector2.new(0, -54),
		Vector2.new(26, -52),
		Vector2.new(-54, -16),
		Vector2.new(54, -16),
		Vector2.new(-54, 16),
		Vector2.new(54, 16),
	}
	for i, spot in enemySpots do
		markerPart(enemySpawns, "EnemySpawn_" .. tostring(i), at(center, spot.X, 0.5, spot.Y), TAGS.EnemySpawn)
	end
	enemySpawns.Parent = folder
	markerPart(folder, "BossSpawn", at(center, 0, 0.5, -42), nil)

	-- Pontos dos jogadores: lado sul, olhando para o norte.
	local spawns = Instance.new("Folder")
	spawns.Name = "PvESpawns"
	for i, x in { -7, 0, 7 } do
		local z = if x == 0 then 51 else 49
		spawnPad(spawns, "PvESpawn_" .. tostring(i), at(center, x, 0.2, z), at(center, x, 0.2, z - 10), TAGS.PvESpawn, COLORS.PvEPad)
	end
	spawns.Parent = folder

	local half = A.Size * 0.5 - 4
	torches(folder, center, {
		Vector2.new(-half, -half),
		Vector2.new(half, -half),
		Vector2.new(-half, half),
		Vector2.new(half, half),
		Vector2.new(0, -half),
		Vector2.new(0, half),
		Vector2.new(-half, 0),
		Vector2.new(half, 0),
	})

	folder.Parent = Workspace
end

---------------------------------------------------------------- Arena PvP

local function buildPvP()
	if Workspace:FindFirstChild("ArenaPvP") then
		return
	end
	local A = GameConfig.Arenas.PvP
	local center = areaCenter(GameConfig.ArenaPositions.PvPSpawn)
	local folder = Instance.new("Folder")
	folder.Name = "ArenaPvP"

	floorSlab(folder, "DungeonFloor", center, A.Size, COLORS.DungeonStone, Enum.Material.Slate)
	walls(folder, center, A.Size, A.WallHeight, 3, COLORS.DungeonWall, Enum.Material.Brick)

	local decor = Instance.new("Folder")
	decor.Name = "Decor"

	-- Plataforma central baixa (0,8 de altura) com anel.
	part(decor, "CentralDais", Vector3.new(22, 0.8, 22), CFrame.new(at(center, 0, 0.4, 0)), Color3.fromRGB(70, 64, 76), Enum.Material.Slate)
	disc(decor, "DaisRing", 17, 0.1, at(center, 0, 0.85, 0), COLORS.PvPPad, Enum.Material.Neon, { Decor = true })
	disc(decor, "DaisCore", 12, 0.12, at(center, 0, 0.86, 0), Color3.fromRGB(70, 64, 76), Enum.Material.Slate, { Decor = true })

	-- Caixotes de 6 studs: cobertura que também dá para escalar (o pulo passa de 7).
	local crates = { Vector2.new(-18, 0), Vector2.new(18, 0), Vector2.new(0, -20), Vector2.new(0, 20) }
	for i, spot in crates do
		part(decor, "Crate_" .. tostring(i), Vector3.new(6, 6, 6), CFrame.new(at(center, spot.X, 3, spot.Y)), COLORS.Crate, Enum.Material.WoodPlanks)
	end

	-- Pilares e muretas.
	for i, spot in { Vector2.new(-28, -28), Vector2.new(28, -28), Vector2.new(-28, 28), Vector2.new(28, 28) } do
		part(decor, "Pillar_" .. tostring(i), Vector3.new(4, 14, 4), CFrame.new(at(center, spot.X, 7, spot.Y)), COLORS.DungeonWall, Enum.Material.Brick)
	end
	local lowWalls = {
		{ x = -32, z = 10, yaw = math.pi * 0.5 },
		{ x = 32, z = -10, yaw = math.pi * 0.5 },
		{ x = 10, z = -32, yaw = 0 },
		{ x = -10, z = 32, yaw = 0 },
	}
	for i, w in lowWalls do
		part(
			decor,
			"LowWall_" .. tostring(i),
			Vector3.new(12, 3, 2),
			CFrame.new(at(center, w.x, 1.5, w.z)) * CFrame.Angles(0, w.yaw, 0),
			COLORS.DungeonWall,
			Enum.Material.Brick
		)
	end
	decor.Parent = folder

	-- Oito pontos de nascimento na borda, todos olhando para o centro.
	local spawns = Instance.new("Folder")
	spawns.Name = "PvPSpawns"
	local spots = {
		Vector2.new(-40, -40),
		Vector2.new(40, -40),
		Vector2.new(-40, 40),
		Vector2.new(40, 40),
		Vector2.new(0, -42),
		Vector2.new(0, 42),
		Vector2.new(-42, 0),
		Vector2.new(42, 0),
	}
	for i, spot in spots do
		spawnPad(spawns, "PvPSpawn_" .. tostring(i), at(center, spot.X, 0.2, spot.Y), at(center, 0, 0.2, 0), TAGS.PvPSpawn, COLORS.PvPPad)
	end
	spawns.Parent = folder

	torches(folder, center, {
		Vector2.new(-44, -20),
		Vector2.new(-44, 20),
		Vector2.new(44, -20),
		Vector2.new(44, 20),
		Vector2.new(-20, -44),
		Vector2.new(20, -44),
		Vector2.new(-20, 44),
		Vector2.new(20, 44),
	})

	folder.Parent = Workspace
end

---------------------------------------------------------------- partida

-- O SpawnLocation que vem no modelo padrão do Studio ficaria no meio do Lobby: esconde em tempo de
-- execução (não mexe no lugar salvo). Os pontos do jogo são os que têm tag.
local function hideTemplateSpawn()
	local template = Workspace:FindFirstChild("SpawnLocation")
	if not template or not template:IsA("SpawnLocation") then
		return
	end
	for _, tag in { TAGS.LobbySpawn, TAGS.PvESpawn, TAGS.PvPSpawn } do
		if CollectionService:HasTag(template, tag) then
			return
		end
	end
	template.Enabled = false
	template.Transparency = 1
	template.CanCollide = false
	template.CanQuery = false
	template.CanTouch = false
	for _, descendant in template:GetDescendants() do
		if descendant:IsA("Decal") or descendant:IsA("Texture") then
			descendant.Transparency = 1
		end
	end
end

buildLobby()
buildPvE()
buildPvP()
hideTemplateSpawn()

CombatService.Start()
SpawnService.Start()
Workspace:SetAttribute("IronboundWorldReady", true)
print("[ArenasBuilder] Lobby, Arena PvE e Arena PvP prontas")
