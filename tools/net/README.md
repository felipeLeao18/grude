# Testes online

`run_online.py` joga uma fase roteirizada pela rede com DUAS janelas do jogo
nesta máquina (anfitrião + cliente em 127.0.0.1) e confere que os dois logs
mostram `venceu fase N (mortes: 0)`.

```
python tools/net/run_online.py --level 1 --room 2 --host-local 1 --out C:/saida --sync
python tools/net/run_online.py --level 4 --room 4 --host-local 2 --out C:/saida --lag 120 --loss 2 --sync
```

- `--room N` usa `tools/scen/lvlN_coop[3|4].txt`; os primeiros `--host-local`
  jogadores ficam no anfitrião, o resto no cliente (renumerados a partir de p0).
  Os roteiros divididos ficam em `tools/net/scen/` (gerados a cada execução).
- `--lag MS` atrasa cada pacote que CHEGA, nos dois lados (então o ping fica
  ~2×MS); `--loss PCT` descarta essa porcentagem dos pacotes não confiáveis
  (instantâneos, entradas, ping); os confiáveis só atrasam mais, como um reenvio.
- Toda entrada roteirizada leva o tick do anfitrião a que se destina, e o
  anfitrião a aplica nesse tick (nunca antes; se chegar tarde, assim que
  chega, e conta como "atrasada" no log). `--sync` faz o cliente mirar 18 ticks
  (300 ms) à frente: com até ~250 ms de ida a entrada chega antes da hora e a
  partida online é **a mesma partida do offline, quadro a quadro** (mesmos
  quadros de vitória). Sem `--sync` a entrada do cliente chega ~1 tick + a
  ida depois, e roteiros sensíveis (o chefe) podem dar outro resultado.
- `--port P` (padrão 7777) deixa rodar várias salas ao mesmo tempo.
- `--shots 300,900`: pares de capturas. O anfitrião salva `par_300.png` no
  tick 300; o cliente salva `par_300_cliente.png` quando a SUA tela mostra
  aquele mesmo tick (ele desenha ~100 ms atrás do estado mais novo).
- Saída: `OUT/anfitriao/` e `OUT/cliente/` com `log.txt`, `console.txt` e PNGs.
  A última linha de cada log diz quantas entradas chegaram atrasadas, o ping
  e quantos sons da fase o cliente ouviu fora dela (deve ser 0).

`robust.py` roda os casos de queda e de sala cheia (cada um olhando os logs):

```
python tools/net/robust.py --out C:/saida            # todos
python tools/net/robust.py --out C:/saida --only host_cai,sala_cheia
```

- `host_cai`: o processo do anfitrião é morto no meio da fase; o cliente mostra
  "sem sinal do anfitrião" depois de 1 s (salva `sem_sinal.png`) e desiste em ~6 s.
- `cliente_trava` / `cliente_cai`: o cliente trava 2 s (`--stall-at F --stall-ms MS`)
  ou morre (`--crash-at F`) segurando para a direita; o anfitrião solta os
  botões dele em 250 ms (visto com `INP_TRACE`), e no caso da queda mostra
  "J2 saiu" em poucos segundos.
- `sala_cheia`: sala 2+2 cheia; uma terceira máquina pede 2 lugares (ouve "Sala
  cheia" e assiste até a vitória); uma quarta entra no meio da fase (ouve
  "Partida em andamento" e nenhum som da fase).

Opções do jogo por trás disso (depois de `--`):
anfitrião `--level N --coop TOTAL --net-host 1 --local K --script ...`,
cliente `--net-join IP --local K --script ... [--quit-after S]`, e nos dois
`--lag`, `--loss`, `--sync`, `--port`. `INP_TRACE=1` no ambiente imprime, por
quadro, os botões de cada slot e as posições dos grupos (para comparar com a
rodada offline: `diff` das linhas `POS`/`INP`).

Telas do lobby para capturas: `--lobby-mode host|join|menu`, `--seat kbL`,
`--lobby-connect IP`, `--lobby-pad 1` (desenha como se houvesse controle),
`--lobby-ip TEXTO`, `--lobby-show-ip 1`, `--lobby-shot DIR --lobby-at F --lobby-keep 1`.
