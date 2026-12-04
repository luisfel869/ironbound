--!strict
--[[
	IRONBOUND · PvPAndRewardsManager (Script)
	ServerScriptService.Combat.PvPAndRewardsManager

	Entrega ouro e pontos pelos abates e conduz as rodadas do PvP. Escuta CombatService.OnKilled:
	o combate já sabe quem deu o golpe final (Killer, dentro de Combat.KillCreditWindow) e quem
	ajudou (Contributors). Tudo passa por PlayerDataService.AwardPlayerProgress; o cliente não
	manda nada para cá.

	PvE
	  • Cada inimigo vale RewardService.EnemyReward(config, onda em que nasceu).
	  • Quem deu o golpe final leva tudo; quem só ajudou leva Rewards.PvEAssistFraction.
	  • Chefe derrotado: aviso para todos no PvE.
	  (O prêmio por onda concluída é do WaveManager.)

	PvP
	  • Só quem derrubou ganha: Rewards.PvPKillGold/Score e +1 em PvPKills.
	  • Anti-farm: passou de Rewards.AntiFarmMaxKills abates no mesmo jogador dentro de
	    Rewards.AntiFarmWindow segundos, os seguintes não contam (nem prêmio, nem rodada).
	  • Rodada: o primeiro a PvP.KillsToWin abates vence (PvPWinGold/Score e +1 em PvPWins);
	    depois de PvP.RoundResetDelay o placar zera para todos.
	  • Placar da rodada no atributo PvPRoundKills de cada jogador; líder em
	    ReplicatedStorage.IronboundState (PvPLeaderName, PvPLeaderKills), via HudNotifier.
	  • Sair do PvP zera os abates da rodada de quem saiu.
	  • O renascimento rápido no PvP é do SpawnService.

	QA (só no Studio): atributos neste Script.
	  QA_RoundKill = "Nome"  soma um abate de rodada ao jogador no PvP ("*" = o primeiro que achar)
	  QA_LastKill            (somente leitura) resumo do último abate tratado
]]

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local ServerScriptService = game:GetService("ServerScriptService")

local GameConfig = require(ReplicatedStorage:WaitForChild("Modules"):WaitForChild("GameConfig"))
local CombatService = require(script.Parent:WaitForChild("CombatService"))
local RewardService = require(script.Parent:WaitForChild("RewardService"))
local HudNotifier = require(ServerScriptService:WaitForChild("World"):WaitForChild("HudNotifier"))

local awardProgress = ServerScriptService:WaitForChild("Data")
	:WaitForChild("PlayerDataService")
	:WaitForChild("AwardPlayerProgress") :: BindableFunction

type KillInfo = CombatService.KillInfo

local R = GameConfig.Rewards
local P = GameConfig.PvP
local ROUND_ATTR = "PvPRoundKills"
local MODE_SETTLE = 0.2 -- o SpawnService pode desfazer uma troca de modo; espera antes de zerar o placar

local antiFarm = RewardService.NewAntiFarm(R.AntiFarmWindow, R.AntiFarmMaxKills)
local roundLocked = false -- entre a vitória e o reinício da rodada
local roundToken = 0
local connections: { [Player]: { RBXScriptConnection } } = {}

---------------------------------------------------------------- utilidades

local function award(player: Player, gold: number, score: number, wave: number, pvpKills: number, pvpWins: number)
	if player.Parent ~= Players then
		return
	end
	local ok, err = pcall(function()
		awardProgress:Invoke(player, gold, score, wave, pvpKills, pvpWins)
	end)
	if not ok then
		warn(`[PvPAndRewardsManager] prêmio não entregue a {player.Name}: {err}`)
	end
end

local function qaNote(text: string)
	if RunService:IsStudio() then
		script:SetAttribute("QA_LastKill", text)
	end
end

local function roundKills(player: Player): number
	local value = player:GetAttribute(ROUND_ATTR)
	return if type(value) == "number" then value else 0
end

-- Recalcula o líder da rodada entre quem está no PvP (ignorando `leaving`, que está saindo do jogo).
local function refreshLeader(leaving: Player?)
	local leader: Player? = nil
	local best = 0
	for _, plr in Players:GetPlayers() do
		if plr ~= leaving and plr:GetAttribute("SelectedMode") == "PvP" then
			local kills = roundKills(plr)
			if kills > best then
				best = kills
				leader = plr
			end
		end
	end
	HudNotifier.SetState("PvPLeaderName", if leader then leader.DisplayName else "")
	HudNotifier.SetState("PvPLeaderKills", best)
end

---------------------------------------------------------------- rodada do PvP

local function endRound(winner: Player)
	roundLocked = true
	roundToken += 1
	local token = roundToken
	local reward = RewardService.PvPWin()
	award(winner, reward.Gold, reward.Score, 0, 0, 1)
	HudNotifier.SendToMode("PvP", "Round", `{winner.DisplayName} venceu a rodada!`, P.RoundResetDelay)
	HudNotifier.Send(winner, "Reward", `Vitória!  +{reward.Gold} ouro  +{reward.Score} pontos`, 5)

	task.delay(P.RoundResetDelay, function()
		if token ~= roundToken then
			return
		end
		for _, plr in Players:GetPlayers() do
			if roundKills(plr) ~= 0 then
				plr:SetAttribute(ROUND_ATTR, 0)
			end
		end
		roundLocked = false
		refreshLeader()
		HudNotifier.SendToMode("PvP", "Round", "Nova rodada: o placar zerou.", 3)
	end)
end

local function addRoundKill(killer: Player)
	if roundLocked then
		return
	end
	local kills = roundKills(killer) + 1
	killer:SetAttribute(ROUND_ATTR, kills)
	refreshLeader()
	if kills >= P.KillsToWin then
		endRound(killer)
	end
end

---------------------------------------------------------------- abates

local function onEnemyKilled(info: KillInfo)
	local enemyId = info.EnemyId
	local cfg = if enemyId then GameConfig.Enemies[enemyId] else nil
	if not cfg then
		return
	end
	local waveValue = info.Model:GetAttribute("WaveNumber")
	local wave = if type(waveValue) == "number" then waveValue else 1

	local killer = info.Killer
	local reward = RewardService.EnemyReward(cfg, wave)
	local shares = RewardService.SplitKill(killer, info.Contributors, reward, R.PvEAssistFraction)
	for _, share in shares do
		award(share.Player, share.Gold, share.Score, 0, 0, 0)
	end
	qaNote(`enemy={cfg.Id} wave={wave} shares={#shares} killer={if killer then killer.Name else "-"}`)

	if cfg.IsBoss then
		local text = if killer then `{cfg.DisplayName} caiu! Golpe final de {killer.DisplayName}.` else `{cfg.DisplayName} caiu!`
		HudNotifier.SendToMode("PvE", "Boss", text, 5)
	end
end

local function onPlayerKilled(info: KillInfo, victim: Player)
	if victim:GetAttribute("SelectedMode") ~= "PvP" then
		return -- no PvE quem derruba é inimigo; ninguém ganha nada
	end
	local killer = info.Killer
	if not killer or killer == victim or killer.Parent ~= Players or killer:GetAttribute("SelectedMode") ~= "PvP" then
		HudNotifier.SendToMode("PvP", "Feed", `{victim.DisplayName} caiu`, 3)
		qaNote(`pvp victim={victim.Name} killer=-`)
		return
	end

	HudNotifier.SendToMode("PvP", "Feed", `{killer.DisplayName} derrubou {victim.DisplayName}`, 4)

	if not antiFarm:Register(killer.UserId, victim.UserId, os.clock()) then
		HudNotifier.Send(killer, "Warn", `Abates seguidos em {victim.DisplayName} não contam por um tempo.`, 3)
		qaNote(`pvp victim={victim.Name} killer={killer.Name} antiFarm=blocked`)
		return
	end

	local reward = RewardService.PvPKill()
	award(killer, reward.Gold, reward.Score, 0, 1, 0)
	addRoundKill(killer)
	qaNote(`pvp victim={victim.Name} killer={killer.Name} roundKills={roundKills(killer)}`)
end

CombatService.OnKilled(function(info: KillInfo)
	local victim = info.Victim
	if victim then
		onPlayerKilled(info, victim)
	else
		onEnemyKilled(info)
	end
end)

---------------------------------------------------------------- jogadores

local function onModeChanged(player: Player)
	task.delay(MODE_SETTLE, function()
		if player.Parent ~= Players then
			return
		end
		if player:GetAttribute("SelectedMode") ~= "PvP" and roundKills(player) ~= 0 then
			player:SetAttribute(ROUND_ATTR, 0)
		end
		refreshLeader()
	end)
end

local function onPlayerAdded(player: Player)
	if connections[player] then
		return
	end
	player:SetAttribute(ROUND_ATTR, 0)
	connections[player] = {
		player:GetAttributeChangedSignal("SelectedMode"):Connect(function()
			onModeChanged(player)
		end),
	}
end

Players.PlayerAdded:Connect(onPlayerAdded)
Players.PlayerRemoving:Connect(function(player: Player)
	local list = connections[player]
	connections[player] = nil
	if list then
		for _, connection in list do
			connection:Disconnect()
		end
	end
	antiFarm:Forget(player.UserId)
	refreshLeader(player)
end)
for _, player in Players:GetPlayers() do
	onPlayerAdded(player)
end
refreshLeader()

if RunService:IsStudio() then
	script:SetAttribute("QA_LastKill", "")
	script:SetAttribute("QA_RoundKill", "")
	script:GetAttributeChangedSignal("QA_RoundKill"):Connect(function()
		local wanted = script:GetAttribute("QA_RoundKill")
		if type(wanted) ~= "string" or wanted == "" then
			return
		end
		script:SetAttribute("QA_RoundKill", "")
		for _, plr in Players:GetPlayers() do
			if plr:GetAttribute("SelectedMode") == "PvP" and (wanted == "*" or plr.Name == wanted) then
				addRoundKill(plr)
				qaNote(`qa roundKill {plr.Name} -> {roundKills(plr)}`)
				return
			end
		end
	end)
end
