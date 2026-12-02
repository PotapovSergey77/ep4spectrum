#!/bin/sh
# run.sh - check the ZX3D accelerator in simulation
#
#   ./run.sh core      zx3d.v against the model in gen.py, random scenes
#   ./run.sh prog      the Spectrum test program on a simulated 48K with
#                      the board fitted; leaves its screen in screen.pgm
#   ./run.sh noboard   the same with nothing on the edge connector
set -e
cd "$(dirname "$0")"
V=/c/altera/13.1/modelsim_ase/win32aloem
SRC=../../source
W=work_$1
rm -rf $W; $V/vlib $W > /dev/null
case $1 in
core)
	python gen.py prims
	$V/vlog -work $W -quiet $SRC/zx3d.v tb_core.v
	$V/vsim -c -L altera_mf_ver -do "run -all; quit -f" $W.tb_core > core.txt
	python gen.py check
	grep -E "BLIT|^# [0-9]+: " core.txt
	grep -q "BLIT.*PASS" core.txt
	;;
prog|noboard)
	(cd ../../testapp/zx3d && ../../tools/pasmo.exe --equ SIM=1 --bin zx3d.asm \
		../../simulation/zx3d/sim.bin ../../simulation/zx3d/sim.sym)
	python gen.py mem
	$V/vlog -work $W -quiet +incdir+. +incdir+$SRC $SRC/T80/*.v \
		$SRC/clocks.v $SRC/video.v $SRC/ula_port.v $SRC/zx3d.v tb_zx3d.v
	[ $1 = noboard ] && P=+NOBOARD
	$V/vsim -c -L altera_mf_ver $P -do "run 4000ms; quit -f" $W.tb_zx3d |
		tee $1.txt | grep -E "RUN|DONE|Error"
	python gen.py screen
	;;
*)
	sed -n 2,8p run.sh
	;;
esac
