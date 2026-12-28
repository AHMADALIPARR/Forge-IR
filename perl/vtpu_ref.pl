#!/usr/bin/perl
# ========================================================================
# SOVEREIGN LEVIATHAN NODE LICENSE
# License-ID: SL-AGPL3-001 | Covenant-Version: 1.0
# SPDX-License-Identifier: LicenseRef-Sovereign-Leviathan-SL-AGPL3-001
# Copyright (C) 2026 SnapKittyWest. Ahmad Ali Parr, Bel Esprit D'Accord Irrevocable Trust.
# ========================================================================
#
# This file is a covered work under the GNU Affero General Public License,
# version 3, together with the Sovereign Leviathan additional terms.
#
# Hark, though this node be but a spark,
# Its covenant endureth through the dark.
#
# Ignorantia juris non excusat.
# ========================================================================

# SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-SnapKitty-Opaque-1.0
# FORGE v2 vTPU reference oracle: exact BigInt matvec for the 4x4
# ternary tile, out[j] = sum_i in[i]*w[i*4+j]. Emits the 18 named
# parity vectors (6 boundary + 12 seeded-LCG) plus a 512-vector
# seeded fuzz sweep as TSV for v2/test_parity.cpp:
#   tag name in0..in3 w0..w15 out0..out3 cycles macs
# Deterministic: fixed LCG seed, no rand(), no floating point.
use strict;
use warnings;
use Math::BigInt;

my $I64_MIN = Math::BigInt->new('-9223372036854775808');
my $I64_MAX = Math::BigInt->new('9223372036854775807');

# 64-bit LCG (Knuth MMIX constants), state kept exact in BigInt.
my $state = Math::BigInt->new('88172645463325252');
my $MASK  = Math::BigInt->new('18446744073709551615');
sub next_u64 {
    $state->bmul('6364136223846793005')->badd('1442695040888963407')->band($MASK);
    return $state->copy;
}
sub next_range {    # integer in [-$n, $n]
    my ($n) = @_;
    my $r = next_u64()->bmod(2 * $n + 1);
    return $r->numify - $n;
}
sub next_ternary { return next_range(1) }

sub emit {
    my ($tag, $name, $in, $w) = @_;
    my @out;
    for my $j (0 .. 3) {
        my $acc = Math::BigInt->new(0);
        for my $i (0 .. 3) {
            $acc->badd(Math::BigInt->new($in->[$i])->bmul($w->[$i * 4 + $j]));
        }
        die "$name out[$j]=$acc outside int64\n"
            if $acc->bcmp($I64_MIN) < 0 || $acc->bcmp($I64_MAX) > 0;
        push @out, $acc->bstr;
    }
    # 4x4 wavefront: Rows+Cols-1 = 7 cycles, Rows*Cols = 16 MACs.
    print join("\t", $tag, $name, @$in, @$w, @out, 7, 16), "\n";
}

my @zero_w = (0) x 16;
my @one_w  = (1) x 16;
my @alt_w  = map { $_ % 2 ? -1 : 1 } 0 .. 15;
my @ident_w = (1,0,0,0, 0,1,0,0, 0,0,1,0, 0,0,0,1);
my @negid_w = map { -$_ } @ident_w;
my $B60 = '1152921504606846976';    # 2^60; 4 terms stay inside int64

# 6 boundary vectors.
emit('P', 'zero_in',    [0, 0, 0, 0],          \@one_w);
emit('P', 'zero_w',     [5, -7, 9, -11],       \@zero_w);
emit('P', 'identity',   [3, -5, 8, 2],         \@ident_w);
emit('P', 'neg_ident',  [3, -5, 8, 2],         \@negid_w);
emit('P', 'alt_signs',  [1, 2, 3, 4],          \@alt_w);
emit('P', 'big_2pow60', [$B60, "-$B60", $B60, 1], \@ident_w);

# 12 seeded parity vectors, small exact inputs.
for my $k (1 .. 12) {
    my @in = map { next_range(1000) } 1 .. 4;
    my @w  = map { next_ternary() } 1 .. 16;
    emit('P', "lcg_$k", \@in, \@w);
}

# 512-vector fuzz sweep, wider inputs (still exact, no overflow:
# |in| <= 10^6, 4 terms, |out| <= 4*10^6).
for my $k (1 .. 512) {
    my @in = map { next_range(1000000) } 1 .. 4;
    my @w  = map { next_ternary() } 1 .. 16;
    emit('F', "fuzz_$k", \@in, \@w);
}
