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
MODULE Texts;
(* Minimal Texts module for the Forge-IR Oberon-07 backend, written for
   OBNC 0.17.2 (64-bit INTEGER build).

   Provides exactly the API used by IR/Parser/X64/Driver:
   Text/Reader/Writer, Load/Store, ReadString/ReadInt,
   WriteString/WriteInt/Write, OpenReader/OpenWriter/CloseWriter/Append,
   and the Writer.buf field read by X64.Emit.

   Limits (documented, not silent):
   - A Text holds at most MaxTextLen-1 characters (256 KiB). Load truncates
     a longer file; the Writer silently drops characters past the limit.
     Generated assembly for the v1 backend is far below this.
   - ReadInt clamps an out-of-range literal to MAX/MIN(INTEGER) instead
     of overflowing; the digits are still consumed.
   - WriteInt/ReadInt digit extraction is written for OBNC's floor
     DIV/MOD (e.g. (-123) MOD 10 = 7), NOT truncating C-style MOD.
     The same floor-safe extraction is used in X64.Long. *)

IMPORT Files;

CONST
  MaxTextLen* = 262144;

TYPE
  Text* = RECORD
    len*: INTEGER;
    buf*: ARRAY MaxTextLen OF CHAR
  END;

  Reader* = RECORD
    text*: Text;
    pos*: INTEGER
  END;

  Writer* = RECORD
    len*: INTEGER;
    buf*: ARRAY MaxTextLen OF CHAR
  END;

PROCEDURE SkipWhitespace(VAR R: Reader);
VAR ch: CHAR; done: BOOLEAN;
BEGIN
  (* OBNC allows RETURN only as a procedure's last statement. *)
  done := FALSE;
  WHILE (R.pos < R.text.len) & ~done DO
    ch := R.text.buf[R.pos];
    IF (ch = " ") OR (ch = 09X) OR (ch = 0AX) OR (ch = 0DX) THEN INC(R.pos)
    ELSE done := TRUE END
  END
END SkipWhitespace;

PROCEDURE Load*(name: ARRAY OF CHAR; VAR t: Text);
VAR f: Files.File; r: Files.Rider; b: BYTE;
BEGIN
  t.len := 0; t.buf[0] := 0X;
  f := Files.Old(name);
  IF f # NIL THEN
    Files.Set(r, f, 0);
    WHILE ~r.eof & (t.len < MaxTextLen-1) DO
      Files.Read(r, b);
      IF ~r.eof THEN
        t.buf[t.len] := CHR(b); INC(t.len)
      END
    END;
    t.buf[t.len] := 0X;
    Files.Close(f)
  END
END Load;

PROCEDURE Store*(name: ARRAY OF CHAR; VAR t: Text);
VAR f: Files.File; r: Files.Rider; i: INTEGER;
BEGIN
  f := Files.New(name);
  IF f # NIL THEN
    Files.Set(r, f, 0);
    FOR i := 0 TO t.len-1 DO Files.Write(r, ORD(t.buf[i])) END;
    Files.Register(f);
    Files.Close(f)
  END
END Store;

PROCEDURE OpenReader*(VAR R: Reader; VAR t: Text; pos: INTEGER);
BEGIN
  R.text := t; R.pos := pos
END OpenReader;

PROCEDURE ReadString*(VAR R: Reader; VAR s: ARRAY OF CHAR);
VAR i: INTEGER; done: BOOLEAN;
BEGIN
  SkipWhitespace(R);
  i := 0; done := FALSE;
  WHILE (R.pos < R.text.len) & (i < LEN(s)-1) & ~done DO
    IF (R.text.buf[R.pos] = " ") OR (R.text.buf[R.pos] = 09X)
       OR (R.text.buf[R.pos] = 0AX) OR (R.text.buf[R.pos] = 0DX) THEN
      done := TRUE
    ELSE
      s[i] := R.text.buf[R.pos]; INC(i); INC(R.pos)
    END
  END;
  s[i] := 0X
END ReadString;

PROCEDURE ReadInt*(VAR R: Reader; VAR n: INTEGER);
VAR neg, ovf: BOOLEAN; lim, d: INTEGER; x: INTEGER; ch: CHAR;
BEGIN
  SkipWhitespace(R);
  neg := FALSE; ovf := FALSE; x := 0;
  IF R.pos < R.text.len THEN
    ch := R.text.buf[R.pos];
    IF ch = "-" THEN neg := TRUE; INC(R.pos)
    ELSIF ch = "+" THEN INC(R.pos) END
  END;
  IF neg THEN lim := 8 ELSE lim := 7 END;
  WHILE (R.pos < R.text.len) & (R.text.buf[R.pos] >= "0")
        & (R.text.buf[R.pos] <= "9") DO
    d := ORD(R.text.buf[R.pos]) - ORD("0");
    IF ~ovf THEN
      IF (x < -922337203685477580) OR ((x = -922337203685477580) & (d > lim)) THEN
        ovf := TRUE
      ELSE
        x := x*10 - d
      END
    END;
    INC(R.pos)
  END;
  IF ovf THEN
    IF neg THEN n := -9223372036854775807-1 ELSE n := 9223372036854775807 END
  ELSIF neg THEN n := x
  ELSE n := -x END
END ReadInt;

PROCEDURE OpenWriter*(VAR W: Writer);
BEGIN
  W.len := 0; W.buf[0] := 0X
END OpenWriter;

PROCEDURE CloseWriter*(VAR W: Writer);
BEGIN
  W.buf[W.len] := 0X
END CloseWriter;

PROCEDURE Write*(VAR W: Writer; ch: CHAR);
BEGIN
  IF W.len < MaxTextLen-1 THEN
    W.buf[W.len] := ch; INC(W.len); W.buf[W.len] := 0X
  END
END Write;

PROCEDURE WriteString*(VAR W: Writer; s: ARRAY OF CHAR);
VAR i: INTEGER;
BEGIN
  i := 0;
  WHILE s[i] # 0X DO Write(W, s[i]); INC(i) END
END WriteString;

PROCEDURE WriteInt*(VAR W: Writer; n, width: INTEGER);
(* Same OBNC_DIV overflow caveat as X64.Long: never apply DIV/MOD to a
   large negative value. Digits come from the positive magnitude; MIN
   is emitted as a literal. Padding counts the sign. *)
VAR digits: ARRAY 32 OF CHAR; i, d, total: INTEGER; x: INTEGER; neg: BOOLEAN;
BEGIN
  IF n = -9223372036854775807-1 THEN
    (* literal path: no digit loop; "-9223372036854775808" is 20 chars *)
    total := 20;
    WHILE width > total DO Write(W, " "); DEC(width) END;
    WriteString(W, "-9223372036854775808")
  ELSE
    IF n < 0 THEN neg := TRUE; x := -n ELSE neg := FALSE; x := n END;
    i := 0;
    REPEAT
      d := x MOD 10;
      digits[i] := CHR(ORD("0") + d); INC(i);
      x := x DIV 10
    UNTIL x = 0;
    total := i;
    IF neg THEN INC(total) END;
    WHILE width > total DO Write(W, " "); DEC(width) END;
    IF neg THEN Write(W, "-") END;
    WHILE i > 0 DO DEC(i); Write(W, digits[i]) END
  END
END WriteInt;

PROCEDURE Append*(VAR t: Text; s: ARRAY OF CHAR);
VAR i: INTEGER;
BEGIN
  i := 0;
  WHILE (s[i] # 0X) & (t.len < MaxTextLen-1) DO
    t.buf[t.len] := s[i]; INC(t.len); INC(i)
  END;
  t.buf[t.len] := 0X
END Append;

END Texts.
