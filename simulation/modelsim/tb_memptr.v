// tb_memptr - MEMPTR (WZ) after each instruction that sets it
//
// Copyright (c) 2026 Sergey Potapov (potapov.sergey.77@gmail.com)
//
// MEMPTR is the Z80's hidden internal address register. Software sees it
// in exactly one place: BIT n,(HL) takes the undocumented 5 and 3 from
// its bits 13 and 11. z80memptr checks it through that, two bits at a
// time; this bench reads the register itself after every instruction, so
// a wrong value shows as the value, not as a CRC.
//
// The rules are boo_boo's (memptr_eng.txt), with the block IO repeat
// from the 2018 research:
//
//   LD A,(nn)             nn+1            LD (nn),A        A:(nn+1)lo
//   LD A,(BC/DE)          rp+1            LD (BC/DE),A     A:(rp+1)lo
//   LD rp,(nn) LD (nn),rp nn+1            EX (SP),HL/IX    the new HL/IX
//   ADD/ADC/SBC HL,rp     HL+1            RLD, RRD         HL+1
//   JP/CALL [cc],nn       nn, taken or not
//   RET/RETI/RST, JR, DJNZ   destination, only if taken
//   IN A,(n)              A:n + 1         OUT (n),A        A:(n+1)lo
//   IN r,(C), OUT (C),r   BC+1
//   LDIR/LDDR repeating   PC+1            CPI/CPD          +1 / -1
//   CPIR/CPDR repeating   PC+1
//   INI/IND               BC+1/-1 before  OUTI/OUTD        BC+1/-1 after
//   (IX/IY+d)             IX/IY+d
//   interrupt, NMI        the address jumped to
//
// Every case is preceded by LD A,($7776), which leaves MEMPTR = $7777, so
// an instruction that must not touch it shows $7777.

`timescale 1ns / 1ps

module tb_memptr;

	reg clk = 1'b0;
	always #10 clk = ~clk;
	reg nreset = 1'b0;
	reg int_n = 1'b1;
	reg nmi_n = 1'b1;

	wire [15:0] a;
	wire  [7:0] dout;
	reg   [7:0] din;
	wire m1_n, mreq_n, iorq_n, rd_n, wr_n;

	T80se #(.T2Write(1)) cpu (
		.RESET_n(nreset), .CLK_n(clk), .CLKEN(1'b1), .WAIT_n(1'b1),
		.INT_n(int_n), .NMI_n(nmi_n), .BUSRQ_n(1'b1),
		.M1_n(m1_n), .MREQ_n(mreq_n), .IORQ_n(iorq_n),
		.RD_n(rd_n), .WR_n(wr_n), .RFSH_n(), .HALT_n(), .BUSAK_n(),
		.A(a), .DI(din), .DO(dout), .MC(), .TS()
	);

	wire [15:0] memptr = cpu.u0.WZ;

	reg [7:0] mem [0:65535];
	// IM 2 vector: the acknowledge reads $FF from the bus.
	always @* din = (iorq_n == 1'b0) ? 8'hFF : mem[a];
	always @(posedge clk)
		if (nreset && mreq_n == 1'b0 && wr_n == 1'b0)
			mem[a] <= dout;

	integer i, n, cur, fails;
	reg [7:0] bitf = 8'h00;
	always @(posedge clk)
		if (nreset && iorq_n == 1'b0 && wr_n == 1'b0 && a[7:0] == 8'hE0)
			bitf <= dout;
	reg [8*16-1:0] name [0:99];
	reg [15:0] at   [0:99];
	reg [15:0] want [0:99];
	reg [15:0] got  [0:99];

	task b; input [7:0] v; begin mem[i] = v; i = i + 1; end endtask
	task w; input [15:0] v; begin b(v[7:0]); b(v[15:8]); end endtask
	// MEMPTR = $7777, A = $12
	task pre; begin b(8'h3A); w(16'h7776); b(8'h3E); b(8'h12); end endtask
	// a NOP, then judge MEMPTR at the fetch after it
	task chk; input [8*16-1:0] nm; input [15:0] v; begin
		b(8'h00);
		name[n] = nm; at[n] = i; want[n] = v; n = n + 1;
	end endtask
	task ld_bc; input [15:0] v; begin b(8'h01); w(v); end endtask
	task ld_de; input [15:0] v; begin b(8'h11); w(v); end endtask
	task ld_hl; input [15:0] v; begin b(8'h21); w(v); end endtask
	task ld_ix; input [15:0] v; begin b(8'hDD); b(8'h21); w(v); end endtask
	task ld_iy; input [15:0] v; begin b(8'hFD); b(8'h21); w(v); end endtask

	reg m1_d = 1'b1;
	always @(negedge clk) if (nreset) begin
		if (m1_d == 1'b1 && m1_n == 1'b0 && cur < n && a == at[cur]) begin
			got[cur] = memptr;
			cur = cur + 1;
		end
		m1_d <= m1_n;
	end

	integer p, s1, s2, s3;
	initial begin
		for (i = 0; i < 65536; i = i + 1) mem[i] = 8'h00;
		n = 0; cur = 0;
		i = 0; b(8'hC3); w(16'h0100);              // JP $0100
		i = 16'h0038; b(8'hFB); b(8'hC9);           // IM 1: EI / RET
		i = 16'h0066; b(8'hED); b(8'h45);           // NMI: RETN
		i = 16'h80FF; w(16'h0090);                  // IM 2 vector at $80FF -> $0090
		i = 16'h0090; b(8'hFB); b(8'hC9);           // EI / RET

		i = 16'h0100;
		b(8'hF3);                                   // DI
		b(8'h31); w(16'hF000);                      // LD SP,$F000

		pre; b(8'h3A); w(16'h3000);                 chk("LD A,(nn)",    16'h3001);
		pre; b(8'h32); w(16'h30FF);                 chk("LD (nn),A",    16'h1200);
		pre; ld_bc(16'h1234); b(8'h0A);             chk("LD A,(BC)",    16'h1235);
		pre; ld_de(16'h5678); b(8'h1A);             chk("LD A,(DE)",    16'h5679);
		pre; ld_bc(16'h1234); b(8'h02);             chk("LD (BC),A",    16'h1235);
		pre; ld_de(16'h5678); b(8'h12);             chk("LD (DE),A",    16'h1279);
		pre; b(8'h2A); w(16'h3000);                 chk("LD HL,(nn)",   16'h3001);
		pre; b(8'h22); w(16'h3000);                 chk("LD (nn),HL",   16'h3001);
		pre; b(8'hED); b(8'h4B); w(16'h3000);       chk("LD BC,(nn)",   16'h3001);
		pre; b(8'hED); b(8'h53); w(16'h3000);       chk("LD (nn),DE",   16'h3001);
		pre; b(8'hED); b(8'h73); w(16'h3000);       chk("LD (nn),SP",   16'h3001);
		pre; b(8'hDD); b(8'h2A); w(16'h3000);       chk("LD IX,(nn)",   16'h3001);
		pre; b(8'hFD); b(8'h22); w(16'h3000);       chk("LD (nn),IY",   16'h3001);
		pre; ld_hl(16'hABCD); b(8'hE5); ld_hl(16'h1111); b(8'hE3);
		                                            chk("EX (SP),HL",   16'hABCD);
		b(8'hE1);                                   // POP HL
		pre; ld_hl(16'hABCD); b(8'hE5); b(8'hDD); b(8'hE3);
		                                            chk("EX (SP),IX",   16'hABCD);
		b(8'hE1);
		pre; ld_hl(16'h9ABC); ld_bc(16'h1234); b(8'h09);
		                                            chk("ADD HL,BC",    16'h9ABD);
		pre; ld_hl(16'h9ABC); b(8'hED); b(8'h5A);   chk("ADC HL,DE",    16'h9ABD);
		pre; ld_hl(16'h9ABC); b(8'hED); b(8'h42);   chk("SBC HL,BC",    16'h9ABD);
		pre; ld_ix(16'h4000); b(8'hDD); b(8'h09);   chk("ADD IX,BC",    16'h4001);
		pre; ld_hl(16'h3000); b(8'hED); b(8'h6F);   chk("RLD",          16'h3001);
		pre; ld_hl(16'h3000); b(8'hED); b(8'h67);   chk("RRD",          16'h3001);
		pre; b(8'hC3); w(i + 2);                    chk("JP nn",        i);
		pre; b(8'hAF); b(8'hC2); w(16'h5555);       chk("JP NZ no",     16'h5555);
		pre; b(8'hCD); w(i + 2);                    chk("CALL nn",      i);
		b(8'hE1);
		pre; b(8'hAF); b(8'hC4); w(16'h5555);       chk("CALL NZ no",   16'h5555);
		pre; ld_hl(i + 5); b(8'hE5); b(8'hC9);      chk("RET",          i);
		pre; ld_hl(i + 6); b(8'hE5); b(8'hED); b(8'h4D);
		                                            chk("RETI",         i);
		pre; b(8'h3C); b(8'hC8);                    chk("RET Z no",     16'h7777);
		pre; b(8'h18); b(8'h00);                    chk("JR",           i);
		pre; b(8'h3C); b(8'h28); b(8'h05);          chk("JR Z no",      16'h7777);
		pre; b(8'h06); b(8'h02); b(8'h10); b(8'h00);
		                                            chk("DJNZ taken",   i);
		pre; b(8'h06); b(8'h01); b(8'h10); b(8'h00);
		                                            chk("DJNZ no",      16'h7777);
		pre; ld_hl(i + 4); b(8'hE9);                chk("JP (HL)",      16'h7777);
		pre; b(8'hDB); b(8'h34);                    chk("IN A,(n)",     16'h1235);
		pre; b(8'hD3); b(8'hFF);                    chk("OUT (n),A",    16'h1200);
		pre; ld_bc(16'h1234); b(8'hED); b(8'h40);   chk("IN B,(C)",     16'h1235);
		pre; ld_bc(16'h1234); b(8'hED); b(8'h70);   chk("IN (C)",       16'h1235);
		pre; ld_bc(16'h1234); b(8'hED); b(8'h59);   chk("OUT (C),E",    16'h1235);
		pre; ld_bc(16'h1234); b(8'hED); b(8'h71);   chk("OUT (C),0",    16'h1235);
		pre; ld_hl(16'h3000); ld_de(16'h3100); ld_bc(16'h0005); b(8'hED); b(8'hA0);
		                                            chk("LDI",          16'h7777);
		pre; ld_hl(16'h3000); ld_de(16'h3100); ld_bc(16'h0005); b(8'hED); b(8'hA8);
		                                            chk("LDD",          16'h7777);
		pre; ld_hl(16'h3000); ld_de(16'h3100); ld_bc(16'h0003); p = i; b(8'hED); b(8'hB0);
		                                            chk("LDIR",         p + 1);
		pre; ld_hl(16'h3000); ld_de(16'h3100); ld_bc(16'h0003); p = i; b(8'hED); b(8'hB8);
		                                            chk("LDDR",         p + 1);
		pre; ld_hl(16'h3200); ld_bc(16'h0005); b(8'hED); b(8'hA1);
		                                            chk("CPI",          16'h7778);
		pre; ld_hl(16'h3200); ld_bc(16'h0005); b(8'hED); b(8'hA9);
		                                            chk("CPD",          16'h7776);
		pre; ld_hl(16'h3200); ld_bc(16'h0003); p = i; b(8'hED); b(8'hB1);
		                                            chk("CPIR",         p + 2);
		pre; ld_hl(16'h3200); ld_bc(16'h0003); p = i; b(8'hED); b(8'hB9);
		                                            chk("CPDR",         p);
		// CPIR that finds its byte at once: A = $12 and (HL) = $12
		mem[16'h3400] = 8'h12;
		pre; ld_hl(16'h3400); ld_bc(16'h0003); b(8'hED); b(8'hB1);
		                                            chk("CPIR found",   16'h7778);
		pre; ld_hl(16'h3300); ld_bc(16'h1234); b(8'hED); b(8'hA2);
		                                            chk("INI",          16'h1235);
		pre; ld_hl(16'h3300); ld_bc(16'h1234); b(8'hED); b(8'hAA);
		                                            chk("IND",          16'h1233);
		pre; ld_hl(16'h3300); ld_bc(16'h1234); b(8'hED); b(8'hA3);
		                                            chk("OUTI",         16'h1135);
		pre; ld_hl(16'h3300); ld_bc(16'h1234); b(8'hED); b(8'hAB);
		                                            chk("OUTD",         16'h1133);
		pre; ld_hl(16'h3300); ld_bc(16'h0234); b(8'hED); b(8'hB2);
		                                            chk("INIR",         16'h0135);
		pre; ld_hl(16'h3300); ld_bc(16'h0234); b(8'hED); b(8'hB3);
		                                            chk("OTIR",         16'h0035);
		// The repeat that never comes: each overwrites its own second
		// opcode byte, so the re-fetch finds ED 00 / ED FF, both NOPs.
		// MEMPTR is what the repeat cycle left - z80test's LDIR->NOP'
		// and INIR->NOP' see exactly this.
		pre; p = i + 9; ld_hl(16'h3500); ld_de(p + 1); ld_bc(16'h0003); b(8'hED); b(8'hB0);
		                                            chk("LDIR->NOP'",   p + 1);
		pre; p = i + 6; ld_hl(p + 1); ld_bc(16'h0234); b(8'hED); b(8'hB2);
		                                            chk("INIR->NOP'",   p + 1);
		pre; ld_ix(16'h4000); b(8'hDD); b(8'h7E); b(8'h05);
		                                            chk("LD A,(IX+5)",  16'h4005);
		pre; ld_iy(16'h6000); b(8'hFD); b(8'h77); b(8'hFE);
		                                            chk("LD (IY-2),A",  16'h5FFE);
		pre; ld_ix(16'h4000); b(8'hDD); b(8'hCB); b(8'h03); b(8'h46);
		                                            chk("BIT 0,(IX+3)", 16'h4003);
		pre; ld_ix(16'h4000); b(8'hDD); b(8'hCB); b(8'h03); b(8'hC6);
		                                            chk("SET 0,(IX+3)", 16'h4003);
		pre; b(8'hED); b(8'h57);                    chk("LD A,I",       16'h7777);
		pre; ld_hl(16'h3000); b(8'h34);             chk("INC (HL)",     16'h7777);
		pre; ld_hl(16'h3000); b(8'hCB); b(8'h46);   chk("BIT 0,(HL)",   16'h7777);
		pre; ld_hl(16'h3000); b(8'hF9);             chk("LD SP,HL",     16'h7777);
		b(8'h31); w(16'hF000);
		// And what software sees of it: BIT 0,(HL) after MEMPTR = $2800
		// takes 5 and 3 from its bits 13 and 11, both set.
		b(8'h3A); w(16'h27FF); ld_hl(16'h3000); b(8'hCB); b(8'h46);
		b(8'hF5); b(8'hC1); b(8'h79); b(8'hD3); b(8'hE0);  // F -> port $E0
		pre; b(8'hFF);                              // RST 38 -> EI / RET
		name[n] = "RST 38"; at[n] = 16'h0038; want[n] = 16'h0038; n = n + 1;
		b(8'h00);
		// interrupts: MEMPTR is the address the acknowledge jumps to
		b(8'hED); b(8'h56);                         // IM 1
		pre; b(8'hFB); s1 = i;                      // EI, then a NOP slide
		for (cur = 0; cur < 40; cur = cur + 1) b(8'h00);
		name[n] = "IM 1"; at[n] = 16'h0038; want[n] = 16'h0038; n = n + 1;
		b(8'hF3);
		b(8'hED); b(8'h5E);                         // IM 2
		b(8'h3E); b(8'h80); b(8'hED); b(8'h47);     // I = $80
		pre; b(8'hFB); s2 = i;
		for (cur = 0; cur < 40; cur = cur + 1) b(8'h00);
		name[n] = "IM 2"; at[n] = 16'h0090; want[n] = 16'h0090; n = n + 1;
		b(8'hF3);
		pre; s3 = i;
		for (cur = 0; cur < 40; cur = cur + 1) b(8'h00);
		name[n] = "NMI"; at[n] = 16'h0066; want[n] = 16'h0066; n = n + 1;
		b(8'h76);                                   // HALT
		cur = 0;

		nreset = 1'b0;
		repeat (4) @(posedge clk);
		nreset = 1'b1;
		// the three acknowledges, each once the slide after its EI runs
		wait (a == s1 + 4 && m1_n == 1'b0);
		int_n = 1'b0; wait (cur == n - 2); int_n = 1'b1;
		wait (a == s2 + 4 && m1_n == 1'b0);
		int_n = 1'b0; wait (cur == n - 1); int_n = 1'b1;
		wait (a == s3 + 4 && m1_n == 1'b0);
		nmi_n = 1'b0; repeat (10) @(posedge clk); nmi_n = 1'b1;
		wait (cur == n);
		repeat (20) @(posedge clk);

		report;
	end

	task report; begin
		fails = 0;
		for (i = 0; i < n; i = i + 1) begin
			$display("  %-14s MEMPTR $%04h  want $%04h  %s",
				name[i], got[i], want[i], (got[i] === want[i]) ? "ok" : "FAIL");
			if (got[i] !== want[i]) fails = fails + 1;
		end
		$display("  BIT 0,(HL) with MEMPTR $2800: F & $28 = $%02h  want $28  %s",
			bitf & 8'h28, ((bitf & 8'h28) == 8'h28) ? "ok" : "FAIL");
		if ((bitf & 8'h28) != 8'h28) fails = fails + 1;
		$display("  %0d of %0d failed", fails, n + 1);
		$finish;
	end endtask

	initial begin #5000000; $display("TIMEOUT at case %0d, PC $%04h", cur, a); report; end
endmodule
