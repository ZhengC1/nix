# flake.nix

{
  description = "My home manager configs";

  inputs = {
    nixpkgs.url = "nixpkgs/nixos-26.05";

    # Second nixpkgs, tracking unstable. Only the packages named in
    # `unstablePackages` below come from here; everything else stays on the
    # pinned 26.05 release. Deliberately NOT `follows`-ed to nixpkgs -- the
    # whole point is that it resolves to a different revision.
    nixpkgs-unstable.url = "nixpkgs/nixos-unstable";

    home-manager = {
      url = "github:nix-community/home-manager/release-26.05";
      inputs.nixpkgs.follows = "nixpkgs";
    };
  };

  outputs = { nixpkgs, nixpkgs-unstable, home-manager, ... }:
    let
      lib = nixpkgs.lib;
      # Resolved from $USER so the same flake works on any machine (requires
      # --impure, which the Makefile passes). Falls back to "chunz" for pure
      # evaluation, e.g. `nix flake check`.
      envUser = builtins.getEnv "USER";
      username = if envUser != "" then envUser else "chunz";
      systems = {
        darwin = "aarch64-darwin";
        linux = "x86_64-linux";
      };
      # Unfree packages must be opted into by name.
      allowedUnfree = [ "claude-code" "terraform" ];
      unfreePredicate = pkg: builtins.elem (lib.getName pkg) allowedUnfree;
      # Attribute names pulled from nixos-unstable rather than nixos-26.05.
      # Keep this list short and say why each one is here -- every entry trades
      # the release channel's stability for a newer version.
      #
      #   claude-code: 26.05 is stuck on 2.1.223; the `skins` plugin enabled in
      #   config/claude.nix needs 2.1.287 or later.
      #   herdr: not packaged in 26.05 at all; unstable has it.
      unstablePackages = [ "claude-code" "herdr" ];
      unstableOverlay = system: _final: _prev:
        let
          unstable = import nixpkgs-unstable {
            inherit system;
            config.allowUnfreePredicate = unfreePredicate;
          };
        in
        lib.genAttrs unstablePackages (name: unstable.${name});
      mkHome = system: home-manager.lib.homeManagerConfiguration {
        pkgs = import nixpkgs {
          inherit system;
          config.allowUnfreePredicate = unfreePredicate;
          overlays = [ (unstableOverlay system) ];
        };
        extraSpecialArgs = { inherit username system; };
        modules = [ ./home.nix ];
      };
    in {
      homeConfigurations = {
        "${username}-darwin" = mkHome systems.darwin;
        "${username}-linux" = mkHome systems.linux;
      };
    };
}
