#!/bin/sh
# run.sh - check the ZX3D accelerator in simulation
#
#   ./run.sh core      zx3d.v against the model in gen.py, random scenes
#   ./run.sh walls     WALLS against walls.py, random places and memories
#   ./run.sh prog      the Spectrum test program on a simulated 48K with
#                      the board fitted; leaves its screen in screen.pgm
#   ./run.sh noboard   the same with nothing on the edge connector
#   ./run.sh maze      the maze program the same way: a door, a few steps,
#                      and its screen against walls.py
set -e
cd "$(dirname "$0")"
V=/c/altera/13.1/modelsim_ase/win32aloem
SRC=../../source
W=work_$1
rm -rf $W; $V/vlib $W > /dev/null
case $1 in
core)
	python gen.py prims
	$V/vlog -work $W -quiet $SRC/zx3d.v $SRC/zx3d_walls.v tb_core.v
	$V/vsim -c -L altera_mf_ver -do "run -all; quit -f" $W.tb_core > core.txt
	python gen.py check
	grep -E "BLIT|^# [0-9]+: " core.txt
	grep -q "BLIT.*PASS" core.txt
	;;
walls)
	python walls.py gen
	$V/vlog -work $W -quiet $SRC/zx3d.v $SRC/zx3d_walls.v tb_core.v
	$V/vsim -c -L altera_mf_ver +WALLS -do "run -all; quit -f" $W.tb_core > walls_log.txt
	grep clocks walls_log.txt | sort -nk3 | sed -n '1p;$p'
	python walls.py check
	;;
prog|noboard|maze)
	A=zx3d.asm
	[ $1 = maze ] && A=maze.asm
	(cd ../../testapp/zx3d && ../../tools/pasmo.exe --equ SIM=1 --bin $A \
		../../simulation/zx3d/sim.bin ../../simulation/zx3d/sim.sym)
	python gen.py mem
	$V/vlog -work $W -quiet +incdir+. +incdir+$SRC $SRC/T80/*.v \
		$SRC/clocks.v $SRC/video.v $SRC/ula_port.v $SRC/zx3d.v $SRC/zx3d_walls.v tb_zx3d.v
	P=
	[ $1 = noboard ] && P=+NOBOARD
	$V/vsim -c -L altera_mf_ver $P -do "run 4000ms; quit -f" $W.tb_zx3d |
		tee $1.txt | grep -E "RUN|DONE|Error"
	python gen.py screen
	if [ $1 = maze ]; then python walls.py screen; fi
	;;
*)
	sed -n 2,11p run.sh
	;;
esac
