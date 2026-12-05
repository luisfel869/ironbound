--!strict
--[[
	IRONBOUND · RigPose (ModuleScript)
	ReplicatedStorage.Modules.RigPose

	Conta compartilhada entre a EnemyFactory (servidor) e o CombatClient para os inimigos com
	corpo de avatar R15 (Fase 4).

	Os avatares gerados descansam em pose "A" (braços abertos para baixo, ~40° do horizontal).
	As poses dos inimigos foram feitas para braço caído ao lado do corpo, como no rig R6 antigo.
	ArmRest devolve a rotação que leva o braço da pose de descanso até "caído" (Rest) e o
	referencial da junta em relação ao tronco (Basis). Com elas, uma pose pensada no referencial
	do tronco (pitch/yaw/roll, como no R6) vira o Transform da junta:

		Transform = Basis⁻¹ · pose · Rest · Basis

	O servidor usa a mesma Rest para encaixar a arma na mão já pensando no braço caído: assim a
	arma fica certa quando o cliente abaixa o braço.

	API: ArmRest, Compose, ARM_OUTWARD
]]

local RigPose = {}

-- Braço "caído" não fica colado no corpo: abre um pouco para não atravessar a armadura.
RigPose.ARM_OUTWARD = math.rad(12)

local function rotationOnly(cf: CFrame): CFrame
	return cf - cf.Position
end

-- Rotação mínima que leva a direção `from` até `to` (ambas unitárias).
local function rotationBetween(from: Vector3, to: Vector3): CFrame
	local axis = from:Cross(to)
	local dot = math.clamp(from:Dot(to), -1, 1)
	if axis.Magnitude < 1e-5 then
		if dot > 0 then
			return CFrame.identity
		end
		return CFrame.fromAxisAngle(Vector3.zAxis, math.pi)
	end
	return CFrame.fromAxisAngle(axis.Unit, math.acos(dot))
end

export type ArmRestInfo = {
	Basis: CFrame, -- rotação da junta (Attachment0) no referencial da peça-mãe
	Rest: CFrame, -- no referencial do tronco: leva o braço da pose de descanso até caído
	Pivot: Vector3, -- posição da junta do ombro no referencial da peça-mãe
	Parent: BasePart, -- peça-mãe da junta (UpperTorso)
}

-- side: "Right" ou "Left". Só para rig R15 com AnimationConstraint; senão devolve nil.
function RigPose.ArmRest(model: Model, side: string): ArmRestInfo?
	local upper = model:FindFirstChild(side .. "UpperArm")
	if not upper or not upper:IsA("BasePart") then
		return nil
	end
	local joint = upper:FindFirstChild(side .. "Shoulder")
	if not joint or not joint:IsA("AnimationConstraint") then
		return nil
	end
	local a0 = joint.Attachment0
	local a1 = joint.Attachment1
	local elbow = upper:FindFirstChild(side .. "ElbowRigAttachment")
	if not a0 or not a1 or not elbow or not elbow:IsA("Attachment") then
		return nil
	end
	local parent = a0:FindFirstAncestorWhichIsA("BasePart")
	if not parent then
		return nil
	end

	local frame = parent.CFrame:ToObjectSpace(a0.WorldCFrame)
	local basis = rotationOnly(frame)
	-- Direção ombro → cotovelo com a junta em repouso (Transform = identidade).
	local local0 = (a1.CFrame:Inverse() * elbow.CFrame).Position
	if local0.Magnitude < 1e-4 then
		return nil
	end
	local dir = basis:VectorToWorldSpace(local0).Unit
	local sign = if side == "Right" then 1 else -1
	local target = Vector3.new(math.sin(RigPose.ARM_OUTWARD) * sign, -math.cos(RigPose.ARM_OUTWARD), 0)
	return {
		Basis = basis,
		Rest = rotationBetween(dir, target),
		Pivot = frame.Position,
		Parent = parent,
	}
end

-- Transform da junta para uma pose `pose` (rotação no referencial do tronco).
function RigPose.Compose(info: ArmRestInfo, pose: CFrame): CFrame
	return info.Basis:Inverse() * pose * info.Rest * info.Basis
end

return RigPose
