# Captura por roteiro

Roda o jogo sem ninguém jogando, com entradas roteirizadas, e salva PNGs.

```
GODOT="C:/Users/flp/Downloads/Godot_v4.7.2-stable_win64.exe/Godot_v4.7.2-stable_win64.exe"
"$GODOT" --path C:/Users/flp/www/grude -- --level 1 --coop 2 --script res://tools/scen/l1_tower.txt --out C:/caminho/saida
```

Opções (depois de `--`): `--level N` (1 = primeira), `--coop N` (N jogadores roteirizados p0..pN-1) ou `--solo N` (solo com N personagens, só p0 conta), `--script arquivo`, `--shots 30,90` (frames), `--out pasta`, `--quit F`.

Roteiro, uma linha por evento (frames de física a 60/s; `+N` = N frames depois do evento anterior):
```
20 p0 right 1      # aperta
44 p0 right 0      # solta
+10 p1 jump tap    # toque de 2 frames
90 shot nome       # salva nome.png
240 quit
```
Ações: left right up down jump soltar troca reset start.
O console e `log.txt` na pasta de saída registram: fase, grudou, soltou, morreu, checkpoint, venceu.
A janela do jogo abre durante a captura (precisa de GPU para desenhar).
