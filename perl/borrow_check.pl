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
# FORGE borrow-state checker. Canonical layout/rules: isa/borrow.inc;
# proof mirror: proof/ForgeBorrow.sats/.dats.
# States: OWNED=0 BORROWED_SHARED=1 BORROWED_MUT=2 CONSUMED=3.
# Slot record 24 B: value+0 u64, state+8 u32, shared_count+12 u32,
# generation+16 u64 (borrow receipt token, ++ on consume/ring0).
# Usage:
#   borrow_check.pl            run self-tests (valid + reject cases)
#   borrow_check.pl FILE       check a trace, one op per line:
#     slot NAME | borrow_shared NAME | borrow_mut NAME | release NAME
#     read NAME | write NAME | prove NAME
#     consume NAME TOKEN | ring0 NAME TOKEN | exit_scope
#   TOKEN is the generation issued for the slot (starts at 1).
# Exit 0 = trace legal; exit 1 = first violation, named on stderr.
use strict;
use warnings;

use constant {
    OWNED => 0, BORROWED_SHARED => 1, BORROWED_MUT => 2, CONSUMED => 3,
    CAP_USER => 0, CAP_PROVED => 1, CAP_RING0 => 2,
};
my @STATE_NAME = qw(OWNED BORROWED_SHARED BORROWED_MUT CONSUMED);

sub new_checker {
    my %slot;    # name -> {state,count,gen,cap}
    my $fail = sub { die "borrow violation: $_[0]\n" };
    my $get = sub {
        my ($n) = @_;
        $fail->("unknown slot $n") unless exists $slot{$n};
        return $slot{$n};
    };
    return {
        slot => sub {
            my ($n) = @_;
            $fail->("slot $n redeclared") if exists $slot{$n};
            $slot{$n} = { state => OWNED, count => 0, gen => 1, cap => CAP_USER };
        },
        borrow_shared => sub {
            my $s = $get->($_[0]);
            $fail->("borrow_shared $_[0] from $STATE_NAME[$s->{state}]")
                unless $s->{state} == OWNED || $s->{state} == BORROWED_SHARED;
            $s->{count}++;
            $s->{state} = BORROWED_SHARED;
        },
        borrow_mut => sub {
            my $s = $get->($_[0]);
            $fail->("double-mut/aliasing: borrow_mut $_[0] from $STATE_NAME[$s->{state}]")
                unless $s->{state} == OWNED;
            $s->{state} = BORROWED_MUT;
        },
        release => sub {
            my $s = $get->($_[0]);
            if ($s->{state} == BORROWED_MUT) { $s->{state} = OWNED }
            elsif ($s->{state} == BORROWED_SHARED) {
                $s->{state} = OWNED if --$s->{count} == 0;
            }
            else { $fail->("release $_[0] from $STATE_NAME[$s->{state}]") }
        },
        read => sub {
            my $s = $get->($_[0]);
            $fail->("read of CONSUMED $_[0] (re-entry)") if $s->{state} == CONSUMED;
        },
        write => sub {
            my $s = $get->($_[0]);
            $fail->("write $_[0] requires BORROWED_MUT, is $STATE_NAME[$s->{state}]")
                unless $s->{state} == BORROWED_MUT;
        },
        prove => sub {
            my $s = $get->($_[0]);
            $fail->("prove on CONSUMED $_[0]") if $s->{state} == CONSUMED;
            $s->{cap} = CAP_PROVED if $s->{cap} < CAP_PROVED;
        },
        consume => sub {
            my ($n, $tok) = @_;
            my $s = $get->($n);
            $fail->("consume $_[0] while $STATE_NAME[$s->{state}] (return-before-exit)")
                unless $s->{state} == OWNED;
            $fail->("stale token for $n: presented $tok, current $s->{gen}")
                unless defined $tok && $tok == $s->{gen};
            $s->{state} = CONSUMED;
            $s->{gen}++;    # receipt invalidated
        },
        ring0 => sub {
            my ($n, $tok) = @_;
            my $s = $get->($n);
            $fail->("ring0 $n without cleared \@prove (cap=$s->{cap})")
                unless $s->{cap} >= CAP_PROVED;
            # capability-narrowed sink: same gate as consume, then cap
            # rises to RING0 and the token is consumed -- no re-entry.
            $fail->("ring0 $n while $STATE_NAME[$s->{state}]")
                unless $s->{state} == OWNED;
            $fail->("stale/consumed token for ring0 $n: presented $tok, current $s->{gen}")
                unless defined $tok && $tok == $s->{gen};
            $s->{state} = CONSUMED;
            $s->{gen}++;
            $s->{cap} = CAP_RING0;
        },
        exit_scope => sub {
            for my $n (sort keys %slot) {
                my $s = $slot{$n};
                $fail->("leaked borrow at exit_scope: $n is $STATE_NAME[$s->{state}]")
                    if $s->{state} == BORROWED_SHARED || $s->{state} == BORROWED_MUT;
            }
        },
        _state => sub { my $s = $get->($_[0]); return ($s->{state}, $s->{count}, $s->{gen}, $s->{cap}) },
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
    print "PASS borrow_check $ARGV[0]\n";
    exit 0;
}

# ---- self-tests: one valid trace, every reject class ----
my @valid = (
    'slot a', 'slot b',
    'borrow_shared a', 'borrow_shared a', 'read a',
    'release a', 'read a', 'release a',          # count 2->1->0, OWNED
    'borrow_mut a', 'write a', 'release a',      # exclusive mutate
    'borrow_mut b', 'write b', 'release b',
    'prove a', 'ring0 a 1',                      # proved + token -> sink
    'consume b 1',                               # folded into result
    'exit_scope',
);
run_trace(@valid);
print "valid=ok\n";

my %reject = (
    double_mut        => ['slot a', 'borrow_mut a', 'borrow_mut a'],
    shared_then_mut   => ['slot a', 'borrow_shared a', 'borrow_mut a'],
    mut_then_shared   => ['slot a', 'borrow_mut a', 'borrow_shared a'],
    consumed_reentry  => ['slot a', 'consume a 1', 'read a'],
    consumed_reborrow => ['slot a', 'consume a 1', 'borrow_mut a'],
    stale_token       => ['slot a', 'consume a 7'],
    consume_borrowed  => ['slot a', 'borrow_shared a', 'consume a 1'],
    write_shared      => ['slot a', 'borrow_shared a', 'write a'],
    leak_at_exit      => ['slot a', 'borrow_mut a', 'exit_scope'],
    ring0_unproved    => ['slot a', 'ring0 a 1'],
    ring0_reentry     => ['slot a', 'prove a', 'ring0 a 1', 'ring0 a 1'],
    release_owned     => ['slot a', 'release a'],
);
for my $name (sort keys %reject) {
    my $ok = eval { run_trace(@{ $reject{$name} }); 1 };
    die "FAIL $name was accepted\n" if $ok;
    (my $msg = $@) =~ s/\n\z//;
    print "reject $name: $msg\n";
}
print "PASS borrow_check\n";
