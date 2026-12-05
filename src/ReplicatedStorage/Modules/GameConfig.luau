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
	Color: Color3, -- cor da classe: estandartes do Lobby e cartões do HUD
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
	BlocksFrontal: boolean?, -- bloqueia golpes leves vindos de frente
	Scale: number?, -- tamanho do corpo em relação a um avatar clássico (padrão 1)
	IsBoss: boolean?,
}

-- Pose do braço da arma, em graus (Fase 4). O Assassino espelha a mesma pose no braço esquerdo.
export type WeaponPose = {
	Pitch: number, -- ergue o braço à frente (0 = braço caído)
	Yaw: number, -- leva o braço para dentro do corpo (+) ou para fora (-)
	Roll: number, -- gira o braço no próprio eixo
	Elbow: number, -- dobra o cotovelo (só avatar R15)
	Grip: { number }, -- {x, y, z}: gira a arma dentro da mão; x inclina a ponta para cima/para trás
}

-- Aparência da arma de cada classe (Fase 4). Nada aqui muda dano, alcance, hitbox ou tempo de golpe.
export type WeaponVisual = {
	Scale: number, -- tamanho da arma: multiplica o modelo em ServerStorage.IronboundAssets.Weapons
	GripSlide: number, -- studs: desliza a arma na mão (+ = a mão segura mais perto do fim do cabo)
	Idle: WeaponPose, -- pose parada
	SwingWeight: number, -- amplitude dos golpes: 1 = normal, mais que 1 = arco maior e mais pesado
	SwingKeepsIdleGrip: boolean, -- true: golpeia sem trocar a pegada (adagas invertidas do Assassino)
	LagFrequency: number, -- Hz da "mola" da arma: menor = arma mais pesada, atrasa e passa mais do ponto
	LagDamping: number, -- 0 a 1: menor = balança mais antes de parar
	WhooshPitch: number, -- tom do som do golpe no ar (menor = mais grave)
}

-- Entrada do sorteio de inimigos de cada onda (Fase 3).
export type WavePoolEntry = {
	EnemyId: string,
	MinWave: number, -- primeira onda em que o inimigo pode nascer
	Weight: number, -- peso do sorteio na MinWave
	WeightPerWave: number, -- quanto o peso muda a cada onda depois da MinWave (mínimo 0,5)
}

-- Um golpe de inimigo. A IA sorteia entre os golpes do inimigo pelo Weight.
-- Windup ≈ 47% do total (Windup + Recovery): a animação do cliente assume essa proporção.
export type EnemyAttackProfile = {
	Name: string,
	Weight: number,
	DamageMultiplier: number, -- sobre o dano do inimigo já escalado pela onda
	Windup: number, -- segundos entre o início do golpe e o dano (janela de esquiva e parry)
	Recovery: number, -- segundos de recuperação depois do dano
	RadiusBonus: number, -- somado ao AttackRange para formar o raio do golpe
	MinDot: number, -- cone do golpe (-1 = círculo completo)
	Knockback: number?,
	Heavy: boolean?,
	Shockwave: boolean?, -- desenha o anel de impacto no chão
}

local CLASSES: { [string]: ClassConfig } = {
	Knight = {
		Id = "Knight",
		DisplayName = "Cavaleiro",
		Role = "Tanque",
		Color = Color3.fromRGB(58, 98, 170),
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
		ParryCallout = "Golpe aparado!", -- "Lâmina desviada!" é barrada pelo filtro de texto da voz
		GuardBreakCallout = "Tua guarda caiu!",
	},
	Berserker = {
		Id = "Berserker",
		DisplayName = "Berserker",
		Role = "Dano Pesado",
		Color = Color3.fromRGB(150, 44, 52),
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
		Color = Color3.fromRGB(112, 70, 190),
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
		Color = Color3.fromRGB(186, 118, 54),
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
		Scale = 1.15,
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
		Scale = 1.8,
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
		Scale = 2.6, -- mais que isso e a diferença de altura entre os centros estoura Combat.HitVerticalReach
		IsBoss = true,
	},
}

local GameConfig = {}

GameConfig.DefaultClass = "Knight"
GameConfig.DefaultMode = "Lobby" -- modos: "Lobby", "PvE", "PvP"
-- Cor de cada modo: plataformas de nascimento (ArenasBuilder) e botões/etiquetas do HUD.
GameConfig.ModeColors = {
	Lobby = Color3.fromRGB(90, 145, 210),
	PvE = Color3.fromRGB(110, 190, 120),
	PvP = Color3.fromRGB(220, 140, 50),
} :: { [string]: Color3 }
GameConfig.ClassOrder = { "Knight", "Berserker", "Assassin", "Barbarian" }
GameConfig.Classes = CLASSES
GameConfig.Enemies = ENEMIES
GameConfig.BossId = "FlameDemonBoss"

-- Posições e tempos do mundo (nomes mantidos do pacote original).
-- Os três pontos são os CENTROS das áreas (x e z valem; a altura vem de Arenas.GroundY).
GameConfig.ArenaPositions = {
	LobbySpawn = Vector3.new(0, 6, 0),
	PvESpawn = Vector3.new(-140, 6, 0),
	PvPSpawn = Vector3.new(160, 6, 0),
	TransitionTimeout = 8, -- quem morre no PvE volta ao Lobby depois de tantos segundos
	NextWaveDelay = 8, -- pausa entre o fim de uma onda e a seguinte
	BossEveryNWaves = 5,
}

-- Geometria das áreas construídas pelo ArenasBuilder (Fase 3).
GameConfig.Arenas = {
	GroundY = 1, -- altura do topo dos pisos (o Baseplate padrão termina em y = 0)
	Lobby = { Size = 64, WallHeight = 12 },
	PvE = { Size = 120, WallHeight = 11 },
	PvP = { Size = 96, WallHeight = 14 },
}

-- Tags (CollectionService) dos pontos de nascimento: quem monta uma arena à mão no Studio
-- só precisa marcar os próprios pontos com estas tags.
GameConfig.Tags = {
	LobbySpawn = "Ironbound_LobbySpawn",
	PvESpawn = "Ironbound_PvESpawn",
	PvPSpawn = "Ironbound_PvPSpawn",
	EnemySpawn = "Ironbound_EnemySpawn",
}

GameConfig.Waves = {
	BaseEnemyCount = 3, -- inimigos por onda = min(MaxEnemyCount, BaseEnemyCount + número da onda)
	MaxEnemyCount = 10,
	HealthScalingPerWave = 0.14, -- +14% de vida por onda
	DamageScalingPerWave = 0.08, -- +8% de dano por onda
	ExtraPlayerCount = 2, -- +2 inimigos por jogador além do primeiro
	ExtraPlayerHealth = 0.25, -- +25% de vida por jogador além do primeiro
	MaxAlive = 16, -- teto de inimigos vivos ao mesmo tempo
	StartDelay = 4, -- primeira onda: segundos depois de o primeiro jogador entrar
	SpawnInterval = 0.35, -- intervalo entre os nascimentos de uma mesma onda
	BossEscort = 4, -- acompanhantes do chefe nas ondas de chefe
	ResetGrace = 6, -- sem nenhum jogador vivo nesse tempo, a partida reinicia na onda 1
	RewardScalingPerWave = 0.06, -- +6% de ouro e pontos por onda
	CorpseLifetime = 3, -- segundos até o corpo do inimigo sumir
	NameplateDistance = 80, -- distância máxima em que a barrinha de vida do inimigo aparece
	Pool = {
		{ EnemyId = "SkeletonSoldier", MinWave = 1, Weight = 6, WeightPerWave = -0.4 },
		{ EnemyId = "ShieldedSoldier", MinWave = 2, Weight = 3, WeightPerWave = 0.1 },
		{ EnemyId = "BlackArmoredKnight", MinWave = 3, Weight = 2, WeightPerWave = 0.35 },
		{ EnemyId = "FacelessGiant", MinWave = 4, Weight = 1, WeightPerWave = 0.3 },
	} :: { WavePoolEntry },
}

-- Inteligência dos inimigos (EnemyAI). Tempos em segundos, distâncias em studs.
GameConfig.EnemyAI = {
	TickInterval = 0.2, -- de quanto em quanto tempo a IA decide
	RetargetInterval = 0.6,
	RetargetBias = 0.75, -- só troca de alvo se o novo estiver a menos de 75% da distância do atual
	MaxAttackersPerTarget = 3, -- quantos inimigos atacam o mesmo jogador ao mesmo tempo; o resto espera
	HoldDistanceBonus = 3.5, -- quem espera fica a AttackRange + isto
	ApproachFactor = 0.85, -- para de andar ao chegar a 85% do alcance de ataque
	AttackJitter = 0.35, -- atraso aleatório (0 a isto) entre um golpe e o próximo
	SeparationRadius = 5, -- inimigos mais perto que isto se afastam uns dos outros
	SeparationWeight = 1.8,
	PathInterval = 1.25, -- intervalo mínimo entre dois cálculos de caminho do mesmo inimigo
	PathMaxPerTick = 2, -- cálculos de caminho permitidos por rodada da IA (todos os inimigos juntos)
	WaypointReach = 3.5,
	StuckTime = 1.2, -- sem sair do lugar por tanto tempo, pula e recalcula o caminho
	StuckDistance = 1,
	FallY = -30, -- abaixo desta altura o inimigo é eliminado
	BossEnrageHealth = 0.5, -- o chefe enfurece abaixo de 50% da vida
	BossEnrageCooldown = 0.7, -- multiplica o intervalo entre golpes
	BossEnrageDamage = 1.15,
}

-- Golpes de cada inimigo (a IA sorteia pelo Weight). Veja EnemyAttackProfile.
GameConfig.EnemyAttacks = {
	SkeletonSoldier = {
		{ Name = "Corte", Weight = 1, DamageMultiplier = 1, Windup = 0.5, Recovery = 0.55, RadiusBonus = 0.8, MinDot = 0.3 },
	},
	ShieldedSoldier = {
		{ Name = "Escudada", Weight = 1, DamageMultiplier = 1, Windup = 0.6, Recovery = 0.7, RadiusBonus = 0.8, MinDot = 0.3, Knockback = 26 },
	},
	BlackArmoredKnight = {
		{ Name = "Corte rápido", Weight = 3, DamageMultiplier = 0.9, Windup = 0.4, Recovery = 0.5, RadiusBonus = 1, MinDot = 0.25 },
		{ Name = "Golpe pesado", Weight = 2, DamageMultiplier = 1.5, Windup = 0.75, Recovery = 0.8, RadiusBonus = 1.2, MinDot = 0.2, Heavy = true },
	},
	FacelessGiant = {
		{ Name = "Pancada", Weight = 1, DamageMultiplier = 1, Windup = 0.8, Recovery = 0.9, RadiusBonus = 1.5, MinDot = 0, Heavy = true, Knockback = 40 },
	},
	FlameDemonBoss = {
		{ Name = "Varredura", Weight = 3, DamageMultiplier = 0.8, Windup = 0.5, Recovery = 0.6, RadiusBonus = 2, MinDot = -0.2 },
		{ Name = "Espadada flamejante", Weight = 2, DamageMultiplier = 1.4, Windup = 0.85, Recovery = 0.9, RadiusBonus = 1.5, MinDot = 0.1, Heavy = true },
		{
			Name = "Impacto no chão",
			Weight = 2,
			DamageMultiplier = 1.2,
			Windup = 1,
			Recovery = 1.1,
			RadiusBonus = 4,
			MinDot = -1,
			Heavy = true,
			Shockwave = true,
			Knockback = 48,
		},
	},
} :: { [string]: { EnemyAttackProfile } }

-- PvP (Fase 3).
GameConfig.PvP = {
	RespawnDelay = 2.5, -- renascimento rápido de propósito
	KillsToWin = 10, -- quem chega a tantos abates numa rodada vence e leva PvPWins
	RoundResetDelay = 5, -- pausa antes de zerar o placar da rodada
	LeaveLockSeconds = 8, -- depois de apanhar de outro jogador, não dá para fugir para o Lobby por este tempo
}

-- Nascimento e troca de modo (SpawnService).
GameConfig.Spawning = {
	JoinWaitTimeout = 45, -- espera pelos dados do jogador antes de largá-lo no Lobby assim mesmo
	LobbyRespawnDelay = 2, -- quem cai no Lobby (ou some do mapa) renasce depois de tantos segundos
	ModeChangeCooldown = 1, -- tempo mínimo entre duas trocas de modo do mesmo jogador
	FarSnapDistance = 30, -- se o personagem nasceu mais longe que isto do ponto escolhido, é levado até ele
	SpawnJitter = 8, -- no PvP, "sorte" somada à distância dos inimigos para o ponto não ser sempre o mesmo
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

-- Armas na mão (Fase 4): tamanho, pose parada e peso do golpe de cada classe. Só aparência.
-- O servidor (WeaponVisualsServer) usa Scale, GripSlide, GripTilt e o rastro; o cliente
-- (CombatClient) usa as poses, a mola e o som. Ângulos em graus.
GameConfig.WeaponVisuals = {
	GripTilt = 25, -- inclinação da arma na mão durante o golpe (todas as classes)
	TrailLifetime = 0.16, -- segundos que o rastro da lâmina fica no ar
	TrailTransparency = 0.6, -- 0 = opaco, 1 = invisível
	TrailColor = Color3.fromRGB(205, 210, 218), -- rastro claro de aço, sem brilho
	TrailMinSpeed = 7, -- rad/s: o rastro só aparece com a arma rápida no ar
	MaxLag = 35, -- graus: o máximo que a arma atrasa ou passa em relação ao braço
	FloorMargin = 0.35, -- studs: a arma para a esta altura do chão em vez de atravessá-lo
	Classes = {
		-- Espada em guarda, inclinada à frente do corpo.
		Knight = {
			Scale = 1,
			GripSlide = 0,
			Idle = { Pitch = 20, Yaw = 15, Roll = 0, Elbow = 70, Grip = { 10, 12, 0 } },
			SwingWeight = 1,
			SwingKeepsIdleGrip = false,
			LagFrequency = 4.5,
			LagDamping = 0.55,
			WhooshPitch = 1.05,
		},
		-- Machado apoiado no ombro, cabeça atrás das costas. Maior que a espada (5,3 contra 4,8 studs).
		Berserker = {
			Scale = 1.15,
			GripSlide = 0,
			Idle = { Pitch = 25, Yaw = 0, Roll = 0, Elbow = 115, Grip = { 75, 0, 0 } },
			SwingWeight = 1.12,
			SwingKeepsIdleGrip = false,
			LagFrequency = 3,
			LagDamping = 0.42,
			WhooshPitch = 0.8,
		},
		-- Adagas em pegada invertida, punhos erguidos à frente do peito.
		Assassin = {
			Scale = 1,
			GripSlide = 0,
			Idle = { Pitch = 30, Yaw = -10, Roll = -15, Elbow = 100, Grip = { 185, 0, 0 } },
			SwingWeight = 0.9,
			SwingKeepsIdleGrip = true,
			LagFrequency = 7,
			LagDamping = 0.7,
			WhooshPitch = 1.25,
		},
		-- Maça em pé ao lado do corpo, cabeça de espinhos para cima.
		Barbarian = {
			Scale = 1,
			GripSlide = 0,
			Idle = { Pitch = 10, Yaw = -8, Roll = 0, Elbow = 90, Grip = { 58, 0, 0 } },
			SwingWeight = 1.08,
			SwingKeepsIdleGrip = false,
			LagFrequency = 3.4,
			LagDamping = 0.45,
			WhooshPitch = 0.85,
		},
	} :: { [string]: WeaponVisual },
}

GameConfig.Rewards = {
	PvPKillGold = 35,
	PvPKillScore = 120,
	PvPWinGold = 150, -- bônus de quem vence a rodada
	PvPWinScore = 500,
	PvEAssistFraction = 0.5, -- quem ajudou a matar (sem dar o golpe final) leva 50%
	WaveClearGoldBase = 20, -- ouro por onda concluída = base + onda × por onda
	WaveClearGoldPerWave = 5,
	WaveClearScoreBase = 100,
	WaveClearScorePerWave = 25,
	BossBonusGold = 150, -- bônus extra por derrotar o chefe, somado à recompensa dele
	BossBonusScore = 500,
	AntiFarmWindow = 90, -- segundos
	AntiFarmMaxKills = 3, -- do 4º abate do mesmo alvo em 90 s em diante, o PvP não rende nada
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
-- Whoosh: a arma cortando o ar no golpe (o tom muda por classe em WeaponVisuals.WhooshPitch).
GameConfig.SoundNames = { "HitLight", "HitHeavy", "Block", "Parry", "GuardBreak", "Dash", "Skill", "Death", "Whoosh" }

-- Falas das classes: Voice_<Classe>_<Evento>, por exemplo Voice_Knight_Parry. O texto de cada
-- uma é o SkillCallout / ParryCallout / GuardBreakCallout da classe, e sempre aparece no balão.
-- O som vem, nesta ordem: do áudio enviado no SoundBank (Sound com esse nome e SoundId); senão,
-- da voz em português da própria Roblox (ClassVoice abaixo); se a Roblox recusar o pedido, só balão.
GameConfig.VoiceEvents = { "Skill", "Parry", "GuardBreak" }

function GameConfig.VoiceName(classId: string, event: string): string
	return "Voice_" .. classId .. "_" .. event
end

function GameConfig.VoiceText(cls: ClassConfig, event: string): string
	if event == "Skill" then
		return cls.SkillCallout
	elseif event == "Parry" then
		return cls.ParryCallout
	elseif event == "GuardBreak" then
		return cls.GuardBreakCallout
	end
	return ""
end

-- Voz gerada pela Roblox (AudioTextToSpeech) no aparelho de cada jogador, guardada depois da
-- primeira vez. A Roblox limita os pedidos por minuto (1 + 6 por jogador no servidor), então
-- cada jogador já prepara as 3 falas da própria classe ao escolhê-la.
GameConfig.ClassVoice = {
	VoiceId = "1001", -- "Portuguese male" na lista de vozes da Roblox
	Volume = 1, -- de 0 a 3
	FullVolumeDistance = 12, -- até aqui (em studs) a fala sai com volume cheio
	MaxDistance = 150, -- daqui para frente, muda (o servidor manda a fala até 160 studs)
	LateLimit = 0.8, -- fala que demorou mais que isso (s) para ficar pronta é pulada
	RequestGap = 0.3, -- intervalo entre pedidos (s): a Roblox recusa mais de 4 por segundo
	RetryAfter = 20, -- depois de um pedido recusado, espera isso (s) para tentar de novo
	-- Pitch em semitons (-12 a 12) e Speed (0,5 a 2) mudam o timbre de cada classe.
	Styles = {
		Knight = { Pitch = 0, Speed = 1 }, -- firme
		Berserker = { Pitch = -3, Speed = 1.05 }, -- grave e afobado
		Assassin = { Pitch = 2, Speed = 1.12 }, -- leve e rápido
		Barbarian = { Pitch = -1.5, Speed = 0.9 }, -- rouco e pesado
	} :: { [string]: { Pitch: number, Speed: number } },
}

function GameConfig.GetClass(classId: unknown): ClassConfig
	if type(classId) == "string" then
		local cfg = CLASSES[classId]
		if cfg then
			return cfg
		end
	end
	return CLASSES.Knight
end

function GameConfig.GetWeaponVisual(classId: unknown): WeaponVisual
	local classes = GameConfig.WeaponVisuals.Classes
	return classes[GameConfig.GetClass(classId).Id] or classes.Knight
end

function GameConfig.IsValidClass(classId: unknown): boolean
	return type(classId) == "string" and CLASSES[classId] ~= nil
end

function GameConfig.IsValidMode(mode: unknown): boolean
	return mode == "Lobby" or mode == "PvE" or mode == "PvP"
end

return GameConfig
