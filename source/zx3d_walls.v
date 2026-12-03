// zx3d_walls - the WALLS command of zx3d: a maze of textured walls
//
// Copyright (c) 2026 Sergey Potapov (potapov.sergey.77@gmail.com)
//
// One ray per screen column, 256 of them, walked through a map of 32x32
// cells until it meets a wall; then 128 pixels of ceiling, texture and
// floor. Sprites standing in the column go over it at once, while the
// distance to the wall is still at hand, so no depth buffer is needed. The
// map, the pictures and the list of sprites are in two kilobytes the host
// writes with WMEM. Every pixel of the window is written, so there is
// nothing to clear.
//
// The memory:
//
//   $000-$1FF  the map, 16 bytes a row from the north, two cells a byte,
//              the western one in the low half. A cell is 0-7 for nothing
//              and 8 + texture (0-3) for a wall.
//   $200-$3FF  the textures, 128 bytes each: 16 columns of 16 texels from
//              the top, the upper one in the low half, 0 black to 15 white
//   $400-$77F  seven pictures for sprites, laid out the same. 0 is a hole
//              and 1 is black whatever the distance.
//   $780-$7FF  the sprites, up to 32 of four bytes: x fraction, x cell with
//              bit 7 set, y fraction, y cell with the picture in bits 7-5.
//              Bit 7 of the second byte clear ends the list. They are drawn
//              in this order, so the furthest goes first.
//
// WALLS takes x and y as a fraction byte and a cell byte, y growing to the
// south, then the direction as a signed x and y with 127 for 1.0. The field
// of view is 67 degrees.
//
// Arithmetic, exact and reproducible in software, for column i:
//
//   rx = 192*dx - dy*(i-128)     ry = 192*dy + dx*(i-128)
//   step  = min(2^25 / |r|, $1FFFF) along each axis, truncating
//   first = (fraction, or 256 - fraction when r >= 0) * step >> 8
//
// The walk takes the nearer of the two crossings, x when they are equal,
// and ends at a wall or past $FFFF. With t where it stopped, a cell is
// about 1370 of them:
//
//   texture column = (((t * r) >> 17) + fraction)[7:4]  by the other axis
//   texture row    = p >> 14 while 0 <= p < 2^18
//                    p = 2^17 - 64*t + t/2 + t*line
//   shade = texel - (t >> 12) - (2 if the crossing was along y), from 0
//
// The ceiling is black and the floor (line - 64) >> 3.
//
// A sprite is a cell wide and tall and always faces us. With x and y its
// place less ours, 256 a cell:
//
//   depth = x*dx + y*dy          aside = y*dx - x*dy
//   t = ((depth >> 5) * 43) >> 5      drawn when 256 <= t < the wall's
//   h = t*(i-128) - 8*aside           and -2^17 <= h < 2^17
//   column = (h + 2^17) >> 14         rows and shade as for a wall
//
// Reading the data port after WALLS gives the sprite whose pixel ended up
// at 128,64, the middle of the window: its number, or bit 7 clear for none.

module zx3d_walls (
	input             clk,
	input             reset_n,

	input             wr_mem,       // a byte of WMEM
	input             wr_pos,       // a byte of WALLS, the sixth starts it
	input      [2:0]  idx,          // which one
	input      [7:0]  d,
	output reg        done,
	output reg [5:0]  aim,          // bit 5: there is one

	// A pixel
	output            we,
	output     [7:0]  x,
	output     [6:0]  y,
	output     [4:0]  shade
);

	localparam W_IDLE = 4'd0, W_DIV  = 4'd1, W_MUL = 4'd2, W_STEP = 4'd3,
	           W_READ = 4'd4, W_TEST = 4'd5, W_TEX = 4'd6, W_ROW  = 4'd7,
	           W_SPR  = 4'd8;
	reg  [3:0]  state = W_IDLE;

	reg         k;                  // the axis at hand, 1 = y
	reg  [7:0]  fx, fy;             // where we stand
	reg  [4:0]  hx, hy;
	reg  [4:0]  cx, cy;             // where the ray is
	reg  signed [16:0] rx, ry;
	reg  signed [7:0]  sx, sy;      // direction, what r changes by
	reg  [16:0] ix, iy;             // step
	reg  [17:0] nx, ny;             // next crossing
	reg  [17:0] t;
	reg  [7:0]  i;

	//-------------
	// Memory
	//-------------
	reg  [10:0] wp;
	reg  [7:0]  mem [0:2047];
	reg  [7:0]  q;
	reg  [3:0]  tex;                // which picture; bit 3: a sprite's
	reg  [3:0]  u;
	reg  signed [23:0] p;
	reg  [4:0]  sn;                 // which sprite
	reg  [3:0]  sc;                 // step in its reckoning
	wire [10:0] addr = (state == W_IDLE) ? wp :
	                   (state == W_ROW)  ? {tex, u, p[17:15]} :
	                   (state == W_SPR)  ? {4'b1111, sn, sc[1:0]} :
	                                       {2'b00, cy, cx[4:1]};
	wire        mem_we = wr_mem & idx[1];
	always @(posedge clk) begin
		if (mem_we) mem[addr] <= d;
		q <= mem[addr];
	end

	//-------------
	// 2^25 by |r|: the dividend is a one and then nothing but zeros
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

	//-------------
	// The multiplier
	//-------------
	wire [7:0]  f_k = k ? fy : fx;
	wire        tx  = (state == W_TEX);
	// in W_TEX it is the other axis that matters
	wire signed [17:0] mul_a = tx ? {2'b00, t[15:0]} : {1'b0, quo};
	wire signed [17:0] mul_b = tx ? {k ? rx[16] : ry[16], k ? rx : ry}
	                              : {9'd0, r_k[16] ? {1'b0, f_k} : 9'd256 - f_k};
	wire signed [35:0] prod = mul_a * mul_b;
	wire [7:0]  hit = prod[24:17] + (k ? fx : fy);

	wire        y_near = (ny < nx);
	wire [3:0]  cell_q = cx[0] ? q[7:4] : q[3:0];
	wire        far    = |t[17:16];

	//-------------
	// Sprites. Multipliers are plentiful and logic is not, so each product
	// has its own and nothing is shared.
	//-------------
	reg  [7:0]  lo;
	reg  signed [13:0] ex, ey;
	reg  signed [22:0] depth, aside;
	reg  signed [26:0] h;
	reg  [15:0] tw;                 // the wall's t
	wire signed [17:0] dep_s = depth[22:5];
	wire signed [24:0] ts    = dep_s * $signed(7'd43);
	wire signed [7:0]  ci    = {~i[7], i[6:0]};
	wire signed [26:0] th    = $signed({1'b0, t[15:0]}) * ci;
	wire        h_in  = (&h[26:17]) | ~(|h[26:17]);

	//-------------
	// A column of pixels, the memory one clock behind the address
	//-------------
	reg  [7:0]  row;                // bit 7: the last pixel is on its way
	reg  [6:0]  row_d;
	reg         put, in_d, half_d;
	wire [3:0]  texel = half_d ? q[7:4] : q[3:0];
	wire [4:0]  dark  = {1'b0, t[15:12]} + {3'd0, k, 1'b0};
	wire [5:0]  lit   = {2'b00, texel} - {1'b0, dark};
	wire        spr   = tex[3];
	assign we    = put & (~spr | (in_d & (texel != 4'd0)));
	assign x     = i;
	assign y     = row_d;
	assign shade = in_d ? (lit[5] | (spr & (texel == 4'd1)) ? 5'd0 : lit[4:0])
	                    : (row_d[6] ? {2'b00, row_d[5:3]} : 5'd0);

	always @(posedge clk or negedge reset_n) begin
		if (reset_n == 1'b0) begin
			state <= W_IDLE;
			done  <= 1'b0;
			put   <= 1'b0;
		end else begin
			done <= 1'b0;
			put  <= 1'b0;
			if (we & spr & i[7] & ~(|i[6:0]) & (row_d == 7'd64))
				aim <= {1'b1, sn};

			case (state)
			W_IDLE: begin
				if (wr_mem)
					case (idx[1:0])
					2'd0:    wp[7:0] <= d;
					2'd1:    wp[10:8] <= d[2:0];
					default: wp <= wp + 1'b1;
					endcase
				if (wr_pos)
					case (idx)
					3'd0: fx <= d;
					3'd1: hx <= d[4:0];
					3'd2: fy <= d;
					3'd3: hy <= d[4:0];
					3'd4: sx <= d;
					default: begin
						sy  <= d;
						// 192*dx + 128*dy and 192*dy - 128*dx
						rx  <= ($signed(sx) * 3 + $signed(d) * 2) <<< 6;
						ry  <= ($signed(d) * 3 - $signed(sx) * 2) <<< 6;
						i   <= 8'd0;
						k   <= 1'b0;
						cnt <= 5'd0;
						rem <= 16'd0;
						over <= 1'b0;
						aim  <= 6'd0;
						state <= W_DIV;
					end
					endcase
			end

			W_DIV: begin
				rem  <= fits ? rem_sub[15:0] : rem_sh[15:0];
				quo  <= {quo[15:0], fits};
				// what is left in quo from before does not count
				over <= over | (quo[16] & (cnt > 5'd16));
				cnt  <= cnt + 1'b1;
				if (cnt == 5'd25) begin
					state <= W_MUL;
					if (over | quo[16]) quo <= 17'h1FFFF;
				end
			end

			W_MUL: begin
				if (k) begin iy <= quo; ny <= prod[25:8]; end
				else   begin ix <= quo; nx <= prod[25:8]; end
				k    <= ~k;
				cnt  <= 5'd0;
				rem  <= 16'd0;
				over <= 1'b0;
				cx   <= hx;
				cy   <= hy;
				state <= k ? W_STEP : W_DIV;
			end

			W_STEP: begin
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
				state <= W_READ;
			end

			W_READ:
				state <= W_TEST;

			W_TEST: begin
				tex <= {2'b01, cell_q[1:0]};
				if (far) t <= 18'h0FFFF;
				state <= (cell_q[3] | far) ? W_TEX : W_STEP;
			end

			W_TEX: begin
				u   <= hit[7:4];
				p   <= 24'd131072 - {2'b00, t[15:0], 6'd0} + {9'd0, t[15:1]};
				row <= 8'd0;
				state <= W_ROW;
			end

			W_ROW: begin
				p      <= p + {8'd0, t[15:0]};
				row    <= row + 1'b1;
				row_d  <= row[6:0];
				in_d   <= (p[23:18] == 6'd0);
				half_d <= p[14];
				put    <= ~row[7];
				if (row[7]) begin
					k  <= 1'b0;
					sc <= 4'd0;
					if (~spr) begin
						tw <= t[15:0];
						sn <= 5'd0;
					end else
						sn <= sn + 1'b1;
					if (spr & (&sn))
						sc <= 4'd8;     // there is no 33rd
					state <= W_SPR;
				end
			end

			// The bytes come a clock after their address. Step 8 is the
			// end of the column, reached from a list that ends.
			W_SPR: begin
				sc <= sc + 1'b1;
				case (sc)
				4'd1: lo <= q;
				4'd2: begin
					ex <= {1'b0, q[4:0], lo} - {1'b0, hx, fx};
					if (~q[7]) sc <= 4'd8;
				end
				4'd3: lo <= q;
				4'd4: begin
					ey  <= {1'b0, q[4:0], lo} - {1'b0, hy, fy};
					tex <= {1'b1, q[7:5]};
				end
				4'd5: begin
					depth <= ex * sx + ey * sy;
					aside <= ey * sx - ex * sy;
				end
				// in front of us, and of the wall
				4'd6: begin
					t <= {2'b00, ts[20:5]};
					if (ts[24] | ~(|ts[20:13]) | (ts[20:5] >= tw)) begin
						sn <= sn + 1'b1;
						sc <= (&sn) ? 4'd8 : 4'd0;
					end
				end
				4'd7: begin
					h  <= th - {aside[22], aside, 3'b000};
					sc <= 4'd9;
				end
				4'd9: begin
					u   <= {~h[17], h[16:14]};
					p   <= 24'd131072 - {2'b00, t[15:0], 6'd0} + {9'd0, t[15:1]};
					row <= 8'd0;
					if (h_in)
						state <= W_ROW;
					else begin
						sn <= sn + 1'b1;
						sc <= (&sn) ? 4'd8 : 4'd0;
					end
				end
				4'd8: begin
					i   <= i + 1'b1;
					rx  <= rx - sy;
					ry  <= ry + sx;
					cnt <= 5'd0;
					state <= W_DIV;
					if (&i) begin
						state <= W_IDLE;
						done  <= 1'b1;
					end
				end
				default: ;
				endcase
			end

			default:
				state <= W_IDLE;
			endcase
		end
	end
endmodule
