{
  cliproxyModels,
  cliproxyPanel,
  home-manager,
  lop,
  nixpkgs,
  snap,
  switchyard,
  yem,
  user,
  full_name,
}: {
  host,
  system,
  extraModules ? [],
}: let
  home = "/home/${user}";
  pkgs = import nixpkgs {
    inherit system;
    config.allowUnfree = true;
  };
in
  home-manager.lib.homeManagerConfiguration {
    inherit pkgs;

    extraSpecialArgs = {
      inherit cliproxyModels cliproxyPanel home lop snap switchyard yem user full_name;
      op_path = "${pkgs._1password-cli}/bin/op";
    };

    modules =
      [
        ../modules/common/home-manager.nix
        ../modules/home-manager
        ../hosts/${host}.nix
        ../modules/home-manager/packages/linux.nix
        {
          home = {
            username = user;
            homeDirectory = "/home/${user}";
          };
        }
      ]
      ++ extraModules;
  }
