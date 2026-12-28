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

(* SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-SnapKitty-Opaque-1.0 *)
(* FORGE array descriptor / borrow gate, Modula-2 implementation.
   Transition rules identical to isa/borrow.inc, isa/array.inc
   and v2/forge_vtpu.hpp (v2/ABI-LOCK.md). *)
IMPLEMENTATION MODULE ForgeDesc;

PROCEDURE ValidateBounds (VAR d : Descriptor) : CARDINAL;
BEGIN
  IF d.rank > MaxRank THEN RETURN StatusBounds END;
  IF d.len > d.capacity THEN RETURN StatusBounds END;
  IF d.span > d.capacity THEN RETURN StatusBounds END;
  (* unsigned 64 wrap check on baseSlot + span *)
  IF d.span > MAX(LONGCARD) - d.baseSlot THEN
    RETURN StatusBounds
  END;
  RETURN StatusOk
END ValidateBounds;

PROCEDURE AcquireRO (VAR h : Handle) : CARDINAL;
BEGIN
  CASE h.desc.borrowState OF
    Owned:
      h.desc.borrowState := BorrowRO;
      h.desc.sharedCount := 1;
      RETURN StatusOk
  | BorrowRO:
      INC(h.desc.sharedCount);
      RETURN StatusOk
  ELSE
    (* BorrowRW and Consumed reject a shared borrow *)
    RETURN StatusBorrow
  END
END AcquireRO;

PROCEDURE AcquireRW (VAR h : Handle) : CARDINAL;
BEGIN
  IF h.desc.borrowState # Owned THEN
    (* RW over active RO, RW over RW, and Consumed all reject *)
    RETURN StatusBorrow
  END;
  h.desc.borrowState := BorrowRW;
  RETURN StatusOk
END AcquireRW;

PROCEDURE Release (VAR h : Handle) : CARDINAL;
BEGIN
  CASE h.desc.borrowState OF
    BorrowRO:
      DEC(h.desc.sharedCount);
      IF h.desc.sharedCount = 0 THEN
        h.desc.borrowState := Owned
      END;
      RETURN StatusOk
  | BorrowRW:
      h.desc.borrowState := Owned;
      (* generation bump: tokens issued before the write go stale *)
      INC(h.desc.generationId);
      RETURN StatusOk
  ELSE
    (* release from Owned or Consumed rejects *)
    RETURN StatusBorrow
  END
END Release;

PROCEDURE Consume (VAR h : Handle; token : LONGCARD) : CARDINAL;
BEGIN
  IF h.desc.borrowState # Owned THEN RETURN StatusBorrow END;
  IF token # h.desc.generationId THEN RETURN StatusBorrow END;
  IF h.capability < CapProved THEN RETURN StatusBorrow END;
  h.desc.borrowState := Consumed;
  INC(h.desc.generationId);
  RETURN StatusOk
END Consume;

PROCEDURE RangesCompatible (VAR a, b : Descriptor) : BOOLEAN;
VAR aEnd, bEnd : LONGCARD;
BEGIN
  IF a.regionId # b.regionId THEN RETURN TRUE END;
  aEnd := a.baseSlot + a.span;
  bEnd := b.baseSlot + b.span;
  (* disjoint half-open ranges [base, base+span) *)
  IF (aEnd <= b.baseSlot) OR (bEnd <= a.baseSlot) THEN
    RETURN TRUE
  END;
  (* overlapping: legal only if neither side is BorrowRW *)
  RETURN (a.borrowState # BorrowRW) AND (b.borrowState # BorrowRW)
END RangesCompatible;

END ForgeDesc.
