{
  description = "PDF viewer and live Markdown and Typst previews in Neovim";
  inputs.fibrous.url = "github:mbrea-c/fibrous.nvim";
  inputs.nixpkgs.follows = "fibrous/nixpkgs";

  outputs = { self, fibrous, nixpkgs }:
    let
      systems = [ "x86_64-linux" "aarch64-linux" "x86_64-darwin" "aarch64-darwin" ];
      each = f: nixpkgs.lib.genAttrs systems (system: f system nixpkgs.legacyPackages.${system});
    in {
      packages = each (system: pkgs:
        rec {
        typst-preview = pkgs.rustPlatform.buildRustPackage {
          pname = "docshow-typst";
          version = "0.1.0";
          src = ./typst-preview;
          cargoLock.lockFile = ./typst-preview/Cargo.lock;
          nativeBuildInputs = [ pkgs.pkg-config pkgs.makeWrapper ];
          buildInputs = pkgs.lib.optionals pkgs.stdenv.hostPlatform.isLinux [ pkgs.openssl ];
          postFixup = pkgs.lib.optionalString pkgs.stdenv.hostPlatform.isLinux ''
            wrapProgram "$out/bin/docshow-typst" \
              --set-default SSL_CERT_FILE ${pkgs.cacert}/etc/ssl/certs/ca-bundle.crt
          '';
        };
        docshow = pkgs.vimUtils.buildVimPlugin {
          pname = "docshow.nvim";
          version = self.shortRev or "dev";
          src = self;
          dependencies = [ fibrous.packages.${system}.default ];
          postInstall = ''
            mkdir -p "$out/bin"
            ln -s ${fibrous.packages.${system}.typeset-tools}/bin/* "$out/bin/"
            ln -s ${typst-preview}/bin/docshow-typst "$out/bin/"
          '';
        };
        default = docshow;
      });
      apps = each (system: pkgs: {
        default = {
          type = "app";
          program = "${pkgs.writeShellScriptBin "docshow" ''
            if [ "$#" -eq 0 ]; then action='Docshow markdown scratch'; else action='lua if not vim.b.docshow_pdf then require("docshow").toggle() end'; fi
            exec ${pkgs.neovim-unwrapped}/bin/nvim -u NONE \
              --cmd 'set termguicolors rtp^=${fibrous} rtp^=${self.packages.${system}.default}' \
              --cmd 'runtime plugin/docshow.lua' -c "$action" "$@"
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
          nvim --headless -u NONE -i NONE -l ${self}/tests/typst_preview.lua
          nvim --headless -u NONE -i NONE -l ${self}/tests/pdf.lua
          touch "$out"
        '';
      });
    };
}
