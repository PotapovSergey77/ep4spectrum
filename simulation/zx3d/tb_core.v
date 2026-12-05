// tb_core - zx3d.v alone, driven by a Z80-shaped bus, against gen.py's model
//
// Copyright (c) 2026 Sergey Potapov (potapov.sergey.77@gmail.com)
//
// With +WALLS the scenes are walls.py's, with +CITY city.py's, and that is
// all.
//
// The bus runs on its own 3.5MHz clock, deliberately not a fraction of
// the core's, because on a card it will not be one.
//
// After the scenes, BLIT: random windows of the last picture copied into a
// memory that only takes a byte on a well formed write cycle, with the
// clock stopped now and then the way the ULA stops it, and an interrupt
// every so often that the board has to let through.
`timescale 1ns / 1ps
module tb_core;
	reg clk = 1'b0;
	always #17.857 clk = ~clk;
	localparam T = 281.94;          // 3.5469MHz, the 128K's

	reg        reset_n = 1'b0;
	reg  [7:0] a = 8'hFF, d = 8'hFF;
	reg        iorq_n = 1'b1, rd_n = 1'b1, wr_n = 1'b1;
	wire [7:0] q;
	wire       oe;
	wire       busrq_n, own, mreq_n, mwr_n, mrd_n;
	wire [15:0] ma;
	reg        busak_n = 1'b1, int_n = 1'b1, zclk = 1'b1;
	reg [7:0] lmem [0:65535];       // what LIST reads
	// The strips' colours
	reg  [7:0] cram [0:8191];
	reg  [7:0] bq;
	wire [12:0] ca, ba;
	wire [7:0] cd;
	wire [3:0] cwe;
	always @(posedge clk) begin
		if (cwe[0]) cram[ca][2:0] <= cd[2:0];
		if (cwe[1]) cram[ca][3]   <= cd[3];
		if (cwe[2]) cram[ca][6:4] <= cd[6:4];
		if (cwe[3]) cram[ca][7]   <= cd[7];
		bq <= cram[ba];
	end
	zx3d dut (.clk(clk), .reset_n(reset_n), .a(a),
		.d_in(~own ? d : mrd_n ? 8'hxx : lmem[ma]), .d_out(q),
		.d_oe(oe), .iorq_n(iorq_n), .m1_n(1'b1), .rd_n(rd_n), .wr_n(wr_n),
		.zclk(zclk), .int_n(int_n), .busak_n(busak_n), .busrq_n(busrq_n),
		.own(own), .ma(ma), .mmreq_n(mreq_n), .mwr_n(mwr_n), .mrd_n(mrd_n),
		.ca(ca), .cd(cd), .cwe(cwe), .ba(ba), .bq(bq));

	// CLK, now and then held high in a T1: address out, MREQ not yet low
	integer errs = 0, tstates = 0, seed = 7, stalls = 0, held = 0;
	always begin
		zclk = 1'b1;
		if (own) tstates = tstates + 1;
		#(0.45*T) if (own && mreq_n && ($random(seed) & 3) == 0) begin
			stalls = stalls + 1;
			held = 1 + ($random(seed) & 3);
			#(T*held);
		end
		#(0.05*T) zclk = 1'b0;
		#(0.5*T);
	end

	// The CPU's half of the bargain: the bus goes a few T-states after it
	// is asked for and comes back one after it is no longer wanted
	integer lat;
	always @(posedge zclk)
		if (busrq_n) begin busak_n <= 1'b1; lat = $random(seed) & 7; end
		else if (lat != 0) lat = lat - 1;
		else busak_n <= 1'b0;

	// The memory, and what a write has to look like
	reg [7:0] scr [0:65535];
	reg [7:0] pic [0:4095];
	reg reading; integer nrd = 0;
	real t_a, t_fall, t_rise; integer nwr = 0; reg [15:0] wa; reg [7:0] wd;
	initial begin t_a = 0; t_rise = 0; end
	task bad(input [8*40:1] why);
	begin errs = errs + 1; if (errs < 10) $display("%0t: %0s", $time, why); end endtask
	always @(ma or own) begin
		t_a = $realtime;
		if (reset_n && !mreq_n) bad("address moved under MREQ");
	end
	always @(negedge mreq_n) if (reset_n) begin
		t_fall = $realtime; wa = ma; wd = q;
		if (!own || busak_n) bad("MREQ without the bus");
		if ($realtime - t_a < 0.7*T) bad("address late");
		#1 if (mwr_n == mrd_n) bad("MREQ without WR or RD");
		reading = ~mrd_n;
	end
	always @(posedge mreq_n) if (reset_n) begin
		if ($realtime - t_fall < 1.2*T) bad("strobe short");
		if (ma !== wa) bad("address moved");
		if (reading) nrd = nrd + 1;
		else begin
			if (q !== wd) bad("data moved under WR");
			scr[wa] = wd; nwr = nwr + 1;
		end
	end
	always @(posedge own) if (busak_n) bad("bus taken, not given");
	always @(posedge busak_n) if (own) bad("still driving");
	real t_int; initial t_int = 0;
	always @(negedge int_n) begin
		t_int = $realtime;
		#(16*T) if (own) bad("bus kept through INT");
	end

	task io_wr(input [7:0] port, input [7:0] val);
	begin
		a = port; d = val;
		#(T) iorq_n = 1'b0; wr_n = 1'b0;
		#(2.5*T) iorq_n = 1'b1; wr_n = 1'b1;
		#(0.5*T) d = 8'hFF;
		#(4*T);
	end
	endtask
	reg [7:0] r;
	task io_rd(input [7:0] port);
	begin
		a = port;
		#(T) iorq_n = 1'b0; rd_n = 1'b0;
		#(2*T) r = oe ? q : 8'hxx;
		#(0.5*T) iorq_n = 1'b1; rd_n = 1'b1;
		#(4*T);
	end
	endtask

	// One BLIT, and the memory against the picture
	reg [4:0] c0, c1; reg [6:0] y0, y1; reg [7:0] s0, yy; reg sync; reg [2:0] pg;
	reg [15:0] ea; integer b, x, y, want; real t0;
	reg [7:0] exp [0:65535];
	task blit;
	begin
		c0 = $random(seed); c1 = $random(seed); y0 = $random(seed); y1 = $random(seed);
		if (c1 < c0) begin x = c0; c0 = c1; c1 = x; end
		if (y1 < y0) begin x = y0; y0 = y1; y1 = x; end
		if (y1 - y0 > 30) y1 = y0 + 30;
		s0 = $random(seed); s0 = s0 % (192 - (y1 - y0));
		sync = $random(seed); pg = ($random(seed) & 1) ? 3'b110 : 3'b010;
		for (x = 0; x < 65536; x = x + 1) begin scr[x] = 8'hxx; exp[x] = 8'hxx; end
		want = 0;
		for (y = y0; y <= y1; y = y + 1)
			for (x = c0; x <= c1; x = x + 1) begin
				yy = s0 + y - y0;
				ea = (pg * 8192) + (yy / 64) * 2048 + (yy % 8) * 256
				   + ((yy / 8) % 8) * 32 + x;
				exp[ea] = pic[y * 32 + x];
				want = want + 1;
			end
		nwr = 0; tstates = 0;
		io_wr(8'h6F, 8'h07);
		io_wr(8'h67, {3'b0, c0}); io_wr(8'h67, {3'b0, c1});
		io_wr(8'h67, {1'b0, y0}); io_wr(8'h67, {1'b0, y1});
		io_wr(8'h67, s0);         io_wr(8'h67, {pg, 4'b0, sync});
		t0 = $realtime;
		if (sync) begin
			#(50*T) if (nwr != 0 || !busrq_n) bad("did not wait for INT");
		end
		// Off the bus the CPU can ask; that answer has to be "busy"
		while (dut.state != 0 && $realtime - t0 < 60000*T) begin
			#(T*(400 + ($random(seed) & 255)));
			int_n = 1'b0; #(32*T) int_n = 1'b1;
		end
		#(4*T);
		if (own || !busrq_n) bad("never let go");
		if (nwr != want) bad("wrong number of writes");
		for (x = 0; x < 65536; x = x + 1)
			if (scr[x] !== exp[x]) bad("wrong byte in memory");
		io_rd(8'h6F); if (r[7] !== 1'b0) bad("still busy");
	end
	endtask

	integer f, o, c, k, n;
	reg walls;
	reg [11:0] w;
	initial begin
		#1000 reset_n = 1'b1; #1000;
		$readmemh("list.txt", lmem);
		walls = $test$plusargs("WALLS") || $test$plusargs("CITY");
		f = $fopen($test$plusargs("CITY") ? "city.txt" : walls ? "walls.txt" : "prims.txt", "r");
		o = $fopen($test$plusargs("CITY") ? "fb_city.txt" : walls ? "fb_walls.txt" : "fb.txt", "w");
		c = $fopen($test$plusargs("CITY") ? "at_city.txt" : walls ? "at_walls.txt" : "at.txt", "w");
		while ($fscanf(f, "%h", w) == 1)
			case (w[10:8])
			3'd0: io_wr(8'h67, w[7:0]);
			3'd1: io_wr(8'h6F, w[7:0]);
			3'd2: begin
				// LIST: not a word from the CPU until it is back on the bus
				while (dut.lst) begin
					#(T*(100 + ($random(seed) & 1023)));
					int_n = 1'b0; #(32*T) int_n = 1'b1;
				end
				while (!busrq_n || !busak_n) #(T);
				io_rd(8'h6F);
				while (r[7] !== 1'b0) io_rd(8'h6F);
				if (walls) $display("clocks %0d", dut.cycles);
			end
			3'd4: begin
				io_rd(8'h67);
				$display("aim %0d", r);
			end
			3'd3: begin
				io_wr(8'h6F, 8'h04); io_wr(8'h67, 8'd0); io_wr(8'h67, 8'd31);
				for (k = 0; k < 4096; k = k + 1) begin
					io_rd(8'h67);
					$fdisplay(o, "%02x", r);
					pic[k] = r;
				end
				// and the colours, which only BEAM can get out
				for (k = 0; k < 4096; k = k + 1) $fdisplay(c, "%02x", cram[{~dut.show, k[11:0]}]);
			end
			endcase
		$fclose(o); $fclose(c);
		if (!walls) $display("LIST %0d bytes read", nrd);
		if (walls) $finish;
		n = 0;
		for (b = 0; b < 60; b = b + 1) begin
			blit;
			n = n + nwr;
		end
		$display("BLIT %0d copies, %0d bytes, %0d stopped clocks, %0d faults: %0s",
			b, n, stalls, errs, errs ? "FAIL" : "PASS");
		$finish;
	end
endmodule
