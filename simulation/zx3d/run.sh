#!/bin/sh
# run.sh - check the ZX3D accelerator in simulation
#
#   ./run.sh core      zx3d.v against the model in gen.py, random scenes
#   ./run.sh walls     WALLS against walls.py, random places and memories
#   ./run.sh city      CITY against city.py
#   ./run.sh prog      the Spectrum test program on a simulated 48K with
#                      the board fitted; leaves its screen in screen.pgm
#   ./run.sh noboard   the same with nothing on the edge connector
#   ./run.sh maze      the maze program the same way: a door, a few steps,
#                      and its screen against walls.py
#   ./run.sh town      the same for the town program, on a 128K
set -e
cd "$(dirname "$0")"
V=/c/altera/13.1/modelsim_ase/win32aloem
SRC=../../source
W=work_$1
rm -rf $W; $V/vlib $W > /dev/null
case $1 in
core)
	python gen.py prims
	$V/vlog -work $W -quiet $SRC/zx3d.v $SRC/zx3d_city.v tb_core.v
	$V/vsim -c -L altera_mf_ver -do "run -all; quit -f" $W.tb_core > core.txt
	python gen.py check
	grep -E "BLIT|LIST|^# [0-9]+: " core.txt
	grep -q "BLIT.*PASS" core.txt
	;;
walls)
	python walls.py gen; echo > list.txt
	$V/vlog -work $W -quiet +define+ZX3D_MAZE $SRC/zx3d.v $SRC/zx3d_walls.v tb_core.v
	$V/vsim -c -L altera_mf_ver +WALLS -do "run -all; quit -f" $W.tb_core > walls_log.txt
	grep clocks walls_log.txt | sort -nk3 | sed -n '1p;$p'
	python walls.py check
	;;
city)
	python city.py gen; echo > list.txt
	$V/vlog -work $W -quiet $SRC/zx3d.v $SRC/zx3d_city.v tb_core.v
	$V/vsim -c -L altera_mf_ver +CITY -do "run -all; quit -f" $W.tb_core > city_log.txt
	grep clocks city_log.txt | sort -nk3 | sed -n '1p;$p'
	python city.py check
	;;
prog|noboard|maze|town)
	A=zx3d.asm
	D=
	[ $1 = maze ] && A=maze.asm && D=+define+ZX3D_MAZE
	[ $1 = town ] && A=city.asm && D=+define+S128
	(cd ../../testapp/zx3d && ../../tools/pasmo.exe --equ SIM=1 --bin $A \
		../../simulation/zx3d/sim.bin ../../simulation/zx3d/sim.sym)
	python gen.py mem
	$V/vlog -work $W -quiet $D +incdir+. +incdir+$SRC $SRC/T80/*.v \
		$SRC/clocks.v $SRC/video.v $SRC/ula_port.v $SRC/zx3d.v $SRC/zx3d_walls.v $SRC/zx3d_city.v tb_zx3d.v
	P=
	[ $1 = noboard ] && P=+NOBOARD
	$V/vsim -c -L altera_mf_ver $P -do "run 4000ms; quit -f" $W.tb_zx3d |
		tee $1.txt | grep -E "RUN|BEAM|line|DONE|Error"
	python gen.py screen
	if [ $1 = maze ]; then python walls.py screen; fi
	if [ $1 = town ]; then python city.py screen; fi
	;;
*)
	sed -n 2,13p run.sh
	;;
esac
