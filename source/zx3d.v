// zx3d - a 3D accelerator for the ZX Spectrum's edge connector
//
// Copyright (c) 2026 Sergey Potapov (potapov.sergey.77@gmail.com)
//
// It takes vertices in object space and a 3x3 matrix, rotates, projects
// and draws lines or dithered triangles into a 256x128 one-bit frame
// buffer of its own. The finished picture gets to the screen one of two
// ways: the CPU reads it back through a port with INI, 16 T-states a byte,
// or the board takes the bus and writes it there itself, three a byte.
//
// The bus side is nothing but edge connector signals, and they are
// treated as asynchronous to clk, so the same file goes into the machine
// for the experiment and into a separate chip on a card later. A bus
// strobe has to last at least four clocks here; at 3.5MHz and clk = 28MHz
// an IO cycle holds it for about twenty.
//
// Ports (low address byte only, so INI/OUTI can use B as a counter):
//
//   $6F  write: command, see below        read: status, bit 7 = busy
//                                                       bit 0 = the last
//                                                       vertex was rejected
//   $67  write: the command's parameters  read: the command's data
//
// Commands:
//
//   $00 IDENT    read "Z3D", version
//   $01 MATRIX   write 9 elements, row by row, signed, 64 = 1.0,
//                then the distance to the object, unsigned. Without that
//                tenth byte the object stays where PLACE has put it.
//   $02 SHADE    write 0 (black) .. 16 (white), for triangles; in the high
//                three bits the colour they give to the strips they are in,
//                as in an attribute, or 0 to leave those alone
//   $03 CLEAR    blank the frame buffer and zero the cycle counter; all the
//                strips take the colour of SHADE
//   $04 READ     write first and last byte column (0-31), then read the
//                picture: left to right, top to bottom
//   $05 RESULT   read the last vertex: screen x, screen y, depth (low bytes)
//       PLACE    write where an object is, seen from the eye: three numbers
//                of 11 bits, signed, low byte first. The matrix, given a
//                distance of 0, turns them into how far it is to the right,
//                below and in front, and everything drawn from then on is
//                there, until a matrix comes with a distance.
//   $06 CYCLES   read the clocks spent busy since CLEAR, 24 bits, low first
//       BEAM     write the screen, as for BLIT, with bit 0 set to have the
//                colours of the picture just drawn on it from now on, or
//                clear to stop, bit 1 for a town that is not bright, 2 for it
//                mixed, 3 for the triangles mixed. Each of these bytes changes the two sets of
//                colours over: best after the interrupt, and CLEAR next.
//   $07 BLIT     copy part of the picture to the screen by DMA. Write first
//                and last byte column, first and last line of the picture,
//                the screen line to start at, and last the screen: $40, or
//                $C0 for a 128K bank paged there; bit 0 set waits for the
//                next interrupt first, so that the copy keeps ahead of the
//                beam. The last byte starts it.
//   $08 POINTS   write x,y,z per vertex - transform only
//   $09 LINES    two vertices per line
//   $0A TRIS     three vertices per triangle, clockwise on screen = front,
//                back faces are dropped
//   $0B TRIS2    the same, both faces drawn
//   $0C WMEM     write an address, low byte first, then bytes for the map
//                and the pictures of WALLS from there on
//   $0D WALLS    write x, y and direction, six bytes: the view of a maze of
//                textured walls with sprites in it; read back which
//                sprite is in the middle. zx3d_walls.v has the details.
//       CITY     the same code in version 5: write x, y, direction, height
//                and horizon, eight bytes: a town from the air or from the
//                street. zx3d_city.v has the details.
//   $0E LIST     write an address, low byte first, and a number, 1-255: the
//                board reads that many triangles from memory by DMA, ten
//                bytes each, a shade and three vertices, and draws them as
//                TRIS does. The last byte starts it, and TRIS is the command
//                in force afterwards. Bit 7 of a shade is for a lamp: red,
//                whatever SHADE says.
//   $0F HIDE     write a distance, as t >> 8 in zx3d_city.v: the houses of the
//                last CITY that are nearer than that, once more over what has
//                been drawn since. Version 6.
//
// The command stays in force: after $0A every nine bytes are another
// triangle. The host waits for busy to clear before sending a primitive
// and before any command; nothing here queues.
//
// The bus as a master. A byte is a Z80 write cycle of three T-states,
// stepped by the connector's CLK and by nothing else. That is what makes
// the ULA's contention work: it stops that clock when it sees a contended
// address with MREQ still high, and the cycle here waits with it, exactly
// as the CPU's would. Outputs follow a CLK edge by two to three clocks.
//
// BLIT also lets go of it while the ULA is fetching a line of the screen, as
// a copy into a contended bank would only stand there with the clock held,
// and the CPU, running outside them, can use that time.
//
// The board lets go of the bus for as long as INT is low. The pulse is 32
// T-states and a copy is thousands, so a board that sat through it would
// cost the program a frame interrupt each time.
//
// Colours. The picture is one bit a pixel, and beside it there is a colour
// for every strip of 8x1, always bright and on black. Nobody can know what a
// strip is mostly made of without counting, so it goes by single pixels:
//
//   sky       any pixel of it gives the strip to the sky. That is solid and
//             everything on it is dithered in its colour, so that what stands
//             out against it has the edge that was drawn.
//   town      the first pixel of the strip, for CITY and HIDE alike; the sky
//             comes later along a line, and is a colour of the town that no
//             house has, blue
//   triangles have it if both the second and the seventh pixel are theirs, so
//             that their colour falls short of their edge and never goes past
//             it. With one of them it is an edge, and mixed it is half theirs
//             and half what is behind. Black ones, the shadows, leave it alone.
//   lamps     are triangles on something like that, and take the strip from
//             it if the third pixel is theirs
//
// None of it needs to know what was there: the four fields of a strip are
// only ever written, each by its own pixels, and BEAM puts them together.
//
// BEAM can have the town not bright, so that it is quiet and the triangles
// stand out, and then also mixed: two colours in turn, a frame each, are a
// third one to the eye. They are chosen to be about as light as each other,
// as it is the lightness that flickers and not the hue:
//
//   town   red      green and bright red       khaki
//          magenta  green and bright magenta   mauve
//          cyan     cyan and white             grey blue
//          yellow   yellow and white           sand
//          sky      bright cyan and white      pale
//   cars   blue     red and bright blue        purple
//          magenta  cyan and bright magenta    lavender
//          green    white and bright green     pale green
//          cyan     green and cyan             teal
//          yellow   yellow and bright green    lime
//
// Red stays bright red for the lamps, and white bright white. An edge is
// what is behind it for half the time, and the triangle's two colours in turn
// for the rest, every other time it is there: so it keeps its hue, at half the
// strength.
// Every other line
// is a frame behind, so that it is the lines that flicker and not the house.
// It costs the bus a write for every such strip of every line.
//
// The ULA reads an attribute again for each of the eight lines of its cell,
// so BEAM changes it in between: the top 128 lines of the screen, at 50
// frames a second, whatever else is going on. From the moment the beam is out
// of the picture on the right the board looks which colours of the next line
// are not those of this one, and writes those, 3 T-states each. The first
// line of a cell is written whole, as the memory still has the last one's of
// the frame before. All 32 fit before the beam is back, or nearly: the rest
// are still well in front of it.
//
// Where the beam is comes from INT and from counting clk, eight to a T-state
// here; a card with a clock of its own will need it at 28MHz to the line, or
// another count. Lines are 224 T-states or 228, and which it is shows at INT:
// with the wrong one it comes half a line off.
//
// There are two sets of colours, the one BEAM shows and the one that is being
// drawn: 8192 strips of eight bits: the colour of the town, 3 for the second
// pixel, 6-4 the triangles' colour and 7 for the seventh pixel. They are on the other side of
// two ports here, ca to cwe for drawing and ba to bq for BEAM, because in the
// Spectrum there is block RAM that has nothing to do once it has booted.
//
// Arithmetic, all of it exact and reproducible in software:
//
//   r  = (m0*x + m1*y + m2*z) >> 6          rounding down, plus for x and
//                                           y what PLACE has found
//   zc = rz + distance
//   sx = 128 + sign(rx) * ((|rx| * 128) / zc)     truncating
//   sy =  64 + sign(ry) * ((|ry| * 128) / zc)     y points down
//
// A vertex with zc <= 0, or further than 255 pixels from the centre, is
// rejected and takes its whole primitive with it. Anything else is
// clipped per pixel against the window.

module zx3d (
	input             clk,
	input             reset_n,

	// The edge connector
	input      [7:0]  a,
	input      [7:0]  d_in,
	output     [7:0]  d_out,
	output            d_oe,     // drive the bus; doubles as "this is ours"
	input             iorq_n,
	input             m1_n,
	input             rd_n,
	input             wr_n,

	// The rest of it, for BLIT
	input             zclk,     // CLK, the CPU's, stopped by the ULA
	input             int_n,
	input             busak_n,
	output            busrq_n,  // open drain on a card
	output            own,      // ours to drive: ma, d_out, mreq and wr
	output     [15:0] ma,
	output            mmreq_n,
	output            mwr_n,
	output            mrd_n,

	// The strips' colours: RAM read and written at clk
	output     [12:0] ca,
	output     [7:0]  cd,
	output     [3:0]  cwe,          // for bits 7, 6-4, 3, 2-0
	output     [12:0] ba,
	input      [7:0]  bq
);

	// One of two worlds: the town, or the maze when ZX3D_MAZE is defined.
	// There is not the room for both in an EP4CE6 with a Spectrum.
`ifdef ZX3D_MAZE
	localparam VERSION = 8'h04, LAST = 3'd5;
`else
	localparam VERSION = 8'h0F, LAST = 3'd7;
`endif

	localparam C_IDENT  = 4'h0, C_MATRIX = 4'h1, C_SHADE  = 4'h2,
	           C_CLEAR  = 4'h3, C_READ   = 4'h4, C_RESULT = 4'h5,
	           C_CYCLES = 4'h6, C_BLIT = 4'h7, C_TRIS = 4'hA,
	           C_WMEM  = 4'hC, C_WALLS  = 4'hD,
	           C_LIST  = 4'hE, C_HIDE   = 4'hF;
	// commands 8-11 carry vertices; the low two bits are the primitive
	localparam P_POINT = 2'd0, P_LINE = 2'd1, P_TRI = 2'd2;

	localparam S_IDLE = 5'd0, S_CLEAR = 5'd1, S_MAC   = 5'd2, S_DIVI = 5'd3,
	           S_DIV  = 5'd4, S_DIVE  = 5'd5, S_VERT  = 5'd6, S_LSET = 5'd7,
	           S_LINE = 5'd8, S_BBOX  = 5'd9, S_AREA  = 5'd10, S_EDGE = 5'd11,
	           S_TRI  = 5'd12, S_SWAP = 5'd13, S_CLIP = 5'd14,
	           S_BLIT = 5'd15, S_WALLS = 5'd16;

	//-------------
	// Bus
	//-------------
	reg  [4:0]  state = S_IDLE;
	wire sel = ~iorq_n & m1_n & (a[7:4] == 4'h6) & (a[2:0] == 3'h7);

	// Bit 1 is the settled strobe and bit 2 its past. A write is taken two
	// clocks into the strobe, with data and address long stable; a read
	// moves on only after the strobe is gone, so the byte holds for the
	// whole cycle.
	reg [2:0] wr_s = 3'd0, rd_s = 3'd0;
	always @(posedge clk) begin
		wr_s <= {wr_s[1:0], sel & ~wr_n};
		rd_s <= {rd_s[1:0], sel & ~rd_n & ~a[3]};
	end
	wire wr_now  = wr_s[1] & ~wr_s[2];
	wire wr_cmd  = wr_now &  a[3];
	wire wr_data = wr_now & ~a[3];
	wire rd_done = ~rd_s[1] & rd_s[2];

	reg  [3:0]  cmd   = C_IDENT;
	reg  [3:0]  idx   = 4'd0;      // parameter or data byte number
	reg  [4:0]  shade = 5'd16;
	reg  [2:0]  ink   = 3'd0;      // of the triangles' strips
	reg         lamp  = 1'b0;
	reg         bad   = 1'b0;      // the last vertex was rejected
	reg  [23:0] cycles = 24'd0;

	// LIST: the bus master below reads bytes and hands them in here, where
	// they go the way of the CPU's
	reg         lst = 1'b0;         // there are more to come
	reg  [15:0] lp;                 // where from
	reg  [7:0]  lcnt;               // triangles left
	reg         lshade;             // the next byte is a shade
	wire        fed;                // here is one
	wire        take = wr_data | fed;

	wire busy = (state != S_IDLE) | lst;

	//-------------
	// Transform
	//-------------
	// The matrix and the vertex sit in rings that turn one step per
	// multiply, so there is no nine-way multiplexer in front of the
	// multiplier and both are back where they started afterwards.
	reg  [71:0] m;                 // m[71:64] is the next element
	reg  [32:0] v;                 // v[32:22] is the next coordinate
	reg  [10:0] zdist;
	reg  [11:0] tx, ty;            // added to rx and ry
	reg  [3:0]  n;                 // step within the state
	reg signed [17:0] acc;
	reg signed [11:0] rx, ry, zc;

	// The only multiplier in the design
	reg  signed [10:0] mul_a, mul_b;
	wire signed [21:0] prod = mul_a * mul_b;

	wire signed [17:0] mac  = acc + prod[17:0];

	// Restoring divider, one bit a clock: 18 bits by 12
	reg         axis;              // 0 = x, 1 = y
	reg         neg;
	reg  [17:0] num;
	reg  [11:0] rem;
	reg  [4:0]  dcnt;
	wire signed [11:0] r_sel = axis ? ry : rx;
	wire [11:0] r_mag = r_sel[11] ? -r_sel : r_sel;
	wire [12:0] rem_sh  = {rem, num[17]};
	wire [12:0] rem_sub = rem_sh - {1'b0, zc};
	wire        div_bit = ~rem_sub[12];

	// num is the quotient once the division is over
	wire [9:0]  off    = neg ? -{2'b00, num[7:0]} : {2'b00, num[7:0]};
	wire        q_over = |num[17:8];

	//-------------
	// Vertices of the primitive being assembled, oldest in x0,y0
	//-------------
	reg signed [9:0] x0, y0, x1, y1, x2, y2;
	reg  [1:0]  nvert = 2'd0;      // vertices held towards the primitive
	reg         bad_prim;          // one of them was rejected

	//-------------
	// Pixel position, shared by lines and triangles
	//-------------
	reg signed [9:0] px, py;
	reg  [7:0]  xmin, xmax;
	reg  [6:0]  ymax;
	reg signed [9:0] bx0, bx1, by0, by1;    // unclipped bounding box
	wire        in_win = ~px[9] & ~px[8] & ~py[9] & ~py[8] & ~py[7];

	// Edge functions: three of them, loaded as a shift register.
	//   E(x,y) = dx*(y - y0) - dy*(x - x0),  inside is E >= 0 for all
	// Stepping right subtracts dy, stepping down adds dx.
	reg signed [19:0] er0, er1, er2;        // at the start of this row
	reg signed [19:0] ec0, ec1, ec2;        // at this pixel
	reg signed [10:0] dx0, dx1, dx2, dy0, dy1, dy2;
	reg         seen;                       // been inside on this row
	wire in_tri  = ~ec0[19] & ~ec1[19] & ~ec2[19];
	wire row_end = (px[7:0] == xmax) | (seen & ~in_tri);
	wire signed [19:0] en0 = row_end ? er0 + dx0 : ec0 - dy0;
	wire signed [19:0] en1 = row_end ? er1 + dx1 : ec1 - dy1;
	wire signed [19:0] en2 = row_end ? er2 + dx2 : ec2 - dy2;

	wire signed [10:0] edx = x1 - x0;
	wire signed [10:0] edy = y1 - y0;
	reg signed [19:0] eacc;

	// Where the edge function is evaluated: the third vertex for the
	// area, the corner of the box for the raster
	wire signed [9:0] qx = (state == S_AREA) ? x2 : {2'b00, xmin};
	wire signed [9:0] qy = (state == S_AREA) ? y2 : py;

	always @* begin
		case (state)
		S_AREA, S_EDGE:
			if (n[0] == 1'b0) begin
				mul_a = edx;
				mul_b = qy - y0;
			end else begin
				mul_a = edy;
				mul_b = qx - x0;
			end
		default: begin
			mul_a = {{3{m[71]}}, m[71:64]};
			mul_b = v[32:22];
		end
		endcase
	end
	wire signed [19:0] efn = eacc - prod[19:0];

	// Bresenham
	reg  [8:0]  maj, mnr, left;
	reg signed [9:0] err;
	reg         steep;
	wire [9:0]  adx = edx[10] ? -edx[9:0] : edx[9:0];
	wire [9:0]  ady = edy[10] ? -edy[9:0] : edy[9:0];
	wire signed [9:0] err_n = err - $signed({1'b0, mnr});
	wire        xneg = edx[10], yneg = edy[10];

	//-------------
	// Frame buffer: one bit a clock going in, a byte at a time coming out
	//-------------
	reg  [11:0] fb_a;
	reg  [4:0]  col0, col1;
	wire [7:0]  fb_q;

	// The next byte of the window, for READ and BLIT alike
	wire        col_end = (fb_a[4:0] == col1);
	wire [11:0] fb_next = col_end ? {fb_a[11:5] + 1'b1, col0}
	                              : {fb_a[11:5], fb_a[4:0] + 1'b1};

	//-------------
	// Bus master
	//-------------
	localparam B_OFF = 3'd0, B_REQ = 3'd1, B_T1 = 3'd2, B_T2 = 3'd3, B_T3 = 3'd4;
	reg  [2:0]  bst = B_OFF;
	reg  [6:0]  yend;               // last line of the picture to copy
	reg  [7:0]  sy;                 // line on the screen
	reg  [2:0]  page;               // A15-A13 of the screen
	reg         sync = 1'b0;        // BLIT is to wait for INT
	reg         strobe = 1'b0;      // MREQ and WR, or RD
	reg         lrd = 1'b0;         // this is for LIST
	reg         bm = 1'b0;          // no, for BEAM
	reg  [2:0]  ck = 3'd0;
	reg  [2:0]  in_s = 3'b111;
	reg  [1:0]  ak_s = 2'b11;
	always @(posedge clk) begin
		ck   <= {ck[1:0], zclk};
		in_s <= {in_s[1:0], int_n};
		ak_s <= {ak_s[0], busak_n};
	end
	wire ck_up = ck[1] & ~ck[2];
	wire ck_dn = ~ck[1] & ck[2];
	wire b_last = col_end & (fb_a[11:5] == yend);
	wire b_step = (bst == B_T3) & ck_up & ~bm;      // a byte is done
	wire busy_draw = (state != S_IDLE);
	wire reads = lrd & ~bm;

	// BEAM: where it is. hc is 0 one T-state after the ULA's last fetch of a
	// line, and vc is then the line of the picture that comes next.
	reg         on = 1'b0, show = 1'b0, bpg;
	reg  [2:0]  mix;                // triangles, town mixed, not bright
	reg         odd = 1'b0;         // a frame
	reg         odd2 = 1'b0;        // and every other pair of them
	reg  [10:0] hc = 11'd0;
	reg  [7:0]  vc = 8'd128;
	reg         t228 = 1'b0;
	wire        hc_end = (hc == (t228 ? 11'd1823 : 11'd1791));
	// No write of BLIT can start now and be over before the ULA fetches
	wire        fetch  = (vc < 8'd192) & (hc >= (t228 ? 11'd760 : 11'd728));
	// The strips of line vc that differ from those of the one above
	reg         sc = 1'b0;          // there are more to look at
	reg         rdy = 1'b0;         // sx does, and bc is its colour
	reg  [1:0]  ph;
	reg  [4:0]  sx;
	reg  [3:0]  above;
	assign ba = {show, vc[6:3], vc[2:0] - {2'b00, ph == 2'd0}, sx};
	// What bq comes to. With ph at 1 it is the line above's.
	wire [1:0]  lb   = vc[1:0] - {1'b0, ph == 2'd1};
	wire        turn = odd ^ lb[0];
	wire        tri_c = |bq[6:4];
	wire        whole = tri_c & bq[7] & bq[3];
	reg  [3:0]  cc, tc;             // bright, green, red, blue
	always @*
		case ({mix[2], whole ? turn : odd2 ^ lb[1], bq[6:4]})
		5'b10001: cc = 4'b0010;
		5'b11001: cc = 4'b1001;
		5'b10011: cc = 4'b0101;
		5'b11011: cc = 4'b1011;
		5'b10100: cc = 4'b0111;
		5'b11100: cc = 4'b1100;
		5'b10101: cc = 4'b0100;
		5'b11101: cc = 4'b0101;
		5'b10110: cc = 4'b0110;
		5'b11110: cc = 4'b1100;
		default:  cc = {1'b1, bq[6:4]};
		endcase
	always @*
		case ({mix[1], turn, bq[2:0]})
		5'b00001, 5'b01001, 5'b10001: tc = 4'b1101;
		5'b11001: tc = 4'b1111;
		5'b10010, 5'b10011: tc = 4'b0100;
		5'b11010: tc = 4'b1010;
		5'b11011: tc = 4'b1011;
		5'b11101: tc = 4'b0111;
		5'b11110: tc = 4'b0111;
		default:  tc = {~mix[0], bq[2:0]};
		endcase
	wire [3:0]  bc = whole | (tri_c & (bq[7] | bq[3]) & mix[2] & ~turn) ? cc : tc;
	// and the one on the bus
	reg  [8:0]  bx;
	reg  [3:0]  bd;
	wire load = ck_up & bm & rdy & ((bst == B_T3) | ((bst == B_REQ) & ~ak_s[1]));
	always @(posedge clk or negedge reset_n)
		if (reset_n == 1'b0) begin
			sc  <= 1'b0;
			rdy <= 1'b0;
		end else begin
			hc <= hc + 1'b1;
			if (hc_end) begin
				hc  <= 11'd0;
				vc  <= vc + 1'b1;
				ph  <= 2'd0;
				sx  <= 5'd0;
				rdy <= 1'b0;
				sc  <= on & ((vc[7] == 1'b0 & vc[6:0] != 7'd127) | (&vc));
			end else if (load) begin
				bx  <= {vc[6:3], sx};
				bd  <= bc;
				rdy <= 1'b0;
				ph  <= 2'd0;
				sx  <= sx + 1'b1;
				sc  <= ~&sx;
			end else if (sc & ~rdy)
				case (ph)
				2'd0: ph <= 2'd1;
				2'd1: begin
					above <= bc;
					ph    <= 2'd2;
				end
				default:
					if (bc != above || vc[2:0] == 3'd0)
						rdy <= 1'b1;
					else begin
						ph <= 2'd0;
						sx <= sx + 1'b1;
						sc <= ~&sx;
					end
				endcase
			// 14361 T-states to the first one the ULA contends, or 14335
			if (~in_s[1] & in_s[2]) begin
				odd <= ~odd;
				odd2 <= odd2 ^ odd;
				hc <= {5'b01100, t228, t228, 4'b0000};
				vc <= {7'b1100000, t228};
				if (&hc[10:9]) t228 <= ~t228;
			end
		end

	assign own     = (bst == B_T1) | (bst == B_T2) | (bst == B_T3);
	assign busrq_n = ~(own | (bst == B_REQ));
	assign ma      = bm  ? {bpg, 6'b101100, bx} :
	                 lrd ? lp : {page, sy[7:6], sy[2:0], sy[5:3], fb_a[4:0]};
	assign mmreq_n = ~strobe;
	assign mwr_n   = ~strobe | reads;
	assign mrd_n   = ~strobe | ~reads;
	assign d_oe    = (sel & ~rd_n) | (own & ~reads);
	// As the CPU does, half way through T3 with the strobes still low
	assign fed     = (bst == B_T3) & ck_dn & strobe & reads;

	always @(posedge clk or negedge reset_n) begin
		if (reset_n == 1'b0) begin
			bst    <= B_OFF;
			strobe <= 1'b0;
			lrd    <= 1'b0;
			bm     <= 1'b0;
		end else
			case (bst)
			// Off the bus until the CPU has it back, and for LIST and BLIT
			// until the interrupt is over
			B_OFF: begin
				lrd <= lst;
				bm  <= rdy;
				if (ak_s[1] & (rdy | (in_s[1] & (lst | ((state == S_BLIT) & ~sync & ~fetch)))))
					bst <= B_REQ;
			end
			// BEAM holds on here while it looks for the next strip
			B_REQ:
				if (bm & ~sc)
					bst <= B_OFF;
				else if (~ak_s[1] & ck_up & (~bm | rdy))
					bst <= B_T1;
			// A triangle may be being drawn. Waiting for it must not take
			// the interrupt away either.
			B_T1:
				if (reads & busy_draw) begin
					if (~in_s[1])
						bst <= B_OFF;
					else if (rdy) begin
						bm  <= 1'b1;
						bst <= B_REQ;
					end
				end else if (ck_up) begin
					strobe <= 1'b1;
					bst    <= B_T2;
				end
			B_T2:
				if (ck_up) bst <= B_T3;
			// The strobes go half a T-state before the address does
			B_T3: begin
				if (ck_dn) strobe <= 1'b0;
				if (ck_up) begin
					if (bm)
						bst <= rdy ? B_T1 : B_REQ;
					else if ((lrd ? ~lst : b_last | fetch) | ~in_s[1])
						bst <= B_OFF;
					else if (rdy) begin
						bm  <= 1'b1;
						bst <= B_REQ;
					end else
						bst <= B_T1;
				end
			end
			default:
				bst <= B_OFF;
			endcase
	end

	//-------------
	// WALLS or CITY
	//-------------
	wire        w_done, w_we;
	wire [5:0]  w_aim;
	wire [7:0]  w_x;
	wire [6:0]  w_y;
	wire [4:0]  w_shade;
	wire        w_sky;
	wire [2:0]  w_ink;
`ifdef ZX3D_MAZE
	assign w_sky = 1'b0;
	assign w_ink = 3'b111;
`endif
	wire        idle = (state == S_IDLE);
`ifdef ZX3D_MAZE
	zx3d_walls world (
`else
	zx3d_city world (
`endif
		.clk(clk), .reset_n(reset_n),
		.wr_mem(idle & wr_data & (cmd == C_WMEM)),
		.wr_pos(idle & wr_data & (cmd == C_WALLS)),
`ifndef ZX3D_MAZE
		.wr_hide(idle & wr_data & (cmd == C_HIDE)), .sk(w_sky), .ink(w_ink),
`endif
		.idx(idx[2:0]), .d(d_in), .done(w_done), .aim(w_aim),
		.we(w_we), .x(w_x), .y(w_y), .shade(w_shade)
	);

	// The pixel, whoever it is from
	wire        w_on = (state == S_WALLS);
	wire [7:0]  ox = w_on ? w_x : px[7:0];
	wire [6:0]  oy = w_on ? w_y : py[6:0];
	wire [4:0]  os = w_on ? w_shade : shade;

	// 4x4 ordered dither
	reg  [3:0]  bayer;
	always @*
		case ({oy[1:0], ox[1:0]})
		4'h0: bayer = 4'd0;   4'h1: bayer = 4'd8;
		4'h2: bayer = 4'd2;   4'h3: bayer = 4'd10;
		4'h4: bayer = 4'd12;  4'h5: bayer = 4'd4;
		4'h6: bayer = 4'd14;  4'h7: bayer = 4'd6;
		4'h8: bayer = 4'd3;   4'h9: bayer = 4'd11;
		4'ha: bayer = 4'd1;   4'hb: bayer = 4'd9;
		4'hc: bayer = 4'd15;  4'hd: bayer = 4'd7;
		4'he: bayer = 4'd13;  4'hf: bayer = 4'd5;
		endcase

	wire fb_we = (state == S_LINE) ? in_win :
	             w_on ? w_we : (state == S_TRI) & in_tri;
	wire fb_d  = (state == S_LINE) | (os > {1'b0, bayer});

	zx3d_fb fb (
		.clk(clk),
		.we_a(fb_we),
		// bit 7 of a screen byte is its leftmost pixel
		.addr_a({oy, ox[7:3], ~ox[2:0]}),
		.d_a(fb_d),
		.we_b(state == S_CLEAR),
		.addr_b(fb_a),
		.d_b(8'h00),
		.q_b(fb_q)
	);

	// And the strip
	wire       blank = (state == S_CLEAR);
	wire       t_on  = (state == S_TRI);
	wire       t_we  = t_on & in_tri & (|shade) & (lamp | (|ink));
	wire       one   = (t_we & ~lamp) | (w_on & w_we);
	assign ca  = {~show, blank ? fb_a : {oy, ox[7:3]}};
	assign cd  = {t_on, {3{t_on}} & (lamp ? 3'b010 : ink), t_on,
	              ~w_on ? ink : w_sky ? 3'b001 : w_ink};
	assign cwe = {4{blank}} |
	             {one & (ox[2:0] == 3'd6),
	              lamp & t_on ? t_we & (ox[2:0] == 3'd2) : one & (ox[2:0] == 3'd1 | ox[2:0] == 3'd6),
	              one & (ox[2:0] == 3'd1),
	              w_on & w_we & (w_sky | ox[2:0] == 3'd0)};

	//-------------
	// Reads
	//-------------
	reg [7:0] rdata;
	always @*
		case (cmd)
		C_READ:
			rdata = fb_q;
		C_WALLS:
			rdata = {w_aim[5], 2'b00, w_aim[4:0]};
		C_RESULT:
			case (idx[1:0])
			2'd0:    rdata = x2[7:0];
			2'd1:    rdata = y2[7:0];
			default: rdata = zc[7:0];
			endcase
		C_CYCLES:
			case (idx[1:0])
			2'd0:    rdata = cycles[7:0];
			2'd1:    rdata = cycles[15:8];
			default: rdata = cycles[23:16];
			endcase
		default:
			case (idx[1:0])
			2'd0:    rdata = "Z";
			2'd1:    rdata = "3";
			2'd2:    rdata = "D";
			default: rdata = VERSION;
			endcase
		endcase
	assign d_out = own ? (bm ? {1'b0, bd[3], 3'b000, bd[2:0]} : fb_q) : a[3] ? {busy, 6'b000000, bad} : rdata;

	//-------------
	// The machine
	//-------------
	always @(posedge clk or negedge reset_n) begin
		if (reset_n == 1'b0) begin
			state  <= S_IDLE;
			cmd    <= C_IDENT;
			idx    <= 4'd0;
			nvert  <= 2'd0;
			bad    <= 1'b0;
			bad_prim <= 1'b0;
			shade  <= 5'd16;
			ink    <= 3'd0;
			lamp   <= 1'b0;
			sync   <= 1'b0;
			show   <= 1'b0;
			on     <= 1'b0;
			cycles <= 24'd0;
			lst    <= 1'b0;
		end else begin
			// the address holds until the strobes are gone
			if (b_step & lrd)
				lp <= lp + 1'b1;
			if (busy)
				cycles <= cycles + 1'b1;
			if (~in_s[1])
				sync <= 1'b0;

			case (state)
			S_IDLE: begin
				if (wr_cmd) begin
					cmd   <= d_in[3:0];
					idx   <= 4'd0;
					nvert <= 2'd0;
					bad_prim <= 1'b0;
					if (d_in[3:0] == C_CLEAR) begin
						fb_a   <= 12'd0;
						cycles <= 24'd0;
						state  <= S_CLEAR;
					end
				end

				// LIST's shades go past the vertices' counter
				if (fed) lshade <= 1'b0;
				if (fed & lshade)
					{lamp, shade} <= {d_in[7], d_in[4:0]};
				else if (take) begin
					idx <= idx + 1'b1;
					case (cmd)
					C_MATRIX:
						case (idx)
						4'd9: begin
							zdist <= {3'b000, d_in};
							tx    <= 12'd0;
							ty    <= 12'd0;
						end
						default: m <= {m[63:0], d_in};
						endcase
					C_SHADE:
						{lamp, ink, shade} <= {1'b0, d_in};
					C_READ: begin
						if (idx[0] == 1'b0) begin
							col0 <= d_in[4:0];
							fb_a <= {7'd0, d_in[4:0]};
						end else
							col1 <= d_in[4:0];
					end
					C_BLIT:
						case (idx[2:0])
						3'd0: begin
							col0 <= d_in[4:0];
							fb_a[4:0] <= d_in[4:0];
						end
						3'd1: col1 <= d_in[4:0];
						3'd2: fb_a[11:5] <= d_in[6:0];
						3'd3: yend <= d_in[6:0];
						3'd4: sy   <= d_in;
						default: begin
							page  <= d_in[7:5];
							sync  <= d_in[0];
							idx   <= 4'd0;
							state <= S_BLIT;
						end
						endcase
					C_CYCLES: begin         // BEAM
						show <= ~show;
						on   <= d_in[0];
						mix  <= d_in[3:1];
						bpg  <= d_in[7];
					end
					C_WMEM:
						if (idx[1]) idx <= 4'd2;
					C_WALLS:
						if (idx[2:0] == LAST) begin
							idx   <= 4'd0;
							state <= S_WALLS;
						end
					C_LIST:
						case (idx[1:0])
						2'd0: lp[7:0]  <= d_in;
						2'd1: lp[15:8] <= d_in;
						default: begin
							lcnt   <= d_in;
							lst    <= 1'b1;
							lshade <= 1'b1;
							idx    <= 4'd0;
							cmd    <= C_TRIS;
						end
						endcase
					C_RESULT: begin         // PLACE
						if (idx[0]) v[10:8] <= d_in[2:0];
						else        v <= {v[21:0], 3'b000, d_in};
						if (idx[2] & idx[0]) begin
							idx   <= 4'd0;
							n     <= 4'd0;
							acc   <= {tx, 6'd0};
							state <= S_MAC;
						end
					end
					C_HIDE: begin
						idx   <= 4'd0;
						state <= S_WALLS;
					end
					default:
						if (cmd[3:2] == 2'b10) begin
							v <= {v[21:0], {3{d_in[7]}}, d_in};
							if (idx[1]) begin
								idx   <= 4'd0;
								n     <= 4'd0;
								acc   <= {tx, 6'd0};
								state <= S_MAC;
								// the third vertex from memory
								if (nvert == 2'd2 && lst) begin
									lcnt   <= lcnt - 1'b1;
									lshade <= 1'b1;
									if (lcnt == 8'd1) lst <= 1'b0;
								end
							end
						end
					endcase
				end

				if (rd_done) begin
					if (cmd == C_READ)
						fb_a <= fb_next;
					else
						idx <= idx + 1'b1;
				end
			end

			S_CLEAR: begin
				fb_a <= fb_a + 1'b1;
				if (&fb_a)
					state <= S_IDLE;
			end

			// The bus master above does the work and this counts for it
			S_BLIT:
				if (b_step) begin
					fb_a <= fb_next;
					if (col_end) sy <= sy + 1'b1;
					if (b_last)  state <= S_IDLE;
				end

			// So does zx3d_walls
			S_WALLS:
				if (w_done) state <= S_IDLE;

			// Nine multiplies. The vertex ring turns three times over and
			// the matrix ring once.
			S_MAC: begin
				m   <= {m[63:0], m[71:64]};
				v   <= {v[21:0], v[32:22]};
				n   <= n + 1'b1;
				acc <= mac;
				if (n == 4'd2) acc <= {ty, 6'd0};
				if (n == 4'd5) acc <= 18'd0;
				if (n == 4'd2) rx <= mac[17:6];
				if (n == 4'd5) ry <= mac[17:6];
				if (n == 4'd8) begin
					zc    <= $signed(mac[17:6]) + $signed({1'b0, zdist});
					axis  <= 1'b0;
					bad   <= 1'b0;
					state <= S_DIVI;
				end
			end

			S_DIVI: begin
				neg  <= r_sel[11];
				num  <= {r_mag[10:0], 7'd0};
				rem  <= 12'd0;
				dcnt <= 5'd17;
				state <= S_DIV;
				if (cmd == C_RESULT) begin
					tx    <= rx;
					ty    <= ry;
					zdist <= zc[10:0];
					state <= S_IDLE;
				end
			end

			S_DIV: begin
				rem  <= div_bit ? rem_sub[11:0] : rem_sh[11:0];
				num  <= {num[16:0], div_bit};
				dcnt <= dcnt - 1'b1;
				if (dcnt == 5'd0)
					state <= S_DIVE;
			end

			S_DIVE: begin
				if (q_over | zc[11] | (zc == 12'd0)) begin
					bad      <= 1'b1;
					bad_prim <= 1'b1;
				end
				if (axis == 1'b0) begin
					x0 <= x1;  x1 <= x2;
					x2 <= 10'd128 + off;
					axis  <= 1'b1;
					state <= S_DIVI;
				end else begin
					y0 <= y1;  y1 <= y2;
					y2 <= 10'd64 + off;
					state <= S_VERT;
				end
			end

			// Is the primitive complete?
			S_VERT: begin
				n       <= 4'd0;
				state   <= S_IDLE;
				nvert   <= nvert + 1'b1;
				if (cmd[1:0] == P_POINT) begin
					nvert    <= 2'd0;
					bad_prim <= 1'b0;
				end else if (cmd[1:0] == P_LINE && nvert == 2'd1) begin
					nvert    <= 2'd0;
					bad_prim <= 1'b0;
					// the setup reads the line from x0,x1
					x0 <= x1;  x1 <= x2;
					y0 <= y1;  y1 <= y2;
					if (~bad_prim)
						state <= S_LSET;
				end else if (cmd[1] && nvert == 2'd2) begin
					nvert    <= 2'd0;
					bad_prim <= 1'b0;
					if (~bad_prim)
						state <= S_AREA;
				end
			end

			S_LSET: begin
				px    <= x0;
				py    <= y0;
				steep <= (ady > adx);
				maj   <= (ady > adx) ? ady[8:0] : adx[8:0];
				mnr   <= (ady > adx) ? adx[8:0] : ady[8:0];
				left  <= (ady > adx) ? ady[8:0] : adx[8:0];
				err   <= (ady > adx) ? {2'b00, ady[8:1]} : {2'b00, adx[8:1]};
				state <= S_LINE;
			end

			S_LINE: begin
				err <= err_n[9] ? err_n + $signed({1'b0, maj}) : err_n;
				if (~steep | err_n[9])
					px <= xneg ? px - 1'b1 : px + 1'b1;
				if (steep | err_n[9])
					py <= yneg ? py - 1'b1 : py + 1'b1;
				left <= left - 1'b1;
				if (left == 9'd0)
					state <= S_IDLE;
			end

			// Twice the signed area: its sign is the winding
			S_AREA: begin
				n    <= n + 1'b1;
				eacc <= prod[19:0];
				if (n[0]) begin
					n <= 4'd0;
					if (efn == 20'd0 || (efn[19] && cmd[0] == 1'b0))
						state <= S_IDLE;
					else if (efn[19])
						state <= S_SWAP;
					else
						state <= S_BBOX;
				end
			end

			S_SWAP: begin
				x1 <= x2;  x2 <= x1;
				y1 <= y2;  y2 <= y1;
				state <= S_BBOX;
			end

			// The vertices turn as well, one past the minimum and maximum
			// at a time
			S_BBOX: begin
				n  <= n + 1'b1;
				x0 <= x1;  x1 <= x2;  x2 <= x0;
				y0 <= y1;  y1 <= y2;  y2 <= y0;
				if (n == 4'd0 || x0 < bx0) bx0 <= x0;
				if (n == 4'd0 || x0 > bx1) bx1 <= x0;
				if (n == 4'd0 || y0 < by0) by0 <= y0;
				if (n == 4'd0 || y0 > by1) by1 <= y0;
				if (n == 4'd2) begin
					n     <= 4'd0;
					state <= S_CLIP;
				end
			end

			S_CLIP: begin
				xmin <= bx0[9] ? 8'd0 : bx0[7:0];
				xmax <= bx1[8] ? 8'd255 : bx1[7:0];
				py   <= by0[9] ? 10'd0 : by0;
				ymax <= (by1[8] | by1[7]) ? 7'd127 : by1[6:0];
				state <= S_EDGE;
				// wholly off one side of the window
				if (bx1[9] | by1[9] | (~bx0[9] & bx0[8]) |
				    (~by0[9] & (by0[8] | by0[7])))
					state <= S_IDLE;
			end

			// Two multiplies per edge; the edges shift in from the top and
			// the vertices turn to bring up the next one
			S_EDGE: begin
				n    <= n + 1'b1;
				eacc <= prod[19:0];
				if (n[0]) begin
					er0 <= er1;  er1 <= er2;  er2 <= efn;
					ec0 <= ec1;  ec1 <= ec2;  ec2 <= efn;
					dx0 <= dx1;  dx1 <= dx2;  dx2 <= edx;
					dy0 <= dy1;  dy1 <= dy2;  dy2 <= edy;
					x0 <= x1;  x1 <= x2;  x2 <= x0;
					y0 <= y1;  y1 <= y2;  y2 <= y0;
				end
				if (n == 4'd5) begin
					px    <= {2'b00, xmin};
					seen  <= 1'b0;
					state <= S_TRI;
				end
			end

			S_TRI: begin
				ec0 <= en0;  ec1 <= en1;  ec2 <= en2;
				if (row_end) begin
					er0 <= en0;  er1 <= en1;  er2 <= en2;
					px   <= {2'b00, xmin};
					py   <= py + 1'b1;
					seen <= 1'b0;
					if (py[6:0] == ymax)
						state <= S_IDLE;
				end else begin
					px   <= px + 1'b1;
					seen <= in_tri;
				end
			end

			default:
				state <= S_IDLE;
			endcase
		end
	end
endmodule

// 32768 bits in four M9K: a 32768x1 write port against a 4096x8 one.
// Mixed widths are not something Quartus 13.1 infers from Verilog-2001,
// hence the megafunction.
module zx3d_fb (
	input         clk,
	input         we_a,
	input  [14:0] addr_a,
	input         d_a,
	input         we_b,
	input  [11:0] addr_b,
	input  [7:0]  d_b,
	output [7:0]  q_b
);
	altsyncram ram (
		.clock0(clk),
		.wren_a(we_a),
		.address_a(addr_a),
		.data_a(d_a),
		.wren_b(we_b),
		.address_b(addr_b),
		.data_b(d_b),
		.q_b(q_b),
		.q_a(),
		.aclr0(1'b0), .aclr1(1'b0), .addressstall_a(1'b0),
		.addressstall_b(1'b0), .byteena_a(1'b1), .byteena_b(1'b1),
		.clock1(1'b1), .clocken0(1'b1), .clocken1(1'b1), .clocken2(1'b1),
		.clocken3(1'b1), .eccstatus(), .rden_a(1'b1), .rden_b(1'b1)
	);
	defparam
		ram.operation_mode = "BIDIR_DUAL_PORT",
		ram.intended_device_family = "Cyclone IV E",
		ram.lpm_type = "altsyncram",
		ram.width_a = 1,
		ram.widthad_a = 15,
		ram.numwords_a = 32768,
		ram.width_b = 8,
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
