# Quarantined sketches

`grammar-sketches.txt` is `grammar/grammar.ebnf` lines 39-1246 verbatim:
embedded Racket design sketches, not a spec and not parsed by any tool.
The normative grammar is `grammar/grammar.v0.1.ebnf` (source lines
1-37 and 1247-1466). `perl/forge_sexpr.pl` rejects sketch forms.
The original `grammar/grammar.ebnf` is unchanged.

Driver: Racket grammar hard pre-check ahead of Perl+ATS+NASM.
