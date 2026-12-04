--!strict
--[[
	IRONBOUND · WaveLogic (ModuleScript)
	ServerScriptService.World.WaveLogic

	Contas das ondas, sem tocar em nenhuma instância: quantos inimigos, com quanta vida e dano,
	e qual inimigo sorteia. Fica separado do WaveManager para poder ser testado sozinho
	(o sorteio recebe a função de aleatoriedade, então um teste passa uma sequência fixa).

	API: IsBossWave, Plan, HealthMultiplier, DamageMultiplier, PickWeighted, PickEnemyId
]]

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local GameConfig = require(ReplicatedStorage:WaitForChild("Modules"):WaitForChild("GameConfig"))

export type WavePlan = {
	Wave: number,
	Boss: boolean,
	Regular: number, -- inimigos comuns (nas ondas de chefe, os acompanhantes)
	Total: number, -- Regular + chefe
}

local WaveLogic = {}

function WaveLogic.IsBossWave(wave: number): boolean
	return wave > 0 and wave % GameConfig.ArenaPositions.BossEveryNWaves == 0
end

-- Quantos inimigos a onda tem, já contando o reforço por jogador e o teto de vivos.
function WaveLogic.Plan(wave: number, playerCount: number): WavePlan
	local W = GameConfig.Waves
	local players = math.max(1, math.floor(playerCount))
	local extra = W.ExtraPlayerCount * (players - 1)
	local boss = WaveLogic.IsBossWave(wave)
	local regular: number
	if boss then
		regular = W.BossEscort + extra
	else
		regular = math.min(W.MaxEnemyCount, W.BaseEnemyCount + wave) + extra
	end
	local cap = W.MaxAlive - (if boss then 1 else 0)
	regular = math.max(0, math.min(regular, cap))
	return {
		Wave = wave,
		Boss = boss,
		Regular = regular,
		Total = regular + (if boss then 1 else 0),
	}
end

-- Multiplicador de vida: sobe com a onda e com o número de jogadores.
function WaveLogic.HealthMultiplier(wave: number, playerCount: number): number
	local W = GameConfig.Waves
	local players = math.max(1, math.floor(playerCount))
	return (1 + math.max(0, wave - 1) * W.HealthScalingPerWave) * (1 + W.ExtraPlayerHealth * (players - 1))
end

function WaveLogic.DamageMultiplier(wave: number): number
	return 1 + math.max(0, wave - 1) * GameConfig.Waves.DamageScalingPerWave
end

-- Sorteio por peso. Devolve o índice escolhido (0 se a lista é vazia ou só tem pesos zerados).
-- `rng` devolve um número em [0, 1): em jogo passe math.random; em teste, uma sequência fixa.
function WaveLogic.PickWeighted(weights: { number }, rng: () -> number): number
	local total = 0
	for _, w in weights do
		total += math.max(0, w)
	end
	if total <= 0 then
		return 0
	end
	local roll = rng() * total
	local acc = 0
	for i, w in weights do
		acc += math.max(0, w)
		if roll < acc then
			return i
		end
	end
	return #weights
end

-- Qual inimigo nasce nesta onda. O peso de cada um parte de Weight na MinWave e muda
-- WeightPerWave por onda depois dela (nunca abaixo de 0,5, para ninguém sumir do sorteio).
function WaveLogic.PickEnemyId(wave: number, rng: () -> number): string
	local pool = GameConfig.Waves.Pool
	local ids: { string } = {}
	local weights: { number } = {}
	for _, entry in pool do
		if entry.MinWave <= wave then
			table.insert(ids, entry.EnemyId)
			table.insert(weights, math.max(0.5, entry.Weight + entry.WeightPerWave * (wave - entry.MinWave)))
		end
	end
	local index = WaveLogic.PickWeighted(weights, rng)
	local picked = ids[index]
	if picked then
		return picked
	end
	return pool[1].EnemyId
end

return WaveLogic
