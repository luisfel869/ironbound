--!strict
--[[
	IRONBOUND · EnemyAI (ModuleScript)
	ServerScriptService.World.EnemyAI

	Cérebro de todos os inimigos do PvE numa única rodada (a cada GameConfig.EnemyAI.TickInterval):
	nenhum Script por inimigo. Cada rodada:

	1. Alvos: jogadores vivos em modo "PvE" dentro da arena. Cada inimigo persegue o mais próximo e
	   só troca de alvo se o novo estiver bem mais perto (RetargetBias), para não ficar indeciso.
	2. Fichas de ataque: no máximo MaxAttackersPerTarget inimigos atacam o mesmo jogador ao mesmo
	   tempo (os mais próximos). O resto espera a AttackRange + HoldDistanceBonus, de frente para o
	   alvo. O chefe sempre ataca e não gasta ficha.
	3. Movimento: anda em direção ao alvo misturando um empurrão de separação (inimigos não viram uma
	   pilha). Um raio na altura do joelho detecta obstáculo no caminho; só então o PathfindingService
	   entra (poucos cálculos por rodada, em threads próprias) e o inimigo segue os waypoints.
	   Parado no mesmo lugar tentando andar: pula e recalcula o caminho.
	4. Ataque: sorteia um golpe de GameConfig.EnemyAttacks pelo Weight e entrega ao
	   CombatService.EnemyAttack, que cuida do aviso (windup), do dano, do parry e do bloqueio.
	5. Chefe: abaixo de BossEnrageHealth da vida liga o atributo Enraged no modelo (a EnemyFactory
	   acende o visual), bate mais forte e mais rápido.

	O dano de cada inimigo vem do atributo ScaledDamage do modelo (já escalado pela onda).

	API: Start, Add, Remove, GetAgentCount, GetInfo
]]

local PathfindingService = game:GetService("PathfindingService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local ServerScriptService = game:GetService("ServerScriptService")
local Workspace = game:GetService("Workspace")

local GameConfig = require(ReplicatedStorage:WaitForChild("Modules"):WaitForChild("GameConfig"))
local CombatService = require(ServerScriptService:WaitForChild("Combat"):WaitForChild("CombatService"))
local EnemyFactory = require(script.Parent:WaitForChild("EnemyFactory"))

type EnemyConfig = GameConfig.EnemyConfig
type EnemyAttackProfile = GameConfig.EnemyAttackProfile

local AI = GameConfig.EnemyAI

local STEP_LENGTH = 8 -- até onde o MoveTo aponta enquanto anda em linha reta
local KNEE_OFFSET = 1.6 -- (× escala) abaixo do centro do corpo, de onde sai o raio de obstáculo
local ARENA_MARGIN = 8 -- folga além da borda do piso em que um jogador ainda conta como alvo
local MIN_SEPARATION_PUSH = 0.35 -- empurrão mínimo para o inimigo parado se afastar dos vizinhos
local PATH_EXPIRE = 6 -- um caminho velho demais é descartado
local PATH_GOAL_DRIFT = 14 -- alvo andou tanto desde o cálculo: caminho descartado
local FORCE_PATH_TIME = 3 -- depois de travar, procura caminho por tanto tempo mesmo sem ver obstáculo
local OBSTACLE_MIN_DISTANCE = 5 -- mais perto que isto não vale procurar obstáculo
local FACE_DOT = 0.96 -- abaixo disso (≈ 16°) o inimigo parado gira para o alvo
local FIRST_ATTACK_MIN = 0.5 -- depois de nascer, o primeiro golpe demora de FIRST_ATTACK_MIN
local FIRST_ATTACK_SPREAD = 0.6 -- até FIRST_ATTACK_MIN + FIRST_ATTACK_SPREAD segundos
local WARN_INTERVAL = 5 -- erro repetido da rodada só aparece de tantos em tantos segundos

-- Golpe usado quando um inimigo não tem entrada em GameConfig.EnemyAttacks.
local FALLBACK_PROFILE: EnemyAttackProfile = {
	Name = "Golpe",
	Weight = 1,
	DamageMultiplier = 1,
	Windup = 0.45,
	Recovery = 0.5,
	RadiusBonus = 1,
	MinDot = 0.2,
}

---------------------------------------------------------------- tipos

type TargetInfo = {
	Player: Player,
	Root: BasePart,
	Position: Vector3,
}

type Agent = {
	Model: Model,
	Root: BasePart,
	Humanoid: Humanoid,
	Config: EnemyConfig,
	Profiles: { EnemyAttackProfile },
	TotalWeight: number,
	Scale: number,
	Radius: number, -- raio usado nos caminhos
	IsBoss: boolean,
	BaseDamage: number,
	Removed: boolean,
	Enraged: boolean,
	Target: Player?,
	NextRetarget: number,
	NextAttack: number,
	-- caminho
	NextPath: number,
	PathPending: boolean,
	Path: { PathWaypoint }?,
	PathIndex: number,
	PathGoal: Vector3,
	PathAt: number,
	ForcePathUntil: number,
	-- travamento
	StuckPos: Vector3,
	StuckAt: number,
	-- rascunho da rodada
	Position: Vector3,
	Dist: number,
	Attacker: boolean,
	Connections: { RBXScriptConnection },
}

local EnemyAI = {}

---------------------------------------------------------------- estado

local enemiesFolder = EnemyFactory.GetFolder()

local agents: { [Model]: Agent } = {}
local agentList: { Agent } = {}

local targetPool: { TargetInfo } = {}
local targetCount = 0
local targetByPlayer: { [Player]: TargetInfo } = {}

local filterList: { Instance } = {}
local rayParams = RaycastParams.new()
rayParams.FilterType = Enum.RaycastFilterType.Exclude
rayParams.RespectCanCollide = true -- marcadores de spawn, tochas e entulho sem colisão não contam

local arenaCenter = GameConfig.ArenaPositions.PvESpawn
local arenaHalf = GameConfig.Arenas.PvE.Size * 0.5 + ARENA_MARGIN

local pathBudget = 0
local started = false
local lastWarnAt = -math.huge

---------------------------------------------------------------- utilidades

local function inArena(p: Vector3): boolean
	return math.abs(p.X - arenaCenter.X) <= arenaHalf and math.abs(p.Z - arenaCenter.Z) <= arenaHalf
end

local function flatDistance(a: Vector3, b: Vector3): number
	local dx = a.X - b.X
	local dz = a.Z - b.Z
	return math.sqrt(dx * dx + dz * dz)
end

local function removeAgent(a: Agent)
	if a.Removed then
		return
	end
	a.Removed = true
	a.Path = nil
	if agents[a.Model] == a then
		agents[a.Model] = nil
	end
	for _, connection in a.Connections do
		connection:Disconnect()
	end
	table.clear(a.Connections)
end

-- Jogadores que os inimigos podem caçar nesta rodada, e a lista de exclusão dos raios (inimigos
-- e personagens nunca contam como obstáculo).
local function collectTargets()
	table.clear(targetByPlayer)
	table.clear(filterList)
	table.insert(filterList, enemiesFolder)
	targetCount = 0

	for _, plr in Players:GetPlayers() do
		local char = plr.Character
		if char then
			table.insert(filterList, char)
			if plr:GetAttribute("SelectedMode") == "PvE" then
				local hum = char:FindFirstChildOfClass("Humanoid")
				local root = char:FindFirstChild("HumanoidRootPart")
				if hum and hum.Health > 0 and root and root:IsA("BasePart") then
					local p = root.Position
					if inArena(p) then
						targetCount += 1
						local info = targetPool[targetCount]
						if info then
							info.Player = plr
							info.Root = root
							info.Position = p
						else
							info = { Player = plr, Root = root, Position = p }
							targetPool[targetCount] = info
						end
						targetByPlayer[plr] = info
					end
				end
			end
		end
	end

	for i = #targetPool, targetCount + 1, -1 do
		targetPool[i] = nil
	end
	rayParams.FilterDescendantsInstances = filterList
end

local function retarget(a: Agent, now: number)
	local current = if a.Target then targetByPlayer[a.Target] else nil
	if current and now < a.NextRetarget then
		return
	end
	a.NextRetarget = now + AI.RetargetInterval

	local pos = a.Position
	local best: TargetInfo? = nil
	local bestDist = math.huge
	for t = 1, targetCount do
		local info = targetPool[t]
		local d = flatDistance(info.Position, pos)
		if d < bestDist then
			best = info
			bestDist = d
		end
	end

	if not best then
		a.Target = nil
	elseif not current then
		a.Target = best.Player
	elseif best.Player ~= a.Target and bestDist < flatDistance(current.Position, pos) * AI.RetargetBias then
		a.Target = best.Player
	end
end

-- O inimigo ataca se menos de MaxAttackersPerTarget colegas (não-chefes, mesmo alvo) estão mais
-- perto do alvo do que ele. Empate: quem está antes na lista.
local function hasAttackSlot(a: Agent, index: number, count: number): boolean
	if a.IsBoss then
		return true
	end
	local ahead = 0
	for j = 1, count do
		local b = agentList[j]
		if b ~= a and not b.Removed and not b.IsBoss and b.Target == a.Target then
			if b.Dist < a.Dist or (b.Dist == a.Dist and j < index) then
				ahead += 1
				if ahead >= AI.MaxAttackersPerTarget then
					return false
				end
			end
		end
	end
	return true
end

-- Empurrão (no plano) para longe dos vizinhos próximos. Inimigos grandes pedem mais espaço.
local function separationVector(a: Agent, count: number): Vector3
	local pos = a.Position
	local sx, sz = 0, 0
	for j = 1, count do
		local b = agentList[j]
		if b ~= a and not b.Removed then
			local bp = b.Position
			local dx = pos.X - bp.X
			local dz = pos.Z - bp.Z
			local limit = AI.SeparationRadius * 0.5 * (a.Scale + b.Scale)
			local d2 = dx * dx + dz * dz
			if d2 < limit * limit and d2 > 0.0001 then
				local d = math.sqrt(d2)
				local push = (limit - d) / limit
				sx += dx / d * push
				sz += dz / d * push
			end
		end
	end
	return Vector3.new(sx, 0, sz)
end

-- Parado, o inimigo vira para o alvo aos poucos (andando, o próprio Humanoid já vira).
local function faceToward(a: Agent, dir: Vector3)
	local cf = a.Root.CFrame
	local look = cf.LookVector
	local len = math.sqrt(look.X * look.X + look.Z * look.Z)
	if len < 0.01 then
		return
	end
	if (look.X * dir.X + look.Z * dir.Z) / len >= FACE_DOT then
		return
	end
	local pos = cf.Position
	a.Root.CFrame = cf:Lerp(CFrame.lookAt(pos, pos + dir), 0.5)
end

local function pickProfile(a: Agent): EnemyAttackProfile
	local list = a.Profiles
	if #list == 1 then
		return list[1]
	end
	local roll = math.random() * a.TotalWeight
	for _, profile in list do
		roll -= math.max(0, profile.Weight)
		if roll <= 0 then
			return profile
		end
	end
	return list[#list]
end

---------------------------------------------------------------- caminhos

-- Calcula o caminho numa thread própria (ComputeAsync yielda). O resultado entra no agente só se
-- ele ainda existir.
local function requestPath(a: Agent, now: number, from: Vector3, to: Vector3)
	a.PathPending = true
	a.NextPath = now + AI.PathInterval

	-- O Pathfinding trabalha com a posição dos pés.
	local start = Vector3.new(from.X, from.Y - 3 * a.Scale + 0.5, from.Z)
	local goal = Vector3.new(to.X, to.Y - 2.5, to.Z)
	local radius = math.clamp(a.Radius, 1.5, 4)
	local height = 5 * a.Scale

	task.spawn(function()
		local path = PathfindingService:CreatePath({
			AgentRadius = radius,
			AgentHeight = height,
			AgentCanJump = true,
			AgentCanClimb = false,
			WaypointSpacing = 5,
		})
		local ok = pcall(function()
			path:ComputeAsync(start, goal)
		end)
		a.PathPending = false
		if a.Removed or not ok or path.Status ~= Enum.PathStatus.Success then
			return
		end
		local waypoints = path:GetWaypoints()
		if #waypoints >= 2 then
			a.Path = waypoints
			a.PathIndex = 2 -- o primeiro é a posição atual
			a.PathGoal = to
			a.PathAt = os.clock()
		end
	end)
end

-- Anda um passo em direção ao alvo: segue o caminho se há obstáculo no meio, senão vai reto.
local function steer(a: Agent, now: number, info: TargetInfo, dir: Vector3, dist: number, sep: Vector3)
	local hum = a.Humanoid
	local pos = a.Position

	-- 1) Há obstáculo entre o inimigo e o alvo?
	local blocked = now < a.ForcePathUntil
	if not blocked and dist > OBSTACLE_MIN_DISTANCE then
		local origin = pos - Vector3.new(0, KNEE_OFFSET * a.Scale, 0)
		local reach = math.min(dist, 9 + 4 * a.Scale)
		blocked = Workspace:Raycast(origin, dir * reach, rayParams) ~= nil
	end

	-- 2) Com obstáculo: mantém ou pede um caminho. Sem obstáculo: caminho esquecido.
	if blocked then
		if a.Path and (now - a.PathAt > PATH_EXPIRE or (info.Position - a.PathGoal).Magnitude > PATH_GOAL_DRIFT) then
			a.Path = nil
		end
		if not a.Path and not a.PathPending and now >= a.NextPath and pathBudget > 0 then
			pathBudget -= 1
			requestPath(a, now, pos, info.Position)
		end
	else
		a.Path = nil
	end

	-- 3) Segue o caminho, se houver.
	local path = a.Path
	if path then
		local reach = AI.WaypointReach * math.max(1, a.Scale)
		local index = a.PathIndex
		local waypoint: PathWaypoint? = path[index]
		while waypoint do
			local dx = waypoint.Position.X - pos.X
			local dz = waypoint.Position.Z - pos.Z
			if dx * dx + dz * dz > reach * reach then
				break
			end
			index += 1
			waypoint = path[index]
		end
		a.PathIndex = index
		if waypoint then
			if waypoint.Action == Enum.PathWaypointAction.Jump then
				hum.Jump = true
			end
			hum:MoveTo(waypoint.Position)
			return
		end
		a.Path = nil -- chegou ao fim
	end

	-- 4) Em linha reta, com o empurrão de separação.
	local moveDir = dir
	if sep.X ~= 0 or sep.Z ~= 0 then
		local mixed = dir + sep * AI.SeparationWeight
		if mixed.Magnitude > 0.01 then
			moveDir = mixed.Unit
		end
	end
	hum:MoveTo(pos + moveDir * STEP_LENGTH)
end

-- Quer andar mas não sai do lugar: pula e procura caminho.
local function trackStuck(a: Agent, now: number)
	local pos = a.Position
	if (pos - a.StuckPos).Magnitude > AI.StuckDistance then
		a.StuckPos = pos
		a.StuckAt = now
	elseif now - a.StuckAt > AI.StuckTime then
		a.StuckAt = now
		a.Humanoid.Jump = true
		a.ForcePathUntil = now + FORCE_PATH_TIME
		a.NextPath = 0
		a.Path = nil
	end
end

local function standStill(a: Agent, now: number)
	a.Humanoid:MoveTo(a.Position)
	a.StuckPos = a.Position
	a.StuckAt = now
end

---------------------------------------------------------------- ataque

local function tryAttack(a: Agent, now: number, info: TargetInfo): boolean
	local cfg = a.Config
	local profile = pickProfile(a)

	local damage = a.BaseDamage * profile.DamageMultiplier
	if a.Enraged then
		damage *= AI.BossEnrageDamage
	end

	local swung = CombatService.EnemyAttack(a.Model, {
		Damage = math.max(1, math.floor(damage + 0.5)),
		Windup = profile.Windup,
		Recovery = profile.Recovery,
		Radius = cfg.AttackRange + profile.RadiusBonus,
		MinDot = profile.MinDot,
		Knockback = profile.Knockback,
		Heavy = profile.Heavy,
		AimAt = info.Position,
		Shockwave = profile.Shockwave,
	})
	if not swung then
		return false
	end

	local cooldown = cfg.AttackCooldown
	if a.Enraged then
		cooldown *= AI.BossEnrageCooldown
	end
	a.NextAttack = now + math.max(cooldown, profile.Windup + profile.Recovery) + math.random() * AI.AttackJitter
	return true
end

---------------------------------------------------------------- rodada

local function step(now: number)
	-- Tira da lista quem saiu (a remoção só marca; a lista é compactada aqui).
	local total = #agentList
	local count = 0
	for i = 1, total do
		local a = agentList[i]
		if not a.Removed then
			count += 1
			agentList[count] = a
		end
	end
	for i = total, count + 1, -1 do
		agentList[i] = nil
	end
	if count == 0 then
		return
	end

	collectTargets()
	pathBudget = AI.PathMaxPerTick

	-- Passo 1: validade, queda, fúria do chefe, alvo e distância.
	for i = 1, count do
		local a = agentList[i]
		local hum = a.Humanoid
		if hum.Health <= 0 or not a.Model.Parent or not a.Root.Parent then
			removeAgent(a)
			continue
		end

		local pos = a.Root.Position
		a.Position = pos
		if pos.Y < AI.FallY then
			removeAgent(a)
			hum.Health = 0
			continue
		end

		if a.IsBoss and not a.Enraged and hum.Health < hum.MaxHealth * AI.BossEnrageHealth then
			a.Enraged = true
			a.Model:SetAttribute("Enraged", true)
		end

		retarget(a, now)
		local info = if a.Target then targetByPlayer[a.Target] else nil
		a.Dist = if info then flatDistance(info.Position, pos) else math.huge
	end

	-- Passo 2: ficha de ataque, movimento e golpe.
	for i = 1, count do
		local a = agentList[i]
		if a.Removed then
			continue
		end

		local info = if a.Target then targetByPlayer[a.Target] else nil
		if not info or not CombatService.IsActionable(a.Model) then
			-- sem alvo, atacando, atordoado ou com a guarda quebrada: fica onde está
			a.Attacker = false
			standStill(a, now)
			continue
		end

		local cfg = a.Config
		local pos = a.Position
		local dist = a.Dist
		local attacker = hasAttackSlot(a, i, count)
		a.Attacker = attacker

		local dir = Vector3.new(0, 0, -1)
		if dist > 0.01 then
			dir = Vector3.new((info.Position.X - pos.X) / dist, 0, (info.Position.Z - pos.Z) / dist)
		end

		if attacker and dist <= cfg.AttackRange and now >= a.NextAttack then
			if tryAttack(a, now, info) then
				standStill(a, now)
				continue
			end
		end

		local stopDistance = if attacker then cfg.AttackRange * AI.ApproachFactor else cfg.AttackRange + AI.HoldDistanceBonus
		local sep = separationVector(a, count)

		if dist > stopDistance then
			steer(a, now, info, dir, dist, sep)
			trackStuck(a, now)
		else
			-- na posição: encara o alvo e só se mexe para abrir espaço entre os vizinhos
			faceToward(a, dir)
			if sep.Magnitude > MIN_SEPARATION_PUSH then
				a.Humanoid:MoveTo(pos + sep.Unit * 3)
				a.StuckPos = pos
				a.StuckAt = now
			else
				standStill(a, now)
			end
		end
	end
end

---------------------------------------------------------------- API

-- Passa a controlar um inimigo criado pela EnemyFactory (e já registrado no CombatService).
function EnemyAI.Add(model: Model): boolean
	if agents[model] then
		return true
	end
	local hum = model:FindFirstChildOfClass("Humanoid")
	local root = model:FindFirstChild("HumanoidRootPart")
	local enemyId = model:GetAttribute("EnemyId")
	if not hum or not root or not root:IsA("BasePart") or type(enemyId) ~= "string" then
		return false
	end
	local cfg = GameConfig.Enemies[enemyId]
	if not cfg then
		return false
	end

	local profiles = GameConfig.EnemyAttacks[enemyId]
	if not profiles or #profiles == 0 then
		profiles = { FALLBACK_PROFILE }
	end
	local totalWeight = 0
	for _, profile in profiles do
		totalWeight += math.max(0, profile.Weight)
	end

	local scaleAttr = model:GetAttribute("Scale")
	local scale = if type(scaleAttr) == "number" and scaleAttr > 0 then scaleAttr else (cfg.Scale or 1)
	local damageAttr = model:GetAttribute("ScaledDamage")
	local now = os.clock()
	local pos = root.Position

	local agent: Agent = {
		Model = model,
		Root = root,
		Humanoid = hum,
		Config = cfg,
		Profiles = profiles,
		TotalWeight = totalWeight,
		Scale = scale,
		Radius = 1.2 * scale,
		IsBoss = cfg.IsBoss == true,
		BaseDamage = if type(damageAttr) == "number" then damageAttr else cfg.Damage,
		Removed = false,
		Enraged = false,
		Target = nil,
		NextRetarget = 0,
		NextAttack = now + FIRST_ATTACK_MIN + math.random() * FIRST_ATTACK_SPREAD,
		NextPath = 0,
		PathPending = false,
		Path = nil,
		PathIndex = 2,
		PathGoal = pos,
		PathAt = now,
		ForcePathUntil = 0,
		StuckPos = pos,
		StuckAt = now,
		Position = pos,
		Dist = math.huge,
		Attacker = false,
		Connections = {},
	}

	table.insert(agent.Connections, hum.Died:Connect(function()
		removeAgent(agent)
	end))
	table.insert(agent.Connections, model.Destroying:Connect(function()
		removeAgent(agent)
	end))

	agents[model] = agent
	table.insert(agentList, agent)
	return true
end

function EnemyAI.Remove(model: Model)
	local agent = agents[model]
	if agent then
		removeAgent(agent)
	end
end

function EnemyAI.GetAgentCount(): number
	local n = 0
	for _, agent in agentList do
		if not agent.Removed then
			n += 1
		end
	end
	return n
end

-- Diagnóstico para QA: o que a IA decidiu para este inimigo na última rodada.
function EnemyAI.GetInfo(model: Model): { Target: string?, Distance: number, Attacker: boolean, HasPath: boolean, Enraged: boolean }?
	local agent = agents[model]
	if not agent then
		return nil
	end
	return {
		Target = if agent.Target then agent.Target.Name else nil,
		Distance = agent.Dist,
		Attacker = agent.Attacker,
		HasPath = agent.Path ~= nil,
		Enraged = agent.Enraged,
	}
end

-- Liga a rodada da IA (idempotente).
function EnemyAI.Start()
	if started then
		return
	end
	started = true

	local accumulated = 0
	RunService.Heartbeat:Connect(function(dt: number)
		accumulated += dt
		if accumulated < AI.TickInterval then
			return
		end
		accumulated = 0

		debug.profilebegin("IronboundEnemyAI")
		local ok, err = pcall(step, os.clock())
		debug.profileend()
		if not ok and os.clock() - lastWarnAt >= WARN_INTERVAL then
			lastWarnAt = os.clock()
			warn(`[EnemyAI] erro na rodada: {err}`)
		end
	end)
end

return EnemyAI
