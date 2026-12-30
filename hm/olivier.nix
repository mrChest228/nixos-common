# "Darcula Olivier Theme" by Tproger: a dark theme for VS Code in the colours of the Olivier salad.
#   sausage #B87172, potato and onion #8B9362, carrot #D34D28, peas #6B5B24, egg #D2B689, pickles #766534
# _olivier/olivier-color-theme.json is the theme as Tproger published it; only its name is changed, to the
# one of the announcement. Installed as an extension unpacked by hand, for VS Code and VSCodium; choose it
# in "Preferences: Color Theme".
# The terminal palette is an adaptation of it by Devin: a terminal has 16 colours, the salad 7. The normal
# ones are the salad itself, the bright ones the same made lighter. Background, text, cursor and selection
# are those of the theme. Installed as a WezTerm scheme: color_scheme = "Darcula Olivier".
{ lib, ... }: let
    name = "Darcula Olivier Theme";
    extension = "tproger.darcula-olivier-theme-1.0.0";
    manifest = builtins.toJSON {
        name = "darcula-olivier-theme";
        displayName = name;
        publisher = "tproger";
        version = "1.0.0";
        engines.vscode = "^1.60.0";
        categories = [ "Themes" ];
        contributes.themes = [ { label = name; uiTheme = "vs-dark"; path = "./themes/olivier-color-theme.json"; } ];
    };
    #           black     red       green     yellow    blue      magenta   cyan      white
    #                     carrot    potato    egg       pickles   sausage   peas
    ansi    = [ "#1e1e1e" "#d34d28" "#8b9362" "#d2b689" "#766534" "#b87172" "#6b5b24" "#cccccc" ];
    brights = [ "#666666" "#e8693f" "#a9b27c" "#e6cfa6" "#9a8648" "#d08f90" "#94803a" "#e5e5e5" ];
    list = colors: "[ ${lib.concatMapStringsSep ", " (color: ''"${color}"'') colors} ]";
    scheme = ''
        [metadata]
        name = "Darcula Olivier"
        author = "Devin, after the Darcula Olivier Theme by Tproger"

        [colors]
        foreground = "#cccccc"
        background = "#1e1e1e"
        cursor_bg = "#8b9362"
        cursor_border = "#8b9362"
        cursor_fg = "#1e1e1e"
        selection_bg = "#6b5b24"
        selection_fg = "#ffffff"
        ansi = ${list ansi}
        brights = ${list brights}
    '';
    # one unpacked extension: package.json and the theme it points to
    files = dir: {
        "${dir}/extensions/${extension}/package.json".text = manifest;
        "${dir}/extensions/${extension}/themes/olivier-color-theme.json".source = ./_olivier/olivier-color-theme.json;
    };
in {
    home.file = files ".vscode" // files ".vscode-oss";
    xdg.configFile."wezterm/colors/Darcula Olivier.toml".text = scheme;
}
