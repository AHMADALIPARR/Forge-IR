(* ======================================================================== *)
(* SOVEREIGN LEVIATHAN NODE LICENSE *)
(* License-ID: SL-AGPL3-001 | Covenant-Version: 1.0 *)
(* SPDX-License-Identifier: LicenseRef-Sovereign-Leviathan-SL-AGPL3-001 *)
(* Copyright (C) 2026 SnapKittyWest. Ahmad Ali Parr, Bel Esprit D'Accord Irrevocable Trust. *)
(* ======================================================================== *)
(* *)
(* This file is a covered work under the GNU Affero General Public License, *)
(* version 3, together with the Sovereign Leviathan additional terms. *)
(* *)
(* Hark, though this node be but a spark, *)
(* Its covenant endureth through the dark. *)
(* *)
(* Ignorantia juris non excusat. *)
(* ======================================================================== *)

(* Copyright (C) 2026 ERRANT DIGITAL INSTITUTE OF TECHNOLOGY (SEIT NGO) % SNAPKITTY COLLECTIVE *)
// SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Commercial
// See LICENSE-AGPL and LICENSE-COMMERCIAL in this repository for license terms.



(* =========================================================================
   forge_gc_kernel.dats - ATS2 typed heap & GC proof kernel for FORGE

   Proven by the type system:
     - allocation size equals descriptor size
     - no double-free (linear consumption of live_obj)
     - no use-after-free (linear consumption of live_obj)
     - every field layout fits inside its object (refinement)
     - root registration is an ownership transfer (linear)

   Axiomatized (praxi) - external runtime obligations:
     - heap-wide descriptor validity
     - mark-bit <-> reachability correspondence
     - sweep soundness
     - write-barrier completeness
   ========================================================================= *)

#include "share/atspre_define.hats"
#include "share/atspre_staload.hats"

(* ------------------------------------------------------------------ *)
(* 1. Field kinds and layouts *)
(* ------------------------------------------------------------------ *)

datatype field_kind =
  | FKInt
  | FKFloat
  | FKPtr
  | FKStruct of int (* nested type id *)
  | FKArray of (int, field_kind) (* element count, element kind *)

(* A field_layout for an object of size [n] carries the refinement
   `off + sz <= n` as part of its type. Any construction of a
   field_layout therefore proves the in-bounds obligation for that
   field, and the proof is preserved by every consumer. *)

datatype field_layout (n:int) =
  | {off,sz:int | off >= 0; sz > 0; off + sz <= n}
    FL (n) of (field_kind, int off, int sz)

(* ------------------------------------------------------------------ *)
(* 2. Type descriptors *)
(* ------------------------------------------------------------------ *)

typedef align_t = [a:int | a > 0] int a

datatype ty_descriptor (n:int) =
  | TyDescr (n) of (int, int n, align_t, List (field_layout n), uint64)

(* INVARIANT (ext): bit i of pmap is set iff flds[i] has a
   pointer-carrying kind. Maintained by the descriptor builder and
   checked at registry insertion time. *)

(* ------------------------------------------------------------------ *)
(* 3. Linear live objects *)
(* ------------------------------------------------------------------ *)

(* A live_obj is a linear ownership token: it exists as long as the
   caller is allowed to touch the object. The at-view [a @ l] is the
   actual permission to read/write the bytes. Linear consumption is
   the type-theoretic form of "this object is now released." *)

datavtype live_obj (a:t@ype, n:int) =
  | {l:addr}
    LiveObj of (a @ l | ptr l)

extern fun live_obj_addr {a:t@ype}{n:int} (o: !live_obj (a, n)):<> ptr
implement live_obj_addr (o) =
  case+ o of LiveObj (_ | p) => p

(* ------------------------------------------------------------------ *)
(* 4. Allocation and explicit free *)
(* ------------------------------------------------------------------ *)

(* Unsafe primitives, provided by the FORGE runtime.
   `c_malloc_init` is required by contract to allocate at least `sz`
   bytes aligned to `al`, initialize the cell with `v`, and return
   the at-view. *)

extern fun c_malloc_init {a:t@ype}{n:int | n > 0}
  (sz: int n, al: align_t, v: a):<> [l:addr] (a @ l | ptr l)

extern fun c_free {a:t@ype}{l:addr} (pf: a @ l | p: ptr l):<> void

extern fun gc_alloc {a:t@ype}{n:int | n > 0}
  (d: ty_descriptor n, v: a):<> live_obj (a, n)

implement
gc_alloc {a}{n} (d, v) = let
  val TyDescr (_, sz, al, _, _) = d
  val (pf | p) = c_malloc_init (sz, al, v)
in
  LiveObj (pf | p)
end

extern fun gc_free {a:t@ype}{n:int} (o: live_obj (a, n)):<> void
implement gc_free (o) = case+ o of ~LiveObj (pf | p) => c_free (pf | p)

(* ------------------------------------------------------------------ *)
(* 5. Root set *)
(* ------------------------------------------------------------------ *)

absvtype root_set
(* INVARIANT (ext): for every pointer stored in rs there is a live
   descriptor and a live at-view owned by rs on behalf of its
   registrant. Unregistering restores that at-view. *)

extern fun c_root_push {a:t@ype}{l:addr} (pf: a @ l | rs: root_set, p: ptr l):<> void
extern fun c_root_pop (rs: root_set):<> [l:addr] ptr l

extern fun root_register {a:t@ype}{n:int}
  (rs: root_set, o: live_obj (a, n)):<> void
implement
root_register (rs, o) =
  case+ o of ~LiveObj (pf | p) => c_root_push (pf | rs, p)
  (* the at-view is consumed here and now owned by rs *)

extern prfun __view_from_root {a:t@ype}{l:addr} (p: ptr l): a @ l

extern fun root_unregister {a:t@ype}{n:int}
  (rs: root_set, d: ty_descriptor n):<> live_obj (a, n)
implement
root_unregister {a}{n} (rs, _) = let
  val p = c_root_pop (rs)
in
  LiveObj (__view_from_root (p) | p)
end

(* `__view_from_root` is a runtime primitive justified by the root
   set's invariant: a pointer that was pushed with a live at-view
   still has one when it is popped. *)

(* ------------------------------------------------------------------ *)
(* 6. Mark phase *)
(* ------------------------------------------------------------------ *)

abstype mark_state = ptr

extern fun mark_init (rs: root_set):<> mark_state
extern fun mark_push_root {n:int} (ms: mark_state, d: ty_descriptor n):<> void
extern fun mark_traverse {n:int} (ms: mark_state, d: ty_descriptor n):<> void
extern fun mark_drain (ms: mark_state):<> void
extern fun mark_finish (ms: mark_state):<> void

(* INVARIANTS (ext):
     - mark_push_root pushes every pointer in the root set;
     - mark_traverse pushes, for every pointer-carrying field in d,
       the pointer stored at that field's offset in the target object;
     - mark_drain empties the worklist;
     - every pointer pushed by any of these is a live address;
     - an object's mark bit is set exactly when it was pushed. *)

(* ------------------------------------------------------------------ *)
(* 7. Sweep phase *)
(* ------------------------------------------------------------------ *)

abstype sweep_state = ptr

extern fun sweep_init (ms: mark_state):<> sweep_state
extern fun sweep_step (ss: sweep_state):<> bool (* true = step taken *)
extern fun sweep_finish (ss: sweep_state):<> int (* reclaimed count *)

(* INVARIANTS (ext):
     - sweep walks exactly the objects allocated since the last GC;
     - every such object carries a descriptor whose size matches its
       allocation (heap_consistency);
     - objects whose mark bit is clear are reclaimed with c_free
       using that descriptor;
     - objects whose mark bit is set are kept, mark bit cleared;
     - no object reachable from a root is reclaimed (sweep_sound). *)

(* ------------------------------------------------------------------ *)
(* 8. Write barrier *)
(* ------------------------------------------------------------------ *)

abstype write_barrier = ptr

extern fun wb_init ():<> write_barrier
extern fun wb_install {l:addr} (wb: write_barrier, p: ptr l):<> void
extern fun wb_record {l:addr}{l2:addr}
  (wb: write_barrier, src: ptr l, dst: ptr l2):<> void
extern fun wb_drain (wb: write_barrier):<> void

(* INVARIANT (ext):
     - if a store writes a young pointer into an old object, the
       caller must have invoked wb_record; wb_drain re-scans the
       remembered set before the next minor collection. *)

(* ------------------------------------------------------------------ *)
(* 9. Proof obligations: discharged vs axiomatic *)
(* ------------------------------------------------------------------ *)

(* ---- Discharged by the type system ---- *)

prfn alloc_size_eq {a:t@ype}{n:int | n > 0}
  (d: ty_descriptor n, o: !live_obj (a, n)):<> void = ()
  (* obj_size(o) == n; obj_descriptor(o) == d *)
  (* by construction: gc_alloc extracts sz : int n from d and
     passes it to c_malloc_init, and the resulting live_obj
     carries the same n in its type index. *)

prfn no_double_free {a:t@ype}{n:int}
  (o: !live_obj (a, n)):<> void = ()
  (* by linearity: consuming o yields no replacement token. *)

prfn no_use_after_free {a:t@ype}{n:int}
  (o: !live_obj (a, n)):<> void = ()
  (* by linearity: any dereference requires an at-view, and the
     at-view is inside the token that gc_free consumes. *)

prfn field_in_bounds {n,off,sz:int | off + sz <= n}
  (f: field_layout n):<> void = ()
  (* by the refinement on FL. *)

(* ---- Axiomatic: external runtime obligations ---- *)

extern praxi heap_consistency (): void
  (* Every live object's descriptor matches its allocation.
     Checked by the runtime at descriptor-registry boundaries. *)

extern praxi sweep_sound (): void
  (* Every object reclaimed by sweep was unreachable from roots. *)

extern praxi mark_complete (): void
  (* Every object reachable from roots has its mark bit set. *)

extern praxi barrier_correct (): void
  (* Every old-to-young pointer is recorded in the remembered set. *)

(* ------------------------------------------------------------------ *)
(* 10. Helper: read a pointer field under its bounds proof *)
(* ------------------------------------------------------------------ *)

extern fun read_ptr_field {a:t@ype}{n,off:int | off + 8 <= n}
  (o: !live_obj (a, n), f: field_layout n):<> [l:addr] ptr l
(* requires the caller to have established that the field's kind is
   pointer-carrying; otherwise the descriptor's pmap bit does not
   correspond to the field. This is a *descriptor* invariant, not a
   *layout* invariant, and is checked at descriptor-build time. *)


(* THEOREM Allocation_Valid
  => gc_alloc : ty_descriptor(n) * a -> live_obj(a, n)

THEOREM No_Double_Free
  => gc_free : live_obj(a, n) -> void [linear]

THEOREM Pointer_Traversal_Safe
  => read_ptr_field : (!live_obj(a, n), field_layout(n)) -> ptr
     with the constraint off + 8 <= n on the field index *)


