--!strict
--[[
	IRONBOUND · CombatClient (LocalScript)
	StarterPlayer.StarterPlayerScripts.CombatClient

	O cliente só PEDE ações ao servidor (CombatAction) e MOSTRA o resultado
	(CombatFeedback / CombatMove). Dano, estamina, cooldown e alvos são decididos no servidor.
	Também anima as armas de todos os jogadores: pose parada de cada classe e golpes com
	antecipação, impacto e recuperação (ajustes em GameConfig.WeaponVisuals).
	Gancho de QA (só no Studio, atributo neste script):
	  QA_SwingTimeScale = n   deixa a animação dos golpes n vezes mais lenta (o golpe em si não muda)
	  QA_SwingPose = "Heavy@0.44"   segura o golpe pedido nesse instante (0 a 1), para ajustar poses
	Controles: M1/X combo leve · M2/R/Y golpe pesado · F/B bloquear (segurar) e parry
	           Q/Shift/R1 dash · E/A habilidade · L1 pular
]]

local ContentProvider = game:GetService("ContentProvider")
local ContextActionService = game:GetService("ContextActionService")
local Debris = game:GetService("Debris")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local SoundService = game:GetService("SoundService")
local TweenService = game:GetService("TweenService")
local UserInputService = game:GetService("UserInputService")
local Workspace = game:GetService("Workspace")

local GameConfig = require(ReplicatedStorage:WaitForChild("Modules"):WaitForChild("GameConfig"))
local RigPose = require(ReplicatedStorage:WaitForChild("Modules"):WaitForChild("RigPose"))
local C = GameConfig.Combat
local FB = GameConfig.Feedback

local player = Players.LocalPlayer :: Player -- num LocalScript nunca é nil
local remotes = ReplicatedStorage:WaitForChild("IronboundRemotes")
local actionRemote = remotes:WaitForChild("CombatAction") :: RemoteEvent
local feedbackRemote = remotes:WaitForChild("CombatFeedback") :: RemoteEvent
local moveRemote = remotes:WaitForChild("CombatMove") :: RemoteEvent

---------------------------------------------------------------- som, texto, tremor, hitstop

local lastPlayedAt: { [string]: number } = {}

local function playSound(name: string, parent: Instance?, speed: number?)
	local bank = ReplicatedStorage:FindFirstChild("SoundBank")
	local template = bank and bank:FindFirstChild(name)
	if not template or not template:IsA("Sound") or template.SoundId == "" then
		return
	end
	if not parent then
		-- o mesmo som no mesmo instante (um golpe que pega três inimigos) toca uma vez só
		local now = os.clock()
		if now - (lastPlayedAt[name] or 0) < 0.05 then
			return
		end
		lastPlayedAt[name] = now
	end
	local s = template:Clone()
	if speed then
		s.PlaybackSpeed = speed
	end
	s.Parent = parent or SoundService
	s:Play()
	Debris:AddItem(s, math.max(s.TimeLength, 3) + 0.5)
end

-- Som parado num ponto do mundo: fica mais baixo com a distância e continua tocando mesmo que
-- o modelo suma (o inimigo morto é apagado antes de a queda do corpo terminar).
local function playSoundAt(name: string, pos: Vector3)
	local spot = Instance.new("Attachment")
	spot.Name = "IronboundSoundSpot"
	spot.Parent = Workspace.Terrain
	spot.WorldPosition = pos
	playSound(name, spot)
	Debris:AddItem(spot, 4)
end

-- Baixa os áudios do SoundBank logo na entrada; sem isso o primeiro som de cada tipo sai atrasado.
task.spawn(function()
	local bank = ReplicatedStorage:WaitForChild("SoundBank", 10)
	if not bank then
		return
	end
	local sounds: { Instance } = {}
	for _, s in bank:GetChildren() do
		if s:IsA("Sound") and s.SoundId ~= "" then
			table.insert(sounds, s)
		end
	end
	pcall(function()
		ContentProvider:PreloadAsync(sounds)
	end)
end)

local function floatingText(pos: Vector3, text: string, color: Color3)
	if text == "" then
		return
	end
	local anchor = Instance.new("Part")
	anchor.Size = Vector3.new(0.2, 0.2, 0.2)
	anchor.Transparency = 1
	anchor.Anchored = true
	anchor.CanCollide = false
	anchor.CanQuery = false
	anchor.CanTouch = false
	anchor.Position = pos + Vector3.new((math.random() - 0.5) * 1.5, 2.5, 0)
	anchor.Parent = Workspace

	local gui = Instance.new("BillboardGui")
	gui.Size = UDim2.fromOffset(180, 44)
	gui.AlwaysOnTop = true
	gui.Parent = anchor

	local label = Instance.new("TextLabel")
	label.Size = UDim2.fromScale(1, 1)
	label.BackgroundTransparency = 1
	label.Text = text
	label.TextColor3 = color
	label.TextStrokeTransparency = 0.2
	label.Font = Enum.Font.GothamBlack
	label.TextScaled = true
	label.Parent = gui

	TweenService:Create(anchor, TweenInfo.new(0.85, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), {
		Position = anchor.Position + Vector3.new(0, 2.5, 0),
	}):Play()
	TweenService:Create(label, TweenInfo.new(0.85), { TextTransparency = 1, TextStrokeTransparency = 1 }):Play()
	Debris:AddItem(anchor, 0.9)
end

local shake = 0
local function addShake(amount: number?)
	if amount and amount > shake then
		shake = amount
	end
end

RunService:BindToRenderStep("IronboundShake", Enum.RenderPriority.Camera.Value + 1, function(dt: number)
	if shake <= 0.01 then
		shake = 0
		return
	end
	local cam = Workspace.CurrentCamera
	if cam then
		cam.CFrame = cam.CFrame * CFrame.new((math.random() * 2 - 1) * shake, (math.random() * 2 - 1) * shake, 0)
	end
	shake = math.max(0, shake - FB.ShakeDecay * dt)
end)

-- Hitstop NÃO ancora o personagem (isso travaria a física e a rede). Congela a animação e o golpe.
local hitstopUntil = 0
local function hitstop(duration: number?)
	if not duration or duration <= 0 then
		return
	end
	local now = os.clock()
	if now < hitstopUntil then
		hitstopUntil = math.max(hitstopUntil, now + duration)
		return
	end
	hitstopUntil = now + duration
	local char = player.Character
	local hum = char and char:FindFirstChildOfClass("Humanoid")
	local animator = hum and hum:FindFirstChildOfClass("Animator")
	if animator then
		local saved: { [AnimationTrack]: number } = {}
		for _, track in animator:GetPlayingAnimationTracks() do
			saved[track] = track.Speed
			track:AdjustSpeed(0)
		end
		task.delay(duration, function()
			for track, speed in saved do
				if track.IsPlaying then
					track:AdjustSpeed(speed)
				end
			end
		end)
	end
end

---------------------------------------------------------------- juntas do braço

-- Junta do braço. Rig clássico: Motor6D (a pose vai no C0, que o Animator não toca).
-- Rig novo de avatar: AnimationConstraint (o Animator reescreve o Transform a cada quadro,
-- então a pose é escrita no Transform depois dele, em PreSimulation).
-- BasisInv/Tail: só nos braços dos inimigos de avatar, que descansam em pose "A" (ver RigPose):
-- Transform = BasisInv · pose · Tail.
type Joint = { Node: Instance, Constraint: boolean, OrigC0: CFrame, BasisInv: CFrame?, Tail: CFrame? }
type Motors = { Right: Joint, Left: Joint?, RightElbow: Joint?, LeftElbow: Joint? }

local weakMotors = setmetatable({} :: { [Model]: Motors }, { __mode = "k" })

local function makeJoint(inst: Instance?): Joint?
	if not inst then
		return nil
	end
	if inst:IsA("Motor6D") then
		return { Node = inst, Constraint = false, OrigC0 = inst.C0 }
	elseif inst:IsA("AnimationConstraint") then
		return { Node = inst, Constraint = true, OrigC0 = CFrame.identity }
	end
	return nil
end

local function childJoint(model: Model, partName: string, jointName: string): Joint?
	local part = model:FindFirstChild(partName)
	return if part then makeJoint(part:FindFirstChild(jointName)) else nil
end

local function getMotors(character: Model): Motors?
	local cached = weakMotors[character]
	if cached then
		return cached
	end
	local right = childJoint(character, "RightUpperArm", "RightShoulder")
	local entry: Motors
	if right then
		-- R15: ombro e cotovelo. Só guarda quando o rig já montou os cotovelos.
		entry = {
			Right = right,
			Left = childJoint(character, "LeftUpperArm", "LeftShoulder"),
			RightElbow = childJoint(character, "RightLowerArm", "RightElbow"),
			LeftElbow = childJoint(character, "LeftLowerArm", "LeftElbow"),
		}
		if not entry.RightElbow then
			return entry
		end
	else
		local r6 = childJoint(character, "Torso", "Right Shoulder")
		if not r6 then
			return nil
		end
		entry = { Right = r6, Left = childJoint(character, "Torso", "Left Shoulder") }
	end
	weakMotors[character] = entry
	return entry
end

local function setPose(joint: Joint, pitch: number, yaw: number, roll: number, mirror: boolean)
	local sign = if mirror then -1 else 1
	local r = CFrame.Angles(0, yaw * sign, 0) * CFrame.Angles(pitch, 0, 0) * CFrame.Angles(0, 0, roll * sign)
	local node = joint.Node
	if joint.Constraint then
		if node:IsA("AnimationConstraint") then
			local basisInv = joint.BasisInv
			local tail = joint.Tail
			node.Transform = if basisInv and tail then basisInv * r * tail else r
		end
	elseif node:IsA("Motor6D") then
		local p = joint.OrigC0.Position
		node.C0 = CFrame.new(p) * r * CFrame.new(-p) * joint.OrigC0
	end
end

---------------------------------------------------------------- inimigos (Fase 3): golpe, escudo e passada

type Key = { number } -- { t, pitch, yaw, roll } em radianos
type Active = { Keys: { Key }, Start: number, Duration: number }

local ENEMY_IDLE = { 1.25, -0.15, 0 }

local function key(t: number, pitch: number, yaw: number, roll: number): Key
	return { t, pitch, yaw, roll }
end

local function idleKey(t: number): Key
	return key(t, ENEMY_IDLE[1], ENEMY_IDLE[2], ENEMY_IDLE[3])
end

-- Golpe dos inimigos: o impacto cai em ~47% do tempo total (os perfis de ataque mantêm
-- o windup perto dessa fração do total), então a descida do braço coincide com o dano.
local ENEMY_SWING: { Key } = { idleKey(0), key(0.36, 2.9, 0.2, 0), key(0.47, 0.5, 0, 0), key(0.62, 0.8, 0, 0), idleKey(1) }

local weakActive = setmetatable({} :: { [Model]: Active }, { __mode = "k" })

local function sample(keys: { Key }, t: number): (number, number, number)
	local first = keys[1]
	if t <= first[1] then
		return first[2], first[3], first[4]
	end
	for i = 2, #keys do
		local b = keys[i]
		if t <= b[1] then
			local a = keys[i - 1]
			local u = (t - a[1]) / math.max(1e-4, b[1] - a[1])
			u = u * u * (3 - 2 * u)
			return a[2] + (b[2] - a[2]) * u, a[3] + (b[3] - a[3]) * u, a[4] + (b[4] - a[4]) * u
		end
	end
	local last = keys[#keys]
	return last[2], last[3], last[4]
end

local function playEnemySwing(model: Model, duration: number)
	weakActive[model] = { Keys = ENEMY_SWING, Start = os.clock(), Duration = math.max(0.1, duration) }
end

-- Lista guardada por eventos de ChildAdded/ChildRemoved: nada de GetChildren() a cada quadro.
local enemyList: { Model } = {}
local LEFT_ARM_IDLE = 0.25 -- braço livre, levemente à frente
local LEFT_ARM_GUARD = 1.05 -- braço do escudo, erguido à frente
local GAIT_AMPLITUDE = 0.75 -- radianos de balanço das pernas na velocidade máxima
local GAIT_FULL_SPEED = 10 -- studs/s em que as pernas chegam à amplitude máxima

-- Juntas de um inimigo: corpo de blocos (R6) ou de avatar (R15, Fase 4).
type EnemyJoints = { Right: Joint, Left: Joint?, LegRight: Joint?, LegLeft: Joint? }
local weakEnemyJoints = setmetatable({} :: { [Model]: EnemyJoints }, { __mode = "k" })
local gaitPhase = setmetatable({} :: { [Model]: number }, { __mode = "k" })

-- Braço de avatar com a correção da pose de descanso.
local function avatarArm(model: Model, side: string): Joint?
	local joint = childJoint(model, side .. "UpperArm", side .. "Shoulder")
	local info = RigPose.ArmRest(model, side)
	if joint and info then
		joint.BasisInv = info.Basis:Inverse()
		joint.Tail = info.Rest * info.Basis
	end
	return joint
end

local function getEnemyJoints(model: Model): EnemyJoints?
	local cached = weakEnemyJoints[model]
	if cached then
		return cached
	end
	local entry: EnemyJoints
	local torso = model:FindFirstChild("Torso")
	if torso then
		local right = makeJoint(torso:FindFirstChild("Right Shoulder"))
		if not right then
			return nil
		end
		entry = {
			Right = right,
			Left = makeJoint(torso:FindFirstChild("Left Shoulder")),
			LegRight = makeJoint(torso:FindFirstChild("Right Hip")),
			LegLeft = makeJoint(torso:FindFirstChild("Left Hip")),
		}
	else
		local right = avatarArm(model, "Right")
		if not right then
			return nil -- o modelo ainda não chegou inteiro (streaming): tenta de novo no próximo quadro
		end
		entry = {
			Right = right,
			Left = avatarArm(model, "Left"),
			LegRight = childJoint(model, "RightUpperLeg", "RightHip"),
			LegLeft = childJoint(model, "LeftUpperLeg", "LeftHip"),
		}
	end
	weakEnemyJoints[model] = entry
	return entry
end

local function animateEnemy(model: Model, now: number, dt: number)
	local motors = getEnemyJoints(model)
	if not motors then
		return
	end
	local pitch, yaw, roll = ENEMY_IDLE[1], ENEMY_IDLE[2], ENEMY_IDLE[3]
	local act = weakActive[model]
	if act then
		local t = (now - act.Start) / act.Duration
		if t >= 1 then
			weakActive[model] = nil
		else
			pitch, yaw, roll = sample(act.Keys, t)
		end
	end
	setPose(motors.Right, pitch, yaw, roll, false)
	if motors.Left then
		local guard = model:GetAttribute("BlocksFrontal") == true
		setPose(motors.Left, if guard then LEFT_ARM_GUARD else LEFT_ARM_IDLE, 0, 0, true)
	end

	local legRight = motors.LegRight
	local legLeft = motors.LegLeft
	local root = model:FindFirstChild("HumanoidRootPart")
	if legRight and legLeft and root and root:IsA("BasePart") then
		local v = root.AssemblyLinearVelocity
		local speed = Vector3.new(v.X, 0, v.Z).Magnitude
		local scale = (model:GetAttribute("Scale") :: number?) or 1
		local phase = (gaitPhase[model] or 0) + dt * speed * 0.55 / scale
		gaitPhase[model] = phase
		local swing = math.sin(phase) * math.min(1, speed / GAIT_FULL_SPEED) * GAIT_AMPLITUDE
		setPose(legRight, swing, 0, 0, false)
		setPose(legLeft, -swing, 0, 0, false)
	end
end

local function trackEnemies(folder: Instance)
	for _, child in folder:GetChildren() do
		if child:IsA("Model") then
			table.insert(enemyList, child)
		end
	end
	folder.ChildAdded:Connect(function(child: Instance)
		if child:IsA("Model") then
			table.insert(enemyList, child)
		end
	end)
	folder.ChildRemoved:Connect(function(child: Instance)
		local i = table.find(enemyList, child :: Model)
		if i then
			table.remove(enemyList, i)
		end
	end)
end

task.spawn(function()
	local folder = Workspace:WaitForChild("ActiveEnemies", 60)
	if folder then
		trackEnemies(folder)
	end
end)

---------------------------------------------------------------- armas dos jogadores: pose parada e golpes (Fase 4)

-- Cada classe tem uma pose parada (GameConfig.WeaponVisuals). Os golpes são keyframes do braço
-- com antecipação, golpe que acelera até o impacto, passagem do ponto e recuperação. Por cima,
-- uma mola faz a arma atrasar em relação ao braço e passar do ponto no fim: é o peso no ar.
-- O rastro só liga no trecho do golpe e com a arma rápida; a arma não atravessa o chão.

local WV = GameConfig.WeaponVisuals
local GRIP_TILT = math.rad(WV.GripTilt)
local MAX_LAG = math.rad(WV.MaxLag)
local STRIKE_CENTER = math.rad(80) -- SwingWeight amplia os golpes em volta desta altura do braço

type Pose = { p: number, y: number, r: number, e: number, g: number } -- radianos; g: 1 = pegada parada, 0 = pegada de golpe
type SwingKey = { t: number, p: number, y: number, r: number, e: number, ease: string, strike: boolean, trail: boolean }
type SwingPlan = { Keys: { SwingKey }, Poses: { Pose }, Hand: string } -- Hand: "Right", "Left" ou "Both"
type Spring = { P: number, Y: number, VP: number, VY: number, Ready: boolean }
type Swing = { Plan: SwingPlan, Start: number, Duration: number, FromRight: Pose, FromLeft: Pose, Whooshed: boolean }
-- Points: pontos da arma (no espaço do Handle) que não podem passar do chão: o fio da lâmina e a ponta.
type Grip = { Weld: Weld, Hand: BasePart, Trails: { Trail }, TrailOn: boolean, Points: { Vector3 } }
type WeaponState = {
	Class: string,
	Visual: GameConfig.WeaponVisual,
	Idle: Pose,
	Right: Pose, -- última pose aplicada, antes do espelho
	Left: Pose,
	SpringR: Spring,
	SpringL: Spring,
	Swing: Swing?,
	Container: Instance?,
	Grips: { [string]: Grip },
	ScanAt: number,
	FloorY: number?,
	FloorAt: number,
	Phase: number,
}

local EASE: { [string]: (number) -> number } = {
	smooth = function(u: number): number
		return u * u * (3 - 2 * u)
	end,
	out = function(u: number): number -- freia ao chegar
		local v = 1 - u
		return 1 - v * v
	end,
	["in"] = function(u: number): number -- acelera até o impacto
		return u * u * u
	end,
}

-- k(tempo de 0 a 1 do golpe, ombro em graus: ergue, cruza, gira; cotovelo; curva até este ponto; marca)
-- Marca "strike": o trecho do golpe (toca o som e liga o rastro). "follow": a arma passando do ponto.
local function k(t: number, p: number, y: number, r: number, e: number, ease: string, mark: string?): SwingKey
	return {
		t = t,
		p = math.rad(p),
		y = math.rad(y),
		r = math.rad(r),
		e = math.rad(e),
		ease = ease,
		strike = mark == "strike",
		trail = mark == "strike" or mark == "follow",
	}
end

-- Cada golpe começa na pose em que o braço está e termina na pose parada da classe.
-- O fim do trecho "strike" (impacto) cai perto do momento em que o servidor aplica o dano.
local SWINGS: { [string]: { SwingKey } } = {
	-- leve 1: corte da direita para a esquerda
	Light1 = {
		k(0.20, 76, -70, 10, 45, "out"), -- antecipação: a arma vai para trás
		k(0.27, 78, -76, 12, 48, "smooth"), -- segura a tensão
		k(0.45, 72, 15, 3, 5, "in", "strike"), -- golpe: acelera até o impacto
		k(0.62, 72, 72, -6, 20, "out", "follow"), -- passa do ponto e freia
	},
	-- leve 2: corte de volta, da esquerda para a direita
	Light2 = {
		k(0.20, 76, 70, -10, 45, "out"),
		k(0.27, 78, 76, -12, 48, "smooth"),
		k(0.45, 72, -15, -3, 5, "in", "strike"),
		k(0.62, 72, -72, 6, 20, "out", "follow"),
	},
	-- leve 3: de cima para baixo
	Light3 = {
		k(0.20, 150, 5, 0, 60, "out"),
		k(0.27, 158, 6, 0, 65, "smooth"),
		k(0.45, 70, 0, 0, 10, "in", "strike"),
		k(0.62, 40, -4, 0, 20, "out", "follow"),
	},
	-- leve 4 (finalizador): varrida larga
	Light4 = {
		k(0.24, 80, -95, 18, 45, "out"),
		k(0.32, 82, -102, 20, 48, "smooth"),
		k(0.48, 74, 20, 0, 5, "in", "strike"),
		k(0.68, 74, 105, -10, 18, "out", "follow"),
	},
	-- pesado: arma bem alta, segura a tensão e desce com tudo
	Heavy = {
		k(0.24, 160, 12, 5, 30, "out"),
		k(0.32, 170, 14, 5, 38, "smooth"),
		k(0.44, 60, 0, 0, 8, "in", "strike"),
		k(0.60, 32, -4, 0, 18, "out", "follow"),
	},
	-- habilidade padrão (Golpe Quebra-Guarda do Cavaleiro): corte diagonal de cima para baixo
	Skill = {
		k(0.15, 150, -40, 25, 55, "out"),
		k(0.20, 156, -44, 28, 60, "smooth"),
		k(0.32, 70, 25, 0, 8, "in", "strike"),
		k(0.50, 45, 60, -12, 20, "out", "follow"),
	},
	-- Salto Esmagador: ergue o machado no salto, segura no alto e esmaga ao pousar
	Skill_Berserker = {
		k(0.22, 165, 10, 0, 35, "out"),
		k(0.58, 172, 12, 0, 40, "smooth"),
		k(0.70, 55, 0, 0, 10, "in", "strike"),
		k(0.80, 35, -3, 0, 18, "out", "follow"),
	},
	-- Avanço Cortante: braços cruzados à frente, abre os dois cortes durante o avanço
	Skill_Assassin = {
		k(0.14, 85, 60, -20, 70, "out"),
		k(0.20, 86, 66, -22, 72, "smooth"),
		k(0.42, 88, -35, 5, 8, "in", "strike"),
		k(0.58, 84, -70, 10, 25, "out", "follow"),
	},
	-- Investida Esmagadora: maça no alto durante a corrida, esmaga no fim
	Skill_Barbarian = {
		k(0.14, 150, 10, 0, 45, "out"),
		k(0.52, 158, 12, 0, 50, "smooth"),
		k(0.66, 60, 0, 0, 10, "in", "strike"),
		k(0.78, 38, -3, 0, 18, "out", "follow"),
	},
}

-- Por classe: troca os keyframes e/ou a mão que golpeia (o Assassino alterna as adagas).
local CLASS_SWINGS: { [string]: { [string]: { Keys: string?, Hand: string? } } } = {
	Berserker = { Skill = { Keys = "Skill_Berserker" } },
	Assassin = {
		Light2 = { Keys = "Light1", Hand = "Left" },
		Light3 = { Hand = "Both" },
		Light4 = { Hand = "Both" },
		Heavy = { Hand = "Both" },
		Skill = { Keys = "Skill_Assassin", Hand = "Both" },
	},
	Barbarian = { Skill = { Keys = "Skill_Barbarian" } },
}

local weaponStates = setmetatable({} :: { [Model]: WeaponState }, { __mode = "k" })
local floorRay = RaycastParams.new()
floorRay.FilterType = Enum.RaycastFilterType.Exclude

local function idlePose(vis: GameConfig.WeaponVisual): Pose
	local i = vis.Idle
	return { p = math.rad(i.Pitch), y = math.rad(i.Yaw), r = math.rad(i.Roll), e = math.rad(i.Elbow), g = 1 }
end

local function keyPose(key: SwingKey, vis: GameConfig.WeaponVisual): Pose
	local w = vis.SwingWeight
	return {
		p = math.clamp(STRIKE_CENTER + (key.p - STRIKE_CENTER) * w, math.rad(-40), math.rad(185)),
		y = key.y * w,
		r = key.r * w,
		e = key.e,
		g = if vis.SwingKeepsIdleGrip then 1 else 0,
	}
end

local function lerpPose(a: Pose, b: Pose, f: number): Pose
	return {
		p = a.p + (b.p - a.p) * f,
		y = a.y + (b.y - a.y) * f,
		r = a.r + (b.r - a.r) * f,
		e = a.e + (b.e - a.e) * f,
		g = a.g + (b.g - a.g) * f,
	}
end

local function newSpring(): Spring
	return { P = 0, Y = 0, VP = 0, VY = 0, Ready = false }
end

local function getWeaponState(character: Model, classId: string): WeaponState
	local st = weaponStates[character]
	if st and st.Class == classId then
		return st
	end
	local vis = GameConfig.GetWeaponVisual(classId)
	local idle = idlePose(vis)
	local fresh: WeaponState = {
		Class = classId,
		Visual = vis,
		Idle = idle,
		Right = table.clone(idle),
		Left = table.clone(idle),
		SpringR = newSpring(),
		SpringL = newSpring(),
		Swing = nil,
		Container = nil,
		Grips = {},
		ScanAt = 0,
		FloorY = nil,
		FloorAt = 0,
		Phase = math.random() * 10,
	}
	weaponStates[character] = fresh
	return fresh
end

-- Acha os Welds de pega (o servidor marca cada um com o atributo Hand) e os rastros.
local function refreshGrips(st: WeaponState, character: Model, now: number)
	local container = character:FindFirstChild("EquippedIronboundWeapon")
	if container == st.Container and (st.Grips.Right or now < st.ScanAt) then
		return
	end
	st.Container = container
	st.ScanAt = now + 0.5
	st.Grips = {}
	if not container then
		return
	end
	local boxMin = container:GetAttribute("WeaponBoxMin")
	local tipZ = if typeof(boxMin) == "Vector3" then boxMin.Z else -4
	for _, d in container:GetDescendants() do
		if d:IsA("Weld") and d.Name == "GripWeld" then
			local side = d:GetAttribute("Hand")
			local hand = d.Part0
			local handle = d.Part1
			if (side == "Right" or side == "Left") and hand and handle then
				local trails: { Trail } = {}
				for _, t in handle:GetChildren() do
					if t:IsA("Trail") then
						table.insert(trails, t)
					end
				end
				local points: { Vector3 } = { Vector3.new(0, 0, tipZ) }
				for _, n in { "TrailStart", "TrailEnd" } do
					local a = handle:FindFirstChild(n)
					if a and a:IsA("Attachment") then
						table.insert(points, a.Position)
					end
				end
				st.Grips[side] = { Weld = d, Hand = hand, Trails = trails, TrailOn = false, Points = points }
			end
		end
	end
end

local function swingPlan(classId: string, name: string, vis: GameConfig.WeaponVisual): SwingPlan?
	local byClass = CLASS_SWINGS[classId]
	local override = byClass and byClass[name]
	local keys = SWINGS[(override and override.Keys) or name]
	if not keys then
		return nil
	end
	local poses: { Pose } = {}
	for i, kf in keys do
		poses[i] = keyPose(kf, vis)
	end
	return { Keys = keys, Poses = poses, Hand = (override and override.Hand) or "Right" }
end

local function playWeaponSwing(character: Model, name: string, duration: number)
	local classId = character:GetAttribute("WeaponClass")
	if type(classId) ~= "string" then
		return
	end
	local st = getWeaponState(character, classId)
	local plan = swingPlan(classId, name, st.Visual)
	if not plan then
		return
	end
	local qaScale = if RunService:IsStudio() then script:GetAttribute("QA_SwingTimeScale") else nil
	local slow = if type(qaScale) == "number" and qaScale > 0 then qaScale else 1
	st.Swing = {
		Plan = plan,
		Start = os.clock(),
		Duration = math.max(0.1, duration) * slow,
		FromRight = table.clone(st.Right),
		FromLeft = table.clone(st.Left),
		Whooshed = false,
	}
end

-- Pose no instante t (0 a 1). Devolve também se o trecho atual liga o rastro e se é o golpe.
local function sampleSwing(plan: SwingPlan, t: number, from: Pose, idle: Pose): (Pose, boolean, boolean)
	local prevT, prevPose = 0, from
	for i, kf in plan.Keys do
		local target = plan.Poses[i]
		if t <= kf.t then
			local u = math.clamp((t - prevT) / math.max(1e-4, kf.t - prevT), 0, 1)
			local ease = EASE[kf.ease] or EASE.smooth
			return lerpPose(prevPose, target, ease(u)), kf.trail, kf.strike
		end
		prevT, prevPose = kf.t, target
	end
	local u = math.clamp((t - prevT) / math.max(1e-4, 1 - prevT), 0, 1)
	return lerpPose(prevPose, idle, EASE.smooth(u)), false, false
end

-- Respiração na pose parada; andando, a arma balança um pouco mais.
local function swayed(idle: Pose, phase: number, moving: number): Pose
	local a = math.rad(1.5 + 3 * moving) * math.sin(phase)
	return { p = idle.p + a, y = idle.y, r = idle.r, e = idle.e + a * 0.6, g = idle.g }
end

-- Mola de 2ª ordem: a arma segue o braço com atraso e passa do ponto quando ele freia.
local function stepSpring(s: Spring, p: number, y: number, freq: number, damping: number, dt: number)
	if not s.Ready then
		s.P, s.Y, s.VP, s.VY, s.Ready = p, y, 0, 0, true
		return
	end
	if dt <= 0 then
		return
	end
	local w = 2 * math.pi * freq
	local h = math.min(dt, 1 / 20) / 2
	for _ = 1, 2 do
		s.VP += (w * w * (p - s.P) - 2 * damping * w * s.VP) * h
		s.VY += (w * w * (y - s.Y) - 2 * damping * w * s.VY) * h
		s.P += s.VP * h
		s.Y += s.VY * h
	end
	-- o atraso tem teto: além dele a arma vai junto com o braço
	s.P = p + math.clamp(s.P - p, -MAX_LAG, MAX_LAG)
	s.Y = y + math.clamp(s.Y - y, -MAX_LAG, MAX_LAG)
end

local function floorUnder(st: WeaponState, character: Model, root: BasePart, now: number): number?
	if now >= st.FloorAt then
		st.FloorAt = now + 0.15
		floorRay.FilterDescendantsInstances = { character }
		local hit = Workspace:Raycast(root.Position, Vector3.new(0, -12, 0), floorRay)
		st.FloorY = if hit then hit.Position.Y else nil
	end
	return st.FloorY
end

-- Altura do ponto mais baixo da arma se o Weld de pega usar este C1.
local function lowestPoint(grip: Grip, c1: CFrame): number
	local cf = grip.Hand.CFrame * grip.Weld.C0 * c1:Inverse()
	local low = math.huge
	for _, point in grip.Points do
		low = math.min(low, (cf * point).Y)
	end
	return low
end

-- Gira a arma na mão: rot é a rotação sobre a pegada de golpe (base). Se a arma for ficar
-- abaixo do chão, acha o menor giro extra que a mantém acima dele.
local function applyGrip(grip: Grip, base: CFrame, rot: CFrame, floor: number?)
	local c1 = base * rot:Inverse()
	if floor then
		local limit = floor + WV.FloorMargin
		if lowestPoint(grip, c1) < limit then
			local function heightWith(c: number): number
				return lowestPoint(grip, base * (CFrame.Angles(c, 0, 0) * rot):Inverse())
			end
			local dir = if heightWith(0.3) >= heightWith(-0.3) then 1 else -1
			local lo, hi = 0, 1.4
			if heightWith(dir * hi) >= limit then
				for _ = 1, 6 do
					local mid = (lo + hi) / 2
					if heightWith(dir * mid) >= limit then
						hi = mid
					else
						lo = mid
					end
				end
				c1 = base * (CFrame.Angles(dir * hi, 0, 0) * rot):Inverse()
			end
		end
	end
	grip.Weld.C1 = c1
end

local function setTrails(grip: Grip, on: boolean)
	if grip.TrailOn ~= on then
		grip.TrailOn = on
		for _, t in grip.Trails do
			t.Enabled = on
		end
	end
end

local function driveGrip(st: WeaponState, side: string, pose: Pose, spring: Spring, trailWanted: boolean, mirror: boolean, dt: number, floor: number?)
	local grip = st.Grips[side]
	if not grip then
		return
	end
	local vis = st.Visual
	stepSpring(spring, pose.p, pose.y, vis.LagFrequency, vis.LagDamping, dt)
	local lagP, lagY = spring.P - pose.p, spring.Y - pose.y
	local s = if mirror then -1 else 1
	local gr = vis.Idle.Grip
	local held = CFrame.identity:Lerp(CFrame.Angles(math.rad(gr[1]), math.rad(gr[2]) * s, math.rad(gr[3]) * s), pose.g)
	local rot = CFrame.Angles(0, lagY * s, 0) * CFrame.Angles(lagP, 0, 0) * held
	local base = CFrame.new(0, 0, vis.GripSlide) * CFrame.Angles(-GRIP_TILT, 0, 0)
	applyGrip(grip, base, rot, floor)
	local speed = math.sqrt(spring.VP * spring.VP + spring.VY * spring.VY)
	setTrails(grip, trailWanted and speed > WV.TrailMinSpeed)
end

local function updateWeapon(plr: Player, character: Model, classId: string, now: number, dt: number)
	local motors = getMotors(character)
	local hum = character:FindFirstChildOfClass("Humanoid")
	local root = character:FindFirstChild("HumanoidRootPart")
	if not motors or not hum or hum.Health <= 0 or not root or not root:IsA("BasePart") then
		return
	end
	local st = getWeaponState(character, classId)
	refreshGrips(st, character, now)
	local frozen = plr == player and now < hitstopUntil
	local stepDt = if frozen then 0 else dt

	local v = root.AssemblyLinearVelocity
	local moving = math.clamp(Vector3.new(v.X, 0, v.Z).Magnitude / 16, 0, 1)
	st.Phase += stepDt * (1.6 + 5 * moving)
	local idle = swayed(st.Idle, st.Phase, moving)

	-- QA (só no Studio): QA_SwingPose = "Heavy@0.44" segura esse golpe nesse instante
	if plr == player and RunService:IsStudio() then
		local qa = script:GetAttribute("QA_SwingPose")
		if type(qa) == "string" then
			local name, at = string.match(qa, "^([%w_]+)@([%d%.]+)$")
			local tq = tonumber(at)
			local plan = if name and tq then swingPlan(classId, name, st.Visual) else nil
			if plan and tq then
				st.Swing = {
					Plan = plan,
					Start = now - math.clamp(tq, 0, 0.999),
					Duration = 1,
					FromRight = st.Idle,
					FromLeft = st.Idle,
					Whooshed = true,
				}
			end
		end
	end

	local right, left = idle, idle
	local trailR, trailL = false, false
	local swing = st.Swing
	if swing then
		if frozen then
			swing.Start += dt
		end
		local t = (now - swing.Start) / swing.Duration
		if t >= 1 then
			st.Swing = nil
		else
			local hand = swing.Plan.Hand
			local striking = false
			if hand ~= "Left" then
				local pose, trail, strike = sampleSwing(swing.Plan, t, swing.FromRight, idle)
				right, trailR, striking = pose, trail, strike
			end
			if hand ~= "Right" then
				local pose, trail, strike = sampleSwing(swing.Plan, t, swing.FromLeft, idle)
				left, trailL, striking = pose, trail, striking or strike
			end
			if striking and not swing.Whooshed then
				swing.Whooshed = true
				playSound("Whoosh", root, st.Visual.WhooshPitch * (0.94 + math.random() * 0.12))
			end
		end
	end
	st.Right, st.Left = right, left

	local dual = classId == "Assassin"
	-- sem cotovelo (avatar R6), o ombro sobe o que o cotovelo dobraria
	local noElbow = motors.RightElbow == nil
	setPose(motors.Right, if noElbow then right.p + right.e * 0.6 else right.p, right.y, right.r, false)
	if motors.RightElbow then
		setPose(motors.RightElbow, right.e, 0, 0, false)
	end
	if dual and motors.Left then
		setPose(motors.Left, if noElbow then left.p + left.e * 0.6 else left.p, left.y, left.r, true)
		if motors.LeftElbow then
			setPose(motors.LeftElbow, left.e, 0, 0, false)
		end
	end

	local floor = floorUnder(st, character, root, now)
	driveGrip(st, "Right", right, st.SpringR, trailR, false, stepDt, floor)
	if dual then
		driveGrip(st, "Left", left, st.SpringL, trailL, true, stepDt, floor)
	end
end

-- PreSimulation roda depois do Animator: a pose vence a animação padrão do avatar
RunService.PreSimulation:Connect(function(dt: number)
	local now = os.clock()
	for _, plr in Players:GetPlayers() do
		local char = plr.Character
		local classId = char and char:GetAttribute("WeaponClass")
		if char and type(classId) == "string" then
			updateWeapon(plr, char, classId, now, dt)
		end
	end
	for _, enemy in enemyList do
		if enemy.Parent then
			animateEnemy(enemy, now, dt)
		end
	end
end)

---------------------------------------------------------------- movimento (quem é dono do corpo aplica)

local function applyMove(dir: Vector3, speed: number, duration: number, lift: number)
	local char = player.Character
	local root = char and char:FindFirstChild("HumanoidRootPart")
	local hum = char and char:FindFirstChildOfClass("Humanoid")
	if not root or not root:IsA("BasePart") or not hum or hum.Health <= 0 then
		return
	end
	local att = Instance.new("Attachment")
	att.Name = "IronboundMoveAttachment"
	att.Parent = root

	local lv = Instance.new("LinearVelocity")
	lv.Name = "IronboundMove"
	lv.Attachment0 = att
	lv.VelocityConstraintMode = Enum.VelocityConstraintMode.Plane
	lv.PrimaryTangentAxis = Vector3.xAxis
	lv.SecondaryTangentAxis = Vector3.zAxis
	lv.RelativeTo = Enum.ActuatorRelativeTo.World
	lv.PlaneVelocity = Vector2.new(dir.X * speed, dir.Z * speed)
	lv.MaxForce = root.AssemblyMass * C.MoveForcePerMass
	lv.Parent = root

	if lift > 0 then
		hum:ChangeState(Enum.HumanoidStateType.Freefall)
		local v = root.AssemblyLinearVelocity
		root.AssemblyLinearVelocity = Vector3.new(v.X, lift, v.Z)
	end
	Debris:AddItem(lv, duration)
	Debris:AddItem(att, duration)
end

moveRemote.OnClientEvent:Connect(function(kind: unknown, dir: unknown, speed: unknown, duration: unknown, lift: unknown)
	if type(kind) ~= "string" or typeof(dir) ~= "Vector3" or type(speed) ~= "number" or type(duration) ~= "number" then
		return
	end
	local liftValue = if type(lift) == "number" then lift else 0
	if speed ~= speed or duration ~= duration or duration <= 0 or duration > 2 then
		return
	end
	applyMove(dir, math.clamp(speed, 0, 200), duration, math.clamp(liftValue, 0, 120))
end)

---------------------------------------------------------------- mira assistida

local function flatUnit(v: Vector3): Vector3?
	local f = Vector3.new(v.X, 0, v.Z)
	if f.Magnitude < 0.01 then
		return nil
	end
	return f.Unit
end

local function pickAimDirection(root: BasePart, hum: Humanoid, preferMove: boolean): Vector3
	local best: Vector3? = nil
	local bestDist = math.huge
	local cam = Workspace.CurrentCamera
	local camLook = if cam then flatUnit(cam.CFrame.LookVector) else nil

	local function consider(model: Model)
		local r = model:FindFirstChild("HumanoidRootPart")
		local h = model:FindFirstChildOfClass("Humanoid")
		if not r or not r:IsA("BasePart") or not h or h.Health <= 0 then
			return
		end
		local d = flatUnit(r.Position - root.Position)
		local dist = (Vector3.new(r.Position.X, 0, r.Position.Z) - Vector3.new(root.Position.X, 0, root.Position.Z)).Magnitude
		if not d or dist > FB.AimAssistRange or dist >= bestDist then
			return
		end
		if camLook then
			local ang = math.deg(math.acos(math.clamp(camLook:Dot(d), -1, 1)))
			if ang > FB.AimAssistAngle then
				return
			end
		end
		best = d
		bestDist = dist
	end

	if FB.AimAssistRange > 0 and not preferMove then
		local enemies = Workspace:FindFirstChild("ActiveEnemies")
		if enemies then
			for _, m in enemies:GetChildren() do
				if m:IsA("Model") then
					consider(m)
				end
			end
		end
		if player:GetAttribute("SelectedMode") == "PvP" then
			for _, other in Players:GetPlayers() do
				if other ~= player and other.Character then
					consider(other.Character)
				end
			end
		end
	end
	if best then
		return best
	end
	if hum.MoveDirection.Magnitude > 0.05 then
		local md = flatUnit(hum.MoveDirection)
		if md then
			return md
		end
	end
	return flatUnit(root.CFrame.LookVector) or Vector3.new(0, 0, -1)
end

---------------------------------------------------------------- ações (com buffer de entrada)

type Pending = { Name: string, Expires: number }

local pending: Pending? = nil
local busyUntil = 0
local blockHeld = false
local lastBlockSend = 0
local combo = 0
local comboAt = 0
local rotateToken = 0

local function ownState(): string
	local char = player.Character
	local s = char and char:GetAttribute("CombatState")
	return if type(s) == "string" then s else "Idle"
end

local function canSendNow(): boolean
	local s = ownState()
	if s == "Stunned" or s == "GuardBroken" or s == "Dead" then
		return false
	end
	if s == "Attacking" or s == "Dashing" then
		return os.clock() >= busyUntil - C.ActionTolerance
	end
	return true
end

local function perform(name: string)
	local char = player.Character
	local root = char and char:FindFirstChild("HumanoidRootPart")
	local hum = char and char:FindFirstChildOfClass("Humanoid")
	if not char or not root or not root:IsA("BasePart") or not hum or hum.Health <= 0 then
		return
	end
	local cls = GameConfig.GetClass(player:GetAttribute("SelectedClass"))
	local stamina = player:GetAttribute("Stamina")
	local cost = 0
	if name == "LightAttack" then
		cost = cls.LightStaminaCost
	elseif name == "HeavyAttack" then
		cost = cls.HeavyStaminaCost
	elseif name == "Dash" then
		cost = cls.DashStaminaCost
	end
	if type(stamina) == "number" and stamina < cost then
		return -- sem estamina: o servidor também recusaria
	end

	local now = os.clock()
	local dir = pickAimDirection(root, hum, name == "Dash")
	local anim: string? = nil
	local lock = 0.3

	if name == "LightAttack" then
		if now - comboAt > C.ComboResetTime then
			combo = 0
		end
		combo = combo % C.ComboLength + 1
		comboAt = now
		lock = C.LightAttackLock + (if combo == C.ComboLength then C.FinisherExtraLock else 0)
		anim = "Light" .. tostring(combo)
	elseif name == "HeavyAttack" then
		lock = C.HeavyAttackLock
		anim = "Heavy"
	elseif name == "Dash" then
		lock = C.DashLock
		applyMove(dir, cls.DashDistance / C.DashDuration, C.DashDuration, 0)
		playSound("Dash")
	elseif name == "Skill" then
		lock = GameConfig.SkillLocks[cls.Id] or C.SkillLock
		anim = "Skill"
	end
	busyUntil = now + lock

	if name ~= "Dash" then
		-- vira o corpo para o alvo e segura o AutoRotate por um instante
		rotateToken += 1
		local token = rotateToken
		hum.AutoRotate = false
		root.CFrame = CFrame.lookAt(root.Position, root.Position + dir)
		task.delay(0.3, function()
			if rotateToken == token and hum.Parent then
				hum.AutoRotate = true
			end
		end)
	end

	actionRemote:FireServer(name, dir)
	if anim then
		playWeaponSwing(char, anim, lock)
	end
end

local function request(name: string)
	pending = { Name = name, Expires = os.clock() + C.InputBufferWindow }
end

RunService.Heartbeat:Connect(function()
	local now = os.clock()
	local p = pending
	if p then
		if now > p.Expires then
			pending = nil
		elseif canSendNow() then
			pending = nil
			perform(p.Name)
		end
	end
	if blockHeld and now - lastBlockSend > 0.15 and ownState() == "Idle" then
		lastBlockSend = now
		actionRemote:FireServer("BlockStart")
	end
end)

player.CharacterAdded:Connect(function()
	pending = nil
	blockHeld = false
	busyUntil = 0
	combo = 0
end)

---------------------------------------------------------------- entrada

local function result(input: InputObject): Enum.ContextActionResult
	if input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.MouseButton2 then
		return Enum.ContextActionResult.Pass -- não rouba o mouse da câmera
	end
	return Enum.ContextActionResult.Sink
end

local function bindAction(name: string, onBegin: () -> (), title: string, position: UDim2, ...: (Enum.KeyCode | Enum.UserInputType))
	ContextActionService:BindActionAtPriority(name, function(_: string, state: Enum.UserInputState, input: InputObject)
		if state == Enum.UserInputState.Begin then
			onBegin()
		end
		return result(input)
	end, UserInputService.TouchEnabled, Enum.ContextActionPriority.High.Value, ...)
	if UserInputService.TouchEnabled then
		ContextActionService:SetTitle(name, title)
		ContextActionService:SetPosition(name, position)
	end
end

bindAction("IronboundLight", function()
	request("LightAttack")
end, "Atq", UDim2.new(1, -110, 1, -140), Enum.UserInputType.MouseButton1, Enum.KeyCode.ButtonX)

bindAction("IronboundHeavy", function()
	request("HeavyAttack")
end, "Pes", UDim2.new(1, -190, 1, -190), Enum.UserInputType.MouseButton2, Enum.KeyCode.R, Enum.KeyCode.ButtonY)

bindAction("IronboundDash", function()
	request("Dash")
end, "Dash", UDim2.new(1, -110, 1, -230), Enum.KeyCode.Q, Enum.KeyCode.LeftShift, Enum.KeyCode.ButtonR1)

bindAction("IronboundSkill", function()
	request("Skill")
end, "Hab", UDim2.new(1, -200, 1, -100), Enum.KeyCode.E, Enum.KeyCode.ButtonA)

ContextActionService:BindActionAtPriority("IronboundBlock", function(_: string, state: Enum.UserInputState, input: InputObject)
	if state == Enum.UserInputState.Begin then
		blockHeld = true
		if ownState() == "Idle" then
			lastBlockSend = os.clock()
			actionRemote:FireServer("BlockStart")
		end
	elseif state == Enum.UserInputState.End or state == Enum.UserInputState.Cancel then
		blockHeld = false
		actionRemote:FireServer("BlockEnd")
	end
	return result(input)
end, UserInputService.TouchEnabled, Enum.ContextActionPriority.High.Value, Enum.KeyCode.F, Enum.KeyCode.ButtonB)
if UserInputService.TouchEnabled then
	ContextActionService:SetTitle("IronboundBlock", "Def")
	ContextActionService:SetPosition("IronboundBlock", UDim2.new(1, -280, 1, -140))
end

ContextActionService:BindActionAtPriority("IronboundJumpL1", function(_: string, state: Enum.UserInputState)
	if state == Enum.UserInputState.Begin then
		local char = player.Character
		local hum = char and char:FindFirstChildOfClass("Humanoid")
		if hum then
			hum.Jump = true
		end
	end
	return Enum.ContextActionResult.Sink
end, false, Enum.ContextActionPriority.High.Value, Enum.KeyCode.ButtonL1)

---------------------------------------------------------------- feedback do servidor

local COLORS = {
	HitLight = Color3.fromRGB(255, 225, 110),
	HitHeavy = Color3.fromRGB(255, 110, 70),
	TookHit = Color3.fromRGB(255, 80, 80),
	Block = Color3.fromRGB(190, 200, 220),
	ParrySuccess = Color3.fromRGB(110, 225, 255),
	Parried = Color3.fromRGB(255, 170, 90),
	GuardBreak = Color3.fromRGB(255, 75, 75),
	Skill = Color3.fromRGB(185, 130, 255),
}

---------------------------------------------------------------- falas das classes

-- Sem áudio enviado no SoundBank, a fala sai pela voz em português da Roblox
-- (AudioTextToSpeech), gerada aqui no aparelho e guardada para as próximas vezes.
local VOICE = GameConfig.ClassVoice
local voiceOutput: AudioDeviceOutput? = nil
local voiceLines: { [string]: AudioTextToSpeech } = {}
local voiceLoading: { [string]: boolean } = {}
local voiceRetryAt: { [string]: number } = {}
local nextVoiceRequestAt = 0

local function hasUploadedSound(name: string): boolean
	local bank = ReplicatedStorage:FindFirstChild("SoundBank")
	local template = bank and bank:FindFirstChild(name)
	return template ~= nil and template:IsA("Sound") and template.SoundId ~= ""
end

local function getVoiceOutput(): AudioDeviceOutput
	local current = voiceOutput
	if current and current.Parent then
		return current
	end
	local out = Instance.new("AudioDeviceOutput")
	out.Name = "IronboundVoiceOutput"
	out.Parent = SoundService
	voiceOutput = out
	return out
end

-- Devolve a fala pronta para tocar, ou nil se ainda não deu (está carregando, a Roblox recusou
-- o pedido há pouco, ou o nome não é de uma classe). Espera a geração: chame dentro de task.spawn.
local function loadVoiceLine(voiceName: string, text: string): AudioTextToSpeech?
	local line = voiceLines[voiceName]
	if line and line.IsLoaded and line.Text == text then
		return line
	end
	if voiceLoading[voiceName] or os.clock() < (voiceRetryAt[voiceName] or 0) or text == "" then
		return nil
	end
	local classId = string.match(voiceName, "^Voice_(%a+)_")
	local style = if classId then VOICE.Styles[classId] else nil
	if not style then
		return nil
	end
	if not line then
		local created = Instance.new("AudioTextToSpeech")
		created.Name = voiceName
		created.AutoLocalize = false -- fala sempre em português, como o balão
		created.Parent = SoundService
		local wire = Instance.new("Wire")
		wire.SourceInstance = created
		wire.TargetInstance = getVoiceOutput()
		wire.Parent = created
		voiceLines[voiceName] = created
		line = created
	end
	local speech = line :: AudioTextToSpeech
	speech.Text = text
	speech.VoiceId = VOICE.VoiceId
	speech.Pitch = style.Pitch
	speech.Speed = style.Speed
	voiceLoading[voiceName] = true
	-- um pedido por vez na fila, com RequestGap entre eles
	local slot = math.max(os.clock(), nextVoiceRequestAt)
	nextVoiceRequestAt = slot + VOICE.RequestGap
	if slot > os.clock() then
		task.wait(slot - os.clock())
	end
	local ok, status = pcall(function()
		return speech:LoadAsync()
	end)
	voiceLoading[voiceName] = false
	if ok and status == Enum.AssetFetchStatus.Success then
		return speech
	end
	voiceRetryAt[voiceName] = os.clock() + VOICE.RetryAfter
	return nil
end

-- Toca a fala mais baixa quanto mais longe da câmera estiver quem falou.
local function speak(voiceName: string, text: string, from: Vector3)
	local askedAt = os.clock()
	task.spawn(function()
		local line = loadVoiceLine(voiceName, text)
		if not line or os.clock() - askedAt > VOICE.LateLimit then
			return
		end
		local camera = Workspace.CurrentCamera
		local distance = if camera then (camera.CFrame.Position - from).Magnitude else 0
		local fade = 1
			- math.clamp((distance - VOICE.FullVolumeDistance) / (VOICE.MaxDistance - VOICE.FullVolumeDistance), 0, 1)
		if fade <= 0 then
			return
		end
		line.Volume = VOICE.Volume * fade
		line.TimePosition = 0
		line:Play()
	end)
end

-- Prepara as 3 falas da classe escolhida antes da primeira luta. Pedido recusado tenta de novo
-- depois de RetryAfter (até 3 rodadas); trocar de classe no meio cancela o resto.
local preloadToken = 0

local function preloadOwnVoices()
	local classId = player:GetAttribute("SelectedClass")
	if type(classId) ~= "string" then
		return
	end
	preloadToken += 1
	local token = preloadToken
	local cls = GameConfig.GetClass(classId)
	task.spawn(function()
		for _ = 1, 3 do
			local missing = false
			for _, event in GameConfig.VoiceEvents do
				if token ~= preloadToken then
					return
				end
				local name = GameConfig.VoiceName(cls.Id, event)
				if not hasUploadedSound(name) and not loadVoiceLine(name, GameConfig.VoiceText(cls, event)) then
					missing = true
				end
			end
			if not missing then
				return
			end
			task.wait(VOICE.RetryAfter)
		end
	end)
end

player:GetAttributeChangedSignal("SelectedClass"):Connect(preloadOwnVoices)
task.defer(preloadOwnVoices)

local function say(model: Model, text: string, soundName: string?)
	local head = model:FindFirstChild("Head")
	if not head or not head:IsA("BasePart") then
		return
	end
	local old = head:FindFirstChild("IronboundSpeech")
	if old then
		old:Destroy()
	end
	local gui = Instance.new("BillboardGui")
	gui.Name = "IronboundSpeech"
	gui.Adornee = head
	gui.Size = UDim2.fromOffset(240, 40)
	gui.StudsOffset = Vector3.new(0, 2.4, 0)
	gui.AlwaysOnTop = true
	gui.Parent = head
	local label = Instance.new("TextLabel")
	label.Size = UDim2.fromScale(1, 1)
	label.BackgroundTransparency = 1
	label.Text = text
	label.TextColor3 = Color3.fromRGB(255, 240, 200)
	label.TextStrokeTransparency = 0.3
	label.Font = Enum.Font.GothamBold
	label.TextScaled = true
	label.Parent = gui
	Debris:AddItem(gui, 1.6)
	if soundName then
		if hasUploadedSound(soundName) then
			playSound(soundName, head)
		else
			speak(soundName, text, head.Position)
		end
	end
end

local function shockwave(pos: Vector3, radius: number)
	local ring = Instance.new("Part")
	ring.Shape = Enum.PartType.Cylinder
	ring.Size = Vector3.new(0.4, 2, 2)
	ring.CFrame = CFrame.new(pos - Vector3.new(0, 2.8, 0)) * CFrame.Angles(0, 0, math.rad(90))
	ring.Color = Color3.fromRGB(255, 190, 110)
	ring.Material = Enum.Material.Neon
	ring.Transparency = 0.3
	ring.Anchored = true
	ring.CanCollide = false
	ring.CanQuery = false
	ring.CanTouch = false
	ring.Parent = Workspace
	local d = math.max(4, radius * 2)
	TweenService:Create(ring, TweenInfo.new(0.45, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), {
		Size = Vector3.new(0.4, d, d),
		Transparency = 1,
	}):Play()
	Debris:AddItem(ring, 0.5)
end

feedbackRemote.OnClientEvent:Connect(function(kind: unknown, pos: unknown, amount: unknown, label: unknown, model: unknown, extra: unknown)
	if type(kind) ~= "string" or typeof(pos) ~= "Vector3" then
		return
	end
	local position = pos :: Vector3
	local text = if type(label) == "string" then label else ""
	local value = if type(amount) == "number" then amount else 0
	local target: Model? = nil
	if typeof(model) == "Instance" and (model :: Instance):IsA("Model") then
		target = model :: Model
	end

	if kind == "HitLight" or kind == "HitHeavy" then
		playSound(kind)
		addShake(FB.Shake[kind])
		hitstop(FB.Hitstop[kind])
		floatingText(position, text, COLORS[kind])
	elseif kind == "TookHit" then
		addShake(FB.Shake.TookHit)
		floatingText(position, text, COLORS.TookHit)
	elseif kind == "Block" then
		playSound("Block")
		addShake(FB.Shake.Block)
		floatingText(position, text, COLORS.Block)
	elseif kind == "Blocked" then
		playSound("Block")
		hitstop(FB.Hitstop.Blocked)
		floatingText(position, text, COLORS.Block)
	elseif kind == "ParrySuccess" then
		playSound("Parry")
		addShake(FB.Shake.ParrySuccess)
		hitstop(FB.Hitstop.ParrySuccess)
		floatingText(position, text, COLORS.ParrySuccess)
	elseif kind == "Parried" then
		floatingText(position, text, COLORS.Parried)
	elseif kind == "GuardBreak" then
		playSound("GuardBreak")
		addShake(FB.Shake.GuardBreak)
		floatingText(position, text, COLORS.GuardBreak)
	elseif kind == "Skill" then
		playSound("Skill")
		addShake(FB.Shake.Skill)
		floatingText(position, text, COLORS.Skill)
	elseif kind == "Swing" then
		if target and target ~= player.Character then
			if target:GetAttribute("WeaponClass") then
				playWeaponSwing(target, text, value)
			elseif text == "Enemy" then
				playEnemySwing(target, value)
			end
		end
	elseif kind == "Voice" then
		if target then
			say(target, text, if type(extra) == "string" then extra else nil)
		end
	elseif kind == "Shockwave" then
		addShake(FB.Shake.Slam)
		shockwave(position, value)
	elseif kind == "Death" then
		playSoundAt("Death", position)
	end
end)
