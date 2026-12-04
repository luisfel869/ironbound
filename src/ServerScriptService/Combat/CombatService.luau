--!strict
--[[
	IRONBOUND · CombatService (ModuleScript)
	ServerScriptService.Combat.CombatService

	Dono de todo o combate: o servidor decide dano, bloqueio, parry, estamina e postura.
	O cliente só pede ações (CombatAction) e mostra o resultado (CombatFeedback / CombatMove).

	API: Start, HandleAction, RegisterEnemy, EnemyAttack, IsActionable, GetState,
	     SecondsSinceHitByPlayer, OnKilled
]]

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local Workspace = game:GetService("Workspace")

local GameConfig = require(ReplicatedStorage:WaitForChild("Modules"):WaitForChild("GameConfig"))
local StateMachine = require(script.Parent:WaitForChild("StateMachine"))

local C = GameConfig.Combat
local FB = GameConfig.Feedback

type ClassConfig = GameConfig.ClassConfig
type EnemyConfig = GameConfig.EnemyConfig
type Machine = StateMachine.Machine

type Actor = {
	Model: Model,
	Humanoid: Humanoid,
	Root: BasePart,
	HalfWidth: number,
	Player: Player?,
	Class: ClassConfig?,
	Enemy: EnemyConfig?,
	Machine: Machine,
	BaseSpeed: number,
	Stamina: number,
	MaxStamina: number,
	Posture: number,
	MaxPosture: number,
	LastStaminaUse: number,
	ParryReadyAt: number,
	DashInvulUntil: number,
	SpawnInvulUntil: number,
	StaggerImmuneUntil: number,
	ComboStep: number,
	ComboAt: number,
	Token: number,
	Cooldowns: { [string]: number },
	Contributors: { [Player]: number },
	LastAttacker: Player?,
	LastAttackAt: number,
	Alive: boolean,
	PushedStamina: number,
	PushedPosture: number,
}

type HitSpec = {
	Kind: string, -- "Light" | "Heavy" | "Skill"
	Damage: number,
	Knockback: number,
	Stagger: number,
	BreaksGuard: boolean?,
}

export type KillInfo = {
	Model: Model,
	Victim: Player?,
	EnemyId: string?,
	Killer: Player?,
	Contributors: { Player },
}

export type EnemyAttackOptions = {
	Damage: number,
	Windup: number?,
	Recovery: number?,
	Radius: number?,
	MinDot: number?,
	Knockback: number?,
	Heavy: boolean?,
	AimAt: Vector3?,
	Shockwave: boolean?, -- no instante do golpe, desenha o anel de impacto nos clientes próximos
}

local CombatService = {}

local actors: { [Model]: Actor } = {}
local actorByPlayer: { [Player]: Actor } = {}
local rateBuckets: { [Player]: { tokens: number, last: number } } = {}
local killListeners: { (KillInfo) -> () } = {}
local started = false

local actionRemote: RemoteEvent
local feedbackRemote: RemoteEvent
local moveRemote: RemoteEvent

---------------------------------------------------------------- utilidades

local function getRemote(name: string): RemoteEvent
	local folder = ReplicatedStorage:FindFirstChild("IronboundRemotes")
	if not folder then
		local f = Instance.new("Folder")
		f.Name = "IronboundRemotes"
		f.Parent = ReplicatedStorage
		folder = f
	end
	local existing = (folder :: Instance):FindFirstChild(name)
	if existing and existing:IsA("RemoteEvent") then
		return existing
	end
	local ev = Instance.new("RemoteEvent")
	ev.Name = name
	ev.Parent = folder
	return ev
end

local function finite(n: number): boolean
	return n == n and n > -math.huge and n < math.huge
end

-- Direção enviada pelo cliente: só vale um Vector3 finito; vira vetor plano de tamanho 1.
local function sanitizeDirection(v: unknown): Vector3?
	if typeof(v) ~= "Vector3" then
		return nil
	end
	local vec = v :: Vector3
	if not (finite(vec.X) and finite(vec.Y) and finite(vec.Z)) then
		return nil
	end
	local flat = Vector3.new(vec.X, 0, vec.Z)
	if flat.Magnitude < 0.05 then
		return nil
	end
	return flat.Unit
end

local function flatLook(actor: Actor): Vector3
	local look = actor.Root.CFrame.LookVector
	local flat = Vector3.new(look.X, 0, look.Z)
	if flat.Magnitude < 0.05 then
		return Vector3.new(0, 0, -1)
	end
	return flat.Unit
end

local function modeOf(player: Player): string
	local m = player:GetAttribute("SelectedMode")
	return if type(m) == "string" then m else "Lobby"
end

local function isReady(actor: Actor, key: string, interval: number): boolean
	local last = actor.Cooldowns[key] or -math.huge
	return os.clock() - last >= interval - C.ActionTolerance
end

local function spendStamina(actor: Actor, cost: number): boolean
	if actor.Stamina < cost then
		return false
	end
	actor.Stamina -= cost
	actor.LastStaminaUse = os.clock()
	return true
end

-- Envia um evento de feedback a jogadores próximos de `pos` (ou só a `only`).
local function feedback(kind: string, pos: Vector3, amount: number, label: string, model: Model?, extra: string?, only: Player?, except: Player?)
	if only then
		feedbackRemote:FireClient(only, kind, pos, amount, label, model, extra)
		return
	end
	for _, plr in Players:GetPlayers() do
		if plr ~= except then
			local char = plr.Character
			local root = char and char:FindFirstChild("HumanoidRootPart")
			if root and root:IsA("BasePart") and (root.Position - pos).Magnitude <= FB.ReplicationRange then
				feedbackRemote:FireClient(plr, kind, pos, amount, label, model, extra)
			end
		end
	end
end

local function interrupt(actor: Actor, state: StateMachine.CombatState, duration: number)
	actor.Token += 1
	actor.Machine:Interrupt(state, duration)
end

local function isGuarding(actor: Actor): boolean
	local s = actor.Machine.CurrentState
	if s == "Blocking" or s == "Parrying" then
		return true
	end
	local e = actor.Enemy
	return e ~= nil and e.BlocksFrontal == true and s == "Idle"
end

local function canHit(attacker: Actor, victim: Actor): boolean
	local ap, vp = attacker.Player, victim.Player
	if ap and vp then
		return ap ~= vp and modeOf(ap) == "PvP" and modeOf(vp) == "PvP"
	elseif ap then
		return modeOf(ap) == "PvE"
	elseif vp then
		return modeOf(vp) == "PvE"
	end
	return false
end

local function horizontalDir(from: Vector3, to: Vector3): Vector3?
	local d = Vector3.new(to.X - from.X, 0, to.Z - from.Z)
	if d.Magnitude < 0.01 then
		return nil
	end
	return d.Unit
end

-- Move quem é dono do corpo: jogador (cliente aplica) ou NPC (servidor aplica).
local function pushActor(actor: Actor, kind: string, dir: Vector3, speed: number, duration: number, lift: number)
	local plr = actor.Player
	if plr then
		moveRemote:FireClient(plr, kind, dir, speed, duration, lift)
		return
	end
	local att = Instance.new("Attachment")
	att.Parent = actor.Root
	local lv = Instance.new("LinearVelocity")
	lv.Attachment0 = att
	lv.RelativeTo = Enum.ActuatorRelativeTo.World
	lv.VelocityConstraintMode = Enum.VelocityConstraintMode.Plane
	lv.PrimaryTangentAxis = Vector3.xAxis
	lv.SecondaryTangentAxis = Vector3.zAxis
	lv.PlaneVelocity = Vector2.new(dir.X * speed, dir.Z * speed)
	lv.MaxForce = actor.Root.AssemblyMass * C.MoveForcePerMass
	lv.Parent = actor.Root
	task.delay(duration, function()
		lv:Destroy()
		att:Destroy()
	end)
end

local function voice(actor: Actor, event: string, text: string)
	local cls = actor.Class
	if not cls then
		return
	end
	feedback("Voice", actor.Root.Position, 0, text, actor.Model, GameConfig.VoiceName(cls.Id, event))
end

local function swing(actor: Actor, anim: string, duration: number)
	feedback("Swing", actor.Root.Position, duration, anim, actor.Model, nil, nil, actor.Player)
end

---------------------------------------------------------------- acerto

local function kindIsHeavy(kind: string): boolean
	return kind ~= "Light"
end

local function postureGainFor(kind: string): number
	if kind == "Heavy" then
		return C.HeavyBlockPostureGain
	elseif kind == "Skill" then
		return C.SkillBlockPostureGain
	end
	return C.BlockPostureGain
end

local function addPosture(actor: Actor, amount: number): boolean
	actor.Posture += amount
	if actor.Posture >= actor.MaxPosture then
		actor.Posture = 0
		return true
	end
	return false
end

local function applyHit(attacker: Actor, victim: Actor, spec: HitSpec)
	local now = os.clock()
	if not victim.Alive or now < victim.DashInvulUntil or now < victim.SpawnInvulUntil then
		return
	end
	local vPos, aPos = victim.Root.Position, attacker.Root.Position
	local toAttacker = horizontalDir(vPos, aPos)
	local vLook = flatLook(victim)
	local frontal = toAttacker ~= nil and vLook:Dot(toAttacker) >= C.BlockFrontDot
	local awayDir = horizontalDir(aPos, vPos) or flatLook(attacker)
	local state = victim.Machine.CurrentState
	local vPlr, aPlr = victim.Player, attacker.Player

	-- Parry perfeito: janela curta logo depois de apertar bloquear.
	if state == "Parrying" and frontal then
		interrupt(attacker, "Stunned", C.ParryStunDuration)
		if addPosture(attacker, C.ParryAttackerPostureGain) then
			interrupt(attacker, "GuardBroken", C.GuardBreakDuration)
		end
		victim.Posture = math.max(0, victim.Posture - C.ParryPostureRecovery)
		victim.Machine:SetState("Blocking")
		if vPlr then
			feedback("ParrySuccess", vPos, 0, "PARRY PERFEITO!", victim.Model, nil, vPlr)
		end
		if aPlr then
			feedback("Parried", aPos, 0, "Parry sofrido!", attacker.Model, nil, aPlr)
		end
		if victim.Class then
			voice(victim, "Parry", victim.Class.ParryCallout)
		end
		return
	end

	local broke = false
	if isGuarding(victim) and frontal then
		broke = spec.BreaksGuard == true or addPosture(victim, postureGainFor(spec.Kind))
		if not broke then
			local kb = spec.Knockback * C.BlockedKnockbackMultiplier
			if kb > 0 then
				pushActor(victim, "Knockback", awayDir, kb, C.KnockbackDuration, 0)
			end
			if vPlr then
				feedback("Block", vPos, 0, "Bloqueado", victim.Model, nil, vPlr)
			end
			if aPlr then
				feedback("Blocked", vPos, 0, "Bloqueado", victim.Model, nil, aPlr)
			end
			return
		end
		victim.Posture = 0
		interrupt(victim, "GuardBroken", C.GuardBreakDuration)
		if vPlr then
			feedback("GuardBreak", vPos, 0, "GUARDA QUEBRADA!", victim.Model, nil, vPlr)
		end
		if attacker.Class then
			voice(attacker, "GuardBreak", attacker.Class.GuardBreakCallout)
		end
		state = "GuardBroken"
	end

	local dmg = spec.Damage
	if state == "GuardBroken" and not broke then
		dmg *= C.GuardBrokenDamageMultiplier
	end
	if broke then
		dmg *= C.GuardBreakHitDamageMultiplier
	end
	dmg = math.max(1, math.floor(dmg + 0.5))
	victim.Humanoid.Health = math.max(0, victim.Humanoid.Health - dmg)

	if spec.Knockback > 0 then
		local lift = if vPlr then C.KnockbackLift else 0
		pushActor(victim, "Knockback", awayDir, spec.Knockback, C.KnockbackDuration, lift)
	end

	local isBoss = victim.Enemy ~= nil and victim.Enemy.IsBoss == true
	local vs = victim.Machine.CurrentState
	if spec.Stagger > 0 and not isBoss and now >= victim.StaggerImmuneUntil and vs ~= "GuardBroken" and vs ~= "Stunned" and victim.Alive then
		victim.StaggerImmuneUntil = now + spec.Stagger + C.StaggerImmunity
		interrupt(victim, "Stunned", spec.Stagger)
	end

	if aPlr then
		victim.Contributors[aPlr] = now
		victim.LastAttacker = aPlr
		victim.LastAttackAt = now
		feedback(kindIsHeavy(spec.Kind) and "HitHeavy" or "HitLight", vPos, dmg, tostring(dmg), victim.Model, nil, aPlr)
	end
	if vPlr then
		feedback("TookHit", vPos, dmg, "-" .. tostring(dmg), victim.Model, nil, vPlr)
	end
end

-- Alvos dentro do raio (e do cone, se minDot > -1) a partir de `center`.
local function collectTargets(attacker: Actor, center: Vector3, dir: Vector3, radius: number, minDot: number): { Actor }
	local result: { Actor } = {}
	for _, other in actors do
		if other ~= attacker and other.Alive and canHit(attacker, other) then
			local off = other.Root.Position - center
			local planar = Vector3.new(off.X, 0, off.Z)
			local dist = planar.Magnitude
			if dist <= radius + other.HalfWidth and math.abs(off.Y) <= C.HitVerticalReach then
				if minDot <= -1 or dist < 1.5 or dir:Dot(planar.Unit) >= minDot then
					table.insert(result, other)
				end
			end
		end
	end
	return result
end

local function strike(attacker: Actor, center: Vector3, dir: Vector3, radius: number, minDot: number, spec: HitSpec, already: { [Actor]: boolean }?)
	for _, target in collectTargets(attacker, center, dir, radius, minDot) do
		if not (already and already[target]) then
			if already then
				already[target] = true
			end
			applyHit(attacker, target, spec)
		end
	end
end

---------------------------------------------------------------- morte e créditos

local function handleDeath(actor: Actor)
	if not actor.Alive then
		return
	end
	actor.Alive = false
	actor.Token += 1
	actor.Machine:Interrupt("Dead")
	feedback("Death", actor.Root.Position, 0, "", actor.Model)

	local now = os.clock()
	local killer: Player? = nil
	if actor.LastAttacker and now - actor.LastAttackAt <= C.KillCreditWindow then
		killer = actor.LastAttacker
	end
	local list: { Player } = {}
	for plr, t in actor.Contributors do
		if now - t <= C.KillCreditWindow and plr.Parent then
			table.insert(list, plr)
		end
	end
	local info: KillInfo = {
		Model = actor.Model,
		Victim = actor.Player,
		EnemyId = if actor.Enemy then actor.Enemy.Id else nil,
		Killer = killer,
		Contributors = list,
	}
	for _, listener in table.clone(killListeners) do
		task.spawn(listener, info)
	end
end

local function destroyActor(actor: Actor)
	if actors[actor.Model] ~= actor then
		return
	end
	actors[actor.Model] = nil
	if actor.Player and actorByPlayer[actor.Player] == actor then
		actorByPlayer[actor.Player] = nil
	end
	actor.Alive = false
	actor.Token += 1
	actor.Machine:Destroy()
end

local function createActor(model: Model, hum: Humanoid, root: BasePart, player: Player?, class: ClassConfig?, enemy: EnemyConfig?): Actor
	local maxStamina = if class then class.MaxStamina else 0
	local maxPosture = if class then class.MaxPosture elseif enemy then enemy.MaxPosture else 100
	local actor: Actor = {
		Model = model,
		Humanoid = hum,
		Root = root,
		HalfWidth = math.max(root.Size.X, root.Size.Z) * 0.5,
		Player = player,
		Class = class,
		Enemy = enemy,
		Machine = StateMachine.new(),
		BaseSpeed = if class then class.WalkSpeed elseif enemy then enemy.WalkSpeed else 16,
		Stamina = maxStamina,
		MaxStamina = maxStamina,
		Posture = 0,
		MaxPosture = maxPosture,
		LastStaminaUse = 0,
		ParryReadyAt = 0,
		DashInvulUntil = 0,
		SpawnInvulUntil = if player then os.clock() + C.SpawnInvulnerability else 0,
		StaggerImmuneUntil = 0,
		ComboStep = 0,
		ComboAt = 0,
		Token = 0,
		Cooldowns = {},
		Contributors = {},
		LastAttacker = nil,
		LastAttackAt = 0,
		Alive = hum.Health > 0,
		PushedStamina = -1,
		PushedPosture = -1,
	}
	actors[model] = actor
	if player then
		actorByPlayer[player] = actor
	end
	hum.WalkSpeed = actor.BaseSpeed
	model:SetAttribute("CombatState", "Idle")
	actor.Machine:OnChanged(function(new)
		model:SetAttribute("CombatState", new)
		hum.WalkSpeed = actor.BaseSpeed * (C.MoveSpeedMultiplier[new] or 1)
	end)
	hum.Died:Connect(function()
		handleDeath(actor)
	end)
	model.Destroying:Connect(function()
		destroyActor(actor)
	end)
	return actor
end

---------------------------------------------------------------- ações

local function lightAttack(actor: Actor, cls: ClassConfig, dir: Vector3)
	if not actor.Machine:CanAct(C.ActionTolerance) or not isReady(actor, "Light", C.LightAttackInterval) then
		return
	end
	if not spendStamina(actor, cls.LightStaminaCost) then
		return
	end
	local now = os.clock()
	actor.Cooldowns.Light = now
	if now - actor.ComboAt > C.ComboResetTime then
		actor.ComboStep = 0
	end
	local step = actor.ComboStep % C.ComboLength + 1
	actor.ComboStep = step
	actor.ComboAt = now
	local finisher = step == C.ComboLength
	local lock = C.LightAttackLock + (if finisher then C.FinisherExtraLock else 0)
	actor.Machine:SetState("Attacking", lock)
	actor.Token += 1
	local token = actor.Token
	swing(actor, "Light" .. tostring(step), lock)

	local spec: HitSpec = {
		Kind = if finisher then "Heavy" else "Light",
		Damage = math.floor(cls.LightDamage * (if finisher then C.ComboFinisherDamageMultiplier else 1)),
		Knockback = cls.KnockbackForce * (if finisher then C.ComboFinisherKnockbackMultiplier else C.LightKnockbackMultiplier),
		Stagger = if finisher then C.FinisherStagger else 0,
	}
	task.delay(C.LightHitDelay + (if finisher then C.FinisherHitDelayExtra else 0), function()
		if actor.Token == token and actor.Alive and actor.Machine.CurrentState == "Attacking" then
			strike(actor, actor.Root.Position, dir, C.LightHitboxRadius, 0.25, spec)
		end
	end)
end

local function heavyAttack(actor: Actor, cls: ClassConfig, dir: Vector3)
	if not actor.Machine:CanAct(C.ActionTolerance) or not isReady(actor, "Heavy", C.HeavyAttackInterval) then
		return
	end
	if not spendStamina(actor, cls.HeavyStaminaCost) then
		return
	end
	actor.Cooldowns.Heavy = os.clock()
	actor.Machine:SetState("Attacking", C.HeavyAttackLock)
	actor.Token += 1
	local token = actor.Token
	swing(actor, "Heavy", C.HeavyAttackLock)
	local spec: HitSpec = { Kind = "Heavy", Damage = cls.HeavyDamage, Knockback = cls.KnockbackForce, Stagger = C.HeavyStagger }
	task.delay(C.HeavyWindup, function()
		if actor.Token == token and actor.Alive and actor.Machine.CurrentState == "Attacking" then
			strike(actor, actor.Root.Position, dir, C.HeavyHitboxRadius, 0.2, spec)
		end
	end)
end

local function blockStart(actor: Actor, cls: ClassConfig)
	local m = actor.Machine
	if not m:CanBlock() or m.CurrentState ~= "Idle" then
		return
	end
	local now = os.clock()
	if now >= actor.ParryReadyAt then
		actor.ParryReadyAt = now + C.ParryCooldown
		m:SetState("Parrying")
		local entered = m.EnteredAt
		task.delay(cls.ParryWindow, function()
			if m.CurrentState == "Parrying" and m.EnteredAt == entered then
				m:SetState("Blocking")
			end
		end)
	else
		m:SetState("Blocking")
	end
end

local function blockEnd(actor: Actor)
	local s = actor.Machine.CurrentState
	if s == "Blocking" or s == "Parrying" then
		actor.Machine:SetState("Idle")
	end
end

local function dash(actor: Actor, cls: ClassConfig)
	if not actor.Machine:CanAct(C.ActionTolerance) or not isReady(actor, "Dash", cls.DashCooldown) then
		return
	end
	if not spendStamina(actor, cls.DashStaminaCost) then
		return
	end
	local now = os.clock()
	actor.Cooldowns.Dash = now
	actor.DashInvulUntil = now + C.DashInvulnerability
	actor.Machine:SetState("Dashing", C.DashLock)
	actor.Token += 1
end

local function rayParams(): RaycastParams
	local list: { Instance } = {}
	for model in actors do
		table.insert(list, model)
	end
	local p = RaycastParams.new()
	p.FilterType = Enum.RaycastFilterType.Exclude
	p.FilterDescendantsInstances = list
	return p
end

local function isGrounded(actor: Actor): boolean
	local hit = Workspace:Raycast(actor.Root.Position, Vector3.new(0, -4, 0), rayParams())
	return hit ~= nil and actor.Root.AssemblyLinearVelocity.Y <= 3
end

-- Varre um círculo ao longo de um trecho reto durante `duration`, acertando cada alvo uma vez.
local function sweepAlong(actor: Actor, token: number, origin: Vector3, dir: Vector3, dist: number, duration: number, radius: number, spec: HitSpec)
	task.spawn(function()
		local t0 = os.clock()
		local already: { [Actor]: boolean } = {}
		repeat
			task.wait(0.05)
			if actor.Token ~= token or not actor.Alive then
				return
			end
			local t = math.min(1, (os.clock() - t0) / duration)
			strike(actor, origin + dir * (dist * t), dir, radius, -1, spec, already)
		until os.clock() - t0 >= duration
	end)
end

local function clampDistance(actor: Actor, dir: Vector3, dist: number): number
	local hit = Workspace:Raycast(actor.Root.Position, dir * dist, rayParams())
	if hit then
		return math.max(0, hit.Distance - 2)
	end
	return dist
end

local function skill(actor: Actor, cls: ClassConfig, dir: Vector3)
	if not actor.Machine:CanAct(C.ActionTolerance) or not isReady(actor, "Skill", cls.SkillCooldown) then
		return
	end
	local now = os.clock()
	actor.Cooldowns.Skill = now
	local lock = GameConfig.SkillLocks[cls.Id] or C.SkillLock
	actor.Machine:SetState("Attacking", lock)
	actor.Token += 1
	local token = actor.Token
	swing(actor, "Skill", lock)
	voice(actor, "Skill", cls.SkillCallout)
	feedback("Skill", actor.Root.Position, 0, cls.SkillName, actor.Model, nil, actor.Player)

	local origin = actor.Root.Position
	local spec: HitSpec = { Kind = "Skill", Damage = cls.SkillDamage, Knockback = cls.KnockbackForce, Stagger = C.SkillStagger }

	if cls.Id == "Knight" then
		local S = GameConfig.Skills.Knight
		spec.Knockback *= S.KnockbackMultiplier
		spec.BreaksGuard = S.BreaksGuard
		task.delay(S.Windup, function()
			if actor.Token == token and actor.Alive then
				strike(actor, actor.Root.Position, dir, S.Radius, S.MinDot, spec)
			end
		end)
	elseif cls.Id == "Berserker" then
		local S = GameConfig.Skills.Berserker
		spec.Knockback *= S.KnockbackMultiplier
		pushActor(actor, "Leap", dir, S.LeapForward, 2 * S.LeapUp / Workspace.Gravity, S.LeapUp)
		task.spawn(function()
			local t0 = os.clock()
			task.wait(S.MinAirTime)
			while actor.Token == token and actor.Alive and os.clock() - t0 < S.MaxAirTime and not isGrounded(actor) do
				task.wait(0.05)
			end
			if actor.Token ~= token or not actor.Alive then
				return
			end
			local pos = actor.Root.Position
			feedback("Shockwave", pos, S.SlamRadius, "", actor.Model)
			strike(actor, pos, dir, S.SlamRadius, -1, spec)
		end)
	elseif cls.Id == "Assassin" then
		local S = GameConfig.Skills.Assassin
		spec.Knockback *= S.KnockbackMultiplier
		local dist = clampDistance(actor, dir, S.BlinkDistance)
		actor.DashInvulUntil = now + S.BlinkTime + 0.05
		pushActor(actor, "Blink", dir, dist / S.BlinkTime, S.BlinkTime, 0)
		sweepAlong(actor, token, origin, dir, dist, S.BlinkTime, S.SweepRadius, spec)
	elseif cls.Id == "Barbarian" then
		local S = GameConfig.Skills.Barbarian
		spec.Knockback *= S.KnockbackMultiplier
		local dist = clampDistance(actor, dir, S.ChargeSpeed * S.ChargeTime)
		local time = if dist > 0 then dist / S.ChargeSpeed else 0.05
		actor.StaggerImmuneUntil = now + time + 0.1
		pushActor(actor, "Charge", dir, S.ChargeSpeed, time, 0)
		sweepAlong(actor, token, origin, dir, dist, time, S.SweepRadius, spec)
	end
end

---------------------------------------------------------------- entrada

function CombatService.HandleAction(player: Player, actionName: unknown, payload: unknown)
	if type(actionName) ~= "string" then
		return
	end
	local now = os.clock()
	local b = rateBuckets[player]
	if not b then
		b = { tokens = C.ActionRateLimit, last = now }
		rateBuckets[player] = b
	end
	b.tokens = math.min(C.ActionRateLimit, b.tokens + (now - b.last) * C.ActionRateLimit)
	b.last = now
	if b.tokens < 1 then
		return
	end
	b.tokens -= 1

	local actor = actorByPlayer[player]
	local cls = actor and actor.Class
	if not actor or not cls or not actor.Alive or actor.Humanoid.Health <= 0 then
		return
	end
	local dir = sanitizeDirection(payload) or flatLook(actor)

	if actionName == "LightAttack" then
		lightAttack(actor, cls, dir)
	elseif actionName == "HeavyAttack" then
		heavyAttack(actor, cls, dir)
	elseif actionName == "BlockStart" then
		blockStart(actor, cls)
	elseif actionName == "BlockEnd" then
		blockEnd(actor)
	elseif actionName == "Dash" then
		dash(actor, cls)
	elseif actionName == "Skill" then
		skill(actor, cls, dir)
	end
end

---------------------------------------------------------------- inimigos (Fase 3)

function CombatService.RegisterEnemy(model: Model, cfg: EnemyConfig): boolean
	local hum = model:FindFirstChildOfClass("Humanoid")
	local root = model:FindFirstChild("HumanoidRootPart")
	if not hum or not root or not root:IsA("BasePart") then
		return false
	end
	if actors[model] then
		return true
	end
	pcall(function()
		root:SetNetworkOwner(nil)
	end)
	createActor(model, hum, root, nil, nil, cfg)
	return true
end

function CombatService.EnemyAttack(model: Model, opts: EnemyAttackOptions): boolean
	local actor = actors[model]
	if not actor or not actor.Alive or not actor.Enemy or not actor.Machine:CanAct() then
		return false
	end
	if opts.AimAt then
		local d = horizontalDir(actor.Root.Position, opts.AimAt)
		if d then
			actor.Root.CFrame = CFrame.lookAt(actor.Root.Position, actor.Root.Position + d)
		end
	end
	local windup = opts.Windup or 0.35
	local total = windup + (opts.Recovery or 0.4)
	actor.Machine:SetState("Attacking", total)
	actor.Token += 1
	local token = actor.Token
	swing(actor, "Enemy", total)
	local kind = if opts.Heavy then "Heavy" else "Light"
	local spec: HitSpec = {
		Kind = kind,
		Damage = opts.Damage,
		Knockback = opts.Knockback or (if opts.Heavy then C.EnemyHeavyKnockback else C.EnemyLightKnockback),
		Stagger = 0,
	}
	task.delay(windup, function()
		if actor.Token == token and actor.Alive and actor.Machine.CurrentState == "Attacking" then
			local radius = opts.Radius or actor.Enemy.AttackRange + 1
			if opts.Shockwave then
				-- O anel do cliente é desenhado 2,8 studs abaixo do ponto enviado (altura de um avatar):
				-- enviamos o chão + 3 para ele nascer rente ao piso, qualquer que seja o tamanho do inimigo.
				local pos = actor.Root.Position
				local ground = Workspace:Raycast(pos, Vector3.new(0, -60, 0), rayParams())
				local ringPos = if ground then Vector3.new(pos.X, ground.Position.Y + 3, pos.Z) else pos
				feedback("Shockwave", ringPos, radius, "", actor.Model)
			end
			strike(actor, actor.Root.Position, flatLook(actor), radius, opts.MinDot or 0.2, spec)
		end
	end)
	return true
end

function CombatService.IsActionable(model: Model): boolean
	local actor = actors[model]
	return actor ~= nil and actor.Alive and actor.Machine:CanAct()
end

function CombatService.GetState(model: Model): string?
	local actor = actors[model]
	return if actor then actor.Machine.CurrentState else nil
end

-- Segundos desde que OUTRO JOGADOR acertou `player` (math.huge se nunca, ou se não há personagem).
-- O PvP usa isto para impedir que quem está apanhando fuja para o Lobby.
function CombatService.SecondsSinceHitByPlayer(player: Player): number
	local actor = actorByPlayer[player]
	if not actor or not actor.LastAttacker then
		return math.huge
	end
	return os.clock() - actor.LastAttackAt
end

function CombatService.OnKilled(listener: (KillInfo) -> ()): () -> ()
	table.insert(killListeners, listener)
	return function()
		local i = table.find(killListeners, listener)
		if i then
			table.remove(killListeners, i)
		end
	end
end

---------------------------------------------------------------- jogadores e laço principal

local function applyClass(actor: Actor, player: Player)
	local cls = GameConfig.GetClass(player:GetAttribute("SelectedClass"))
	actor.Class = cls
	actor.BaseSpeed = cls.WalkSpeed
	actor.MaxStamina = cls.MaxStamina
	actor.MaxPosture = cls.MaxPosture
	actor.Stamina = cls.MaxStamina
	actor.Posture = 0
	actor.Humanoid.MaxHealth = cls.MaxHealth
	actor.Humanoid.Health = cls.MaxHealth
	actor.Humanoid.WalkSpeed = cls.WalkSpeed
end

local function onCharacter(player: Player, character: Model)
	local old = actorByPlayer[player]
	if old then
		destroyActor(old)
	end
	local hum = character:WaitForChild("Humanoid", 10)
	local root = character:WaitForChild("HumanoidRootPart", 10)
	if not hum or not hum:IsA("Humanoid") or not root or not root:IsA("BasePart") then
		return
	end
	local cls = GameConfig.GetClass(player:GetAttribute("SelectedClass"))
	local actor = createActor(character, hum, root, player, cls, nil)
	applyClass(actor, player)
end

local function pushStats(actor: Actor)
	local plr = actor.Player
	if not plr then
		return
	end
	local s, p = math.floor(actor.Stamina), math.floor(actor.Posture)
	if s ~= actor.PushedStamina then
		actor.PushedStamina = s
		plr:SetAttribute("Stamina", s)
		plr:SetAttribute("MaxStamina", math.floor(actor.MaxStamina))
	end
	if p ~= actor.PushedPosture then
		actor.PushedPosture = p
		plr:SetAttribute("Posture", p)
		plr:SetAttribute("MaxPosture", math.floor(actor.MaxPosture))
	end
end

function CombatService.Start()
	if started then
		return
	end
	started = true
	actionRemote = getRemote("CombatAction")
	feedbackRemote = getRemote("CombatFeedback")
	moveRemote = getRemote("CombatMove")

	local function watch(player: Player)
		player:GetAttributeChangedSignal("SelectedClass"):Connect(function()
			local actor = actorByPlayer[player]
			if actor then
				applyClass(actor, player)
			end
		end)
		player.CharacterAdded:Connect(function(char)
			onCharacter(player, char)
		end)
		if player.Character then
			task.spawn(onCharacter, player, player.Character)
		end
	end
	Players.PlayerAdded:Connect(watch)
	for _, plr in Players:GetPlayers() do
		watch(plr)
	end
	Players.PlayerRemoving:Connect(function(player)
		local actor = actorByPlayer[player]
		if actor then
			destroyActor(actor)
		end
		rateBuckets[player] = nil
	end)

	local acc = 0
	RunService.Heartbeat:Connect(function(dt)
		local now = os.clock()
		acc += dt
		local push = acc >= C.StatsPushInterval
		if push then
			acc = 0
		end
		for _, actor in actors do
			if actor.Alive then
				if actor.Player and now - actor.LastStaminaUse >= C.StaminaRegenDelay then
					actor.Stamina = math.min(actor.MaxStamina, actor.Stamina + C.StaminaRegenPerSecond * dt)
				end
				if actor.Posture > 0 and not isGuarding(actor) then
					actor.Posture = math.max(0, actor.Posture - C.PostureDecayPerSecond * dt)
				end
				if push then
					pushStats(actor)
				end
			end
		end
	end)
end

return CombatService
