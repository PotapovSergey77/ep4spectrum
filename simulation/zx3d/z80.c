// z80.c - a small Z80 without contention, for traffic.py
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
typedef unsigned char u8; typedef unsigned short u16; typedef signed char s8;
static u8 m[65536];
static u8 r[8]; // B C D E H L F A
enum {B, C, D, E, H, L, F, A};
static u8 r2[8];
static u16 pc, sp, ix, iy;
static long long T;
static int ff1;
#define W(h, l) ((u16)(r[h] << 8 | r[l]))
#define SW(h, l, v) do { u16 v_ = (v); r[h] = v_ >> 8; r[l] = v_; } while (0)
enum {SF = 128, ZF = 64, YF = 32, HF = 16, XF = 8, PF = 4, NF = 2, CF = 1};
static int mark, done, objs, carpos, head, speed, acc, nsee;
static FILE *fio, *fst;
static int run, maxrun; static long long t0;
static u8 par(u8 v) { v ^= v >> 4; v ^= v >> 2; v ^= v >> 1; return v & 1 ? 0 : PF; }
static u16 rw(u16 a) { return m[a] | m[(u16)(a + 1)] << 8; }
static void wb(u16 a, u8 v) {
	if (a < 0x5B00) { printf("write to %04x at pc %04x run %d\n", a, pc, run); exit(1); }
	if (a == mark && m[a] != v) {
		if (v == 1) fprintf(fst, "%d", run); else fprintf(fst, " %lld", T - t0);
		t0 = T;
		if (v == 0) {
			int k; run++;
			for (k = 0; k < 4; k++) fprintf(fst, " %d", m[carpos + k]);
			fprintf(fst, " %d %d %d %d %d", m[head], m[head + 1], m[speed], m[acc], m[nsee]);
			for (k = 0; k < 256; k++) fprintf(fst, " %d", m[objs + k]);
			fprintf(fst, "\n");
		}
	}
	m[a] = v;
	if (a == done) {
		int k; FILE *f = fopen("mem.txt", "w");
		for (k = 0x8000; k < 0xC000; k++) fprintf(f, "%02x\n", m[k]);
		fclose(f); fclose(fio); fclose(fst); printf("RUNS %d\n", run); exit(0);
	}
}
static void ww(u16 a, u16 v) { wb(a, v); wb(a + 1, v >> 8); }
static void push(u16 v) { sp -= 2; ww(sp, v); }
static u16 pop(void) { u16 v = rw(sp); sp += 2; return v; }
static void out(u8 p, u8 v) { if (p == 0x6f || p == 0x67) fprintf(fio, "%d %02x\n", p >> 3 & 1, v); }
static u8 in(u8 p) { return p == 0x6f ? 0 : 255; }
static void alu(int op, u8 v) {
	int a = r[A], x, c = r[F] & CF;
	switch (op) {
	case 0: c = 0; case 1: x = a + v + c; r[F] = (x & SF) | (x & 255 ? 0 : ZF) | ((a ^ v ^ x) & HF) | (~(a ^ v) & (a ^ x) & 128 ? PF : 0) | x >> 8; r[A] = x; break;
	case 2: case 7: c = 0; case 3: x = a - v - c; r[F] = (x & SF) | (x & 255 ? 0 : ZF) | ((a ^ v ^ x) & HF) | ((a ^ v) & (a ^ x) & 128 ? PF : 0) | NF | (x >> 8 & 1); if (op != 7) r[A] = x; break;
	case 4: r[A] = a & v; r[F] = HF | par(r[A]) | (r[A] & SF) | (r[A] ? 0 : ZF); break;
	case 5: r[A] = a ^ v; r[F] = par(r[A]) | (r[A] & SF) | (r[A] ? 0 : ZF); break;
	case 6: r[A] = a | v; r[F] = par(r[A]) | (r[A] & SF) | (r[A] ? 0 : ZF); break;
	}
}
static u8 inc(u8 v) { v++; r[F] = (r[F] & CF) | (v & SF) | (v ? 0 : ZF) | (v & 15 ? 0 : HF) | (v == 128 ? PF : 0); return v; }
static u8 dec(u8 v) { v--; r[F] = (r[F] & CF) | NF | (v & SF) | (v ? 0 : ZF) | ((v & 15) == 15 ? HF : 0) | (v == 127 ? PF : 0); return v; }
static int cond(int c) { static const u8 f[4] = {ZF, CF, PF, SF}; return ((r[F] & f[c >> 1]) != 0) == (c & 1); }
static u8 rot(int op, u8 v) {
	int c = 0, o = r[F] & CF;
	switch (op) {
	case 0: c = v >> 7; v = v << 1 | c; break;
	case 1: c = v & 1; v = v >> 1 | c << 7; break;
	case 2: c = v >> 7; v = v << 1 | o; break;
	case 3: c = v & 1; v = v >> 1 | o << 7; break;
	case 4: c = v >> 7; v <<= 1; break;
	case 5: c = v & 1; v = (s8)v >> 1; break;
	case 6: c = v >> 7; v = v << 1 | 1; break;
	case 7: c = v & 1; v >>= 1; break;
	}
	r[F] = c | (v & SF) | (v ? 0 : ZF) | par(v); return v;
}
static u16 add16(u16 a, u16 b) { int x = a + b; r[F] = (r[F] & (SF | ZF | PF)) | x >> 16 | (((a ^ b ^ x) >> 8) & HF); return x; }
static void bad(const char *s, int op) { printf("opcode %s %02x at %04x run %d\n", s, op, pc, run); exit(1); }
static void step(void) {
	int op = m[pc++], x = op >> 6, y = op >> 3 & 7, z = op & 7, pre = 0;
	u16 hl, *px = 0; s8 d = 0; u8 v; u16 w;
	if (op == 0xDD || op == 0xFD) {
		px = op == 0xDD ? &ix : &iy; pre = 1; T += 4;
		op = m[pc++]; x = op >> 6; y = op >> 3 & 7; z = op & 7;
	}
#define HL (px ? *px : W(H, L))
#define SHL(v) do { if (px) *px = (v); else SW(H, L, v); } while (0)
#define EA(extra) (px ? (d = m[pc++], T += (extra), (u16)(*px + d)) : W(H, L))
#define GET(n) ((n) == 4 && px ? *px >> 8 : (n) == 5 && px ? *px & 255 : (n) == 7 ? r[A] : r[n])
#define PUT(n, q) do { u8 q_ = (q); if ((n) == 4 && px) *px = (*px & 255) | q_ << 8; else if ((n) == 5 && px) *px = (*px & 0xff00) | q_; else if ((n) == 7) r[A] = q_; else r[n] = q_; } while (0)
	if (op == 0xCB) {
		if (px) {
			d = m[pc++]; op = m[pc++]; hl = *px + d; v = m[hl]; x = op >> 6; y = op >> 3 & 7; z = op & 7;
			if (z != 6) bad("ddcb", op);
			if (x == 1) { T += 16; r[F] = (r[F] & CF) | HF | (v & 1 << y ? 0 : ZF | PF) | (v & 1 << y & 128); return; }
			T += 19; v = x == 0 ? rot(y, v) : x == 2 ? v & ~(1 << y) : v | 1 << y; wb(hl, v); return;
		}
		op = m[pc++]; x = op >> 6; y = op >> 3 & 7; z = op & 7;
		v = z == 6 ? m[W(H, L)] : GET(z); T += z == 6 ? (x == 1 ? 12 : 15) : 8;
		if (x == 1) { r[F] = (r[F] & CF) | HF | (v & 1 << y ? 0 : ZF | PF) | (v & 1 << y & 128); return; }
		v = x == 0 ? rot(y, v) : x == 2 ? v & ~(1 << y) : v | 1 << y;
		if (z == 6) wb(W(H, L), v); else PUT(z, v);
		return;
	}
	if (op == 0xED) {
		op = m[pc++]; x = op >> 6; y = op >> 3 & 7; z = op & 7;
		static const int hi[4] = {B, D, H, -1};
		int p = y >> 1; u16 rr = p == 3 ? sp : W(hi[p], hi[p] + 1);
		if (x == 1 && z == 2) {
			int a = W(H, L), c = r[F] & CF, q = y & 1 ? a + rr + c : a - rr - c;
			r[F] = ((q >> 8) & SF) | (q & 0xffff ? 0 : ZF) | (((a ^ rr ^ q) >> 8) & HF) | ((y & 1 ? ~(a ^ rr) & (a ^ q) : (a ^ rr) & (a ^ q)) & 0x8000 ? PF : 0) | (y & 1 ? 0 : NF) | (q >> 16 & 1);
			SW(H, L, q); T += 15; return;
		}
		if (x == 1 && z == 3) {
			w = rw(pc); pc += 2; T += 20;
			if (!(y & 1)) ww(w, rr); else if (p == 3) sp = rw(w); else SW(hi[p], hi[p] + 1, rw(w));
			return;
		}
		if (op == 0x44) { v = r[A]; r[A] = 0; alu(2, v); T += 8; return; }
		if (op == 0x79) { out(r[C], r[A]); T += 12; return; }
		if (op == 0xB0 || op == 0xA0 || op == 0xA8 || op == 0xB8) {
			int s = op & 8 ? -1 : 1; wb(W(D, E), m[W(H, L)]);
			SW(H, L, W(H, L) + s); SW(D, E, W(D, E) + s); SW(B, C, W(B, C) - 1);
			r[F] = (r[F] & (SF | ZF | CF)) | (W(B, C) ? PF : 0); T += 16;
			if (op & 16 && W(B, C)) { pc -= 2; T += 5; }
			return;
		}
		if (op == 0xA3 || op == 0xB3) {
			out(r[C], m[W(H, L)]); SW(H, L, W(H, L) + 1); r[B]--; T += 16;
			r[F] = (r[F] & CF) | NF | (r[B] ? 0 : ZF);
			if (op == 0xB3 && r[B]) { pc -= 2; T += 5; }
			return;
		}
		if (op == 0x56 || op == 0x5E || op == 0x47) { T += op == 0x47 ? 9 : 8; return; }
		bad("ed", op);
	}
	switch (x) {
	case 0:
		switch (z) {
		case 0:
			if (y == 0) { T += 4; return; }
			if (y == 1) { u8 a = r[A], f = r[F]; r[A] = r2[A]; r[F] = r2[F]; r2[A] = a; r2[F] = f; T += 4; return; }
			d = m[pc++];
			if (y == 2) { T += 8; if (--r[B]) { pc += d; T += 5; } return; }
			if (y == 3 || cond(y - 4)) { pc += d; T += 5; }
			T += 7; return;
		case 1: {
			int p = y >> 1; u16 rr = p == 0 ? W(B, C) : p == 1 ? W(D, E) : p == 2 ? HL : sp;
			if (y & 1) { w = add16(HL, rr); SHL(w); T += 11; return; }
			w = rw(pc); pc += 2; T += 10;
			if (p == 0) SW(B, C, w); else if (p == 1) SW(D, E, w); else if (p == 2) SHL(w); else sp = w;
			return; }
		case 2:
			switch (y) {
			case 0: wb(W(B, C), r[A]); T += 7; return;
			case 1: r[A] = m[W(B, C)]; T += 7; return;
			case 2: wb(W(D, E), r[A]); T += 7; return;
			case 3: r[A] = m[W(D, E)]; T += 7; return;
			case 4: w = rw(pc); pc += 2; ww(w, HL); T += 16; return;
			case 5: w = rw(pc); pc += 2; w = rw(w); SHL(w); T += 16; return;
			case 6: w = rw(pc); pc += 2; wb(w, r[A]); T += 13; return;
			case 7: w = rw(pc); pc += 2; r[A] = m[w]; T += 13; return;
			}
		case 3: {
			int p = y >> 1, s = y & 1 ? -1 : 1; T += 6;
			if (p == 0) SW(B, C, W(B, C) + s); else if (p == 1) SW(D, E, W(D, E) + s); else if (p == 2) { w = HL + s; SHL(w); } else sp += s;
			return; }
		case 4: case 5:
			if (y == 6) { hl = EA(8); v = m[hl]; v = z == 4 ? inc(v) : dec(v); wb(hl, v); T += 11; return; }
			v = GET(y); v = z == 4 ? inc(v) : dec(v); PUT(y, v); T += 4; return;
		case 6:
			if (y == 6) { hl = EA(5); v = m[pc++]; wb(hl, v); T += 10; return; }
			v = m[pc++]; PUT(y, v); T += 7; return;
		case 7:
			T += 4;
			switch (y) {
			case 0: v = r[A] >> 7; r[A] = r[A] << 1 | v; r[F] = (r[F] & (SF | ZF | PF)) | v; return;
			case 1: v = r[A] & 1; r[A] = r[A] >> 1 | v << 7; r[F] = (r[F] & (SF | ZF | PF)) | v; return;
			case 2: v = r[A] >> 7; r[A] = r[A] << 1 | (r[F] & CF); r[F] = (r[F] & (SF | ZF | PF)) | v; return;
			case 3: v = r[A] & 1; r[A] = r[A] >> 1 | (r[F] & CF) << 7; r[F] = (r[F] & (SF | ZF | PF)) | v; return;
			case 5: r[A] = ~r[A]; r[F] |= HF | NF; return;
			case 6: r[F] = (r[F] & (SF | ZF | PF)) | CF; return;
			case 7: r[F] = (r[F] & (SF | ZF | PF)) | ((r[F] & CF) ? HF : CF); return;
			}
			bad("", op);
		}
	case 1:
		if (op == 0x76) bad("halt", op);
		if (y == 6) { hl = EA(8); wb(hl, z == 7 ? r[A] : r[z]); T += 7; return; }
		if (z == 6) { hl = EA(8); v = m[hl]; if (y == 7) r[A] = v; else r[y] = v; T += 7; return; }
		v = GET(z); PUT(y, v); T += 4; return;
	case 2:
		if (z == 6) { hl = EA(8); alu(y, m[hl]); T += 7; return; }
		alu(y, GET(z)); T += 4; return;
	case 3:
		switch (z) {
		case 0: T += 5; if (cond(y)) { pc = pop(); T += 6; } return;
		case 1:
			if (op == 0xC9) { pc = pop(); T += 10; return; }
			if (op == 0xD9) { int k; for (k = 0; k < 6; k++) { u8 t = r[k]; r[k] = r2[k]; r2[k] = t; } T += 4; return; }
			if (op == 0xE9) { pc = HL; T += 4; return; }
			if (op == 0xF9) { sp = HL; T += 6; return; }
			w = pop(); T += 10;
			if (y == 0) SW(B, C, w); else if (y == 2) SW(D, E, w); else if (y == 4) SHL(w); else { r[A] = w >> 8; r[F] = w; }
			return;
		case 2: w = rw(pc); pc += 2; T += 10; if (cond(y)) pc = w; return;
		case 3:
			if (y == 0) { pc = rw(pc); T += 10; return; }
			if (y == 2) { out(m[pc++], r[A]); T += 11; return; }
			if (y == 3) { r[A] = in(m[pc++]); T += 11; return; }
			if (y == 4) { w = rw(sp); ww(sp, HL); SHL(w); T += 19; return; }
			if (y == 5) { w = W(D, E); SW(D, E, W(H, L)); SW(H, L, w); T += 4; return; }
			T += 4; return;
		case 4: w = rw(pc); pc += 2; T += 10; if (cond(y)) { push(pc); pc = w; T += 7; } return;
		case 5:
			if (op == 0xCD) { w = rw(pc); pc += 2; push(pc); pc = w; T += 17; return; }
			T += 11; push(y == 0 ? W(B, C) : y == 2 ? W(D, E) : y == 4 ? HL : r[A] << 8 | r[F]); return;
		case 6: alu(y, m[pc++]); T += 7; return;
		case 7: bad("rst", op);
		}
	}
}
int main(int n, char **v) {
	FILE *f = fopen("mem.bin", "rb"); if (fread(m, 1, 65536, f) != 65536) return 1; fclose(f);
	mark = atoi(v[1]); done = atoi(v[2]); objs = atoi(v[3]); carpos = atoi(v[4]); head = atoi(v[5]); speed = atoi(v[6]); acc = atoi(v[7]); nsee = atoi(v[8]);
	fio = fopen("io.txt", "w"); fst = fopen("st.txt", "w"); pc = 0x8000;
	while (T < 4000000000000LL) step();
	printf("TIMEOUT pc %04x\n", pc); return 1;
}
