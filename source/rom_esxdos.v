// rom_esxdos.v
//
// 8K block ROM holding the ESXDOS DivMMC ROM image (ESXMMC.BIN from the
// official esxdos 0.8.9 distribution, https://www.esxdos.org/), used to
// seed SDRAM at power-up in place of the MiST IO controller's upload
// mechanism - see the boot-copy state machine in ep4spectrum.v.
//
// Once that copy is made nobody reads the image again until the next
// power-up, so its memory then serves the 3D accelerator for the colours of its
// pictures: four fields that are written apart, hence four memories, with the
// image cut up among them by esxsplit.py. Reading is one port's work, writing
// the other's.
//
// Modeled on rom48.v/rom128.v (Quartus altsyncram ROM megafunction).
//
// Copyright (c) 2026 Sergey Potapov (potapov.sergey.77@gmail.com)
//
// The ROM image itself is ESXDOS, © its own authors (esxdos.org), and
// is not covered by this notice.

module rom_esxdos (
	input  [12:0] address,
	input         clock,
	output [7:0]  q,
	input  [12:0] ca,
	input  [7:0]  cd,
	input  [3:0]  cwe
);
	esx_part #(3, "esxmmc_town.mif") town (clock, address, q[2:0], ca, cd[2:0], cwe[0]);
	esx_part #(1, "esxmmc_sky.mif")  sky  (clock, address, q[3],   ca, cd[3],   cwe[1]);
	esx_part #(3, "esxmmc_ink.mif")  ink  (clock, address, q[6:4], ca, cd[6:4], cwe[2]);
	esx_part #(1, "esxmmc_wide.mif") wide (clock, address, q[7],   ca, cd[7],   cwe[3]);
endmodule

module esx_part #(parameter W = 1, FILE = "") (
	input            clock,
	input  [12:0]    ra,
	output [W-1:0]   q,
	input  [12:0]    wa,
	input  [W-1:0]   d,
	input            we
);
	altsyncram	altsyncram_component (
				.address_a (wa),
				.clock0 (clock),
				.data_a (d),
				.wren_a (we),
				.address_b (ra),
				.q_b (q),
				.aclr0 (1'b0),
				.aclr1 (1'b0),
				.addressstall_a (1'b0),
				.addressstall_b (1'b0),
				.byteena_a (1'b1),
				.byteena_b (1'b1),
				.clock1 (1'b1),
				.clocken0 (1'b1),
				.clocken1 (1'b1),
				.clocken2 (1'b1),
				.clocken3 (1'b1),
				.data_b ({W{1'b1}}),
				.eccstatus (),
				.q_a (),
				.rden_a (1'b1),
				.rden_b (1'b1),
				.wren_b (1'b0));
	defparam
		altsyncram_component.address_aclr_b = "NONE",
		altsyncram_component.address_reg_b = "CLOCK0",
		altsyncram_component.clock_enable_input_a = "BYPASS",
		altsyncram_component.clock_enable_input_b = "BYPASS",
		altsyncram_component.clock_enable_output_b = "BYPASS",
		altsyncram_component.init_file = FILE,
		altsyncram_component.intended_device_family = "Cyclone IV E",
		altsyncram_component.lpm_type = "altsyncram",
		altsyncram_component.numwords_a = 8192,
		altsyncram_component.numwords_b = 8192,
		altsyncram_component.operation_mode = "DUAL_PORT",
		altsyncram_component.outdata_aclr_b = "NONE",
		altsyncram_component.outdata_reg_b = "UNREGISTERED",
		altsyncram_component.power_up_uninitialized = "FALSE",
		altsyncram_component.read_during_write_mode_mixed_ports = "DONT_CARE",
		altsyncram_component.widthad_a = 13,
		altsyncram_component.widthad_b = 13,
		altsyncram_component.width_a = W,
		altsyncram_component.width_b = W,
		altsyncram_component.width_byteena_a = 1;
endmodule
