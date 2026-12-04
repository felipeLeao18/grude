#!/bin/sh
# capitulo2 helper: run_cap2.sh LEVEL MODE N SCRIPT OUTDIR [extra args]
# MODE = coop|solo. Fast (fixed 60 fps, no vsync), windowed, with a timeout.
G="C:/Users/flp/Downloads/Godot_v4.7.2-stable_win64.exe/Godot_v4.7.2-stable_win64.exe"
L=$1; M=$2; N=$3; S=$4; O=$5; shift 5
rm -rf "$O"; mkdir -p "$O"
timeout 150 "$G" --path C:/Users/flp/www/grude --fixed-fps 60 --disable-vsync -- --level $L --$M $N --script "$S" --out "$O" "$@" > "$O/console.txt" 2>&1
grep -E "venceu|morreu|SCRIPT ERROR|Parse Error|ERROR" "$O/console.txt" | head -5
