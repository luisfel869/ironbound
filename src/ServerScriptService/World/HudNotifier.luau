--!strict
--[[
	IRONBOUND · HudNotifier (ModuleScript)
	ServerScriptService.World.HudNotifier

	Ponte do servidor para o HUD (IronboundHUD):
	  • mensagens curtas (toasts) pelo RemoteEvent HudMessage — só servidor → cliente;
	  • estado compartilhado (onda, chefe, rodada do PvP) em ReplicatedStorage.IronboundState,
	    como atributos de uma Folder: o cliente só lê.

	O cliente não consegue mandar nada por aqui: o HudMessage não tem OnServerEvent.

	API: Send, SendToMode, SetState, GetState
]]

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local HudNotifier = {}

local STATE_NAME = "IronboundState"
local DEFAULT_DURATION = 4

local function getRemotesFolder(): Folder
	local existing = ReplicatedStorage:FindFirstChild("IronboundRemotes")
	if existing and existing:IsA("Folder") then
		return existing
	end
	local folder = Instance.new("Folder")
	folder.Name = "IronboundRemotes"
	folder.Parent = ReplicatedStorage
	return folder
end

local function getMessageRemote(): RemoteEvent
	local folder = getRemotesFolder()
	local existing = folder:FindFirstChild("HudMessage")
	if existing and existing:IsA("RemoteEvent") then
		return existing
	end
	local remote = Instance.new("RemoteEvent")
	remote.Name = "HudMessage"
	remote.Parent = folder
	return remote
end

local function getStateFolder(): Folder
	local existing = ReplicatedStorage:FindFirstChild(STATE_NAME)
	if existing and existing:IsA("Folder") then
		return existing
	end
	local folder = Instance.new("Folder")
	folder.Name = STATE_NAME
	folder.Parent = ReplicatedStorage
	return folder
end

-- Cria os dois já ao carregar o módulo, para o cliente encontrar tudo logo ao entrar.
local messageRemote = getMessageRemote()
local stateFolder = getStateFolder()

-- kind: "Info" | "Warn" | "Wave" | "Boss" | "Reward" | "Feed" | "Round" | "Death" (o HUD escolhe a cor).
function HudNotifier.Send(player: Player, kind: string, text: string, duration: number?)
	if player.Parent ~= Players then
		return
	end
	messageRemote:FireClient(player, kind, text, duration or DEFAULT_DURATION)
end

-- Manda para todos os jogadores que estão no modo dado ("Lobby", "PvE" ou "PvP").
function HudNotifier.SendToMode(mode: string, kind: string, text: string, duration: number?)
	for _, plr in Players:GetPlayers() do
		if plr:GetAttribute("SelectedMode") == mode then
			messageRemote:FireClient(plr, kind, text, duration or DEFAULT_DURATION)
		end
	end
end

function HudNotifier.SetState(name: string, value: string | number | boolean)
	stateFolder:SetAttribute(name, value)
end

function HudNotifier.GetState(): Folder
	return stateFolder
end

return HudNotifier
