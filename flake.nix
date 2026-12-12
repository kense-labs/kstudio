{
  description = "VS Code, rebuilt in Rust. No AI. No Account.";

  inputs.nixpkgs.url = "github:NixOS/nixpkgs/nixos-unstable";

  outputs =
    { nixpkgs, ... }:
    let
      release = builtins.fromJSON (builtins.readFile ./nix/release.json);
      archs = {
        aarch64-linux = "arm64";
        x86_64-linux = "x64";
      };
      forAllSystems =
        f:
        nixpkgs.lib.genAttrs (builtins.attrNames archs) (
          system: f nixpkgs.legacyPackages.${system} archs.${system} release.hashes.${system}
        );
    in
    {
      packages = forAllSystems (
        pkgs: arch: hash: {
          default = pkgs.stdenv.mkDerivation {
            pname = "kstudio";
            inherit (release) version;

            src = pkgs.fetchurl {
              url = "https://github.com/kense-labs/kstudio/releases/download/v${release.version}/KStudio-${release.version}-linux-${arch}.tar.gz";
              inherit hash;
            };

            nativeBuildInputs = [
              pkgs.autoPatchelfHook
              pkgs.jq
              pkgs.wrapGAppsHook3
            ];

            buildInputs = [
              pkgs.cairo
              pkgs.glib
              pkgs.glib-networking
              pkgs.gtk3
              pkgs.libx11
              pkgs.libxcb
              pkgs.libxkbcommon
              pkgs.openssl
              pkgs.sqlite
              pkgs.stdenv.cc.cc.lib
              pkgs.webkitgtk_4_1
            ];

            runtimeDependencies = [
              pkgs.vulkan-loader
              pkgs.wayland
            ];

            dontStrip = true;
            dontWrapGApps = true;

            postPatch = ''
              jq 'del(.updateUrl)' resources/app/product.json > product.json.new
              mv product.json.new resources/app/product.json
            '';

            installPhase = ''
              runHook preInstall
              mkdir --parents $out/bin $out/lib
              cp --recursive . $out/lib/kstudio
              ln --symbolic $out/lib/kstudio/bin/kstudio $out/bin/kstudio
              install -D --mode=644 com.kense.kstudio.desktop --target-directory=$out/share/applications
              install -D --mode=644 kstudio.png --target-directory=$out/share/icons/hicolor/512x512/apps
              runHook postInstall
            '';

            postFixup = ''
              wrapGApp $out/lib/kstudio/kstudio --suffix PATH : ${pkgs.lib.makeBinPath [ pkgs.curl ]}
            '';

            meta = {
              description = "VS Code, rebuilt in Rust";
              homepage = "https://github.com/kense-labs/kstudio";
              license = [ pkgs.lib.licenses.mit pkgs.lib.licenses.asl20 ];
              mainProgram = "kstudio";
              platforms = builtins.attrNames archs;
              sourceProvenance = [ pkgs.lib.sourceTypes.binaryNativeCode ];
            };
          };
        }
      );
    };
}
