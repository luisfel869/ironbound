--!strict
--[[
	IRONBOUND · PlayerDataService (Script)
	ServerScriptService.Data.PlayerDataService

	Único dono dos dados salvos do jogador: nenhum outro script mexe no DataStore.

	Ciclo de vida
	  Entrou ............ trava a sessão e carrega numa única chamada UpdateAsync
	  A cada ~60 s ...... autosave (renova a trava)
	  Saiu .............. salva e libera a trava
	  Servidor fechando . salva e libera todos, esperando terminar (BindToClose)

	Regras
	  • Todo acesso ao DataStore passa por pcall, com novas tentativas e espera crescente.
	  • Só UpdateAsync. SetAsync sobrescreve às cegas e pode apagar progresso.
	  • Trava de sessão: um servidor por vez é dono dos dados de um jogador (evita duplicação).
	  • Se o carregamento falhar num servidor ao vivo, o jogador sai com aviso.
	    Jogar com perfil zerado faria o próximo save apagar o progresso real.
	  • No Studio sem acesso à API (ou com place não publicado) roda em modo offline:
	    tudo funciona, mas nada é salvo.
	  • SelectedMode é estado da sessão: começa sempre em "Lobby" e não é salvo.

	Atributos no Player: SelectedClass, SelectedMode, Gold, Score, HighestWave,
	PvPKills, PvPWins, DataLoaded, DataOffline
	leaderstats: Gold, Score, Wave (= HighestWave)

	API para outros scripts do servidor (BindableFunction filha deste script):
	  AwardPlayerProgress:Invoke(player, goldDelta, scoreDelta, waveReached, pvpKillsDelta, pvpWinsDelta) -> boolean
]]

local DataStoreService = game:GetService("DataStoreService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local GameConfig = require(ReplicatedStorage:WaitForChild("Modules"):WaitForChild("GameConfig"))

local IS_STUDIO = RunService:IsStudio()
-- Testes no Studio usam outro DataStore para não mexer no progresso dos jogadores reais.
local STORE_NAME = if IS_STUDIO then "IronboundPlayerData_v1_Studio" else "IronboundPlayerData_v1"
local KEY_PREFIX = "Player_"
local SCHEMA_VERSION = 1

local AUTOSAVE_INTERVAL = 60
local LOCK_STALE_SECONDS = AUTOSAVE_INTERVAL * 2 + 30
local LOAD_ATTEMPTS = if IS_STUDIO then 1 else 4
local SAVE_ATTEMPTS = if IS_STUDIO then 2 else 4
local LOCKED_RETRIES = 6
local LOCKED_RETRY_DELAY = 5
local SHUTDOWN_WAIT = if IS_STUDIO then 3 else 25
local REMOTE_COOLDOWN = 0.4

local JOB_ID = if game.JobId ~= "" then game.JobId else "Studio"

local MSG_LOAD_FAILED = "IRONBOUND: não deu para carregar seu progresso agora. Nada foi perdido; entre de novo em alguns instantes."
local MSG_LOCKED = "IRONBOUND: seu progresso ainda está sendo salvo em outro servidor. Entre de novo em alguns segundos."

type PlayerData = {
	SelectedClass: string,
	Gold: number,
	Score: number,
	HighestWave: number,
	PvPKills: number,
	PvPWins: number,
}

type SessionLock = {
	JobId: string,
	Heartbeat: number,
}

type StoredRecord = {
	SchemaVersion: number,
	Data: PlayerData,
	Session: SessionLock?,
}

type Session = {
	Player: Player,
	Data: PlayerData,
	CanSave: boolean,
	Writing: boolean,
	Releasing: boolean,
	NextAutosave: number,
	RemoteClock: { [string]: number },
}

type LoadOutcome = "Ok" | "Locked" | "Failed"

local sessions: { [Player]: Session } = {}
local pendingOps = 0 -- operações de DataStore em andamento (BindToClose espera zerar)
local warnedOffline = false

-- ── Utilidades ────────────────────────────────────────────────────────────

local function getOrCreate(parent: Instance, className: string, name: string): Instance
	local existing = parent:FindFirstChild(name)
	if existing and existing.ClassName == className then
		return existing
	end
	local created = Instance.new(className)
	created.Name = name
	created.Parent = parent
	return created
end

local function withRetry(label: string, attempts: number, fn: () -> ...any): boolean
	local delaySeconds = 1
	for attempt = 1, attempts do
		local ok, err = pcall(fn)
		if ok then
			return true
		end
		warn(`[IRONBOUND/Data] {label} falhou ({attempt}/{attempts}): {err}`)
		if attempt < attempts then
			task.wait(delaySeconds)
			delaySeconds = math.min(delaySeconds * 2, 16)
		end
	end
	return false
end

local function keyFor(userId: number): string
	return KEY_PREFIX .. tostring(userId)
end

-- Ids de teste do Studio são negativos e não entram nos metadados de usuário.
local function userIdsFor(userId: number): { number }?
	return if userId > 0 then { userId } else nil
end

local function defaultData(): PlayerData
	return {
		SelectedClass = GameConfig.DefaultClass,
		Gold = 0,
		Score = 0,
		HighestWave = 0,
		PvPKills = 0,
		PvPWins = 0,
	}
end

local function isFiniteNumber(value: unknown): boolean
	return type(value) == "number" and value == value and value ~= math.huge and value ~= -math.huge
end

local function toCount(value: unknown): number
	if isFiniteNumber(value) then
		return math.max(0, math.floor(value :: number))
	end
	return 0
end

local function toDelta(value: unknown): number
	if isFiniteNumber(value) then
		return math.floor(value :: number)
	end
	return 0
end

-- Aceita o formato atual ({ SchemaVersion, Data, Session }) e o do pacote original
-- (campos soltos na raiz). Sempre devolve dados limpos e com tipos certos.
-- Quando o formato mudar: suba SCHEMA_VERSION e converta aqui.
local function normalizeRecord(old: unknown): StoredRecord
	local raw: { [string]: unknown } = {}
	local lock: SessionLock? = nil

	if type(old) == "table" then
		local root = old :: { [string]: unknown }
		local nested = root.Data
		raw = if type(nested) == "table" then nested :: { [string]: unknown } else root

		local session = root.Session
		if type(session) == "table" then
			local fields = session :: { [string]: unknown }
			local jobId, heartbeat = fields.JobId, fields.Heartbeat
			if type(jobId) == "string" and type(heartbeat) == "number" then
				lock = { JobId = jobId, Heartbeat = heartbeat }
			end
		end
	end

	local data = defaultData()
	if GameConfig.IsValidClass(raw.SelectedClass) then
		data.SelectedClass = raw.SelectedClass :: string
	end
	data.Gold = toCount(raw.Gold)
	data.Score = toCount(raw.Score)
	data.HighestWave = toCount(raw.HighestWave)
	data.PvPKills = toCount(raw.PvPKills)
	data.PvPWins = toCount(raw.PvPWins)

	return { SchemaVersion = SCHEMA_VERSION, Data = data, Session = lock }
end

local function lockedByAnotherServer(record: StoredRecord): boolean
	local lock = record.Session
	return lock ~= nil and lock.JobId ~= JOB_ID and os.time() - lock.Heartbeat < LOCK_STALE_SECONDS
end

-- ── DataStore e remotes ───────────────────────────────────────────────────

local playerStore: DataStore? = nil
do
	local ok, result = pcall(function()
		return DataStoreService:GetDataStore(STORE_NAME)
	end)
	if ok then
		playerStore = result
	else
		warn(`[IRONBOUND/Data] DataStore indisponível: {result}`)
	end
end

local remotesFolder = getOrCreate(ReplicatedStorage, "Folder", "IronboundRemotes")
local selectClassRemote = getOrCreate(remotesFolder, "RemoteEvent", "SelectClass") :: RemoteEvent
local selectModeRemote = getOrCreate(remotesFolder, "RemoteEvent", "SelectMode") :: RemoteEvent
local awardProgress = getOrCreate(script, "BindableFunction", "AwardPlayerProgress") :: BindableFunction

-- ── Sessões ───────────────────────────────────────────────────────────────

local function setStat(stats: Instance, name: string, value: number): ()
	local stat = getOrCreate(stats, "IntValue", name) :: IntValue
	stat.Value = value
end

-- Copia o perfil em memória para atributos e leaderstats (o que o cliente enxerga).
local function publish(session: Session): ()
	local player = session.Player
	local data = session.Data
	player:SetAttribute("SelectedClass", data.SelectedClass)
	player:SetAttribute("Gold", data.Gold)
	player:SetAttribute("Score", data.Score)
	player:SetAttribute("HighestWave", data.HighestWave)
	player:SetAttribute("PvPKills", data.PvPKills)
	player:SetAttribute("PvPWins", data.PvPWins)

	local stats = getOrCreate(player, "Folder", "leaderstats")
	setStat(stats, "Gold", data.Gold)
	setStat(stats, "Score", data.Score)
	setStat(stats, "Wave", data.HighestWave)
end

local function newSession(player: Player, data: PlayerData, canSave: boolean): Session
	return {
		Player = player,
		Data = data,
		CanSave = canSave,
		Writing = false,
		Releasing = false,
		-- Espalha os autosaves para os jogadores não salvarem todos no mesmo instante.
		NextAutosave = os.clock() + AUTOSAVE_INTERVAL + (player.UserId % AUTOSAVE_INTERVAL),
		RemoteClock = {},
	}
end

local function startSession(player: Player, data: PlayerData, canSave: boolean): ()
	local session = newSession(player, data, canSave)
	sessions[player] = session
	player:SetAttribute("SelectedMode", GameConfig.DefaultMode)
	player:SetAttribute("DataOffline", not canSave)
	publish(session)
	player:SetAttribute("DataLoaded", true)
	if IS_STUDIO then
		local status = if canSave then "salvando" else "offline"
		print(`[IRONBOUND/Data] Perfil de {player.Name} carregado ({status}).`)
	end
end

local function startOffline(player: Player, reason: string): ()
	if not warnedOffline then
		warnedOffline = true
		warn(
			`[IRONBOUND/Data] Modo offline ({reason}): o jogo roda, mas o progresso NÃO é salvo. `
				.. `Para testar o salvamento no Studio, publique o place e ative "Enable Studio Access to API Services" `
				.. `em Game Settings > Security.`
		)
	end
	startSession(player, defaultData(), false)
end

-- Grava o perfil. release = true também libera a trava (saída do jogador ou do servidor).
local function writeSession(session: Session, release: boolean): boolean
	while session.Writing do
		task.wait()
	end
	if not release and session.Releasing then
		return true -- a gravação final da saída já vai salvar
	end

	local store = playerStore
	if not session.CanSave or store == nil then
		return true
	end
	local activeStore: DataStore = store

	session.Writing = true
	pendingOps += 1

	local userId = session.Player.UserId
	local snapshot = table.clone(session.Data)
	local lostLock = false

	local ok = withRetry(`salvar {userId}`, SAVE_ATTEMPTS, function()
		activeStore:UpdateAsync(keyFor(userId), function(old: unknown): (StoredRecord?, { number }?)
			local record = normalizeRecord(old)
			if lockedByAnotherServer(record) then
				lostLock = true
				return nil, nil -- não sobrescreve dados que outro servidor assumiu
			end
			lostLock = false
			record.Data = snapshot
			record.Session = if release then nil else { JobId = JOB_ID, Heartbeat = os.time() }
			return record, userIdsFor(userId)
		end)
	end)

	pendingOps -= 1
	session.Writing = false

	if lostLock then
		session.CanSave = false
		warn(`[IRONBOUND/Data] Outro servidor assumiu os dados de {userId}; este servidor parou de salvar para não duplicar.`)
		return false
	end
	return ok
end

local function releaseSession(session: Session): ()
	if session.Releasing then
		return
	end
	session.Releasing = true
	writeSession(session, true)
	if sessions[session.Player] == session then
		sessions[session.Player] = nil
	end
end

-- Trava a sessão e carrega os dados numa única operação atômica.
local function claimSession(userId: number): (LoadOutcome, PlayerData?)
	local store = playerStore
	if store == nil then
		return "Failed", nil
	end
	local activeStore: DataStore = store
	local outcome: LoadOutcome = "Failed"
	local loaded: PlayerData? = nil

	local ok = withRetry(`carregar {userId}`, LOAD_ATTEMPTS, function()
		activeStore:UpdateAsync(keyFor(userId), function(old: unknown): (StoredRecord?, { number }?)
			local record = normalizeRecord(old)
			if lockedByAnotherServer(record) then
				outcome = "Locked"
				loaded = nil
				return nil, nil
			end
			record.Session = { JobId = JOB_ID, Heartbeat = os.time() }
			outcome = "Ok"
			loaded = record.Data
			return record, userIdsFor(userId)
		end)
	end)

	if not ok then
		return "Failed", nil
	end
	return outcome, loaded
end

local function loadPlayer(player: Player): ()
	if sessions[player] then
		return
	end

	if playerStore == nil then
		if IS_STUDIO then
			startOffline(player, "DataStore indisponível")
		else
			player:Kick(MSG_LOAD_FAILED)
		end
		return
	end

	local outcome: LoadOutcome, data: PlayerData? = "Failed", nil
	for attempt = 1, LOCKED_RETRIES do
		outcome, data = claimSession(player.UserId)
		if outcome ~= "Locked" or player.Parent ~= Players then
			break
		end
		if attempt < LOCKED_RETRIES then
			task.wait(LOCKED_RETRY_DELAY) -- outro servidor pode estar terminando de salvar
		end
	end

	if player.Parent ~= Players then
		-- Saiu enquanto carregava: devolve a trava sem perder nada.
		if outcome == "Ok" and data then
			local orphan = newSession(player, data, true)
			orphan.Releasing = true
			writeSession(orphan, true)
		end
		return
	end

	if outcome == "Ok" and data then
		startSession(player, data, true)
	elseif outcome == "Locked" then
		player:Kick(MSG_LOCKED)
	elseif IS_STUDIO then
		startOffline(player, "falha ao ler o DataStore")
	else
		player:Kick(MSG_LOAD_FAILED)
	end
end

local function onPlayerAdded(player: Player): ()
	pendingOps += 1
	local ok, err = pcall(loadPlayer, player)
	pendingOps -= 1
	if not ok then
		warn(`[IRONBOUND/Data] Erro ao carregar {player.Name}: {err}`)
		if player.Parent == Players and sessions[player] == nil then
			if IS_STUDIO then
				startOffline(player, "erro no carregamento")
			else
				player:Kick(MSG_LOAD_FAILED)
			end
		end
	end
end

-- ── Remotes do cliente (sempre validados) ─────────────────────────────────

local function allowRemote(session: Session, key: string): boolean
	local now = os.clock()
	local last = session.RemoteClock[key]
	if last and now - last < REMOTE_COOLDOWN then
		return false
	end
	session.RemoteClock[key] = now
	return true
end

selectClassRemote.OnServerEvent:Connect(function(player: Player, className: unknown)
	local session = sessions[player]
	if session == nil or session.Releasing or not allowRemote(session, "SelectClass") then
		return
	end
	if not GameConfig.IsValidClass(className) then
		return
	end
	-- Classe só troca no Lobby, para ninguém trocar no meio da luta.
	if player:GetAttribute("SelectedMode") ~= "Lobby" then
		return
	end
	session.Data.SelectedClass = className :: string
	publish(session)
end)

selectModeRemote.OnServerEvent:Connect(function(player: Player, mode: unknown)
	local session = sessions[player]
	if session == nil or session.Releasing or not allowRemote(session, "SelectMode") then
		return
	end
	if not GameConfig.IsValidMode(mode) then
		return
	end
	player:SetAttribute("SelectedMode", mode :: string)
end)

-- ── API para outros scripts do servidor ───────────────────────────────────

awardProgress.OnInvoke = function(
	player: unknown,
	goldDelta: unknown,
	scoreDelta: unknown,
	waveReached: unknown,
	pvpKillsDelta: unknown,
	pvpWinsDelta: unknown
): boolean
	if typeof(player) ~= "Instance" or not (player :: Instance):IsA("Player") then
		return false
	end
	local session = sessions[player :: Player]
	if session == nil or session.Releasing then
		return false
	end

	local data = session.Data
	data.Gold = math.max(0, data.Gold + toDelta(goldDelta))
	data.Score = math.max(0, data.Score + toDelta(scoreDelta))
	data.HighestWave = math.max(data.HighestWave, toCount(waveReached))
	data.PvPKills = math.max(0, data.PvPKills + toDelta(pvpKillsDelta))
	data.PvPWins = math.max(0, data.PvPWins + toDelta(pvpWinsDelta))
	publish(session)
	return true
end

-- ── Ciclo de vida ─────────────────────────────────────────────────────────

Players.PlayerAdded:Connect(onPlayerAdded)
for _, player in Players:GetPlayers() do
	task.spawn(onPlayerAdded, player)
end

Players.PlayerRemoving:Connect(function(player: Player)
	local session = sessions[player]
	if session then
		releaseSession(session)
	end
end)

task.spawn(function()
	while true do
		task.wait(5)
		local now = os.clock()
		for _, session in sessions do
			if session.CanSave and not session.Releasing and not session.Writing and now >= session.NextAutosave then
				session.NextAutosave = now + AUTOSAVE_INTERVAL
				task.spawn(writeSession, session, false)
			end
		end
	end
end)

game:BindToClose(function()
	for _, session in sessions do
		task.spawn(releaseSession, session)
	end
	local deadline = os.clock() + SHUTDOWN_WAIT
	while (next(sessions) ~= nil or pendingOps > 0) and os.clock() < deadline do
		task.wait(0.1)
	end
end)
