--!strict
--[[
	IRONBOUND · WeaponVisualsServer (Script)
	ServerScriptService.Combat.WeaponVisualsServer

	Monta a arma da classe escolhida na mão do personagem (só visual, sem colisão).
	- Handle invisível preso à mão por Weld usando o RightGripAttachment.
	- Demais peças presas ao Handle por Weld.
	- Trail ligado só enquanto o atributo CombatState do personagem == "Attacking".
	- Atributo WeaponClass no personagem (o cliente usa para a pose de espera).
]]

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local GameConfig = require(ReplicatedStorage:WaitForChild("Modules"):WaitForChild("GameConfig"))

local WEAPON_NAME = "EquippedIronboundWeapon"
local GRIP_TILT = math.rad(25)

type PartSpec = {
	Name: string,
	Size: Vector3,
	Offset: CFrame, -- relativo ao Handle (lâmina cresce para -Z)
	Color: Color3,
	Material: Enum.Material,
	Shape: Enum.PartType?,
}

type WeaponSpec = {
	Parts: { PartSpec },
	TrailColor: Color3,
	TrailFrom: Vector3, -- relativo ao Handle
	TrailTo: Vector3,
}

local STEEL = Color3.fromRGB(165, 170, 180)
local DARK = Color3.fromRGB(45, 42, 48)
local WOOD = Color3.fromRGB(96, 66, 42)
local GOLD = Color3.fromRGB(205, 165, 70)

local function p(name: string, size: Vector3, offset: CFrame, color: Color3, material: Enum.Material, shape: Enum.PartType?): PartSpec
	return { Name = name, Size = size, Offset = offset, Color = color, Material = material, Shape = shape }
end

local SPECS: { [string]: WeaponSpec } = {
	Knight = {
		Parts = {
			p("Blade", Vector3.new(0.28, 0.55, 4.4), CFrame.new(0, 0, -2.6), Color3.fromRGB(95, 195, 255), Enum.Material.Neon),
			p("Crossguard", Vector3.new(0.3, 0.3, 1.5), CFrame.new(0, 0, -0.3) * CFrame.Angles(0, 0, math.rad(90)), GOLD, Enum.Material.Metal),
			p("Grip", Vector3.new(0.3, 0.3, 0.9), CFrame.new(0, 0, 0.1), DARK, Enum.Material.Fabric),
			p("Pommel", Vector3.new(0.45, 0.45, 0.45), CFrame.new(0, 0, 0.6), GOLD, Enum.Material.Metal, Enum.PartType.Ball),
		},
		TrailColor = Color3.fromRGB(80, 185, 255),
		TrailFrom = Vector3.new(0, 0, -1.0),
		TrailTo = Vector3.new(0, 0, -4.8),
	},
	Berserker = {
		Parts = {
			p("Haft", Vector3.new(0.35, 0.35, 4.2), CFrame.new(0, 0, -1.6), WOOD, Enum.Material.Wood),
			p("AxeHeadA", Vector3.new(0.3, 2.6, 1.3), CFrame.new(0, 1.1, -3.3), Color3.fromRGB(165, 55, 65), Enum.Material.Metal),
			p("AxeHeadB", Vector3.new(0.3, 2.6, 1.3), CFrame.new(0, -1.1, -3.3), Color3.fromRGB(165, 55, 65), Enum.Material.Metal),
			p("Spike", Vector3.new(0.3, 0.3, 0.9), CFrame.new(0, 0, -3.95), STEEL, Enum.Material.Metal),
		},
		TrailColor = Color3.fromRGB(220, 75, 75),
		TrailFrom = Vector3.new(0, 2.3, -3.3),
		TrailTo = Vector3.new(0, -2.3, -3.3),
	},
	Assassin = {
		Parts = {
			p("Blade", Vector3.new(0.2, 0.45, 2.1), CFrame.new(0, 0, -1.55), Color3.fromRGB(155, 95, 255), Enum.Material.Neon),
			p("Guard", Vector3.new(0.25, 0.25, 0.7), CFrame.new(0, 0, -0.45) * CFrame.Angles(0, 0, math.rad(90)), DARK, Enum.Material.Metal),
			p("Grip", Vector3.new(0.25, 0.25, 0.8), CFrame.new(0, 0, 0.05), DARK, Enum.Material.Fabric),
		},
		TrailColor = Color3.fromRGB(145, 85, 255),
		TrailFrom = Vector3.new(0, 0, -0.8),
		TrailTo = Vector3.new(0, 0, -2.6),
	},
	Barbarian = {
		Parts = {
			p("Haft", Vector3.new(0.4, 0.4, 3.6), CFrame.new(0, 0, -1.3), WOOD, Enum.Material.Wood),
			p("MaceHead", Vector3.new(1.5, 1.5, 1.5), CFrame.new(0, 0, -3.3), Color3.fromRGB(150, 155, 165), Enum.Material.Metal, Enum.PartType.Ball),
			p("SpikeUp", Vector3.new(0.35, 0.9, 0.35), CFrame.new(0, 1.0, -3.3), STEEL, Enum.Material.Metal),
			p("SpikeDown", Vector3.new(0.35, 0.9, 0.35), CFrame.new(0, -1.0, -3.3), STEEL, Enum.Material.Metal),
			p("SpikeLeft", Vector3.new(0.9, 0.35, 0.35), CFrame.new(-1.0, 0, -3.3), STEEL, Enum.Material.Metal),
			p("SpikeRight", Vector3.new(0.9, 0.35, 0.35), CFrame.new(1.0, 0, -3.3), STEEL, Enum.Material.Metal),
			p("SpikeTip", Vector3.new(0.35, 0.35, 0.9), CFrame.new(0, 0, -4.1), STEEL, Enum.Material.Metal),
		},
		TrailColor = Color3.fromRGB(245, 175, 75),
		TrailFrom = Vector3.new(0, 1.2, -3.3),
		TrailTo = Vector3.new(0, -1.2, -3.3),
	},
}

local function findHand(character: Model, right: boolean): BasePart?
	local names = if right then { "RightHand", "Right Arm" } else { "LeftHand", "Left Arm" }
	for _, n in names do
		local part = character:FindFirstChild(n)
		if part and part:IsA("BasePart") then
			return part
		end
	end
	return nil
end

local function gripCFrame(hand: BasePart, right: boolean): CFrame
	local att = hand:FindFirstChild(if right then "RightGripAttachment" else "LeftGripAttachment")
	if att and att:IsA("Attachment") then
		return att.CFrame
	end
	return CFrame.new(0, -1, 0) * CFrame.Angles(math.rad(-90), 0, 0)
end

local function ghost(part: BasePart)
	part.CanCollide = false
	part.CanQuery = false
	part.CanTouch = false
	part.Massless = true
	part.CastShadow = false
	part.Anchored = false
end

local function buildOne(container: Model, hand: BasePart, right: boolean, spec: WeaponSpec, suffix: string): { Trail }
	local handle = Instance.new("Part")
	handle.Name = "Handle" .. suffix
	handle.Size = Vector3.new(0.4, 0.4, 0.4)
	handle.Transparency = 1
	ghost(handle)
	handle.CFrame = hand.CFrame
	handle.Parent = container

	local weld = Instance.new("Weld")
	weld.Part0 = hand
	weld.Part1 = handle
	weld.C0 = gripCFrame(hand, right)
	weld.C1 = CFrame.Angles(-GRIP_TILT, 0, 0)
	weld.Parent = handle

	for _, ps in spec.Parts do
		local part = Instance.new("Part")
		part.Name = ps.Name .. suffix
		part.Size = ps.Size
		part.Color = ps.Color
		part.Material = ps.Material
		if ps.Shape then
			part.Shape = ps.Shape
		end
		ghost(part)
		part.CFrame = handle.CFrame * ps.Offset
		part.Parent = container
		local w = Instance.new("Weld")
		w.Part0 = handle
		w.Part1 = part
		w.C0 = ps.Offset
		w.Parent = part
	end

	local a0 = Instance.new("Attachment")
	a0.Name = "TrailStart"
	a0.Position = spec.TrailFrom
	a0.Parent = handle
	local a1 = Instance.new("Attachment")
	a1.Name = "TrailEnd"
	a1.Position = spec.TrailTo
	a1.Parent = handle

	local trail = Instance.new("Trail")
	trail.Name = "WeaponTrail"
	trail.Attachment0 = a0
	trail.Attachment1 = a1
	trail.Lifetime = 0.22
	trail.MinLength = 0.05
	trail.FaceCamera = true
	trail.LightEmission = 0.6
	trail.Color = ColorSequence.new(spec.TrailColor)
	trail.Transparency = NumberSequence.new({
		NumberSequenceKeypoint.new(0, 0.15),
		NumberSequenceKeypoint.new(1, 1),
	})
	trail.Enabled = false
	trail.Parent = handle
	return { trail }
end

local function buildWeapon(character: Model, classId: string)
	local old = character:FindFirstChild(WEAPON_NAME)
	if old then
		old:Destroy()
	end
	local cfg = GameConfig.GetClass(classId)
	local spec = SPECS[cfg.Id]
	local hand = findHand(character, true)
	if not spec or not hand then
		return
	end

	local container = Instance.new("Model")
	container.Name = WEAPON_NAME
	container:SetAttribute("WeaponName", cfg.WeaponName)

	local trails = buildOne(container, hand, true, spec, "")
	if cfg.Id == "Assassin" then
		local left = findHand(character, false)
		if left then
			for _, t in buildOne(container, left, false, spec, "_L") do
				table.insert(trails, t)
			end
		end
	end
	container.Parent = character
	character:SetAttribute("WeaponClass", cfg.Id)

	local function refresh()
		local on = character:GetAttribute("CombatState") == "Attacking"
		for _, t in trails do
			t.Enabled = on
		end
	end
	local conn = character:GetAttributeChangedSignal("CombatState"):Connect(refresh)
	container.Destroying:Once(function()
		conn:Disconnect()
	end)
	refresh()
end

local function watch(player: Player)
	local function onCharacter(character: Model)
		-- espera o rig montar (mãos e attachments)
		character:WaitForChild("Humanoid", 10)
		local hand = character:WaitForChild("RightHand", 3) or character:WaitForChild("Right Arm", 3)
		if not hand then
			return
		end
		task.wait(0.1)
		if character.Parent then
			buildWeapon(character, player:GetAttribute("SelectedClass") :: any)
		end
	end
	player.CharacterAdded:Connect(onCharacter)
	if player.Character then
		task.spawn(onCharacter, player.Character)
	end
	player:GetAttributeChangedSignal("SelectedClass"):Connect(function()
		local char = player.Character
		if char and char.Parent then
			buildWeapon(char, player:GetAttribute("SelectedClass") :: any)
		end
	end)
end

Players.PlayerAdded:Connect(watch)
for _, plr in Players:GetPlayers() do
	watch(plr)
end
