{
  description = "Live Markdown page previews in Neovim";
  inputs.fibrous.url = "github:mbrea-c/fibrous.nvim";
  inputs.nixpkgs.follows = "fibrous/nixpkgs";

  outputs = { self, fibrous, nixpkgs }:
    let
      systems = [ "x86_64-linux" "aarch64-linux" "x86_64-darwin" "aarch64-darwin" ];
      each = f: nixpkgs.lib.genAttrs systems (system: f system nixpkgs.legacyPackages.${system});
    in {
      packages = each (system: pkgs:
        let
          # Provide a sans face even on a render host without installed fonts.
          typst = pkgs.writeShellScript "docshow-typst" ''
            export TYPST_FONT_PATHS="''${TYPST_FONT_PATHS:+$TYPST_FONT_PATHS:}${pkgs.dejavu_fonts}/share/fonts"
            exec ${pkgs.typst}/bin/typst "$@"
          '';
        in rec {
        docshow = pkgs.vimUtils.buildVimPlugin {
          pname = "docshow.nvim";
          version = self.shortRev or "dev";
          src = self;
          dependencies = [ fibrous.packages.${system}.default ];
          postPatch = ''
            substituteInPlace lua/docshow/render.lua \
              --replace-fail 'local pandoc = "pandoc"' 'local pandoc = "${pkgs.pandoc}/bin/pandoc"' \
              --replace-fail 'local typst = "typst"' 'local typst = "${typst}"'
          '' + pkgs.lib.optionalString pkgs.stdenv.hostPlatform.isLinux ''
            substituteInPlace lua/docshow/fonts.lua \
              --replace-fail 'local fc_match = "fc-match"' 'local fc_match = "${pkgs.fontconfig}/bin/fc-match"'
          '';
        };
        default = docshow;
      });
      apps = each (system: pkgs: {
        default = {
          type = "app";
          program = "${pkgs.writeShellScriptBin "docshow" ''
            if [ "$#" -eq 0 ]; then action=scratch; else action=toggle; fi
            exec ${pkgs.neovim-unwrapped}/bin/nvim -u NONE \
              --cmd 'set termguicolors rtp^=${fibrous} rtp^=${self.packages.${system}.default}' \
              -c 'runtime plugin/docshow.lua' "$@" -c "Docshow markdown $action"
          ''}/bin/docshow";
        };
      });
      checks = each (system: pkgs: {
        package = self.packages.${system}.default;
        preview = pkgs.runCommand "docshow-preview-test" {
          nativeBuildInputs = [ pkgs.neovim-unwrapped ];
          FIBROUS_PATH = fibrous;
          DOCSHOW_PATH = self.packages.${system}.default;
        } ''
          export HOME="$TMPDIR"
          nvim --headless -u NONE -i NONE -l ${self}/tests/macos_fonts.lua
          nvim --headless -u NONE -i NONE -l ${self}/tests/preview.lua
          touch "$out"
        '';
      });
    };
}
