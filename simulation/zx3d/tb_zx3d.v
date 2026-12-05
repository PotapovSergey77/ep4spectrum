// tb_zx3d - the accelerator's test program, run on a 48K with the board on
//
// Copyright (c) 2026 Sergey Potapov (potapov.sergey.77@gmail.com)
//
// The machine is tb_ttst48's: real clocks.v, video.v, T80se, ula_port and
// the contention block out of ep4spectrum.v, with a zero-wait memory, so
// the T-states it reports include what the ULA charges. source/zx3d.v
// hangs off the CPU's pins the way it would off the edge connector.
//
// run.sh builds testapp/zx3d/zx3d.asm with short runs, starts it here and
// turns the final screen into screen.pgm.
`include "marks.vh"
`timescale 1ns / 1ps
module tb_zx3d;
	reg clock = 1'b0;
	always #17.857 clock = ~clock;
	reg reset_n = 1'b0;
	reg pll_locked = 1'b0;

	localparam MACHINE_S48  = 2'd0;
	localparam MACHINE_S128 = 2'd1;
	localparam MACHINE_S3   = 2'd2;
	localparam MACHINE_PENT = 2'd3;
	// +define+S128: a 128K's timing, its banks at $C000 and its two screens
	reg  [5:0] p7ffd = 6'd0;
`ifdef S128
	wire [1:0] machine = MACHINE_S128;
	wire [5:0] page_ram_sel = {3'd0, p7ffd[2:0]};
`else
	wire [1:0] machine = MACHINE_S48;
	wire [5:0] page_ram_sel = 6'd0;
`endif
	reg  [1:0] cont_model = 2'd1;
	wire [1:0] cpu_speed = 2'd0;

	wire cpu_clken, vid_clken, cpu_clken_gated;
	wire [15:0] cpu_a;
	wire [7:0] cpu_di, cpu_do;
	wire cpu_m1_n, cpu_mreq_n, cpu_ioreq_n, cpu_rd_n, cpu_wr_n, cpu_rfsh_n;
	wire [2:0] cpu_mc, cpu_ts;

	// Two masters on one bus, as in ep4spectrum.v
	wire z80_m1_n, z80_mreq_n, z80_ioreq_n, z80_rd_n, z80_wr_n, z80_rfsh_n;
	wire [15:0] z80_a, zx3d_ma;
	wire [7:0]  z80_do, z_do;
	wire zx3d_own, zx3d_mreq_n, zx3d_wr_n, zx3d_rd_n, cpu_busreq_n, cpu_busack_n;
	assign cpu_m1_n    = z80_m1_n    | zx3d_own;
	assign cpu_ioreq_n = z80_ioreq_n | zx3d_own;
	assign cpu_rd_n    = zx3d_own ? zx3d_rd_n   : z80_rd_n;
	assign cpu_rfsh_n  = z80_rfsh_n  | zx3d_own;
	assign cpu_mreq_n  = zx3d_own ? zx3d_mreq_n : z80_mreq_n;
	assign cpu_wr_n    = zx3d_own ? zx3d_wr_n   : z80_wr_n;
	assign cpu_a       = zx3d_own ? zx3d_ma     : z80_a;
	assign cpu_do      = zx3d_own ? z_do        : z80_do;
	wire cpu_io_cyc, cpu_idle_cyc;
	wire vid_contention, vid_contention_io, vid_contention_io_next;
	wire vid_irq_n;
	reg  int_on = 1'b0;
	integer iv;
	initial int_on = 1'b1;

	clocks clken (
		.CLK(clock), .nRESET(pll_locked), .MREQ(~cpu_mreq_n | ~cpu_ioreq_n),
		.SPEED(cpu_speed), .CLKEN_PSG(), .CLKEN_CPU(cpu_clken), .CLKEN_MEM(),
		.CLKEN_DIO(), .CLKEN_VID(vid_clken), .VID_MEM_SYNC(), .CLK_REF(),
		.CLKEN_SLOT()
	);

	T80se #(.T2Write(1)) cpu (
		.RESET_n(reset_n), .CLK_n(clock), .CLKEN(cpu_clken_gated),
		.WAIT_n(1'b1), .INT_n(int_on ? vid_irq_n : 1'b1), .NMI_n(1'b1),
		.BUSRQ_n(cpu_busreq_n), .M1_n(z80_m1_n), .MREQ_n(z80_mreq_n),
		.IORQ_n(z80_ioreq_n), .RD_n(z80_rd_n), .WR_n(z80_wr_n),
		.RFSH_n(z80_rfsh_n), .HALT_n(), .BUSAK_n(cpu_busack_n), .A(z80_a),
		.DI(cpu_di), .DO(z80_do), .MC(cpu_mc), .TS(cpu_ts),
		.IO_CYC(cpu_io_cyc), .IDLE_CYC(cpu_idle_cyc)
	);

`include "cont_block.vh"

	assign cpu_clken_gated = cpu_clken & ~contention;

	wire ula_enable = ~cpu_ioreq_n & cpu_m1_n & ~cpu_a[0];
	wire [2:0] ula_border;
	wire [7:0] ula_do;
	ula_port ula (
		.CLK(clock), .nRESET(reset_n), .D_IN(cpu_do), .D_OUT(ula_do),
		.ENABLE(ula_enable & ~ula_io_held), .nWR(cpu_wr_n),
		.BORDER_OUT(ula_border), .EAR_OUT(), .MIC_OUT(),
		.KEYB_IN(5'h1F), .EAR_IN(1'b0)
	);

	// The screen fetch's side of the video module - see below.
	wire [12:0] vid_a;
	wire        vid_rd_n, vid_req_step, vid_req_gen;
	wire        port_ff_active;
	wire [7:0]  port_ff_data;
	reg         vid_ack = 1'b0, vid_valid = 1'b0, vid_step = 1'b0, vid_gen = 1'b0;
	reg  [7:0]  vid_d = 8'h00;

	video vid (
		.CLK(clock), .CLKEN(vid_clken), .MEM_CYC(1'b0), .nRESET(reset_n),
		.VGA(1'b0), .MACHINE(machine),
		.CONTENTION(vid_contention), .CONTENTION_IO(vid_contention_io),
		.CONTENTION_IO_NEXT(vid_contention_io_next),
		.INT_ADJ(12'd0), .INT_VADJ(8'd0), .CONT_ADJ(5'd0), .IO_ADJ(8'd0),
		.BORD_PHASE(4'd5), .BORD_DELAY(2'd2),
		.OSD_SPEED(2'd0), .OSD_EXT(1'b0), .OSD_POKE(1'b0), .OSD_ACTIVE(),
		.PORT_FF_ACTIVE(port_ff_active), .PORT_FF_DATA(port_ff_data),
		.VID_A(vid_a), .VID_D_IN(vid_d), .nVID_RD(vid_rd_n), .nWAIT(),
		.VID_REQ_STEP(vid_req_step), .VID_REQ_GEN(vid_req_gen), .VID_STALE(),
		.VID_REQ_ACK(vid_ack), .VID_DATA_VALID(vid_valid),
		.VID_DATA_STEP(vid_step), .VID_DATA_GEN(vid_gen),
		.BORDER_IN(ula_border), .SCR_WR(1'b0), .SCR_A(13'd0), .SCR_D(8'd0),
		.FWD_HIT(),
		.R(), .G(), .B(),
		.nVSYNC(), .nHSYNC(), .nCSYNC(), .nHCSYNC(), .SCANLINE(),
		.nIRQ(vid_irq_n)
	);

	// Memory: zero wait, the byte answers combinationally from the
	// address; ROM below $4000 is not writable.
	reg [7:0] mem [0:196607];
	wire [17:0] ma = (&cpu_a[15:14] & (page_ram_sel != 6'd0)) ?
		{1'b1, page_ram_sel[2:0], cpu_a[13:0]} - 18'd65536 : {2'b00, cpu_a};
	initial $readmemh("mem.hex", mem);

	// The screen fetch, served out of the same memory: acknowledge a
	// request and hand the byte back on the next clock. Only the
	// floating bus reads these bytes here, and it takes them from
	// registers the fetch fills half a group ahead, so the arbiter's
	// exact latency does not matter.
	always @(posedge clock) begin
		vid_ack   <= 1'b0;
		vid_valid <= 1'b0;
		if (vid_ack) begin
			vid_valid <= 1'b1;
		end else if (~vid_rd_n && ~vid_valid) begin
			vid_ack  <= 1'b1;
			vid_d    <= mem[p7ffd[3] ? {5'd0, vid_a} + 18'd180224 : {5'b00010, vid_a}];
			vid_step <= vid_req_step;
			vid_gen  <= vid_req_gen;
		end
	end

	// The board on the edge connector, unless +NOBOARD
	reg board = 1'b1;
	wire       z_oe;
	reg  [2:0] zclk_cnt = 3'd0;
	always @(posedge clock)
		if (cpu_clken_gated)       zclk_cnt <= 3'd4;
		else if (zclk_cnt != 3'd0) zclk_cnt <= zclk_cnt - 3'd1;
	// The strips' colours
	reg  [7:0] cram [0:8191];
	reg  [7:0] bq;
	wire [12:0] ca, ba;
	wire [7:0] cd;
	wire [3:0] cwe;
	always @(posedge clock) begin
		if (cwe[0]) cram[ca][2:0] <= cd[2:0];
		if (cwe[1]) cram[ca][3]   <= cd[3];
		if (cwe[2]) cram[ca][6:4] <= cd[6:4];
		if (cwe[3]) cram[ca][7]   <= cd[7];
		bq <= cram[ba];
	end

	// BEAM: what the ULA reads for a colour against what it should
	function [7:0] shown(input [7:0] s, input turn, input alt);
		reg [3:0] c;
		begin
			c = replay(s, turn, alt, z3d.mix);
			shown = {1'b0, c[3], 3'b000, c[2:0]};
		end
	endfunction
	// as replay.py has it: bright, green, red, blue
	function [3:0] replay(input [7:0] s, input turn, input alt, input [2:0] mix);
		reg t;
		reg [3:0] cc, tc;
		begin
			cc = {1'b1, s[6:4]};
			t = s[6:4] != 0 && s[7] && s[3] ? turn : alt;
			if (mix[2])
				case (s[6:4])
				1: cc = t ? 4'h9 : 4'h2;
				3: cc = t ? 4'hB : 4'h5;
				4: cc = t ? 4'hC : 4'h7;
				5: cc = t ? 4'h5 : 4'h4;
				6: cc = t ? 4'hC : 4'h6;
				endcase
			tc = {~mix[0], s[2:0]};
			if (s[2:0] == 1)
				tc = turn && mix[1] ? 4'hF : 4'hD;
			else if (mix[1])
				case (s[2:0])
				2: tc = turn ? 4'hA : 4'h4;
				3: tc = turn ? 4'hB : 4'h4;
				5: tc = turn ? 4'h7 : 4'h5;
				6: tc = turn ? 4'h7 : 4'h6;
				endcase
			if (s[6:4] != 0 && s[7] && s[3])                      replay = cc;
			else if (s[6:4] != 0 && (s[7] || s[3]) && mix[2] && !turn) replay = cc;
			else                                                     replay = tc;
		end
	endfunction
	integer fetched = 0, wrong = 0, beam_t = 0;
	wire [7:0] line = {vid.vaddr_r[8:7], vid.vaddr_r[6:4], vid.vaddr_r[3:1]};
	always @(posedge clock) begin
		if (zx3d_own & z3d.bm) beam_t = beam_t + 1;
		if (vid_ack && z3d.on && vid_a[12:9] == 4'b1100 && (vid.vcounter[9:1] < 128 || vid.line_wrap)
		    && vid.next_line < 129) begin
			fetched = fetched + 1;
			if (vid_d !== shown(cram[{z3d.show, line[6:0], vid_a[4:0]}], z3d.odd ^ line[1], z3d.odd2 ^ line[2])) begin
				wrong = wrong + 1;
				if (wrong < 10) $display("line %0d column %0d: %02x at T %0d", line, vid_a[4:0], vid_d, z3d.hc / 8);
			end
		end
	end
	zx3d z3d (
		.clk(clock), .reset_n(reset_n), .a(cpu_a[7:0]),
		// a read in its time: the memory lets go with the strobes
		.d_in(~zx3d_own ? z80_do : zx3d_rd_n ? 8'hxx : mem[ma]),
		.d_out(z_do), .d_oe(z_oe), .iorq_n(cpu_ioreq_n | ~board),
		.m1_n(cpu_m1_n), .rd_n(cpu_rd_n), .wr_n(cpu_wr_n),
		.zclk(zclk_cnt != 3'd0), .int_n(vid_irq_n), .busak_n(cpu_busack_n),
		.busrq_n(cpu_busreq_n), .own(zx3d_own), .ma(zx3d_ma),
		.mmreq_n(zx3d_mreq_n), .mwr_n(zx3d_wr_n), .mrd_n(zx3d_rd_n),
		.ca(ca), .cd(cd), .cwe(cwe), .ba(ba), .bq(bq)
	);

	// What the copies cost: T-states with the board on the bus
	integer dma_t = 0;
	always @(posedge clock)
		if (zx3d_own) dma_t = dma_t + 1;

	wire [7:0] io_d = ~cpu_a[0] ? ula_do : z_oe ? z_do : 8'hFF;
	assign cpu_di = (~cpu_ioreq_n) ? io_d : mem[ma];
	always @(posedge clock)
		if (~cpu_ioreq_n & ~cpu_wr_n & ~cpu_a[15] & ~cpu_a[1])
			p7ffd <= cpu_do[5:0];

	// The program marks the ends of each timed run in simmark and the end
	// of everything in simdone; the addresses come from its symbol table.
	integer f, k;
`ifdef S128
	// What the board was told, and what came of it, for city.py: a line a
	// byte, 0 or 1 for the port's bit 3, 2 for the hidden screen's bytes
	// once the picture is in it, 3 for the memory at the end.
	integer fl;
	reg     io_was = 1'b0;
	wire    io_now = ~z80_ioreq_n & ~z80_wr_n & (z80_a[7:0] == 8'h6F || z80_a[7:0] == 8'h67);
	initial fl = $fopen("town_log.txt", "w");
	always @(posedge clock) begin
		io_was <= io_now;
		if (io_now & ~io_was) $fdisplay(fl, "%0d %02x", z80_a[3], z80_do);
	end
`endif
	real    t0 = 0.0;
	reg [8*20:1] name;
	integer run = 0;
	wire wr_tick = cpu_clken_gated & ~cpu_mreq_n & ~cpu_wr_n;
	always @(posedge clock)
		if (wr_tick && cpu_a[15:14] != 2'b00) begin
			mem[ma] <= cpu_do;
			if (cpu_a == `SIMMARK && cpu_do == 8'd1)
				begin t0 = $realtime; dma_t = 0; end
			if (cpu_a == `SIMMARK && cpu_do == 8'd0) begin
				run = run + 1;
				$display("RUN %0d: %0d T-states, %0d of them DMA, board busy %0d clocks since CLEAR",
					run, $rtoi(($realtime - t0) / 285.712), dma_t / 8, z3d.cycles);
`ifdef S128
				for (k = 0; k < 4096; k = k + 1)
					$fdisplay(fl, "2 %02x", mem[k + (p7ffd[3] ? 16384 : 65536 + 7*16384)]);
				for (k = 0; k < 4096; k = k + 1)
					$fdisplay(fl, "2 %02x", cram[{~z3d.show, k[11:0]}]);
				$display("BEAM %0d T-states, %0d attributes read by the ULA, %0d wrong", beam_t / 8, fetched, wrong);
				beam_t = 0;
`endif
			end
			if (cpu_a == `SIMDONE) begin
				f = $fopen("screen.txt", "w");
				for (k = 16'h4000; k < 16'h5B00; k = k + 1)
					$fdisplay(f, "%02x", mem[(page_ram_sel != 0 && p7ffd[3]) ?
						k - 16'h4000 + 65536 + 7*16384 : k]);
				$fclose(f);
`ifdef S128
				for (k = 32768; k < 49152; k = k + 1) $fdisplay(fl, "3 %02x", mem[k]);
				$fclose(fl);
`endif
				$display("DONE at %0t", $time);
				$finish;
			end
		end

	initial begin
		if ($test$plusargs("NOBOARD")) board = 1'b0;
		#100 pll_locked = 1'b1;
		#2000;
		// Released on a CPU enable, as ep4spectrum.v releases it: the
		// video counters start with reset_n, so this fixes their phase
		// against the CPU's T-states.
		@(posedge clock); while (cpu_clken !== 1'b1) @(posedge clock);
		reset_n <= 1'b1;
	end
endmodule
