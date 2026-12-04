--!strict
--[[
	IRONBOUND · RewardService (ModuleScript)
	ServerScriptService.Combat.RewardService

	Contas de recompensa, sem tocar em instâncias: quanto vale cada abate, como dividir entre
	quem matou e quem ajudou, e o filtro contra farm de abates repetidos no PvP.
	Quem entrega o ouro e os pontos é o PvPAndRewardsManager (via AwardPlayerProgress).

	API: EnemyReward, WaveClear, PvPKill, PvPWin, SplitKill, NewAntiFarm
]]

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local GameConfig = require(ReplicatedStorage:WaitForChild("Modules"):WaitForChild("GameConfig"))

type EnemyConfig = GameConfig.EnemyConfig

export type Reward = { Gold: number, Score: number }

export type Share<P> = { Player: P, Gold: number, Score: number }

export type AntiFarm = {
	-- Devolve true se o abate conta; false se passou do limite no mesmo alvo dentro da janela.
	Register: (self: AntiFarm, killerId: number, victimId: number, now: number) -> boolean,
	Forget: (self: AntiFarm, userId: number) -> (),
}

local RewardService = {}

local function round(n: number): number
	return math.floor(n + 0.5)
end

-- Ouro e pontos de um inimigo, escalados pela onda em que ele nasceu. O chefe leva o bônus por cima.
function RewardService.EnemyReward(cfg: EnemyConfig, wave: number): Reward
	local R = GameConfig.Rewards
	local mult = 1 + math.max(0, wave - 1) * GameConfig.Waves.RewardScalingPerWave
	local gold = cfg.GoldReward
	local score = cfg.ScoreReward
	if cfg.IsBoss then
		gold += R.BossBonusGold
		score += R.BossBonusScore
	end
	return { Gold = round(gold * mult), Score = round(score * mult) }
end

-- Prêmio por limpar a onda `wave`.
function RewardService.WaveClear(wave: number): Reward
	local R = GameConfig.Rewards
	return {
		Gold = R.WaveClearGoldBase + wave * R.WaveClearGoldPerWave,
		Score = R.WaveClearScoreBase + wave * R.WaveClearScorePerWave,
	}
end

function RewardService.PvPKill(): Reward
	local R = GameConfig.Rewards
	return { Gold = R.PvPKillGold, Score = R.PvPKillScore }
end

function RewardService.PvPWin(): Reward
	local R = GameConfig.Rewards
	return { Gold = R.PvPWinGold, Score = R.PvPWinScore }
end

-- Divide a recompensa de um abate: quem deu o golpe final leva tudo; quem só ajudou leva
-- `assistFraction` (0 a 1). Genérico no tipo do jogador para rodar em teste com qualquer valor.
function RewardService.SplitKill<P>(killer: P?, contributors: { P }, reward: Reward, assistFraction: number): { Share<P> }
	local shares: { Share<P> } = {}
	local seen: { [P]: boolean } = {}
	if killer ~= nil then
		local k = killer :: P
		seen[k] = true
		table.insert(shares, { Player = k, Gold = reward.Gold, Score = reward.Score })
	end
	local assistGold = round(reward.Gold * assistFraction)
	local assistScore = round(reward.Score * assistFraction)
	for _, other in contributors do
		if not seen[other] then
			seen[other] = true
			table.insert(shares, { Player = other, Gold = assistGold, Score = assistScore })
		end
	end
	return shares
end

-- Contador de abates repetidos (matador → alvo). Do (maxKills + 1)º abate dentro de `window`
-- segundos em diante, Register devolve false: ninguém ganha nada até os mais antigos saírem da janela.
function RewardService.NewAntiFarm(window: number, maxKills: number): AntiFarm
	local history: { [string]: { number } } = {}

	local function register(_self: AntiFarm, killerId: number, victimId: number, now: number): boolean
		local key = tostring(killerId) .. ":" .. tostring(victimId)
		local kept: { number } = {}
		local old = history[key]
		if old then
			for _, t in old do
				if now - t <= window then
					table.insert(kept, t)
				end
			end
		end
		if #kept >= maxKills then
			history[key] = kept
			return false
		end
		table.insert(kept, now)
		history[key] = kept
		return true
	end

	local function forget(_self: AntiFarm, userId: number)
		local mine = tostring(userId)
		for key in history do
			local killer, victim = string.match(key, "^(%d+):(%d+)$")
			if killer == mine or victim == mine then
				history[key] = nil
			end
		end
	end

	return { Register = register, Forget = forget }
end

return RewardService
