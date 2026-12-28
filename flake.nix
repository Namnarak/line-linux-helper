{
  description = "LINE Linux Helper — official Windows LINE on Linux with Wine";

  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-unstable";
  };

  outputs =
    { self, nixpkgs }:
    let
      system = "x86_64-linux";
      pkgs = import nixpkgs {
        inherit system;
        config.allowUnfree = true;
      };
      lineLinuxHelper = pkgs.callPackage ./default.nix { };
    in
    {
      packages.${system} = {
        line-linux-helper = lineLinuxHelper;
        default = lineLinuxHelper;
      };

      apps.${system} = {
        line-linux = {
          type = "app";
          program = "${lineLinuxHelper}/bin/line-linux";
        };
        default = self.apps.${system}.line-linux;
      };

      overlays.default = final: _prev: {
        line-linux-helper = final.callPackage ./default.nix { };
      };

      nixosModules.default =
        { pkgs, ... }:
        {
          nixpkgs.overlays = [ self.overlays.default ];
          environment.systemPackages = [ pkgs.line-linux-helper ];
        };
    };
}
