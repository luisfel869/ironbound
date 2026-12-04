--!strict
--[[
	IRONBOUND · WaveManager (Script)
	ServerScriptService.World.WaveManager

	Ondas infinitas do PvE. Um único laço (4 vezes por segundo) conduz três fases:

	  Idle       ninguém vivo no PvE: nada acontece. Entrou o primeiro jogador → Countdown da onda 1.
	  Countdown  contagem regressiva até a onda (StartDelay na primeira, NextWaveDelay nas outras).
	  Fighting   os inimigos nascem escalonados (SpawnInterval) nos pontos marcados com a tag
	             GameConfig.Tags.EnemySpawn; o chefe nasce em ArenaPvE.BossSpawn a cada
	             BossEveryNWaves ondas. Limpou a onda → prêmio de conclusão e nova Countdown.

	Sem nenhum jogador vivo no PvE por Waves.ResetGrace segundos, a partida reinicia na onda 1
	(inimigos removidos). Quem anda e ataca é a EnemyAI; quem entrega ouro e pontos por abate é o
	PvPAndRewardsManager; aqui só o prêmio de onda concluída (e a HighestWave) passa por
	PlayerDataService.AwardPlayerProgress.

	O HUD lê o estado em ReplicatedStorage.IronboundState (via HudNotifier): Wave, Phase, Remaining,
	Total, NextWaveAt (hora do servidor), BossName, BossHealth, BossEnraged.

	QA (só no Studio): atributos neste Script.
	  QA_SetWave = n   descarta a onda atual e começa a onda n em 1 s
	  QA_KillAll = true  mata todos os inimigos vivos
	  QA_Reset = true  reinicia a partida
	  QA_Status        (somente leitura) fase, onda e contagens
]]

local CollectionService = game:GetService("CollectionService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local ServerScriptService = game:GetService("ServerScriptService")
local Workspace = game:GetService("Workspace")

local GameConfig = require(ReplicatedStorage:WaitForChild("Modules"):WaitForChild("GameConfig"))
local CombatService = require(ServerScriptService:WaitForChild("Combat"):WaitForChild("CombatService"))
local RewardService = require(ServerScriptService:WaitForChild("Combat"):WaitForChild("RewardService"))
local EnemyFactory = require(script.Parent:WaitForChild("EnemyFactory"))
local EnemyAI = require(script.Parent:WaitForChild("EnemyAI"))
local HudNotifier = require(script.Parent:WaitForChild("HudNotifier"))
local WaveLogic = require(script.Parent:WaitForChild("WaveLogic"))

local awardProgress = ServerScriptService:WaitForChild("Data")
	:WaitForChild("PlayerDataService")
	:WaitForChild("AwardPlayerProgress") :: BindableFunction

type Phase = "Idle" | "Countdown" | "Fighting"

local W = GameConfig.Waves
local LOOP_INTERVAL = 0.25
local FIRST_WAVE_DELAY = 1 -- QA_SetWave: pausa antes da onda pedida
local SPAWN_JITTER = 2 -- studs de sorteio ao redor do ponto de nascimento
local WARN_INTERVAL = 5

-- O WaveLogic recebe a aleatoriedade como função (em teste, uma sequência fixa).
local function random01(): number
	return math.random()
end

---------------------------------------------------------------- estado

local phase: Phase = "Idle"
local wave = 0 -- onda em andamento (ou a próxima, durante a contagem)
local waveToken = 0 -- muda a cada onda e a cada reinício: threads antigas percebem e param
local countdownEnd = 0 -- os.clock() em que a contagem acaba
local total = 0 -- inimigos que a onda tem (descontados os que falharam ao nascer)
local killed = 0 -- inimigos desta onda que já morreram ou sumiram
local spawnDone = true -- todos os inimigos da onda já nasceram
local noPlayersSince: number? = nil
local lastWarnAt = -math.huge

local alive: { [Model]: boolean } = {}
local aliveCount = 0
local enemyConnections: { [Model]: { RBXScriptConnection } } = {}
local bossModel: Model? = nil

local enemiesFolder = EnemyFactory.GetFolder()

---------------------------------------------------------------- utilidades

local function alivePvEPlayers(): { Player }
	local list: { Player } = {}
	for _, plr in Players:GetPlayers() do
		if plr:GetAttribute("SelectedMode") == "PvE" then
			local char = plr.Character
			local hum = char and char:FindFirstChildOfClass("Humanoid")
			if hum and hum.Health > 0 then
				table.insert(list, plr)
			end
		end
	end
	return list
end

local function publishCounts()
	HudNotifier.SetState("Total", total)
	HudNotifier.SetState("Remaining", math.max(0, total - killed))
end

local function clearBossState()
	bossModel = nil
	HudNotifier.SetState("BossName", "")
	HudNotifier.SetState("BossHealth", 0)
	HudNotifier.SetState("BossEnraged", false)
end

local function startCountdown(delay: number)
	phase = "Countdown"
	countdownEnd = os.clock() + delay
	total = 0
	killed = 0
	HudNotifier.SetState("Phase", phase)
	HudNotifier.SetState("Wave", wave)
	HudNotifier.SetState("NextWaveAt", Workspace:GetServerTimeNow() + delay)
	publishCounts()
end

---------------------------------------------------------------- acompanhar os inimigos

-- Solta o inimigo da contagem (desconecta os sinais). Devolve true se ele ainda estava vivo na conta.
local function releaseEnemy(model: Model): boolean
	local connections = enemyConnections[model]
	if connections then
		for _, connection in connections do
			connection:Disconnect()
		end
		enemyConnections[model] = nil
	end
	if alive[model] then
		alive[model] = nil
		aliveCount -= 1
		return true
	end
	return false
end

local function onEnemyGone(model: Model)
	if not releaseEnemy(model) then
		return
	end
	killed += 1
	if model == bossModel then
		clearBossState()
	end
	publishCounts()
end

local function trackEnemy(model: Model, hum: Humanoid)
	alive[model] = true
	aliveCount += 1
	local connections: { RBXScriptConnection } = {}
	table.insert(
		connections,
		hum.Died:Connect(function()
			onEnemyGone(model)
		end)
	)
	table.insert(
		connections,
		model.Destroying:Connect(function()
			onEnemyGone(model)
		end)
	)
	enemyConnections[model] = connections
end

-- Barra do chefe no HUD e aviso quando ele enfurece.
local function trackBoss(model: Model, hum: Humanoid, displayName: string)
	bossModel = model
	HudNotifier.SetState("BossName", displayName)
	HudNotifier.SetState("BossHealth", 1)
	HudNotifier.SetState("BossEnraged", false)

	local connections = enemyConnections[model]
	if not connections then
		return
	end
	table.insert(
		connections,
		hum.HealthChanged:Connect(function(health: number)
			HudNotifier.SetState("BossHealth", math.clamp(health / math.max(1, hum.MaxHealth), 0, 1))
		end)
	)
	table.insert(
		connections,
		model:GetAttributeChangedSignal("Enraged"):Connect(function()
			if model:GetAttribute("Enraged") == true then
				HudNotifier.SetState("BossEnraged", true)
				HudNotifier.SendToMode("PvE", "Boss", `{displayName} enfureceu-se!`, 4)
			end
		end)
	)
end

---------------------------------------------------------------- nascimento

local function getSpawnPoints(): { BasePart }
	local list: { BasePart } = {}
	for _, inst in CollectionService:GetTagged(GameConfig.Tags.EnemySpawn) do
		if inst:IsA("BasePart") and inst:IsDescendantOf(Workspace) then
			table.insert(list, inst)
		end
	end
	return list
end

local function getBossPoint(): BasePart?
	local arena = Workspace:FindFirstChild("ArenaPvE")
	local point = arena and arena:FindFirstChild("BossSpawn")
	if point and point:IsA("BasePart") then
		return point
	end
	return nil
end

-- Posição de nascimento (com um sorteio pequeno) olhando para o centro da arena.
local function spawnCFrameAt(point: BasePart?, fallbackIndex: number, jitter: number): CFrame
	local center = GameConfig.ArenaPositions.PvESpawn
	local base: Vector3
	if point then
		base = point.Position
	else
		base = Vector3.new(center.X + ((fallbackIndex - 1) % 5 - 2) * 8, GameConfig.Arenas.GroundY + 0.5, center.Z - 40)
	end
	local pos = base + Vector3.new((math.random() * 2 - 1) * jitter, 0, (math.random() * 2 - 1) * jitter)
	return CFrame.lookAt(pos, Vector3.new(center.X, pos.Y, center.Z))
end

-- Cria um inimigo, entrega à IA e põe na contagem. Devolve false se não nasceu.
local function spawnEnemy(enemyId: string, waveNumber: number, cf: CFrame, healthMult: number, damageMult: number): boolean
	local model = EnemyFactory.Create(enemyId, waveNumber, cf, healthMult, damageMult)
	if not model then
		return false
	end
	local hum = model:FindFirstChildOfClass("Humanoid")
	if not hum or not EnemyAI.Add(model) then
		model:Destroy()
		return false
	end
	trackEnemy(model, hum)
	local cfg = GameConfig.Enemies[enemyId]
	if cfg and cfg.IsBoss then
		trackBoss(model, hum, cfg.DisplayName)
	end
	return true
end

local function beginWave()
	phase = "Fighting"
	waveToken += 1
	local token = waveToken
	local waveNumber = wave

	local playerCount = #alivePvEPlayers()
	local plan = WaveLogic.Plan(waveNumber, playerCount)
	local healthMult = WaveLogic.HealthMultiplier(waveNumber, playerCount)
	local damageMult = WaveLogic.DamageMultiplier(waveNumber)

	total = plan.Total
	killed = 0
	spawnDone = false
	HudNotifier.SetState("Phase", phase)
	HudNotifier.SetState("Wave", waveNumber)
	HudNotifier.SetState("NextWaveAt", 0)
	publishCounts()

	if plan.Boss then
		local bossCfg = GameConfig.Enemies[GameConfig.BossId]
		local name = if bossCfg then bossCfg.DisplayName else "O chefe"
		HudNotifier.SendToMode("PvE", "Boss", `ONDA {waveNumber} — {name} surge!`, 5)
	else
		HudNotifier.SendToMode("PvE", "Wave", `ONDA {waveNumber}`, 3)
	end

	task.spawn(function()
		local points = getSpawnPoints()
		local startOffset = math.random(0, math.max(0, #points - 1))

		local function failed()
			total = math.max(0, total - 1)
			publishCounts()
		end

		if plan.Boss then
			local cf = spawnCFrameAt(getBossPoint() or points[1], 1, 0)
			if not spawnEnemy(GameConfig.BossId, waveNumber, cf, healthMult, damageMult) then
				failed()
			end
		end

		for i = 1, plan.Regular do
			if token ~= waveToken then
				return
			end
			local point = if #points > 0 then points[(i + startOffset - 1) % #points + 1] else nil
			local cf = spawnCFrameAt(point, i, SPAWN_JITTER)
			if not spawnEnemy(WaveLogic.PickEnemyId(waveNumber, random01), waveNumber, cf, healthMult, damageMult) then
				failed()
			end
			task.wait(W.SpawnInterval)
		end

		if token == waveToken then
			spawnDone = true
		end
	end)
end

---------------------------------------------------------------- fim de onda e reinício

local function finishWave()
	local cleared = wave
	local reward = RewardService.WaveClear(cleared)
	for _, plr in alivePvEPlayers() do
		pcall(function()
			awardProgress:Invoke(plr, reward.Gold, reward.Score, cleared, 0, 0)
		end)
		HudNotifier.Send(plr, "Reward", `Onda {cleared} concluída  +{reward.Gold} ouro  +{reward.Score} pontos`, 4)
	end
	wave = cleared + 1
	startCountdown(GameConfig.ArenaPositions.NextWaveDelay)
end

-- Tira todos os inimigos (vivos e corpos) sem contar como abate.
local function clearEnemies()
	waveToken += 1
	spawnDone = true
	local tracked: { Model } = {}
	for model in alive do
		table.insert(tracked, model)
	end
	for _, model in tracked do
		releaseEnemy(model)
	end
	for model in enemyConnections do
		releaseEnemy(model)
	end
	for _, child in enemiesFolder:GetChildren() do
		child:Destroy()
	end
	clearBossState()
	total = 0
	killed = 0
end

local function resetMatch()
	clearEnemies()
	wave = 0
	phase = "Idle"
	noPlayersSince = nil
	HudNotifier.SetState("Phase", phase)
	HudNotifier.SetState("Wave", 0)
	HudNotifier.SetState("NextWaveAt", 0)
	publishCounts()
end

---------------------------------------------------------------- laço principal

local function tick()
	local now = os.clock()
	local anyone = #alivePvEPlayers() > 0

	if phase ~= "Idle" then
		if anyone then
			noPlayersSince = nil
		else
			local since = noPlayersSince or now
			noPlayersSince = since
			if now - since >= W.ResetGrace then
				resetMatch()
				return
			end
		end
	end

	if phase == "Idle" then
		if anyone then
			wave = 1
			startCountdown(W.StartDelay)
		end
	elseif phase == "Countdown" then
		if anyone and now >= countdownEnd then
			beginWave()
		end
	else
		if spawnDone and aliveCount == 0 then
			finishWave()
		end
	end
end

-- O mundo (arenas, CombatService e SpawnService) precisa estar de pé antes da primeira onda.
while not Workspace:GetAttribute("IronboundWorldReady") do
	Workspace:GetAttributeChangedSignal("IronboundWorldReady"):Wait()
end
CombatService.Start()
EnemyAI.Start()
resetMatch()

if RunService:IsStudio() then
	local function killAll()
		local victims: { Model } = {}
		for model in alive do
			table.insert(victims, model)
		end
		for _, model in victims do
			local hum = model:FindFirstChildOfClass("Humanoid")
			if hum then
				hum.Health = 0
			end
		end
	end

	script:SetAttribute("QA_Status", "")
	script:GetAttributeChangedSignal("QA_SetWave"):Connect(function()
		local n = script:GetAttribute("QA_SetWave")
		if type(n) == "number" and n >= 1 then
			clearEnemies()
			wave = math.floor(n)
			startCountdown(FIRST_WAVE_DELAY)
		end
	end)
	script:GetAttributeChangedSignal("QA_KillAll"):Connect(function()
		if script:GetAttribute("QA_KillAll") == true then
			script:SetAttribute("QA_KillAll", false)
			killAll()
		end
	end)
	script:GetAttributeChangedSignal("QA_Reset"):Connect(function()
		if script:GetAttribute("QA_Reset") == true then
			script:SetAttribute("QA_Reset", false)
			resetMatch()
		end
	end)
end

task.spawn(function()
	while true do
		task.wait(LOOP_INTERVAL)
		local ok, err = pcall(tick)
		if not ok and os.clock() - lastWarnAt >= WARN_INTERVAL then
			lastWarnAt = os.clock()
			warn(`[WaveManager] erro no laço: {err}`)
		end
		if RunService:IsStudio() then
			script:SetAttribute(
				"QA_Status",
				string.format(
					"phase=%s wave=%d alive=%d total=%d killed=%d spawnDone=%s ai=%d",
					phase,
					wave,
					aliveCount,
					total,
					killed,
					tostring(spawnDone),
					EnemyAI.GetAgentCount()
				)
			)
		end
	end
end)
