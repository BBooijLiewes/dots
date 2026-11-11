{ config, pkgs, lib, inputs, ... }:

{
  imports = [
    ./hardware-configuration.nix
  ];

  ########################################
  # Nix / flakes / unfree
  ########################################

  nix.settings.experimental-features = [ "nix-command" "flakes" ];

  # Make `nix run nixpkgs#foo`, `nix shell nixpkgs#foo` and legacy
  # <nixpkgs> use the same pinned nixpkgs as the system (not unstable).
  nix.registry.nixpkgs.flake = inputs.nixpkgs;
  nix.nixPath = [ "nixpkgs=flake:nixpkgs" ];

  nixpkgs.config.allowUnfree = true;

  # Version-pinned: re-check after nixpkgs bumps with
  #   nix eval .#nixosConfigurations.my-nixos.pkgs.electron.version
  # and update or remove this entry accordingly.
  nixpkgs.config.permittedInsecurePackages = [ "electron-39.8.10" ];

  # Workaround: vscode 1.144.0 fails to build on nixpkgs 26.05
  # https://github.com/NixOS/nixpkgs/issues/584492
  # 1.144 moved its bundled ripgrep; nixpkgs' postPatch still rm's the old
  # path. Point the rm/ln at the new one. Once nixpkgs is fixed this matches
  # nothing and can be deleted.
  nixpkgs.overlays = [
    (final: prev: {
      vscode = prev.vscode.overrideAttrs (old: {
        postPatch = builtins.replaceStrings
          [ "resources/app/node_modules/@vscode/ripgrep/bin/rg" ]
          [ "resources/app/node_modules.asar.unpacked/@vscode/ripgrep-universal/bin/linux-x64/rg" ]
          (old.postPatch or "");
      });
    })
  ];

  # Use the stateVersion from your previous install
  system.stateVersion = "25.11";

  ########################################
  # Boot loader + LUKS
  ########################################

  boot.loader.systemd-boot.enable = true;
  # Keep the boot menu from growing forever
  boot.loader.systemd-boot.configurationLimit = 10;
  boot.loader.efi.canTouchEfiVariables = true;

  # Swap LUKS volume (root LUKS volume is defined in hardware-configuration.nix)
  boot.initrd.luks.devices."luks-4bdf8f69-d4c1-4ab7-b3ff-d1c214ee354a" = {
    device = "/dev/disk/by-uuid/4bdf8f69-d4c1-4ab7-b3ff-d1c214ee354a";
    allowDiscards = true;
  };

  # Let TRIM pass through the root LUKS volume (needed for fstrim below).
  boot.initrd.luks.devices."luks-e236e8f0-d51a-4465-944e-74664099bdd0".allowDiscards = true;

  ########################################
  # Basic system
  ########################################

  networking.hostName = "my-nixos";  # change if you like

  time.timeZone = "Europe/Amsterdam";

  # ---- i18n section ----
  i18n.defaultLocale = "en_US.UTF-8";

  i18n.supportedLocales = [
    "en_US.UTF-8/UTF-8"
    "nl_NL.UTF-8/UTF-8"
  ];

  i18n.extraLocaleSettings = {
    LC_TIME           = "nl_NL.UTF-8";
    LC_MONETARY       = "nl_NL.UTF-8";
    LC_NUMERIC        = "nl_NL.UTF-8";
    LC_MEASUREMENT    = "nl_NL.UTF-8";
    LC_PAPER          = "nl_NL.UTF-8";
    LC_NAME           = "nl_NL.UTF-8";
    LC_ADDRESS        = "nl_NL.UTF-8";
    LC_IDENTIFICATION = "nl_NL.UTF-8";
    LC_TELEPHONE      = "nl_NL.UTF-8";
  };
  # ----------------------

  console.keyMap = "us";

  networking.networkmanager.enable = true;
  networking.firewall.enable = true;

  ########################################
  # Maintenance / security
  ########################################

  services.fstrim.enable = true;   # weekly SSD TRIM
  services.fwupd.enable = true;    # firmware updates (fwupdmgr update)
  security.sudo.execWheelOnly = true;

  ########################################
  # Builds cleanup
  ########################################

  nix = {
    gc = {
      automatic = true;
      dates = "weekly";
      options = "--delete-older-than 14d";
    };

    # Weekly store deduplication (replaces per-build auto-optimise-store,
    # which slows down every rebuild for the same result).
    optimise = {
      automatic = true;
      dates = [ "weekly" ];
    };
  };

  ########################################
  # User
  ########################################

  users.users.bob = {
    isNormalUser = true;
    description = "Bob";
    home = "/home/bob";
    uid = 1000;
    group = "bob";
    extraGroups = [
      "wheel"
      "networkmanager"
      "audio"
      "video"
      "docker"
      "adbusers"
    ];
    shell = pkgs.zsh;
  };

  users.groups.bob = { gid = 1000; };

  users.defaultUserShell = pkgs.zsh;

  programs.zsh.enable = true;

  ########################################
  # Graphics / Wayland (Hyprland only)
  ########################################

  # Disable GNOME / X11
  services.xserver.enable = false;
  services.displayManager.gdm.enable = false;
  services.displayManager.sddm.enable = false;
  services.desktopManager.gnome.enable = false;

  hardware.graphics = {
    enable = true;
  };

  programs.hyprland = {
    enable = true;
    withUWSM = true;
    xwayland.enable = true;
  };

  environment.sessionVariables = {
    NIXOS_OZONE_WL = "1";   # Wayland for Chromium/Electron
    EDITOR         = "nvim";
    TERMINAL       = "kitty";
    MOZ_ENABLE_WAYLAND = "1";
  };

  environment.variables = {
    GSK_RENDERER = "ngl";
    GTK_THEME    = "Adwaita:dark";
    CHROMIUM_FLAGS = "--force-dark-mode --enable-features=WebUIDarkMode";
    GTK_APPLICATION_PREFER_DARK_THEME = "1";
  };

  ########################################
  # Login screen: greetd + Regreet
  ########################################

  security.polkit.enable = true;

  programs.regreet.enable = true;

  # Run ReGreet inside Hyprland instead of cage
  services.greetd = {
    enable = true;
    settings.default_session.command =
      let
        hypr = config.programs.hyprland.package;
        greeterConf = pkgs.writeText "regreet-hyprland.conf" ''
          exec-once = ${lib.getExe config.programs.regreet.package}; ${hypr}/bin/hyprctl dispatch exit

          general {
            gaps_in = 0
            gaps_out = 0
            border_size = 0
          }

          misc {
            disable_hyprland_logo = true
            disable_splash_rendering = true
          }

          ecosystem {
            no_update_news = true
            no_donation_nag = true
          }
        '';
      in
      "${pkgs.dbus}/bin/dbus-run-session ${hypr}/bin/start-hyprland -- -c ${greeterConf}";
  };

  ########################################
  # Audio: PipeWire
  ########################################

  services.pulseaudio.enable = false;
  security.rtkit.enable = true;
  hardware.alsa.enablePersistence = true;

  services.pipewire = {
    enable = true;
    alsa.enable = true;
    alsa.support32Bit = true;
    pulse.enable = true;
    jack.enable = true;
  };

  ########################################
  # Portals (files / screenshare)
  ########################################

  programs.dconf.enable = true;

  xdg.portal = {
    enable = true;
    extraPortals = with pkgs; [ xdg-desktop-portal-gtk ];
    config.common."org.freedesktop.impl.portal.Settings" = [ "gtk" ];
  };

  ########################################
  # Fonts (Nerd fonts)
  ########################################

  fonts = {
    enableDefaultPackages = true;
    fontDir.enable = true;
    packages = with pkgs; [
       noto-fonts
       nerd-fonts.fira-code
       nerd-fonts.jetbrains-mono
    ];
  };

  ########################################
  # Tailscale
  ########################################

  services.tailscale.enable = true;
  networking.firewall.checkReversePath = "loose";
  networking.firewall.trustedInterfaces = [ "tailscale0" ];

  ########################################
  # Printing (optional)
  ########################################

  services.printing.enable = true;
  services.avahi = {
    enable = true;
    nssmdns4 = true;      # resolve printer.local names
    openFirewall = true;  # UDP 5353 for mDNS
  };

  ########################################
  # Thunar file manager (module-based)
  ########################################

  programs.thunar.enable = true;
  programs.xfconf.enable = true;
  services.gvfs.enable = true;
  services.tumbler.enable = true;

  ########################################
  # DEV: Docker + Docker Compose
  ########################################

  virtualisation.docker = {
    enable = true;
    enableOnBoot = true;
    autoPrune = {
      enable = true;
      dates = "weekly";
      flags = [ "--all" ];
    };
  };

  ########################################
  # Neovim for root / rescue shells.
  # Bob's editor is the nvf build from home-manager, which wins on PATH.
  ########################################

  programs.neovim = {
    enable = true;
    defaultEditor = true;
    viAlias = true;
    vimAlias = true;
  };

  ########################################
  # Packages (CLI, dev, GUI)
  ########################################

  environment.systemPackages = with pkgs; [
    # Core CLI / dev
    git
    ripgrep
    fd
    fzf
    tmux
    htop
    tree
    unzip
    zip
    jq
    wget
    curl
    lazygit
    gcc
    gnumake
    pkg-config
    lm_sensors
    sshuttle

    # Python & tooling
    python3
    uv

    # Lock screen + idle
    swaylock
    swayidle

    # Node & tooling
    nodejs_24
    pnpm
    yarn
    yq
    hashdeep

    # network tooling
    bind.dnsutils
    netcat-openbsd
    traceroute
    mtr
    iputils
    tcpdump
    nmap
    whois

    # Docker CLI bits
    docker-compose

    # Terminal / mail
    kitty
    gnupg
    fastfetch

    # VsCode (built with the ripgrep-path overlay above)
    vscode

    # Libreoffice and others
    libreoffice-fresh
    hunspell
    hunspellDicts.en_US
    hunspellDicts."en_GB-large"
    hunspellDicts.nl_NL

    # Wayland ecosystem
    waybar
    wofi
    mako
    wl-clipboard
    grim
    slurp
    brightnessctl
    playerctl
    pamixer
    pavucontrol
    awww            # wallpaper daemon (formerly swww); used by the HM user service
    wdisplays
    kanshi
    silicon

    # GUI apps
    chromium
    firefox
    zulip
    spotify
    ulauncher
    remmina
    hyprpicker

    # Networking / VPN / tray
    tailscale
    networkmanagerapplet

    # Archives
    file-roller
    p7zip
    unrar
  ];

  ########################################
  # Chromium
  ########################################
  programs.chromium = {
    enable = true;

    # These IDs are the Chrome Web Store IDs for the extensions
    extensions = [
      "nngceckbapebfimnlniiiahkandclblb" # Bitwarden
      "hdokiejnpimakedhajhdlcegeplioahd" # LastPass
      "ldpochfccmkkmhdbclfhpagapcfdljkj" # Decentraleyes
      "pkehgijcmpdhfbdbbnkijodmdjhbjlgp" # Privacy Badger
      "eimadpbcbfnmbkopoojfekhnkhdbieeh" # Dark Reader (dark mode for websites)
    ];

    # CVE-2026-125350 (exploited XSLT use-after-free, fixed in 157.0.8103.50).
    # Disabling XSLT closes the only path to the vulnerable code. Safe to keep
    # after updating: only XSL-styled RSS feeds / XML sitemaps render as raw XML.
    # Verify at chrome://policy.
    extraOpts = {
      XSLTEnabled = false;
    };
  };

  ########################################
  # Swaylock
  ########################################

  security.pam.services.swaylock = {};

  ########################################
  # NetworkManager wait-online workaround
  ########################################

  systemd.services.NetworkManager-wait-online.enable = false;

  ########################################
  # Development /bin/bash and /bin/sh
  ########################################

  # /bin/sh is managed by NixOS; point it at bash the supported way.
  environment.binsh = "${pkgs.bashInteractive}/bin/bash";

  # Provide /bin/bash and /bin/zsh for legacy scripts / shebangs
  system.activationScripts.binCompat.text = ''
    mkdir -p /bin
    ln -sf ${pkgs.bashInteractive}/bin/bash /bin/bash
    ln -sf ${pkgs.zsh}/bin/zsh /bin/zsh
  '';

  ########################################
  # nix-ld
  ########################################
  programs.nix-ld = {
    enable = true;

    libraries = with pkgs; [
      # Base / already needed
      glib
      nspr
      nss
      dbus
      atk
      cups
      cairo
      pango
      gtk3
      gdk-pixbuf

      # Graphics (GBM/GL/DRM)
      libgbm
      mesa
      libdrm
      libglvnd

      # Audio / notifications / secrets
      alsa-lib
      libnotify
      libsecret
      pulseaudio

      # Wayland / input
      wayland
      libxkbcommon

      # XWayland / X11 (common Electron deps)
      libx11
      libxscrnsaver
      libxtst
      libxcomposite
      libxdamage
      libxext
      libxfixes
      libxrandr
      libxcb
      libxi
      libxcursor
      libxrender
      libxinerama

      # Accessibility
      at-spi2-core
      at-spi2-atk

      # Misc
      expat

      # opencode
      stdenv.cc.cc.lib   # provides libstdc++.so.6
      zlib
      openssl
    ];
  };

  ########################################
  # Misc
  ########################################

  services.gnome.gnome-keyring.enable = true;
  security.pam.services.greetd.enableGnomeKeyring = true;

  # Optional bluetooth:
  hardware.bluetooth.enable = true;
  services.blueman.enable = true;
}

