{ pkgs, ... }:

{
    imports = [
        ./helix.nix
        ./zed.nix
    ];

    home.packages = with pkgs; [
        meld
    ];
}
