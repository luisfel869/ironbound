--!strict
--[[
	IRONBOUND · StateMachine (ModuleScript)
	ServerScriptService.Combat.StateMachine

	Estado de combate de UM personagem (jogador ou inimigo). Só o servidor usa.
	Estados: Idle, Attacking, Blocking, Parrying, Stunned, GuardBroken, Dashing, Dead

	Regras
	  • SetState(estado, duração) entra no estado e volta sozinho para Idle depois da duração.
	    Cada mudança invalida o timer anterior, então um timer velho nunca derruba um estado novo.
	  • Stunned e GuardBroken são travados: SetState não entra nem sai deles.
	    Só Interrupt() aplica (ou renova) esses estados, e eles expiram sozinhos.
	  • Dead é final.
	  • OnChanged(função) avisa toda mudança e devolve a função que desliga o aviso.
]]

export type CombatState =
	"Idle"
	| "Attacking"
	| "Blocking"
	| "Parrying"
	| "Stunned"
	| "GuardBroken"
	| "Dashing"
	| "Dead"

type Listener = (newState: CombatState, oldState: CombatState) -> ()

local StateMachine = {}
StateMachine.__index = StateMachine

export type Machine = typeof(setmetatable(
	{} :: {
		CurrentState: CombatState,
		EnteredAt: number,
		ExpiresAt: number, -- quando o estado volta sozinho para Idle (math.huge = sem prazo)
		_token: number,
		_listeners: { Listener },
	},
	StateMachine
))

local LOCKED: { [string]: boolean } = { Stunned = true, GuardBroken = true, Dead = true }

function StateMachine.new(): Machine
	return setmetatable({
		CurrentState = "Idle" :: CombatState,
		EnteredAt = os.clock(),
		ExpiresAt = math.huge,
		_token = 0,
		_listeners = {} :: { Listener },
	}, StateMachine)
end

local function enter(self: Machine, nextState: CombatState, duration: number?): ()
	local oldState = self.CurrentState
	self._token += 1
	local token = self._token
	self.CurrentState = nextState
	self.EnteredAt = os.clock()
	self.ExpiresAt = if duration and duration > 0 then self.EnteredAt + duration else math.huge

	for _, listener in table.clone(self._listeners) do
		task.spawn(listener, nextState, oldState)
	end

	if duration and duration > 0 then
		task.delay(duration, function()
			if self._token == token then
				enter(self, "Idle", nil)
			end
		end)
	end
end

function StateMachine.OnChanged(self: Machine, listener: Listener): () -> ()
	table.insert(self._listeners, listener)
	return function()
		local index = table.find(self._listeners, listener)
		if index then
			table.remove(self._listeners, index)
		end
	end
end

-- Entrada normal (atacar, bloquear, dash...). Recusa se o personagem estiver atordoado,
-- com a guarda quebrada ou morto, e recusa entrar nesses estados (use Interrupt).
function StateMachine.SetState(self: Machine, nextState: CombatState, duration: number?): boolean
	if LOCKED[self.CurrentState] or LOCKED[nextState] then
		return false
	end
	enter(self, nextState, duration)
	return true
end

-- Entrada forçada: atordoar, quebrar a guarda ou matar. Só um personagem morto ignora.
function StateMachine.Interrupt(self: Machine, nextState: CombatState, duration: number?): ()
	if self.CurrentState == "Dead" then
		return
	end
	enter(self, nextState, duration)
end

-- Pode começar um ataque, habilidade ou dash? (parado, bloqueando ou na janela de parry)
-- Com `tolerance`, atacando ou em dash também vale quando faltam no máximo `tolerance`
-- segundos para o fim: a latência da rede não pode derrubar o golpe seguinte do combo.
function StateMachine.CanAct(self: Machine, tolerance: number?): boolean
	local state = self.CurrentState
	if state == "Idle" or state == "Blocking" or state == "Parrying" then
		return true
	end
	if tolerance and (state == "Attacking" or state == "Dashing") then
		return self.ExpiresAt - os.clock() <= tolerance
	end
	return false
end

function StateMachine.CanBlock(self: Machine): boolean
	local state = self.CurrentState
	return state == "Idle" or state == "Blocking" or state == "Parrying"
end

function StateMachine.Destroy(self: Machine): ()
	self._token += 1
	table.clear(self._listeners)
end

return StateMachine
