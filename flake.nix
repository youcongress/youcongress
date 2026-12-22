{
  description = "A Nix-flake-based Elixir development environment for YouCongress";

  inputs = {
    flake-parts.url = "github:hercules-ci/flake-parts";
    nixpkgs.url = "github:NixOS/nixpkgs/nixpkgs-unstable";
    toolVersions = {
      url = "path:./.tool-versions";
      flake = false;
    };
  };

  outputs = inputs @ {
    flake-parts,
    nixpkgs,
    toolVersions,
    ...
  }: let
    lib = nixpkgs.lib;
    toolVersionLines = lib.splitString "\n" (builtins.readFile toolVersions);
    toolVersion = name: let
      line = builtins.head (builtins.filter (lib.hasPrefix "${name} ") toolVersionLines);
    in
      builtins.elemAt (lib.splitString " " line) 1;
    elixirVersion = builtins.head (lib.splitString "-" (toolVersion "elixir"));
    erlangMajor = builtins.head (lib.splitString "." (toolVersion "erlang"));
    # nixpkgs groups Elixir builds by major.minor series (elixir_1_20) inside
    # the OTP-series package set (beam.packages.erlang_29).
    elixirSeries = lib.concatStringsSep "_" (lib.init (lib.splitString "." elixirVersion));
  in
    flake-parts.lib.mkFlake {inherit inputs;} {
      systems = [
        "x86_64-linux"
        "aarch64-linux"
        "aarch64-darwin"
      ];

      perSystem = {system, ...}: let
        pkgs = nixpkgs.legacyPackages.${system};
        beamPackages = pkgs.beam.packages."erlang_${erlangMajor}";
        erlang = beamPackages.erlang;
        elixir = beamPackages."elixir_${elixirSeries}";
      in {
        devShells.default = pkgs.mkShell {
          # mkShell (not mkShellNoCC): bcrypt_elixir, appsignal and lazy_html
          # build Erlang NIFs, which need a C compiler.
          packages = with pkgs;
            [
              elixir
              erlang
              git
              nodejs
            ]
            ++ lib.optionals stdenv.hostPlatform.isLinux [
              inotify-tools
            ];
          shellHook = ''
            export MIX_OS_DEPS_COMPILE_PARTITION_COUNT=$(($(${pkgs.coreutils}/bin/nproc) / 2))

            # Nix's Elixir does not ship Hex/rebar3, which mix needs to fetch
            # and build dependencies. --if-missing is a no-op once installed.
            mix local.hex --if-missing --force
            mix local.rebar --if-missing --force

            echo "Elixir ${elixir.version}"
            echo "Erlang OTP ${erlang.version}"
          '';
        };

        formatter = pkgs.alejandra;
      };
    };
}
