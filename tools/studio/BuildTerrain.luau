--!strict
--[[
	IRONBOUND · BuildTerrain (ferramenta de Studio, Fase 4)

	Roda UMA vez no modo Edit (barra de comandos ou execute_luau) e fica salvo no place.
	Troca o Baseplate cinza por terreno: campo de grama, terra embaixo das arenas e nas
	estradas entre elas, pedras soltas e um anel de colinas (por dentro) e montanhas de
	rocha (por fora) que aparecem por cima dos muros.

	Pode rodar de novo: limpa o terreno e refaz igual (mesma semente).
	As arenas continuam sendo montadas pelo ArenasBuilder quando o jogo começa.
]]

local Workspace = game:GetService("Workspace")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local GameConfig = require(ReplicatedStorage:WaitForChild("Modules"):WaitForChild("GameConfig"))

local terrain = Workspace.Terrain
local rng = Random.new(20261205)

local GRASS = Enum.Material.Grass
local GROUND = Enum.Material.Ground
local ROCK = Enum.Material.Rock
local SLATE = Enum.Material.Slate
local LEAFY = Enum.Material.LeafyGrass

local WORLD = 2048 -- mesmo tamanho do Baseplate padrão
local CENTER = Vector3.new(4, 0, 0) -- meio do caminho entre a arena PvE e a PvP

-- Áreas: centro (x, z) e lado do piso.
local areas = {
	{ center = GameConfig.ArenaPositions.LobbySpawn, size = GameConfig.Arenas.Lobby.Size },
	{ center = GameConfig.ArenaPositions.PvESpawn, size = GameConfig.Arenas.PvE.Size },
	{ center = GameConfig.ArenaPositions.PvPSpawn, size = GameConfig.Arenas.PvP.Size },
}

-- Distância (no plano) até a área mais próxima, contando o tamanho dela.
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

terrain:Clear()
task.wait()

-- O FillBlock arredonda meia célula para cima: um bloco que termina em y = -2 deixa a
-- superfície do terreno em y = 0 (o topo do Baseplate antigo), 1 stud abaixo do piso das arenas.
local SURFACE_FIX = -2

-- 1. Chão: grama com a superfície em y = 0.
terrain:FillBlock(CFrame.new(0, -8 + SURFACE_FIX, 0), Vector3.new(WORLD, 16, WORLD), GRASS)
task.wait()

-- 2. Terra batida embaixo e em volta das arenas e nas estradas entre elas.
for _, area in areas do
	local s = area.size + 24
	terrain:FillBlock(CFrame.new(area.center.X, -2 + SURFACE_FIX, area.center.Z), Vector3.new(s, 4, s), GROUND)
end
local lobby = GameConfig.ArenaPositions.LobbySpawn
local pve = GameConfig.ArenaPositions.PvESpawn
local pvp = GameConfig.ArenaPositions.PvPSpawn
local function road(fromX: number, toX: number)
	local length = math.abs(toX - fromX)
	terrain:FillBlock(CFrame.new((fromX + toX) * 0.5, -2 + SURFACE_FIX, 0), Vector3.new(length, 4, 16), GROUND)
end
road(pve.X, lobby.X)
road(lobby.X, pvp.X)
task.wait()

-- 3. Anel de colinas de grama (elipse: as arenas se espalham no eixo X).
local function ringPoint(angle: number, radiusX: number, radiusZ: number): (number, number)
	return CENTER.X + math.cos(angle) * radiusX, CENTER.Z + math.sin(angle) * radiusZ
end

for i = 1, 40 do
	local angle = (i / 40) * math.pi * 2 + rng:NextNumber(-0.05, 0.05)
	local x, z = ringPoint(angle, rng:NextNumber(380, 430), rng:NextNumber(250, 290))
	local r = rng:NextNumber(55, 100)
	local y = -r * 0.5 + rng:NextNumber(-8, 8)
	terrain:FillBall(Vector3.new(x, y, z), r, GRASS)
	if i % 3 == 0 then
		-- afloramento de rocha saindo da colina
		local rx, rz = ringPoint(angle + rng:NextNumber(-0.04, 0.04), rng:NextNumber(400, 440), rng:NextNumber(270, 300))
		terrain:FillBall(Vector3.new(rx, y + r * 0.35, rz), r * rng:NextNumber(0.35, 0.5), ROCK)
	end
	if i % 8 == 0 then
		task.wait()
	end
end

-- 4. Montanhas de rocha atrás das colinas.
for i = 1, 30 do
	local angle = (i / 30) * math.pi * 2 + rng:NextNumber(-0.06, 0.06)
	local x, z = ringPoint(angle, rng:NextNumber(560, 680), rng:NextNumber(430, 540))
	local r = rng:NextNumber(110, 170)
	local y = -r * 0.35 + rng:NextNumber(-10, 15)
	terrain:FillBall(Vector3.new(x, y, z), r, ROCK)
	terrain:FillBall(Vector3.new(x, y + r * 0.55, z), r * rng:NextNumber(0.4, 0.55), SLATE)
	-- pé da montanha com grama
	terrain:FillBall(Vector3.new(x * 0.93, -r * 0.55, z * 0.93), r * 0.8, GRASS)
	if i % 6 == 0 then
		task.wait()
	end
end

-- 5. Pedras soltas e moitas no campo, longe das arenas e das estradas.
local placed = 0
local tries = 0
while placed < 45 and tries < 600 do
	tries += 1
	local x = rng:NextNumber(-330, 330)
	local z = rng:NextNumber(-220, 220)
	if clearance(x, z) > 14 and math.abs(z) > 14 then
		local r = rng:NextNumber(2.5, 7)
		local material = if rng:NextNumber() < 0.6 then ROCK else LEAFY
		terrain:FillBall(Vector3.new(x, -r * 0.35, z), r, material)
		placed += 1
	end
end

local baseplate = Workspace:FindFirstChild("Baseplate")
if baseplate and baseplate:IsA("BasePart") then
	baseplate:Destroy()
end

print(string.format("[BuildTerrain] terreno pronto (%d pedras/moitas)", placed))
