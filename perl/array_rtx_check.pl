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
use strict; use warnings;
my $root = $ENV{FORGE_ROOT} // '.';
sub slurp { open my $f,'<',$_[0] or die "$_[0]: $!"; local $/; <$f> }
my $inc = slurp("$root/isa/array.inc");
my $hdr = slurp("$root/isa/array_rtx.h");
my %a; $a{$1}=$2 while $inc =~ /%define\s+(FORGE_ARR_\w+)\s+(\d+)/g;
my %b; $b{$1}=$2 while $hdr =~ /#define\s+(FORGE_ARR_\w+)\s+(\d+)/g;
my $fail=0;
for my $k (sort keys %a) {
  if (!exists $b{$k} || $b{$k} != $a{$k}) { print "MISMATCH $k inc=$a{$k} hdr=",($b{$k}//'absent'),"\n"; $fail=1 }
  else { print "$k=$a{$k} ok\n" }
}
print "offsets=",scalar(keys %a),"\n";
die "FAIL array_rtx_check\n" if $fail || keys(%a)!=15;
print "PASS array_rtx_check\n";
