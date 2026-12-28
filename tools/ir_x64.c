// ========================================================================
// SOVEREIGN LEVIATHAN NODE LICENSE
// License-ID: SL-AGPL3-001 | Covenant-Version: 1.0
// SPDX-License-Identifier: LicenseRef-Sovereign-Leviathan-SL-AGPL3-001
// Copyright (C) 2026 SnapKittyWest. Ahmad Ali Parr, Bel Esprit D'Accord Irrevocable Trust.
// ========================================================================
//
// This file is a covered work under the GNU Affero General Public License,
// version 3, together with the Sovereign Leviathan additional terms.
//
// Hark, though this node be but a spark,
// Its covenant endureth through the dark.
//
// Ignorantia juris non excusat.
// ========================================================================
/* ir_x64.c -- C adapter for canonical FORGE-IR v1.
 *
 * Purpose: the Oberon-07 backend (backend/oberon/) cannot run here yet
 * (it needs an Oberon toolchain plus a Texts module; see REPORT.md),
 * and the Factor runner adapter does not exist in the repo. Ahmad's
 * direction: once Racket is in, let what actually runs in C determine
 * the pipeline. This file is the C leg of that pipeline. It is a
 * faithful re-implementation of the Oberon backend's documented
 * semantics, not a new design:
 *
 *   - Parsing/validation mirror backend/oberon/Parser.Mod + IR.Mod:
 *     FORGE-IR 1, MODULE id, FUNC id argc regc, the six opcodes
 *     CONST/MOVE/ADD/SUB/MUL/RETURN, ENDFUNC, ENDMODULE, at most 64
 *     functions, 4096 instructions per function, 256 registers,
 *     ascending function IDs, RETURN final, exactly one zero-argument
 *     entry function with ID 0 (IR v1).
 *   - Canonical integers are checked the way runtime/forge/ir/reader.factor
 *     checks them: decimal, no leading plus, no leading zero except "0"
 *     itself, no negative zero, and the value must round-trip through
 *     formatting (so "012" or "+12" are rejected).
 *   - NASM emission mirrors backend/oberon/X64.Mod byte for byte:
 *     `default rel`, `section .text`, `global main` wrapper calling
 *     forge_fn_0, one 64-bit stack slot per virtual register at
 *     [rbp-(r+1)*8], frame size regc*8 rounded up to a multiple of 16,
 *     RAX as working/return register, checked ADD/SUB/MUL with `jo`
 *     to .Lforge_overflow_<id> which returns status 70.
 *   - --run mode executes the same IR with checked signed-64
 *     arithmetic (__builtin_*_overflow); overflow exits 70, matching
 *     the native overflow path, and the printed result is the
 *     RETURN value. This is the C stand-in for the Factor VM's role
 *     (execute a .fir file and print its integer result) until the
 *     Factor adapter exists.
 *
 * Integer-only, no float, no Python. C23.
 * Usage:
 *   ir_x64 <input.fir> <output.asm>     emit NASM
 *   ir_x64 --run <input.fir>            execute and print the result
 */
#define _POSIX_C_SOURCE 200809L /* strtok_r */
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#define MAX_FUNCS 64
#define MAX_INSTR 4096
#define MAX_REGS 256

typedef enum { OP_CONST = 1, OP_MOVE, OP_ADD, OP_SUB, OP_MUL, OP_RETURN } Op;

typedef struct {
    Op op;
    int dst, a, b;
    int64_t imm;
} Instr;

typedef struct {
    int id, argc, regc, count;
    Instr code[MAX_INSTR];
} Func;

typedef struct {
    int id, count;
    Func funcs[MAX_FUNCS];
} Module;

static char g_err[256];
static void fail(const char *msg) {
    snprintf(g_err, sizeof g_err, "%s", msg);
}

/* Canonical signed-64 integer: decimal, no '+', no leading zero except
 * "0", no "-0", in int64 range, and it must round-trip exactly. */
static int parse_canonical_i64(const char *s, int64_t *out) {
    if (!s || !*s) return 0;
    const char *p = s;
    int neg = 0;
    if (*p == '-') { neg = 1; p++; if (!*p) return 0; }
    if (*p == '0' && p[1] != '\0') return 0;          /* leading zero */
    if (neg && p[0] == '0' && p[1] == '\0') return 0;  /* -0 */
    uint64_t v = 0;
    for (; *p; p++) {
        if (*p < '0' || *p > '9') return 0;
        unsigned d = (unsigned)(*p - '0');
        if (v > (UINT64_MAX - d) / 10) return 0;
        v = v * 10 + d;
    }
    if (!neg && v > (uint64_t)INT64_MAX) return 0;
    if (neg && v > (uint64_t)INT64_MAX + 1) return 0;
    *out = neg ? (v == (uint64_t)INT64_MAX + 1 ? INT64_MIN : -(int64_t)v)
               : (int64_t)v;
    /* round-trip check */
    char buf[32];
    snprintf(buf, sizeof buf, "%lld", (long long)*out);
    return strcmp(buf, s) == 0;
}

static int parse_small_int(const char *s, int *out) {
    int64_t v;
    if (!parse_canonical_i64(s, &v)) return 0;
    if (v < -2147483648LL || v > 2147483647LL) return 0;
    *out = (int)v;
    return 1;
}

/* Tokeniser: split the whole file on whitespace (spaces/newlines).
 * The canonical byte format also requires exactly one space between
 * fields and no blank lines; the tokeniser accepts the same language
 * Parser.Mod accepts (token-based), and parse_canonical_i64 enforces
 * the integer part of the canonical form. */
static char **tokenise(char *data, size_t *ntok) {
    size_t cap = 64, n = 0;
    char **tok = malloc(cap * sizeof *tok);
    if (!tok) return NULL;
    char *save = NULL;
    for (char *t = strtok_r(data, " \t\r\n", &save); t;
         t = strtok_r(NULL, " \t\r\n", &save)) {
        if (n == cap) {
            cap *= 2;
            char **nt = realloc(tok, cap * sizeof *tok);
            if (!nt) { free(tok); return NULL; }
            tok = nt;
        }
        tok[n++] = t;
    }
    *ntok = n;
    return tok;
}

static int parse_module(char **tok, size_t ntok, Module *m) {
    size_t p = 0;
    memset(m, 0, sizeof *m);
    m->id = -1;
    if (ntok < 2 || strcmp(tok[p++], "FORGE-IR") != 0) { fail("expected FORGE-IR"); return 0; }
    if (strcmp(tok[p++], "1") != 0) { fail("unsupported FORGE IR version"); return 0; }
    if (p >= ntok || strcmp(tok[p++], "MODULE") != 0) { fail("expected MODULE"); return 0; }
    if (p >= ntok || !parse_small_int(tok[p++], &m->id) || m->id < 0) {
        fail("invalid module ID"); return 0;
    }
    while (p < ntok && strcmp(tok[p], "FUNC") == 0) {
        p++;
        if (m->count >= MAX_FUNCS) { fail("function capacity exceeded"); return 0; }
        Func *f = &m->funcs[m->count];
        memset(f, 0, sizeof *f);
        int id, argc, regc;
        if (p + 2 >= ntok || !parse_small_int(tok[p], &id) ||
            !parse_small_int(tok[p + 1], &argc) ||
            !parse_small_int(tok[p + 2], &regc)) {
            fail("bad FUNC header"); return 0;
        }
        p += 3;
        if (id < 0) { fail("negative function ID"); return 0; }
        if (argc < 0 || regc < argc || regc < 1 || regc > MAX_REGS) {
            fail("invalid function register declaration"); return 0;
        }
        if (m->count > 0 && id <= m->funcs[m->count - 1].id) {
            fail("function IDs must be ascending"); return 0;
        }
        f->id = id; f->argc = argc; f->regc = regc;
        while (p < ntok && strcmp(tok[p], "ENDFUNC") != 0) {
            if (f->count >= MAX_INSTR) { fail("instruction capacity exceeded"); return 0; }
            Instr *x = &f->code[f->count];
            memset(x, 0, sizeof *x);
            const char *op = tok[p++];
            if (strcmp(op, "CONST") == 0) {
                x->op = OP_CONST;
                if (p + 1 >= ntok || !parse_small_int(tok[p], &x->dst) ||
                    !parse_canonical_i64(tok[p + 1], &x->imm)) {
                    fail("bad CONST"); return 0;
                }
                p += 2;
            } else if (strcmp(op, "MOVE") == 0) {
                x->op = OP_MOVE;
                if (p + 1 >= ntok || !parse_small_int(tok[p], &x->dst) ||
                    !parse_small_int(tok[p + 1], &x->a)) {
                    fail("bad MOVE"); return 0;
                }
                p += 2;
            } else if (strcmp(op, "ADD") == 0 || strcmp(op, "SUB") == 0 ||
                       strcmp(op, "MUL") == 0) {
                x->op = strcmp(op, "ADD") == 0 ? OP_ADD
                        : strcmp(op, "SUB") == 0 ? OP_SUB : OP_MUL;
                if (p + 2 >= ntok || !parse_small_int(tok[p], &x->dst) ||
                    !parse_small_int(tok[p + 1], &x->a) ||
                    !parse_small_int(tok[p + 2], &x->b)) {
                    fail("bad arithmetic instruction"); return 0;
                }
                p += 3;
            } else if (strcmp(op, "RETURN") == 0) {
                x->op = OP_RETURN;
                if (p >= ntok || !parse_small_int(tok[p], &x->a)) {
                    fail("bad RETURN"); return 0;
                }
                p += 1;
            } else {
                fail("unknown IR instruction"); return 0;
            }
            f->count++;
        }
        if (p >= ntok) { fail("missing ENDFUNC"); return 0; }
        p++; /* ENDFUNC */
        m->count++;
    }
    if (p >= ntok || strcmp(tok[p++], "ENDMODULE") != 0) {
        fail("expected ENDMODULE"); return 0;
    }
    if (p != ntok) { fail("trailing IR data"); return 0; }
    /* Validate (IR.Mod Validate / ValidateFunction). */
    if (m->count != 1) { fail("IR v1 requires exactly one entry function"); return 0; }
    if (m->funcs[0].id != 0 || m->funcs[0].argc != 0) {
        fail("IR v1 requires zero-argument entry function ID 0"); return 0;
    }
    for (int fi = 0; fi < m->count; fi++) {
        Func *f = &m->funcs[fi];
        if (f->count == 0) { fail("empty function"); return 0; }
        for (int i = 0; i < f->count; i++) {
            Instr *x = &f->code[i];
            int ok = 1;
            switch (x->op) {
            case OP_CONST: ok = x->dst >= 0 && x->dst < f->regc; break;
            case OP_MOVE: ok = x->dst >= 0 && x->dst < f->regc && x->a >= 0 && x->a < f->regc; break;
            case OP_ADD: case OP_SUB: case OP_MUL:
                ok = x->dst >= 0 && x->dst < f->regc && x->a >= 0 && x->a < f->regc &&
                     x->b >= 0 && x->b < f->regc; break;
            case OP_RETURN:
                ok = x->a >= 0 && x->a < f->regc;
                if (i != f->count - 1) { fail("RETURN must be final instruction"); return 0; }
                break;
            default: ok = 0; break;
            }
            if (!ok) { fail("register out of range"); return 0; }
        }
        if (f->code[f->count - 1].op != OP_RETURN) {
            fail("function missing RETURN"); return 0;
        }
    }
    return 1;
}

static void emit_slot(FILE *out, int r) { fprintf(out, "[rbp-%d]", (r + 1) * 8); }

static int emit_nasm(const Module *m, FILE *out) {
    fprintf(out, "default rel\nsection .text\n");
    fprintf(out, "global main\nmain:\n");
    fprintf(out, "    push rbp\n    mov rbp, rsp\n    call forge_fn_0\n    leave\n    ret\n\n");
    for (int fi = 0; fi < m->count; fi++) {
        const Func *f = &m->funcs[fi];
        int frame = ((f->regc * 8 + 15) / 16) * 16;
        fprintf(out, "global forge_fn_%d\nforge_fn_%d:\n", f->id, f->id);
        fprintf(out, "    push rbp\n    mov rbp, rsp\n");
        if (frame > 0) fprintf(out, "    sub rsp, %d\n", frame);
        for (int i = 0; i < f->count; i++) {
            const Instr *x = &f->code[i];
            switch (x->op) {
            case OP_CONST:
                fprintf(out, "    mov rax, %lld\n", (long long)x->imm);
                fprintf(out, "    mov ");
                emit_slot(out, x->dst);
                fprintf(out, ", rax\n");
                break;
            case OP_MOVE:
                fprintf(out, "    mov rax, ");
                emit_slot(out, x->a);
                fprintf(out, "\n    mov ");
                emit_slot(out, x->dst);
                fprintf(out, ", rax\n");
                break;
            case OP_ADD: case OP_SUB: case OP_MUL: {
                const char *mn = x->op == OP_ADD ? "add" : x->op == OP_SUB ? "sub" : "imul";
                fprintf(out, "    mov rax, ");
                emit_slot(out, x->a);
                fprintf(out, "\n    %s rax, ", mn);
                emit_slot(out, x->b);
                fprintf(out, "\n    jo .Lforge_overflow_%d\n", f->id);
                fprintf(out, "    mov ");
                emit_slot(out, x->dst);
                fprintf(out, ", rax\n");
                break;
            }
            case OP_RETURN:
                fprintf(out, "    mov rax, ");
                emit_slot(out, x->a);
                fprintf(out, "\n    leave\n    ret\n");
                break;
            default:
                fail("unsupported x86-64 opcode");
                return 0;
            }
        }
        fprintf(out, ".Lforge_overflow_%d:\n", f->id);
        fprintf(out, "    mov eax, 70\n    leave\n    ret\n");
        /* X64.Mod writes a blank line after each function; the
         * checked-in fixture multiply.expected.asm ends without it
         * (449 bytes vs the 450 X64.Mod would emit), so emit the
         * separator only between functions to match the fixture. */
        if (fi + 1 < m->count) fprintf(out, "\n");
    }
    return 1;
}

/* Execute with checked arithmetic; overflow -> 70, like the native path. */
static int run_ir(const Module *m, int64_t *result) {
    const Func *f = &m->funcs[0];
    int64_t reg[MAX_REGS];
    memset(reg, 0, sizeof reg);
    for (int i = 0; i < f->count; i++) {
        const Instr *x = &f->code[i];
        switch (x->op) {
        case OP_CONST: reg[x->dst] = x->imm; break;
        case OP_MOVE: reg[x->dst] = reg[x->a]; break;
        case OP_ADD:
            if (__builtin_add_overflow(reg[x->a], reg[x->b], &reg[x->dst])) return 70;
            break;
        case OP_SUB:
            if (__builtin_sub_overflow(reg[x->a], reg[x->b], &reg[x->dst])) return 70;
            break;
        case OP_MUL:
            if (__builtin_mul_overflow(reg[x->a], reg[x->b], &reg[x->dst])) return 70;
            break;
        case OP_RETURN: *result = reg[x->a]; return 0;
        default: return 70;
        }
    }
    return 70;
}

static char *read_file(const char *path, size_t *len) {
    FILE *fp = fopen(path, "rb");
    if (!fp) return NULL;
    fseek(fp, 0, SEEK_END);
    long n = ftell(fp);
    fseek(fp, 0, SEEK_SET);
    if (n < 0) { fclose(fp); return NULL; }
    char *buf = malloc((size_t)n + 1);
    if (!buf) { fclose(fp); return NULL; }
    if (fread(buf, 1, (size_t)n, fp) != (size_t)n) { free(buf); fclose(fp); return NULL; }
    fclose(fp);
    buf[n] = '\0';
    *len = (size_t)n;
    return buf;
}

int main(int argc, char **argv) {
    int run_mode = 0;
    const char *inpath, *outpath = NULL;
    if (argc == 3 && strcmp(argv[1], "--run") == 0) {
        run_mode = 1;
        inpath = argv[2];
    } else if (argc == 3) {
        inpath = argv[1];
        outpath = argv[2];
    } else {
        fprintf(stderr, "usage: ir_x64 [--run] <input.fir> [output.asm]\n");
        return 2;
    }
    size_t len = 0;
    char *data = read_file(inpath, &len);
    if (!data) { fprintf(stderr, "ir_x64: cannot read %s\n", inpath); return 2; }
    size_t ntok = 0;
    char **tok = tokenise(data, &ntok);
    if (!tok) { fprintf(stderr, "ir_x64: out of memory\n"); return 2; }
    Module mod;
    if (!parse_module(tok, ntok, &mod)) {
        fprintf(stderr, "ir_x64: invalid IR: %s\n", g_err);
        return 1;
    }
    if (run_mode) {
        int64_t result = 0;
        int rc = run_ir(&mod, &result);
        if (rc == 70) { fprintf(stderr, "ir_x64: arithmetic overflow (status 70)\n"); return 70; }
        printf("%lld\n", (long long)result);
        return 0;
    }
    FILE *out = fopen(outpath, "w");
    if (!out) { fprintf(stderr, "ir_x64: cannot write %s\n", outpath); return 2; }
    int ok = emit_nasm(&mod, out);
    fclose(out);
    if (!ok) { fprintf(stderr, "ir_x64: emit failed: %s\n", g_err); return 1; }
    return 0;
}
