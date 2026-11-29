// tb_qflag2 - which instructions set Q, seen through the SCF that follows
//
// Copyright (c) 2026 Sergey Potapov (potapov.sergey.77@gmail.com)
//
// tb_qflag checks SCF after POP AF. This one checks the other side: that
// an instruction which COMPUTES flags sets Q, and one that does not
// leaves it clear. A Zilog SCF takes XF and YF from (Q ^ F) | A, so with
// A = 0 and the instruction having left both bits set in F:
//
//   computed flags (Q = F)  -> SCF gives XF = YF = 0
//   did not        (Q = 0)  -> SCF gives XF = YF = 1
//
// Each case is entered with F = $28, A = $00 through POP AF, runs the
// instruction, then SCF, and writes F & $28 to its own port. z80ccf on
// the board is what finds these; this reproduces them in seconds.

`timescale 1ns / 1ps

module tb_qflag2;

	reg clk = 1'b0;
	always #10 clk = ~clk;
	reg nreset = 1'b0;

	wire [15:0] a;
	wire  [7:0] dout;
	reg   [7:0] din;
	wire m1_n, mreq_n, iorq_n, rd_n, wr_n;

	T80se cpu (
		.RESET_n(nreset), .CLK_n(clk), .CLKEN(1'b1), .WAIT_n(1'b1),
		.INT_n(1'b1), .NMI_n(1'b1), .BUSRQ_n(1'b1),
		.M1_n(m1_n), .MREQ_n(mreq_n), .IORQ_n(iorq_n),
		.RD_n(rd_n), .WR_n(wr_n), .RFSH_n(), .HALT_n(), .BUSAK_n(),
		.A(a), .DI(din), .DO(dout), .MC(), .TS()
	);

	reg [7:0] mem [0:1023];
	// Port reads return $28, so IN r,(C) and INI bring both bits in.
	always @* din = (iorq_n == 1'b0) ? 8'h28 : mem[a[9:0]];
	always @(posedge clk)
		if (nreset && mreq_n == 1'b0 && wr_n == 1'b0)
			mem[a[9:0]] <= dout;

	reg [7:0] res [0:15];
	always @(posedge clk)
		if (nreset && iorq_n == 1'b0 && wr_n == 1'b0 && a[7:4] == 4'hE)
			res[a[3:0]] <= dout;

	integer i, k;
	task b; input [7:0] v; begin mem[i] = v; i = i + 1; end endtask

	// F = $28, A = $00, then the instruction bytes follow
	task enter; begin
		b(8'h21); b(8'h28); b(8'h00);   // LD HL,$0028
		b(8'hE5); b(8'hF1);             // PUSH HL / POP AF
	end endtask
	task leave; input [3:0] port; begin
		b(8'h37);                       // SCF
		b(8'hF5); b(8'hC1);             // PUSH AF / POP BC
		b(8'h79); b(8'hE6); b(8'h28);   // LD A,C / AND $28
		b(8'hD3); b({4'hE, port});      // OUT ($Ex),A
	end endtask

	reg [8*12-1:0] name [0:15];
	reg [7:0]      want [0:15];

	initial begin
		for (i = 0; i < 1024; i = i + 1) mem[i] = 8'h00;
		for (i = 0; i < 16; i = i + 1) res[i] = 8'hxx;
		mem[10'h300] = 8'h0A;            // LDI source: A + $0A has bits 3 and 1
		i = 0;
		b(8'hF3);                                  // DI
		b(8'h31); b(8'hF0); b(8'h03);              // LD SP,$03F0

		// 0: SET 0,B - no flags computed, Q stays clear
		name[0] = "SET 0,B"; want[0] = 8'h28;
		enter; b(8'hCB); b(8'hC0); leave(0);
		// 1: RES 0,B - likewise
		name[1] = "RES 0,B"; want[1] = 8'h28;
		enter; b(8'hCB); b(8'h80); leave(1);
		// 2: SET 0,(HL) - likewise, through memory
		name[2] = "SET 0,(HL)"; want[2] = 8'h28;
		b(8'h21); b(8'h00); b(8'h03);              // LD HL,$0300 (A,F set after)
		b(8'hE5); b(8'h21); b(8'h28); b(8'h00); b(8'hE5); b(8'hF1); b(8'hE1); // F=$28 A=0, HL=$0300
		b(8'hCB); b(8'hC6); leave(2);
		// 3: LDI - computes 5 and 3 from A + byte, Q set
		name[3] = "LDI"; want[3] = 8'h00;
		b(8'h21); b(8'h00); b(8'h03);              // HL=$0300
		b(8'h11); b(8'h10); b(8'h03);              // DE=$0310
		b(8'h01); b(8'h05); b(8'h00);              // BC=5
		b(8'hE5); b(8'h21); b(8'h28); b(8'h00); b(8'hE5); b(8'hF1); b(8'hE1);
		b(8'hED); b(8'hA0); leave(3);
		// 4: IN B,(C) - flags from the byte, Q set
		name[4] = "IN B,(C)"; want[4] = 8'h00;
		enter; b(8'hED); b(8'h40); leave(4);
		// 5: INI with B=$29 - B-1 = $28 gives 5 and 3, Q set
		name[5] = "INI"; want[5] = 8'h00;
		b(8'h21); b(8'h20); b(8'h03);              // HL=$0320
		b(8'h01); b(8'h00); b(8'h29);              // B=$29 C=0
		b(8'hE5); b(8'h21); b(8'h28); b(8'h00); b(8'hE5); b(8'hF1); b(8'hE1);
		b(8'hED); b(8'hA2); leave(5);
		// 6: OUTI with B=$29
		name[6] = "OUTI"; want[6] = 8'h00;
		b(8'h21); b(8'h20); b(8'h03);
		b(8'h01); b(8'h00); b(8'h29);
		b(8'hE5); b(8'h21); b(8'h28); b(8'h00); b(8'hE5); b(8'hF1); b(8'hE1);
		b(8'hED); b(8'hA3); leave(6);
		// 7: CPI - A=0 vs $0A: 0 - $0A - H = $F5, bits 3 and 1 clear, so
		// here the bits are clear either way and the case only guards Q
		// against an X/Y regression: F has neither, SCF must give 0.
		name[7] = "CPI"; want[7] = 8'h00;
		b(8'h21); b(8'h00); b(8'h03);
		b(8'h01); b(8'h05); b(8'h00);
		b(8'hE5); b(8'h21); b(8'h28); b(8'h00); b(8'hE5); b(8'hF1); b(8'hE1);
		b(8'hED); b(8'hA1); leave(7);
		// 8: BIT 0,B - computes flags; B=$28 so 5 and 3 set in F, Q set
		name[8] = "BIT 0,B"; want[8] = 8'h00;
		b(8'h06); b(8'h28);                        // LD B,$28
		enter; b(8'hCB); b(8'h40); leave(8);
		// 9: NOP - nothing computed, F|A
		name[9] = "NOP"; want[9] = 8'h28;
		enter; b(8'h00); leave(9);
		b(8'h76);                                  // HALT

		nreset = 1'b0;
		repeat (4) @(posedge clk);
		nreset = 1'b1;
		#200000;
		$display("");
		k = 0;
		for (i = 0; i < 10; i = i + 1) begin
			$display("  %-12s then SCF : F&$28 = $%02h  want $%02h  %s",
				name[i], res[i], want[i], (res[i] === want[i]) ? "ok" : "FAIL");
			if (res[i] !== want[i]) k = k + 1;
		end
		$display("  %0d failed", k);
		$finish;
	end
endmodule
