--!strict
--[[
	IRONBOUND · CombatServer (Script)
	ServerScriptService.Combat.CombatServer

	Liga o remote CombatAction ao CombatService. Toda a lógica fica no módulo.
]]

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local CombatService = require(script.Parent:WaitForChild("CombatService"))

CombatService.Start()

local remotes = ReplicatedStorage:WaitForChild("IronboundRemotes")
local actionRemote = remotes:WaitForChild("CombatAction") :: RemoteEvent

actionRemote.OnServerEvent:Connect(function(player: Player, actionName: unknown, payload: unknown)
	CombatService.HandleAction(player, actionName, payload)
end)
