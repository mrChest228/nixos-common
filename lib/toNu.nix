# Any Nix data (lists, attrsets, strings, numbers, bools, null) as a Nushell expression: ''${lib.toNu value} in a script.
# The value travels as JSON inside a string literal, so nothing in it is ever parsed as Nushell code.
{ lib }: value: "(${builtins.toJSON (builtins.toJSON value)} | from json)"
