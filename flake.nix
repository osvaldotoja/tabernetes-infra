{
  description = "Tabernetes deployment with Traefik ingress and Let's Encrypt";

  inputs = {
    tabernetes.url = "github:fzakaria/tabernetes/main";
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-unstable";
  };

  outputs = { self, nixpkgs, tabernetes }: let
    forAllSystems = nixpkgs.lib.genAttrs [ "x86_64-linux" ];
    pkgsFor = system: import nixpkgs { inherit system; };

    # Build a custom bundle that includes Traefik ingress files
    # This wraps the upstream bundle.nix to add our Traefik deployment files
    buildBundle = system: let
      pkgs = pkgsFor system;
      upstreamBundle = tabernetes.packages.${system}.bundle;
      upstreamPkg = tabernetes.packages.${system}.default;
    in pkgs.runCommand "tabernetes-deploy-bundle-${upstreamPkg.version}" {
      nativeBuildInputs = [ pkgs.coreutils ];
    } ''
      # Create output directory (runCommand doesn't pre-create $out)
      mkdir -p $out

      # Copy everything from the upstream bundle
      cp -a ${upstreamBundle}/* $out/

      # Make everything writable so we can add our files
      # (upstream bundle.nix does the same)
      chmod -R u+w $out

      # Add Traefik ingress deployment files
      mkdir -p $out/deploy/ingress
      cp -r ${./deploy}/* $out/deploy/

      # Ensure scripts are executable
      chmod +x $out/deploy/*.sh
    '';

  in {
    packages = forAllSystems (system: let
      pkgs = pkgsFor system;
      bundle = buildBundle system;
    in {
      # The bundle with Traefik ingress files included
      bundle = bundle;

      # Deploy-vps app: SSH/rsync + remote vps.sh execution
      # vps.sh orchestrates setup.sh (k3s, agent, seeds, firewall) and
      # deploy-ingress.sh (cert-manager, ingress resources) on the remote host.
      deploy-vps = import ./nix/deploy-vps.nix {
        inherit pkgs bundle;
      };

      # Default package for nix run
      default = self.packages.${system}.deploy-vps;
    });

    # Development shell
    devShells = forAllSystems (system: let
      pkgs = pkgsFor system;
    in {
      default = pkgs.mkShell {
        packages = [
          self.packages.${system}.deploy-vps
          pkgs.kubectl
          pkgs.curl
          pkgs.iptables
          pkgs.jq
        ];
      };
    });
  };
}