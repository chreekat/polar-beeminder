{
  description = "Post early nights from Polar sleep data to a Beeminder goal";

  inputs.nixpkgs.url = "https://channels.nixos.org/nixos-26.11/nixexprs.tar.zst";

  outputs = { self, nixpkgs }:
    let
      systems = [ "x86_64-linux" "aarch64-linux" ];
      forAll = f: nixpkgs.lib.genAttrs systems (s: f nixpkgs.legacyPackages.${s});
      polar-beeminder = pkgs: pkgs.haskellPackages.callCabal2nix "polar-beeminder" ./. { };
      # Not in nixpkgs, and released for no Linux but x86_64: its release's static binary.
      tilia = pkgs: pkgs.stdenvNoCC.mkDerivation rec {
        pname = "tilia";
        version = "0.2.0.1";
        src = pkgs.fetchurl {
          url = "https://github.com/mrkkrp/tilia/releases/download/v${version}/tilia-${version}-x86_64-linux.tar.gz";
          hash = "sha256-MI1N9jYBgg4PyMtvASZjItdsOgTtoJTrUjBXn54CXv4=";
        };
        sourceRoot = ".";
        installPhase = "install -Dm755 tilia $out/bin/tilia";
      };
    in {
      packages = forAll (pkgs: {
        default = pkgs.haskell.lib.justStaticExecutables (polar-beeminder pkgs);
      });

      devShells = forAll (pkgs: {
        default = pkgs.haskellPackages.shellFor {
          packages = _: [ (polar-beeminder pkgs) ];
          withHoogle = false;
          nativeBuildInputs = [ pkgs.cabal-install ]
            ++ nixpkgs.lib.optional (pkgs.stdenv.hostPlatform.system == "x86_64-linux") (tilia pkgs);
        };
      });

      nixosModules.default = import ./nix/module.nix self;
    };
}
