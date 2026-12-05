// zx3d_city - the CITY command of zx3d: a town seen from anywhere above it
//
// Copyright (c) 2026 Sergey Potapov (potapov.sergey.77@gmail.com)
//
// It takes the place of zx3d_walls and has the same ports. One ray per
// screen column is walked through a map of 32x32 cells, each with a height,
// and the column is filled from the bottom up as the walk goes away from
// us: the top of the cell just crossed, then the face of the next one if it
// stands higher. What is drawn already is nearer, so it is never drawn
// over, and the walk goes on until the column is full or it is too far. No
// depth buffer, no sorting, every pixel written once.
//
// The memory, written with WMEM:
//
//   $000-$3FF  the map, 32 bytes a row from the north. The low four bits are
//              the height in storeys, a storey being as high as a cell is
//              wide; 0 is ground. The high four are the kind:
//                ground: picture 0-3 in the low two. For 2 and 3 bit 2
//                  mirrors across and then bit 3 swaps the directions; for 0
//                  and 1 bit 3 gives pictures 4 and 5 instead.
//                house: picture 8-11 in the low two; bit 2 for no shop on
//                  the ground floor.
//   $400-$6FF  twelve pictures of 16x16 texels of two bits, 64 bytes each:
//              16 columns of 16, the lower bits first. 6 is for roofs and
//              7 for shops; walls start from the ground.
//   $700-$7FF  2^15 / (e + 1/2) for e = 0-127, 16 bits, low byte first
//
// The map joins up with itself at the edges.
//
// CITY takes eight bytes: x and y as for WALLS, the direction likewise, the
// height of the eye in sixteenths of a storey, and the line of the horizon,
// 0-127. The last one starts it.
//
// HIDE draws the same view once more, but only houses, and only as far as t
// >> 8 is less than the byte it takes. Something drawn on the finished
// picture at that distance is then behind the houses it ought to be behind.
//
// Arithmetic, exact and reproducible in software. Rays, steps and t are as
// in zx3d_walls.v. At each crossing, and once at t = 0 for our own cell,
// going up from the lowest line not yet drawn:
//
//   z = (h << 14) - (((2*(line - horizon) + 1) * t) >> 1),  + t a line
//   z >> 18 below the old cell's height: its top
//           below the new one's: its face
//           otherwise on to the next crossing
//   top:  d = (table[line - horizon] * (h - 16*height)) >> 1
//         texel (((r * d) >> 17) + our fraction)[7:4] both ways
//         shade less d >> 13
//   face: across as for WALLS, up z[17:14]
//         shade less t >> 13, and less 2 if the crossing was along y
//
// Texels 0-3 are shades 2, 6, 9 and 15. In a wall other than a shop a 3 is
// a lit window, and a hash of the cell, the storey and the half of the cell
// puts some of them out. The top line of texels of a house is always 3.
// Past t = $7FFF it is sky, which is white: shade 16 and up.
//
// With a pixel goes its colour, green, red, blue. It depends on the picture
// alone: 1, grass, is green, 7, shops, yellow, 8 magenta, 10 cyan, 11 red, and
// everything else is white. zx3d.v decides which pixel a strip takes it from.

module zx3d_city (
	input             clk,
	input             reset_n,

	input             wr_mem,       // a byte of WMEM
	input             wr_pos,       // a byte of CITY, the eighth starts it
	input             wr_hide,      // the byte of HIDE
	input      [2:0]  idx,          // which one
	input      [7:0]  d,
	output reg        done,
	output     [5:0]  aim,

	// A pixel
	output            we,
	output     [7:0]  x,
	output     [6:0]  y,
	output     [4:0]  shade,
	output            sk,           // it is sky
	output     [2:0]  ink
);
	assign aim = 6'd0;

	localparam C_IDLE = 3'd0, C_DIV  = 3'd1, C_MUL = 3'd2, C_STEP = 3'd3,
	           C_READ = 3'd4, C_TEST = 3'd5, C_ROW = 3'd6, C_END  = 3'd7;
	reg  [2:0]  state = C_IDLE;

	reg         k;                  // the axis at hand, 1 = y
	reg  [7:0]  fx, fy, eye;        // where we are
	reg  [4:0]  hx, hy;
	reg  [6:0]  hz;
	reg  [4:0]  cx, cy;             // where the ray is
	reg  signed [16:0] rx, ry;
	reg  signed [7:0]  sx, sy;      // direction, what r changes by
	reg  [16:0] ix, iy;             // step
	reg  [17:0] nx, ny;             // next crossing
	reg  [17:0] t;
	reg  [7:0]  i;
	reg  [7:0]  row;                // bit 7: the column is full
	reg  signed [23:0] z;
	reg         sky;
	reg         hide;               // only houses nearer than lim
	reg  [7:0]  lim;
	reg  [3:0]  kind, pkind;        // of the cell we come to, and from
	reg  [3:0]  z1, z0;             // and their heights
	reg  [3:0]  u;

	//-------------
	// Memories
	//-------------
	wire        idle = (state == C_IDLE);
	reg  [10:0] wp;
	reg  [7:0]  lo;
	reg  [7:0]  map [0:1023];
	reg  [7:0]  q;
	wire [9:0]  map_a = idle ? wp[9:0] : {cy, cx};
	wire        mem_we = wr_mem & idx[1];
	always @(posedge clk) begin
		if (mem_we & ~wp[10]) map[map_a] <= d;
		q <= map[map_a];
	end

	wire signed [8:0] e = {1'b0, row} - {2'b00, hz};
	wire [15:0] rec;
	reg  [3:0]  c_tex, c_u, c_v;
	wire [1:0]  tq;
	zx3d_pics pics (
		.clk(clk),
		.we_a(mem_we & wp[10] & wp[0]),
		.addr_a(idle ? wp[9:1] : {2'b11, e[6:0]}),
		.d_a({d, lo}),
		.q_a(rec),
		.addr_b({c_tex, c_u, c_v}),
		.q_b(tq)
	);

	//-------------
	// 2^25 by |r|, as in zx3d_walls
	//-------------
	wire signed [16:0] r_k = k ? ry : rx;
	wire [15:0] mag     = r_k[16] ? -r_k[15:0] : r_k[15:0];
	reg  [15:0] rem;
	reg  [16:0] quo;
	reg         over;
	reg  [4:0]  cnt;
	wire [16:0] rem_sh  = {rem, cnt == 5'd0};
	wire [17:0] rem_sub = {1'b0, rem_sh} - {2'b00, mag};
	wire        fits    = ~rem_sub[17];

	wire [7:0]  f_k   = k ? fy : fx;
	wire [8:0]  f_to  = r_k[16] ? {1'b0, f_k} : 9'd256 - f_k;
	wire [25:0] first = quo * f_to;

	//-------------
	// At a crossing
	//-------------
	wire        y_near = (ny < nx);
	wire        far    = |t[17:15];
	wire signed [16:0] r_o  = k ? rx : ry;
	wire signed [33:0] side = $signed({1'b0, t[15:0]}) * r_o;
	wire [7:0]  hit    = side[24:17] + (k ? fx : fy);
	wire signed [9:0]  e2   = {e, 1'b1};
	wire signed [26:0] drop = $signed({1'b0, t[15:0]}) * e2;

	//-------------
	// A column, one pixel a clock
	//-------------
	wire signed [5:0] s = z[23:18];
	wire        top  = (s < $signed({2'b00, z0}));
	wire        face = (s < $signed({2'b00, z1}));
	wire        pix  = ~row[7] & (hide ? ~sky & (top | face) : sky | top | face);

	// a: the table is being read
	reg         a_put, a_top, a_rim;
	reg  [6:0]  a_y;
	reg  [3:0]  a_v;
	reg  [2:0]  a_s;
	reg         a_low;
	wire [7:0]  dh  = eye - {z0, 4'd0};
	wire [23:0] dist = rec * dh;

	// b: where on the ground
	reg         b_put, b_top, b_rim, b_low;
	reg  [6:0]  b_y;
	reg  [3:0]  b_v;
	reg  [2:0]  b_s;
	reg  [15:0] b_d;
	wire signed [33:0] wx = $signed({1'b0, b_d}) * rx;
	wire signed [33:0] wy = $signed({1'b0, b_d}) * ry;
	wire [7:0]  gx  = wx[24:17] + fx;
	wire [7:0]  gy  = wy[24:17] + fy;
	wire        roof = |z0;
	wire        turn = ~roof & pkind[1] & pkind[3];
	wire        mirr = ~roof & pkind[1] & pkind[2];
	wire [3:0]  gu  = turn ? gy[7:4] : gx[7:4];
	wire [3:0]  gv  = turn ? gx[7:4] : gy[7:4];
	wire        shop = b_low & ~kind[2];
	// who is at home
	wire [2:0]  ha  = {cx[0], 2'b00} + cx[2:0] + {b_s[1:0], 1'b0} + b_s + u[3];
	wire [2:0]  hb  = {cy[1:0], 1'b0} + cy[2:0] + b_s + {k, 2'b00};
	wire [2:0]  hc  = ha ^ hb;
	wire [2:0]  hd  = {hc[0], 2'b00} + hc + (ha & hb);

	// c: the picture is being read
	reg         c_put, c_rim, c_out, c_sky;
	reg  [6:0]  c_y;
	reg  [3:0]  c_dark;
	// d: the pixel
	reg         d_put, d_rim, d_out, d_sky;
	reg  [2:0]  d_ink;
	reg  [6:0]  d_y;
	reg  [3:0]  d_dark;
	wire [1:0]  tx = d_rim ? 2'd3 : (d_out & (&tq)) ? 2'd0 : tq;
	wire [3:0]  level = tx[1] ? (tx[0] ? 4'd15 : 4'd9) : (tx[0] ? 4'd6 : 4'd2);
	wire [4:0]  lit   = {1'b0, level} - {1'b0, d_dark};
	assign we    = d_put;
	assign x     = i;
	assign y     = d_y;
	assign shade = {d_sky, lit[3:0] & {4{~lit[4]}}};
	assign sk    = d_sky;
	assign ink   = d_ink;

	always @(posedge clk) begin
		a_top <= top;
		a_rim <= ~top & (s[3:0] + 4'd1 == z1) & (&z[17:14]);
		a_y   <= row[6:0];
		a_v   <= z[17:14];
		a_s   <= s[2:0];
		a_low <= (s[3:0] == 4'd0);

		b_top <= a_top;
		b_rim <= a_rim;
		b_low <= a_low;
		b_y   <= a_y;
		b_v   <= a_v;
		b_s   <= a_s;
		b_d   <= dist[16:1];

		c_y    <= b_y;
		c_rim  <= b_rim;
		c_out  <= ~b_top & ~shop & ~hd[2];
		c_sky  <= sky;
		c_dark <= b_top ? {1'b0, b_d[15:13]}
		                : {2'b00, t[14:13]} + {2'b00, k, 1'b0};
		if (b_top) begin
			c_tex <= roof ? 4'd6 : {1'b0, pkind[3] & ~pkind[1], pkind[1:0]};
			c_u   <= gu ^ {4{mirr}};
			c_v   <= gv;
		end else begin
			c_tex <= shop ? 4'd7 : {2'b10, kind[1:0]};
			c_u   <= u;
			c_v   <= b_v;
		end

		d_y    <= c_y;
		d_rim  <= c_rim;
		d_out  <= c_out;
		d_dark <= c_dark;
		d_sky  <= c_sky;
		case (c_tex)
		4'd1:    d_ink <= 3'b100;
		4'd7:    d_ink <= 3'b110;
		4'd8:    d_ink <= 3'b011;
		4'd10:   d_ink <= 3'b101;
		4'd11:   d_ink <= 3'b010;
		default: d_ink <= 3'b111;
		endcase
	end

	always @(posedge clk or negedge reset_n) begin
		if (reset_n == 1'b0) begin
			state <= C_IDLE;
			done  <= 1'b0;
			{a_put, b_put, c_put, d_put} <= 4'd0;
		end else begin
			done  <= 1'b0;
			a_put <= (state == C_ROW) & pix & ~(hide & top & ~roof);
			b_put <= a_put;
			c_put <= b_put;
			d_put <= c_put;

			case (state)
			C_IDLE: begin
				if (wr_mem)
					case (idx[1:0])
					2'd0:    wp[7:0]  <= d;
					2'd1:    wp[10:8] <= d[2:0];
					default: begin
						wp <= wp + 1'b1;
						lo <= d;
					end
					endcase
				if (wr_pos)
					case (idx)
					3'd0: fx  <= d;
					3'd1: hx  <= d[4:0];
					3'd2: fy  <= d;
					3'd3: hy  <= d[4:0];
					3'd4: sx  <= d;
					3'd5: sy  <= d;
					3'd6: eye <= d;
					default: hz <= d[6:0];
					endcase
				if (wr_hide) lim <= d;
				if (wr_hide | (wr_pos & (&idx))) begin
						hide <= wr_hide;
						rx  <= ($signed(sx) * 3 + $signed(sy) * 2) <<< 6;
						ry  <= ($signed(sy) * 3 - $signed(sx) * 2) <<< 6;
						i   <= 8'd0;
						k   <= 1'b0;
						cnt <= 5'd0;
						rem <= 16'd0;
						over <= 1'b0;
						state <= C_DIV;
				end
			end

			C_DIV: begin
				rem  <= fits ? rem_sub[15:0] : rem_sh[15:0];
				quo  <= {quo[15:0], fits};
				over <= over | (quo[16] & (cnt > 5'd16));
				cnt  <= cnt + 1'b1;
				if (cnt == 5'd25) begin
					state <= C_MUL;
					if (over | quo[16]) quo <= 17'h1FFFF;
				end
			end

			C_MUL: begin
				if (k) begin iy <= quo; ny <= first[25:8]; end
				else   begin ix <= quo; nx <= first[25:8]; end
				k    <= ~k;
				cnt  <= 5'd0;
				rem  <= 16'd0;
				over <= 1'b0;
				// our own cell first, at no distance
				cx   <= hx;
				cy   <= hy;
				t    <= 18'd0;
				z1   <= 4'd0;
				row  <= 8'd127;
				state <= k ? C_READ : C_DIV;
			end

			// The pixels on their way still need t and the cell for one
			// more clock, and the kinds and heights for two
			C_STEP: begin
				k <= y_near;
				if (y_near) begin
					t  <= ny;
					ny <= ny + iy;
					cy <= ry[16] ? cy - 1'b1 : cy + 1'b1;
				end else begin
					t  <= nx;
					nx <= nx + ix;
					cx <= rx[16] ? cx - 1'b1 : cx + 1'b1;
				end
				state <= C_READ;
			end

			C_READ:
				state <= C_TEST;

			C_TEST: begin
				z0    <= z1;
				pkind <= kind;
				z1    <= q[3:0];
				kind  <= q[7:4];
				u     <= hit[7:4];
				z     <= {2'b00, eye, 14'd0} - drop[24:1];
				sky   <= far | (hide & (t[15:8] >= lim));
				state <= C_ROW;
			end

			C_ROW:
				if (pix) begin
					row <= row - 1'b1;
					z   <= z + {8'd0, t[15:0]};
				end else
					state <= (row[7] | sky) ? C_END : C_STEP;

			// Until the last pixel is out
			C_END: begin
				cnt <= cnt + 1'b1;
				if (cnt[1]) begin
					cnt <= 5'd0;
					i   <= i + 1'b1;
					rx  <= rx - sy;
					ry  <= ry + sx;
					k   <= 1'b0;
					state <= C_DIV;
					if (&i) begin
						state <= C_IDLE;
						done  <= 1'b1;
					end
				end
			end
			endcase
		end
	end
endmodule

// 8192 bits in one M9K: pictures by two bits, the table by sixteen
module zx3d_pics (
	input         clk,
	input         we_a,
	input  [8:0]  addr_a,
	input  [15:0] d_a,
	output [15:0] q_a,
	input  [11:0] addr_b,
	output [1:0]  q_b
);
	altsyncram ram (
		.clock0(clk),
		.wren_a(we_a), .address_a(addr_a), .data_a(d_a), .q_a(q_a),
		.wren_b(1'b0), .address_b(addr_b), .data_b(2'b00), .q_b(q_b),
		.aclr0(1'b0), .aclr1(1'b0), .addressstall_a(1'b0),
		.addressstall_b(1'b0), .byteena_a(1'b1), .byteena_b(1'b1),
		.clock1(1'b1), .clocken0(1'b1), .clocken1(1'b1), .clocken2(1'b1),
		.clocken3(1'b1), .eccstatus(), .rden_a(1'b1), .rden_b(1'b1)
	);
	defparam
		ram.operation_mode = "BIDIR_DUAL_PORT",
		ram.intended_device_family = "Cyclone IV E",
		ram.lpm_type = "altsyncram",
		ram.width_a = 16,
		ram.widthad_a = 9,
		ram.numwords_a = 512,
		ram.width_b = 2,
		ram.widthad_b = 12,
		ram.numwords_b = 4096,
		ram.width_byteena_a = 1,
		ram.width_byteena_b = 1,
		ram.outdata_reg_a = "UNREGISTERED",
		ram.outdata_reg_b = "UNREGISTERED",
		ram.address_reg_b = "CLOCK0",
		ram.indata_reg_b = "CLOCK0",
		ram.wrcontrol_wraddress_reg_b = "CLOCK0",
		ram.clock_enable_input_a = "BYPASS",
		ram.clock_enable_input_b = "BYPASS",
		ram.clock_enable_output_a = "BYPASS",
		ram.clock_enable_output_b = "BYPASS",
		ram.read_during_write_mode_mixed_ports = "DONT_CARE",
		ram.power_up_uninitialized = "FALSE";
endmodule
