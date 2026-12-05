--!strict
--[[
	IRONBOUND · EnemyFactory (ModuleScript)
	ServerScriptService.World.EnemyFactory

	Monta o corpo de cada inimigo e o entrega já registrado no CombatService.

	O corpo é um rig R6 construído direto no tamanho final (sem ScaleTo) com as juntas
	"Right Shoulder", "Left Shoulder", "Right Hip" e "Left Hip" dentro do Torso: é nelas que o
	CombatClient escreve a pose do golpe, do escudo e da passada (gira em volta da posição do C0).
	Por isso ombros e quadris seguem a geometria do avatar clássico: ombro a meio bloco do topo do
	tronco, quadril na base. Ao mudar o rig, mantenha essa regra.

	Armas, escudo, chifres e armaduras são blocos soldados (WeldConstraint) nos membros: acompanham a
	pose sem custo.

	Fase 4: corpo de avatar. Se existir ServerStorage.IronboundAssets.Enemies.<EnemyId> (um avatar
	R15 com AnimationConstraint), o inimigo nasce dele, e a arma vem de
	ServerStorage.IronboundAssets.EnemyWeapons (ver BODY_FITS). Sem o modelo, vale o corpo de blocos
	acima: o jogo nunca fica sem inimigo. O corpo de avatar segue o mesmo contrato do de blocos:
	raiz (2 × 2 × 1 × escala) com o centro a 3 × escala acima dos pés, que é o que a EnemyAI e o
	alcance vertical do CombatService esperam.

	Arma de inimigo (Model com uma MeshPart e um Attachment "Grip" dentro dela, atributo Length):
	o Grip fica no punho, com +Y para a ponta, +X no sentido do fio e +Z na espessura. Escudo: Grip
	no centro das costas, +Z para a frente; atributo Length = diâmetro. A arma é encaixada pensando
	no braço caído (RigPose): é assim que o CombatClient mostra o inimigo.

	Todo inimigo nasce em Workspace.ActiveEnemies (a pasta é criada ao carregar este módulo, porque o
	CombatClient espera por ela ao entrar). Atributos do modelo: EnemyId, WaveNumber, MaxHealth,
	Scale, IsBoss, BlocksFrontal, ScaledDamage (dano já escalado pela onda).

	API: Create, GetFolder
]]

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local ServerScriptService = game:GetService("ServerScriptService")
local ServerStorage = game:GetService("ServerStorage")
local Workspace = game:GetService("Workspace")

local Modules = ReplicatedStorage:WaitForChild("Modules")
local GameConfig = require(Modules:WaitForChild("GameConfig"))
local RigPose = require(Modules:WaitForChild("RigPose"))
local CombatService = require(ServerScriptService:WaitForChild("Combat"):WaitForChild("CombatService"))

type EnemyConfig = GameConfig.EnemyConfig

local FOLDER_NAME = "ActiveEnemies"
local GUARD_PITCH = 1.05 -- igual a LEFT_ARM_GUARD do CombatClient: o escudo é montado para esta pose

local C = Color3.fromRGB

---------------------------------------------------------------- tipos

-- Proporções do corpo, em blocos de um avatar clássico (o tamanho final vem do Scale do inimigo).
type Look = {
	Thickness: number, -- espessura dos braços e pernas (1 = clássico)
	TorsoWidth: number, -- largura do tronco (2 = clássico)
	TorsoDepth: number, -- profundidade do tronco (1 = clássico)
	HeadSize: Vector3, -- cabeça Ball precisa de lados iguais
	HeadShape: Enum.PartType,
	TorsoColor: Color3,
	LimbColor: Color3,
	HeadColor: Color3,
	TorsoMaterial: Enum.Material,
	LimbMaterial: Enum.Material,
	HeadMaterial: Enum.Material,
}

type Rig = {
	Model: Model,
	Scale: number,
	Look: Look,
	Root: Part,
	Torso: Part,
	Head: Part,
	RightArm: Part,
	LeftArm: Part,
	RightLeg: Part,
	LeftLeg: Part,
	Glow: { BasePart }, -- peças que brilham mais quando o inimigo enfurece
	Lights: { PointLight },
	Fires: { Fire },
}

-- O que o resto do arquivo precisa saber de um corpo pronto, venha ele de blocos ou de avatar.
type Body = {
	Model: Model,
	Root: BasePart,
	Head: BasePart,
	Scale: number,
	Glow: { BasePart },
	Lights: { PointLight },
	Fires: { Fire },
	Embers: { ParticleEmitter }, -- chamas ao longo da lâmina (chefe de avatar)
	Highlight: Highlight?, -- só o chefe de avatar: liga quando enfurece
}

-- Encaixe do corpo de avatar (Fase 4). Medidas na escala 1; tudo é multiplicado pelo Scale do inimigo.
type BodyFit = {
	Height: number, -- altura total do corpo (pés ao topo da cabeça)
	Weapon: string, -- nome em ServerStorage.IronboundAssets.EnemyWeapons
	WeaponLength: number, -- comprimento da arma, do pomo à ponta
	Shield: string?, -- escudo no antebraço esquerdo (pose de guarda)
	ShieldSize: number?, -- diâmetro do escudo
	Flames: boolean?, -- fogo e luz na cabeça e na lâmina (chefe)
}

type SwordSpec = {
	Length: number,
	Width: number, -- de fio a fio
	Thickness: number,
	Blade: Color3,
	BladeMaterial: Enum.Material,
	Guard: Color3,
	GuardWidth: number,
	Handle: Color3,
}

local EnemyFactory = {}

---------------------------------------------------------------- pasta dos inimigos

local function getFolder(): Folder
	local existing = Workspace:FindFirstChild(FOLDER_NAME)
	if existing and existing:IsA("Folder") then
		return existing
	end
	local folder = Instance.new("Folder")
	folder.Name = FOLDER_NAME
	folder.Parent = Workspace
	return folder
end

-- Criada já ao carregar o módulo: o CombatClient espera por ela só 60 s ao entrar.
local enemiesFolder = getFolder()

---------------------------------------------------------------- peças básicas

local function newPart(
	parent: Instance,
	name: string,
	size: Vector3,
	cframe: CFrame,
	color: Color3,
	material: Enum.Material,
	shape: Enum.PartType?
): Part
	local p = Instance.new("Part")
	p.Name = name
	if shape then
		p.Shape = shape
	end
	p.Size = size
	p.CFrame = cframe
	p.Color = color
	p.Material = material
	p.TopSurface = Enum.SurfaceType.Smooth
	p.BottomSurface = Enum.SurfaceType.Smooth
	p.Parent = parent
	return p
end

local function motor(host: Part, name: string, part0: Part, part1: Part, c0: CFrame, c1: CFrame)
	local m = Instance.new("Motor6D")
	m.Name = name
	m.Part0 = part0
	m.Part1 = part1
	m.C0 = c0
	m.C1 = c1
	m.Parent = host
end

-- Rotações das juntas do R6 clássico. C0 e C1 levam a mesma rotação, então a pose de repouso
-- fica sem giro nenhum; o que importa é a POSIÇÃO do C0 (o pivô que o cliente usa).
local ROOT_ROT = CFrame.new(0, 0, 0, -1, 0, 0, 0, 0, 1, 0, 1, 0)
local RIGHT_ROT = CFrame.Angles(0, math.rad(90), 0)
local LEFT_ROT = CFrame.Angles(0, math.rad(-90), 0)

-- Corpo: raiz, tronco, cabeça, braços e pernas com as seis juntas. Posições em repouso:
-- pés em y = 0 e raiz em y = 3 × escala, como no avatar clássico.
local function buildBody(cfg: EnemyConfig, look: Look, s: number): Rig
	local t = look.Thickness
	local tw = look.TorsoWidth
	local td = look.TorsoDepth
	local hs = look.HeadSize

	local model = Instance.new("Model")
	model.Name = cfg.DisplayName

	local rootCF = CFrame.new(0, 3 * s, 0)
	local root = newPart(model, "HumanoidRootPart", Vector3.new(2, 2, 1) * s, rootCF, look.TorsoColor, Enum.Material.Plastic, nil)
	root.Transparency = 1
	root.CanCollide = false

	local torso = newPart(model, "Torso", Vector3.new(tw, 2, td) * s, rootCF, look.TorsoColor, look.TorsoMaterial, nil)
	local head = newPart(
		model,
		"Head",
		hs * s,
		rootCF * CFrame.new(0, (1 + hs.Y / 2) * s, 0),
		look.HeadColor,
		look.HeadMaterial,
		if look.HeadShape ~= Enum.PartType.Block then look.HeadShape else nil
	)

	local armSize = Vector3.new(t, 2, t) * s
	local armX = (tw / 2 + t / 2) * s
	local legX = (tw / 2 - t / 2) * s
	local rightArm = newPart(model, "Right Arm", armSize, rootCF * CFrame.new(armX, 0, 0), look.LimbColor, look.LimbMaterial, nil)
	local leftArm = newPart(model, "Left Arm", armSize, rootCF * CFrame.new(-armX, 0, 0), look.LimbColor, look.LimbMaterial, nil)
	local rightLeg = newPart(model, "Right Leg", armSize, rootCF * CFrame.new(legX, -2 * s, 0), look.LimbColor, look.LimbMaterial, nil)
	local leftLeg = newPart(model, "Left Leg", armSize, rootCF * CFrame.new(-legX, -2 * s, 0), look.LimbColor, look.LimbMaterial, nil)

	-- Só o tronco e a cabeça colidem; o Humanoid cuida do resto.
	for _, limb in { rightArm, leftArm, rightLeg, leftLeg } do
		limb.CanCollide = false
	end

	motor(root, "RootJoint", root, torso, ROOT_ROT, ROOT_ROT)
	motor(torso, "Neck", torso, head, CFrame.new(0, s, 0) * ROOT_ROT, CFrame.new(0, -hs.Y / 2 * s, 0) * ROOT_ROT)
	motor(
		torso,
		"Right Shoulder",
		torso,
		rightArm,
		CFrame.new(tw / 2 * s, 0.5 * s, 0) * RIGHT_ROT,
		CFrame.new(-t / 2 * s, 0.5 * s, 0) * RIGHT_ROT
	)
	motor(
		torso,
		"Left Shoulder",
		torso,
		leftArm,
		CFrame.new(-tw / 2 * s, 0.5 * s, 0) * LEFT_ROT,
		CFrame.new(t / 2 * s, 0.5 * s, 0) * LEFT_ROT
	)
	motor(torso, "Right Hip", torso, rightLeg, CFrame.new(tw / 2 * s, -s, 0) * RIGHT_ROT, CFrame.new(t / 2 * s, s, 0) * RIGHT_ROT)
	motor(torso, "Left Hip", torso, leftLeg, CFrame.new(-tw / 2 * s, -s, 0) * LEFT_ROT, CFrame.new(-t / 2 * s, s, 0) * LEFT_ROT)

	return {
		Model = model,
		Scale = s,
		Look = look,
		Root = root,
		Torso = torso,
		Head = head,
		RightArm = rightArm,
		LeftArm = leftArm,
		RightLeg = rightLeg,
		LeftLeg = leftLeg,
		Glow = {},
		Lights = {},
		Fires = {},
	}
end

---------------------------------------------------------------- acessórios

-- Peça soldada em `host`. Tamanho e posição de `offset` estão na escala 1 e são multiplicados
-- pela escala do inimigo; a rotação de `offset` vale como está.
local function attach(
	rig: Rig,
	host: BasePart,
	name: string,
	size: Vector3,
	offset: CFrame,
	color: Color3,
	material: Enum.Material,
	shape: Enum.PartType?
): Part
	local s = rig.Scale
	local p = Instance.new("Part")
	p.Name = name
	if shape then
		p.Shape = shape
	end
	p.Size = size * s
	p.CFrame = host.CFrame * (CFrame.new(offset.Position * s) * offset.Rotation)
	p.Color = color
	p.Material = material
	p.TopSurface = Enum.SurfaceType.Smooth
	p.BottomSurface = Enum.SurfaceType.Smooth
	p.CanCollide = false
	p.CanTouch = false
	p.CanQuery = false
	p.Massless = true
	local weld = Instance.new("WeldConstraint")
	weld.Part0 = host
	weld.Part1 = p
	weld.Parent = p
	p.Parent = rig.Model
	return p
end

-- Referencial da arma na mão direita: a origem fica no punho e o eixo Y corre ao longo da lâmina.
-- Com o braço pendurado a lâmina aponta para a frente; na guarda (braço erguido) aponta para cima.
-- É a mesma convenção das armas dos jogadores (WeaponVisualsServer).
local GRIP = CFrame.new(0, -1.2, 0) * CFrame.Angles(math.rad(-85), 0, 0)

local function attachW(
	rig: Rig,
	name: string,
	size: Vector3,
	offset: CFrame,
	color: Color3,
	material: Enum.Material,
	shape: Enum.PartType?
): Part
	return attach(rig, rig.RightArm, name, size, GRIP * offset, color, material, shape)
end

-- Cabo, guarda e lâmina. Devolve a lâmina (para pendurar luz e fogo nela).
local function sword(rig: Rig, spec: SwordSpec): Part
	attachW(rig, "Cabo", Vector3.new(0.2, 0.9, 0.2), CFrame.new(0, -0.05, 0), spec.Handle, Enum.Material.Wood, nil)
	attachW(rig, "Guarda", Vector3.new(spec.GuardWidth, 0.2, 0.34), CFrame.new(0, 0.45, 0), spec.Guard, Enum.Material.Metal, nil)
	return attachW(
		rig,
		"Lamina",
		Vector3.new(spec.Thickness, spec.Length, spec.Width),
		CFrame.new(0, 0.55 + spec.Length / 2, 0),
		spec.Blade,
		spec.BladeMaterial,
		nil
	)
end

-- Escudo redondo no braço esquerdo, de frente para quem o enfrenta quando o braço está na
-- pose de guarda (GUARD_PITCH). `n` é a normal do escudo no referencial do braço.
local function shield(rig: Rig, radius: number, face: Color3, rim: Color3, boss: Color3)
	local arm = rig.LeftArm
	local n = Vector3.new(0, -math.sin(GUARD_PITCH), -math.cos(GUARD_PITCH))
	local axis = CFrame.fromMatrix(Vector3.zero, n, Vector3.xAxis) -- o eixo X do cilindro corre ao longo de n
	local center = Vector3.new(0.9, -0.4, 0) + n * 1.0
	attach(
		rig,
		arm,
		"EscudoAro",
		Vector3.new(0.2, radius * 2 + 0.3, radius * 2 + 0.3),
		CFrame.new(center - n * 0.03) * axis,
		rim,
		Enum.Material.Metal,
		Enum.PartType.Cylinder
	)
	attach(
		rig,
		arm,
		"Escudo",
		Vector3.new(0.28, radius * 2, radius * 2),
		CFrame.new(center + n * 0.05) * axis,
		face,
		Enum.Material.Wood,
		Enum.PartType.Cylinder
	)
	attach(rig, arm, "EscudoCentro", Vector3.new(0.5, 0.5, 0.5), CFrame.new(center + n * 0.25), boss, Enum.Material.Metal, Enum.PartType.Ball)
end

local function addFire(rig: Rig, host: BasePart, size: number, heat: number, color: Color3, secondary: Color3): Fire
	local fire = Instance.new("Fire")
	fire.Size = size
	fire.Heat = heat
	fire.Color = color
	fire.SecondaryColor = secondary
	fire.Parent = host
	table.insert(rig.Fires, fire)
	return fire
end

local function addLight(rig: Rig, host: BasePart, brightness: number, range: number, color: Color3): PointLight
	local light = Instance.new("PointLight")
	light.Brightness = brightness
	light.Range = range
	light.Color = color
	light.Shadows = false
	light.Parent = host
	table.insert(rig.Lights, light)
	return light
end

---------------------------------------------------------------- aparência de cada inimigo

local SMOOTH = Enum.Material.SmoothPlastic
local METAL = Enum.Material.Metal
local FABRIC = Enum.Material.Fabric
local NEON = Enum.Material.Neon

local LOOKS: { [string]: Look } = {
	SkeletonSoldier = {
		Thickness = 0.55,
		TorsoWidth = 1.5,
		TorsoDepth = 0.8,
		HeadSize = Vector3.new(1.3, 1.3, 1.3),
		HeadShape = Enum.PartType.Ball,
		TorsoColor = C(222, 214, 190),
		LimbColor = C(206, 198, 174),
		HeadColor = C(232, 226, 204),
		TorsoMaterial = SMOOTH,
		LimbMaterial = SMOOTH,
		HeadMaterial = SMOOTH,
	},
	ShieldedSoldier = {
		Thickness = 1,
		TorsoWidth = 2,
		TorsoDepth = 1,
		HeadSize = Vector3.new(1.3, 1.35, 1.3),
		HeadShape = Enum.PartType.Block,
		TorsoColor = C(82, 98, 128),
		LimbColor = C(96, 110, 135),
		HeadColor = C(150, 158, 172),
		TorsoMaterial = METAL,
		LimbMaterial = METAL,
		HeadMaterial = METAL,
	},
	BlackArmoredKnight = {
		Thickness = 1.1,
		TorsoWidth = 2.2,
		TorsoDepth = 1.1,
		HeadSize = Vector3.new(1.45, 1.5, 1.45),
		HeadShape = Enum.PartType.Block,
		TorsoColor = C(36, 36, 44),
		LimbColor = C(44, 44, 54),
		HeadColor = C(30, 30, 38),
		TorsoMaterial = METAL,
		LimbMaterial = METAL,
		HeadMaterial = METAL,
	},
	FacelessGiant = {
		Thickness = 1.2,
		TorsoWidth = 2.3,
		TorsoDepth = 1.2,
		HeadSize = Vector3.new(1.7, 1.7, 1.7),
		HeadShape = Enum.PartType.Ball,
		TorsoColor = C(150, 132, 118),
		LimbColor = C(140, 122, 108),
		HeadColor = C(156, 138, 124),
		TorsoMaterial = Enum.Material.Slate,
		LimbMaterial = Enum.Material.Slate,
		HeadMaterial = SMOOTH,
	},
	FlameDemonBoss = {
		Thickness = 1.1,
		TorsoWidth = 2.3,
		TorsoDepth = 1.2,
		HeadSize = Vector3.new(1.7, 1.5, 1.5),
		HeadShape = Enum.PartType.Block,
		TorsoColor = C(58, 24, 24),
		LimbColor = C(66, 28, 26),
		HeadColor = C(74, 30, 28),
		TorsoMaterial = Enum.Material.Basalt,
		LimbMaterial = Enum.Material.Basalt,
		HeadMaterial = Enum.Material.Basalt,
	},
}

local DEFAULT_LOOK: Look = {
	Thickness = 1,
	TorsoWidth = 2,
	TorsoDepth = 1,
	HeadSize = Vector3.new(1.3, 1.3, 1.3),
	HeadShape = Enum.PartType.Block,
	TorsoColor = C(120, 120, 128),
	LimbColor = C(110, 110, 118),
	HeadColor = C(140, 140, 148),
	TorsoMaterial = SMOOTH,
	LimbMaterial = SMOOTH,
	HeadMaterial = SMOOTH,
}

-- Medidas nos comentários: escala 1; tudo é multiplicado pela escala do inimigo em `attach`.
-- A frente do personagem é o -Z.

local function decorateGeneric(rig: Rig)
	sword(rig, {
		Length = 2.6,
		Width = 0.45,
		Thickness = 0.16,
		Blade = C(170, 172, 180),
		BladeMaterial = METAL,
		Guard = C(80, 70, 60),
		GuardWidth = 0.9,
		Handle = C(70, 52, 38),
	})
end

local function decorateSkeleton(rig: Rig)
	local dark = C(46, 40, 38)
	local teeth = C(240, 236, 220)
	-- caveira
	attach(rig, rig.Head, "OrbitaDireita", Vector3.new(0.3, 0.34, 0.08), CFrame.new(0.28, 0.12, -0.57), dark, SMOOTH, nil)
	attach(rig, rig.Head, "OrbitaEsquerda", Vector3.new(0.3, 0.34, 0.08), CFrame.new(-0.28, 0.12, -0.57), dark, SMOOTH, nil)
	attach(rig, rig.Head, "Nariz", Vector3.new(0.14, 0.2, 0.08), CFrame.new(0, -0.08, -0.62), dark, SMOOTH, nil)
	attach(rig, rig.Head, "Dentes", Vector3.new(0.7, 0.16, 0.08), CFrame.new(0, -0.34, -0.47), teeth, SMOOTH, nil)
	-- caixa torácica: coluna e três costelas
	attach(rig, rig.Torso, "Coluna", Vector3.new(0.14, 1.7, 0.08), CFrame.new(0, 0, -0.42), dark, SMOOTH, nil)
	for i, y in { 0.55, 0.15, -0.25 } do
		attach(rig, rig.Torso, "Costela" .. tostring(i), Vector3.new(1.2, 0.14, 0.08), CFrame.new(0, y, -0.42), dark, SMOOTH, nil)
	end
	attach(rig, rig.Torso, "Pelve", Vector3.new(1.2, 0.35, 0.7), CFrame.new(0, -0.85, 0), C(196, 188, 164), SMOOTH, nil)
	-- espada enferrujada
	sword(rig, {
		Length = 2.7,
		Width = 0.5,
		Thickness = 0.16,
		Blade = C(150, 138, 124),
		BladeMaterial = METAL,
		Guard = C(90, 70, 50),
		GuardWidth = 0.9,
		Handle = C(70, 52, 38),
	})
end

local function decorateShielded(rig: Rig)
	local steel = C(150, 158, 172)
	local dark = C(30, 32, 40)
	-- elmo: viseira e crista
	attach(rig, rig.Head, "Viseira", Vector3.new(1.0, 0.16, 0.08), CFrame.new(0, 0.1, -0.66), dark, Enum.Material.Slate, nil)
	attach(rig, rig.Head, "Crista", Vector3.new(0.2, 0.45, 1.1), CFrame.new(0, 0.9, 0), C(70, 100, 170), FABRIC, nil)
	-- ombreiras, couraça e cinto
	attach(rig, rig.RightArm, "OmbreiraDireita", Vector3.new(1.35, 0.4, 1.35), CFrame.new(0, 0.85, 0), steel, METAL, nil)
	attach(rig, rig.LeftArm, "OmbreiraEsquerda", Vector3.new(1.35, 0.4, 1.35), CFrame.new(0, 0.85, 0), steel, METAL, nil)
	attach(rig, rig.Torso, "Couraca", Vector3.new(2.1, 1.2, 1.1), CFrame.new(0, 0.35, 0), C(112, 126, 152), METAL, nil)
	attach(rig, rig.Torso, "Cinto", Vector3.new(2.1, 0.25, 1.1), CFrame.new(0, -0.75, 0), C(64, 46, 34), FABRIC, nil)
	sword(rig, {
		Length = 2.2,
		Width = 0.42,
		Thickness = 0.14,
		Blade = C(190, 196, 206),
		BladeMaterial = METAL,
		Guard = steel,
		GuardWidth = 0.8,
		Handle = C(70, 52, 38),
	})
	shield(rig, 1.35, C(58, 88, 160), C(170, 175, 185), C(220, 190, 90))
end

local function decorateBlackKnight(rig: Rig)
	local black = C(36, 36, 44)
	local steel = C(88, 90, 104)
	local red = C(168, 28, 34)
	-- elmo: viseira brilhante e pluma
	attach(rig, rig.Head, "Viseira", Vector3.new(1.05, 0.12, 0.08), CFrame.new(0, 0.1, -0.74), C(255, 50, 40), NEON, nil)
	attach(rig, rig.Head, "Pluma", Vector3.new(0.22, 0.7, 1.6), CFrame.new(0, 1.05, 0.1), red, FABRIC, nil)
	-- ombreiras largas e túnica
	for _, side in { "Direita", "Esquerda" } do
		local arm = if side == "Direita" then rig.RightArm else rig.LeftArm
		attach(rig, arm, "Ombreira" .. side, Vector3.new(1.85, 0.6, 1.85), CFrame.new(0, 0.8, 0), black, METAL, nil)
		attach(rig, arm, "OmbreiraAcabamento" .. side, Vector3.new(1.65, 0.2, 1.65), CFrame.new(0, 1.1, 0), steel, METAL, nil)
	end
	attach(rig, rig.Torso, "Peitoral", Vector3.new(2.3, 1.1, 1.2), CFrame.new(0, 0.4, 0), steel, METAL, nil)
	attach(rig, rig.Torso, "Tabardo", Vector3.new(1.3, 1.5, 0.1), CFrame.new(0, -1.3, -0.62), C(110, 20, 28), FABRIC, nil)
	-- montante
	sword(rig, {
		Length = 4.0,
		Width = 0.7,
		Thickness = 0.24,
		Blade = C(112, 116, 132),
		BladeMaterial = METAL,
		Guard = black,
		GuardWidth = 1.6,
		Handle = black,
	})
	attachW(rig, "Pomo", Vector3.new(0.4, 0.4, 0.4), CFrame.new(0, -0.55, 0), steel, METAL, Enum.PartType.Ball)
end

local function decorateGiant(rig: Rig)
	local cloth = C(84, 64, 50)
	local iron = C(80, 82, 90)
	local wood = C(110, 78, 48)
	-- panos: cinto, tanga e uma faixa cruzando o peito
	attach(rig, rig.Torso, "Cinto", Vector3.new(2.42, 0.45, 1.32), CFrame.new(0, -0.78, 0), cloth, FABRIC, nil)
	attach(rig, rig.Torso, "Pano", Vector3.new(1.4, 1.2, 0.12), CFrame.new(0, -1.35, -0.66), cloth, FABRIC, nil)
	attach(rig, rig.Torso, "Faixa", Vector3.new(0.34, 2.5, 1.32), CFrame.new(0, 0.05, 0) * CFrame.Angles(0, 0, math.rad(32)), cloth, FABRIC, nil)
	-- argolas de ferro nos pulsos
	attach(rig, rig.RightArm, "PulsoDireito", Vector3.new(1.4, 0.3, 1.4), CFrame.new(0, -0.7, 0), iron, METAL, nil)
	attach(rig, rig.LeftArm, "PulsoEsquerdo", Vector3.new(1.4, 0.3, 1.4), CFrame.new(0, -0.7, 0), iron, METAL, nil)
	-- porrete: cabo, cabeça grossa, aros de ferro e pregos
	attachW(rig, "Cabo", Vector3.new(0.45, 3.4, 0.45), CFrame.new(0, 1.3, 0), wood, Enum.Material.Wood, nil)
	attachW(rig, "Cabeca", Vector3.new(1.0, 1.7, 1.0), CFrame.new(0, 3.3, 0), C(96, 68, 42), Enum.Material.Wood, nil)
	attachW(rig, "AroBaixo", Vector3.new(1.1, 0.14, 1.1), CFrame.new(0, 2.7, 0), iron, METAL, nil)
	attachW(rig, "AroAlto", Vector3.new(1.1, 0.14, 1.1), CFrame.new(0, 3.9, 0), iron, METAL, nil)
	for i, p in { Vector3.new(0.6, 3.1, 0), Vector3.new(-0.6, 3.1, 0), Vector3.new(0, 3.5, 0.6), Vector3.new(0, 3.5, -0.6) } do
		attachW(rig, "Prego" .. tostring(i), Vector3.new(0.2, 0.2, 0.2), CFrame.new(p), iron, METAL, nil)
	end
end

local function decorateBoss(rig: Rig)
	local obsidian = C(34, 26, 28)
	local ember = C(255, 120, 40)
	local hot = C(255, 205, 70)

	-- rosto: olhos em brasa e presas
	for _, side in { 1, -1 } do
		local eye = attach(
			rig,
			rig.Head,
			if side == 1 then "OlhoDireito" else "OlhoEsquerdo",
			Vector3.new(0.42, 0.16, 0.08),
			CFrame.new(0.42 * side, 0.15, -0.76) * CFrame.Angles(0, 0, math.rad(14) * side),
			hot,
			NEON,
			nil
		)
		table.insert(rig.Glow, eye)
	end
	attach(rig, rig.Head, "Presas", Vector3.new(1.2, 0.2, 0.08), CFrame.new(0, -0.4, -0.76), C(230, 220, 200), SMOOTH, nil)

	-- chifres: base escura e ponta em brasa, abertos para os lados
	for _, side in { 1, -1 } do
		local tag = if side == 1 then "Direito" else "Esquerdo"
		attach(
			rig,
			rig.Head,
			"ChifreBase" .. tag,
			Vector3.new(0.45, 1.0, 0.45),
			CFrame.new(0.62 * side, 1.05, 0.05) * CFrame.Angles(0, 0, math.rad(-18) * side),
			obsidian,
			Enum.Material.Slate,
			nil
		)
		local tip = attach(
			rig,
			rig.Head,
			"ChifrePonta" .. tag,
			Vector3.new(0.3, 0.9, 0.3),
			CFrame.new(0.98 * side, 1.8, 0.05) * CFrame.Angles(0, 0, math.rad(-38) * side),
			ember,
			NEON,
			nil
		)
		table.insert(rig.Glow, tip)
	end

	-- ombreiras com espinho
	for _, side in { 1, -1 } do
		local arm = if side == 1 then rig.RightArm else rig.LeftArm
		local tag = if side == 1 then "Direita" else "Esquerda"
		attach(rig, arm, "Ombreira" .. tag, Vector3.new(1.8, 0.55, 1.8), CFrame.new(0, 0.85, 0), obsidian, Enum.Material.Slate, nil)
		attach(
			rig,
			arm,
			"Espinho" .. tag,
			Vector3.new(0.3, 0.9, 0.3),
			CFrame.new(0.3 * side, 1.35, 0) * CFrame.Angles(0, 0, math.rad(-22) * side),
			obsidian,
			Enum.Material.Slate,
			nil
		)
	end

	-- rachaduras de magma no peito e nos braços
	local function crack(host: BasePart, name: string, size: Vector3, offset: CFrame)
		table.insert(rig.Glow, attach(rig, host, name, size, offset, ember, NEON, nil))
	end
	crack(rig.Torso, "RachaduraCentro", Vector3.new(0.12, 1.5, 0.06), CFrame.new(0, 0.1, -0.62))
	for _, side in { 1, -1 } do
		local tag = if side == 1 then "D" else "E"
		crack(rig.Torso, "RachaduraAlta" .. tag, Vector3.new(0.1, 0.9, 0.06), CFrame.new(0.5 * side, 0.4, -0.62) * CFrame.Angles(0, 0, math.rad(-25) * side))
		crack(rig.Torso, "RachaduraBaixa" .. tag, Vector3.new(0.1, 0.7, 0.06), CFrame.new(0.4 * side, -0.6, -0.62) * CFrame.Angles(0, 0, math.rad(20) * side))
		local arm = if side == 1 then rig.RightArm else rig.LeftArm
		crack(arm, "RachaduraBraco" .. tag, Vector3.new(0.1, 1.1, 0.06), CFrame.new(0, 0, -0.57))
	end

	-- fogo na cabeça e luz no peito
	addFire(rig, rig.Head, 12, 10, ember, C(255, 60, 20))
	addLight(rig, rig.Torso, 2.5, 30, ember)

	-- espada larga flamejante: lâmina de magma com nervura escura
	local blade = sword(rig, {
		Length = 4.4,
		Width = 0.85,
		Thickness = 0.28,
		Blade = ember,
		BladeMaterial = NEON,
		Guard = obsidian,
		GuardWidth = 1.8,
		Handle = obsidian,
	})
	table.insert(rig.Glow, blade)
	attachW(rig, "Nervura", Vector3.new(0.4, 4.2, 0.22), CFrame.new(0, 2.75, 0), C(40, 20, 20), Enum.Material.Slate, nil)
	addFire(rig, blade, 14, 8, ember, C(255, 60, 20))
	addLight(rig, blade, 2, 24, ember)
end

local DECORATORS: { [string]: (Rig) -> () } = {
	SkeletonSoldier = decorateSkeleton,
	ShieldedSoldier = decorateShielded,
	BlackArmoredKnight = decorateBlackKnight,
	FacelessGiant = decorateGiant,
	FlameDemonBoss = decorateBoss,
}

---------------------------------------------------------------- corpo de avatar (Fase 4)

local BODY_FITS: { [string]: BodyFit } = {
	SkeletonSoldier = { Height = 5.4, Weapon = "RustySword", WeaponLength = 3.3 },
	ShieldedSoldier = { Height = 5.5, Weapon = "ArmingSword", WeaponLength = 3.0, Shield = "RoundShield", ShieldSize = 2.6 },
	BlackArmoredKnight = { Height = 5.6, Weapon = "Greatsword", WeaponLength = 4.8 },
	FacelessGiant = { Height = 5.6, Weapon = "WarClub", WeaponLength = 3.6 },
	FlameDemonBoss = { Height = 5.6, Weapon = "FlameSword", WeaponLength = 5.4, Flames = true },
}

local BLADE_TILT = math.rad(5) -- com o braço caído a lâmina aponta para a frente, 5° acima
local SHIELD_OFFSET = 0.3 -- distância do antebraço às costas do escudo (escala 1)

local function assetFolder(name: string): Instance?
	local assets = ServerStorage:FindFirstChild("IronboundAssets")
	return if assets then assets:FindFirstChild(name) else nil
end

-- Transformação rígida (mundo) que leva o braço da pose de descanso até caído.
local function armDownMap(info: RigPose.ArmRestInfo): CFrame
	local parentCF = info.Parent.CFrame
	local pivot = (parentCF * CFrame.new(info.Pivot)).Position
	local rot = parentCF.Rotation * info.Rest * parentCF.Rotation:Inverse()
	return CFrame.new(pivot) * rot * CFrame.new(-pivot)
end

-- Clona a arma, ajusta o tamanho e solda em `host` de modo que, com o braço caído, o Grip
-- coincida com `wanted` (mundo). Devolve a peça principal (para fogo e luz).
local function fitWeapon(model: Model, assetName: string, length: number, host: BasePart, down: CFrame, wanted: CFrame): BasePart?
	local folder = assetFolder("EnemyWeapons")
	local template = folder and folder:FindFirstChild(assetName)
	if not template or not template:IsA("Model") then
		warn(`[EnemyFactory] arma {assetName} não encontrada em IronboundAssets.EnemyWeapons`)
		return nil
	end
	local copy = template:Clone()
	local templateLength = copy:GetAttribute("Length")
	if type(templateLength) == "number" and templateLength > 0 then
		copy:ScaleTo(copy:GetScale() * length / templateLength)
	end
	local main: BasePart? = nil
	local grip: Attachment? = nil
	for _, d in copy:GetDescendants() do
		if d:IsA("BasePart") then
			d.Anchored = false
			d.CanCollide = false
			d.CanTouch = false
			d.CanQuery = false
			d.Massless = true
			if not main then
				main = d
			end
		elseif d:IsA("Attachment") and d.Name == "Grip" then
			grip = d
		end
	end
	if not main or not grip then
		copy:Destroy()
		return nil
	end
	local gripParent = grip.Parent :: BasePart
	-- Onde a peça do Grip fica com o braço caído, levada de volta para a pose de descanso.
	local wantedPart = wanted * grip.CFrame:Inverse()
	local handDown = down * host.CFrame
	local rest = host.CFrame * handDown:ToObjectSpace(wantedPart)
	copy:PivotTo(rest * gripParent.CFrame:ToObjectSpace(copy:GetPivot()))
	for _, d in copy:GetDescendants() do
		if d:IsA("BasePart") then
			local weld = Instance.new("WeldConstraint")
			weld.Part0 = host
			weld.Part1 = d
			weld.Parent = d
		end
	end
	copy.Name = "Arma_" .. assetName
	copy.Parent = model
	return gripParent
end

-- Lado mais baixo do corpo (pés), medido no referencial da raiz.
local function feetBelowRoot(model: Model, root: BasePart): number
	local lowest = math.huge
	for _, d in model:GetDescendants() do
		if d:IsA("BasePart") and d ~= root then
			local cf = root.CFrame:ToObjectSpace(d.CFrame)
			local r = cf.Rotation
			local half = d.Size * 0.5
			local extent = math.abs(r.UpVector.Y) * half.Y + math.abs(r.RightVector.Y) * half.X + math.abs(r.LookVector.Y) * half.Z
			lowest = math.min(lowest, cf.Y - extent)
		end
	end
	return -lowest
end

-- Monta o corpo a partir do avatar em IronboundAssets.Enemies. nil se não houver modelo.
local function buildFromTemplate(cfg: EnemyConfig, s: number): (Body?, Humanoid?)
	local fit = BODY_FITS[cfg.Id]
	local folder = assetFolder("Enemies")
	local template = folder and folder:FindFirstChild(cfg.Id)
	if not fit or not template or not template:IsA("Model") then
		return nil, nil
	end
	local model = template:Clone()
	model.Name = cfg.DisplayName
	local hum = model:FindFirstChildOfClass("Humanoid")
	local root = model:FindFirstChild("HumanoidRootPart")
	local head = model:FindFirstChild("Head")
	local upper = model:FindFirstChild("UpperTorso")
	if not hum or not root or not root:IsA("BasePart") or not head or not head:IsA("BasePart") or not upper or not upper:IsA("BasePart") then
		warn(`[EnemyFactory] o modelo de {cfg.Id} não é um avatar R15 completo; usando o corpo de blocos`)
		model:Destroy()
		return nil, nil
	end
	hum.AutomaticScalingEnabled = false
	model:PivotTo(CFrame.new(0, 100, 0))

	-- Altura final: Height × escala.
	local height = template:GetAttribute("Height")
	if type(height) ~= "number" or height <= 0 then
		height = model:GetExtentsSize().Y
	end
	model:ScaleTo(model:GetScale() * fit.Height * s / height)

	-- Contrato da raiz: 2 × 2 × 1 × escala, centro a 3 × escala acima dos pés. Sobe o corpo em
	-- relação à raiz (move o RootRigAttachment) e desce a raiz o mesmo tanto.
	local delta = feetBelowRoot(model, root) - 3 * s
	local rootAttachment = root:FindFirstChild("RootRigAttachment")
	if rootAttachment and rootAttachment:IsA("Attachment") then
		rootAttachment.Position += Vector3.new(0, delta, 0)
		root.CFrame -= Vector3.new(0, delta, 0)
	end
	root.Size = Vector3.new(2, 2, 1) * s
	root.Transparency = 1
	root.CanCollide = false
	hum.HipHeight = 2 * s

	for _, d in model:GetDescendants() do
		if d:IsA("BasePart") then
			d.Anchored = false
		elseif d:IsA("Script") or d:IsA("LocalScript") then
			d:Destroy()
		end
	end

	local body: Body = {
		Model = model,
		Root = root,
		Head = head,
		Scale = s,
		Glow = {},
		Lights = {},
		Fires = {},
		Embers = {},
		Highlight = nil,
	}

	-- Arma na mão direita, pensada com o braço caído.
	local right = RigPose.ArmRest(model, "Right")
	local hand = model:FindFirstChild("RightHand")
	local blade: BasePart? = nil
	if right and hand and hand:IsA("BasePart") then
		local down = armDownMap(right)
		local gripAtt = hand:FindFirstChild("RightGripAttachment")
		local gripPos = if gripAtt and gripAtt:IsA("Attachment") then gripAtt.WorldPosition else hand.Position
		local torsoRot = upper.CFrame.Rotation
		local x = torsoRot:VectorToWorldSpace(Vector3.new(0, math.cos(BLADE_TILT), math.sin(BLADE_TILT)))
		local y = torsoRot:VectorToWorldSpace(Vector3.new(0, math.sin(BLADE_TILT), -math.cos(BLADE_TILT)))
		local wanted = CFrame.fromMatrix(down * gripPos, x, y, x:Cross(y))
		blade = fitWeapon(model, fit.Weapon, fit.WeaponLength * s, hand, down, wanted)
	end

	-- Escudo no antebraço esquerdo, de frente na pose de guarda.
	local left = RigPose.ArmRest(model, "Left")
	local forearm = model:FindFirstChild("LeftLowerArm")
	if fit.Shield and left and forearm and forearm:IsA("BasePart") then
		local down = armDownMap(left)
		local g = GUARD_PITCH
		local torsoRot = upper.CFrame.Rotation
		local n = torsoRot:VectorToWorldSpace(Vector3.new(0, -math.sin(g), -math.cos(g)))
		local up = torsoRot:VectorToWorldSpace(Vector3.new(0, math.cos(g), -math.sin(g)))
		local center = down * forearm.Position + n * (SHIELD_OFFSET * s)
		local wanted = CFrame.fromMatrix(center, up:Cross(n), up, n)
		fitWeapon(model, fit.Shield, (fit.ShieldSize or 2.6) * s, forearm, down, wanted)
	end

	if fit.Flames then
		local ember = C(255, 120, 40)
		local deep = C(255, 60, 20)
		local function fire(host: BasePart, size: number, heat: number)
			local f = Instance.new("Fire")
			f.Size = size
			f.Heat = heat
			f.Color = ember
			f.SecondaryColor = deep
			f.Parent = host
			table.insert(body.Fires, f)
		end
		local function light(host: BasePart, brightness: number, range: number)
			local l = Instance.new("PointLight")
			l.Brightness = brightness
			l.Range = range
			l.Color = ember
			l.Shadows = false
			l.Parent = host
			table.insert(body.Lights, l)
		end
		-- Fire nasce do centro da peça e vira uma bola; na lâmina as chamas saem do volume
		-- inteiro (ParticleEmitter em caixa), do pomo à ponta.
		local function bladeFlames(host: BasePart)
			local e = Instance.new("ParticleEmitter")
			e.Name = "ChamasDaLamina"
			e.Texture = "rbxasset://textures/particles/fire_main.dds"
			e.Shape = Enum.ParticleEmitterShape.Box
			e.ShapeStyle = Enum.ParticleEmitterShapeStyle.Volume
			e.Rate = 150
			e.Lifetime = NumberRange.new(0.3, 0.6)
			e.Speed = NumberRange.new(0.4, 1.4)
			e.SpreadAngle = Vector2.new(25, 25)
			e.Acceleration = Vector3.new(0, 5 * s, 0)
			e.Size = NumberSequence.new({
				NumberSequenceKeypoint.new(0, 0.85 * s),
				NumberSequenceKeypoint.new(1, 0.1 * s),
			})
			e.Transparency = NumberSequence.new({
				NumberSequenceKeypoint.new(0, 0.05),
				NumberSequenceKeypoint.new(0.6, 0.35),
				NumberSequenceKeypoint.new(1, 1),
			})
			-- Com LightEmission 1 as chamas somem contra o céu claro; 0.6 mantém a cor.
			e.Color = ColorSequence.new(C(255, 190, 70), deep)
			e.LightEmission = 0.6
			e.ZOffset = 0.4
			e.Parent = host
			table.insert(body.Embers, e)
		end
		fire(head, 6, 7)
		light(upper, 2.5, 30)
		if blade then
			bladeFlames(blade)
			light(blade, 2, 24)
		end
		local glow = Instance.new("Highlight")
		glow.Name = "Furia"
		glow.FillColor = ember
		glow.FillTransparency = 0.75
		glow.OutlineColor = deep
		glow.OutlineTransparency = 0.4
		glow.DepthMode = Enum.HighlightDepthMode.Occluded
		glow.Enabled = false
		glow.Parent = model
		body.Highlight = glow
	end

	return body, hum
end

---------------------------------------------------------------- vida, barrinha e fim de vida

-- Barra de vida acima da cabeça (o chefe usa a barra grande do HUD e não ganha esta).
local function addNameplate(body: Body, cfg: EnemyConfig, hum: Humanoid): BillboardGui
	local gui = Instance.new("BillboardGui")
	gui.Name = "Nameplate"
	gui.Size = UDim2.fromOffset(120, 30)
	gui.StudsOffsetWorldSpace = Vector3.new(0, body.Head.Size.Y * 0.5 + 1.2, 0)
	gui.MaxDistance = GameConfig.Waves.NameplateDistance
	gui.AlwaysOnTop = false
	gui.LightInfluence = 0
	gui.Active = false
	gui.ResetOnSpawn = false

	local label = Instance.new("TextLabel")
	label.Name = "Name"
	label.BackgroundTransparency = 1
	label.Size = UDim2.new(1, 0, 0, 18)
	label.Font = Enum.Font.GothamBold
	label.TextSize = 13
	label.TextColor3 = C(236, 234, 240)
	label.TextStrokeTransparency = 0.45
	label.Text = cfg.DisplayName
	label.Parent = gui

	local back = Instance.new("Frame")
	back.Name = "Back"
	back.BackgroundColor3 = C(20, 20, 24)
	back.BackgroundTransparency = 0.15
	back.BorderSizePixel = 0
	back.Position = UDim2.new(0.1, 0, 0, 20)
	back.Size = UDim2.new(0.8, 0, 0, 7)
	back.Parent = gui

	local fill = Instance.new("Frame")
	fill.Name = "Fill"
	fill.BackgroundColor3 = C(206, 62, 62)
	fill.BorderSizePixel = 0
	fill.Size = UDim2.fromScale(1, 1)
	fill.Parent = back

	for _, frame in { back, fill } do
		local corner = Instance.new("UICorner")
		corner.CornerRadius = UDim.new(1, 0)
		corner.Parent = frame
	end

	hum.HealthChanged:Connect(function(health: number)
		fill.Size = UDim2.fromScale(math.clamp(health / math.max(1, hum.MaxHealth), 0, 1), 1)
	end)

	gui.Parent = body.Head
	return gui
end

-- O chefe enfurecido (atributo Enraged, ligado pela EnemyAI) brilha mais forte.
local function enrage(body: Body)
	for _, piece in body.Glow do
		piece.Color = C(255, 238, 160)
	end
	for _, light in body.Lights do
		light.Brightness *= 2
		light.Range *= 1.25
	end
	for _, fire in body.Fires do
		fire.Size = math.min(30, fire.Size * 1.3)
	end
	for _, flames in body.Embers do
		flames.Rate *= 1.6
	end
	if body.Highlight then
		body.Highlight.Enabled = true
	end
end

---------------------------------------------------------------- API

-- Monta um inimigo, põe em Workspace.ActiveEnemies e registra no CombatService.
-- healthMultiplier e damageMultiplier vêm do WaveLogic. Devolve nil se o id não existe ou o
-- CombatService recusou o modelo.
function EnemyFactory.Create(
	enemyId: string,
	wave: number,
	spawnCFrame: CFrame,
	healthMultiplier: number,
	damageMultiplier: number
): Model?
	local cfg = GameConfig.Enemies[enemyId]
	if not cfg then
		warn(`[EnemyFactory] inimigo desconhecido: {enemyId}`)
		return nil
	end

	local s = cfg.Scale or 1
	local maxHealth = math.max(1, math.floor(cfg.BaseHealth * healthMultiplier + 0.5))
	local damage = math.max(1, math.floor(cfg.Damage * damageMultiplier + 0.5))

	-- Corpo de avatar quando há modelo; senão, o corpo de blocos.
	local body, templateHum = buildFromTemplate(cfg, s)
	local hum: Humanoid
	if body and templateHum then
		hum = templateHum
	else
		local rig = buildBody(cfg, LOOKS[enemyId] or DEFAULT_LOOK, s)
		local decorate = DECORATORS[enemyId] or decorateGeneric
		decorate(rig)
		body = {
			Model = rig.Model,
			Root = rig.Root,
			Head = rig.Head,
			Scale = s,
			Glow = rig.Glow,
			Lights = rig.Lights,
			Fires = rig.Fires,
			Embers = {},
			Highlight = nil,
		}
		hum = Instance.new("Humanoid")
		hum.RigType = Enum.HumanoidRigType.R6
		hum.HipHeight = 0
		hum.Parent = rig.Model
	end
	assert(body, "corpo do inimigo")

	local model = body.Model
	hum.MaxHealth = maxHealth
	hum.Health = maxHealth
	hum.WalkSpeed = cfg.WalkSpeed
	hum.DisplayDistanceType = Enum.HumanoidDisplayDistanceType.None
	hum.HealthDisplayType = Enum.HumanoidHealthDisplayType.AlwaysOff
	hum:SetStateEnabled(Enum.HumanoidStateType.FallingDown, false)
	hum:SetStateEnabled(Enum.HumanoidStateType.Ragdoll, false)

	model:SetAttribute("EnemyId", enemyId)
	model:SetAttribute("WaveNumber", wave)
	model:SetAttribute("MaxHealth", maxHealth)
	model:SetAttribute("Scale", s)
	model:SetAttribute("IsBoss", cfg.IsBoss == true)
	model:SetAttribute("BlocksFrontal", cfg.BlocksFrontal == true)
	model:SetAttribute("ScaledDamage", damage)
	model.PrimaryPart = body.Root
	model.ModelStreamingMode = Enum.ModelStreamingMode.Atomic
	model:PivotTo(spawnCFrame * CFrame.new(0, 3 * s + 1, 0))

	local plate: BillboardGui? = nil
	if not cfg.IsBoss then
		plate = addNameplate(body, cfg, hum)
	end
	local enrageBody: Body = body
	if #body.Glow > 0 or #body.Lights > 0 or #body.Fires > 0 or #body.Embers > 0 or body.Highlight then
		model:GetAttributeChangedSignal("Enraged"):Connect(function()
			if model:GetAttribute("Enraged") == true then
				enrage(enrageBody)
			end
		end)
	end

	-- Fim de vida: some a barrinha, apagam as chamas e o corpo desaparece depois de um tempo.
	hum.Died:Once(function()
		if plate then
			plate.Enabled = false
		end
		for _, fire in enrageBody.Fires do
			fire.Enabled = false
		end
		for _, flames in enrageBody.Embers do
			flames.Enabled = false
		end
		for _, light in enrageBody.Lights do
			light.Enabled = false
		end
		if enrageBody.Highlight then
			enrageBody.Highlight.Enabled = false
		end
		task.delay(GameConfig.Waves.CorpseLifetime, function()
			if model.Parent then
				model:Destroy()
			end
		end)
	end)

	model.Parent = enemiesFolder
	if not CombatService.RegisterEnemy(model, cfg) then
		warn(`[EnemyFactory] o CombatService recusou o inimigo {enemyId}`)
		model:Destroy()
		return nil
	end
	return model
end

function EnemyFactory.GetFolder(): Folder
	return enemiesFolder
end

return EnemyFactory
