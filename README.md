# IRONBOUND

Jogo de ação medieval no Roblox, em Luau `--!strict`. Os arquivos espelham o Explorer do Studio:

| Arquivo | No Studio |
| --- | --- |
| `src/ReplicatedStorage/Modules/GameConfig.luau` | `ReplicatedStorage.Modules.GameConfig` (ModuleScript) |
| `src/ServerScriptService/Data/PlayerDataService.server.luau` | `ServerScriptService.Data.PlayerDataService` (Script) |
| `src/ServerScriptService/Combat/StateMachine.luau` | `ServerScriptService.Combat.StateMachine` (ModuleScript) |
| `src/ServerScriptService/Combat/CombatService.luau` | `ServerScriptService.Combat.CombatService` (ModuleScript) |
| `src/ServerScriptService/Combat/CombatServer.server.luau` | `ServerScriptService.Combat.CombatServer` (Script) |
| `src/ServerScriptService/Combat/WeaponVisualsServer.server.luau` | `ServerScriptService.Combat.WeaponVisualsServer` (Script) |
| `src/StarterPlayer/StarterPlayerScripts/CombatClient.client.luau` | `StarterPlayer.StarterPlayerScripts.CombatClient` (LocalScript) |

Instâncias sem código, criadas no Studio:

- `ReplicatedStorage.SoundBank`: HitLight, HitHeavy, Block, Parry, GuardBreak, Dash, Skill e Death, mais 12 vozes `Voice_<Classe>_<Skill|Parry|GuardBreak>` (todos ainda sem SoundId; sem áudio, a fala aparece em balão de texto)
- `ReplicatedStorage.IronboundRemotes`: SelectClass, SelectMode, CombatAction, CombatFeedback e CombatMove (RemoteEvents)

O `default.project.json` deixa o projeto pronto para o Rojo, caso um dia você queira sincronizar pelo editor de código.

## Fases

1. Dados e configuração: feita
2. Combate, vozes e armas: feita (falta só o seu playtest)
3. Arenas, ondas, recompensas e HUD
4. Visual 3D, UI e showcase

## Controles

| Ação | Teclado e mouse | Controle | Celular |
| --- | --- | --- | --- |
| Golpe leve (combo de 4) | botão esquerdo | X | Atq |
| Golpe pesado | botão direito ou R | Y | Pes |
| Bloquear (segure) | F | B | Def |
| Dash | Q ou Shift esquerdo | R1 | Dash |
| Habilidade da classe | E | A | Hab |

Apertar o bloqueio no instante certo é o Parry Perfeito (a janela muda por classe). O clique feito até 0,25 s antes de a ação anterior terminar fica guardado e sai na hora certa.

## Combate

- O servidor decide tudo: dano, custo de estamina, recargas, estado e quem pode ser acertado. O cliente só pede a ação e manda a direção.
- Bloquear enche a postura (22 num golpe leve, 38 num pesado, 50 numa habilidade). Postura cheia quebra a guarda; a habilidade do Cavaleiro quebra a guarda direto. Guarda quebrada deixa o jogador atordoado e recebendo 45% a mais de dano.
- Parry Perfeito atordoa quem atacou, enche a postura dele e devolve postura a quem defendeu.
- O Dash dá 0,2 s de invencibilidade. Quem nasce fica 2 s invulnerável (evita spawn kill no PvP).
- Hitstop, tremor de câmera, sons, números de dano e falas de classe rodam no cliente. O corpo nunca é ancorado: o hitstop congela só o golpe e as animações.
- O cliente é dono do próprio movimento (dash, pulo do Berserker, investida, knockback). Nos inimigos o servidor aplica a força.
- A força de movimento é finita (`MoveForcePerMass`). Força infinita lançava o corpo contra paredes e inimigos.
- A pose e o golpe do braço funcionam com avatar de rig clássico (Motor6D) e de rig novo (AnimationConstraint).
- Para testar sem Fase 3: registre um alvo com `CombatService.RegisterEnemy(modelo, config)`.

### Limites conhecidos

- Sem compensação de lag.
- A posição vem do cliente: um exploiter consegue se teleportar. O que ele não consegue é causar dano fora do alcance, da frente e das regras do servidor.
- O servidor não confere a distância do Dash.
- Os SoundIds ainda estão vazios: falta colocar áudios reais.
- A recarga da habilidade é por jogador e não zera ao trocar de classe (de propósito, para não dar para burlar).

## Dados do jogador

- Salva só com `UpdateAsync`, com trava de sessão, autosave a cada 60 s e `BindToClose`.
- Se o carregamento falhar num servidor ao vivo, o jogador é desconectado com aviso, para um perfil zerado não sobrescrever o progresso real.
- No Studio usa o DataStore `IronboundPlayerData_v1_Studio`; ao vivo, `IronboundPlayerData_v1`.
- Place nunca salvo no Roblox roda em modo offline: o jogo funciona, mas nada é salvo.
- `SelectedMode` é só da sessão: todo jogador entra no Lobby.
- A classe só pode ser trocada no Lobby.
