--!strict
--[[
	IRONBOUND · PlaceTrees (ferramenta de Studio, Fase 4)

	Roda no modo Edit depois do BuildTerrain. Espalha árvores (ServerStorage.IronboundAssets.Props:
	OakTree, PineTree e DeadTree) no campo em volta das arenas, em Workspace.Paisagem.
	Pode rodar de novo: apaga a pasta e refaz igual (mesma semente).

	As árvores são só paisagem: ninguém sai das arenas, então elas não colidem nem entram em
	raios (CanCollide, CanQuery e CanTouch desligados).
]]

local Workspace = game:GetService("Workspace")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local ServerStorage = game:GetService("ServerStorage")

local GameConfig = require(ReplicatedStorage:WaitForChild("Modules"):WaitForChild("GameConfig"))

local props = ServerStorage:WaitForChild("IronboundAssets"):WaitForChild("Props")
local rng = Random.new(20261206)

local areas = {
	{ center = GameConfig.ArenaPositions.LobbySpawn, size = GameConfig.Arenas.Lobby.Size },
	{ center = GameConfig.ArenaPositions.PvESpawn, size = GameConfig.Arenas.PvE.Size },
	{ center = GameConfig.ArenaPositions.PvPSpawn, size = GameConfig.Arenas.PvP.Size },
}

local function clearance(x: number, z: number): number
	local best = math.huge
	for _, area in areas do
		local half = area.size * 0.5 + 6
		local dx = math.max(0, math.abs(x - area.center.X) - half)
		local dz = math.max(0, math.abs(z - area.center.Z) - half)
		best = math.min(best, math.sqrt(dx * dx + dz * dz))
	end
	return best
end

local old = Workspace:FindFirstChild("Paisagem")
if old then
	old:Destroy()
end
local folder = Instance.new("Folder")
folder.Name = "Paisagem"

local params = RaycastParams.new()
params.FilterType = Enum.RaycastFilterType.Include
params.FilterDescendantsInstances = { Workspace.Terrain }

local function groundY(x: number, z: number): number?
	local hit = Workspace:Raycast(Vector3.new(x, 300, z), Vector3.new(0, -600, 0), params)
	if hit and hit.Material ~= Enum.Material.Rock and hit.Material ~= Enum.Material.Slate then
		return hit.Position.Y
	end
	return nil -- em cima de pedra não nasce árvore
end

local function plant(name: string, x: number, z: number, height: number): boolean
	local template = props:FindFirstChild(name)
	local y = groundY(x, z)
	if not template or not template:IsA("Model") or not y then
		return false
	end
	local tree = template:Clone()
	local _, size = tree:GetBoundingBox()
	tree:ScaleTo(tree:GetScale() * height / size.Y)
	local box, boxSize = tree:GetBoundingBox()
	local pivotInBox = box:ToObjectSpace(tree:GetPivot())
	-- afunda 0,6 stud para a base não flutuar em ladeira
	local base = CFrame.new(x, y - 0.6, z) * CFrame.Angles(0, rng:NextNumber(0, math.pi * 2), 0)
	tree:PivotTo(base * CFrame.new(0, boxSize.Y * 0.5, 0) * pivotInBox)
	for _, d in tree:GetDescendants() do
		if d:IsA("BasePart") then
			d.Anchored = true
			d.CanCollide = false
			d.CanQuery = false
			d.CanTouch = false
		end
	end
	tree.Parent = folder
	return true
end

-- Bosques: um centro e algumas árvores em volta. Longe das arenas e da estrada.
local planted = 0
local groves = 0
local tries = 0
while groves < 14 and tries < 400 do
	tries += 1
	local cx = rng:NextNumber(-360, 360)
	local cz = rng:NextNumber(-250, 250)
	if clearance(cx, cz) > 40 and math.abs(cz) > 40 then
		groves += 1
		local kind = if rng:NextNumber() < 0.55 then "PineTree" else "OakTree"
		for _ = 1, rng:NextInteger(3, 6) do
			local x = cx + rng:NextNumber(-22, 22)
			local z = cz + rng:NextNumber(-22, 22)
			if clearance(x, z) > 24 and math.abs(z) > 24 then
				local height = if kind == "PineTree" then rng:NextNumber(20, 30) else rng:NextNumber(16, 24)
				if plant(kind, x, z, height) then
					planted += 1
				end
			end
		end
	end
end

-- Árvores secas perto das ruínas (lado de fora dos muros da arena PvE).
local pve = GameConfig.ArenaPositions.PvESpawn
for i = 1, 6 do
	local angle = (i / 6) * math.pi * 2 + rng:NextNumber(-0.3, 0.3)
	local x = pve.X + math.cos(angle) * rng:NextNumber(78, 92)
	local z = pve.Z + math.sin(angle) * rng:NextNumber(78, 92)
	if math.abs(z) > 14 and plant("DeadTree", x, z, rng:NextNumber(12, 18)) then
		planted += 1
	end
end

folder.Parent = Workspace
print(string.format("[PlaceTrees] %d árvores em %d bosques", planted, groves))
