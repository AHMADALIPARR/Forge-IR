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
# Diff PTX gather semantics vs independent reference evaluator.
# Reference: nested coordinate loops (row-major). PTX model: linear
# rem/div decomposition exactly as cuda/forge_array.ptx LOOP.
# PTX is NOT executed/assembled here (ptxas absent); this checks
# algorithm parity + PTX text constants/offsets. No GPU claim.
use strict; use warnings;
my $fail = 0;
sub check { my ($name,$got,$want)=@_;
  my $ok = $got eq $want; $fail++ unless $ok;
  print "$name got=[$got] want=[$want] ", ($ok?"ok":"MISMATCH"), "\n"; }

# --- PTX text gate: offsets/status/target from array_rtx.h ---
my $ptx = do { open my $fh,'<','cuda/forge_array.ptx' or die $!; local $/; <$fh> };
for my $needle ('.target sm_86','forge_array_gather','[%rd1+64]','[%rd1+80]',
                '[%rd1+72]','[%rd1+40]','[%rd1+48]','[%rd1+56]','[%rd1+16]',
                'mov.u32 %r7, 71','rem.u64','div.u64','ret;') {
  check("ptx_contains_$needle", index($ptx,$needle)>=0 ? 1:0, 1);
}
my $insns = () = $ptx =~ /^\s+(?:ld|st|mov|setp|or\.pred|cvta|cvt|mul|add|sub|shl|rem|div|bra|ret)/mg;
print "ptx_instructions=$insns\n";
check("ptx_instructions_positive", $insns>40?1:0, 1);
my $ptxas = `command -v ptxas 2>/dev/null`; chomp $ptxas;
print "ptxas=", ($ptxas eq '' ? "absent_no_assembly_claim" : $ptxas), "\n";

# --- gather models ---
# desc: state,gen,expect_gen,rank,len,cap,span,offset,shape[],strides[],data[]
sub ptx_model {
  my ($d)=@_;
  return (71,[]) if $d->{state}!=0 && $d->{state}!=1;
  return (71,[]) if $d->{gen} != $d->{expect_gen};
  return (71,[]) if $d->{rank}>8 || $d->{len}>$d->{cap} || $d->{span}>$d->{cap};
  my @out;
  for my $i (0..$d->{len}-1) {
    my $idx=$d->{offset}; my $rem=$i;
    for (my $a=$d->{rank}-1;$a>=0;$a--) {
      my $coord = $d->{shape}[$a]==0 ? 0 : $rem % $d->{shape}[$a];
      $rem = $d->{shape}[$a]==0 ? 0 : int($rem/$d->{shape}[$a]);
      $idx += $coord*$d->{strides}[$a];
    }
    return (71,[]) if $idx<0 || $idx>=$d->{cap};
    push @out, $d->{data}[$idx];
  }
  return (0,\@out);
}
sub reference {  # independent: recursive coordinate enumeration
  my ($d)=@_;
  return (71,[]) if $d->{state}!=0 && $d->{state}!=1;
  return (71,[]) if $d->{gen} != $d->{expect_gen};
  return (71,[]) if $d->{rank}>8 || $d->{len}>$d->{cap} || $d->{span}>$d->{cap};
  my @out; my @coord=(0)x$d->{rank};
  my $walk; $walk=sub {
    my ($axis)=@_;
    if ($axis==$d->{rank}) {
      my $idx=$d->{offset};
      $idx += $coord[$_]*$d->{strides}[$_] for 0..$d->{rank}-1;
      return 71 if $idx<0 || $idx>=$d->{cap};
      push @out,$d->{data}[$idx]; return 0;
    }
    for my $c (0..$d->{shape}[$axis]-1) {
      $coord[$axis]=$c; my $rc=$walk->($axis+1); return $rc if $rc;
    }
    return 0;
  };
  my $rc = $d->{rank}==0 ? do { my $idx=$d->{offset};
      ($idx<0||$idx>=$d->{cap}) ? 71 : do{push @out,$d->{data}[$idx];0} }
    : $walk->(0);
  return ($rc, $rc?[]:\@out);
}

my @data = (10,11,12,13,14,15,16,17,18,19,20,21);
my %base=(state=>1,gen=>7,expect_gen=>7,rank=>2,len=>6,cap=>12,span=>6,
          offset=>0,shape=>[2,3],strides=>[3,1],data=>\@data);
my @cases=(
 ['rowmajor_2x3', {%base}, '0:10,11,12,13,14,15'],
 ['transpose_3x2', {%base,shape=>[3,2],strides=>[1,3]}, '0:10,13,11,14,12,15'],
 ['reverse_axis1', {%base,offset=>2,strides=>[3,-1]}, '0:12,11,10,15,14,13'],
 ['offset_slice',  {%base,offset=>6,len=>4,shape=>[2,2],strides=>[3,1],span=>4}, '0:16,17,19,20'],
 ['rank1_stride2', {%base,rank=>1,len=>4,shape=>[4],strides=>[2],span=>8}, '0:10,12,14,16'],
 ['owned_ok',      {%base,state=>0}, '0:10,11,12,13,14,15'],
 ['mut_reject',    {%base,state=>2}, '71:'],
 ['consumed_reject',{%base,state=>3}, '71:'],
 ['stale_gen',     {%base,expect_gen=>6}, '71:'],
 ['rank9_reject',  {%base,rank=>9}, '71:'],
 ['len_over_cap',  {%base,len=>13}, '71:'],
 ['idx_oob',       {%base,offset=>10}, '71:'],
 ['idx_negative',  {%base,offset=>1,strides=>[3,-1]}, '71:'],
);
for my $c (@cases) {
  my ($name,$d,$want)=@$c;
  my ($ps,$po)=ptx_model($d); my ($rs,$ro)=reference($d);
  check("${name}_ptx_model", "$ps:".join(',',@$po), $want);
  check("${name}_reference", "$rs:".join(',',@$ro), $want);
}
print $fail ? "FAIL ptx_diff failures=$fail\n" : "PASS ptx_diff\n";
exit($fail?1:0);
