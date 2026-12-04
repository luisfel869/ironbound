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
| `src/ServerScriptService/Combat/RewardService.luau` | `ServerScriptService.Combat.RewardService` (ModuleScript) |
| `src/ServerScriptService/Combat/PvPAndRewardsManager.server.luau` | `ServerScriptService.Combat.PvPAndRewardsManager` (Script) |
| `src/ServerScriptService/World/HudNotifier.luau` | `ServerScriptService.World.HudNotifier` (ModuleScript) |
| `src/ServerScriptService/World/WaveLogic.luau` | `ServerScriptService.World.WaveLogic` (ModuleScript) |
| `src/ServerScriptService/World/SpawnService.luau` | `ServerScriptService.World.SpawnService` (ModuleScript) |
| `src/ServerScriptService/World/EnemyFactory.luau` | `ServerScriptService.World.EnemyFactory` (ModuleScript) |
| `src/ServerScriptService/World/EnemyAI.luau` | `ServerScriptService.World.EnemyAI` (ModuleScript) |
| `src/ServerScriptService/World/ArenasBuilder.server.luau` | `ServerScriptService.World.ArenasBuilder` (Script) |
| `src/ServerScriptService/World/WaveManager.server.luau` | `ServerScriptService.World.WaveManager` (Script) |
| `src/StarterPlayer/StarterPlayerScripts/CombatClient.client.luau` | `StarterPlayer.StarterPlayerScripts.CombatClient` (LocalScript) |
| `src/StarterPlayer/StarterPlayerScripts/IronboundHUD.client.luau` | `StarterPlayer.StarterPlayerScripts.IronboundHUD` (LocalScript) |

Instâncias sem código, criadas no Studio:

- `ReplicatedStorage.SoundBank`: HitLight, HitHeavy, Block, Parry, GuardBreak, Dash, Skill e Death, mais 12 vozes `Voice_<Classe>_<Skill|Parry|GuardBreak>` (todos ainda sem SoundId; sem áudio, a fala aparece em balão de texto)
- `ReplicatedStorage.IronboundRemotes`: SelectClass, SelectMode, CombatAction, CombatFeedback, CombatMove e HudMessage (RemoteEvents; o HudMessage só vai do servidor para o cliente)
- `Players.CharacterAutoLoads` desligado: todo nascimento passa pelo SpawnService
- `ServerStorage.IronboundAssets.Weapons`: os modelos 3D das armas (Fase 4), um Model por classe (`Knight`, `Berserker`, `Assassin`, `Barbarian`). Veja "Armas 3D" abaixo.

Criadas pelos scripts quando o servidor sobe (não precisam existir no Studio): as áreas `Workspace.LobbyArea`, `Workspace.ArenaPvE` e `Workspace.ArenaPvP` (ArenasBuilder), a pasta `Workspace.ActiveEnemies` (EnemyFactory) e a pasta `ReplicatedStorage.IronboundState`, com o estado que o HUD lê (HudNotifier).

O `default.project.json` deixa o projeto pronto para o Rojo, caso um dia você queira sincronizar pelo editor de código.

## Fases

1. Dados e configuração: feita
2. Combate, vozes e armas: feita
3. Arenas, ondas, recompensas e HUD: feita (falta só o seu playtest)
4. Visual 3D, UI e showcase: em andamento (armas 3D feitas)

## Controles

| Ação | Teclado e mouse | Controle | Celular |
| --- | --- | --- | --- |
| Golpe leve (combo de 4) | botão esquerdo | X | Atq |
| Golpe pesado | botão direito ou R | Y | Pes |
| Bloquear (segure) | F | B | Def |
| Dash | Q ou Shift esquerdo | R1 | Dash |
| Habilidade da classe | E | A | Hab |
| Pular | Espaço | L1 | pular |
| Menu do Lobby | M | botão Menu na tela | botão Menu |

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

### Armas 3D

As armas foram geradas pelo gerador 3D do Studio a partir da folha de conceito e ficam em `ServerStorage.IronboundAssets.Weapons`. O `WeaponVisualsServer` copia o modelo da classe e prende na mão. Se o modelo de uma classe faltar, ele monta a arma de blocos de antes.

| Classe | Arma | Peças | Asset gerado |
| --- | --- | --- | --- |
| Cavaleiro | Espada Longa Arcana | Blade, Hilt, BladeGlow (casca Neon), luz azul e faíscas | 73100531305843 |
| Berserker | Machado Duplo Pesado | Mesh | 114971734272409 |
| Assassino | Adagas Duplas Rúnicas (uma em cada mão) | Mesh, luz roxa e brilho das runas | 127334797588133 |
| Bárbaro | Maça com Espinhos (cabeça repintada de ferro escuro) | Mesh | 92570598765786 |

Como cada modelo é montado:

- `Handle`: Part invisível no centro da empunhadura. A lâmina aponta para o -Z do Handle; a largura (guarda, lâminas do machado) fica no eixo Y.
- `TrailStart` e `TrailEnd`: attachments no Handle. O rastro do golpe vai de um ao outro (ao longo da lâmina na espada e na adaga, de lado a lado da cabeça no machado e na maça).
- Luzes e partículas dentro do modelo vão junto para a mão.
- Para mudar o tamanho ou o ponto de pega, mexa no modelo no Studio (Handle e peças juntos). Não precisa mexer no código.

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

## Mundo e modos

- Três áreas montadas em blocos pelo ArenasBuilder: Lobby (placa de treino e estandartes das classes), Arena PvE de ruínas (pilares, arcos, muretas, colunas caídas) e Arena PvP de masmorra (caixotes, pilares, oito pontos de nascimento). Os modelos de verdade vêm na Fase 4.
- Quem decide onde cada um nasce é o servidor (SpawnService). O cliente só pede o modo pelo `SelectMode`; troca proibida é desfeita.
- Todo jogador entra no Lobby. Morreu no PvE: volta ao Lobby em 8 s. Morreu no PvP: renasce no PvP em 2,5 s, no ponto mais longe dos adversários.
- Quem apanhou de outro jogador nos últimos 8 s não consegue sair do PvP.
- Pontos de nascimento são SpawnLocations com as tags de `GameConfig.Tags`: dá para montar uma arena à mão no Studio e só marcar os pontos.

## Ondas (PvE)

- Começa 4 s depois que o primeiro jogador entra no PvE; 8 s de pausa entre ondas.
- Inimigos por onda: 3 + número da onda (máximo 10), +2 por jogador a mais, nunca mais de 16 vivos. Vida +14% e dano +8% por onda; +25% de vida por jogador a mais.
- Sorteio por peso: Soldado Esqueleto desde a onda 1, Soldado com Escudo a partir da 2, Cavaleiro de Armadura Negra da 3, Gigante Sem Rosto da 4.
- A cada 5 ondas: Senhor Demônio Flamejante com 4 acompanhantes, barra própria no HUD e golpe de impacto no chão. Abaixo de 50% da vida ele enfurece: bate 15% mais forte e 30% mais rápido.
- IA única para todos os inimigos (EnemyAI): no máximo 3 atacam o mesmo jogador, os outros esperam em volta; desviam de obstáculos com pathfinding e pulam quando travam.
- Ninguém vivo no PvE por 6 s: a partida volta para a onda 1.

## Recompensas

- Abate no PvE: ouro e pontos do inimigo (+6% por onda). Quem deu o golpe final leva tudo; quem só ajudou leva 50%. O chefe vale 150 de ouro e 500 pontos a mais.
- Onda concluída: 20 + 5 × onda de ouro e 100 + 25 × onda de pontos para quem está vivo. A maior onda concluída vira o recorde (`HighestWave`).
- Abate no PvP: 35 de ouro, 120 pontos e +1 em `PvPKills`, só para quem derrubou.
- Rodada do PvP: o primeiro a 10 abates vence (150 de ouro, 500 pontos, +1 em `PvPWins`); 5 s depois o placar zera. Sair do PvP zera os seus abates da rodada.
- Anti-farm: do 4º abate no mesmo jogador em 90 s em diante, nada conta (nem prêmio, nem rodada).

## HUD

- Status: classe, modo, ouro e pontos (com "+N" quando sobem), vida, postura e estamina. No PC fica embaixo no centro; no celular, no canto de cima.
- Topo: onda e contagem no PvE, placar da rodada no PvP, e a barra do chefe.
- Avisos curtos, faixas grandes (onda, chefe, rodada) e tela de queda com contagem.
- Menu do Lobby: as 4 classes com atributos comparados, Entrar PvE, Entrar PvP e Como jogar (abre sozinho na primeira vez).
- No celular, os botões de combate somem enquanto um menu está aberto.

## Testes no Studio

Atributos que só funcionam no Studio (mude no painel Propriedades durante o Play, no lado do servidor):

| Script | Atributo | O que faz |
| --- | --- | --- |
| `World.WaveManager` | `QA_SetWave` = número | pula para a onda pedida (5 = chefe) |
| `World.WaveManager` | `QA_KillAll` = true | mata todos os inimigos vivos |
| `World.WaveManager` | `QA_Reset` = true | volta para a onda 1 |
| `World.WaveManager` | `QA_Status` | mostra fase, onda e contagens |
| `Combat.PvPAndRewardsManager` | `QA_RoundKill` = nome (ou `*`) | soma um abate de rodada no PvP |
| `Combat.PvPAndRewardsManager` | `QA_LastKill` | resume o último abate tratado |

## Limites conhecidos da Fase 3

- Os inimigos perseguem sempre o jogador mais perto; quem espera a vez não troca de alvo para liberar espaço.
- Sair do PvE não tem trava: voltar ao Lobby no meio da onda funciona como fuga (e cura).
- No PvP, só quem derrubou ganha; ajuda não rende nada. O anti-farm é simples (por par de jogadores).
- Morrer no PvE leva ao Lobby; não há renascimento dentro da arena.
- Os corpos dos inimigos são blocos até a Fase 4 (Blender).
