--!strict
--[[
	IRONBOUND · SetupSoundBank (ferramenta de Studio, Fase 4)

	Roda no modo Edit. Cria ou acerta os Sounds de ReplicatedStorage.SoundBank: id do áudio,
	volume e alcance. Pode rodar de novo; quem já existe só é atualizado.

	Efeitos: todos da Pro Sound Effects, a biblioteca que a Roblox licenciou para qualquer
	experiência (grátis na Creator Store). O nome original de cada um está no comentário.

	Vozes de classe (Voice_<Classe>_<Evento>): id 0 enquanto não houver áudio próprio enviado.
	Sem áudio, o CombatClient fala com a voz em português da Roblox (GameConfig.ClassVoice);
	pondo um id aqui, esse áudio passa a tocar no lugar dela.

	Onde cada som toca (CombatClient):
	  Whoosh e vozes: presos ao corpo de quem golpeia ou fala (ficam baixos de longe)
	  Death: no ponto onde o corpo caiu
	  os outros: direto no ouvido de quem recebeu o aviso do servidor
]]

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local GameConfig = require(ReplicatedStorage:WaitForChild("Modules"):WaitForChild("GameConfig"))

type Entry = {
	Id: number, -- 0 = sem áudio ainda
	Volume: number,
	Speed: number?, -- tom (1 = o original)
	MaxDistance: number?, -- só vale para som tocado num ponto do mundo
}

-- Volumes acertados pelo pico medido de cada áudio (PlaybackLoudness, que não depende do
-- Volume): o golpe leve, que toca o tempo todo, fica no meio; parry, quebra de guarda e
-- habilidade se destacam; dash e golpe no ar ficam por baixo.
local EFFECTS: { [string]: Entry } = {
	-- Knife Stab 1: estocada curta, 0,55 s (pico 208)
	HitLight = { Id = 9116197520, Volume = 0.9 },
	-- Boom Thump Rattling Impacts Light Crunch 1: baque pesado com estalo, 1,6 s (pico 174)
	HitHeavy = { Id = 9113551773, Volume = 1.1 },
	-- Shield Clang As Hit Metal Sword Hubcap 1: espada batendo no escudo, 0,75 s (pico 700)
	Block = { Id = 9119072660, Volume = 0.35 },
	-- Shield Clang As Hit Metal Sword Hubcap 2: o mesmo escudo com mais eco, tocado mais
	-- agudo que o bloqueio para o parry soar como um tinido limpo, 1,05 s (pico 428)
	Parry = { Id = 9119072674, Volume = 0.75, Speed = 1.2 },
	-- Metal Impact Heavy Clunking Hits Scraping 4: metal pesado batendo e raspando, 0,9 s (pico 679)
	GuardBreak = { Id = 9116673944, Volume = 0.5 },
	-- Whoosh By Fast Airy Swooshing Whipping Thuds 2: passada rápida no ar, 1 s (pico 452)
	Dash = { Id = 9126229255, Volume = 0.35 },
	-- Boom Impact Deep Distant Thumping Hits Booming 1: estrondo grave, 2,9 s (pico 305)
	Skill = { Id = 9125402735, Volume = 0.8 },
	-- Body Fall Heavy Rustle 3: corpo caindo no chão de pedra, 2,4 s (pico 286)
	Death = { Id = 9113470969, Volume = 0.7, MaxDistance = 160 },
	-- Wood Whoosh Slicing Air Quick Swings 4: golpe cortando o ar, 0,55 s (pico 124; o tom
	-- muda por classe em GameConfig.WeaponVisuals.WhooshPitch)
	Whoosh = { Id = 9120972321, Volume = 0.7, MaxDistance = 80 },
}

-- Id do áudio de cada voz, quando houver: VOICES["Voice_Knight_Skill"] = 123456789
local VOICES: { [string]: number } = {}
local VOICE_VOLUME = 0.6
local VOICE_MAX_DISTANCE = 150 -- o servidor só manda a fala para quem está a até 160 studs

local function getBank(): Instance
	local found = ReplicatedStorage:FindFirstChild("SoundBank")
	if found then
		return found
	end
	local folder = Instance.new("Folder")
	folder.Name = "SoundBank"
	folder.Parent = ReplicatedStorage
	return folder
end

local bank = getBank()

local function soundFor(name: string): Sound
	local found = bank:FindFirstChild(name)
	if found and found:IsA("Sound") then
		return found
	end
	local sound = Instance.new("Sound")
	sound.Name = name
	sound.Parent = bank
	return sound
end

local report: { string } = {}

local function apply(name: string, entry: Entry)
	local sound = soundFor(name)
	sound.SoundId = if entry.Id > 0 then "rbxassetid://" .. tostring(entry.Id) else ""
	sound.Volume = entry.Volume
	sound.PlaybackSpeed = entry.Speed or 1
	sound.RollOffMaxDistance = entry.MaxDistance or 10000
	table.insert(report, string.format("%s = %s", name, if entry.Id > 0 then tostring(entry.Id) else "(sem áudio)"))
end

for _, name in GameConfig.SoundNames do
	local entry = EFFECTS[name]
	assert(entry, "SetupSoundBank: falta o áudio de " .. name)
	apply(name, entry)
end

for _, classId in GameConfig.ClassOrder do
	for _, event in GameConfig.VoiceEvents do
		local name = GameConfig.VoiceName(classId, event)
		apply(name, { Id = VOICES[name] or 0, Volume = VOICE_VOLUME, MaxDistance = VOICE_MAX_DISTANCE })
	end
end

return table.concat(report, "\n")
