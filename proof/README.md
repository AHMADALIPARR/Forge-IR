<!--
========================================================================
SOVEREIGN LEVIATHAN NODE LICENSE
License-ID: SL-AGPL3-001 | Covenant-Version: 1.0
SPDX-License-Identifier: LicenseRef-Sovereign-Leviathan-SL-AGPL3-001
Copyright (C) 2026 SnapKittyWest. Ahmad Ali Parr, Bel Esprit D'Accord Irrevocable Trust.
========================================================================

This file is a covered work under the GNU Affero General Public License,
version 3, together with the Sovereign Leviathan additional terms.

Hark, though this node be but a spark,
Its covenant endureth through the dark.

Ignorantia juris non excusat.
========================================================================
-->

# ATS proof boundary

`ForgeHeap.sats` defines the abstract heap state, object/descriptor/root
predicates, and legal transition witnesses. It is the contract for the ATS
proof implementation and the Factor event replay boundary.

There is intentionally no `.dats` implementation in this source package yet.
A state-token incrementer or a runtime boolean checker would not prove the
allocation, pointer-store, root, release, or collection invariants. The next
proof implementation must supply a concrete finite-map heap model, define
reachability as a least fixed point from roots, and construct each transition
witness only after checking its preconditions. The collection theorem must
establish that every reachable object is marked and no marked object is swept.

Do not treat the `.sats` declarations as completed proofs.
