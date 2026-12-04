--!strict
--[[
	IRONBOUND · GameConfig (ModuleScript)
	ReplicatedStorage.Modules.GameConfig

	Fonte única dos números do jogo: classes, inimigos, combate, ondas e recompensas.
	Fica no ReplicatedStorage porque servidor e cliente leem daqui; não guarde segredos.
	Para balancear, mude os valores aqui em vez de espalhar constantes pelos scripts.
]]

export type ClassConfig = {
	Id: string,
	DisplayName: string,
	Role: string,
	WeaponName: string,
	MaxHealth: number,
	MaxStamina: number,
	MaxPosture: number,
	WalkSpeed: number,
	DashCooldown: number,
	DashDistance: number,
	DashStaminaCost: number,
	LightStaminaCost: number,
	HeavyStaminaCost: number,
	ParryWindow: number,
	LightDamage: number,
	HeavyDamage: number,
	SkillName: string,
	SkillDamage: number,
	SkillCooldown: number,
	KnockbackForce: number,
	SkillCallout: string,
	ParryCallout: string,
	GuardBreakCallout: string,
}

export type EnemyConfig = {
	Id: string,
	DisplayName: string,
	BaseHealth: number,
	MaxPosture: number,
	Damage: number,
	WalkSpeed: number,
	AttackRange: number,
	AttackCooldown: number,
	GoldReward: number,
	ScoreReward: number,
	BlocksFrontal: boolean?, -- bloqueia golpes leves vindos de frente (Fase 3)
	IsBoss: boolean?,
}

local CLASSES: { [string]: ClassConfig } = {
	Knight = {
		Id = "Knight",
		DisplayName = "Cavaleiro",
		Role = "Tanque",
		WeaponName = "Espada Longa Arcana",
		MaxHealth = 145,
		MaxStamina = 110,
		MaxPosture = 135,
		WalkSpeed = 16,
		DashCooldown = 1.1,
		DashDistance = 14,
		DashStaminaCost = 18,
		LightStaminaCost = 10,
		HeavyStaminaCost = 24,
		ParryWindow = 0.42,
		LightDamage = 22,
		HeavyDamage = 40,
		SkillName = "Golpe Quebra-Guarda Arcano",
		SkillDamage = 58,
		SkillCooldown = 7,
		KnockbackForce = 38,
		SkillCallout = "Pela honra e pelo aço!",
		ParryCallout = "Lâmina desviada!",
		GuardBreakCallout = "Tua guarda caiu!",
	},
	Berserker = {
		Id = "Berserker",
		DisplayName = "Berserker",
		Role = "Dano Pesado",
		WeaponName = "Machado Duplo Pesado",
		MaxHealth = 135,
		MaxStamina = 115,
		MaxPosture = 110,
		WalkSpeed = 17,
		DashCooldown = 1.0,
		DashDistance = 15,
		DashStaminaCost = 18,
		LightStaminaCost = 10,
		HeavyStaminaCost = 24,
		ParryWindow = 0.28,
		LightDamage = 28,
		HeavyDamage = 50,
		SkillName = "Salto Esmagador",
		SkillDamage = 72,
		SkillCooldown = 8,
		KnockbackForce = 56,
		SkillCallout = "Sangue e ruína!",
		ParryCallout = "Sem chance!",
		GuardBreakCallout = "Esmagado!",
	},
	Assassin = {
		Id = "Assassin",
		DisplayName = "Assassino",
		Role = "Agilidade",
		WeaponName = "Adagas Duplas Rúnicas",
		MaxHealth = 105,
		MaxStamina = 130,
		MaxPosture = 90,
		WalkSpeed = 19.5, -- era 21 (nerf de PvP)
		DashCooldown = 0.85, -- era 0.65
		DashDistance = 18,
		DashStaminaCost = 22, -- dash mais caro que o das outras classes
		LightStaminaCost = 12,
		HeavyStaminaCost = 24,
		ParryWindow = 0.34,
		LightDamage = 19,
		HeavyDamage = 35,
		SkillName = "Avanço Cortante",
		SkillDamage = 54,
		SkillCooldown = 6,
		KnockbackForce = 26,
		SkillCallout = "Nas sombras!",
		ParryCallout = "Rápido demais!",
		GuardBreakCallout = "Exposto!",
	},
	Barbarian = {
		Id = "Barbarian",
		DisplayName = "Bárbaro",
		Role = "Pressão",
		WeaponName = "Maça com Espinhos",
		MaxHealth = 140,
		MaxStamina = 125,
		MaxPosture = 120,
		WalkSpeed = 17.5,
		DashCooldown = 0.9,
		DashDistance = 16,
		DashStaminaCost = 18,
		LightStaminaCost = 10,
		HeavyStaminaCost = 24,
		ParryWindow = 0.32,
		LightDamage = 24,
		HeavyDamage = 44,
		SkillName = "Investida Esmagadora",
		SkillDamage = 64,
		SkillCooldown = 6.5,
		KnockbackForce = 62,
		SkillCallout = "A terra treme!",
		ParryCallout = "Fúria de pedra!",
		GuardBreakCallout = "Quebrado ao meio!",
	},
}

local ENEMIES: { [string]: EnemyConfig } = {
	SkeletonSoldier = {
		Id = "SkeletonSoldier",
		DisplayName = "Soldado Esqueleto",
		BaseHealth = 70,
		MaxPosture = 60,
		Damage = 12,
		WalkSpeed = 14,
		AttackRange = 5.5,
		AttackCooldown = 1.5,
		GoldReward = 15,
		ScoreReward = 50,
	},
	ShieldedSoldier = {
		Id = "ShieldedSoldier",
		DisplayName = "Soldado com Escudo",
		BaseHealth = 110,
		MaxPosture = 120,
		Damage = 15,
		WalkSpeed = 12,
		AttackRange = 5.5,
		AttackCooldown = 1.8,
		GoldReward = 25,
		ScoreReward = 85,
		BlocksFrontal = true,
	},
	BlackArmoredKnight = {
		Id = "BlackArmoredKnight",
		DisplayName = "Cavaleiro de Armadura Negra",
		BaseHealth = 155,
		MaxPosture = 140,
		Damage = 22,
		WalkSpeed = 15,
		AttackRange = 6.5,
		AttackCooldown = 1.6,
		GoldReward = 40,
		ScoreReward = 140,
	},
	FacelessGiant = {
		Id = "FacelessGiant",
		DisplayName = "Gigante Sem Rosto",
		BaseHealth = 220,
		MaxPosture = 180,
		Damage = 28,
		WalkSpeed = 11.5,
		AttackRange = 8.0,
		AttackCooldown = 2.1,
		GoldReward = 65,
		ScoreReward = 220,
	},
	FlameDemonBoss = {
		Id = "FlameDemonBoss",
		DisplayName = "Senhor Demônio Flamejante",
		BaseHealth = 650,
		MaxPosture = 320,
		Damage = 36,
		WalkSpeed = 15.5,
		AttackRange = 9.0,
		AttackCooldown = 1.7,
		GoldReward = 200,
		ScoreReward = 750,
		IsBoss = true,
	},
}

local GameConfig = {}

GameConfig.DefaultClass = "Knight"
GameConfig.DefaultMode = "Lobby" -- modos: "Lobby", "PvE", "PvP"
GameConfig.ClassOrder = { "Knight", "Berserker", "Assassin", "Barbarian" }
GameConfig.Classes = CLASSES
GameConfig.Enemies = ENEMIES
GameConfig.WaveEnemyPool = { "SkeletonSoldier", "ShieldedSoldier", "BlackArmoredKnight", "FacelessGiant" }
GameConfig.BossId = "FlameDemonBoss"

-- Posições e tempos do mundo (nomes mantidos do pacote original).
GameConfig.ArenaPositions = {
	LobbySpawn = Vector3.new(0, 6, 0),
	PvESpawn = Vector3.new(-140, 6, 0),
	PvPSpawn = Vector3.new(160, 6, 0),
	TransitionTimeout = 8,
	NextWaveDelay = 8,
	BossEveryNWaves = 5,
}

GameConfig.Waves = {
	BaseEnemyCount = 3, -- inimigos por onda = min(MaxEnemyCount, BaseEnemyCount + número da onda)
	MaxEnemyCount = 10,
	HealthScalingPerWave = 0.14, -- +14% de vida por onda
	DamageScalingPerWave = 0.08, -- +8% de dano por onda
}

-- Tempos em segundos. Valores do pacote original, só que num lugar só.
GameConfig.Combat = {
	ComboLength = 4,
	ComboResetTime = 1.15,
	ComboFinisherDamageMultiplier = 1.35,
	ComboFinisherKnockbackMultiplier = 1.25,
	LightKnockbackMultiplier = 0.55,
	LightAttackInterval = 0.34,
	LightAttackLock = 0.32,
	LightHitboxRadius = 7.2,
	HeavyAttackInterval = 0.75,
	HeavyAttackLock = 0.55,
	HeavyWindup = 0.18,
	HeavyHitboxRadius = 8.2,
	SkillLock = 0.65,
	DashLock = 0.24,
	DashDuration = 0.22,
	BlockPostureGain = 22,
	ParryAttackerPostureGain = 45,
	ParryStunDuration = 1.15,
	GuardBreakDuration = 1.6,
	GuardBrokenDamageMultiplier = 1.45,
	StaminaRegenPerSecond = 18,
	PostureDecayPerSecond = 12,
}

GameConfig.Rewards = {
	PvPKillGold = 35,
	PvPKillScore = 120,
}

-- Nomes esperados no ReplicatedStorage.SoundBank. Vozes opcionais seguem o padrão
-- Voice_<Classe>_<Skill|Parry|GuardBreak>, por exemplo Voice_Knight_Parry.
GameConfig.SoundNames = { "HitLight", "HitHeavy", "Block", "Parry", "GuardBreak", "Dash", "Skill", "Death" }

function GameConfig.GetClass(classId: unknown): ClassConfig
	if type(classId) == "string" then
		local cfg = CLASSES[classId]
		if cfg then
			return cfg
		end
	end
	return CLASSES.Knight
end

function GameConfig.IsValidClass(classId: unknown): boolean
	return type(classId) == "string" and CLASSES[classId] ~= nil
end

function GameConfig.IsValidMode(mode: unknown): boolean
	return mode == "Lobby" or mode == "PvE" or mode == "PvP"
end

return GameConfig
