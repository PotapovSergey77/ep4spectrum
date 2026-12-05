// ZX Spectrum for the EP4CE6E22C8 (OMDAZZ / RZ-EasyFPGA A2.2) dev board
//
// Adapted from spectrum_mist.v (Copyright (c) 2009-2011 Mike Stirling,
// MiST port by the mist-board project).
//
// Copyright (c) 2026 Sergey Potapov (potapov.sergey.77@gmail.com)
//
// Written for this board on the basis of spectrum_mist.v. Beyond the
// port itself, the parts that are new here: the SDRAM arbiter that
// shares one chip between the CPU and video, the boot-copy state
// machine that seeds SDRAM from block ROM at power-up, turbo at
// 3.5/7/14/28 MHz with the speed change landing on a safe boundary,
// the ULA contention model, machine selection between 48K, 128K/+2,
// +2A/+3 and Pentagon, and the DivMMC wiring to the SD card breakout.
//
// This board has no ARM IO controller and no SD card slot, unlike the
// MiST board spectrum_mist.v was written for. Everything that depended on
// that controller over SPI has been removed:
//   - user_io.v / osd.v / data_io.v (OSD menu, joystick/status forwarding,
//     ROM & tape upload over SPI)
//   - sd_card.v (a *virtual* SD card that proxies sector reads to the ARM
//     controller's own SD card - meaningless without that controller)
//   - tape.v (tape playback fed from an SPI upload that no longer exists)
//
// Instead:
//   - The 48K/128K ROM is baked into block RAM at synthesis time (rom48.v/
//     rom128.v + 48.hex/128.hex), so no upload step is needed to boot.
//   - The PS/2 keyboard is read directly off the board's PS2 header
//     (keyboard.v / ps2_intf.v already do this - no SPI forwarding needed).
//   - VGA only has one pin per colour (VGA_R/G/B), so the OSD's 6-bit path
//     is gone; the ULA's base R/G/B bit is used directly (8 colours, no
//     bright/flash shading on screen - bright still affects gameplay logic
//     since attr[6] is still decoded, it just isn't visible here).
//   - DivMMC (divmmc.v) is wired straight to 4 free GPIO pins (reused
//     from the unused I2C header) for an SD card breakout module. The
//     ESXDOS DivMMC ROM (esxmmc.rom from esxdos.org, baked into
//     rom_esxdos.v/esxmmc.hex) is copied into SDRAM by a small state
//     machine at power-up (boot_copy_* below), replacing the MiST IO
//     controller's SPI upload of the same image - so DivMMC paging is
//     live unconditionally instead of gated behind an upload flag.
//   - No sound on this branch: the buzzer pin is held still.
//
// THIS BRANCH (zx3d) is the test bed for the 3D accelerator, zx3d.v, and
// carries only what that needs: a 48K and a 128K at 3.5MHz, DivMMC for loading programs and the 15kHz picture. Pentagon, +2A/+3,
// Beta Disk, Z-Controller, sound, the on-screen line, the digits, turbo, the 1024K extension, the scan
// doubler and the timing trims are in main and not here - see ZX3D.md.
//
// SDRAM on this board is a 64Mbit (4M x16 x4 bank, 12-bit row / 8-bit
// column) part, smaller and organised differently than the 256Mbit part
// the original sdram.v targeted, so sdram_ep4ce.v is used instead.

module ep4spectrum (
	// 50MHz crystal
	CLOCK_50,

	// board reset button (active low) and 4 general purpose buttons (active low)
	RESET_BTN,
	KEY,

	// LEDs
	LED,

	// 7-segment "digital tube" display
	SEG,
	DIG,

	// VGA - single bit per colour on this board
	VGA_R,
	VGA_G,
	VGA_B,
	VGA_HS,
	VGA_VS,

	// SDRAM (64Mbit, 12 address lines)
	SDRAM_A,
	SDRAM_DQ,
	SDRAM_DQML,
	SDRAM_DQMH,
	SDRAM_nWE,
	SDRAM_nCAS,
	SDRAM_nRAS,
	SDRAM_nCS,
	SDRAM_BA,
	SDRAM_CLK,
	SDRAM_CKE,

	// PS/2 keyboard
	PS2_CLK,
	PS2_DATA,

	// mono audio out to the onboard piezo buzzer
	BEEP,

	// SPI to an (optional, not yet populated) SD card module for DivMMC/ESXDOS
	SD_CS,
	SD_SCK,
	SD_MOSI,
	SD_MISO
);

	// Model to generate
	// 0 = 48 K (only option that fits EP4CE6's 30 M9K blocks alongside the
	//     AY volume table - a full 128K ROM alone needs 32 blocks)
	// 1 = 128 K
	// 2 = +2A/+3
	parameter MODEL = 0;

	// Simulation only. The boot zeroes 131072 SDRAM locations one per
	// slot, which is 75ms of modelled time and about five minutes of
	// waiting per run - all of it before anything interesting happens.
	// Hardware needs every one of them; a simulator starts its memory
	// from a known value anyway.
	parameter SIM = 0;

	input           CLOCK_50;

	input           RESET_BTN;
	input   [3:0]   KEY;

	output  [3:0]   LED;

	output  [7:0]   SEG;
	output  [3:0]   DIG;

	output          VGA_R;
	output          VGA_G;
	output          VGA_B;
	output          VGA_HS;
	output          VGA_VS;

	output  [11:0]  SDRAM_A;
	inout   [15:0]  SDRAM_DQ;
	output          SDRAM_DQML;
	output          SDRAM_DQMH;
	output          SDRAM_nWE;
	output          SDRAM_nCAS;
	output          SDRAM_nRAS;
	output          SDRAM_nCS;
	output  [1:0]   SDRAM_BA;
	output          SDRAM_CLK;
	output          SDRAM_CKE;

	input           PS2_CLK;
	input           PS2_DATA;

	output          BEEP;

	output          SD_CS;
	output          SD_SCK;
	output          SD_MOSI;
	input           SD_MISO;

	//-------------
	// Signals
	//-------------

	// SDRAM interface
	wire    [1:0]   sdram_dqm;
	reg     [7:0]   sdram_di;
	wire    [7:0]   sdram_do;
	wire   [15:0]   sdram_word;   // the whole word a read came from
	reg     [24:0]  sdram_addr;
	reg             sdram_we;
	reg             sdram_oe;

	// ZX spectrum video signals (single bit per component on this board)
	wire            zx_red;
	wire            zx_green;
	wire            zx_blue;

	wire    [18:0]  divmmc_lo_addr;
	wire    [18:0]  divmmc_hi_addr;
	wire    [18:0]  divmmc_addr;
	wire    [19:0]  rom_addr;
	// Combinational, so it always reflects the address the CPU is
	// presenting right now.
	//
	// It used to be registered on vid_clken, i.e. re-sampled only every
	// second clock, which left it lagging cpu_a by up to two clocks.
	// That was harmless while the CPU had a fixed memory slot and the
	// mux read the address live, part way through the slot - the value
	// had caught up by then. The arbiter captures the address at the
	// start of the cycle instead, so it captured the stale one whenever
	// cpu_a had just moved. Stack traffic moves it every few T-states:
	// simulation of a program that fills RAM showed exactly half of all
	// writes landing at the previous address, which is the kind of
	// sparse damage that lets small files load and large ones fail.
	wire    [19:0]  ram_addr;   // assigned below, after ram_page/cpu_a
	wire    [22:0]  cpu_addr;
	wire    [18:0]  vid_addr;
	wire    [7:0]   rom_do;
	reg     [7:0]   mem_do;
	wire            ps2_clk;
	wire            ps2_data;
	// The ESXDOS ROM is baked in (rom_esxdos.v) and copied into SDRAM at
	// boot (see boot_copy_* below) instead of being uploaded on request.
	// esxdos_downloaded only latches true once that copy has actually
	// finished (boot_copy_active drops back to 0) - NOT unconditionally:
	// address 0x0000 is a DivMMC trap address hit on every single reset,
	// so if this were hardwired true from power-on, DivMMC would page in
	// on the very first boot before the copy had written anything there,
	// running whatever garbage SDRAM happened to power up with.
	reg     [1:0]   esxdos_downloaded = 2'b00;
	wire            divmmc_paged_in;
	wire    [3:0]   divmmc_sram_page;
	wire            divmmc_mapram;
	wire            divmmc_conmem;
	reg     [1:0]   romld_slot = 2'd0;
	reg     [1:0]   romld_drive = 2'd0;
	// Same reason: the DivMMC instance above needs to know whether the
	// machine ROM is coming from the slots, and that is decided a
	// thousand lines below.
	reg             rom_from_sd = 1'b0;
	// Whether DivMMC's six ROM entry points may arm its automapper.
	// Assigned by the DivMMC instance below, where page_rom_sel exists.
	wire            divmmc_entry_ok;
	wire            key_f11;
	wire            key_f12;
	wire            key_f5;
	wire            key_f6;
	wire            key_space;
	// F10 is the DivMMC automapper switch - see divmmc_armed below.
	wire            key_f10;
	reg             key_f10_d = 1'b0;
	reg             divmmc_armed = 1'b1;
	// F12 hands the machine to DivMMC in the state it has at power-up -
	// see divmmc_takeover below.
	reg             divmmc_takeover = 1'b0;
	reg             key_f12_d = 1'b0;
	// Per-row 'a key is held here', for spotting a stuck bit
	wire    [7:0]   kb_row_any;

	// The machine: F5 Sinclair 48K, F6 Sinclair 128K. 48K at power-up.
	//
	// It stays the two-bit code video.v knows, with the top bit tied off,
	// so video.v is main's own file and its +2A/+3 and Pentagon rows fold
	// away in synthesis.
	localparam MACHINE_S48  = 2'd0;
	localparam MACHINE_S128 = 2'd1;
	reg             mem128 = 1'b0;
	wire    [1:0]   machine = {1'b0, mem128};
	// F10 switches DivMMC off: it lets go of the map it is holding and
	// its ports go with it.
	wire            divmmc_down = ~divmmc_armed;
	// CONMEM forces the DivMMC memory in, automapper or not - that is what
	// bit 7 of the control port is for, and how the firmware reaches its
	// own banks from code running above $4000. divmmc_mcleod.v drives
	// sram_write_n = wr_n unconditionally in CONMEM mode, which only makes
	// sense with the memory actually mapped.
	wire            divmmc_maps = (divmmc_paged_in | divmmc_conmem) & ~divmmc_down;

	// Master clock - 28 MHz
	wire            clk56;
	wire            pll_locked;
	// Explicit power-up value. Cyclone IV registers come out of
	// configuration at 0 regardless, so this changes nothing on hardware
	// - but this register is derived from itself (clock <= ~clock), so
	// without it the whole 28MHz domain is stuck at X in simulation and
	// the design does absolutely nothing.
	wire            clock;
	wire            clk28;
	reg             reset_n;

	// Clock control
	wire            psg_clken;
	wire            cpu_clken;
	wire            mem_clken;
	wire            dio_clken;
	wire            vid_clken;
	wire            clk_ref;
	wire            vid_mem_sync;
	wire            vid_contention;
	wire            vid_contention_io;
	wire            vid_contention_io_next;
	wire            vid_port_ff_active;
	wire    [7:0]   vid_port_ff_data;
	// The CPU's enable after the ULA has had its say - see the contention
	// block further down. Declared here because the CPU instance is above
	// it.
	wire            cpu_clken_gated;
	// one tick per SDRAM cycle boundary - the arbiter's decision point
	wire            slot_tick;
	// which byte video is asking for right now: 0 = pixels, 1 = attribute
	wire            vid_req_step;
	wire            vid_req_gen;
	wire            vid_stale;
	// arbiter -> video handshake (driven in the arbiter block below,
	// declared here because the video instance reads them first)
	reg     [7:0]   vid_do = 8'd0;
	reg             vid_data_valid = 1'b0;
	reg             vid_data_step = 1'b0;
	reg             vid_data_gen = 1'b0;
	reg             vid_req_ack = 1'b0;

	// Address decoding
	wire            ula_enable; // all even IO addresses
	wire            rom_enable; // 0x0000-0x3FFF
	wire            ram_enable; // 0x4000-0xFFFF
	// 128K extensions
	wire            page_enable; // A15 and A1 clear; A0 set too on 48K
	// MMC
	wire            divmmc_enable; // A7-A4 = "1110"
	wire            kempston_enable; // A7-A0 = "00011111"

	// A store on its way to SDRAM; declared ahead of the video instance,
	// which reads it and which ModelSim will not let come first.
	wire            ram_write;

	// 128K paging register (with default values for systems that don't have it)
	wire            page_rom_sel; // bit 4
	wire            page_shadow_scr; // bit 3
	wire    [2:0]   page_ram_sel;

	// RAM bank actually being accessed
	wire    [2:0]   ram_page;

	// CPU signals
	wire            cpu_wait_n;
	// Held low for the span of one DivMMC SPI transfer - see divmmc.v's
	// wait_n. ANDed with the arbiter's own wait below to make the signal
	// T80 actually sees; cpu_wait_n itself keeps its name and meaning
	// (the SDRAM arbiter alone) everywhere else in this file. Declared
	// here, ahead of the T80 instance that reads it: Quartus accepts
	// use-before-declaration, ModelSim does not.
	wire            divmmc_wait_n;
	wire    [2:0]   cpu_mc;
	wire    [2:0]   cpu_ts;
	wire            cpu_io_cyc;
	wire            cpu_idle_cyc;
	wire            cpu_wait_all_n;
	wire            cpu_irq_n;
	wire            cpu_nmi_n;
	wire            cpu_busreq_n;
	wire            cpu_m1_n;
	wire            cpu_mreq_n;
	wire            cpu_ioreq_n;
	wire            cpu_rd_n;
	wire            cpu_wr_n;
	wire            cpu_rfsh_n;
	wire            cpu_halt_n;
	wire            cpu_busack_n;
	wire    [15:0]  cpu_a;
	wire    [7:0]   cpu_di;
	wire    [7:0]   cpu_do;
	// The bus has two masters: the Z80, whose own pins are z80_*, and the
	// accelerator while it copies. cpu_* is the bus itself, whoever is on
	// it, and that is what everything else in this file looks at.
	wire            z80_m1_n, z80_mreq_n, z80_ioreq_n, z80_rd_n, z80_wr_n;
	wire            z80_rfsh_n;
	wire    [15:0]  z80_a;
	wire    [7:0]   z80_do;
	wire            zx3d_own;
	wire    [15:0]  zx3d_ma;
	wire    [7:0]   zx3d_do;
	wire            zx3d_mreq_n, zx3d_wr_n, zx3d_rd_n;
	assign cpu_m1_n    = z80_m1_n    | zx3d_own;
	assign cpu_ioreq_n = z80_ioreq_n | zx3d_own;
	assign cpu_rd_n    = zx3d_own ? zx3d_rd_n   : z80_rd_n;
	assign cpu_rfsh_n  = z80_rfsh_n  | zx3d_own;
	assign cpu_mreq_n  = zx3d_own ? zx3d_mreq_n : z80_mreq_n;
	assign cpu_wr_n    = zx3d_own ? zx3d_wr_n   : z80_wr_n;
	assign cpu_a       = zx3d_own ? zx3d_ma     : z80_a;
	assign cpu_do      = zx3d_own ? zx3d_do     : z80_do;

	// ULA port signals
	wire    [7:0]   ula_do;
	wire    [2:0]   ula_border;
	wire            ula_ear_out;
	wire            ula_mic_out;
	wire            ula_ear_in;

	// ULA video signals
	wire    [12:0]  vid_a;
	wire            vid_rd_n;
	wire            vid_wait_n;
	wire    [3:0]   vid_r_out;
	wire    [3:0]   vid_g_out;
	wire    [3:0]   vid_b_out;
	wire            vid_vsync_n;
	wire            vid_hsync_n;
	wire            vid_csync_n;
	wire            vid_hcsync_n;
	wire            vid_irq_n;
	wire            vid_scanline;

	// Keyboard
	wire    [4:0]   keyb;

	// DIVMMC interface
	wire    [7:0]   divmmc_do;

	wire            divmmc_sclk;
	wire            divmmc_mosi;
	wire            divmmc_miso;
	wire            divmmc_cs;

	//--------------------------------
	// PLL
	// 50 MHz input (board crystal)
	// 56 MHz sdram controller clock
	// 56 MHz sdram clock (-2.5 ns phase shifted)
	//--------------------------------

	// Two of them, because the machines genuinely run at different
	// speeds. The 48K's crystal is 14MHz and its CPU 3.5; the 128K, +2,
	// +2A and +3 take the PAL subcarrier times four, 17.734475MHz, over
	// five - 3.546895MHz. Pentagon is back on 14MHz, so it sits with the
	// 48K.
	//
	// One PLL cannot do both: 3.5 and 3.546895 stand as 224 to 227, so a
	// single VCO feeding both through integer post-scalers would have to
	// run at 12.7GHz. Hence pll_128 alongside, at 56.75MHz.
	wire a_c0, a_c1, a_c2, a_locked;
	wire b_c0, b_c1, b_c2, b_locked;

	pll_ep4ce pll (
		.areset(1'b0),
		.inclk0(CLOCK_50),
		.c0(a_c0),
		.c1(a_c1),
		.c2(a_c2),
		.locked(a_locked)
	);

	pll_128 pll128 (
		.areset(1'b0),
		.inclk0(CLOCK_50),
		.c0(b_c0),
		.c1(b_c1),
		.c2(b_c2),
		.locked(b_locked)
	);

	assign pll_locked = a_locked & b_locked;

	wire want_128 = mem128;

	// A glitch-free mux, and it has to be: the machine is switched on a
	// running program by design - F5 and F6 deliberately do not reset - so
	// the changeover happens under a live CPU and a live SDRAM. A plain
	// mux would cut a clock pulse in half somewhere and put both into
	// undefined states.
	//
	// The rule that makes it safe: an enable may only change when every
	// clock it gates is low. Each PLL gives three - 56MHz, the same
	// shifted -2.5ns for SDRAM_CLK, and 28MHz - and the moment they are
	// all low is the falling edge of the 56 with the 28 already low. The
	// shifted one leads by 2.5ns, so it went low first and is still low.
	// One enable per PLL then gates all three together, which is what
	// keeps their phase intact across the switch; three enables switching
	// independently would not.
	//
	// The cross terms are the other half: neither side may enable until
	// it has seen the other disabled, through a synchroniser because the
	// two PLLs have no phase relation at all. So the output stops for a
	// few periods mid-changeover rather than ever glitching. Everything
	// simply pauses - the CPU, the ULA and the SDRAM controller together,
	// keeping step with each other.
	reg a_en = 1'b0, b_en = 1'b0;
	reg a_sees_b1 = 1'b0, a_sees_b2 = 1'b0;
	reg b_sees_a1 = 1'b0, b_sees_a2 = 1'b0;
	reg a_want1 = 1'b0, a_want2 = 1'b0;
	reg b_want1 = 1'b0, b_want2 = 1'b0;

	always @(negedge a_c0) begin
		a_sees_b1 <= b_en;
		a_sees_b2 <= a_sees_b1;
		a_want1   <= want_128;
		a_want2   <= a_want1;
		if (a_c2 == 1'b0)
			a_en <= ~a_want2 & ~a_sees_b2;
	end

	always @(negedge b_c0) begin
		b_sees_a1 <= a_en;
		b_sees_a2 <= b_sees_a1;
		b_want1   <= want_128;
		b_want2   <= b_want1;
		if (b_c2 == 1'b0)
			b_en <= b_want2 & ~b_sees_a2;
	end

	assign clk56     = (a_c0 & a_en) | (b_c0 & b_en);
	assign SDRAM_CLK = (a_c1 & a_en) | (b_c1 & b_en);
	assign clk28     = (a_c2 & a_en) | (b_c2 & b_en);

	// The system clock comes from its own PLL output rather than from
	// dividing the SDRAM clock.
	//
	// Dividing tied the two together: the memory could only run at a
	// whole multiple of 28MHz - 84, 112, 140 and nothing between. It
	// also fixed the PLL's VCO configuration, and that configuration is
	// what made the phase grid too coarse to close 112MHz, where the
	// output path finished 76ps short with no shift left to give it.
	//
	// Both outputs come from the same PLL, so they stay phase-related
	// and the crossing between them is as safe as it was.
	assign clock = clk28;

	// Clock enable logic
	clocks clken (
		.CLK(clock),
		.nRESET(pll_locked),
		.MREQ(~cpu_mreq_n | ~cpu_ioreq_n),
		.SPEED(2'd0),     // 3.5MHz, as the edge connector sees it
		.CLKEN_PSG(psg_clken),
		.CLKEN_CPU(cpu_clken),
		.CLKEN_MEM(mem_clken),
		.CLKEN_DIO(dio_clken),
		.CLKEN_VID(vid_clken),
		.VID_MEM_SYNC(vid_mem_sync),
		.CLK_REF(clk_ref),
		.CLKEN_SLOT(slot_tick)
	);

	// SDRAM
	sdram_ep4ce sdr (
		// RAM chip
		.sd_data(SDRAM_DQ),
		.sd_addr(SDRAM_A),
		.sd_dqm(sdram_dqm),
		.sd_cs(SDRAM_nCS),
		.sd_ba(SDRAM_BA),
		.sd_we(SDRAM_nWE),
		.sd_ras(SDRAM_nRAS),
		.sd_cas(SDRAM_nCAS),

		// System
		.clk(clk56),
		.clkref(clk_ref),
		.init(~pll_locked),

		// cpu interface
		.din(sdram_di),
		.dout(sdram_do),
		.dout16(sdram_word),
		.addr(sdram_addr),
		.we(sdram_we),
		.oe(sdram_oe),

		// Refresh comes every 16 T-states, which divides the 48K's 69888
		// and Pentagon's 71680 exactly - so on those two it steals the
		// same cycles in every frame and no program can see it. It does
		// not divide the 128K's 70908: the phase walks 12 T a frame, and
		// what a program timing its border sees is 4 T of jitter, eight
		// pixels, cycling over four frames.
		//
		// So those two machines - and only those - restart the refresh
		// count at the top of each frame. Elsewhere this line is a
		// constant 1 and the schedule is untouched.
		.refresh_sync(vid_vsync_n | ~want_128)
	);
	assign SDRAM_DQMH = sdram_dqm[1];
	assign SDRAM_DQML = sdram_dqm[0];
	// SDRAM clock always enabled
	assign SDRAM_CKE = 1'b1;

	//--------------------------------------------------------------
	// One-time copy of the embedded ESXDOS ROM (rom_esxdos.v) into the
	// SDRAM location DivMMC's low ROM mapping reads from (conmem=0,
	// mapram=0: {6'b000000, addr[12:0]} within the ROM half of the
	// address space). Replaces the MiST IO controller's SPI upload of
	// this same image. Runs while the CPU is still held in reset (see
	// reset_cond) so it never contends with the CPU for the bus. A short
	// settle delay after pll_locked lets sdram_ep4ce.v finish its own
	// internal init sequence first, so the first few bytes aren't
	// silently dropped.
	//--------------------------------------------------------------
	reg  [9:0]  boot_settle_cnt = 10'd0;
	reg         boot_settle_done = 1'b0;
	always @(posedge clock) begin
		if (pll_locked == 1'b0) begin
			boot_settle_cnt <= 10'd0;
			boot_settle_done <= 1'b0;
		end else if (boot_settle_done == 1'b0) begin
			if (boot_settle_cnt == 10'd1023)
				boot_settle_done <= 1'b1;
			else
				boot_settle_cnt <= boot_settle_cnt + 10'd1;
		end
	end

	// boot_copy_addr[12:0] = byte offset into the ESXDOS ROM image.
	// boot_copy_addr[13]   = pass select: 0 = write to the fixed ROM
	//   location divmmc_lo_addr uses with conmem=0/mapram=0, 1 = write the
	//   SAME bytes again to the mapram location (conmem=0/mapram=1,
	//   {6'b010011,...}). Real ESXDOS copies its own ROM into mapram and
	//   switches there as part of normal init (so it can self-patch at
	//   runtime) - without this second pass it would find that area empty
	//   and run garbage the moment it switches, regardless of whether an
	//   SD card is even present.
	reg         boot_zero_active = 1'b1;
	reg         boot_copy_active = 1'b1;
	reg  [14:0] boot_copy_addr = 15'd0;
	wire [7:0]  boot_copy_rom_do;

	// The write request is presented for a whole CPU slot rather than
	// pulsed, so address and data stay put for the entire SDRAM
	// transaction (see the pacing comment on the state machine below).
	// ZERO FIRST, THEN COPY. It used to be the other way round, and the
	// two passes overlapped: the zeroing covers DivMMC RAM pages 0 to 15
	// as {2'b11, 2'b01, page, offset}, and the mapram copy writes
	// {2'b11, 6'b010011, offset} - which for page 3 is the same eight
	// leading bits, 11010011. So the copy carefully seeded bank 3 with
	// the ESXDOS image and the zeroing then wiped it, every boot, and the
	// mapram pass was doing nothing at all.
	//
	// Nothing noticed because nothing used bank 3: MAPRAM was never set.
	// The moment it was, $0000-$1FFF became eight kilobytes of zeros and
	// the machine came up with a black screen.
	//
	// Simulation could not have caught it either - tb_top.v pokes the
	// image into both locations itself and then forces the copy counter
	// to the end, so bank 3 is populated there whatever the hardware
	// does.
	wire        boot_copy_wr = boot_copy_active & ~boot_zero_active
	                           & boot_settle_done;

	// Second boot phase: zero the DivMMC sram pages (see the state
	// machine below for why).
	reg  [16:0] boot_zero_addr   = 17'd0;
	wire        boot_zero_wr = boot_zero_active & boot_settle_done;

	// Read by the copy and by nothing else. After it the accelerator has
	// the memory for the colours of its pictures.
	wire [12:0] zx3d_ca, zx3d_ba;
	wire [7:0]  zx3d_cd;
	wire [3:0]  zx3d_cwe;
	rom_esxdos rom_esx (
		.address(boot_copy_active ? boot_copy_addr[12:0] : zx3d_ba),
		.clock(clock),
		.q(boot_copy_rom_do),
		.ca(zx3d_ca), .cd(zx3d_cd), .cwe(zx3d_cwe)
	);

	// Advance exactly one byte per CPU slot, at the end of the slot.
	//
	// This was previously gated on `mem_clken`, which looks like a slow
	// per-slot tick but is not: clocks.v holds CLKEN_MEM high for three
	// consecutive 56MHz clocks (counter 7, 8 and 9), so a
	// `posedge clock, if (mem_clken)` block fires three times back to
	// back and the address ran three bytes ahead inside a single slot.
	// sdram_ep4ce.v needs the address stable across its whole 8-clock
	// RAS->CAS sequence, so the row it opened and the column it wrote
	// belonged to different addresses. Together with the write address
	// being delayed a tick while the ROM data behind it was not, every
	// byte landed several bytes away from where it belonged - confirmed
	// on hardware, where reading the image back gave 0x01 at offset 0
	// (the value from offset 5/6) instead of 0xF3.
	//
	// Keying off cpu_cycle instead gives the same address/data stability
	// discipline the CPU's own SDRAM accesses get.
	always @(posedge clock) begin
		if (pll_locked == 1'b0) begin
			boot_copy_active    <= 1'b1;
			boot_copy_addr      <= 15'd0;
			boot_zero_active    <= 1'b1;
			boot_zero_addr      <= 17'd0;
		end else begin
			if (slot_tick == 1'b1
			    && boot_zero_active == 1'b1
			    && boot_settle_done == 1'b1) begin
				// Clear the 16 DivMMC sram pages BEFORE the ROM copy runs.
				//
				// ESXDOS keeps tables in this window and expects to find
				// zeroed entries in them. Launching a TRD hangs without
				// this: the ROM scans a table at 0x2C00 in steps of 40
				// bytes looking for a zero byte, and since only the low
				// address byte is incremented the search wraps inside one
				// 256-byte page and never terminates if no zero is there.
				// Observed directly on hardware - the CPU sat in the loop
				// at 0x034C-0x0354 with the DivMMC ROM paged in. Real
				// DivMMC SRAM powers up arbitrarily too, so this is the
				// sort of thing that works by luck rather than by design.
				if (boot_zero_addr == (SIM ? 17'd1023 : 17'd131071))
					boot_zero_active <= 1'b0;
				else
					boot_zero_addr <= boot_zero_addr + 17'd1;
			end
			if (slot_tick == 1'b1
			    && boot_copy_active == 1'b1 && boot_zero_active == 1'b0
			    && boot_settle_done == 1'b1) begin
				if (boot_copy_addr == 15'd16383)
					boot_copy_active <= 1'b0;
				else
					boot_copy_addr <= boot_copy_addr + 15'd1;
			end
		end
	end

	// esxdos_downloaded only turns (and stays) on once the copy above has
	// actually finished - see the comment by its declaration for why this
	// can't just be a permanent constant.
	always @(posedge clock) begin
		if (pll_locked == 1'b0)
			esxdos_downloaded <= 2'b00;
		else if (boot_copy_active == 1'b0 && boot_zero_active == 1'b0)
			esxdos_downloaded <= 2'b11;
	end

	// embedded rom
	generate
	if (MODEL == 0) begin : rom_inst_48k
		rom48 rom (
			.address(rom_addr[13:0]),
			.clock(clock),        // see note below on why not psg_clken
			.q(rom_do)
		);
	end else begin : rom_inst_128k
		rom128 rom (
			.address(rom_addr[14:0]),
			.clock(clock),        // see note below on why not psg_clken
			.q(rom_do)
		);
	end
	endgenerate

	// LEDs on this board are active-low (confirmed on hardware: tying a
	// pin to constant 0 lit it, not 1 as previously assumed).
	// Board silkscreen numbers these in reverse of the LED[] index (its
	// "LED1" is this code's LED[3], pin 84) - user wants the CS
	// indicator specifically on silkscreen LED1, i.e. LED[3] here.
	// DIAGNOSTIC: silkscreen LED1 (= LED[3]) lights when the readback
	// verify has COMPLETED. Without this the displayed mismatch count is
	// ambiguous - a count of 0000 reads the same whether every byte
	// matched or the verify never ran at all (in which case the CPU is
	// also still held in reset, which is exactly what happened).

	// Tracks the M1 edge for the PC display sampler further down.

	// Silkscreen numbering runs opposite to the LED[] index, so LED[3]
	// is the leftmost lamp (silkscreen LED1) and LED[0] the rightmost
	// (silkscreen LED4). Active low.
	//
	//   LED1, leftmost  - SD card access
	//   LED2            - DivMMC switched off with F10
	//   LED3            - dark
	//   LED4, rightmost - 128K, dark on a 48K
	assign LED[3] = divmmc_cs;
	assign LED[2] = divmmc_armed;
	assign LED[1] = 1'b1;
	assign LED[0] = ~mem128;

	// ULA "ear" input (tape in) - no tape hardware on this board, keep idle
	assign ula_ear_in = 1'b1;

	// KEY[0] = board button S1 -> computer reset (also see reset_cond)
	// KEY[1] = board button S2, unusable: pin 89 floats (see nmi_trigger)
	// F5 and F6 pick the machine. Switching deliberately does NOT reset,
	// so the effect can be watched on a running program. F11 resets.
	always @(posedge clock) begin
		if (key_f5 == 1'b1)
			mem128 <= 1'b0;
		else if (key_f6 == 1'b1)
			mem128 <= 1'b1;
	end

	// F12 alone. The board button is out of the NMI path.
	//
	// KEY[1] cannot be read: pin 89 has no pull-up and Quartus refuses
	// to give it one - "weak pullup not supported by this pin location",
	// a hard fitter error, tried again and confirmed. The input floats.
	//
	// Wiring it up has now been attempted twice. The second attempt made
	// btn_nmi a one-tick pulse behind a four-sample filter, specifically
	// so that a stuck pin could not park the trigger and block F12 the
	// way the first attempt did. It still came back as "NMI works on the
	// second press, not the first" on the board - the drifting pin
	// spends the first press somewhere of its own.
	//
	// A floating input driving an interrupt is worse than no button. If
	// S2 is wanted it needs a pull-up resistor on the board itself.
	wire nmi_trigger = key_f12;

	// CPU
	//
	// T2Write=1 puts a write's WR_n/MREQ_n on the TState==1 edge, the
	// same edge a read or an opcode fetch uses (T80se.v:157/166 against
	// :170). With the core's default T2Write=0 a write asserts MREQ a
	// T-state later than a read does, and since ULA contention here is
	// charged off MREQ going low (cont_mem, below), the delay a program
	// was charged depended on whether it was reading or writing.
	//
	// Measured, by phase of the machine cycle's own T1, against the
	// 6,5,4,3,2,1,0,0 a real 48K charges:
	//     reads   5,4,3,2,1,0,0,6   - one T-state late
	//     writes  4,3,2,1,0,0,6,5   - two T-states late
	//
	// One T-state apart, so no single CONT_ADJ trim can straighten both
	// at once - which is exactly why no trim ever satisfied two demos
	// together. This makes them agree; video.v then takes out the
	// one-T-state lateness they now share.
	T80se #(.T2Write(1)) cpu (
		.RESET_n(reset_n),
		.CLK_n(clock),
		.CLKEN(cpu_clken_gated),
		.WAIT_n(cpu_wait_all_n),
		.INT_n(cpu_irq_n),
		.NMI_n(cpu_nmi_n),
		.BUSRQ_n(cpu_busreq_n),
		.M1_n(z80_m1_n),
		.MREQ_n(z80_mreq_n),
		.IORQ_n(z80_ioreq_n),
		.RD_n(z80_rd_n),
		.WR_n(z80_wr_n),
		.RFSH_n(z80_rfsh_n),
		.HALT_n(cpu_halt_n),
		.BUSAK_n(cpu_busack_n),
		.A(z80_a),
		.DI(cpu_di),
		.DO(z80_do),
		.MC(cpu_mc),
		.TS(cpu_ts),
		.IO_CYC(cpu_io_cyc),
		.IDLE_CYC(cpu_idle_cyc)
	);
	// VSYNC interrupt routed to CPU
	// (tested disabling this entirely as a diagnostic - made no
	// difference on real hardware, ruled out)
	//
	// Fed straight to the core. There used to be a resampler here, a
	// register clocking vid_irq_n on the CPU's own enable, on the
	// argument that nIRQ is made in the video domain and its edges land
	// wherever they land inside a T-state.
	//
	// T80 already does exactly that. Its own input stage is
	// `INT_s <= ~INT_n` on CEN, which is this CPU enable, so the edge was
	// being sampled onto the CPU's grid twice and cost a T-state for it.
	// Measured: from this signal to the acknowledge came out 2, 3 and 5
	// T-states over the phases, where a Z80 out of HALT can only ever
	// give 0..3.
	//
	// The shimmer that put the resampler here was really 840ab94's bug:
	// the pulse was a window compared against hcounter, so trimming right
	// clipped it against the end of the line and 128 counts came out as
	// 14. The CPU caught it or missed it by luck. The pulse is counted
	// out by length now and holds its full 32 T-states, which is what
	// that register was covering for.
	//
	// Those two T-states are what 4fac427 and 219544b were cancelling by
	// moving the interrupt in video.v. That worked - it took the birds
	// demo from twelve pixels to four - but it paid for a CPU fault out
	// of the raster geometry, which then no longer matched the published
	// 14336. Fixed here, the geometry can stay at the reference value.
	assign cpu_irq_n = vid_irq_n;
	// ULA contention, after zx-sizif-512's cpu.sv.
	//
	// The ULA holds the CPU while it is fetching, but only when the CPU
	// is touching something the ULA is also using: the contended RAM
	// bank, or an even IO port. Pentagon has no contention at all, which
	// is why its demos can count T-states in the first place.
	//
	// Contended RAM is 0x4000-0x7FFF on both machines, plus the banked
	// window at 0xC000 when the bank paged there is an odd one.
	wire cont_page = page_ram_sel[0];
	// In an idle machine cycle the ULA sees whatever the CPU last put on
	// the address bus, because a real Z80 leaves it there: the
	// displacement's address through JR's five internal T-states, DE
	// through LDIR's, HL through CPIR's and INIR's, the port through
	// OTIR's, IR after an opcode fetch's refresh. T80 drives PC instead,
	// which is contended whenever the code is - so LDDR at $5B3B was
	// charged against $5B3D where a real machine judges $D00E, which is
	// uncontended, and every block instruction in contended memory came
	// out slow. So the address of the last real bus cycle is kept, and
	// judged in its place.
	reg  [15:0] last_bus_a = 16'h0000;
	always @(posedge clock)
		if (cpu_clken == 1'b1 && (cpu_mreq_n == 1'b0 || cpu_ioreq_n == 1'b0))
			last_bus_a <= cpu_a;
	wire [15:0] cont_a = (cpu_idle_cyc & cpu_busack_n) ? last_bus_a : cpu_a;
	wire cont_addr = cont_a[14] & (~cont_a[15] | cont_page);
	// An IO cycle is charged from the published four-case table, which keys on the
	// port's high byte and on A0:
	//
	//   high byte 0x40..0x7F, A0=0 : C:1, C:3       - two delays
	//   high byte 0x40..0x7F, A0=1 : C:1 four times - four delays
	//   any other high byte,  A0=0 : N:1, C:3       - one delay
	//   any other high byte,  A0=1 : N:4            - none
	//
	// What stood here charged one delay for every even port and nothing
	// for odd ones, which is right for 0xFE - other high byte, A0 zero,
	// one delay - and wrong everywhere else. 0x7FFD is the case it got
	// most wrong: high byte 0x7F is contended and A0 is one, so it is
	// due four delays and was given none, and a 128K demo writes it
	// every frame.
	//
	// Keyed on the microcode's IO_CYC, true from T1, and not on IORQ_n,
	// which T80se registers at the edge ending T1 and so cannot be seen
	// until T2. FUSE settles what the right reference is: it keeps one
	// contention table indexed by the absolute T-state and charges IO at
	// T1 and T2 of the IO cycle (peripherals/ula.c, ula_contend_port_early
	// and _late) out of that same table, on the same phase reference
	// memory uses. The published "IO is a T-state different" is not a
	// second window - it is only where in the cycle the two checks fall.
	//
	// Starting at T1 also stops a second charge nothing had noticed. The
	// walk used to begin in T2, so at T1 of an IO cycle io_cyc was still
	// low and cont_mem below saw an ordinary machine cycle beginning with
	// the port address on the bus. For OUT ($40FE),A - high byte inside
	// the contended page - that charged a memory delay on top of the two
	// the IO table already gives. That is the C:1,C:3 row, the one row
	// this design had never measured.
	wire io_cyc     = cpu_io_cyc & cpu_m1_n & cpu_busack_n;
	// The port's high byte is contended on the same rule as memory: 0x40-
	// 0x7F always, and 0xC0-0xFF when the bank paged at 0xC000 is a
	// contended one. Only the first half was here, so on a 128K a port
	// in the 0xC000-0xFFFF range was charged nothing where a real
	// machine charges it. No effect on a 48K, where cont_page is 0.
	wire io_hi_cont = cpu_a[14] & (~cpu_a[15] | cont_page);

	// A machine cycle is charged the delay once, at its start, and then
	// runs to its end untouched. These flags remember that this cycle
	// has already paid: they set on the tick the access is finally let
	// through, and clear when the cycle ends and the strobe goes high.
	//
	// The one-tick delay line that used to stand here was not enough.
	// A memory cycle is three T-states and an opcode fetch four, so the
	// mask expired inside the cycle and the CPU was charged again, and
	// again, for the same access. Measured with a loop running out of
	// contended RAM, that cost 98% of every clock enable inside the
	// contention window - the CPU very nearly stopped there, where the
	// published table says it should lose about 44%. That is what made
	// the music drag and the border stripes come out dim.
	//
	// Nothing updates while the CPU is held, since these are clocked by
	// the gated enable, so a hold stays a hold until the window frees.
	// What marks the cycle the ULA charges against.
	//
	// sinclair.wiki.zxnet.co.uk, on the Amstrad gate array: "it applies
	// memory contention only if the MREQ line is active, whereas the
	// 16K/48K ULA applies it under all circumstances". Keying on MREQ is
	// therefore the +2A/+3 rule, and this design applied it to every
	// machine - so 48K and 128K were running a gate array's contention.
	//
	// The early ULA watches the address bus, and the delay lands once
	// per machine cycle because a Z80 only samples WAIT at the end of
	// T2. Here the CPU is held by withholding its clock enable rather
	// than through WAIT_n, and a withheld enable freezes it in any
	// T-state, not just T2 - so the T2 test has to be made explicitly.
	// Without it the CPU is charged again on every T-state of the cycle,
	// which is the old defect that cost 98% of the enables in the window
	// where the table says 44%.
	// The published instruction timings are written as a list of
	// sub-cycles - "pc:4, hl:3, hl:1, hl:3" for INC (HL) - and EVERY one
	// of them is charged, the internal `:1` entries included. That is
	// what "the 16K/48K ULA applies it under all circumstances" means in
	// practice, and it is why the error depends on what the program is
	// executing rather than being a fixed offset: two programs with
	// different instruction mixes have different numbers of internal
	// T-states, so no single window trim can suit both.
	//
	// T80 folds an internal T-state into the machine cycle it follows,
	// making that cycle longer instead of starting a new one. So a
	// sub-cycle boundary is T1, plus any T-state beyond the normal
	// length - beyond 4 for an opcode fetch (MCycle 1), beyond 3 for
	// everything else. INC (HL)'s read comes through as a 4-T-state
	// cycle and is charged twice, PUSH's 5-T-state fetch likewise, while
	// a plain fetch or read is charged once.
	// Charged at T1. Moving this to T2 was tried on the theory that T80
	// might still be showing the previous cycle's address during T1, so
	// that cont_addr would sometimes be tested against the wrong bus
	// value - a per-instruction-sequence error, which is the shape of
	// the remaining fault. **Disproven on hardware**: the only effect was
	// a clean one-T-state shift of everything (a border stripe moved two
	// pixels, exactly one T-state), the striped demo went from perfect to
	// broken, and nothing improved. A pure phase shift with no change in
	// distribution means the address IS valid at T1 and no charge was
	// landing on the wrong address. Do not repeat this.
	wire cycle_first = (cpu_ts == 3'd1);

	wire extra_nonm1 = (cpu_mc != 3'd1) && (cpu_ts > 3'd3);
	wire extra_m1    = (cpu_mc == 3'd1) && (cpu_ts > 3'd4);
	wire cycle_extra = extra_m1 | extra_nonm1;
	// A machine cycle of nothing but internal T-states is charged on
	// every one of them, not just on T1 and past the third.
	//
	// T80 does not always fold internal T-states onto an access. JR e
	// is "pc:4, pc+1:3, pc+1:1 x5", and T80 runs the five as a machine
	// cycle of their own, with no read and no write. The length test
	// above saw T1, T4 and T5 of it and missed T2 and T3, so a JR in
	// contended memory was charged three of its five checks. Richard
	// Chandler's ttst48 counts T-states to the interrupt and caught it:
	// every test looping on a JR from $5B00 came out short.
	wire cycle_idle = cpu_idle_cyc;
	// With the Z80 off the bus its T-state counter means nothing. A byte
	// the accelerator writes is one machine cycle, charged where the CPU's
	// is: in its T1, the T-state before MREQ goes low. MREQ is high again
	// by the end of T3, hence the flag that tells the two apart.
	reg  mreq_was = 1'b0;
	always @(posedge clock)
		if (cpu_clken_gated == 1'b1)
			mreq_was <= ~cpu_mreq_n;
	wire cont_trigger = (cpu_busack_n == 1'b0)
	                    ? (zx3d_own & cpu_mreq_n & ~mreq_was)
	                    : (cycle_first | cycle_extra | cycle_idle);

	// No "already paid" flag on the ULA path, deliberately. It existed
	// because MREQ stays low for two or three T-states, so the level
	// alone re-charged the same access; a T-state test is true for one
	// T-state and clears itself. Worse, the flag would break the case
	// this change is for: two internal T-states in a row must be charged
	// twice, and a paid flag suppresses the second. The hold still ends
	// on its own, because it lasts only while the window is in a delay
	// phase.

	// An IO cycle walks its delays one T-state at a time rather than
	// taking one hold like a memory access, because the table gives it
	// as many as four of them and they are separate: each waits for the
	// window afresh, so two delays cost more than one twice as long.
	//
	// The walk starts at T1 of the IO machine cycle, off the microcode's
	// IO_CYC rather than off IORQ_n - see io_cyc above. It used to start
	// at IORQ, a T-state later, and every delay sat a T-state later than
	// the table puts it. There were exactly as many, which is why the
	// cost of an OUT looked right while its phase was not.
	//
	// The port is latched at the start: A0 and the high byte have to
	// keep their values through a walk that outlives IORQ itself in the
	// four-delay case.
	reg [2:0] io_seq  = 3'd0;       // 0 = idle, else the delay's index
	reg       io_done = 1'b0;       // this cycle's walk is finished
	reg       io_a0   = 1'b0;
	reg       io_hic  = 1'b0;
	wire      io_start = io_cyc & ~io_done & (io_seq == 3'd0);

	always @(posedge clock) begin
		if (cpu_clken_gated == 1'b1) begin
			if (io_start == 1'b1) begin
				io_seq <= 3'd1;
				io_a0  <= cpu_a[0];
				io_hic <= io_hi_cont;
			end else if (io_seq == 3'd3) begin
				io_seq  <= 3'd0;
				io_done <= 1'b1;
			end else if (io_seq != 3'd0)
				io_seq <= io_seq + 3'd1;

			if (io_cyc == 1'b0)
				io_done <= 1'b0;
		end
	end

	wire [2:0] io_idx = io_start ? 3'd0 : io_seq;
	wire       io_ha0 = io_start ? cpu_a[0]   : io_a0;
	wire       io_hh  = io_start ? io_hi_cont : io_hic;
	// WHICH T-state each delay falls on, not just how many there are.
	// Taken straight off FUSE's periph.c:writeport(), which is
	//
	//   ula_contend_port_early:  if page contended, check;  then +1
	//   ula_contend_port_late:   if A0==0, check, +2
	//                            else if page contended, check,+1,
	//                                 check,+1, check
	//                            else +2
	//   then +1
	//
	// so the four rows fall out as:
	//
	//   page contended, A0=0 : T1, T2                 - C:1, C:3
	//   page contended, A0=1 : T1, T2, T3, T4         - C:1 four times
	//   page plain,     A0=0 : T2 only                - N:1, C:3
	//   page plain,     A0=1 : none                   - N:4
	//
	// The ULA-port check is the LATE one and belongs on T2. It used to
	// sit on T1 here, which is right for nothing and wrong for the one
	// case that matters most: OUT ($xxFE),A with the high byte outside
	// the contended page is the N:1,C:3 row, and it is what every demo
	// drawing the border does. A T-state early on that check draws the
	// delay from the wrong step of the 6,5,4,3,2,1,0,0 group.
	wire       io_point = (io_idx == 3'd0) ? io_hh :
	                      (io_idx == 3'd1) ? (io_hh | ~io_ha0) :
	                                         (io_hh & io_ha0);

	// The MREQ term is not optional either. Without it the address bus
	// alone asks for contention, and a Z80 leaves the last address on
	// the bus through the internal T-states that follow an access.
	wire cont_mem = ~io_cyc & cont_trigger & cont_addr;
	wire cont_io  = (io_start | (io_seq != 3'd0)) & io_point;
	// One window for both memory and IO. It is worth recording why,
	// because the opposite looks plausible: a real Z80 puts MREQ in T1
	// and IORQ in T2, so it seems as though the two would need windows a
	// T-state apart. They do not, because T80se raises MREQ a T-state
	// late (on the edge ending T1, so first visible in T2) and IORQ on
	// time - which lands both of them in T2 here, once T2Write=1 has
	// moved a write's onto the same edge as a read's.
	//
	// Measured, on this build, with a loop containing both a contended
	// read and a contended OUT so the two share a phase reference: both
	// follow the same rule on every sample with real statistics behind
	// it - read 5.8 where 6 is due and 0.0 where 0 is, IO 4.9 where 5 is
	// due and 4.0 where 4 is. Splitting the window was tried and put a
	// T-state of difference between them that the hardware does not
	// have.
	//
	// Memory and IO take their delay from windows a T-state apart now:
	// memory is charged against the machine cycle's own T1, IO against
	// IORQ, which a Z80 puts in T2. See the comment by CONTENTION_IO in
	// video.v - measured, IO was coming out a T-state short of the
	// published table at every phase, and that is the ONLY contention
	// path a border-drawing OUT goes through.
	wire contention = (vid_contention & cont_mem)
	                  | (vid_contention_io & cont_io);

	// Holding the CPU means withholding its clock enable here, which is
	// what Sizif does by holding clkcpu.
	assign cpu_clken_gated = cpu_clken & ~contention;

	// A write to the ULA port lands when the CPU is let go, not when
	// IORQ and WR go low.
	//
	// A real 48K stops the CPU's clock before the IO cycle's T2 edge, so
	// IORQ has not even been asserted while the CPU waits, and the
	// border changes after the wait: WoS's 48K reference puts the colour
	// at the end of the OUT minus three T-states. Here IORQ and WR are
	// already low throughout T2, and the wait is decided on the enable
	// that ends it - so the port used to take the value at the start of
	// T2 and the delay came afterwards, d T-states too early for a write
	// charged d. FUSE does the same (periph.c: writeport_internal sits
	// between ula_contend_port_early and _late), and so did we.
	//
	// It shows in exactly one place. T-state 14335 is the only one on
	// the line that is both the last border group before the picture
	// and charged the full six. esh2_48's black OUT (C),0 lands there,
	// and the real machine paints it six T-states later, inside the
	// picture where no border shows; we painted it at once, as an
	// eight-pixel dash on the first display line. Uncharged writes are
	// untouched: with no wait the value is taken at the same clock as
	// before.
	//
	// Set on each CPU enable, for the T-state that follows it: true when
	// the CPU will still be in T2 of an IO cycle whose T2 is charged, and
	// the enable ending that T2 will be withheld. The port waits while it
	// is true and takes the value in the first T-state that will not be.
	wire io_t2_next = (io_start & ~contention) | ((io_seq == 3'd1) & contention);
	reg  ula_io_held = 1'b0;
	always @(posedge clock) begin
		if (cpu_clken == 1'b1)
			ula_io_held <= io_t2_next & (io_hh | ~io_ha0)
			               & vid_contention_io_next;
	end

	// cpu_wait_n is driven by the arbiter further down.
	// F12 (PS/2 keyboard) or board button S2 triggers a plain NMI directly -
	// the T80 core only latches this on the falling edge internally
	// (see T80.v's NMI_s/OldNMI_n), so holding it doesn't re-trigger
	// A one-shot, not the level.
	//
	// NMI is edge-triggered, so a trigger that is already low when the
	// key is pressed produces nothing - and nmi_trigger sat low whenever
	// KEY[1] drifted, the board's buttons having had no pull-up until
	// now. On the board that read as the NMI working on the second or
	// third press and not the first. The pull-up is the fix; this is the
	// belt to its braces, and it also stops a held key from parking NMI
	// low across a whole run of instructions.
	//
	// 64 CPU T-states low: a Z80 needs the line held only until it
	// samples it, and 64 is comfortably longer than the longest
	// instruction plus any contention stall.
	reg        nmi_trig_d = 1'b0;
	reg  [6:0] nmi_cnt    = 7'd0;
	always @(posedge clock) begin
		nmi_trig_d <= nmi_trigger;
		if (nmi_trigger == 1'b1 && nmi_trig_d == 1'b0)
			nmi_cnt <= 7'd64;
		else if (nmi_cnt != 7'd0 && cpu_clken == 1'b1)
			nmi_cnt <= nmi_cnt - 7'd1;
	end
	assign cpu_nmi_n = (nmi_cnt != 7'd0) ? 1'b0 : 1'b1;

	// Keyboard
	// The keyboard is deliberately NOT reset by reset_n. F11 is the reset
	// key, and resetting the keyboard along with the machine cleared the
	// very register holding F11 down - so the reset tore itself down
	// again instead of staying asserted, and holding F11 could not work
	// the way holding the board's button does. It only resets with the
	// PLL now, which is also closer to how a real keyboard behaves: it
	// does not forget which keys are held just because the computer was
	// reset.
	keyboard kb (
		.CLK(clock),
		.nRESET(pll_locked),
		.PS2_CLK(PS2_CLK),
		.PS2_DATA(PS2_DATA),
		.A(cpu_a),
		.KEYB(keyb),
		.F11(key_f11),
		.F8(),
		.F12(key_f12),
		.F5(key_f5),
		.F6(key_f6),
		.F7(),
		.F9(),
		.F1(),
		.F2(),
		.F3(),
		.F4(),
		.F10(key_f10),
		.PRTSCR(),
		.SCROLL(),
		// Lost once already, taken out by a line-range delete meant for
		// the six trim keys either side of it. Without a driver
		// key_space is simply zero, so F11+Space never clears the ROM
		// slot flags and the machine cannot be brought back up on
		// DivMMC - which is exactly how it presented on the board.
		.SPACEKEY(key_space),
		.ROW_ANY(kb_row_any)
	);

	// ULA port
	ula_port ula (
		.CLK(clock),
		.nRESET(reset_n),
		.D_IN(cpu_do),
		.D_OUT(ula_do),
		// Not gated by psg_clken. That enable passes once every 16
		// clocks - once every two T-states - so a border write landed
		// on a two-T-state grid at best, and at worst was missed
		// entirely depending on where the CPU's T-states fell. Border
		// effects are written to this port at exact T-state positions,
		// which is why they came out wrong while everything else in the
		// frame was right. It is also the likely reason a reset
		// sometimes left the border black: the ROM's OUT setting it
		// white was simply dropped.
		//
		// The write is an idempotent register load, so letting it run
		// for the whole bus cycle is harmless. The first load waits out
		// any contention on the cycle's T2 - see ula_io_held - and
		// otherwise happens the moment IORQ and WR are both low.
		.ENABLE(ula_enable & ~ula_io_held),
		.nWR(cpu_wr_n),
		.BORDER_OUT(ula_border),
		.EAR_OUT(ula_ear_out),
		.MIC_OUT(ula_mic_out),
		.KEYB_IN(keyb),
		.EAR_IN(ula_ear_in)
	);

	// ULA video - native 15.625kHz (non scan-doubled) mode. Sync is
	// combined composite sync on VGA_HS (vid_hcsync_n); VGA_VS is held
	// high and unused, matching the classic RGB/SCART 15kHz convention
	// this timing was designed for. (The monitor sync theory was wrong -
	// the real bug was DivMMC paging into never-written SDRAM, see
	// esxdos_downloaded above.)
	video #(.OSD(0)) vid (
		.CLK(clock),
		.CLKEN(vid_clken),
		.MEM_CYC(vid_mem_sync),
		.nRESET(reset_n),
		.VGA(1'b0),   // the machine never leaves 15kHz
		.MACHINE(machine),
		.CONTENTION(vid_contention),
		.CONTENTION_IO(vid_contention_io),
		.CONTENTION_IO_NEXT(vid_contention_io_next),
		.INT_ADJ(12'sd0),
		.INT_VADJ(8'sd0),
		.CONT_ADJ(5'd0),
		.IO_ADJ(8'd0),
		// Measured against a real 48K with btime; the reasoning is in
		// main's ep4spectrum.v.
		.BORD_PHASE(4'd5),
		.BORD_DELAY(2'd2),
		.OSD_SPEED(2'd0),
		.OSD_EXT(1'b0),
		.OSD_POKE(1'b0),
		.OSD_ACTIVE(),
		.PORT_FF_ACTIVE(vid_port_ff_active),
		.PORT_FF_DATA(vid_port_ff_data),
		.VID_A(vid_a),
		// The registered byte the arbiter hands back, not the raw bus:
		// video's cycle is no longer at a predictable moment, so there
		// is no fixed instant at which the bus could be sampled.
		.VID_D_IN(vid_do),
		.nVID_RD(vid_rd_n),
		.nWAIT(vid_wait_n),
		.VID_REQ_STEP(vid_req_step),
		.VID_REQ_ACK(vid_req_ack),
		.VID_DATA_VALID(vid_data_valid),
		.VID_DATA_STEP(vid_data_step),
		.VID_REQ_GEN(vid_req_gen),
		.VID_DATA_GEN(vid_data_gen),
		.VID_STALE(vid_stale),
		.BORDER_IN(ula_border),

		// The CPU writing the screen, handed straight to video.v so it
		// can overtake the fetch that has already gone to memory. Only
		// $4000-$5FFF, which is where every machine here keeps the
		// screen the ULA is showing; the 128K's shadow screen, written
		// through $C000, is not covered and would need the paged bank
		// compared against the displayed one.
		.SCR_WR(ram_write & (cpu_a[15:13] == 3'b010)),
		.SCR_A(cpu_a[12:0]),
		.SCR_D(cpu_do),
		.FWD_HIT(),
		.R(vid_r_out),
		.G(vid_g_out),
		.B(vid_b_out),
		.nVSYNC(vid_vsync_n),
		.nHSYNC(vid_hsync_n),
		.nCSYNC(vid_csync_n),
		.nHCSYNC(vid_hcsync_n),
		.SCANLINE(vid_scanline),
		.nIRQ(vid_irq_n)
	);

	assign BEEP = 1'b0;

	// Which ROM has to be selected before ESXDOS's entry points count.
	//
	// The six of them are addresses in the 48K BASIC ROM - $0008 is the
	// API, $0038 the interrupt handler - so they only mean what ESXDOS
	// intends while that ROM is the one paged. The reference DivMMC says
	// exactly this, but as a flat rule, and a flat rule is wrong here
	// because our machines do not all have a ROM select:
	//
	//   built-in 48K image   no select at all, so always
	//   128K slot ROM        48 BASIC is bit 4 of $7FFD
	//
	// Applying the 128K rule to a 48K is what broke ESXDOS when this was
	// tried before: bit 4 is clear out of reset, so only the $0000 entry
	// ever armed and every dot command failed at $0008. Leaving it off
	// for a 128K running its own ROM is what came up in 48 BASIC instead
	// of the 128 menu - $0000 armed on the reset fetch and ESXDOS took
	// the machine before the menu ever ran.
	assign divmmc_entry_ok = divmmc_takeover ? 1'b1 :
		rom_from_sd ? page_rom_sel :
		                                            1'b1;

	// F10 switches the DivMMC automapper off and on, which is what the
	// switch on a real DivMMC board is for.
	//
	// It is needed to run a demo against a machine's own ROM at all.
	// BBG128 is the case that showed it: its snapshot carries
	// $7FFD = $30 and IM 1, so it runs on the ROM's $0038 handler with
	// 48 BASIC paged - which is exactly the condition that arms the
	// automapper. ESXDOS then pages in over the ROM every frame, inside
	// the handler the demo depends on. Loading the demo needs ESXDOS and
	// running it needs ESXDOS gone, and nothing but a switch can be both.
	//
	// A block of its own because it needs the reset, and the block the
	// other keys are edge-detected in has none. Re-armed by reset
	// deliberately: a machine that can be left with no way back to
	// ESXDOS short of a power cycle is a machine that will be. Nothing
	// is lost by that - a demo is started with RANDOMIZE USR, not by
	// resetting into it.
	always @(posedge clock or negedge reset_n) begin
		if (reset_n == 1'b0) begin
			divmmc_armed    <= 1'b1;
			key_f10_d       <= 1'b0;
			divmmc_takeover <= 1'b0;
			key_f12_d       <= 1'b0;
		end else begin
			key_f10_d <= key_f10;
			if (key_f10 == 1'b1 && key_f10_d == 1'b0)
				divmmc_armed <= ~divmmc_armed;
			// F12 means "give me ESXDOS", and this makes it mean
			// exactly that.
			//
			// Without it a 128K sitting in its menu ROM has DivMMC's
			// entry points shut. Cleared by reset.
			key_f12_d <= key_f12;
			if (key_f12 == 1'b1 && key_f12_d == 1'b0)
				divmmc_takeover <= 1'b1;
		end
	end

	// DIVMMC interface - wired straight to the SD card module pins. See
	// file header comment: the ESXDOS ROM is copied into SDRAM at boot,
	// so this is live as soon as an SD card is present.
	divmmc dmmc (
		.clk(clock),
		.reset_n(reset_n),
		.clken(psg_clken),
		.enable(divmmc_enable),
		.beta_owns_3d(1'b0),
		.stand_down(divmmc_down),
		.entry_ok(divmmc_entry_ok),
		.a(cpu_a),
		.wr_n(cpu_wr_n),
		.rd_n(cpu_rd_n),
		.mreq_n(cpu_mreq_n),
		.m1_n(cpu_m1_n),
		.din(cpu_do),
		.dout(divmmc_do),
		.paged_in(divmmc_paged_in),
		.sram_page(divmmc_sram_page),
		.mapram(divmmc_mapram),
		.conmem(divmmc_conmem),
		.sd_cs(divmmc_cs),
		.sd_sck(divmmc_sclk),
		.sd_mosi(divmmc_mosi),
		.sd_miso(divmmc_miso),
		.wait_n(divmmc_wait_n)
	);
	assign SD_CS   = divmmc_cs;
	assign SD_SCK  = divmmc_sclk;
	assign SD_MOSI = divmmc_mosi;
	assign divmmc_miso = SD_MISO;

	// Asynchronous reset
	// System is reset by the board's reset button or PLL being out of lock

	// delay reset so sdram can be initialized etc. especially clearing the
	// divmmc ram after esxdos upload needs some time (9.3ms)
	// F8 (PS/2 keyboard) or board button S1 resets the computer, in
	// addition to the board's own RESET_BTN. Also held while the ESXDOS
	// ROM is still being copied into SDRAM (boot_copy_active below) so the
	// CPU can never page DivMMC in before that content is valid - the very
	// first instruction fetch after reset (address 0x0000) is one of
	// divmmc.v's auto-page-in trap addresses.
	wire reset_cond = (pll_locked == 1'b0) || (RESET_BTN == 1'b0) || (key_f11 == 1'b1) || (KEY[0] == 1'b0) || (boot_copy_active == 1'b1) || (boot_zero_active == 1'b1);
	reg [24:0] reset_cnt = 25'd32000000;
	always @(posedge clock) begin
		if (reset_cond) begin
			if (reset_cnt < 25'd280000)
				reset_cnt <= 25'd280000;
		end else begin
			if (reset_cnt != 25'd0)
				reset_cnt <= reset_cnt - 25'd1;
		end
	end

	// make sure cpu runs synchronous to bus state machine
	always @(posedge clock) begin
		if (cpu_clken == 1'b1) begin
			if (reset_cnt == 25'd0)
				reset_n <= 1'b1;
			else
				reset_n <= 1'b0;
		end
	end

	// Address decoding.  Z80 has separate IO and memory address space
	// IO ports (nominal addresses - incompletely decoded):
	// 0xXXFE R/W = ULA
	// 0x7FFD W   = 128K paging register
	// 0x67, 0x6F = ZX3D accelerator, decoded in zx3d.v
	// 0xXXEX R/W = DIVMMC interface
	assign ula_enable = (~cpu_ioreq_n) & cpu_m1_n & ~cpu_a[0]; // all even IO addresses
	assign kempston_enable = (~cpu_ioreq_n) & cpu_m1_n & ~cpu_a[7] & ~cpu_a[6] & ~cpu_a[5] & cpu_a[4] & cpu_a[3] & cpu_a[2] & cpu_a[1] & cpu_a[0];
	// With F10 standing DivMMC down its ports go too, not just the
	// automapper: a switched-off interface is one that is not there.
	// ttst48's test 35 is what showed it. Its loop does OUT (C),r with
	// every value of C in turn, and at C = $E3 that is $E3 written to
	// the control port - CONMEM and the set-only MAPRAM. With the port
	// live the latch took it while the memory map ignored it, and
	// pressing F10 again brought ESXDOS back in over the ROM on a
	// control byte nobody had meant to write. Without F10 the same OUT
	// pages ESXDOS in at once and the machine goes down, exactly as it
	// would with a real DivMMC plugged in.
	assign divmmc_enable = esxdos_downloaded[1] & ~divmmc_down & (~cpu_ioreq_n) & cpu_m1_n & cpu_a[7] & cpu_a[6] & cpu_a[5] & ~cpu_a[4] & cpu_a[0];

	// --- ROM loader channel ------------------------------------------
	//
	// The channel is main's whole, all four slots of it, so that the same
	// .romload works here unchanged. Only slot 0, the 128K ROM, is ever
	// run on this branch; the rest are loaded and not used.
	//
	// 128K and Pentagon ROM images come off the SD card, read by ESXDOS,
	// which already has the FAT drivers - none of that belongs in logic.
	// What the hardware provides is a way in, and it is deliberately NOT
	// a writable ROM window: 0x0000-0x3FFF stays unwritable from the
	// memory map at all times, with no enable bit, so a program cannot
	// overwrite the ROM it is executing from. Bytes arrive through a port
	// instead.
	//
	//   0x9B write : [1:0] slot, [2] reset counter, [3] mark filled,
	//                [4] clear filled
	//   0x9B read  : [3:0] the filled flags
	//   0x9F write : one byte, the counter steps on its own
	//
	// Ports chosen clear of everything already decoded: A0=1 keeps them
	// off the ULA, A1=1 off the AY and the paging register, A4=1 off
	// DivMMC's 1110 group, and neither is 0x1F.
	//
	// Live only while DivMMC's memory is mapped in, which is where the
	// loader runs - romload is a dot command, executing at $2000 in
	// DivMMC RAM. Everywhere else the two ports do not exist, as on the
	// machines being copied. They used to answer any program, and
	// ttst48's test 35 found it: its loop does OUT (C),r and IN r,(C)
	// through every value of C, so at $9B it wrote $9B to the control
	// port - slot 3, and clear its filled flag - and at $9F it wrote a
	// byte into the disk image and stepped the counter. Each of those
	// is an SDRAM access the CPU waits on, so the test also lost
	// T-states it has no reason to lose.
	wire romld_live       = esxdos_downloaded[1] & divmmc_maps;
	wire romld_ctl_enable = romld_live & (~cpu_ioreq_n) & cpu_m1_n & (cpu_a[7:0] == 8'h9b);
	wire romld_dat_enable = romld_live & (~cpu_ioreq_n) & cpu_m1_n & (cpu_a[7:0] == 8'h9f);
	wire romld_write      = romld_dat_enable & ~cpu_wr_n;
	// Slot 3 is a disk image, not a ROM, and it goes in the RAM half of
	// SDRAM rather than the ROM half: a .trd is 640K and the ROM half has
	// only the gap between the slots and DivMMC. Based at $40000 so a
	// 768K image still fits inside twenty bits of address.
	wire disk_slot        = (romld_slot == 2'd3);
	// Reading the data port hands back the byte the counter is pointing
	// at, and steps it, so software can read a slot back and compare it
	// with the file it came from. Everything up to here was verified in
	// simulation and the board still would not boot from a slot, which
	// left one thing nobody could see: what 32768 writes actually put
	// there. Now it can be measured on the board instead of guessed at.
	wire       romld_read       = romld_dat_enable & ~cpu_rd_n;

	// Where each slot sits in rom_addr space. Bit 19 is DivMMC's and
	// every base here leaves it clear, so the two cannot overlap by
	// construction rather than by arithmetic.
	//
	//   slot 0  128K/+2    rom_addr 0x00000  32K   2 banks
	//   slot 1  Pentagon   rom_addr 0x10000  64K   4 banks
	//   slot 2  +2A/+3     rom_addr 0x20000  64K   4 banks
	//   slot 3  disk image - not here, it goes through cpu_addr
	//
	// Slot 2 was TR-DOS and is the +2A/+3's now. TR-DOS stopped being a
	// slot of its own when the Pentagon image became one 64K file with
	// TR-DOS as its bank 1, and what was left behind was worse than
	// unused: slot_base put it at 0x10000, which is where the Pentagon
	// image starts, so anything written to it landed on top of Pentagon.
	//
	// The old slot_base function is gone with it. It expressed a base in
	// units of 32K, and two of the three slots are 64K now, so the units
	// no longer fit the thing they were measuring.

	reg [19:0] romld_cnt       = 20'd0;
	reg [3:0]  rom_slot_filled = 4'b0000;
	reg        romld_wr_d      = 1'b0;
	always @(posedge clock or negedge reset_n) begin
		if (reset_n == 1'b0) begin
			romld_slot      <= 2'd0;
			romld_drive     <= 2'd0;
			romld_cnt       <= 20'd0;
			romld_wr_d      <= 1'b0;
		end else begin
			// Not gated by the CPU clock enable, for the same reason as
			// the filled flags: the port, the data and WR hold for the
			// whole OUT, so acting on every clock of it is idempotent,
			// while waiting for an enable pulse made it depend on where
			// a contention stall happened to fall. A ROM survived that
			// because a miscount only shifts one image; a disk image is
			// hundreds of blocks and a single miscounted byte moves
			// every sector after it.
			if (romld_ctl_enable == 1'b1 && cpu_wr_n == 1'b0) begin
				romld_slot <= cpu_do[1:0];
				// Bits 6-5 pick which drive the disk slot writes to,
				// so the loader can put the boot image in A and lay a
				// blank TR-DOS filesystem on B, C and D.
				romld_drive <= cpu_do[6:5];
				if (cpu_do[2] == 1'b1) romld_cnt <= 20'd0;
			end
			// Stepped when the write ENDS, not while it is asserted: the
			// CPU is held through the arbiter's grant and the level would
			// otherwise count the same byte several times over.
			romld_wr_d <= romld_write | romld_read;
			if (romld_wr_d == 1'b1 && (romld_write | romld_read) == 1'b0)
				romld_cnt <= romld_cnt + 20'd1;
		end
	end

	// A machine reads its ROM out of SDRAM only once its slot says it has
	// been filled. Unfilled, it falls back to the 48K image in block RAM -
	// which is the behaviour before any of this existed, so a card with no
	// ROM files on it still boots and can print the error saying so.
	// The filled flags get a block of their own, with NO reset in it.
	//
	// They have to survive a reset: switching machine and pressing reset
	// is how a loaded ROM is brought up, and a slot that forgot it was
	// loaded would send the CPU into an empty window at the very moment
	// it starts. They used to live in the block above with the async
	// reset, simply left out of its reset branch - which means "hold" to
	// a simulator but leaves synthesis free to clear them with everything
	// else in the block. That is exactly what split the board from the
	// model: in simulation the flags were forced and stayed set, so the
	// machine booted its slot; on the board they cleared on the reset that
	// was supposed to bring the new ROM up, rom_sd_ready went to zero with
	// them, and the 48K image came back instead.
	//
	// Cleared only by reconfiguring the FPGA - a power cycle - which is
	// the documented way back to ESXDOS.
	// Reset with SPACE held forgets the loaded slots, which lets DivMMC
	// come back up. Without it, loading the images was a one-way door:
	// the flags survive a reset by design, so every reset afterwards came
	// up on the slot ROM with the automapper stood down, and only a power
	// cycle got ESXDOS back.
	//
	// The write is NOT gated by the CPU clock enable. IORQ, WR, the port
	// address and the data all stay put for the whole of the OUT's bus
	// cycle, so setting the same bit on every clock of it is idempotent -
	// while gating on the clock enable made the one bit that decides
	// which ROM the machine boots depend on where a contention stall
	// happened to fall. That is a coin toss, not a decode.
	always @(posedge clock) begin
		if (key_f11 == 1'b1 && key_space == 1'b1)
			rom_slot_filled <= 4'b0000;
		else if (romld_ctl_enable == 1'b1 && cpu_wr_n == 1'b0) begin
			if (cpu_do[3] == 1'b1) rom_slot_filled[cpu_do[1:0]] <= 1'b1;
			if (cpu_do[4] == 1'b1) rom_slot_filled[cpu_do[1:0]] <= 1'b0;
		end
	end

	wire       rom_sd_ready = mem128 & rom_slot_filled[0];

	// Which ROM the machine runs can only change across a reset.
	//
	// It used to follow rom_sd_ready directly, and that swapped the ROM
	// out from under whatever was executing. The loader marks the Pentagon
	// slot filled while it is still running, and Pentagon is the power-up
	// machine, so the swap happened mid-command - and since the interrupt
	// handler lives in the ROM at $0038, the very next frame vectored into
	// a different ROM's handler. The screen filled with rubbish there and
	// then. The dot command itself survived because it executes at $2000
	// in DivMMC RAM, which is why it could still finish printing.
	//
	// Held in the reset branch, so it tracks while reset is asserted and
	// freezes when it lifts: load the images, pick the machine, press
	// reset, and the new ROM is what comes up.
	// Clocked, not asynchronous. Written the obvious way -
	//
	//   always @(posedge clock or negedge reset_n)
	//       if (reset_n == 1'b0) rom_from_sd <= rom_sd_ready;
	//
	// it assigns a SIGNAL in the asynchronous reset branch rather than a
	// constant, which is outside the pattern synthesis recognises.
	// ModelSim runs it exactly as intended and Quartus inferred a latch
	// from it (Warning 10240), on combinational feedback with no timing
	// closed - and the board went back to filling the screen with rubbish
	// while simulation stayed clean. The clock does not stop during
	// reset, so a plain clocked register does the same job properly.
	// Only on reset, and re-evaluating it on a machine change was tried
	// and is wrong: it swaps the ROM under whatever is running, the next
	// frame vectors into a different ROM's $0038, and switching machines
	// while DivMMC is initialising hangs the board. The rule stands -
	// load the images, pick the machine, press reset.
	always @(posedge clock) begin
		if (reset_n == 1'b0)
			rom_from_sd <= rom_sd_ready;
	end

	generate
	if (MODEL != 2) begin : addr_decode_128k
		// A0 is not part of this decode on real hardware. A 128K
		// answers on A15 and A1 clear and nothing else, so $7FFC
		// reaches the paging register just as $7FFD does - and because
		// $7FFC has A0 clear it reaches the ULA at the same moment, so
		// a single OUT sets the border and the displayed screen
		// together. scroll17-128 scrolls its text exactly that way: a
		// run of OUTI to $7FFC whose data byte carries the border
		// colour in bits 2:0 and the screen select in bit 3. Requiring
		// A0 here dropped every one of those writes, so the border half
		// of the effect appeared and the raster half did not.
		//
		// The 48K keeps the old decode. Its paging register is wired up
		// but has no effect (see page_ram_sel), bar bit 4 reaching the
		// DivMMC through page_rom_sel - and a real 48K has no paging
		// port at all, so widening what it answers to could only invent
		// behaviour that machine never had.
		assign page_enable = (~cpu_ioreq_n) & cpu_m1_n
		                     & ~(cpu_a[15] | cpu_a[1])
		                     & (mem128 | cpu_a[0]);
	end
	endgenerate

	// ROM is enabled between 0x0000 and 0x3fff
	assign rom_enable = (~cpu_mreq_n) & ~(cpu_a[15] | cpu_a[14]);
	// RAM is enabled for any memory request when ROM isn't enabled
	assign ram_enable = (~cpu_mreq_n) & ~rom_enable;

	generate
	if (MODEL != 2) begin : ram_page_map
		// The selectable bank at $C000, and 5 / 2 below it.
		assign ram_page = (cpu_a[15:14] == 2'b11) ? page_ram_sel :
		                  {cpu_a[14], cpu_a[15:14]};
	end
	endgenerate

	// Latch SDRAM data at the end of the CPU's memory cycle.
	//
	// This used to be `always @(negedge cpu_cycle)`, i.e. clocked by a
	// logic-generated signal on ordinary routing. TimeQuest does not
	// recognise cpu_cycle as a clock at all (the design's clock list holds
	// only CLOCK_50 and the two PLL outputs), so that register's timing
	// was never analysed and its skew came out differently on every
	// build - which is exactly the behaviour seen on the board, where two
	// builds differing only in which signal drove an LED behaved
	// completely differently. Clocking it from the real 28MHz clock and
	// instant while putting the path under proper timing analysis.
	// Captured one clock after the end of the CPU's slot, not on the edge
	// itself: sdram_ep4ce.v now latches read data internally at its q==0,
	// which lands just after cpu_cycle has already fallen. Sampling on
	// the falling edge therefore picked up the *previous* transaction's
	// byte - on the board that showed as the CPU fetching a constant
	// wrong value and spinning on address 0000 forever, with opcode
	// fetches still happening (so not a reset).
	assign ram_addr = {3'b000, ram_page, cpu_a[13:0]};

	// Moved above the arbiter, which reads ram_write: Quartus
	// accepts use-before-declaration, ModelSim does not.
	wire divmmc_lo_write = 1'b0;
	wire divmmc_hi_write = ~(divmmc_conmem & divmmc_mapram &
		~divmmc_sram_page[3] & ~divmmc_sram_page[2] &
		divmmc_sram_page[1] & divmmc_sram_page[0]);
	wire divmmc_write = (~cpu_a[13] & divmmc_lo_write) |
		(cpu_a[13] & divmmc_hi_write);
	// DivMMC's automapper stands down while the machine is running a ROM
	// out of a slot.
	//
	// It traps the reset fetch at $0000, and the trace says it wins it
	// outright: the first fetch after reset reads $0000 with paged_in
	// clear, and by the second the DivMMC page is in and the CPU is off
	// into ESXDOS. A loaded Pentagon or 128K image therefore never got
	// control at all, which is why every attempt on the board ended up in
	// the 48K BASIC no matter what had been loaded.
	//
	// The two cannot both own the reset vector, and once an image has
	// been loaded and the machine deliberately switched to it, that image
	// is what the user asked to run - ESXDOS has already done its job of
	// fetching it off the card. It comes back on a power cycle, which
	// clears the slot flags; a plain reset does not, so switching machine
	// and resetting brings the loaded ROM up rather than ESXDOS again.
	// All three machines keep DivMMC while running their own ROM, which
	// is how the real machines behave, and the entries are gated instead
	// of the whole device - see divmmc_entry_ok. What stops DivMMC
	// winning the reset fetch above is that gate: out of reset the ROM
	// select is clear on every machine, so $0000 is not an entry, and the
	// loaded image gets control.
	//
	// F10 is the way to put DivMMC out of the way once a program is
	// loaded, which some of them need: a demo running IM 1 on the ROM
	// handler with 48 BASIC paged meets the automapper at $0038 every
	// frame otherwise.

	wire ext_ram_write = (rom_enable & esxdos_downloaded[1] & divmmc_maps & divmmc_write) & ~cpu_wr_n;
	wire int_ram_write = ram_enable & ~cpu_wr_n;
	assign ram_write = int_ram_write | ext_ram_write | romld_write;

	// ---------------------------------------------------------------
	// CPU/video SDRAM arbiter, after zx-sizif-512's ram_arbiter
	// (cpld/rtl/mem.sv).
	//
	// The old scheme nailed the CPU to one fixed SDRAM cycle per
	// 16-count window (counters 9-12) and gave video everything else.
	// That is not a bandwidth problem - a group of 8 pixels spans 8
	// SDRAM cycles and video only needs 2 of them - it is a rigidity
	// problem: an access that becomes ready just after counter 12 has
	// to sit out a whole window, and clocks.v papered over it with a
	// blanket wait state on every memory access. That cost ~0.15% of
	// the CPU's T-states, which is exactly what stops Pentagon demos
	// keeping time.
	//
	// Sizif inverts the priority: the CPU is served first and video
	// yields, because video asks far enough ahead that being pushed
	// back a cycle still leaves its data in time. Video therefore can
	// no longer read the bus at a fixed moment - it is handed its byte
	// with a data-valid strobe whenever the cycle happens to land.
	//
	// The step tag travels with the transaction rather than being read
	// from video's current state at capture time. Video has usually
	// moved on to its next request by then, and reading its live state
	// is what corrupted several earlier attempts at this.
	localparam OWN_NONE = 2'd0;
	localparam OWN_CPU  = 2'd1;
	localparam OWN_VID  = 2'd2;

	reg  [1:0]  cur_own  = OWN_NONE;   // owner of the cycle in flight
	reg  [1:0]  prev_own = OWN_NONE;   // owner of the cycle just finished
	reg  [22:0] cpu_addr_held = 23'd0;
	reg  [18:0] vid_addr_held = 19'd0;
	reg         cur_vid_step = 1'b0;
	reg         prev_vid_step = 1'b0;
	reg         cur_vid_gen = 1'b0;
	reg         prev_vid_gen = 1'b0;
	reg         cpu_served = 1'b0;
	reg         cpu_oe_held = 1'b0;
	reg         cpu_we_held = 1'b0;
	reg  [7:0]  cpu_di_held = 8'd0;
	reg         slot_tick_d = 1'b0;
	reg         slot_tick_d2 = 1'b0;

	// A request the CPU has made and that has not been answered yet.
	// esxdos_downloaded gates the DivMMC ROM because before the boot
	// copy has run there is nothing in SDRAM to fetch.
	wire cpu_needs_sdram = ram_enable |
		(rom_enable & divmmc_maps & esxdos_downloaded[1]) |
		(rom_enable & rom_from_sd);
	// The loader's port write is served by the same arbiter as a memory
	// cycle - it is a write to SDRAM like any other, and the CPU is held
	// on WAIT until it is granted, exactly as it would be for a store.
	wire cpu_mem_active  = ((~cpu_mreq_n) & ((~cpu_rd_n) | (~cpu_wr_n)) & cpu_needs_sdram)
	                       | romld_write | romld_read;
	// A CPU cycle is in flight while either the cycle running now or
	// the one that just ended belongs to the CPU - its answer only
	// lands two clocks after that cycle finishes.
	//
	// This was a separate flag, set at the grant and cleared when
	// prev_own said CPU. prev_own is the previous cycle's owner, so two
	// CPU cycles back to back cleared the flag two clocks after it was
	// set, while its own cycle was still running: the CPU could then be
	// granted again on top of an unfinished cycle, overwriting the held
	// address, and the answer was never credited. The request stayed up
	// with WAIT_n low and the CPU stopped for good - which is what the
	// board showed, 2511: waiting, with a request active and nothing
	// else holding it.
	wire cpu_inflight = (cur_own == OWN_CPU) | (prev_own == OWN_CPU);
	// A watchdog on top of that.
	//
	// The board still shows a request left outstanding with WAIT_n low
	// and the CPU stopped for good, so a way to deadlock remains that I
	// have not found by reading, and simulation does not reach it - the
	// workload there is far too thin. Rather than keep guessing on
	// hardware, a request that has waited more than sixteen cycle
	// boundaries is granted regardless.
	//
	// This is a backstop, not an explanation: it costs nothing when
	// things are healthy - a request is normally served within two
	// boundaries - and it keeps the machine running while the cause is
	// found.
	reg [4:0] cpu_stall_cnt = 5'd0;
	always @(posedge clock) begin
		if (cpu_mem_active == 1'b0 || cpu_served == 1'b1)
			cpu_stall_cnt <= 5'd0;
		else if (slot_tick == 1'b1 && cpu_stall_cnt != 5'd31)
			cpu_stall_cnt <= cpu_stall_cnt + 5'd1;
	end
	wire cpu_overdue = (cpu_stall_cnt >= 5'd16);

	wire cpu_wants = cpu_mem_active & ~cpu_served & (~cpu_inflight | cpu_overdue);
	wire vid_wants = ~vid_rd_n;

	wire [1:0] next_own = cpu_wants ? OWN_CPU :
	                      vid_wants ? OWN_VID : OWN_NONE;

	always @(posedge clock) begin
		slot_tick_d    <= slot_tick;
		slot_tick_d2   <= slot_tick_d;
		vid_data_valid <= 1'b0;
		vid_req_ack    <= 1'b0;

		if (slot_tick == 1'b1) begin
			prev_own      <= cur_own;
			prev_vid_step <= cur_vid_step;
			prev_vid_gen  <= cur_vid_gen;
			cur_own       <= next_own;
			// Hold the address for the whole cycle. sdram_ep4ce.v opens
			// the row at the start and selects the column three clk56
			// later, so an address that moves underneath it splits one
			// transaction across two different locations.
			if (next_own == OWN_CPU) begin
				cpu_addr_held <= cpu_addr;
				// The control signals are held for the whole cycle for
				// the same reason as the address: sdram_ep4ce.v opens
				// the row at q==0 but issues the read or write at
				// q==3, from whatever oe/we say at that moment. Live
				// signals that change in between turn one transaction
				// into half of two.
				cpu_oe_held   <= ((~cpu_mreq_n) & (~cpu_rd_n)) | romld_read;  // a slot read-back is an IO cycle, so mreq_n is high
				cpu_we_held   <= ram_write;
				cpu_di_held   <= cpu_do;
			end
			if (next_own == OWN_VID) begin
				vid_addr_held <= vid_addr;
				cur_vid_step  <= vid_req_step;
				cur_vid_gen   <= vid_req_gen;
				vid_req_ack   <= 1'b1;
			end
		end

		// Two clocks after the boundary the finished cycle's byte has
		// been registered inside sdram_ep4ce.v and is stable on
		// sdram_do. This is the same instant the previous fixed-slot
		// design captured at, just reached by counting from the cycle
		// boundary instead of from a cpu_cycle edge.
		if (slot_tick_d2 == 1'b1) begin
			if (prev_own == OWN_CPU) begin
				mem_do <= sdram_do;
				// Sizif's cpu_read_misaddress: only answer the request
				// if the CPU is still asking about the address the
				// cycle actually fetched. Without this the answer can
				// be credited to a later access - after a write to X,
				// a read of X straight afterwards took the write
				// cycle's leftovers.
				// Overdue accepts the answer whatever the address says.
				// Granting alone was not enough: serving is only
				// credited on an address match, so if that match never
				// comes the request waits for ever however many cycles
				// it is given - which is what the board shows, a CPU
				// executing nothing with the interrupt arriving at its
				// own pin and no way to take it.
				if (cpu_addr_held == cpu_addr || cpu_overdue == 1'b1)
					cpu_served <= 1'b1;
			end
			if (prev_own == OWN_VID) begin
				vid_do         <= sdram_do;
				vid_data_valid <= 1'b1;
				vid_data_step  <= prev_vid_step;
				vid_data_gen   <= prev_vid_gen;
			end
		end

		// The request going away retires its answer with it, so nothing
		// is ever carried over into the next access.
		if (cpu_mem_active == 1'b0) begin
			cpu_served   <= 1'b0;
		end
	end

	// The CPU runs at a steady 3.5MHz and is held only while its own
	// data is genuinely outstanding.
	assign cpu_wait_n = ~(cpu_mem_active & ~cpu_served);

	// What T80 is actually given: held by the arbiter or by an in-flight
	// DivMMC SPI transfer, whichever wants it.
	assign cpu_wait_all_n = cpu_wait_n & divmmc_wait_n;

	// The 3D accelerator, hung off the CPU's pins as it would be off the
	// edge connector. See zx3d.v.
	wire       zx3d_oe;
	// CLK as the connector carries it: up at the start of a T-state, down
	// half way through, and not up again until the ULA lets it.
	reg  [2:0] zclk_cnt = 3'd0;
	always @(posedge clock)
		if (cpu_clken_gated == 1'b1) zclk_cnt <= 3'd4;
		else if (zclk_cnt != 3'd0)   zclk_cnt <= zclk_cnt - 3'd1;
	zx3d u_zx3d (
		.clk(clock),
		.reset_n(reset_n),
		.a(cpu_a[7:0]),
		.d_in(zx3d_own ? mem_do : z80_do),
		.d_out(zx3d_do),
		.d_oe(zx3d_oe),
		.iorq_n(cpu_ioreq_n),
		.m1_n(cpu_m1_n),
		.rd_n(cpu_rd_n),
		.wr_n(cpu_wr_n),
		.zclk(zclk_cnt != 3'd0),
		.int_n(cpu_irq_n),
		.busak_n(cpu_busack_n),
		.busrq_n(cpu_busreq_n),
		.own(zx3d_own),
		.ma(zx3d_ma),
		.mmreq_n(zx3d_mreq_n),
		.mwr_n(zx3d_wr_n),
		.mrd_n(zx3d_rd_n),
		.ca(zx3d_ca), .cd(zx3d_cd), .cwe(zx3d_cwe),
		.ba(zx3d_ba), .bq(boot_copy_rom_do)
	);

	// CPU data bus mux
	assign cpu_di =
		// System RAM
		(ram_enable == 1'b1) ? mem_do :
		// DIVMMC memory mapped into ROM area
		((rom_enable == 1'b1) && (divmmc_maps == 1'b1) && (esxdos_downloaded[1] == 1'b1)) ? mem_do :
		// a machine ROM loaded from the card lives in SDRAM too
		((rom_enable == 1'b1) && (rom_from_sd == 1'b1)) ? mem_do :
		// the loader's status, so software can tell a missing file from
		// a loaded one before it switches machine
		(romld_read == 1'b1) ? mem_do :
		(romld_ctl_enable == 1'b1) ? {4'b0000, rom_slot_filled} :
		// Internal ROM
		(rom_enable == 1'b1) ? rom_do :
		// IO ports
		(ula_enable == 1'b1) ? ula_do :
		// Every port in the group reads back, not just $EB.
		//
		// Restricting it to the data register was a fidelity change with
		// nothing behind it, and it sits in the DivMMC path - which is
		// the path the Spectrum machines use for the card, while
		// Pentagon uses the Z-Controller. That is exactly how the fault
		// presented: .browse working on Pentagon and on nothing else.
		(divmmc_enable == 1'b1) ? divmmc_do :
		(zx3d_oe == 1'b1) ? zx3d_do :
		// map kempston joystick port - no joystick hardware on this board, idle
		(kempston_enable == 1'b1) ? 8'b00000000 :
		// The floating bus on port 0xFF. A read of an unattached port
		// picks up whatever the ULA is fetching, which programs use to
		// find where the raster is.
		((~cpu_ioreq_n) && (cpu_m1_n == 1'b1) && (cpu_a[7:0] == 8'hFF)
		 && (vid_port_ff_active == 1'b1))
			? vid_port_ff_data :
		// Idle bus
		8'b11111111;

	generate
	if (MODEL == 0) begin : rom_48k
		// DivMMC low mapping (0x0000 - 0x1fff)
		assign divmmc_lo_addr = ((divmmc_conmem == 1'b1) || (divmmc_mapram == 1'b0)) ?
			{6'b000000, cpu_a[12:0]} : {6'b010011, cpu_a[12:0]};

		// DivMMC hi mapping (0x2000 - 0x3fff)
		assign divmmc_hi_addr = {2'b01, divmmc_sram_page, cpu_a[12:0]};

		// DivMMC mapping
		assign divmmc_addr = (cpu_a[13] == 1'b0) ? divmmc_lo_addr : divmmc_hi_addr;

		// 48K, with DivMMC paged in over the ROM address space (0x0000-0x3fff)
		// when active - unlike stock 48K hardware, the trap logic in
		// divmmc.v works from the raw address bus regardless of ROM content.
		// Gated on esxdos_downloaded so this can't page into SDRAM before
		// the ESXDOS ROM copy (see boot_copy_* above) has actually finished.
		assign rom_addr =
			// The loader's write goes FIRST, ahead of the DivMMC mapping.
			//
			// It used to sit below it, and that was silently fatal: a dot
			// command runs with DivMMC paged in, so every byte it sent to
			// the port was addressed as DivMMC RAM instead of as the slot
			// - which is exactly the memory the command itself is
			// executing from. It overwrote its own code and ESXDOS's
			// workspace from the first byte, and being SDRAM the damage
			// survived a reset.
			//
			// The same two lines typed at the BASIC prompt worked
			// perfectly, because there DivMMC is not paged in and the
			// slot address won. That difference is what identified it.
			// romld_cnt[14:0], not romld_cnt.
			//
			// rom_addr is 20 bits and a slot is 32K, so the counter
			// contributes fifteen of them. Written with the whole 20-bit
			// counter the concatenation came to twenty-five bits, and
			// Verilog trims a too-wide value from the TOP - so
			// slot_base fell off the front and every slot was written at
			// address zero, one image on top of the last. Reads still
			// used the proper base, so the 128K slot came back holding
			// whatever had been written there last and the Pentagon and
			// TR-DOS slots came back holding nothing at all. No warning,
			// no error: the widths just quietly did not add up.
			//
			// The counter is 20 bits wide because the disk image needs
			// that reach, and the disk slot takes its own path through
			// cpu_addr rather than this one.
			// The Pentagon slot is 64K now and takes sixteen bits of the
			// counter; the others are 32K and take fifteen.
			// Sixteen bits of counter for the two 64K slots, fifteen
			// for the 32K one - the width has to match the slot or the
			// concatenation does not come to twenty bits, and Verilog
			// trims a too-wide value from the TOP, taking the base off
			// the front. That is what once wrote all three images at
			// address zero, one on top of the last.
			(romld_write | romld_read) ?
				((romld_slot == 2'd1) ? {4'd1, romld_cnt[15:0]} :
				 (romld_slot == 2'd2) ? {4'd2, romld_cnt[15:0]} :
				                        {5'd0, romld_cnt[14:0]}) :
			((esxdos_downloaded[1] == 1'b1) && (divmmc_maps == 1'b1)) ? {2'b11, divmmc_addr[17:0]} :
			// Otherwise access the internal ROM
			// a loaded 128K image, 32K via page_rom_sel
			rom_from_sd ? {5'd0, page_rom_sel, cpu_a[13:0]} :
			{6'b000000, cpu_a[13:0]};
	end
	endgenerate



	// first 1MB of sdram are used as ram, second 1MB sdram are used as rom
	// Both halves are combinational now. Holding the address still for
	// the whole of the SDRAM RAS->CAS sequence is the arbiter's job -
	// it captures cpu_addr into cpu_addr_held when it grants the cycle -
	// and doing it here as well only made the address the arbiter
	// captured a stale one.
	// The disk image lives in the ROM half, not the RAM half.
	//
	// It used to sit at $40000 with the RAM, which is Spectrum RAM banks
	// 16 to 55 - precisely the memory a 1024K RAM disk wants. The two
	// cannot share it, and the RAM disk is what Proteus needs somewhere
	// to copy an image to. So the image moves out and the whole megabyte
	// of RAM goes back to the machine.
	//
	// rom_addr $14000 is the first free address above the three ROM
	// slots, and DivMMC starts at $80000, so there are 432K here. That is
	// plenty: slot 3 only ever holds the boot image now - anything else
	// Proteus loads goes to its RAM disk, not through here.
	// The four drives live above the old two megabytes, a megabyte apart.
	//
	// The chip is 8MB - sdram_ep4ce.v decodes addr[22:0], four banks of
	// 4096 rows by 256 columns of 16 bits - and we were using a quarter
	// of it. Squeezing drives into what was left below DivMMC gave one
	// full disk and 16K of change; there was no room for C and D at any
	// useful size, and shrinking them all to fit would have been the
	// wrong trade.
	//
	// So cpu_addr goes from 21 bits to 23 and the drives go to $200000,
	// one megabyte of stride each, 640K used of it. The first two
	// megabytes keep their layout exactly: RAM below $100000, ROM slots
	// and DivMMC above it. Nothing that worked has moved.
	wire [22:0] disk_area  = 23'h200000 + {romld_drive, 20'd0} + romld_cnt;
	assign cpu_addr =
		((romld_write | romld_read) & disk_slot) ? disk_area :
		(ram_enable == 1'b1) ? {3'b000, ram_addr} : {3'b001, rom_addr};

	// Video from bank 7 (128K/+3)
	// Video from bank 5
	// 16-bit address, LSb selects high/low byte
	// Snow.
	//
	// In an M1 cycle the Z80 puts the refresh address I:R on the bus. On
	// a 48K, if I points into $40-$7F that address lands in the display
	// bank, and the ULA - which is fetching a display byte at the same
	// moment - takes it instead of its own. The wrong byte reaches the
	// screen, and because R steps every M1 the spoiled cells crawl,
	// which is what the effect looks like.
	//
	// The substitution is the whole of it: same bank, the ULA's own
	// address replaced by the low fourteen bits of I:R. Nothing else in
	// the machine changes, and no timing moves - the fetch still happens
	// when it always did, it just reads somewhere else.
	//
	wire snow_now = (cpu_rfsh_n == 1'b0)
	                & (cpu_a[15:14] == 2'b01);
	// The ULA keeps its own HIGH address bits - the third of the screen
	// and the pixel row - and only the low byte is taken from R. On the
	// bus the two drivers meet on the low lines; the high ones are the
	// ULA's alone. So the spoiled byte comes from the same 256-byte
	// block, which is why real snow is a ripple along a line rather than
	// rubbish from elsewhere on the screen.
	//
	// Substituting all thirteen bits, R and the low bits of I together,
	// pulls the fetch into an unrelated part of the display and looks
	// nothing like it.
	wire [12:0] vid_a_eff = snow_now ? {vid_a[12:8], cpu_a[7:0]} : vid_a[12:0];

	assign vid_addr = (page_shadow_scr == 1'b1) ? {6'b001110, vid_a_eff} :
		{6'b001010, vid_a_eff};

	// 128K-style paging register (port 0x7FFD), kept live even in the 48K
	// build: it doesn't cost any block RAM (just address decode + 3 FFs),
	// and page_ram_sel[2:0] still genuinely selects which of the 8 SDRAM
	// RAM banks is mapped at 0xC000-0xFFFF (see ram_page above) - software
	// that OUTs to 0x7FFD can bank-switch RAM even without the paged 128K
	// ROM. page_rom_sel has no effect in the 48K rom_48k address generate.
	// Shown live on the 7-segment display below.
	reg     preg_disable;
	reg     prom_sel;
	reg     pshadow_scr;
	reg     [2:0] pram_sel;
	// Taken on the start of the OUT, not on the level while psg_clken
	// happens to be high.
	//
	// psg_clken fires once every 16 clocks and an IO cycle lasts about
	// 20, so whether a write to 0x7FFD was seen at all depended on
	// where the CPU's T-states happened to fall. Simulation of a
	// program that pages bank 1, then bank 2, then bank 1 again caught
	// it: only the middle OUT took effect, so the machine reported
	// itself as 48K however often software asked for a bank. This is
	// the same fault the DivMMC SPI strobe had, for the same reason.
	reg page_wr_d = 1'b0;
	wire page_wr = page_enable & ~cpu_wr_n;
	always @(posedge clock or negedge reset_n) begin
		if (reset_n == 1'b0) begin
			preg_disable <= 1'b0;
			prom_sel <= 1'b0;
			pshadow_scr <= 1'b0;
			pram_sel <= 3'b000;
			page_wr_d <= 1'b0;
		end else begin
			page_wr_d <= page_wr;
			if (page_wr == 1'b1 && page_wr_d == 1'b0 && preg_disable == 1'b0) begin
				preg_disable <= cpu_do[5];
				prom_sel <= cpu_do[4];
				pshadow_scr <= cpu_do[3];
				pram_sel <= cpu_do[2:0];
			end
		end
	end
	assign page_rom_sel = prom_sel;
	assign page_shadow_scr = mem128 & pshadow_scr;

	// In 48K mode the paging register still exists and can be written,
	// but has no effect: bank 0 at 0xC000 and the normal screen is
	// exactly the 48K machine's layout.
	assign page_ram_sel = mem128 ? pram_sel : 3'b000;

	// The seven-segment digits are dark: both sets of lines active low.
	assign SEG = 8'hFF;
	assign DIG = 4'hF;

	// Connect ULA to video output. This board has a single pin per colour
	// channel, so the ULA's 4-bit levels cannot be output directly - but
	// the BRIGHT attribute can still be reproduced by switching the pin
	// on and off within each pixel and letting the monitor average it.
	//
	// video.v builds each channel as {colour, {3{bright & colour}}}, so
	// bit 3 says whether the colour is present at all and bit 0 says
	// whether it is bright. One PWM period is exactly one pixel: the
	// pixel clock is 7MHz and this counter runs on the 56MHz clock, so
	// eight steps fit per pixel. Bright colours stay on for all eight,
	// normal ones for six - about the 3/4 ratio between the two levels
	// on a real Spectrum.

	assign zx_red   = vid_r_out[3];
	assign zx_green = vid_g_out[3];
	assign zx_blue  = vid_b_out[3];

	reg [2:0] pwm_cnt = 3'd0;
	always @(posedge clk56) pwm_cnt <= pwm_cnt + 3'd1;
	wire pwm_dim = (pwm_cnt < 3'd6);   // 6/8

	assign VGA_R = zx_red   & (vid_r_out[0] | pwm_dim);
	assign VGA_G = zx_green & (vid_g_out[0] | pwm_dim);
	assign VGA_B = zx_blue  & (vid_b_out[0] | pwm_dim);
	// video.v's own combined sync on VGA_HS, VGA_VS held high.
	assign VGA_HS = vid_hcsync_n;
	assign VGA_VS = 1'b1;


	// share SDRAM between CPU and Video. This must stay combinational (not
	// clocked): sdram_ep4ce.v's internal ACTIVE->CAS state machine runs on
	// clk56 with only a 3-cycle RAS-to-CAS latency, and registering this mux
	// on posedge clock adds up to a full clock-cycle of extra latency
	// between cpu_cycle changing and sdram_we/addr/di reflecting it --
	// enough to shift the row-select (ACTIVE) and column/data-select (CAS)
	// phases of one transaction onto two different requesters, silently
	// corrupting the target address.
	always @* begin
		if (boot_copy_wr == 1'b1) begin
			// one-time ESXDOS ROM seeding, see boot_copy_* above. The CPU
			// is held in reset for all of this, so it's safe to just
			// override the normal cpu/video arbitration outright.
			sdram_oe = 1'b0;
			sdram_we = 1'b1;
			sdram_di = boot_copy_rom_do;
			// pass 0 (boot_copy_addr[13]=0): fixed ROM location, same
			// address layout as rom_addr's DivMMC {1'b1, divmmc_addr}
			// mapping with conmem=1 or mapram=0: {6'b000000, addr[12:0]}.
			// pass 1: the mapram location (conmem=0, mapram=1):
			// {6'b010011, addr[12:0]} - see boot_copy_addr comment above
			sdram_addr = boot_copy_addr[13] ?
				{4'b0000, 3'b111, 5'b10011, boot_copy_addr[12:0]} :
				{4'b0000, 3'b111, 5'b00000, boot_copy_addr[12:0]};
		end else if (boot_zero_wr == 1'b1) begin
			// zeroing the DivMMC sram pages: {2'b11, 2'b01, page, offset}
			sdram_oe = 1'b0;
			sdram_we = 1'b1;
			sdram_di = 8'h00;
			sdram_addr = {4'b0000, 4'b1111, boot_zero_addr[16:13], boot_zero_addr[12:0]};
		end else if (cur_own == OWN_CPU) begin
			// All held at the grant, see the arbiter above.
			sdram_oe = cpu_oe_held;
			sdram_we = cpu_we_held;
			sdram_di = cpu_di_held;
			// The held address, not the live one: the CPU may move on
			// mid-cycle, and sdram_ep4ce.v needs one address for the
			// whole RAS-to-CAS sequence.
			sdram_addr = {2'b00, cpu_addr_held};
		end else if (cur_own == OWN_VID) begin
			sdram_oe = 1'b1;
			sdram_we = 1'b0;    // video never writes
			sdram_di = 8'b00000000;
			sdram_addr = {6'b000000, vid_addr_held};
		end else begin
			// nobody asked for this cycle - leave it idle so
			// sdram_ep4ce.v can slot a refresh into it
			sdram_oe = 1'b0;
			sdram_we = 1'b0;
			sdram_di = 8'b00000000;
			sdram_addr = {6'b000000, vid_addr_held};
		end
	end

endmodule
