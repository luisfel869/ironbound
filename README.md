# IRONBOUND

Jogo de ação medieval no Roblox, em Luau `--!strict`. Os arquivos espelham o Explorer do Studio:

| Arquivo | No Studio |
| --- | --- |
| `src/ReplicatedStorage/Modules/GameConfig.luau` | `ReplicatedStorage.Modules.GameConfig` (ModuleScript) |
| `src/ReplicatedStorage/Modules/RigPose.luau` | `ReplicatedStorage.Modules.RigPose` (ModuleScript) |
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

- `ReplicatedStorage.SoundBank`: HitLight, HitHeavy, Block, Parry, GuardBreak, Dash, Skill, Death e Whoosh, mais 12 vozes `Voice_<Classe>_<Skill|Parry|GuardBreak>` (as vozes ficam sem SoundId; veja "Sons e vozes"). Montado por `tools/studio/SetupSoundBank.luau`
- `ReplicatedStorage.IronboundRemotes`: SelectClass, SelectMode, CombatAction, CombatFeedback, CombatMove e HudMessage (RemoteEvents; o HudMessage só vai do servidor para o cliente)
- `Players.CharacterAutoLoads` desligado: todo nascimento passa pelo SpawnService
- `ServerStorage.IronboundAssets.Weapons`: os modelos 3D das armas (Fase 4), um Model por classe (`Knight`, `Berserker`, `Assassin`, `Barbarian`). Veja "Armas 3D" abaixo.
- `ServerStorage.IronboundAssets.Enemies` e `EnemyWeapons`: os avatares R15 dos inimigos e as armas deles (Fase 4). Veja "Inimigos" abaixo.
- `ServerStorage.IronboundAssets.Props`: modelos de cenário (árvores, arcos, portões, caixotes, barris, entulho, braseiros, suportes de armas).
- `MaterialService`: os materiais próprios `IB_CourtyardStone`, `IB_CastleWall`, `IB_RuinCobble`, `IB_RuinWall`, `IB_DungeonFloor` e `IB_DungeonBrick`.
- `Workspace.Terrain` (campo, estradas, colinas e montanhas) e `Workspace.Paisagem` (árvores), feitos pelas ferramentas `tools/studio/BuildTerrain.luau` e `tools/studio/PlaceTrees.luau`.

Sem os modelos de `IronboundAssets`, o jogo cai para a versão em blocos da Fase 3: nada quebra.

Criadas pelos scripts quando o servidor sobe (não precisam existir no Studio): as áreas `Workspace.LobbyArea`, `Workspace.ArenaPvE` e `Workspace.ArenaPvP` (ArenasBuilder), a pasta `Workspace.ActiveEnemies` (EnemyFactory) e a pasta `ReplicatedStorage.IronboundState`, com o estado que o HUD lê (HudNotifier).

Ferramentas de Studio (`tools/studio`, rodam no modo Edit pela barra de comandos e podem rodar de novo, porque refazem tudo igual):

| Ferramenta | O que faz |
| --- | --- |
| `BuildTerrain.luau` | troca o Baseplate por terreno: grama, terra sob as arenas e nas estradas, pedras, colinas e montanhas |
| `PlaceTrees.luau` | espalha as árvores de `Props` em volta das arenas, em `Workspace.Paisagem` (sem colisão) |
| `SetupSoundBank.luau` | cria ou acerta os Sounds do `SoundBank` (ids, volumes e alcance) |

O `default.project.json` deixa o projeto pronto para o Rojo, caso um dia você queira sincronizar pelo editor de código.

## Fases

1. Dados e configuração: feita
2. Combate, vozes e armas: feita
3. Arenas, ondas, recompensas e HUD: feita (falta só o seu playtest)
4. Visual 3D, UI e showcase: em andamento (armas, inimigos, cenários, HUD, sons e vozes feitos; faltam os clipes de showcase)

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

| Classe | Arma | Comprimento | Aparência |
| --- | --- | --- | --- |
| Cavaleiro | Espada Longa Arcana | 4,8 studs | aço limpo, guarda de latão (repintada; sem brilho, luz ou faíscas) |
| Berserker | Machado Duplo Pesado | 5,3 studs (modelo de 4,6 × `Scale` 1,15) | ferro com cabo enrolado |
| Assassino | Adagas Duplas Rúnicas (uma em cada mão) | 2,3 studs | aço escuro (repintada; sem luz nem brilho de runas) |
| Bárbaro | Maça com Espinhos | 4,4 studs | ferro escuro e cabo de madeira |

Nenhuma arma tem Neon, luz ou partícula. Ao repintar, o gerador recria as malhas em outra posição; as peças novas foram encaixadas de volta na geometria antiga ponto a ponto (erro médio de 0,0002 stud na espada e 0,018 na adaga).

Como cada modelo é montado:

- `Handle`: Part invisível no centro da empunhadura. A lâmina aponta para o -Z do Handle; a largura (guarda, lâminas do machado) fica no eixo Y.
- `TrailStart` e `TrailEnd`: attachments no Handle. O rastro do golpe vai de um ao outro (ao longo da lâmina na espada e na adaga, de lado a lado da cabeça no machado e na maça). Os dois pontos e a ponta da arma também são os pontos que não podem passar do chão.

### Pose parada e golpes

Tudo o que é aparência das armas fica em `GameConfig.WeaponVisuals` (ângulos em graus). Nada ali muda dano, alcance, hitbox ou tempo de golpe.

- `Scale`: tamanho da arma da classe (multiplica o modelo). O machado é o único acima de 1.
- `GripSlide`: desliza a arma na mão (positivo = a mão segura mais perto do fim do cabo).
- `Idle`: pose parada. `Pitch` ergue o braço, `Yaw` leva para dentro (+) ou para fora (-), `Roll` gira o braço, `Elbow` dobra o cotovelo e `Grip` gira a arma dentro da mão. Cavaleiro: espada em guarda na diagonal. Berserker: machado apoiado no ombro. Assassino: adagas em pegada invertida, punhos erguidos. Bárbaro: maça em pé ao lado do corpo.
- `SwingWeight`: amplitude dos golpes (Berserker 1,12, Bárbaro 1,08, Cavaleiro 1, Assassino 0,9).
- `LagFrequency` e `LagDamping`: a "mola" que faz a arma atrasar em relação ao braço e passar do ponto no fim. Frequência menor = arma mais pesada.
- `SwingKeepsIdleGrip`: o Assassino golpeia sem largar a pegada invertida.
- `WhooshPitch`: tom do som da arma cortando o ar (som `Whoosh` do SoundBank).
- `TrailLifetime`, `TrailTransparency`, `TrailColor`, `TrailMinSpeed`: rastro claro de aço, sem brilho, que só liga no trecho rápido do golpe.
- `FloorMargin`: a arma para a esta altura do chão em vez de atravessá-lo.

Os golpes (keyframes do ombro e do cotovelo) ficam na tabela `SWINGS` do `CombatClient`: antecipação que freia ao chegar, uma pausa curta de tensão, golpe que acelera até o impacto (perto do instante em que o servidor aplica o dano), passagem do ponto e recuperação de volta à pose da classe. Cada golpe começa na pose em que o braço está, então o combo encadeia sem saltos. Habilidades têm golpe próprio por classe, e o Assassino alterna as adagas no combo (corte 1 com a direita, corte 2 com a esquerda, o resto com as duas).

### Sons e vozes

Os efeitos são da Pro Sound Effects, a biblioteca que a Roblox licenciou para qualquer experiência (grátis na Creator Store). Os ids, volumes e alcances ficam em `tools/studio/SetupSoundBank.luau`; rode no modo Edit para recriar ou acertar o `SoundBank`.

- Golpes, bloqueio, parry, quebra de guarda, dash e habilidade tocam direto no ouvido de quem recebeu o aviso do servidor. O mesmo som pedido duas vezes em menos de 0,05 s toca uma vez só (um golpe que pega três inimigos não soa triplicado).
- `Whoosh` e as vozes saem do corpo de quem golpeou ou falou; `Death` sai do ponto onde o corpo caiu. Os três ficam mais baixos com a distância.
- O cliente baixa todos os áudios do `SoundBank` ao entrar, para o primeiro som de cada tipo não atrasar.

As falas das classes (habilidade, parry e quebra de guarda) sempre aparecem no balão. O som delas vem da voz em português da própria Roblox (`AudioTextToSpeech`, voz 1001), gerada no aparelho de cada jogador e guardada depois da primeira vez. Ajustes em `GameConfig.ClassVoice`:

| Classe | Tom (`Pitch`) | Velocidade (`Speed`) |
| --- | --- | --- |
| Cavaleiro | 0 | 1 |
| Berserker | -3 | 1,05 |
| Assassino | +2 | 1,12 |
| Bárbaro | -1,5 | 0,9 |

- A Roblox aceita até 4 pedidos de voz por segundo de cada jogador e 1 + 6 × (jogadores no servidor) por minuto na experiência. Por isso cada jogador prepara as 3 falas da própria classe ao escolhê-la, uma a cada 0,3 s; pedido recusado tenta de novo em 20 s. Falas de outras classes são geradas na primeira vez que alguém perto as usa (se demorar mais de 0,8 s, aquela vez fica só no balão).
- O texto passa pelo filtro da Roblox. "Lâmina desviada!" foi barrada e virou "Golpe aparado!"; as outras 11 falas passaram.
- Para usar vozes gravadas, envie os áudios para a Roblox e ponha os ids em `VOICES` no `SetupSoundBank`: áudio enviado tem preferência sobre a voz da Roblox. O plano grátis do ElevenLabs não dá licença comercial; para usar vozes de lá num jogo publicado é preciso um plano pago.

### Limites conhecidos

- Sem compensação de lag.
- A posição vem do cliente: um exploiter consegue se teleportar. O que ele não consegue é causar dano fora do alcance, da frente e das regras do servidor.
- O servidor não confere a distância do Dash.
- A recarga da habilidade é por jogador e não zera ao trocar de classe (de propósito, para não dar para burlar).

## Dados do jogador

- Salva só com `UpdateAsync`, com trava de sessão, autosave a cada 60 s e `BindToClose`.
- Se o carregamento falhar num servidor ao vivo, o jogador é desconectado com aviso, para um perfil zerado não sobrescrever o progresso real.
- No Studio usa o DataStore `IronboundPlayerData_v1_Studio`; ao vivo, `IronboundPlayerData_v1`.
- Place nunca salvo no Roblox roda em modo offline: o jogo funciona, mas nada é salvo.
- `SelectedMode` é só da sessão: todo jogador entra no Lobby.
- A classe só pode ser trocada no Lobby.

## Mundo e modos

- Três áreas montadas pelo ArenasBuilder: Lobby (placa de treino e estandartes das classes), Arena PvE de ruínas (pilares, arcos, muretas, colunas caídas, círculo rúnico) e Arena PvP de masmorra (caixotes, grades, tochas, oito pontos de nascimento). A geometria de jogo continua em blocos (colisão e caminhos previsíveis); por cima dela vêm os materiais próprios e os modelos de `Props`. Tochas e portões ficam fora da frente dos pontos de nascimento.
- Quem decide onde cada um nasce é o servidor (SpawnService). O cliente só pede o modo pelo `SelectMode`; troca proibida é desfeita.
- Todo jogador entra no Lobby. Morreu no PvE: volta ao Lobby em 8 s. Morreu no PvP: renasce no PvP em 2,5 s, no ponto mais longe dos adversários.
- Quem apanhou de outro jogador nos últimos 8 s não consegue sair do PvP.
- Pontos de nascimento são SpawnLocations com as tags de `GameConfig.Tags`: dá para montar uma arena à mão no Studio e só marcar os pontos.

## Ondas (PvE)

- Começa 4 s depois que o primeiro jogador entra no PvE; 8 s de pausa entre ondas.
- Inimigos por onda: 3 + número da onda (máximo 10), +2 por jogador a mais, nunca mais de 16 vivos. Vida +14% e dano +8% por onda; +25% de vida por jogador a mais.
- Sorteio por peso: Soldado Esqueleto desde a onda 1, Soldado com Escudo a partir da 2, Cavaleiro de Armadura Negra da 3, Gigante Sem Rosto da 4.
- A cada 5 ondas: Senhor Demônio Flamejante com 4 acompanhantes, barra própria no HUD e golpe de impacto no chão. Abaixo de 50% da vida ele enfurece: bate 15% mais forte e 30% mais rápido (e as chamas aumentam).
- IA única para todos os inimigos (EnemyAI): no máximo 3 atacam o mesmo jogador, os outros esperam em volta; desviam de obstáculos com pathfinding e pulam quando travam.

### Inimigos

Cada inimigo nasce de um avatar R15 gerado no Studio (`IronboundAssets.Enemies.<EnemyId>`), com a arma de `IronboundAssets.EnemyWeapons` presa na mão. O `RigPose` converte as poses pensadas para braço caído (como no rig R6 antigo) para a pose de descanso em "A" dos avatares; o servidor usa a mesma conta para encaixar a arma.

| Inimigo | Altura | Arma |
| --- | --- | --- |
| Soldado Esqueleto | 5,4 | espada enferrujada |
| Soldado com Escudo | 5,5 | espada curta e escudo redondo (bloqueia golpes leves de frente quando está parado) |
| Cavaleiro de Armadura Negra | 5,6 | espada grande |
| Gigante Sem Rosto | 5,6 (com máscara) | clava de guerra |
| Senhor Demônio Flamejante | 5,6 | espada flamejante, com fogo e luz na cabeça e na lâmina |

Sem o avatar de um inimigo no place, ele nasce com o corpo de blocos da Fase 3.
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
- Menu do Lobby: as 4 classes com atributos comparados, Entrar PvE, Entrar PvP e Como jogar (abre sozinho na primeira vez, com um véu escuro que segura os cliques de trás).
- No celular, os botões de combate somem enquanto um menu está aberto.

## Testes no Studio

Atributos que só funcionam no Studio (mude no painel Propriedades durante o Play, no lado do servidor, salvo onde a tabela indica o cliente):

| Script | Atributo | O que faz |
| --- | --- | --- |
| `World.WaveManager` | `QA_SetWave` = número | pula para a onda pedida (5 = chefe) |
| `World.WaveManager` | `QA_KillAll` = true | mata todos os inimigos vivos |
| `World.WaveManager` | `QA_Reset` = true | volta para a onda 1 |
| `World.WaveManager` | `QA_Status` | mostra fase, onda e contagens |
| `Combat.PvPAndRewardsManager` | `QA_RoundKill` = nome (ou `*`) | soma um abate de rodada no PvP |
| `Combat.PvPAndRewardsManager` | `QA_LastKill` | resume o último abate tratado |
| `StarterPlayerScripts.CombatClient` (lado do cliente, em `PlayerScripts`) | `QA_SwingTimeScale` = número | deixa a animação dos golpes tantas vezes mais lenta |
| `StarterPlayerScripts.CombatClient` (lado do cliente, em `PlayerScripts`) | `QA_SwingPose` = `"Heavy@0.44"` | segura o golpe pedido nesse instante (0 a 1) para ajustar a pose; apague para soltar |

## Limites conhecidos da Fase 3

- Os inimigos perseguem sempre o jogador mais perto; quem espera a vez não troca de alvo para liberar espaço.
- Sair do PvE não tem trava: voltar ao Lobby no meio da onda funciona como fuga (e cura).
- No PvP, só quem derrubou ganha; ajuda não rende nada. O anti-farm é simples (por par de jogadores).
- Morrer no PvE leva ao Lobby; não há renascimento dentro da arena.
