{ lib }:
# The outer JSON quotes keep the inner JSON data out of Nushell's parser.
value: "(${builtins.toJSON (builtins.toJSON value)} | from json)"
