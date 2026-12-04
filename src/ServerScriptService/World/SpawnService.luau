--!strict
--[[
	IRONBOUND · SpawnService (ModuleScript)
	ServerScriptService.World.SpawnService

	Dono de quem nasce onde. O servidor decide o modo do jogador (Lobby, PvE ou PvP), escolhe o
	ponto de nascimento e carrega o personagem. O cliente só PEDE um modo (remote SelectMode,
	tratado pelo PlayerDataService, que escreve o atributo SelectedMode do jogador): aqui esse
	atributo é conferido e, se a troca não for permitida, desfeito.

	Regras:
	  • Entrada: espera os dados (atributo DataLoaded) e nasce no Lobby.
	  • Morte: no PvP renasce no PvP depois de PvP.RespawnDelay; no PvE volta ao Lobby depois de
	    ArenaPositions.TransitionTimeout; no Lobby renasce depois de Spawning.LobbyRespawnDelay.
	  • Sair do PvP logo depois de apanhar de outro jogador é recusado (PvP.LeaveLockSeconds).
	  • Trocas de modo seguidas demais são recusadas (Spawning.ModeChangeCooldown).
	  • Os pontos são SpawnLocations marcados com as tags de GameConfig.Tags; sem nenhum ponto
	    marcado, vale a posição de GameConfig.ArenaPositions.

	Players.CharacterAutoLoads fica desligado: todo nascimento passa por aqui (LoadCharacterAsync).

	API: Start
]]

local CollectionService = game:GetService("CollectionService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local ServerScriptService = game:GetService("ServerScriptService")
local Workspace = game:GetService("Workspace")

local GameConfig = require(ReplicatedStorage:WaitForChild("Modules"):WaitForChild("GameConfig"))
local CombatService = require(ServerScriptService:WaitForChild("Combat"):WaitForChild("CombatService"))
local HudNotifier = require(script.Parent:WaitForChild("HudNotifier"))

local S = GameConfig.Spawning
local MAX_SPAWN_FAILURES = 5
local RETRY_DELAY = 3

type PlayerState = {
	Began: boolean, -- já passou da entrada (dados carregados ou tempo esgotado)
	Mode: string, -- modo lógico atual
	Pending: string?, -- próximo nascimento pedido; consumido por requestSpawn
	Pumping: boolean, -- há um laço de nascimento rodando para este jogador
	Epoch: number, -- sobe a cada pedido novo; renascimento agendado com época velha é descartado
	LastTransition: number,
	Failures: number,
	Connections: { RBXScriptConnection },
}

local SpawnService = {}

local states: { [Player]: PlayerState } = {}
local started = false

---------------------------------------------------------------- pontos de nascimento

local function tagFor(mode: string): string
	if mode == "PvP" then
		return GameConfig.Tags.PvPSpawn
	elseif mode == "PvE" then
		return GameConfig.Tags.PvESpawn
	end
	return GameConfig.Tags.LobbySpawn
end

local function fallbackPosition(mode: string): Vector3
	local A = GameConfig.ArenaPositions
	if mode == "PvP" then
		return A.PvPSpawn
	elseif mode == "PvE" then
		return A.PvESpawn
	end
	return A.LobbySpawn
end

local function collectSpawns(mode: string): { SpawnLocation }
	local list: { SpawnLocation } = {}
	for _, inst in CollectionService:GetTagged(tagFor(mode)) do
		if inst:IsA("SpawnLocation") and inst.Enabled and inst:IsDescendantOf(Workspace) then
			table.insert(list, inst)
		end
	end
	return list
end

-- No PvP escolhe o ponto mais longe de quem ainda está vivo (com um pouco de sorte, para não
-- repetir sempre o mesmo); nos outros modos, um ponto qualquer.
local function pickSpawn(player: Player, mode: string): SpawnLocation?
	local list = collectSpawns(mode)
	if #list == 0 then
		return nil
	end
	if mode ~= "PvP" or #list == 1 then
		return list[math.random(1, #list)]
	end

	local rivals: { Vector3 } = {}
	for other, otherState in states do
		if other ~= player and otherState.Mode == "PvP" then
			local char = other.Character
			local hum = if char then char:FindFirstChildOfClass("Humanoid") else nil
			local root = if char then char:FindFirstChild("HumanoidRootPart") else nil
			if hum and hum.Health > 0 and root and root:IsA("BasePart") then
				table.insert(rivals, root.Position)
			end
		end
	end
	if #rivals == 0 then
		return list[math.random(1, #list)]
	end

	local best = list[1]
	local bestScore = -math.huge
	for _, part in list do
		local nearest = math.huge
		for _, pos in rivals do
			nearest = math.min(nearest, (part.Position - pos).Magnitude)
		end
		local score = nearest + math.random() * S.SpawnJitter
		if score > bestScore then
			bestScore = score
			best = part
		end
	end
	return best
end

local function doSpawn(player: Player, mode: string)
	local part = pickSpawn(player, mode)
	player.RespawnLocation = part -- nil limpa
	player:LoadCharacterAsync()

	local char = player.Character
	if not char or player.Parent ~= Players then
		return
	end
	local target: CFrame
	if part then
		target = part.CFrame * CFrame.new(0, part.Size.Y * 0.5 + 3, 0)
	else
		target = CFrame.new(fallbackPosition(mode) + Vector3.new(0, 3, 0))
	end
	local root = char:FindFirstChild("HumanoidRootPart")
	if root and root:IsA("BasePart") and (root.Position - target.Position).Magnitude > S.FarSnapDistance then
		char:PivotTo(target)
	end
end

---------------------------------------------------------------- fila de nascimentos

local scheduleRespawn: (player: Player, delaySeconds: number, mode: string) -> ()

-- Pede um nascimento em `mode`. Pedidos que chegam durante um LoadCharacterAsync em andamento
-- ficam na fila de um só lugar: vale o mais recente.
local function requestSpawn(player: Player, mode: string)
	local st = states[player]
	if not st then
		return
	end
	st.Pending = mode
	if st.Pumping then
		return
	end
	st.Pumping = true
	task.spawn(function()
		while true do
			local current = states[player]
			if not current or player.Parent ~= Players then
				break
			end
			local nextMode = current.Pending
			if nextMode == nil then
				break
			end
			current.Pending = nil
			local ok, err = pcall(doSpawn, player, nextMode)
			if ok then
				current.Failures = 0
			else
				-- Quem está saindo do jogo também faz o LoadCharacterAsync falhar: espera um instante e
				-- só reclama (e tenta de novo) se o jogador continua aqui.
				task.wait(0.5)
				if states[player] == current and player.Parent == Players then
					current.Failures += 1
					warn(`[SpawnService] falha ao nascer {player.Name} em {nextMode}: {tostring(err)}`)
					if current.Failures < MAX_SPAWN_FAILURES then
						scheduleRespawn(player, RETRY_DELAY, nextMode)
					end
				end
			end
		end
		local after = states[player]
		if after then
			after.Pumping = false
		end
	end)
end

local function setMode(player: Player, st: PlayerState, mode: string)
	st.Mode = mode
	st.LastTransition = os.clock()
	player:SetAttribute("SelectedMode", mode)
end

scheduleRespawn = function(player: Player, delaySeconds: number, mode: string)
	local st = states[player]
	if not st then
		return
	end
	st.Epoch += 1
	local epoch = st.Epoch
	task.delay(delaySeconds, function()
		local current = states[player]
		if not current or current.Epoch ~= epoch or player.Parent ~= Players then
			return
		end
		if current.Mode ~= mode then
			setMode(player, current, mode)
		end
		requestSpawn(player, mode)
	end)
end

---------------------------------------------------------------- morte

local function onDied(player: Player, char: Model)
	local st = states[player]
	if not st or player.Character ~= char then
		return
	end
	local delaySeconds = S.LobbyRespawnDelay
	local nextMode = st.Mode
	if st.Mode == "PvP" then
		delaySeconds = GameConfig.PvP.RespawnDelay
	elseif st.Mode == "PvE" then
		delaySeconds = GameConfig.ArenaPositions.TransitionTimeout
		nextMode = "Lobby"
	end
	HudNotifier.Send(player, "Death", "Você caiu", delaySeconds)
	scheduleRespawn(player, delaySeconds, nextMode)
end

local function onCharacterAdded(player: Player, char: Model)
	if not states[player] then
		return
	end
	local hum = char:WaitForChild("Humanoid", 10)
	if not hum or not hum:IsA("Humanoid") then
		return
	end
	if hum.Health <= 0 then
		onDied(player, char)
		return
	end
	hum.Died:Once(function()
		onDied(player, char)
	end)
end

---------------------------------------------------------------- troca de modo

local function revertMode(player: Player, st: PlayerState)
	player:SetAttribute("SelectedMode", st.Mode)
end

local function onModeAttribute(player: Player)
	local st = states[player]
	if not st or not st.Began then
		return
	end
	local wanted = player:GetAttribute("SelectedMode")
	if wanted == st.Mode then
		return
	end
	if not GameConfig.IsValidMode(wanted) then
		revertMode(player, st)
		return
	end

	local now = os.clock()
	if now - st.LastTransition < S.ModeChangeCooldown then
		revertMode(player, st)
		return
	end

	-- Quem está apanhando de outro jogador no PvP não foge para o Lobby (nem para o PvE).
	if st.Mode == "PvP" then
		local char = player.Character
		local hum = if char then char:FindFirstChildOfClass("Humanoid") else nil
		if hum and hum.Health > 0 then
			local since = CombatService.SecondsSinceHitByPlayer(player)
			local lock = GameConfig.PvP.LeaveLockSeconds
			if since < lock then
				revertMode(player, st)
				HudNotifier.Send(
					player,
					"Warn",
					string.format("Em combate! Aguarde %d s para sair do PvP.", math.ceil(lock - since)),
					3
				)
				return
			end
		end
	end

	st.Mode = wanted :: string
	st.LastTransition = now
	st.Epoch += 1 -- descarta qualquer renascimento agendado pela morte
	requestSpawn(player, st.Mode)
end

---------------------------------------------------------------- entrada e saída de jogadores

-- Espera o atributo `name` do jogador virar true, no máximo `timeout` segundos.
local function waitForAttribute(player: Player, name: string, timeout: number): boolean
	if player:GetAttribute(name) == true then
		return true
	end
	local thread = coroutine.running()
	local finished = false
	local connection: RBXScriptConnection? = nil
	local function finish(result: boolean)
		if finished then
			return
		end
		finished = true
		if connection then
			connection:Disconnect()
		end
		task.spawn(thread, result)
	end
	connection = player:GetAttributeChangedSignal(name):Connect(function()
		if player:GetAttribute(name) == true then
			finish(true)
		end
	end)
	task.delay(timeout, finish, false)
	local result = coroutine.yield()
	return result == true
end

local function onPlayerAdded(player: Player)
	if states[player] then
		return
	end
	local st: PlayerState = {
		Began = false,
		Mode = GameConfig.DefaultMode,
		Pending = nil,
		Pumping = false,
		Epoch = 0,
		LastTransition = 0,
		Failures = 0,
		Connections = {},
	}
	states[player] = st

	table.insert(
		st.Connections,
		player.CharacterAdded:Connect(function(char: Model)
			onCharacterAdded(player, char)
		end)
	)
	table.insert(
		st.Connections,
		player:GetAttributeChangedSignal("SelectedMode"):Connect(function()
			onModeAttribute(player)
		end)
	)

	-- Entrada: dados primeiro (a classe escolhida define o personagem), depois o Lobby.
	if not waitForAttribute(player, "DataLoaded", S.JoinWaitTimeout) then
		warn(`[SpawnService] {player.Name}: dados não carregaram em {S.JoinWaitTimeout} s; entrando no Lobby assim mesmo`)
	end
	local current = states[player]
	if not current or player.Parent ~= Players then
		return
	end
	current.Began = true
	setMode(player, current, "Lobby")
	current.Epoch += 1
	requestSpawn(player, "Lobby")
end

local function onPlayerRemoving(player: Player)
	local st = states[player]
	if not st then
		return
	end
	states[player] = nil
	for _, connection in st.Connections do
		connection:Disconnect()
	end
	table.clear(st.Connections)
end

function SpawnService.Start()
	if started then
		return
	end
	started = true
	Players.CharacterAutoLoads = false
	Players.PlayerAdded:Connect(onPlayerAdded)
	Players.PlayerRemoving:Connect(onPlayerRemoving)
	for _, player in Players:GetPlayers() do
		task.spawn(onPlayerAdded, player)
	end
end

return SpawnService
