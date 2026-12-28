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
# FORGE array descriptor checker. Canonical layout: isa/array.inc
# (96 B descriptor: region+0 base_slot+8 offset+16 shape_ptr+24
# stride_ptr+32 len+40 capacity+48 span+56 borrow_state+64 u32
# mode+68 u32 rank+72 u32 shared_count+76 u32 generation+80
# memo_tag+88); borrow states isa/borrow.inc; proof mirror
# proof/ForgeArray.sats/.dats.
# Mode bits: TRANSPOSE=1 REVERSE=2 PURE=4 MEMO=8.
# Rules: prod(shape) exact u64 and <= capacity; every touched slot
# offset+sum(idx*stride) inside [0,capacity); rank<=8; reductions
# borrow SHARED over the touched range, in-place write borrows MUT;
# overlapping same-region borrows reject if either is MUT (shared+
# shared and disjoint pass); transpose/reverse are views (no copy,
# involutions); fold is deterministic logical row-major order with
# exact integer arithmetic; memoization only for PURE nodes, keyed
# by (region,offset,shape,stride,mode,generation,op) so a write or
# consume generation bump misses instead of stale-hitting;
# @prove/Ring-0 handoff consumes OWNED->CONSUMED, generation++.
# Usage: array_check.pl          self-tests
#        array_check.pl FILE     trace, one op per line:
#   region NAME CAP | data REGION v,v,... |
#   array NAME REGION OFFSET SHAPE STRIDE [pure|impure]
#     SHAPE/STRIDE comma lists, STRIDE '-' = row-major contiguous
#   view_transpose DST SRC | view_reverse DST SRC AXIS
#   borrow_shared|borrow_mut|release|read|write|prove NAME
#   fold NAME OP | memo NAME OP      OP=sum|and|or|xor|sub|hash
#   consume NAME TOKEN | ring0 NAME TOKEN | exit_scope
# Exit 0 legal; exit 1 first violation named on stderr.
use strict;
use warnings;
use Math::BigInt;

use constant {
    OWNED => 0, BORROWED_SHARED => 1, BORROWED_MUT => 2, CONSUMED => 3,
    CAP_USER => 0, CAP_PROVED => 1, CAP_RING0 => 2,
    MODE_TRANSPOSE => 1, MODE_REVERSE => 2, MODE_PURE => 4, MODE_MEMO => 8,
    MAX_RANK => 8,
};
my @STATE_NAME = qw(OWNED BORROWED_SHARED BORROWED_MUT CONSUMED);
my $U64_MAX = Math::BigInt->new('18446744073709551615');

sub bi { Math::BigInt->new($_[0]) }

sub new_checker {
    my (%region, %arr, %memo);
    my $memo_hits = 0;
    my $fail = sub { die "array violation: $_[0]\n" };
    my $getr = sub { $fail->("unknown region $_[0]") unless $region{$_[0]}; $region{$_[0]} };
    my $geta = sub { $fail->("unknown array $_[0]")  unless $arr{$_[0]};    $arr{$_[0]} };

    # Validate shape/stride/offset against region capacity; return
    # (len, lo, hi) as BigInt/plain ints. Exact u64 prod check.
    my $validate = sub {
        my ($r, $offset, $shape, $stride) = @_;
        $fail->("rank " . scalar(@$shape) . " > " . MAX_RANK) if @$shape > MAX_RANK;
        $fail->("shape/stride rank mismatch") if @$shape != @$stride;
        my $len = bi(1);
        for my $d (@$shape) {
            $fail->("dimension $d outside unsigned 64")
                if bi($d)->is_neg || bi($d)->bcmp($U64_MAX) > 0;
            $len = $len->bmul(bi($d));
            $fail->("prod(shape) overflow unsigned 64") if $len->bcmp($U64_MAX) > 0;
        }
        $len = bi(0) if grep { $_ == 0 } @$shape;
        $fail->("len $len > capacity $r->{cap}") if $len->bcmp(bi($r->{cap})) > 0;
        # touched range: offset + sum over axes of [min(0,(d-1)*s),
        # max(0,(d-1)*s)]; all index math exact, bounds checked.
        my ($lo, $hi) = (bi($offset), bi($offset));
        for my $i (0 .. $#$shape) {
            next if $shape->[$i] == 0;
            my $ext = bi($shape->[$i] - 1)->bmul(bi($stride->[$i]));
            if ($ext->is_neg) { $lo = $lo->badd($ext) } else { $hi = $hi->badd($ext) }
        }
        if ($len->is_pos) {
            $fail->("touched range [$lo,$hi] outside region capacity $r->{cap}")
                if $lo->is_neg || $hi->bcmp(bi($r->{cap} - 1)) > 0;
        }
        return ($len->numify, $lo->numify, $hi->numify);
    };

    my $mkdesc = sub {
        my ($name, $rname, $offset, $shape, $stride, $mode) = @_;
        $fail->("array $name redeclared") if $arr{$name};
        my $r = $getr->($rname);
        my ($len, $lo, $hi) = $validate->($r, $offset, $shape, $stride);
        $arr{$name} = {
            region => $rname, base_slot => $lo, offset => $offset,
            shape => [@$shape], stride => [@$stride], len => $len,
            capacity => $r->{cap}, span => $len ? $hi - $lo + 1 : 0,
            lo => $lo, hi => $hi, state => OWNED, mode => $mode,
            rank => scalar(@$shape), count => 0,
            gen => $r->{gen}, cap => CAP_USER,
        };
        return $arr{$name};
    };

    # Active borrow ranges per region, for overlap rejection.
    my @active;   # {name, region, lo, hi, state}
    my $borrow = sub {
        my ($name, $want) = @_;
        my $a = $geta->($name);
        if ($want == BORROWED_SHARED) {
            $fail->("borrow_shared $name from $STATE_NAME[$a->{state}]")
                unless $a->{state} == OWNED || $a->{state} == BORROWED_SHARED;
        } else {
            $fail->("borrow_mut $name from $STATE_NAME[$a->{state}] (double-mut/aliasing)")
                unless $a->{state} == OWNED;
        }
        for my $b (@active) {
            next if $b->{name} eq $name && $want == BORROWED_SHARED;
            next unless $b->{region} eq $a->{region};
            my $overlap = $a->{lo} <= $b->{hi} && $b->{lo} <= $a->{hi} && $a->{len} && $b->{len};
            next unless $overlap;
            $fail->("overlapping mutable borrow: $name vs $b->{name} on region $a->{region}")
                if $want == BORROWED_MUT || $b->{state} == BORROWED_MUT;
        }
        if ($want == BORROWED_SHARED) { $a->{count}++; $a->{state} = BORROWED_SHARED }
        else { $a->{state} = BORROWED_MUT }
        push @active, { name => $name, region => $a->{region},
                        lo => $a->{lo}, hi => $a->{hi}, len => $a->{len}, state => $want };
    };
    my $release = sub {
        my ($name) = @_;
        my $a = $geta->($name);
        if ($a->{state} == BORROWED_MUT) {
            $a->{state} = OWNED;
            $region{$a->{region}}->{gen}++;   # write invalidates memo keys
            $a->{gen} = $region{$a->{region}}->{gen};
        } elsif ($a->{state} == BORROWED_SHARED) {
            $a->{state} = OWNED if --$a->{count} == 0;
        } else { $fail->("release $name from $STATE_NAME[$a->{state}]") }
        for my $i (reverse 0 .. $#active) {
            if ($active[$i]{name} eq $name) { splice @active, $i, 1; last }
        }
    };

    # Logical row-major element values (deterministic order).
    my $elements = sub {
        my ($a) = @_;
        my $r = $region{$a->{region}};
        my @idx = (0) x $a->{rank};
        my @vals;
        return () if $a->{len} == 0;
        while (1) {
            my $pos = $a->{offset};
            $pos += $idx[$_] * $a->{stride}[$_] for 0 .. $a->{rank} - 1;
            push @vals, $r->{data}[$pos] // 0;
            my $axis = $a->{rank} - 1;
            while ($axis >= 0 && ++$idx[$axis] >= $a->{shape}[$axis]) {
                $idx[$axis] = 0; $axis--;
            }
            last if $axis < 0;
        }
        return @vals;
    };

    my $fold = sub {
        my ($name, $op) = @_;
        my $a = $geta->($name);
        $borrow->($name, BORROWED_SHARED);       # reduction = shared borrow
        my @v = $elements->($a);
        $release->($name);
        $fail->("fold $op of empty array $name") unless @v;
        my $acc = bi($v[0]);
        for my $x (@v[1 .. $#v]) {
            my $b = bi($x);
            if    ($op eq 'sum')  { $acc = $acc->badd($b) }
            elsif ($op eq 'and')  { $acc = $acc->band($b) }
            elsif ($op eq 'or')   { $acc = $acc->bior($b) }
            elsif ($op eq 'xor')  { $acc = $acc->bxor($b) }
            elsif ($op eq 'sub')  { $acc = $acc->bsub($b) }
            elsif ($op eq 'hash') { $acc = $acc->bmul(31)->badd($b)->bmod(bi(2)->bpow(64)) }
            else { $fail->("unknown fold op $op") }
        }
        return $acc->bstr;
    };

    return {
        region => sub {
            my ($n, $cap) = @_;
            $fail->("region $n redeclared") if $region{$n};
            $fail->("capacity $cap outside unsigned 64")
                if bi($cap)->is_neg || bi($cap)->bcmp($U64_MAX) > 0 || $cap == 0;
            $region{$n} = { cap => $cap + 0, gen => 1, data => [] };
        },
        data => sub {
            my ($n, $csv) = @_;
            my $r = $getr->($n);
            my @v = split /,/, $csv;
            $fail->("data length " . scalar(@v) . " > capacity $r->{cap}") if @v > $r->{cap};
            $r->{data} = [map { $_ + 0 } @v];
        },
        array => sub {
            my ($n, $rn, $off, $shape_csv, $stride_csv, $purity) = @_;
            my @shape = $shape_csv eq '-' ? () : split /,/, $shape_csv;
            my @stride;
            if ($stride_csv eq '-') {           # row-major contiguous
                my $s = 1;
                for my $d (reverse @shape) { unshift @stride, $s; $s *= $d }
            } else { @stride = split /,/, $stride_csv }
            my $mode = (defined $purity && $purity eq 'impure') ? 0 : MODE_PURE;
            $mkdesc->($n, $rn, $off + 0, \@shape, \@stride, $mode);
        },
        view_transpose => sub {
            my ($dst, $src) = @_;
            my $a = $geta->($src);
            $fail->("transpose $src rank $a->{rank} != 2") unless $a->{rank} == 2;
            $fail->("view of CONSUMED $src") if $a->{state} == CONSUMED;
            $mkdesc->($dst, $a->{region}, $a->{offset},
                      [reverse @{$a->{shape}}], [reverse @{$a->{stride}}],
                      $a->{mode} ^ MODE_TRANSPOSE);
        },
        view_reverse => sub {
            my ($dst, $src, $axis) = @_;
            my $a = $geta->($src);
            $fail->("reverse axis $axis >= rank $a->{rank}") if $axis >= $a->{rank};
            $fail->("view of CONSUMED $src") if $a->{state} == CONSUMED;
            my @shape = @{$a->{shape}};
            my @stride = @{$a->{stride}};
            my $off = $a->{offset} + ($shape[$axis] - 1) * $stride[$axis];
            $stride[$axis] = -$stride[$axis];
            $mkdesc->($dst, $a->{region}, $off, \@shape, \@stride,
                      $a->{mode} ^ MODE_REVERSE);
        },
        borrow_shared => sub { $borrow->($_[0], BORROWED_SHARED) },
        borrow_mut    => sub { $borrow->($_[0], BORROWED_MUT) },
        release       => $release,
        read => sub {
            my $a = $geta->($_[0]);
            $fail->("read of CONSUMED $_[0] (re-entry)") if $a->{state} == CONSUMED;
        },
        write => sub {
            my ($n, $pos, $val) = @_;
            my $a = $geta->($n);
            $fail->("write $n requires BORROWED_MUT, is $STATE_NAME[$a->{state}]")
                unless $a->{state} == BORROWED_MUT;
            if (defined $pos) {
                $fail->("write slot $pos outside [$a->{lo},$a->{hi}]")
                    if $pos < $a->{lo} || $pos > $a->{hi};
                $region{$a->{region}}->{data}[$pos] = $val + 0;
            }
        },
        prove => sub {
            my $a = $geta->($_[0]);
            $fail->("prove on CONSUMED $_[0]") if $a->{state} == CONSUMED;
            $a->{cap} = CAP_PROVED if $a->{cap} < CAP_PROVED;
        },
        fold => sub { print "fold $_[0] $_[1]=" . $fold->($_[0], $_[1]) . "\n" },
        memo => sub {
            my ($n, $op) = @_;
            my $a = $geta->($n);
            $fail->("memo of impure node $n (MODE_PURE clear)")
                unless $a->{mode} & MODE_PURE;
            $fail->("memo of $n while $STATE_NAME[$a->{state}]")
                if $a->{state} == BORROWED_MUT || $a->{state} == CONSUMED;
            my $key = join '|', $a->{region}, $a->{offset},
                join(',', @{$a->{shape}}), join(',', @{$a->{stride}}),
                ($a->{mode} & ~MODE_MEMO), $region{$a->{region}}->{gen}, $op;
            if (exists $memo{$key}) {
                $memo_hits++;
                print "memo $n $op=$memo{$key} hit\n";
                return $memo{$key};
            }
            my $v = $fold->($n, $op);
            $memo{$key} = $v;
            $a->{mode} |= MODE_MEMO;
            print "memo $n $op=$v miss\n";
            return $v;
        },
        consume => sub {
            my ($n, $tok) = @_;
            my $a = $geta->($n);
            $fail->("consume $n while $STATE_NAME[$a->{state}] (return-before-exit)")
                unless $a->{state} == OWNED;
            $fail->("stale token for $n: presented $tok, current $a->{gen}")
                unless defined $tok && $tok == $a->{gen};
            $a->{state} = CONSUMED;
            $a->{gen}++;
            $a->{mode} &= ~MODE_MEMO;
        },
        ring0 => sub {
            my ($n, $tok) = @_;
            my $a = $geta->($n);
            $fail->("ring0 $n without cleared \@prove") unless $a->{cap} >= CAP_PROVED;
            $fail->("ring0 $n while $STATE_NAME[$a->{state}]") unless $a->{state} == OWNED;
            $fail->("stale/consumed token for ring0 $n")
                unless defined $tok && $tok == $a->{gen};
            $a->{state} = CONSUMED;
            $a->{gen}++;
            $a->{cap} = CAP_RING0;
            $a->{mode} &= ~MODE_MEMO;
        },
        exit_scope => sub {
            for my $n (sort keys %arr) {
                my $a = $arr{$n};
                $fail->("leaked borrow at exit_scope: $n is $STATE_NAME[$a->{state}]")
                    if $a->{state} == BORROWED_SHARED || $a->{state} == BORROWED_MUT;
            }
        },
        _desc => sub { $geta->($_[0]) },
        _fold => $fold,
        _hits => sub { $memo_hits },
    };
}

sub run_trace {
    my (@lines) = @_;
    my $c = new_checker();
    for my $line (@lines) {
        $line =~ s/#.*//;
        my @f = split ' ', $line;
        next unless @f;
        my ($op, @arg) = @f;
        die "unknown op $op\n" unless $c->{$op} && $op !~ /^_/;
        $c->{$op}->(@arg);
    }
    return $c;
}

if (@ARGV) {
    open my $fh, '<', $ARGV[0] or die "open $ARGV[0]: $!\n";
    my @lines = <$fh>;
    eval { run_trace(@lines) };
    if ($@) { print STDERR $@; exit 1 }
    print "PASS array_check $ARGV[0]\n";
    exit 0;
}

# ---- self-tests ----
# Region 2x3 matrix [1 2 3 / 4 5 6], disjoint tail [10 20], cap 16.
my @base = (
    'region r 16',
    'data r 1,2,3,4,5,6,0,0,10,20',
    'array m r 0 2,3 -',            # shape 2x3 stride 3,1 len 6
    'array tail r 8 2 -',           # disjoint slots 8..9
);
my $c = run_trace(@base,
    'view_transpose mt m',          # 3x2 stride 1,3
    'view_reverse mr m 1',          # offset 2 stride 3,-1
    'view_reverse mrr mr 1',        # involution: back to m geometry
    'view_transpose mtt mt',        # involution
    'borrow_shared m', 'borrow_shared mt',   # shared+shared overlap ok
    'release mt', 'release m',
    'borrow_mut tail', 'write tail 8 11', 'release tail',
    'prove m', 'exit_scope',
);
my $m = $c->{_desc}->('m');
my $mrr = $c->{_desc}->('mrr');
my $mtt = $c->{_desc}->('mtt');
die "FAIL descriptor len/span\n" unless $m->{len} == 6 && $m->{span} == 6 && $m->{rank} == 2;
die "FAIL reverse involution\n"
    unless $mrr->{offset} == $m->{offset}
        && join(',', @{$mrr->{stride}}) eq join(',', @{$m->{stride}})
        && !($mrr->{mode} & MODE_REVERSE);
die "FAIL transpose involution\n"
    unless join(',', @{$mtt->{shape}}) eq '2,3'
        && join(',', @{$mtt->{stride}}) eq '3,1'
        && !($mtt->{mode} & MODE_TRANSPOSE);
print "descriptor=ok len=6 span=6 rank=2 transpose_involution=ok reverse_involution=ok\n";

# Deterministic fold: logical order, exact. sum=21 both views;
# sub fold m=-19, mr logical 3,2,1,6,5,4 -> -15; hash fold
# distinguishes traversal order: m=30569571 mt=32387721. Repeat identical.
my $f1 = $c->{_fold}->('m', 'sub');
my $f2 = $c->{_fold}->('m', 'sub');
my $ft = $c->{_fold}->('mt', 'hash');
my $fr = $c->{_fold}->('mr', 'sub');
my $fs = $c->{_fold}->('mt', 'sum');
die "FAIL fold values $f1 $ft $fr $fs\n"
    unless $f1 eq '-19' && $ft eq '32387721' && $fr eq '-15' && $fs eq '21';
die "FAIL fold nondeterministic\n" unless $f1 eq $f2;
print "fold_deterministic=ok sub_m=-19 hash_transpose=32387721 sub_reverse=-15 sum_transpose=21\n";

# Memo purity: pure node hits on shared reuse; write bumps region
# generation so the same node misses and recomputes (no stale hit).
my $c2 = run_trace(@base, 'array imp r 0 2,3 - impure');
my $v1 = $c2->{memo}->('m', 'sum');
my $v2 = $c2->{memo}->('m', 'sum');
die "FAIL memo hit\n" unless $v1 eq '21' && $v2 eq '21' && $c2->{_hits}->() == 1;
$c2->{borrow_mut}->('m');
$c2->{write}->('m', 0, 100);
$c2->{release}->('m');              # generation bump
my $v3 = $c2->{memo}->('m', 'sum');
die "FAIL memo stale after write: $v3\n" unless $v3 eq '120' && $c2->{_hits}->() == 1;
print "memo_purity=ok hit=1 stale_after_write=miss_recomputed_120\n";

my %reject = (
    mut_overlap_view   => [@base, 'view_transpose mt m',
                           'borrow_shared mt', 'borrow_mut m'],
    mut_overlap_mut    => [@base, 'array alias r 3 3 -',
                           'borrow_mut m', 'borrow_mut alias'],
    shared_over_mut    => [@base, 'borrow_mut m', 'borrow_shared m'],
    len_over_capacity  => ['region r 4', 'array a r 0 2,3 -'],
    prod_overflow_u64  => ['region r 16', 'array a r 0 4294967296,4294967296 -'],
    stride_out_of_region => ['region r 16', 'array a r 0 2,3 100,1'],
    negative_offset    => ['region r 16', 'array a r -1 2 -'],
    rank_over_max      => ['region r 16', 'array a r 0 1,1,1,1,1,1,1,1,1 -'],
    reverse_axis_oob   => [@base, 'view_reverse x m 2'],
    memo_impure        => [@base, 'array imp r 0 2,3 - impure', 'memo imp sum'],
    memo_while_mut     => [@base, 'borrow_mut m', 'memo m sum'],
    consume_borrowed   => [@base, 'borrow_shared m', 'consume m 1'],
    stale_token        => [@base, 'consume m 7'],
    consumed_reentry   => [@base, 'consume m 1', 'read m'],
    ring0_unproved     => [@base, 'ring0 m 1'],
    leak_at_exit       => [@base, 'borrow_mut m', 'exit_scope'],
    write_shared       => [@base, 'borrow_shared m', 'write m 0 9'],
);
for my $name (sort keys %reject) {
    my $ok = eval { run_trace(@{ $reject{$name} }); 1 };
    die "FAIL $name was accepted\n" if $ok;
    (my $msg = $@) =~ s/\n\z//;
    print "reject $name: $msg\n";
}
# Disjoint mut borrows on one region are legal.
run_trace(@base, 'borrow_mut m', 'borrow_mut tail',
          'write m 0 1', 'write tail 8 10', 'release tail', 'release m',
          'exit_scope');
print "disjoint_mut=ok\n";
print "PASS array_check\n";
