--!strict
--[[
	IRONBOUND · CombatClient (LocalScript)
	StarterPlayer.StarterPlayerScripts.CombatClient

	O cliente só PEDE ações ao servidor (CombatAction) e MOSTRA o resultado
	(CombatFeedback / CombatMove). Dano, estamina, cooldown e alvos são decididos no servidor.
	Controles: M1/X combo leve · M2/R/Y golpe pesado · F/B bloquear (segurar) e parry
	           Q/Shift/R1 dash · E/A habilidade · L1 pular
]]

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
local C = GameConfig.Combat
local FB = GameConfig.Feedback

local player = Players.LocalPlayer :: Player -- num LocalScript nunca é nil
local remotes = ReplicatedStorage:WaitForChild("IronboundRemotes")
local actionRemote = remotes:WaitForChild("CombatAction") :: RemoteEvent
local feedbackRemote = remotes:WaitForChild("CombatFeedback") :: RemoteEvent
local moveRemote = remotes:WaitForChild("CombatMove") :: RemoteEvent

---------------------------------------------------------------- som, texto, tremor, hitstop

local function playSound(name: string, parent: Instance?)
	local bank = ReplicatedStorage:FindFirstChild("SoundBank")
	local template = bank and bank:FindFirstChild(name)
	if not template or not template:IsA("Sound") or template.SoundId == "" then
		return
	end
	local s = template:Clone()
	s.Parent = parent or SoundService
	s:Play()
	Debris:AddItem(s, math.max(s.TimeLength, 3) + 0.5)
end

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

---------------------------------------------------------------- animação do golpe (Motor6D do ombro)

type Key = { number } -- { t, pitch, yaw, roll }
type Active = { Keys: { Key }, Start: number, Duration: number }
-- Junta do ombro. Rig clássico: Motor6D (a pose vai no C0, que o Animator não toca).
-- Rig novo de avatar: AnimationConstraint (o Animator reescreve o Transform a cada quadro,
-- então a pose é escrita no Transform depois dele, em PreSimulation).
type Joint = { Node: Instance, Constraint: boolean, OrigC0: CFrame }
type Motors = { Right: Joint, Left: Joint? }

local IDLE = { 1.25, -0.15, 0 }

local function key(t: number, pitch: number, yaw: number, roll: number): Key
	return { t, pitch, yaw, roll }
end

local function idleKey(t: number): Key
	return key(t, IDLE[1], IDLE[2], IDLE[3])
end

local ANIMS: { [string]: { Key } } = {
	Light1 = { idleKey(0), key(0.12, 1.45, -1.2, 0.1), key(0.35, 1.5, 1.1, 0), idleKey(1) },
	Light2 = { idleKey(0), key(0.12, 1.45, 1.2, -0.1), key(0.35, 1.5, -1.1, 0), idleKey(1) },
	Light3 = { idleKey(0), key(0.14, 2.9, 0, 0), key(0.34, 0.7, 0, 0), idleKey(1) },
	Light4 = { idleKey(0), key(0.22, 1.5, -1.6, 0.3), key(0.5, 1.6, 1.8, 0), idleKey(1) },
	Heavy = { idleKey(0), key(0.25, 3, 0.2, 0), key(0.4, 0.5, 0, 0), idleKey(1) },
	Skill = { idleKey(0), key(0.25, 2.6, 0, 0), key(0.45, 1.3, 0, 0), idleKey(1) },
}
-- Golpe dos inimigos: o impacto cai em ~47% do tempo total (os perfis de ataque mantêm
-- o windup perto dessa fração do total), então a descida do braço coincide com o dano.
ANIMS.Enemy = { idleKey(0), key(0.36, 2.9, 0.2, 0), key(0.47, 0.5, 0, 0), key(0.62, 0.8, 0, 0), idleKey(1) }

local weakMotors = setmetatable({} :: { [Model]: Motors }, { __mode = "k" })
local weakActive = setmetatable({} :: { [Model]: Active }, { __mode = "k" })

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

local function getMotors(character: Model): Motors?
	local cached = weakMotors[character]
	if cached then
		return cached
	end
	local right: Joint? = nil
	local left: Joint? = nil
	local rUpper = character:FindFirstChild("RightUpperArm")
	local lUpper = character:FindFirstChild("LeftUpperArm")
	if rUpper then
		right = makeJoint(rUpper:FindFirstChild("RightShoulder"))
	end
	if lUpper then
		left = makeJoint(lUpper:FindFirstChild("LeftShoulder"))
	end
	if not right then
		local torso = character:FindFirstChild("Torso")
		if torso then
			right = makeJoint(torso:FindFirstChild("Right Shoulder"))
			left = makeJoint(torso:FindFirstChild("Left Shoulder"))
		end
	end
	if not right then
		return nil
	end
	local entry: Motors = { Right = right, Left = left }
	weakMotors[character] = entry
	return entry
end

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

local function setPose(joint: Joint, pitch: number, yaw: number, roll: number, mirror: boolean)
	local sign = if mirror then -1 else 1
	local r = CFrame.Angles(0, yaw * sign, 0) * CFrame.Angles(pitch, 0, 0) * CFrame.Angles(0, 0, roll * sign)
	local node = joint.Node
	if joint.Constraint then
		if node:IsA("AnimationConstraint") then
			node.Transform = r
		end
	elseif node:IsA("Motor6D") then
		local p = joint.OrigC0.Position
		node.C0 = CFrame.new(p) * r * CFrame.new(-p) * joint.OrigC0
	end
end

local function playSwing(character: Model, name: string, duration: number)
	local keys = ANIMS[name]
	if keys then
		weakActive[character] = { Keys = keys, Start = os.clock(), Duration = math.max(0.1, duration) }
	end
end

---------------------------------------------------------------- inimigos (Fase 3): golpe, escudo e passada

-- Lista guardada por eventos de ChildAdded/ChildRemoved: nada de GetChildren() a cada quadro.
local enemyList: { Model } = {}
local LEFT_ARM_IDLE = 0.25 -- braço livre, levemente à frente
local LEFT_ARM_GUARD = 1.05 -- braço do escudo, erguido à frente
local GAIT_AMPLITUDE = 0.75 -- radianos de balanço das pernas na velocidade máxima
local GAIT_FULL_SPEED = 10 -- studs/s em que as pernas chegam à amplitude máxima

type Legs = { Right: Joint, Left: Joint }
local weakLegs = setmetatable({} :: { [Model]: Legs }, { __mode = "k" })
local gaitPhase = setmetatable({} :: { [Model]: number }, { __mode = "k" })

local function getLegs(model: Model): Legs?
	local cached = weakLegs[model]
	if cached then
		return cached
	end
	local torso = model:FindFirstChild("Torso")
	if not torso then
		return nil
	end
	local right = makeJoint(torso:FindFirstChild("Right Hip"))
	local left = makeJoint(torso:FindFirstChild("Left Hip"))
	if not right or not left then
		return nil
	end
	local entry: Legs = { Right = right, Left = left }
	weakLegs[model] = entry
	return entry
end

local function animateEnemy(model: Model, now: number, dt: number)
	local motors = getMotors(model)
	if not motors then
		return
	end
	local pitch, yaw, roll = IDLE[1], IDLE[2], IDLE[3]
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

	local legs = getLegs(model)
	local root = model:FindFirstChild("HumanoidRootPart")
	if legs and root and root:IsA("BasePart") then
		local v = root.AssemblyLinearVelocity
		local speed = Vector3.new(v.X, 0, v.Z).Magnitude
		local scale = (model:GetAttribute("Scale") :: number?) or 1
		local phase = (gaitPhase[model] or 0) + dt * speed * 0.55 / scale
		gaitPhase[model] = phase
		local swing = math.sin(phase) * math.min(1, speed / GAIT_FULL_SPEED) * GAIT_AMPLITUDE
		setPose(legs.Right, swing, 0, 0, false)
		setPose(legs.Left, -swing, 0, 0, false)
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

-- PreSimulation roda depois do Animator: a pose vence a animação padrão do avatar
RunService.PreSimulation:Connect(function(dt: number)
	local now = os.clock()
	for _, plr in Players:GetPlayers() do
		local char = plr.Character
		local weaponClass = char and char:GetAttribute("WeaponClass")
		if char and weaponClass then
			local motors = getMotors(char)
			if motors then
				local pitch, yaw, roll = IDLE[1], IDLE[2], IDLE[3]
				local act = weakActive[char]
				if act then
					if plr == player and now < hitstopUntil then
						act.Start += dt
					end
					local t = (now - act.Start) / act.Duration
					if t >= 1 then
						weakActive[char] = nil
					else
						pitch, yaw, roll = sample(act.Keys, t)
					end
				end
				setPose(motors.Right, pitch, yaw, roll, false)
				if weaponClass == "Assassin" and motors.Left then
					setPose(motors.Left, pitch, yaw, roll, true)
				end
			end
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
		playSwing(char, anim, lock)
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
		playSound(soundName, head)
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
			playSwing(target, text, value)
		end
	elseif kind == "Voice" then
		if target then
			say(target, text, if type(extra) == "string" then extra else nil)
		end
	elseif kind == "Shockwave" then
		addShake(FB.Shake.Slam)
		shockwave(position, value)
	elseif kind == "Death" then
		playSound("Death")
	end
end)
