{ config, lib, pkgs, ... }:

{
  imports =
    [ # Include the results of the hardware scan.
      ./hardware-configuration.nix
    ];

  # Use the systemd-boot EFI boot loader.
  boot.loader.systemd-boot.enable = true;
  boot.loader.efi.canTouchEfiVariables = false;
  boot.kernelParams = [ "console=ttyS0,115200n8" ];

  nix.settings.experimental-features = [ "nix-command" "flakes" ];

  # networking.hostName = "nixos"; # Define your hostname.
  # Configure network connections interactively with nmcli or nmtui.
  networking.networkmanager.enable = true;

  time.timeZone = "America/New_York";

  users.users.root.initialPassword = "${LINODE_ROOT_PASSWORD}";

  # Define a user account. Don't forget to set a password with ‘passwd’.
  users.users.${VM_USER} = {
    isNormalUser = true;
    home = "/home/${VM_USER}.guest";
    #createHome = true;
    extraGroups = [ "wheel" ]; # Enable ‘sudo’ for the user.
    #extraGroups = [ "wheel" "networkmanager" ];    
    openssh.authorizedKeys.keyFiles = [
      (builtins.fetchurl {
        # TODO: replace with dummy data
        url = "https://github.com/${GH_USERNAME}.keys";
        sha256 = "${GH_USER_KEYS_SHA}";
      })
    ];
    packages = with pkgs; [
      tree
      git
    ];
  };

  environment.systemPackages = with pkgs; [
    jq
    python3
    unzip
    vim # Do not forget to add an editor to edit configuration.nix! The Nano editor is also installed by default.
    wget
  ];

  # Available specifically on shell initialization
  environment.variables = {
    LINODE_NAME = "${LINODE_NAME}";
    LINODE_IP = "${LINODE_IP}";
  };

  # List services that you want to enable:
  # Enable the OpenSSH daemon.
  services.openssh.enable = true;
  # Only for development when working with ephemeral servers
  programs.ssh.extraConfig = ''
    Host *
      StrictHostKeyChecking no
      UserKnownHostsFile /dev/null
      LogLevel ERROR
  '';
  networking.firewall.enable = false;

  networking.hosts = {
    "${LINODE_IP}" = [ "${LINODE_NAME}" ];
  };
  security.sudo.extraRules= [
  {  users = [ "${VM_USER}" ];
    commands = [
       { command = "ALL" ;
         options= [ "NOPASSWD" ]; # "SETENV" # Adding the following could be a good idea
      }
    ];
  }];

  systemd.tmpfiles.rules = [
    "d /home/${VM_USER}/.ssh 0700 ${VM_USER} users -"
    "f+ /home/${VM_USER}/.ssh/config 0600 ${VM_USER} users - User *\\n  ${USER} no\\n  Host *\\n  StrictHostKeyChecking no\\n  UserKnownHostsFile /dev/null\\n  LogLevel ERROR\\n"
  ];

  fileSystems."/mnt/lima-cidata" = {
    device = lib.mkForce "/dev/disk/by-label/cidata";
    fsType = lib.mkForce "iso9660";
    options = [
      "nofail"
      "x-systemd.device-timeout=5s"
    ];
  };
  # Do NOT change this value
  system.stateVersion = "26.05"; # Did you read the comment?
}

