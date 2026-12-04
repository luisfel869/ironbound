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
	StaminaRegenDelay = 0.4, -- a estamina só volta a regenerar 0,4 s depois do último gasto
	PostureDecayPerSecond = 12,

	-- Fase 2
	LightHitDelay = 0.07, -- o golpe leve acerta um instante depois de a arma começar a girar
	HitVerticalReach = 6, -- diferença máxima de altura para um golpe acertar
	ActionTolerance = 0.08, -- o servidor aceita a próxima ação até 0,08 s antes do fim da anterior (latência)
	ActionRateLimit = 30, -- ações por segundo por jogador; o excesso é descartado
	InputBufferWindow = 0.25, -- o cliente guarda o último clique por 0,25 s enquanto a ação anterior termina
	ParryCooldown = 0.7, -- intervalo entre janelas de parry (impede apertar F sem parar)
	ParryPostureRecovery = 30, -- postura que o defensor recupera ao fazer um Parry Perfeito
	DashInvulnerability = 0.2, -- invencibilidade no início do dash
	BlockFrontDot = 0.0, -- bloqueio e parry só valem contra quem está à frente (produto escalar com o olhar)
	GuardBreakHitDamageMultiplier = 0.5, -- o golpe que quebra a guarda causa só metade do dano
	MoveSpeedMultiplier = { -- fração da velocidade de andar em cada estado (o que não está aqui anda a 100%)
		Attacking = 0.65,
		Blocking = 0.55,
		Parrying = 0.55,
		Stunned = 0.15,
		GuardBroken = 0.15,
		Dead = 0,
	} :: { [string]: number },
	HeavyBlockPostureGain = 38, -- postura que quem bloqueia ganha contra um golpe pesado
	SkillBlockPostureGain = 50, -- ...e contra uma habilidade
	FinisherExtraLock = 0.12, -- o 4º golpe do combo prende o atacante um pouco mais
	FinisherStagger = 0.3, -- cambaleio (s) causado pelo 4º golpe
	HeavyStagger = 0.3,
	SkillStagger = 0.45,
	StaggerImmunity = 1.0, -- depois de cambalear, ninguém cambaleia de novo por este tempo
	SpawnInvulnerability = 2, -- invulnerabilidade ao nascer (evita spawn kill no PvP)
	KillCreditWindow = 10, -- o último atacante leva o crédito se a morte vier em até 10 s
	EnemyLightKnockback = 18,
	EnemyHeavyKnockback = 34,
	KnockbackLift = 14, -- impulso para cima do knockback em jogadores (tira o corpo do chão)
	KnockbackDuration = 0.22,
	MoveForcePerMass = 2000, -- força máxima de dash/knockback/investida, por massa. Finita de propósito: força infinita lança o corpo ao bater numa parede ou num inimigo
	FinisherHitDelayExtra = 0.08, -- o 4º golpe demora um pouco mais para acertar (golpe mais pesado)
	StatsPushInterval = 0.1, -- de quanto em quanto tempo estamina/postura vão para os atributos do jogador
	BlockedKnockbackMultiplier = 0.35, -- quem bloqueia só é empurrado um pouco
}

-- Efeitos de impacto no cliente (hitstop, tremor de câmera, mira assistida).
GameConfig.Feedback = {
	Hitstop = { HitLight = 0.03, HitHeavy = 0.06, ParrySuccess = 0.08, Blocked = 0.02 } :: { [string]: number },
	Shake = {
		HitLight = 0.25,
		HitHeavy = 0.55,
		ParrySuccess = 0.65,
		GuardBreak = 0.5,
		Block = 0.18,
		TookHit = 0.35,
		Skill = 0.45,
		Slam = 0.7,
	} :: { [string]: number },
	ShakeDecay = 2.4, -- quanto o tremor perde por segundo
	AimAssistRange = 16, -- studs: alcance da mira assistida (0 desliga)
	AimAssistAngle = 75, -- graus de cada lado do olhar da câmera
	ReplicationRange = 160, -- só quem está a até 160 studs vê golpes e falas dos outros
}

GameConfig.Rewards = {
	PvPKillGold = 35,
	PvPKillScore = 120,
}

-- Quanto tempo cada habilidade prende o personagem (segundos). Padrão: Combat.SkillLock.
GameConfig.SkillLocks = {
	Knight = 0.65,
	Berserker = 0.95,
	Assassin = 0.45,
	Barbarian = 0.6,
} :: { [string]: number }

-- Números de cada habilidade (a lógica fica no CombatServer).
GameConfig.Skills = {
	-- Golpe Quebra-Guarda Arcano: golpe largo à frente que quebra a guarda.
	Knight = { Windup = 0.14, Radius = 9.5, MinDot = 0.15, KnockbackMultiplier = 1.2, BreaksGuard = true },
	-- Salto Esmagador: salta e, ao pousar, golpeia em círculo.
	Berserker = {
		LeapUp = 52,
		LeapForward = 16,
		SlamRadius = 11.5,
		MinAirTime = 0.25,
		MaxAirTime = 1.2,
		KnockbackMultiplier = 1.4,
	},
	-- Avanço Cortante: atravessa 14 studs em 0,16 s, invulnerável, cortando quem estiver no caminho.
	Assassin = { BlinkDistance = 14, BlinkTime = 0.16, SweepRadius = 6.5, KnockbackMultiplier = 1.0 },
	-- Investida Esmagadora: corre à frente empurrando tudo que encontrar.
	Barbarian = { ChargeSpeed = 58, ChargeTime = 0.34, SweepRadius = 6.5, KnockbackMultiplier = 1.5 },
}

-- Nomes esperados no ReplicatedStorage.SoundBank.
GameConfig.SoundNames = { "HitLight", "HitHeavy", "Block", "Parry", "GuardBreak", "Dash", "Skill", "Death" }

-- Vozes opcionais por classe: Voice_<Classe>_<Evento>, por exemplo Voice_Knight_Parry.
-- Sem som cadastrado (SoundId vazio), a fala aparece em texto flutuante.
GameConfig.VoiceEvents = { "Skill", "Parry", "GuardBreak" }

function GameConfig.VoiceName(classId: string, event: string): string
	return "Voice_" .. classId .. "_" .. event
end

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
