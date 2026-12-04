# IRONBOUND

Jogo de ação medieval no Roblox, em Luau `--!strict`. Os arquivos espelham o Explorer do Studio:

| Arquivo | No Studio |
| --- | --- |
| `src/ReplicatedStorage/Modules/GameConfig.luau` | `ReplicatedStorage.Modules.GameConfig` (ModuleScript) |
| `src/ServerScriptService/Data/PlayerDataService.server.luau` | `ServerScriptService.Data.PlayerDataService` (Script) |

Instâncias sem código, criadas no Studio:

- `ReplicatedStorage.SoundBank`: HitLight, HitHeavy, Block, Parry, GuardBreak, Dash, Skill e Death (ainda sem SoundId)
- `ReplicatedStorage.IronboundRemotes`: SelectClass e SelectMode (RemoteEvents)

O `default.project.json` deixa o projeto pronto para o Rojo, caso um dia você queira sincronizar pelo editor de código.

## Fases

1. Dados e configuração: feita
2. Combate, vozes e armas
3. Arenas, ondas, recompensas e HUD
4. Visual 3D, UI e showcase

## Dados do jogador

- Salva só com `UpdateAsync`, com trava de sessão, autosave a cada 60 s e `BindToClose`.
- Se o carregamento falhar num servidor ao vivo, o jogador é desconectado com aviso, para um perfil zerado não sobrescrever o progresso real.
- No Studio usa o DataStore `IronboundPlayerData_v1_Studio`; ao vivo, `IronboundPlayerData_v1`.
- Place nunca salvo no Roblox roda em modo offline: o jogo funciona, mas nada é salvo.
- `SelectedMode` é só da sessão: todo jogador entra no Lobby.
- A classe só pode ser trocada no Lobby.
