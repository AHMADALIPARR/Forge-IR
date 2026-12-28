#!/usr/bin/env perl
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
# Parity gate for modula2/ForgeDesc.def/.mod and
# backend/oberon/ForgeElf.Mod against isa/array_rtx.h (canonical
# 96-byte descriptor) and the borrow rules in v2/ABI-LOCK.md.
# gm2 and obnc are absent on this host: sources are NOT compiled
# here, no compile claim. This script checks constant/layout
# parity by parsing all three sources and runs the reference
# borrow-transition vectors the sources encode.
use strict;
use warnings;
use FindBin qw($Bin);
my $root = "$Bin/..";
my $fail = 0;
sub check { my ($name, $ok) = @_; print(($ok ? "ok" : "FAIL"), " $name\n"); $fail++ unless $ok; }
sub slurp { my ($p) = @_; open my $fh, '<', $p or die "$p: $!"; local $/; <$fh> }

my $hdr = slurp("$root/isa/array_rtx.h");
my $def = slurp("$root/modula2/ForgeDesc.def");
my $mod = slurp("$root/modula2/ForgeDesc.mod");
my $ob  = slurp("$root/backend/oberon/ForgeElf.Mod");

# canonical constants from the C header
my %canon;
$canon{$1} = $2 while $hdr =~ /#define\s+(FORGE_\w+)\s+(\d+)u?\b/g;

# Modula-2: Name = value;   Oberon: Name* = value;
sub consts {
    my ($src) = @_;
    my %c;
    $c{$1} = $2 while $src =~ /\b(\w+)\*?\s*=\s*(\d+)\s*;/g;
    return %c;
}
my %m2 = consts($def);
my %ob = consts($ob);

my @pairs = (
    [qw(FORGE_BORROW_OWNED    Owned    Owned)],
    [qw(FORGE_BORROW_SHARED   BorrowRO BorrowRO)],
    [qw(FORGE_BORROW_MUT      BorrowRW BorrowRW)],
    [qw(FORGE_BORROW_CONSUMED Consumed Consumed)],
    [qw(FORGE_CAP_USER        CapUser   CapUser)],
    [qw(FORGE_CAP_PROVED      CapProved CapProved)],
    [qw(FORGE_CAP_RING0       CapRing0  CapRing0)],
    [qw(FORGE_MODE_TRANSPOSE  ModeTranspose ModeTranspose)],
    [qw(FORGE_MODE_REVERSE    ModeReverse   ModeReverse)],
    [qw(FORGE_MODE_PURE       ModePure      ModePure)],
    [qw(FORGE_MODE_MEMO       ModeMemo      ModeMemo)],
    [qw(FORGE_ARRAY_MAX_RANK  MaxRank   MaxRank)],
    [qw(FORGE_ARR_REGION_OFF  OffRegion OffRegion)],
    [qw(FORGE_ARR_BASE_OFF    OffBase   OffBase)],
    [qw(FORGE_ARR_OFFSET_OFF  OffOffset OffOffset)],
    [qw(FORGE_ARR_SHAPE_OFF   OffShape  OffShape)],
    [qw(FORGE_ARR_STRIDE_OFF  OffStride OffStride)],
    [qw(FORGE_ARR_LEN_OFF     OffLen    OffLen)],
    [qw(FORGE_ARR_CAP_OFF     OffCap    OffCap)],
    [qw(FORGE_ARR_SPAN_OFF    OffSpan   OffSpan)],
    [qw(FORGE_ARR_STATE_OFF   OffState  OffState)],
    [qw(FORGE_ARR_MODE_OFF    OffMode   OffMode)],
    [qw(FORGE_ARR_RANK_OFF    OffRank   OffRank)],
    [qw(FORGE_ARR_SHARED_OFF  OffShared OffShared)],
    [qw(FORGE_ARR_GEN_OFF     OffGen    OffGen)],
    [qw(FORGE_ARR_MEMO_OFF    OffMemo   OffMemo)],
    [qw(FORGE_ARR_SIZE        DescSize  DescSize)],
);
my $parity = 0;
for my $p (@pairs) {
    my ($c, $m, $o) = @$p;
    my $ok = defined $canon{$c} && defined $m2{$m} && defined $ob{$o}
        && $canon{$c} == $m2{$m} && $canon{$c} == $ob{$o};
    $parity++ if $ok;
    check("parity $c=$canon{$c} m2.$m oberon.$o", $ok);
}
print "constant_parity=$parity/", scalar(@pairs), "\n";

# status codes 0/70/71 both sources
check("status m2",     $m2{StatusOk} == 0 && $m2{StatusBounds} == 70 && $m2{StatusBorrow} == 71);
check("status oberon", $ob{StatusOk} == 0 && $ob{StatusBounds} == 70 && $ob{StatusBorrow} == 71);

# DAG seal shape in Oberon source
check("dag shape 42/171/61/278",
    $ob{DagProductions} == 42 && $ob{DagNodes} == 171
    && $ob{DagShared} == 61 && $ob{DagChecks} == 278);

# procedure surface present in def, mod, and Oberon module
for my $proc (qw(ValidateBounds AcquireRO AcquireRW Release Consume RangesCompatible)) {
    check("proc $proc def+mod+oberon",
        $def =~ /\b$proc\b/ && $mod =~ /\b$proc\b/ && $ob =~ /\b$proc\b/);
}
check("oberon EmitElfHarness", $ob =~ /PROCEDURE EmitElfHarness/);
check("oberon write/exit syscalls in emitted NASM",
    $ob =~ /mov eax, 1/ && $ob =~ /mov eax, 60/ && $ob =~ /mov edx, 279/);

# reference borrow-transition vectors (v2/ABI-LOCK.md rules),
# the exact semantics both sources encode
my %S = (OWNED => 0, RO => 1, RW => 2, CONSUMED => 3);
sub ref_op {
    my ($h, $op, $arg) = @_;
    my ($st, $shared, $gen, $cap) = @$h;
    if ($op eq 'ro') {
        return 71 if $st == 2 || $st == 3;
        $shared = $st == 0 ? 1 : $shared + 1; $st = 1;
    } elsif ($op eq 'rw') {
        return 71 unless $st == 0; $st = 2;
    } elsif ($op eq 'release') {
        if ($st == 1) { $shared--; $st = 0 if $shared == 0; }
        elsif ($st == 2) { $st = 0; $gen++; }
        else { return 71 }
    } elsif ($op eq 'consume') {
        return 71 unless $st == 0 && $arg == $gen && $cap >= 1;
        $st = 3; $gen++;
    }
    @$h = ($st, $shared, $gen, $cap);
    return 0;
}
my @vectors = (
    # [ops..., expected statuses]
    [['ro','ro','release','release'], [0,0,0,0]],
    [['rw','release'],                [0,0]],
    [['ro','rw'],                     [0,71]],   # RW over active RO
    [['rw','ro'],                     [0,71]],   # RO over RW
    [['rw','rw'],                     [0,71]],
    [['release'],                     [71]],     # release OWNED
    [['consume:7','ro'],              [0,71]],   # consumed terminal
    [['consume:7','consume:8'],       [0,71]],   # no re-consume
    [['consume:6'],                   [71]],     # stale token
    [['ro','consume:7'],              [0,71]],   # consume borrowed
    [['rw','release','consume:7'],    [0,0,71]], # gen bumped by RW release
    [['rw','release','consume:8'],    [0,0,0]],
);
my $vpass = 0;
for my $i (0 .. $#vectors) {
    my ($ops, $want) = @{$vectors[$i]};
    my $h = [0, 0, 7, 1];  # OWNED, shared 0, gen 7, PROVED
    my @got = map { my ($op, $arg) = split /:/; ref_op($h, $op, $arg // 0) } @$ops;
    my $ok = "@got" eq "@$want";
    $vpass++ if $ok;
    check("vector $i [@$ops] -> [@got]", $ok);
}
# unproved consume rejects
my $h = [0, 0, 7, 0];
check("consume unproved rejects", ref_op($h, 'consume', 7) == 71);
print "borrow_vectors=$vpass/", scalar(@vectors), "\n";

# toolchain presence, exact
for my $tool (qw(gm2 obnc)) {
    my $path = `command -v $tool 2>/dev/null`; chomp $path;
    if (!$path && -x "$ENV{HOME}/workspace/.tools/obnc/bin/$tool") {
        $path = "$ENV{HOME}/workspace/.tools/obnc/bin/$tool";
    }
    print "$tool=", ($path ? $path : "absent_no_compile_claim"), "\n";
}

print $fail ? "FAIL oberon_modula_parity failures=$fail\n" : "PASS oberon_modula_parity\n";
exit($fail ? 1 : 0);
