// ZX Spectrum for Altera DE1
//
// Copyright (c) 2009-2011 Mike Stirling
//
// Modifications copyright (c) 2026 Sergey Potapov (potapov.sergey.77@gmail.com)
//
// Changes:
//   - Per-machine raster geometry: line and frame lengths, and the
//     interrupt's line, position and length, for 48K, 128K/+2, +2A/+3
//     and Pentagon.
//   - ULA contention window brought out on CONTENTION, with the
//     published 6,5,4,3,2,1,0,0 pattern over 128 of the 224 T-states of
//     each display line, and a runtime trim on CONT_ADJ.
//   - Border output delayed by three pixel-rate stages so a write to
//     port 0xFE takes effect where the ULA puts it.
//   - Port 0xFF (floating bus) value exported on PORT_FF_ACTIVE/DATA.
//   - Display fetches turned into a request/acknowledge handshake with
//     the SDRAM arbiter in ep4spectrum.v, replacing direct reads.
//
// All rights reserved
//
// Redistribution and use in source and synthezised forms, with or without
// modification, are permitted provided that the following conditions are met:
//
// * Redistributions of source code must retain the above copyright notice,
//   this list of conditions and the following disclaimer.
//
// * Redistributions in synthesized form must reproduce the above copyright
//   notice, this list of conditions and the following disclaimer in the
//   documentation and/or other materials provided with the distribution.
//
// * Neither the name of the author nor the names of other contributors may
//   be used to endorse or promote products derived from this software without
//   specific prior written agreement from the author.
//
// * License is granted for non-commercial use only.  A fee may not be charged
//   for redistributions as source code or in synthesized/hardware form without
//   specific prior written agreement from the author.
//
// THIS SOFTWARE IS PROVIDED BY THE COPYRIGHT HOLDERS AND CONTRIBUTORS "AS IS"
// AND ANY EXPRESS OR IMPLIED WARRANTIES, INCLUDING, BUT NOT LIMITED TO,
// THE IMPLIED WARRANTIES OF MERCHANTABILITY AND FITNESS FOR A PARTICULAR
// PURPOSE ARE DISCLAIMED. IN NO EVENT SHALL THE AUTHOR OR CONTRIBUTORS BE
// LIABLE FOR ANY DIRECT, INDIRECT, INCIDENTAL, SPECIAL, EXEMPLARY, OR
// CONSEQUENTIAL DAMAGES (INCLUDING, BUT NOT LIMITED TO, PROCUREMENT OF
// SUBSTITUTE GOODS OR SERVICES; LOSS OF USE, DATA, OR PROFITS; OR BUSINESS
// INTERRUPTION) HOWEVER CAUSED AND ON ANY THEORY OF LIABILITY, WHETHER IN
// CONTRACT, STRICT LIABILITY, OR TORT (INCLUDING NEGLIGENCE OR OTHERWISE)
// ARISING IN ANY WAY OUT OF THE USE OF THIS SOFTWARE, EVEN IF ADVISED OF THE
// POSSIBILITY OF SUCH DAMAGE.
//

module video (
	// Master clock (28 MHz)
	CLK,
	// Video domain clock enable (14 MHz)
	CLKEN,
	//
	MEM_CYC,
	// Master reset
	nRESET,

	// Mode
	VGA,
	// Frame timing: which machine to be. See the geometry table below.
	MACHINE,
	CONTENTION,
	CONTENTION_IO,
	CONTENTION_IO_NEXT,
	INT_ADJ,
	INT_VADJ,
	CONT_ADJ,
	IO_ADJ,
	BORD_PHASE,
	BORD_DELAY,
	OSD_SPEED,
	OSD_EXT,
	OSD_POKE,
	OSD_ACTIVE,
	PORT_FF_ACTIVE,
	PORT_FF_DATA,

	// Memory interface
	VID_A,
	VID_D_IN,
	nVID_RD,
	nWAIT,
	// Arbiter handshake: which byte is being asked for, and the strobe
	// that hands one back. Video no longer reads the bus at a fixed
	// moment - the CPU has priority now, so a fetch can land in any
	// cycle and only the strobe says when it has.
	VID_REQ_STEP,
	VID_REQ_GEN,
	VID_STALE,
	VID_REQ_ACK,
	VID_DATA_VALID,
	VID_DATA_STEP,
	VID_DATA_GEN,

	// IO interface
	BORDER_IN,
	// A CPU write to the screen, forwarded past the fetch - see the
	// comment where it lands.
	SCR_WR,
	SCR_A,
	SCR_D,
	// DIAGNOSTIC: high on any clock where a forward actually replaced a
	// byte, so the board can count them and say whether the mechanism
	// fires at all.
	FWD_HIT,

	// Video outputs
	R,
	G,
	B,
	nVSYNC,
	nHSYNC,
	nCSYNC,
	nHCSYNC,
	SCANLINE,

	// Interrupt to CPU (asserted for 32 T-states, 64 ticks)
	nIRQ
);

	input           CLK;
	input           CLKEN;
	input           MEM_CYC;
	input           nRESET;

	// 0 leaves the on-screen line out altogether.
	parameter OSD = 1;

	input           VGA;
	input   [1:0]   MACHINE;
	output          CONTENTION;
	// Same window a T-state earlier, for IO - see the assign below.
	output          CONTENTION_IO;
	// The IO window as it will stand at the CPU's next T-state.
	output          CONTENTION_IO_NEXT;
	input   [11:0]  INT_ADJ;
	input   [7:0]   INT_VADJ;
	input   [4:0]   CONT_ADJ;
	// Shifts the IO window alone, a CPU T-state a step and signed, on
	// top of the fixed one-T-state lead below. Memory contention is
	// measured exact now - Tact Meter agrees with a real machine - so
	// what is left has to be trimmed without touching it.
	input   [7:0]   IO_ADJ;
	// Which sixteenth of a group the border boundary sits on.
	input   [3:0]   BORD_PHASE;
	// How many pixel stages of the output chain the border passes
	// through: 3 is the chain as it has always been, and each step down
	// takes one pixel of delay out, which reads on screen as the border
	// moving one pixel left. Zero is the floor - below it the value has
	// not been latched yet.
	input   [1:0]   BORD_DELAY;
	// What the on-screen line reports: the CPU clock and whether the
	// megabyte is switched in. The machine comes in on MACHINE already.
	input   [1:0]   OSD_SPEED;
	input           OSD_EXT;
	// A press of any key the line reports on, so it can be shown when
	// the press changes nothing.
	input           OSD_POKE;
	// High on the pixels the line is drawn with, so the output stage can
	// give them their own PWM duty and make the green genuinely dark.
	output          OSD_ACTIVE;
	output          PORT_FF_ACTIVE;
	output  [7:0]   PORT_FF_DATA;


	// Machine codes, shared with ep4spectrum.v
	localparam MACHINE_S48  = 2'd0;   // Sinclair 48K
	localparam MACHINE_S128 = 2'd1;   // Sinclair 128K
	localparam MACHINE_S3   = 2'd2;   // Sinclair +2A/+3
	localparam MACHINE_PENT = 2'd3;   // Pentagon 128K

	// No trim reaches Pentagon.
	//
	// Its raster, its interrupt and its border were all set against a
	// real machine and are right; the trims exist for the Sinclair
	// timings and have no business moving a picture that is already
	// correct. Gated here rather than in ep4spectrum.v so it holds for
	// every user of the trim, a testbench driving the module included.
	wire signed [11:0] int_adj_eff =
		(MACHINE == MACHINE_PENT) ? 12'sd0 : $signed(INT_ADJ);
	wire signed [7:0] io_adj_eff =
		(MACHINE == MACHINE_PENT) ? 8'sd0 : $signed(IO_ADJ);

	output  [12:0]  VID_A;
	input   [7:0]   VID_D_IN;
	output          nVID_RD;
	output          nWAIT;

	output          VID_REQ_STEP;
	output          VID_REQ_GEN;
	output          VID_STALE;
	input           VID_REQ_ACK;
	input           VID_DATA_VALID;
	input           VID_DATA_STEP;
	input           VID_DATA_GEN;

	input   [2:0]   BORDER_IN;
	input           SCR_WR;
	input   [12:0]  SCR_A;
	input   [7:0]   SCR_D;
	output          FWD_HIT;

	output reg [3:0]   R;
	output reg [3:0]   G;
	output reg [3:0]   B;
	output          nVSYNC;
	output          nHSYNC;
	output          nCSYNC;
	output          nHCSYNC;
	output          SCANLINE;

	output reg      nIRQ;
	// Interrupt pulse, counted out from its start position
	reg     [9:0]   int_cnt = 10'd0;
	reg             int_armed = 1'b1;

	reg     [9:0]   pixels;
	reg     [7:0]   attr;

	// Video logic runs at 14 MHz so hcounter has an additonal LSb which is
	// skipped if running in VGA scan-doubled mode.  The value of this
	// extra bit is 1/2 for the purposes of timing calculations bit 1 is
	// assumed to have a value of 1.
	reg     [9:0]   hcounter;
	// vcounter has an extra LSb as well except this is skipped if running
	// in PAL mode.  By not skipping it in VGA mode we get the required
	// double-scanning of each line.  This extra bit has a value 1/2 as well.
	reg     [9:0]   vcounter;
	reg     [4:0]   flashcounter;
	reg             vblanking;
	reg             hblanking;
	reg             hpicture;
	wire            vpicture;
	wire            picture;
	wire            blanking;

	reg             hsync;
	reg             vsync;

	wire            red;
	wire            green;
	wire            blue;
	wire            bright;
	wire            dot;

	// The first 256 pixels of each line are valid picture
	assign picture = hpicture & vpicture;
	assign blanking = hblanking | vblanking;

	// ULA contention, from zx-sizif-512's video.sv:
	//
	//   contention = (vc < V_AREA) && (hc < H_AREA) && (hc[2] || hc[3])
	//
	// which holds the CPU for six T-states out of every eight while the
	// ULA is fetching, over the 192 display lines and 256 columns. That
	// is the pattern the comment further down this file describes and
	// which this design has never actually had - the CPU ran at full
	// speed on every machine, which is right for Pentagon and wrong for
	// the Sinclairs.
	//
	// hcounter runs at twice the pixel rate here, so Sizif's hc[2] and
	// hc[3] are hcounter[3] and hcounter[4], and hc < 256 is
	// hcounter[9] == 0.
	// CONT_ADJ shifts the whole window - both its edges and the pattern
	// inside it - one CPU T-state a step, signed.
	//
	// It used to move only the pattern, leaving the edges pinned to
	// hcounter: the window ran counts 0..511 while the picture runs
	// 7..518, an offset of seven counts that nothing had ever checked.
	// On the board a demo's border stripes break at the same place on
	// every line, at the right-hand edge of the picture, which is where
	// this window ends - and with only the pattern movable there was no
	// way to test that. The amount of delay and its shape do not change;
	// only where the window sits in the line.
	// Written from the published delay table rather than copied.
	//
	// A contended access beginning at T-state offset 0..7 of the window
	// is delayed 6,5,4,3,2,1,0,0 - so the free pair is at the end of the
	// eight, and an access is held until the window's sixth T-state.
	// Holding while the offset is below 6 gives exactly that: an access
	// at offset k waits 6-k, and offsets 6 and 7 pass straight through.
	//
	// zx-sizif-512's `hc[2] || hc[3]` put the free pair at the start
	// instead, which is the same shape rotated by two T-states. Measured
	// here before the change, the table came out 0,0,6,5,4,3,2,1.
	//
	// A T-state is four hcounter counts and the window is thirty-two, so
	// hcounter[4:2] is the offset.
	// Declared here rather than beside the frame geometry further down,
	// where these used to be: they are needed above that point now, and
	// a name used before its declaration becomes an implicit one-bit net
	// instead. ModelSim rejects that outright; Quartus built it without
	// a word, and the board ran with this window computed from a single
	// bit - which is why moving the window there changed nothing.
	wire lines228 = (MACHINE == MACHINE_S128) | (MACHINE == MACHINE_S3);
	wire [9:0] hcount_last = lines228 ? 10'd911 : 10'd895;
	// Four pixels of sync shift on the Sinclair machines, none on
	// Pentagon - see the sync block below.
	// ONE ROW PER MACHINE, here and in cont_lead, io_base and pap_delay
	// below. Nothing is shared between them: changing a row moves that
	// machine and cannot move any other.
	//
	// Written as "not Pentagon" instead, these figures - all measured on
	// a 48K - were silently applied to 128K and +2A/+3 as well, and
	// those two drifted while nobody was looking at them. The form is
	// the safeguard, not the care taken while editing.
	//
	// Sync offset, four pixels a step, so a character cell is two. It
	// only decides where the monitor draws the picture and cannot move a
	// T-state, so it is never the answer to a timing fault.
	wire [6:0] sync_off = (MACHINE == MACHINE_S48)  ? 7'd1 :
	                      (MACHINE == MACHINE_S128) ? 7'd3 :
	                      (MACHINE == MACHINE_S3)   ? 7'd3 : 7'd0;
	wire [8:0] vline_last  =
		(MACHINE == MACHINE_PENT) ? 9'd319 :
		lines228                  ? 9'd310 :
		                            9'd311;
	wire signed [12:0] hline = {3'b000, hcount_last} + 13'sd1;

	// Wrapped into the line, so a negative trim near the start of a line
	// lands at its end rather than turning into a huge unsigned count -
	// the same trap the interrupt position fell into.
	//
	// The -4 (one T-state, four hcounter counts) is structural, not a
	// trim, and is why CONT_ADJ can stay centred on zero. The CPU side
	// charges contention when it sees MREQ_n or IORQ_n go low, and both
	// of those are first visible in T2 here - MREQ because T80se raises
	// it on the edge that ends TState 1 where a real Z80 has it in T1,
	// IORQ because T2 is where it genuinely belongs. So the charge lands
	// one T-state after the machine cycle it belongs to started, for
	// every access alike, and winding the window back one T-state makes
	// the delay come out against the cycle's own T1 - which is what the
	// published table is written in terms of and what a program can time
	// against.
	//
	// One window covers memory and IO both. Giving them separate windows
	// a T-state apart was tried, on the theory that MREQ-in-T1 and
	// IORQ-in-T2 need different corrections; measurement says they do
	// not, because T80se's MREQ is late by exactly the amount that makes
	// the two agree. (Requires T2Write=1 on the T80se instance so a
	// Contention starts one T-state BEFORE the first paper pixel.
	//
	// The 48K technical FAQ gives it as an absolute figure: the pattern
	// 6,5,4,3,2,1,0,0 begins at T-state 14335, and byte 16384 is
	// displayed at 14336. Our window began at T-state 1 of the display
	// line - 14337 - so every access was measured against a window two
	// T-states late.
	//
	// Two T-states is eight counts. Shifting the window does not change
	// its length, so the number of T-states charged over a frame is the
	// same and Tact Meter reads what it read before; what moves is which
	// slot a port write snaps to, which is the border beside and below
	// the raster.
	// 48K and 128K carry it; +2A/+3 and Pentagon do not.
	wire signed [12:0] cont_lead =
		(MACHINE == MACHINE_S48)  ? 13'sd4 :
		(MACHINE == MACHINE_S128) ? 13'sd4 :
		// +2A/+3: three T-states, twelve counts, and both halves are
		// derived rather than tried.
		//
		// Two of them are the pattern. Ours is span minus the T-state
		// index, so span 7 gives 7,6,5,4,3,2,1,0; the published +2A/+3
		// pattern 1,0,7,6,5,4,3,2 is that same sequence rotated by two.
		// The source saying it "begins at tstate 14361" agrees rather
		// than argues: 14361 is the first pixel and the first element is
		// 1, which is what the rotation puts there.
		//
		// The third is T80se. This machine keys contention straight off
		// MREQ - that is what the late Amstrad gate array does - and
		// T80se raises MREQ a T-state later than a real Z80, as the note
		// on T2Write in ep4spectrum.v records. The other machines key on
		// the start of the cycle instead and never meet it; here every
		// contended access is judged a T-state late without it.
		(MACHINE == MACHINE_S3)   ? 13'sd8 : 13'sd0;
	// write's MREQ is on the same edge as a read's.)
	// How many hcounter counts make one CPU T-state.
	//
	// Four normally: a 224 T-state line is 896 counts. In the doubled
	// mode the frame is still 20ms and the CPU still gets its 69888
	// T-states, but there are 624 video lines instead of 312 - so a line
	// is 112 T-states, and the same 896 counts have to cover half as
	// many. Eight counts to the T-state there.
	//
	// Everything that measures TIME has to follow this. Everything that
	// measures a POSITION on the line - the window's extent, the
	// interrupt's column, the border group grid - is in counts already
	// and must not.
	wire [3:0] t_counts = VGA ? 4'd8 : 4'd4;

	wire signed [12:0] hc_sum =
		// A whole T-state a step, four hcounter counts.
		//
		// Finer was tried, on the board, for esh2_48's dash: half a
		// T-state and then a quarter, which is one count and the finest
		// this design can express. Neither found a setting that helped.
		// So the difference from a real 48K there is not a shift of this
		// window at any resolution, and moving it is not the answer -
		// which is worth knowing, because the early-against-late ULA
		// question makes a sub-T-state trim look like the obvious thing
		// to reach for.
		{3'b000, hcounter} + {{6{CONT_ADJ[4]}}, CONT_ADJ, 2'b00}
		- {9'd0, t_counts} - (VGA ? (cont_lead <<< 1) : cont_lead);
	wire signed [12:0] hc_wrap =
		(hc_sum < 0)      ? (hc_sum + hline) :
		(hc_sum >= hline) ? (hc_sum - hline) : hc_sum;
	wire [9:0] hc_cont = hc_wrap[9:0];
	// The Amstrad gate array has its own pattern: 7,6,5,4,3,2,1,0 rather
	// than the Ferranti ULA's 6,5,4,3,2,1,0,0 - eight delays where the
	// ULA has six, so every phase of the group is charged something.
	// (sinclair.wiki.zxnet.co.uk; its window also starts later and
	// repeats every 228 T-states, which the 228-count line already gives
	// on this machine.) One pattern was used for all four machines.
	// How many T-states of every eight the window holds. This is the
	// SHAPE, and the shape decides what the mechanism can express at all:
	// a run of length span always leaves 8-span T-states free, so span 7
	// can only ever produce a pattern with exactly one zero in it.
	//
	// +2A/+3 is 8 - no free T-state. The memory-contention article gives
	// its pattern as 1 then 7,6,5,4,3,2,1, which has no zero, and no
	// amount of moving a span-7 window can produce that. With span 8 the
	// delays run 8,7,6,5,4,3,2,1 and the lead below puts the 1 on the
	// first pixel.
	// Span 8 is not a wider window, it is no window at all: the test is
	// "index < span", so span 8 is always true and the run never ends.
	// The CPU is then held for the whole 128 T-states of every display
	// line - a freeze, not a contention pattern, and on the board it
	// read as the machine behaving differently on every run.
	//
	// So this mechanism cannot express a pattern with no zero in it at
	// all. A run of length span always leaves 8-span T-states free. If
	// the +2A/+3 pattern really is 1,7,6,5,4,3,2,1 then it needs an
	// explicit per-T-state table here, not a different span.
	wire [2:0] cont_span = (MACHINE == MACHINE_S3) ? 3'd7 : 3'd6;
	// The pattern's phase, separately from the window's edges. The two used
	// to be the same thing - both came off hc_cont - and that is why the
	// +2A/+3 could not be expressed: its delays are the same descending
	// run as everyone else's, but turned two T-states within the group.
	//
	// FUSE settles both numbers, and they agree with the published ones.
	// libspectrum puts the +2A/+3's first pixel at 14365 and its window
	// offset at 4, against 14362 and 1 for a 128K; worked through
	// contend_delay_common those cancel, and both machines contend
	// exactly 14361..14488. Only the table inside differs:
	//
	//   128K     6,5,4,3,2,1,0,0  from 14361
	//   +2A/+3   1,0,7,6,5,4,3,2  from 14361
	//
	// Our delay is span minus the index, so span 7 unrotated gives the
	// right run starting in the wrong place; the rotation moves it.
	//
	// The value is measured, not reasoned out - tb_contpat.v drives this
	// module for a display line and reads back what each phase is
	// actually charged. Reasoning got it wrong once: the guess was that
	// the window's first T-state is group index 0, and the 128K then
	// tells you it is not. That machine is confirmed against hardware and
	// reads 5,4,3,2,1,0,0,6, which is FUSE's array entry for entry, and
	// it is only that if the first T-state sampled is group index 1.
	// Rotating by six on top of that gave 0,7,6,5,4,3,2,1 - a plausible
	// looking sequence containing every right number in the wrong order.
	//
	// One is the value that reads back 5,4,3,2,1,0,7,6, which is FUSE's
	// contention_pattern_76543210 on the same phase reference the 128K
	// row is right on.
	wire [2:0] cont_rot = (MACHINE == MACHINE_S3) ? 3'd1 : 3'd0;
	wire [2:0] cont_idx = (VGA ? hc_cont[5:3] : hc_cont[4:2]) + cont_rot;
	assign CONTENTION = vpicture & ~hc_cont[9] & (cont_idx < cont_span);

	// The IO window, kept as a separate signal only so IO_ADJ can trim it.
	//
	// It was genuinely a second window for a while, offset from memory,
	// because memory is charged against T1 of the machine cycle while IO
	// was charged off IORQ, which T80se does not show until T2. Against a
	// shared window every IO delay then came out a T-state short of the
	// published table - measured, a program writing the border at a fixed
	// instruction spacing was charged 3 where the table gives 4, at every
	// phase with real statistics behind it. The window was moved to +8 on
	// the board to make up for it.
	//
	// That was treating the symptom. The walk now starts at the IO cycle's
	// real T1 (ep4spectrum.v, io_cyc off the microcode's IO_CYC), so the
	// missing T-state is gone at its source and the offset below is zero.
	//
	// The pattern was never the problem. ioscan.hex sweeps an OUT to
	// $02FE - high byte outside the contended page, the case ula48 uses -
	// across every phase, and the delays come out 4,3,2,1 on phases 1..4
	// and 0 on phase 6, the published N:1,C:3 row exactly. A right pattern
	// in the wrong place is what displaces a stream of OUTs progressively
	// along the line, which is the shape the squares demo showed: one edge
	// out by four pixels, the next by eight.
	//
	// FUSE, where both of these demos render right, has no second window
	// at all: machines/spec48.c gives contend_delay and contend_delay_no_
	// mreq as the same function, machine.c fills both tables from it, and
	// memory and IO index that one table with the same absolute T-state.
	// IO_ADJ stays because the board is the only thing that can answer a
	// question, but it is a trim now and not a correction: if the model is
	// right it reads zero.
	// Seven T-states, measured on the board and free.
	//
	// The contention pattern repeats every eight T-states, so seven is
	// the same phase as one T-state early - and one T-state early is
	// where the demos that draw in the border beside the raster want the
	// window. Confirmed twice over: 7 and 15 give the same picture, as
	// two settings a whole slot apart must.
	//
	// Free, and that took some getting to. Every earlier reading that
	// seemed to charge for a window shift - 57584 against Tact Meter's
	// 57600 - had the interrupt trimmed at the same time, and it was the
	// interrupt paying. Tact Meter counts in turns of sixteen T-states,
	// so any phase shift can flip a turn without a single T-state being
	// lost. With the interrupt back at zero and the window at seven it
	// reads 57600 exactly.
	//
	// Pentagon has no contention, so this reaches nothing there.
	// Eight T-states, which is one whole turn of the pattern - so in
	// phase it is the same as none at all. It reads as eight rather than
	// zero because that is the setting measured on the board, and the
	// window's EDGES are not periodic even though its pattern is.
	//
	// It was seven while the contention window itself started a T-state
	// late; that seven was compensating for the missing lead, and once
	// cont_lead went in the need for it went with it.
	// Was 32 counts - eight T-states - on the 48K and 128K, and that is
	// a whole fetch block. Measured against a real 48K with ulatest3,
	// which marks every T-state where an IO access was held:
	//
	//   real machine   contends through 14457..14462, the last block of
	//                  the display line
	//   ours           did not contend there at all
	//
	// The reason is the rotation itself. Eight T-states early moves the
	// window off the display by one block: tb_iowin prints ours starting
	// at T-states 2, 10 ... 114 - fifteen blocks - with the sixteenth
	// wrapped round to 218, which is in the border before the next line.
	// So the first block leaves the line at one end and the last block of
	// the raster falls outside the window at the other.
	//
	// It showed up in exactly one row of the test and nowhere else, which
	// is what a rotation does rather than a shift: inside the display the
	// two windows agree everywhere except the block that fell off, and
	// the block that wrapped landed in the border, where the test does
	// not look.
	wire signed [12:0] io_base =
		(MACHINE == MACHINE_S48)  ? 13'sd0  :
		(MACHINE == MACHINE_S128) ? 13'sd0  :
		(MACHINE == MACHINE_S3)   ? 13'sd0  : 13'sd0;
	// io_base is a count of T-states expressed in hcounter counts, so it
	// doubles with them in the scan-doubled mode.
	wire signed [12:0] hi_sum  = hc_sum
	                             + (VGA ? (io_base <<< 1) : io_base)
	                             + {{3{io_adj_eff[7]}}, io_adj_eff, 2'b00};
	wire signed [12:0] hi_wrap =
		(hi_sum < 0)      ? (hi_sum + hline) :
		(hi_sum >= hline) ? (hi_sum - hline) : hi_sum;
	wire [9:0] hc_io = hi_wrap[9:0];
	assign CONTENTION_IO = vpicture & ~hc_io[9]
	                       & ((VGA ? hc_io[5:3] : hc_io[4:2]) < cont_span);

	// The same window one T-state ahead, for the ULA port's write.
	//
	// A border write has to land when the CPU is let go, not when IORQ
	// and WR go low: a real 48K stops the CPU's clock before the IO
	// cycle's T2 edge, so the write happens after the wait. Here T2 has
	// already begun when the wait is decided - on the enable that ends
	// it - so the port has to know at the start of T2 whether that
	// enable will be withheld. Four hcounter increments fall between one
	// CPU enable and the next at 3.5MHz, whatever their phase, so the
	// window at hcounter plus one T-state is exactly the one the next
	// enable will meet. vpicture needs no lookahead: the window sits
	// well inside the line, so the line never changes under it.
	wire signed [12:0] hn_sum  = hi_sum + {9'd0, t_counts};
	wire signed [12:0] hn_wrap =
		(hn_sum < 0)      ? (hn_sum + hline) :
		(hn_sum >= hline) ? (hn_sum - hline) : hn_sum;
	wire [9:0] hc_ion = hn_wrap[9:0];
	assign CONTENTION_IO_NEXT = vpicture & ~hc_ion[9]
	                            & ((VGA ? hc_ion[5:3] : hc_ion[4:2]) < cont_span);


	// The border colour is latched rather than taken straight off the
	// port. zx-sizif-512's video.sv has:
	//
	//   border_update = (hc0[4:0] == 5'b10011) || (machine == PENT && ck7)
	//
	// - once per 8-pixel group on the Sinclair machines, every pixel
	// tick on Pentagon. The group is the part not kept here; see below.
	// Latching at all matters though. Using it combinationally, as this did, looks
	// finer but is not what a ULA does: the edge then lands wherever
	// inside a pixel the CPU happened to write, and where that is
	// depends on the CPU's phase. That is a border edge that will not
	// hold still to within a pixel or two.
	//
	// hcounter runs at twice the pixel rate here, so a pixel tick is
	// hcounter[0].
	//
	// Every machine samples at the pixel rate. The Sinclair machines
	// used to sample once per 8-pixel group instead, on the assumption
	// that the border follows the character grid the way the screen
	// fetch does. It does not: a ULA drives the border straight from the
	// port latch, with no character-cell boundary in the way, which is
	// why the pixel rate is what came out right for Pentagon on the
	// board. The group cost every border change up to eight pixels, and
	// on the board a demo drawing text in the border sat exactly that
	// far right of where it belongs.
	// The group is back, and with a phase this time.
	//
	// It was removed because putting it in moved a border-drawn text
	// demo eight pixels right - which is what a group does when its
	// boundary is in the wrong place, and is a reason to set the phase
	// rather than to drop the quantisation.
	//
	// Dropping it left the border able to change on any pixel, and a
	// real 48K cannot do that: its ULA takes the border once per
	// 8-pixel group, so a border edge can only ever land on a group
	// boundary. That is the whole of the four-pixel residual - half a
	// group, a position the machine being copied cannot produce - and
	// it is why no amount of delay or interrupt trimming would take it:
	// every knob moved the edge by whole pixels within a grid that
	// should not have existed.
	//
	// hcounter runs at twice the pixel rate, so a group is sixteen
	// counts. The phase is set to the display's own character grid: the
	// picture turns on at hcounter[2:1] == 2'b11, which puts cell
	// boundaries at count 7 of every sixteen.
	// The phase is a runtime trim now, on keypad - and +, so sixteen
	// values can be tried in half a minute instead of one per rebuild.
	reg     [2:0]   border_latched = 3'b000;
	wire            border_update = (MACHINE == MACHINE_PENT)
	                                ? (hcounter[0] == 1'b1)
	                                : (hcounter[3:0] == BORD_PHASE);
	// One further pixel of delay before it reaches the screen.
	//
	// With the interrupt at its authentic position the picture drawn in
	// the border still sat one pixel left of where a real Pentagon puts
	// it. That last pixel belongs to the border path rather than to the
	// interrupt - it is the same place the real machine's own
	// adjustment acts - so it is corrected here instead of by moving
	// the interrupt off the position that is otherwise right.
	//
	// It has to be clocked at the pixel rate to cost a pixel. Both
	// stages used to share border_update, which was the pixel rate only
	// on Pentagon - where this was measured. On the Sinclair machines
	// that enable arrived once every eight pixels, so the stage meant to
	// cost one pixel cost a whole character cell.
	//
	// Two further pixels on top of that, which are a correction for
	// something outside this file. T2Write=1 on the T80se instance in
	// ep4spectrum.v moves an OUT's IORQ and WR from T3 into T2, so the
	// ULA port latches a border write one T-state earlier than it used
	// to - and a T-state at 3.5MHz is two pixels, which is exactly how
	// far left the border moved when that went in. The write has to stay
	// early: it is what makes the write visible to T80 when it samples
	// WAIT at the end of T2, and contention, the turbo modes and DivMMC
	// all depend on that. So only its visible consequence is taken back,
	// here, where the machine's own border adjustment already acts.
	//
	// The cause is machine-independent, so this delay is too - it is not
	// a Pentagon-only trim, even though Pentagon is where it shows up
	// cleanest, having no contention to smear the OUT across a slot.
	// The chain is longer than the three stages the picture needs, so
	// the border OUTSIDE the display lines can be tapped at a different
	// point from the border beside them. BORD_ADJ picks that tap.
	//
	// This exists because the fault is confined to the border above and
	// below the raster: there the stripes sit right of where they
	// belong, while beside the raster they are correct. Moving the whole
	// frame cannot express that - it shifts all three areas alike, which
	// is why the interrupt trim did nothing useful. This knob moves only
	// the two areas that are wrong.
	//
	// Range: BORD_ADJ 0 keeps the present three stages, positive values
	// delay further (stripes move right), and it can be wound back to
	// zero stages for three pixels of left shift - no more, because
	// moving left further would mean tapping the chain before the value
	// exists. If the answer turns out to need more left than that, the
	// displacement is not in the output path and this knob will say so
	// by running out.
	// A whole line of history, written as a circular buffer rather than
	// a shift register so it costs one memory block instead of hundreds
	// of registers.
	//
	// The length is what makes a LEFT shift possible at all. Tapping the
	// chain can only ever delay, and the stripes above the raster need
	// to move left - which cannot be done by delaying, because the value
	// has not happened yet. But the border repeats line to line here
	// (the stripes are aligned vertically, no stagger), so delaying by
	// nearly a whole line is indistinguishable from advancing by the
	// remainder. Winding BORD_ADJ back past zero wraps to the far end of
	// the buffer and shows the same stripe one line older, which reads
	// on screen as a shift to the left.
	// A line-long buffer was tried here, so the border outside the
	// display lines could be shifted either way independently of the
	// border beside them. **It settled the question and was removed.**
	// No setting of it lined the stripes up, and on a text demo the
	// displacement turned out to vary ALONG the line - which no output
	// delay can produce, since a delay shifts a whole line equally. The
	// displacement is in how many T-states the CPU spends getting to
	// each OUT, not in when the border reaches the screen. It also cost
	// 94% of the device's logic, being 448 registers wide.
	reg     [2:0]   border_d1  = 3'b000;
	reg     [2:0]   border_d2  = 3'b000;
	reg     [2:0]   border_d3  = 3'b000;
	// The tap, and the second half of the border trim.
	//
	// The group phase above can place the latch anywhere inside a group,
	// but its floor is the OUT itself: wind it past that and the latch
	// belongs to the NEXT group, which on screen is a jump of eight
	// pixels the wrong way. That floor is real - a border cannot be
	// shown before the CPU has written it - but it is not the floor of
	// the border's position, because after the latch the value still
	// walks three pixel stages before it reaches the screen. Taking
	// those out moves it three pixels further left with the phase
	// untouched, which is exactly the travel the phase runs out of.
	//
	// Combinational, and border_out is no longer a register: the stages
	// it selects are all clocked at the pixel rate, so the output still
	// only changes on pixel boundaries. BORD_DELAY 3 selects border_d3,
	// which is the same three stages the registered border_d2 gave -
	// the default is bit-identical to what it replaces.
	//
	// Pentagon is held at three stages and does not follow the trim.
	// Its border was set against a real machine and is right; the trim
	// exists for the Sinclair machines, the same way the group phase
	// above only applies to them.
	wire    [1:0]   bord_delay_eff =
		(MACHINE == MACHINE_PENT) ? 2'd3 : BORD_DELAY;
	wire    [2:0]   border_raw =
		(bord_delay_eff == 2'd3) ? border_d3 :
		(bord_delay_eff == 2'd2) ? border_d2 :
		(bord_delay_eff == 2'd1) ? border_d1 : border_latched;

	// esh2_48 shows an eight-pixel dash, one raster line high, hard
	// against the left edge of the picture on the first display line,
	// which a real 48K does not. Border with a zero colour, picture with
	// an empty attribute and the seam between them all look the same on
	// a screen, so the border was inverted for one build to tell them
	// apart: the dash turned white with the rest of the border, so it is
	// the border path carrying a zero, and the picture side is ruled out.
	wire    [2:0]   border_out = border_raw;
	always @(posedge CLK or negedge nRESET) begin
		if (nRESET == 1'b0) begin
			border_latched <= 3'b000;
			border_d1      <= 3'b000;
			border_d2      <= 3'b000;
			border_d3      <= 3'b000;
		end else if (CLKEN == 1'b1) begin
			if (border_update == 1'b1)
				border_latched <= BORDER_IN;
			if (hcounter[0] == 1'b1) begin
				border_d1  <= border_latched;
				border_d2  <= border_d1;
				border_d3  <= border_d2;
				// 48K taps four pixels further down the chain, and its
				// interrupt sits two T-states earlier to match.
				//
				// The pair cancels for anything that takes the interrupt
				// as it comes: two T-states earlier is four pixels left,
				// four pixels of delay puts them back. It does not
				// cancel for a program that waits in HALT. There the
				// CPU polls the interrupt line every four T-states, so
				// acceptance cannot move by two - it either stays where
				// it was or jumps a whole step of eight pixels. Measured
				// on the board: ula48 did not move at all when the
				// interrupt went from 8 to 0, and the birds demo jumped
				// eight pixels.
				//
				// So the interrupt buys the birds eight pixels left and
				// the delay gives four of them back, leaving the four
				// that were wrong. Nothing else on the machine moves,
				// and Pentagon is not touched at all.
				// Every machine taps the same place again. The 48K used
				// to tap two pixels earlier, which was an attempt to
				// take the four-pixel residual out of the delay - the
				// chain measured two pixels of range in simulation and
				// the residual was four, so it could not reach. The
				// quantisation above is where that belongs.
			end
		end
	end

	// Output syncs
	// drive VSYNC to 1 in PAL mode for Minimig VGA cable
	assign nVSYNC = ~vsync;
	assign nHSYNC = ~hsync;
	assign nCSYNC = ~(vsync ^ hsync);
	// Combined HSYNC/CSYNC.  Feeds HSYNC to VGA HSYNC in VGA mode,
	// or CSYNC to the same pin in PAL mode
	assign nHCSYNC = (VGA == 1'b0) ? ~(vsync ^ hsync) : ~hsync;
	assign SCANLINE = vcounter[0];


	// Determine the pixel colour
	assign dot = pixels[7] ^ (flashcounter[4] & attr[7]); // Combine delayed pixel with FLASH attr and clock state

	// One pixel of delay on the PAPER, on the Sinclair machines only.
	//
	// The border path has a floor: with every output stage taken out it
	// shows the value the moment the CPU latched it, and nothing can put
	// it earlier. On the board that floor still left the border one
	// pixel right of where a real 48K puts it - measured, not guessed:
	// three stages read four pixels out, two stages read three, no
	// stages read one, the same pixel each time. A fixed skew between
	// the two paths, not anything to do with when the OUT happens.
	//
	// A pixel cannot be taken off the border, so it is added to the
	// picture instead. The window moves with the pixels, so the paper is
	// not clipped: the whole picture sits one pixel right in the frame
	// and the border stands still, which is the same thing as the border
	// moving one pixel left against the picture.
	//
	// This is what makes ula48 correct on the board. It was taken out
	// once, on a misreading, and every demo's border moved with it.
	//
	// Pentagon keeps the undelayed path - its border was set against a
	// real machine and is right as it stands.
	// Nine pixels, not one.
	//
	// One was the skew between the two output paths. The other eight are
	// a whole group, and they are here because nothing else can move the
	// border by a group uniformly. The group phase moves the GRID: each
	// write snaps to the next boundary, so demos whose writes sit at
	// different remainders answer differently and no single setting
	// serves them all. Delaying the paper touches the border path not at
	// all, so every band of every demo moves by exactly the same amount.
	//
	// The cost is that the picture sits nine pixels right in the frame.
	reg     [8:0]   picture_d = 9'b0;
	reg     [8:0]   dot_d     = 9'b0;
	reg     [7:0]   attr_d [0:8];
	integer         pd;
	always @(posedge CLK or negedge nRESET) begin
		if (nRESET == 1'b0) begin
			picture_d <= 9'b0;
			dot_d     <= 9'b0;
			for (pd = 0; pd < 9; pd = pd + 1) attr_d[pd] <= 8'b0;
		end else if (CLKEN == 1'b1 && hcounter[0] == 1'b1) begin
			picture_d <= {picture_d[7:0], picture};
			dot_d     <= {dot_d[7:0], dot};
			attr_d[0] <= attr;
			for (pd = 1; pd < 9; pd = pd + 1) attr_d[pd] <= attr_d[pd-1];
		end
	end
	// board. Pentagon none - its border was set against a real machine.
	// The picture is delayed nine pixels and the border two, and the two
	// were tuned separately. Setting them equal for one build to see
	// whether esh2_48's dash was a seam mismatch answered no: the border
	// moved eight pixels clear of the raster, which is what these numbers
	// balance out in normal operation, so the seam is aligned and the
	// dash is something else.
	wire [3:0] pap_tap =
		(MACHINE == MACHINE_S48)  ? 4'd9 :
		(MACHINE == MACHINE_S128) ? 4'd9 :
		(MACHINE == MACHINE_S3)   ? 4'd9 : 4'd0;
	wire            picture_s = (pap_tap == 4'd9) ? picture_d[8] :
	                            (pap_tap == 4'd8) ? picture_d[7] : picture;
	wire            dot_s     = (pap_tap == 4'd9) ? dot_d[8] :
	                            (pap_tap == 4'd8) ? dot_d[7] : dot;
	wire    [7:0]   attr_s    = (pap_tap == 4'd9) ? attr_d[8] :
	                            (pap_tap == 4'd8) ? attr_d[7] : attr;


	// ------------------------------------------------------------
	// On-screen line: clock, machine, memory
	//
	// Sits in the top border, so it covers nothing of the picture, and
	// appears only when one of the three things it reports changes. The
	// old value is held for half a second, then the new one for a second,
	// then it goes. Watching it change is what makes it readable - a
	// value that simply appears leaves you guessing what it was before.
	//
	// Nothing here touches timing. It is a mux on the colour outputs,
	// after the whole fetch and contention path, so the raster and the
	// border stay exactly where they were put.
	// ------------------------------------------------------------
`include "osd_font.vh"
`include "osd_text.vh"

	// Eight lines of the top border, well clear of the picture, and the
	// same 256 pixels the picture occupies so the ends line up with it.
	// Which line the text sits on, per machine. Pentagon has a 320-line
	// frame where the others have 312, so the same number lands in a
	// different part of its top border - on the board the line was
	// running off the top. Four lines is half a character cell.
	wire [8:0] OSD_LINE = (MACHINE == MACHINE_PENT) ? 9'd300 : 9'd296;
	localparam [9:0] OSD_X0   = 10'd6;

	wire [9:0] osd_dx   = hcounter - OSD_X0;
	wire       osd_inx  = (hcounter >= OSD_X0) && (hcounter < OSD_X0 + 10'd528);
	wire       osd_iny  = (vcounter[9:1] >= OSD_LINE)
	                      && (vcounter[9:1] < OSD_LINE + 9'd8);
	// How many character cells the WHOLE line is moved RIGHT, one row per
	// machine. Each machine has its own sync offset and so its own place
	// on the screen; this puts the line back where the others have it.
	//
	// Right, not left. Done on the column index, so a screen position
	// shows the character from one cell back - and the columns before
	// the shift have nothing to show, so they are blanked rather than
	// wrapping round to the far end of the line.
	wire [4:0] osd_shift =
		(MACHINE == MACHINE_S48)  ? 5'd1 :
		(MACHINE == MACHINE_S128) ? 5'd1 :
		// +2A/+3 moves a whole cell left at the sync, so the line is
		// given a cell back here and stays where it was on the screen.
		(MACHINE == MACHINE_S3)   ? 5'd1 : 5'd0;
	// Six bits and a window one cell wider than the text. The line is
	// 32 characters and the shift pushes the last of them - the K of the
	// memory size - into what would be column 32, so both the index and
	// the window have to reach it.
	wire [5:0] osd_rawcol = osd_dx[9:4];
	wire       osd_incol  = (osd_rawcol >= {1'b0, osd_shift})
	                        && ((osd_rawcol - {1'b0, osd_shift}) <= 6'd31);
	wire [5:0] osd_col    = osd_rawcol - {1'b0, osd_shift};
	wire [2:0] osd_px   = osd_dx[3:1];
	wire [2:0] osd_row  = vcounter[3:1] - OSD_LINE[2:0];

	// A frame tick, taken where the line counter wraps.
	reg        osd_vprev = 1'b0;
	wire       osd_frame = (vcounter[9:1] == 9'd0) && (osd_vprev == 1'b0);

	// What changed, and what it was before it changed.
	reg  [1:0] osd_mc_now = 2'd3, osd_mc_old = 2'd3;
	reg  [1:0] osd_sp_now = 2'd0, osd_sp_old = 2'd0;
	reg        osd_ex_now = 1'b0, osd_ex_old = 1'b0;
	reg  [6:0] osd_timer  = 7'd0;
	reg  [1:0] osd_state  = 2'd0;   // 0 off, 1 showing the old, 2 the new
	// A key press waiting to be acted on, counted down in frames rather
	// than acted on at once - see where it is used below.
	reg  [2:0] osd_req    = 3'd0;

	always @(posedge CLK or negedge nRESET) begin
		if (nRESET == 1'b0) begin
			osd_state <= 2'd0;
			osd_timer <= 7'd0;
			osd_mc_now <= MACHINE; osd_mc_old <= MACHINE;
			osd_sp_now <= OSD_SPEED; osd_sp_old <= OSD_SPEED;
			osd_ex_now <= OSD_EXT; osd_ex_old <= OSD_EXT;
			osd_vprev <= 1'b0;
			osd_req <= 3'd0;
		end else if (OSD_POKE == 1'b1) begin
			// Set on ANY clock, not inside the CLKEN branch below. The
			// press is one clock of 28MHz wide and the video enable comes
			// every other clock, so half of them landed between enables
			// and vanished - which on the board was the line appearing
			// only on the second press.
			osd_req <= 3'd3;
		end else if (CLKEN == 1'b1) begin
			osd_vprev <= (vcounter[9:1] == 9'd0);

			if (MACHINE != osd_mc_now || OSD_SPEED != osd_sp_now
			    || OSD_EXT != osd_ex_now) begin
				osd_mc_old <= osd_mc_now; osd_mc_now <= MACHINE;
				osd_sp_old <= osd_sp_now; osd_sp_now <= OSD_SPEED;
				osd_ex_old <= osd_ex_now; osd_ex_now <= OSD_EXT;
				osd_req    <= 3'd0;
				if (osd_state == 2'd0) begin
					// Coming from nothing: hold what it was for half a
					// second first, so the change can be seen happening.
					osd_state <= 2'd1;
					osd_timer <= 7'd25;
				end else begin
					// Already on screen - the old value is being read
					// right now, so swap it at once. Half a second of it
					// again would only look like the key was ignored.
					osd_state <= 2'd2;
					osd_timer <= 7'd100;
				end
			end else if (osd_req != 3'd0) begin
				// Not acted on the moment the key arrives.
				//
				// A frequency change lands a few microseconds later than
				// the press: the CPU only changes speed on a safe
				// boundary. Acting at once meant the test above had not
				// seen the change yet, this branch ran instead, and the
				// line jumped straight to the new value - the one case
				// where the half second of the old value went missing.
				// The machine and the memory size change in the same
				// clock as the key, which is why only the frequency
				// showed it.
				//
				// So the press waits a couple of frames. If a value
				// really changes, the branch above cancels the wait and
				// does it properly; if nothing changes, the press still
				// gets its answer here.
				if (osd_frame == 1'b1) begin
					osd_req <= osd_req - 3'd1;
					if (osd_req == 3'd1) begin
						osd_state <= 2'd2;
						osd_timer <= 7'd100;
					end
				end
			end else if (osd_frame == 1'b1) begin
				if (osd_timer != 7'd0)
					osd_timer <= osd_timer - 7'd1;
				else if (osd_state == 2'd1) begin
					osd_state <= 2'd2;
					osd_timer <= 7'd100;  // two seconds on the new value
				end else
					osd_state <= 2'd0;
			end
		end
	end

	wire [1:0] osd_mc = (osd_state == 2'd1) ? osd_mc_old : osd_mc_now;
	wire [1:0] osd_sp = (osd_state == 2'd1) ? osd_sp_old : osd_sp_now;
	wire       osd_ex = (osd_state == 2'd1) ? osd_ex_old : osd_ex_now;

	wire [5:0] osd_glyph = osd_text(osd_mc, osd_sp, osd_ex, osd_col);
	wire [7:0] osd_bits  = osd_font({osd_glyph, osd_row});
	wire       osd_on    = (OSD != 0) && (osd_state != 2'd0) && osd_inx && osd_iny
	                       && osd_incol
	                       && (blanking == 1'b0)
	                       && osd_bits[3'd7 - osd_px];
	assign OSD_ACTIVE = osd_on;

	assign red = (osd_on == 1'b1) ? 1'b0 :
		(picture_s == 1'b1 && dot_s == 1'b1) ? attr_s[1] :
		(picture_s == 1'b1 && dot_s == 1'b0) ? attr_s[4] :
		(blanking == 1'b0) ? border_out[1] :
		1'b0;
	assign green = (osd_on == 1'b1) ? 1'b1 :
		(picture_s == 1'b1 && dot_s == 1'b1) ? attr_s[2] :
		(picture_s == 1'b1 && dot_s == 1'b0) ? attr_s[5] :
		(blanking == 1'b0) ? border_out[2] :
		1'b0;
	assign blue = (osd_on == 1'b1) ? 1'b0 :
		(picture_s == 1'b1 && dot_s == 1'b1) ? attr_s[0] :
		(picture_s == 1'b1 && dot_s == 1'b0) ? attr_s[3] :
		(blanking == 1'b0) ? border_out[0] :
		1'b0;
	// The line is drawn WITH bright, which changes nothing about how it
	// looks: ep4spectrum gives OSD_ACTIVE a duty of its own and ignores
	// the colour bits entirely while it is up, and red and blue are zero
	// here so their brightness cannot show either.
	//
	// It is set so the doubled mode can find the line again. There it
	// arrives through a line buffer, and OSD_ACTIVE - which is in the
	// undoubled timebase - no longer lines up with it; the text came out
	// with a sideways shadow. Every M9K is spoken for, so the buffer
	// cannot carry a flag of its own. The line is drawn over the border,
	// where brightness is never set on anything else, so brightness IS
	// the flag and it costs no storage.
	assign bright = (osd_on == 1'b1) ? 1'b1 :
		(picture_s == 1'b1) ? attr_s[6] : 1'b0;

	// Re-register video output to DACs to clean up edges
	always @(posedge CLK or negedge nRESET) begin
		if (nRESET == 1'b0) begin
			// Asynchronous clear
			R <= 4'b0000;
			G <= 4'b0000;
			B <= 4'b0000;
		end else begin
			// Output video to DACs
			R <= {red, {3{bright & red}}};
			G <= {green, {3{bright & green}}};
			B <= {blue, {3{bright & blue}}};
		end
	end


	// This is what the contention model is supposed to look like.
	// We may need to emulate this to ensure proper compatibility.
	//
	// At vcounter = 0 and hcounter = 0 we are at
	// 14336*T since the falling edge of the vsync.
	// This is where we start contending RAM access.
	// The contention pattern repeats every 8 T states, with
	// CPU clock held during the first 6 of every 8 T states
	// (where one T state is two ticks of the horizontal counter).
	// Two screen bytes are fetched consecutively, display first
	// followed by attribute.  The cycle looks like this:
	// hcounter[3..1] = 000 Fetch data 1  nWAIT = 0
	//                  001 Fetch attr 1          0
	//                  010 Fetch data 2          0
	//                  011 Fetch attr 2          0
	//                  100                       1
	//                  101                       1
	//                  110                       0
	//                  111                       0

	// What we actually do is the following, interleaved with CPU RAM access
	// so that we don't need any contention:
	// hcounter[2..0] = 000 Fetch data (LOAD)
	//					001 Fetch data (STORE)
	//					010 Fetch attr (LOAD)
	//					011 Fetch attr (STORE)
	//					100 Idle
	//					101 Idle
	//					110 Idle
	//					111 Idle
	// The load/store pairs take place over two clock enables.  In VGA mode
	// there is one picture/attribute pair fetch per CPU clock enable.  In PAL
	// mode every other tick is ignored, so the picture/attribute fetches occur
	// on alternate CPU clocks.  At no time must a CPU cycle be allowed to split
	// a LOAD/STORE pair, as the bus routing logic will disconnect the memory from
	// the CPU during this time.

	// First 192 lines are picture
	//
	// Frame geometry, taken from zx-sizif-512 (cpld/rtl/video.sv for the
	// line and frame totals, cpld/rtl/cpu.sv for the interrupt). One
	// T-state is four hcounter counts here - hcounter runs at 14MHz and
	// the CPU at 3.5MHz - so a 224 T-state line is 896 counts and a 228
	// T-state line is 912. Sizif counts horizontally in pixels (7MHz),
	// which is half our rate, hence the doubling of its interrupt
	// positions.
	//
	//   machine    T/line  lines   T/frame   INT line  INT pos  INT len
	//   48K          224     312    69888      248        0       32 T
	//   128K         228     311    70908      248        2 T     36 T
	//   +2A/+3       228     311    70908      248        2 T     36 T
	//   Pentagon     224     320    71680      239      161 T     32 T
	//
	// vcounter[9:1] is the real line number, so its limit is not doubled.
	// The line and frame lengths are declared with the contention window
	// near the top of the file, since it needs them.

	// Getting the horizontal position wrong shifts everything a demo
	// draws relative to the interrupt - fired at the start of the line
	// instead, raster bars come out visibly too high.
	// INT_VADJ trims the line, one sixteenth of a line a step. Which line
	// the interrupt falls on sets where in the frame everything a program
	// draws from it lands, so an entry that is out shows as border
	// effects sitting above or below where they belong.
	//
	// 48K's 247 is 245 with the board's trim of 0x21 - thirty-three
	// sixteenths, two lines and a sixteenth - folded in, the sixteenth
	// going to the position below. Set with a demo drawing border
	// stripes: 0x21 placed them best, and moving off it either way put
	// misplaced stripes somewhere else in the raster.
	//
	// 245 was Sizif's 248 less three lines, also measured here. 128K and
	// +2A/+3 keep it: the trim above was set on 48K, and folding it into
	// an entry those two share would move machines nobody has checked.
	// 48K's 248 and the position of 8 below are not eyeballed - they are
	// the only pair that gives the published figure. A 48K puts exactly
	// 14336 T-states between the interrupt and the first pixel of the
	// screen, and 64 whole lines at the picture's own horizontal start
	// is 64 * 896 counts = 57344 = 14336 T on the nose.
	//
	// The board-trimmed 247 and 880 that stood here came to 14342, six
	// T-states early - twelve pixels, which is about what setting it by
	// eye against a demo can resolve.
	// 128K and +2A/+3 use 248 as well, checked on the board 2026-08-17
	// with the Page Up / Page Down trim: both wanted the frame three
	// lines lower than 245 put it, which is exactly 248. So the "less
	// three lines" that came in with Sizif's table was wrong for them
	// too, and 48K was simply the machine where it got corrected first.
	// Pentagon keeps its own 239, set on the board against a demo that
	// draws in the border.
	// 48K is 247 rather than 248 because its position below is eight
	// counts - two T-states - into the tail of the previous line. See
	// int_hpos_base.
	// 48K sits one line earlier at position 888, which is eight steps -
	// two T-states - before position 0 of line 248. Written that way
	// because the counter cannot go below zero: a negative position
	// wraps to a huge number and no interrupt is generated at all, which
	// is a machine that will not start.
	// 48K sits a line earlier, and its position below is near the end of
	// that line: (247, 871) is thirty-two counts - eight T-states -
	// before (248, 7). Written as a line and a position rather than as a
	// negative offset, because the position cannot go below zero: it
	// wraps to a huge number and no interrupt is generated at all.
	//
	// Why eight T-states early, when the entry that puts the interrupt
	// at the published 14336 is (248, 7): the top border is the only
	// part of the screen that follows the interrupt at all. Everything
	// from the first display line down is re-snapped by IO contention,
	// and moving the interrupt does not move it - measured on the board,
	// where a change of under two T-states moved the top border a whole
	// group and left the rest of the border where it was. So this entry
	// is the only knob in the machine that acts on the top border alone,
	// and on the board the top border needs eight T-states.
	//
	// That leaves a real discrepancy on the record: a program's first
	// border write lands eight T-states later here than on a 48K, and
	// this entry hides it rather than fixing it. It is not in the core -
	// tb_intack.v measures interrupt acceptance at 13 T-states for IM1
	// and 19 for IM2, exactly a Z80's, with HALT making no difference -
	// and it is not a drift, because the board shows the top border's
	// stripes vertical, so nothing accumulates across the 14336.
	wire [8:0] int_line_base =
		(MACHINE == MACHINE_PENT) ? 9'd239 :
		9'd248;
	// Interrupt position. The table entry is zx-sizif-512's converted;
	// Pentagon's was then set on the board, where the picture drawn in
	// the border shows it directly.
	// INT_ADJ trims the position, two counts - one pixel - a step. Only
	// Pentagon's entry has been set against a real machine; the others
	// are zx-sizif-512's converted and have never been checked on the
	// board, which is what the trim is back for.
	// Pentagon's 622 was set the same way.
	// 128K and +2A/+3 are still Sizif's untouched.
	//
	// 48K was 8, and that is two CPU T-states too late. The testbench
	// measures the frame directly - `INT -> first paper pixel` - and it
	// came out 14335 where a 48K publishes 14336. On top of that the CPU
	// does not see nIRQ when the video asserts it: cpu_irq_n_sync
	// resamples on the CPU's own enable, and since the enables sit on
	// counter 7 and 15 while hcounter steps on the even counts, the
	// register holds the edge for exactly one whole T-state before the
	// CPU can sample it. So what a program actually gets is 14334.
	//
	// Four hcounter counts are one T-state, so 8 -> 0 hands both back:
	// the video's own figure becomes 14337 and the CPU's - the one that
	// decides where a program's border writes land - becomes 14336.
	//
	// This is not the one-T-state trim the note above `int_adj` in
	// ep4spectrum.v warns off. That one cancelled the resampler alone
	// and left the geometry a T-state short; this is both, and it is the
	// interrupt-to-raster phase ula48's top border draws against.
	//
	// Then two more, for T80's own interrupt path. The testbench times
	// the gap from the edge to the start of the acknowledge with the CPU
	// halted, and across eight phases it comes out 2,2,3,3,4,4,5,5 - a
	// clean span of four, so the 4-T-state M1 cycles T80 runs in HALT
	// are right, but the whole span sits two T-states above the 0..3 a
	// Z80 gives. That is `INT_s`, which latches ~INT_n on CEN while the
	// decision reads it at T_Res, one T-state later, plus the pipelining
	// of IntCycle itself. It is a flat latency, not a missed boundary,
	// so handing the interrupt over two T-states early cancels it exactly
	// - on every phase, and against any instruction's boundary grid.
	//
	// 0 - 8 counts is the tail of the previous line: hence 888 here and
	// 247 rather than 248 above. What the CPU is shown is now 14338
	// before the first pixel, and it acknowledges where a Z80 handed the
	// interrupt at 14336 would.
	// 48K is back at the value b1e517e DERIVED rather than tuned: a 48K
	// puts exactly 14336 T-states between the interrupt and the first
	// pixel, and 64 whole lines at the picture's own horizontal start is
	// 64 * 896 = 57344 counts = 14336 T. Line 248, position 8.
	//
	// It had since been walked back four T-states in two steps - 8 -> 0
	// (4fac427) and then 0 -> 888 with the line at 247 (219544b) - each
	// time to cancel the CPU-side latency before the interrupt. That
	// reasoning does not hold for a demo that synchronises on HALT.
	// Moving the interrupt and removing latency enter the acceptance as
	// the same sum, so they are interchangeable; but the acceptance lands
	// on the CPU's 4-T-state poll grid either way, so neither can move it
	// by less than four. Measured on the board with the phase brought out
	// on keypad 0 and . : four consecutive trim values change nothing at
	// all, then it jumps eight pixels. Compensating here bought a jump
	// between grid points and was read as progress.
	//
	// So the compensation comes out and the derived figure goes back in.
	// What is left over after it - four pixels on the birds demo - is not
	// in the acceptance at all, and no value here will reach it.
	// Pentagon moves 622 -> 630: four pixels right, measured on the board.
	//
	// The counter runs at four steps per T-state - 896 of them across a
	// 224-T line - so a step is half a pixel and eight of them are the
	// four asked for. Which is also two T-states, and that is not a
	// coincidence: 622 was set while the CPU still lost two T-states
	// before taking an interrupt. Removing that latency moved every
	// machine, and this entry was never brought back in step. The figure
	// was predicted at the time and left unverified for want of a working
	// Pentagon to check it on; there is one now, and it reads as four
	// pixels, which is what two T-states look like.
	wire [9:0] int_hpos_base =
		(MACHINE == MACHINE_PENT) ? 10'd630 :
		// 48K is 7, and that is measured rather than derived.
		//
		// tb_intgeo.v runs this module for a frame and counts from the
		// nIRQ edge to the first paper pixel. 7 is the entry that makes
		// that count 57344 - exactly 14336 T-states, the published
		// figure - and it lands on a CPU T-state boundary, so what a
		// program is handed is the same 14336 with nothing to round.
		//
		// It was 8 once, then 0. Zero was right at the time: it handed
		// back two T-states, one of geometry and one that
		// cpu_irq_n_sync was eating - a register that clocked nIRQ on
		// the CPU's own enable. That register is gone,
		// ep4spectrum.v feeds the core directly now, and half the
		// compensation went with it while the whole of it stayed here.
		// The interrupt has been arriving a T-state and three quarters
		// early ever since: 57351 counts against 57344.
		(MACHINE == MACHINE_S48)  ? 10'd5   :
		// One row per machine from here, so a change to one cannot move
		// another.
		//
		// +2A/+3 is 6, not 8. Eight is a multiple of four counts, which
		// puts the nIRQ edge exactly on the CPU's sampling instant - and
		// an edge arriving exactly when the CPU samples may be taken this
		// T-state or the next, decided by nothing more than propagation.
		// On the board that is the demo starting sometimes with the
		// border shimmering and sometimes perfectly clean. Two counts
		// earlier is half a T-state: the acceptance stays in the same
		// T-state and stops being a race. The 48K needed the same, 7 to
		// 5, for the same reason.
		//
		// 128K was 8, and it kept the race the other two were moved off.
		// Measured on the board: counting raster T-states from the nIRQ
		// edge to the first contended one gave 14363, where the published
		// figure for a 128K is 14362 and our 48K reads its own 14336
		// exactly. One T-state over, and not steadily - the acceptance
		// point wandered by a T-state from frame to frame, which is this
		// race and nothing else.
		//
		// The screen showed it as eight pixels rather than two, because
		// contention amplifies it: a T-state of shift moves the accesses
		// that follow across the 6,5,4,3,2,1,0,0 steps, so a one-T error
		// at the interrupt comes out as four at the border. That is why
		// scroll17-128 and ula128 jitter while ula48 - the same program
		// for the other machine - is exact.
		//
		// Fourteen, and the route there is worth keeping because two
		// earlier answers were wrong for instructive reasons.
		//
		// Ten was tried first: two counts is half a T-state, enough to
		// leave the sampling instant, and the border went on jittering.
		// It also could not have shown up on the meter, which counts CPU
		// enables from the nIRQ edge and so only moves in whole T-states
		// - a half-T shift leaves the edge between the same two pulses.
		//
		// Deriving it from the raster does not work either: by that
		// route the 48K's 5 should read 14334.75 and it measures 14336
		// exactly, so the model is wrong somewhere and cannot be trusted
		// to place another machine.
		//
		// What does hold is the difference. Whichever convention is
		// used - 14336 and 14362, or 14335 and 14361 - the 128K sits 26
		// T-states after the 48K. Ours measured 27, so the interrupt
		// wanted moving one whole T-state later: four counts, 10 to 14.
		// Fourteen is 2 mod 4, the same residue as 10 and as the +2A/+3
		// entry, so it stays clear of the sampling instant instead of
		// landing back on it the way 12 would.
		(MACHINE == MACHINE_S3)   ? 10'd6   :
		(MACHINE == MACHINE_S128) ? 10'd14  :
		// The +2A/+3 had no row of its own and fell through to zero,
		// in a table whose own comment says one row per machine. Zero
		// is fourteen counts - three and a half T-states - before the
		// 128K's entry, and libspectrum wants the +2A/+3's first pixel
		// three T-states AFTER the 128K's: 14365 against 14362. Later
		// first pixel means the interrupt comes earlier in the line, so
		// twelve counts below the 128K's fourteen.
		//
		// The fall-through was within half a T-state of that by
		// accident, which is exactly why it went unnoticed.
		(MACHINE == MACHINE_S3)   ? 10'd2   :
		                            10'd0;
	// Wrapped into the line rather than added raw.
	//
	// The 48K entry is 0, so any negative trim took the position below
	// zero, where a ten-bit counter turns it into a huge number: the
	// window then matched nothing, no interrupt was generated at all
	// and the machine stopped dead. That is what trimming left did on
	// the board - and left is exactly where the right position appears
	// to be, so it could not be reached.
	// One sixteenth of a line. Both line lengths here divide by sixteen
	// exactly - 896 counts for 224 T-states gives 56, and 912 for 228
	// gives 57 - so sixteen steps come to precisely one line. Thirty-two
	// would not: 912 does not divide by it.
	wire signed [12:0] heighth = hline >>> 4;

	// The vertical trim is in sixteenths, so it splits into whole lines
	// and a part of a line that has to be carried into the position.
	// A whole line a step could not place the interrupt on the board -
	// two was short, three too far - and an eighth still could not:
	// eleven eighths left an artefact at the right edge and twelve moved
	// it to the left.
	//
	// Shifting right rounds towards minus infinity, which is what makes
	// the low four bits the remainder for negative values too - -1 is
	// -1 line plus fifteen sixteenths.
	wire signed [8:0] vadj_lines = $signed(INT_VADJ) >>> 4;
	wire       [3:0]  vadj_frac  = INT_VADJ[3:0];

	wire signed [12:0] int_hpos_raw =
		{3'b000, int_hpos_base} + {int_adj_eff[11], int_adj_eff}
		+ $signed({1'b0, vadj_frac}) * heighth;

	// The fraction can push the position past the end of the line, and
	// then the interrupt belongs on the next line - so the wrap counts
	// how many lines it carried rather than just folding the position.
	wire cy1 = (int_hpos_raw >= hline);
	wire signed [12:0] hp1 = cy1 ? (int_hpos_raw - hline) : int_hpos_raw;
	wire cy2 = (hp1 >= hline);
	wire signed [12:0] hp2 = cy2 ? (hp1 - hline) : hp1;
	// Two borrows, not one. The trim is wide enough now to carry the
	// interrupt more than a line back, and a single borrow left anything
	// past that negative - which wraps to a huge position and generates
	// no interrupt at all, a machine that will not start.
	wire bw1 = (hp2 < 0);
	wire signed [12:0] hp3 = bw1 ? (hp2 + hline) : hp2;
	wire bw2 = (hp3 < 0);
	wire signed [12:0] hp4 = bw2 ? (hp3 + hline) : hp3;
	wire [9:0] int_hpos = hp4[9:0];

	wire signed [9:0] int_line_s = $signed({1'b0, int_line_base})
		+ {{1{vadj_lines[8]}}, vadj_lines}
		+ (cy1 ? 10'sd1 : 10'sd0) + (cy2 ? 10'sd1 : 10'sd0)
		- (bw1 ? 10'sd1 : 10'sd0) - (bw2 ? 10'sd1 : 10'sd0);
	wire [8:0] int_line = int_line_s[8:0];
	// The pulse, in counts - four to the T-state, so it doubles in the
	// doubled mode.
	//
	// This was "32 on the Sinclair machines, 36 on the 228-count ones",
	// which groups the +2A/+3 with the 128K and Pentagon with the 48K.
	// libspectrum/timings.c groups them the other way round: the
	// ferranti_7c frame the 128K and +2 use gives 36, the amstrad_asic
	// frame of the +2A/+3 gives 32, and Pentagon gives 36. So the two
	// machines that were not measured here had each other's figure.
	wire [9:0] int_len =
		((MACHINE == MACHINE_S48)  ? 10'd128 :   // 32 T
		 (MACHINE == MACHINE_S128) ? 10'd144 :   // 36 T
		 (MACHINE == MACHINE_S3)   ? 10'd128 :   // 32 T
		                             10'd144)     // 36 T, Pentagon
		<< (VGA ? 1 : 0);

	// Fetch address registers, after zx-sizif-512's video.sv.
	//
	// The address used to be generated combinationally from the live
	// counters, which only works while the fetch is nailed to a fixed
	// memory cycle. Now that the CPU has priority and video takes
	// whatever cycle is free, a request can be served a cycle or two
	// later than it was made - by which time the live counters have
	// moved on and point somewhere else entirely. Capturing the group's
	// address once, up front, makes a displaced read still fetch the
	// right byte.
	reg     [8:1]   vaddr_r;
	reg     [8:4]   haddr_r;
	// 0 = pixels, 1 = attribute, 2 = both done for this group
	// Set when a CPU write has overtaken the fetch for the byte still
	// waiting here, so the answer from memory cannot undo it. Cleared
	// when the next group's fetch is issued.
	reg             pix_fwd  = 1'b0;
	reg             attr_fwd = 1'b0;

	// The other half of the same problem, and the one the flags above do
	// not reach. A write does not land in the chip the moment the CPU
	// makes it: it goes through the arbiter. If the fetch asks for that
	// address a T-state or two later, the memory hands back what was
	// there BEFORE the write, and nothing downstream can tell. The write
	// happened before the forwarding window, so it looks accounted for -
	// it is accounted for wrongly.
	//
	// So remember the last write for a few clocks and check the answer
	// against it. The counter is in CLK ticks: 28MHz, eight to a
	// T-state, so 24 covers three T-states, more than the arbiter takes.
	reg  [12:0]     late_a = 13'd0;
	reg   [7:0]     late_d = 8'd0;
	reg   [4:0]     late_age = 5'd0;
	wire            late_live = (late_age != 5'd0);

	// The window runs from the fetch to the moment the byte is actually
	// wanted, and those moments are not the group boundary. Further down
	// this file the display takes them at hcounter[3:0] == 0011 for the
	// character cell and 0111 for the attribute - inside the NEXT group,
	// three and seven counts past the boundary.
	//
	// Three versions of this forwarding assumed the boundary and stopped
	// at count 15, which is three counts short for the cell and seven for
	// the attribute. That is what left holes: the diagnostic counter read
	// 7 hits at 14333, none at 14334 and one at 14335, because a write
	// straddling the end of the window catches it by an edge or misses it
	// altogether. The answer was in the file the whole time and I guessed
	// three times instead of reading it.
	// From the fetch at count 12 to the moment each byte is taken - 7 for
	// the cell, 11 for the attribute - both a T-state later than before.
	wire fwd_win_pix  = (hcounter[3:0] >= 4'd12) | (hcounter[3:0] < 4'd7);
	wire fwd_win_attr = (hcounter[3:0] >= 4'd12) | (hcounter[3:0] < 4'd7);
	wire fwd_a_pix    = (SCR_A == {vaddr_r[8:7], vaddr_r[3:1],
	                               vaddr_r[6:4], haddr_r});
	wire fwd_a_attr   = (SCR_A == {3'b110, vaddr_r[8:7],
	                               vaddr_r[6:4], haddr_r});

	// DIAGNOSTIC: not the forwarding into pixels_next, which is known to
	// work, but the substitution at the moment the byte goes to the
	// screen - the one that is supposed to buy the last T-state and has
	// not. Zero here says the comparison never matches there and the
	// remaining T-state is somewhere else entirely.
	assign FWD_HIT = (hcounter[9] == 1'b0) & (hcounter[3] == 1'b0)
	               & (hcounter[1] == 1'b1) & late_live
	               & ((hcounter[2] == 1'b0)
	                  ? (late_a == {vaddr_r[8:7], vaddr_r[3:1],
	                                vaddr_r[6:4], haddr_r})
	                  : (late_a == {3'b110, vaddr_r[8:7],
	                                vaddr_r[6:4], haddr_r}));
	reg     [1:0]   read_step;
	reg             fetch_gen = 1'b0;
	reg     [7:0]   pixels_next;
	reg     [7:0]   attr_next;
	// The floating bus on port 0xFF, from zx-sizif-512's video.sv:
	//
	//   port_ff_attr   = (machine == PENT) || hc[3:1] == 6 || hc[3:1] == 0
	//   port_ff_bitmap = hc[3] && hc[1]
	//   port_ff_active = screen_read && (attr || bitmap)
	//   port_ff_data   = attr ? attr_next : bitmap ? bitmap_next : FF
	//
	// Reading an unattached port on a real machine picks up whatever
	// the ULA is fetching at that moment, and programs use it to find
	// where the raster is. Pentagon always gives the attribute; the
	// Sinclairs give the attribute or the bitmap depending on where in
	// the fetch they are caught, and 0xFF elsewhere.
	//
	// Sizif's hc runs at the pixel rate, so its hc[3:1] is hcounter[4:2]
	// here and hc[3], hc[1] are hcounter[4], hcounter[2].
	// Measured against a real 48K with ulatest3, which prints what port
	// $FF gives at each T-state. hcounter[4:2] is the T-state's index in
	// the eight-T-state fetch block. The real machine:
	//
	//   index  0  1  2  3    4    5    6    7
	//          FF FF FF bmp  attr bmp  attr FF
	//
	// and reads 00 40 01 41 there - two character cells and their two
	// attributes, four different bytes.
	//
	// What was here put the attribute at 6 and 0 and the bitmap at 5 and
	// 7, which is the same window moved two T-states late. The board then
	// printed FF FF FF FF 01 41 01 41: the first pair of the block falls
	// outside the window entirely and the second is handed out twice.
	// Index 5 agreed with the real machine, and that agreement is what
	// made the fault look small - it is the one place where a window two
	// T-states out still overlaps the true one.
	//
	// Written as bit tests because the indices do not sit on a mask:
	// the attribute is at 4 and 6, which is hcounter[4] with hcounter[2]
	// clear; the bitmap is at 3 and 5, where hcounter[2] is set and
	// hcounter[4] and hcounter[3] differ.
	// Moved with the fetch: these registers now hold their bytes a
	// T-state later, so the indices that expose them move a T-state too,
	// from 3,4,5,6 to 4,5,6,7. Same output as the real machine gives,
	// which is what ulatest3 was made to agree with.
	wire port_ff_attr   = (MACHINE == MACHINE_PENT)
	                      | (hcounter[4] & hcounter[2]);
	wire port_ff_bitmap = hcounter[4] & ~hcounter[2];
	assign PORT_FF_ACTIVE = vpicture & ~hcounter[9]
	                        & (port_ff_attr | port_ff_bitmap);
	assign PORT_FF_DATA = port_ff_attr   ? attr_next   :
	                      port_ff_bitmap ? pixels_next :
	                                       8'hFF;

	assign VID_REQ_STEP = read_step[0];
	// Flips once per group. A fetch that is held up long enough to
	// come back after the next group has already been set up would
	// otherwise be filed under the new group - the step tag alone only
	// says pixels or attribute, not which group it belongs to. That
	// only happens when the CPU is busy enough to delay video, and the
	// position of the damage drifts from frame to frame, which is what
	// the moving artefacts on the board look like.
	assign VID_REQ_GEN = fetch_gen;
	// One pulse per discarded late byte, counted in ep4spectrum.v and
	// shown on the display so the board can say whether this ever fires.
	assign VID_STALE = VID_DATA_VALID & (VID_DATA_GEN != fetch_gen);

	assign VID_A = (read_step == 2'd0) ?
		// Picture
		{vaddr_r[8:7], vaddr_r[3:1], vaddr_r[6:4], haddr_r} :
		// Attribute
		{3'b110, vaddr_r[8:7], vaddr_r[6:4], haddr_r};

	// Start the group's fetch half a group early - 8 hcounter ticks, so
	// four SDRAM cycles of slack before the first byte is needed at
	// hcounter[3:0]==0011. Fetching inside the group, as the fixed
	// schedule did, leaves under two cycles: fine when the slot was
	// pre-aligned, not enough once a CPU access can get in front.
	// In the doubled mode hcounter is always ODD - it steps by two and
	// bit 0 is forced high - so a comparison against an even value never
	// fires. This one starting the fetch was why 31kHz showed no raster:
	// the fetch simply never began.
	wire fetch_start = (hcounter[3:0] == (VGA ? 4'b1101 : 4'b1100));
	// The group being set up is the one after the current one. In the
	// last group of a line that is group 0 of the next line, so the
	// line number has to be stepped as well - vcounter[0] is the
	// half-line bit, so the line number is vcounter[8:1].
	//
	// Compared against hcount_last rather than a fixed 6'b111111: the
	// counter only runs to 895 (or 911 on the 228 T-state machines), so
	// it never reaches group 63 and the wrap case never fired at all.
	// Group 0 of every line then kept whatever address the previous
	// line's last fetch left behind, which is visible as artefacts down
	// the left edge of the picture.
	wire line_wrap = (hcounter[9:4] == hcount_last[9:4]);

	// The line whose group 0 is being set up. Plain +1 is wrong at the
	// end of the frame: the last line is 319 (or 311), and adding one to
	// the low bits of that does not give line 0, so the very first group
	// of the very first line was always fetched from the wrong address.
	// That is the top-left character cell coming out wrong on every
	// demo - and the single mismatch the video check had been reporting
	// all along, at line 0 group 0, which I had put down to a startup
	// artefact.
	wire [8:0] next_line = (vcounter[9:1] == vline_last) ? 9'd0 :
	                       (vcounter[9:1] + 1'b1);
	// Only groups that are actually displayed need fetching. Vertical
	// position is deliberately not checked: a wasted read in the top or
	// bottom border costs nothing now that the CPU is served first.
	wire fetch_wanted = line_wrap |
		((hcounter[9] == 1'b0) & (hcounter[8:4] != 5'b11111));

	// A request stands until the arbiter acknowledges it.
	assign nVID_RD = (read_step == 2'd2);

	// Runs on the full 28MHz clock rather than under CLKEN: the ack and
	// data-valid strobes are one 28MHz clock wide, and a block gated by
	// the 14MHz enable would sample straight past them.
	always @(posedge CLK or negedge nRESET) begin
		if (nRESET == 1'b0) begin
			vaddr_r     <= 8'b0;
			haddr_r     <= 5'b0;
			read_step   <= 2'd2;
			fetch_gen   <= 1'b0;
			pixels_next <= 8'b0;
			attr_next   <= 8'b0;
		end else begin
			if (CLKEN == 1'b1 && fetch_start == 1'b1) begin
				vaddr_r   <= line_wrap ? next_line[7:0] : vcounter[8:1];
				haddr_r   <= line_wrap ? 5'b0 : (hcounter[8:4] + 1'b1);
				read_step <= fetch_wanted ? 2'd0 : 2'd2;
				fetch_gen <= ~fetch_gen;
				pix_fwd   <= 1'b0;
				attr_fwd  <= 1'b0;
			end else if (VID_REQ_ACK == 1'b1 && read_step != 2'd2) begin
				read_step <= read_step + 1'b1;
			end

			// The step tag arrives with the data instead of being read
			// from read_step, which by now has usually moved on to the
			// next request.
			// A byte the CPU has already overtaken must not be undone by
			// the answer coming back from memory. The fetch was issued
			// first but arrives later, so without these flags it lands
			// on top of the forwarded value and only a write that got in
			// after the answer survives - which recovered one T-state of
			// the two instead of both, 14332 to 14333 where the real
			// machine is at 14335.
			if (late_age != 5'd0)
				late_age <= late_age - 5'd1;
			if (SCR_WR == 1'b1) begin
				late_a   <= SCR_A;
				late_d   <= SCR_D;
				late_age <= 5'd24;
			end

			if (VID_DATA_VALID == 1'b1 && VID_DATA_GEN == fetch_gen) begin
				if (VID_DATA_STEP == 1'b0) begin
					if (pix_fwd == 1'b0)
						pixels_next <=
							(late_live && late_a == {vaddr_r[8:7],
							 vaddr_r[3:1], vaddr_r[6:4], haddr_r})
								? late_d : VID_D_IN;
				end else begin
					if (attr_fwd == 1'b0)
						attr_next <=
							(late_live && late_a == {3'b110, vaddr_r[8:7],
							 vaddr_r[6:4], haddr_r})
								? late_d : VID_D_IN;
				end
			end

			// A real Spectrum shares one memory: the ULA reads the byte
			// at the moment it needs it, and a CPU write up to that
			// moment is in the picture. Measured with stime against a
			// real 48K, the deadline there is 14335 and ours was 14332 -
			// three T-states early, because the fetch goes out two
			// T-states before the group is displayed and the arbiter
			// costs about one more.
			//
			// So catch the write on its way past. While the fetched byte
			// is still sitting here waiting for its group, a CPU write to
			// the address it came from replaces it, and the picture shows
			// what the write put there rather than what the memory held
			// when we asked.
			//
			// hcounter[3] is the window: fetch_start is at [3:0] == 8 and
			// the group begins at 0, so the top half of the group is
			// exactly the span between asking and displaying. Outside it
			// the same registers are feeding the screen already and must
			// not be touched.
			//
			// This recovers the two T-states of prefetch. The third is
			// the arbiter's own latency - the write has not reached the
			// chip when the fetch reads it - and that one would have to
			// be caught further down, in the controller.
			if (SCR_WR == 1'b1) begin
				if (fwd_win_pix == 1'b1 && fwd_a_pix == 1'b1) begin
					pixels_next <= SCR_D;
					pix_fwd     <= 1'b1;
				end
				if (fwd_win_attr == 1'b1 && fwd_a_attr == 1'b1) begin
					attr_next <= SCR_D;
					attr_fwd  <= 1'b1;
				end
			end
		end
	end

	// This timing model is completely uncontended.  CPU runs all the time.
	assign nWAIT = 1'b1;

	assign vpicture = ~(vcounter[9] | (vcounter[8] & vcounter[7]));

	always @(posedge CLK or negedge nRESET) begin
		if (nRESET == 1'b0) begin
			// Asynchronous master reset
			hcounter <= 10'b0;
			vcounter <= 10'b0;
			flashcounter <= 5'b0;

			vblanking <= 1'b0;
			hblanking <= 1'b0;
			hpicture <= 1'b1;
			hsync <= 1'b0;
			vsync <= 1'b0;
			nIRQ <= 1'b1;
			int_cnt <= 10'd0;
			int_armed <= 1'b1;

			pixels <= 10'b0;
			attr <= 8'b0;
		end else if (CLKEN == 1'b1) begin

			// Most functions are only performed when hcounter(0) is clear.
			// This is the 'half' bit inserted to allow for scan-doubled VGA output.
			// In VGA mode the counter will be stepped through the even values only,
			// so the rest of the logic remains the same.
			if (vpicture == 1'b1 && hcounter[0] == 1'b1) begin
				// Pump pixel shift register - this is two pixels longer
				// than a byte to delay the pixels back into alignment with
				// the attribute byte, stored two ticks later
				pixels[9:1] <= pixels[8:0];

				// Move the prefetched bytes into the live registers at
				// the same instants the old fixed-slot code did, so the
				// picture keeps its horizontal alignment. Both bytes
				// were fetched during the previous group and are only
				// overwritten from hcounter[3:0]==1000 onwards, well
				// after they have been consumed here.
				// A T-state later than it was, so that a write reaching
				// the machine at 14335 still finds the byte here - which
				// is where stime says the real ULA takes it, and where
				// ours took it one T-state early. Everything that hangs
				// off this moves with it: the fetch, the forwarding
				// windows, the floating bus, and the output tap, which
				// comes off pixels[7] instead of pixels[9] so the two
				// pixels the shift register was holding as delay pay for
				// the two the later load costs. The picture does not
				// move; only the deadline does.
				//
				// 3210
				// 0111 PICTURE STORE
				// 1011 ATTR STORE
				if (hcounter[9] == 1'b0) begin
					if (hcounter[3:0] == 4'b0111) begin
						// Taking the write directly on the clock where the
						// byte is consumed. Both assignments land on the
						// same edge, so pixels_next still holds the old
						// value when the display reads it and a forward
						// arriving now would be a T-state late - which is
						// precisely the one T-state stime was still short,
						// 14334 against the real machine's 14335.
						// Against the remembered write, not the live one.
						// Testing SCR_WR here asks two narrow events to
						// coincide - the CPU's write strobe and the one
						// clock the byte is consumed on - and they mostly
						// do not, which is why the direct test changed
						// nothing. late_a holds the address for 24 clocks,
						// three T-states, so the overlap is certain. A
						// write older than the fetch carries the same
						// value the memory returned, so matching it early
						// costs nothing.
						// Both on the same count now. They used to be four
						// counts apart - the cell at 3, the attribute at 7
						// - because the output came off pixels[9] and the
						// cell therefore reached the screen two pixels
						// after it was loaded, which the attribute's later
						// load matched. Off pixels[7] the cell appears at
						// once, so the old stagger left the first two
						// pixels of every character coloured by the
						// PREVIOUS attribute: two stray pixels, visible
						// wherever colour changes and so all over any demo
						// drawn in vertical stripes.
						pixels[7:0] <=
							(late_live && late_a == {vaddr_r[8:7],
							 vaddr_r[3:1], vaddr_r[6:4], haddr_r})
								? late_d : pixels_next;
						attr <=
							(late_live && late_a == {3'b110, vaddr_r[8:7],
							 vaddr_r[6:4], haddr_r})
								? late_d : attr_next;
					end
				end

				// Delay horizontal picture enable until the end of the first fetch cycle
				// This also allows for the re-registration of the outputs
				if (hcounter[9] == 1'b0 && hcounter[2:1] == 2'b11)
					hpicture <= 1'b1;
				if (hcounter[9] == 1'b1 && hcounter[2:1] == 2'b11)
					hpicture <= 1'b0;
			end

			// Frame geometry. Sinclair 48K is 224 T-states per line and 312
			// lines; Pentagon 128K is 232 per line and 320 lines. hcounter
			// runs at twice the pixel rate so its limits are doubled.
			// Step the horizontal counter and check for wrap
			if (VGA == 1'b1) begin
				// Counter wraps after 894 in VGA mode
				if (hcounter == hcount_last) begin
					if (MEM_CYC == 1'b1) begin
						hcounter <= 10'b0;
						// Increment vertical counter by ones for VGA so that
						// lines are double-scanned
						vcounter <= vcounter + 1'b1;
					end
				end else begin
					// Increment horizontal counter
					// Even values only for VGA mode
					hcounter <= hcounter + 2'b10;
				end

				hcounter[0] <= 1'b1;
			end else begin
				// Counter wraps after 895 in PAL mode
				// No longer waits for MEM_CYC. That made the line end
				// only when the memory window came round, tying the
				// video timebase to the memory schedule - which mattered
				// when video had fixed slots to hit and is pointless now
				// that it asks for cycles on demand. It also meant the
				// line was not exactly hcount_last+1 counts long.
				if (hcounter == hcount_last) begin
					hcounter <= 10'b0;
					// Increment vertical counter by even values for PAL
					vcounter <= vcounter + 2'b10;
					vcounter[0] <= 1'b0;
				end else begin
					// Increment horizontal counter
					// All values for PAL mode
					hcounter <= hcounter + 1'b1;
				end
			end


			//--------------------
			// HORIZONTAL
			//--------------------

			// Each line comprises the following:
			// 256 pixels of active image
			// 48 pixels right border
			// 24 pixels front porch
			// 32 pixels sync
			// 40 pixels back porch
			// 48 pixels left border

			// Generate timing signals during inactive region
			// (when hcounter(9) = 1)
			// Blanking and sync, moved as one group so the picture
			// shifts on screen without a single relative position
			// inside it changing.
			//
			// Compared on hcounter[9:3] rather than [9:4] because the
			// step has to be four pixels. A character cell was too
			// coarse: Pentagon wants its original position back, and
			// the Sinclair machines want half a cell of the shift kept
			// as compensation for the nine pixels of paper delay.
			//
			// Positions in units of eight counts: blanking 76, sync 82
			// to 90, blanking off 100 - the original figures - plus
			// sync_off, which is one step (four pixels) on the Sinclair
			// machines and none on Pentagon. Content sitting closer to
			// the sync is drawn further left.
			if (hcounter[9:3] == (7'd76 + sync_off))  hblanking <= 1'b1;
			if (hcounter[9:3] == (7'd82 + sync_off))  hsync     <= 1'b1;
			if (hcounter[9:3] == (7'd90 + sync_off))  hsync     <= 1'b0;
			if (hcounter[9:3] == (7'd100 + sync_off)) hblanking <= 1'b0;

			// Frame interrupt: one window on one line, the same shape
			// for every machine. Kept separate from the vsync case
			// below because the two do not coincide on Pentagon - vsync
			// stays where it is (the picture is still PAL-shaped, the
			// frame is simply longer) while the interrupt moves to line
			// 239, most of a line in.
			//
			// This replaces a cruder pair of rules that asserted for
			// four whole lines and cleared on hcounter[7], which held
			// the interrupt for the wrong length on every machine.
			// Started at the position and then counted out, rather than
			// matched as a window inside the line.
			//
			// As a window it could not outlive the line it began on. The
			// 48K position is 824 counts and a line is 896, so trimming
			// the position right clipped the interrupt against the end
			// of the line: at 824+58 what was meant to be 128 counts -
			// the 32 T-states a real machine holds - came out as 14, and
			// two counts further as 12. The CPU then caught it or missed
			// it by luck, which showed on the board as one press of the
			// trim leaving an artefact and the next hanging the demo.
			// Counting it out lets it run past the end of the line, and
			// past the end of the frame, which is what it must do.
			// The first count of a line, which in the doubled mode is 1:
			// bit 0 is forced high there and the counter never reads zero.
			// Without this the interrupt was armed once and never again -
			// one frame, then a still picture.
			if (hcounter == (VGA ? 10'd1 : 10'd0))
				int_armed <= 1'b1;

			if (int_cnt != 10'd0) begin
				int_cnt <= int_cnt - 10'd1;
				nIRQ <= 1'b0;
			end else
				nIRQ <= 1'b1;

			// Fires on the first count at or past the position, so it
			// does not depend on hitting it exactly - the counter steps
			// by two in VGA mode.
			if (int_armed == 1'b1 && vcounter[9:1] == int_line &&
			    hcounter >= int_hpos) begin
				int_armed <= 1'b0;
				int_cnt   <= int_len - 10'd1;
				nIRQ      <= 1'b0;
			end

			//----------------
			// VERTICAL
			//----------------

			case (vcounter[9:3])
				7'b0111110: begin
					// Start of blanking and vsync(line 248)
					vblanking <= 1'b1;
					vsync <= 1'b1;
				end
				7'b0111111: begin
					// End of vsync after 4 lines (line 252)
					vsync <= 1'b0;
				end
				7'b1000000: begin
					// End of blanking and start of top border (line 256)
					// Should be line 264 but this is simpler and doesn't really make
					// any difference
					vblanking <= 1'b0;
				end
				default: begin
				end
			endcase

			// Wrap vertical counter at line 312-1,
			// Top counter value is 623 for VGA, 622 for PAL
			if (vcounter[9:1] == vline_last) begin
				if ((VGA == 1'b1 && vcounter[0] == 1'b1 && hcounter == hcount_last) ||
					 (VGA == 1'b0 && hcounter == hcount_last)) begin
					// Start of picture area
					vcounter <= 10'b0;
					// Increment the flash counter once per frame
					flashcounter <= flashcounter + 1'b1;
				end
			end
		end
	end

endmodule
