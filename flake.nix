{
  description = "Dhilipsiva's NixOS hosts and shared Home Manager configuration";

  inputs = {
    # Reusable Lucy code belongs to the independent Lucy origin; never copy private runtime data here.
    lucy = {
      url = "github:dhilipsiva/lucy/b624adaa0693e61e978ed5ab9c5bf34829cd6875";
      flake = false;
    };
    # Keep NixOS and Home Manager on the newest released stable series together.
    # The maintenance updater advances both branches after an official release.
    nixpkgs.url = "github:nixos/nixpkgs/nixos-26.11";

    # Selected applications need newer stable upstream releases than the NixOS
    # release branch carries. This supplies packages only, never NixOS modules.
    # Check their versions against upstream releases when refreshing the lock.
    nixpkgs-apps.url = "github:nixos/nixpkgs/master";

    # Reuse the native packaging of Anthropic's official Linux .deb. Instantiate
    # it against our application package set, without another nixpkgs/module set.
    claude-desktop-src = {
      url = "github:aaddrick/claude-desktop-debian";
      flake = false;
    };

    rust-overlay = {
      url = "github:oxalica/rust-overlay";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    lanzaboote = {
      url = "github:nix-community/lanzaboote/v1.2.0";
      inputs.nixpkgs.follows = "nixpkgs";
      inputs.rust-overlay.follows = "rust-overlay";
    };

    home-manager = {
      url = "github:nix-community/home-manager/release-26.11";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    # Hardware quirks (AMD microcode, NVIDIA, SSD) offloaded to nixos-hardware.
    nixos-hardware = {
      url = "github:nixos/nixos-hardware/master";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    # Declarative secrets. Pinned via flake.lock; re-verify the activation-script
    # wiring (setupSecretsForUsers) after any `nix flake update` (see modules/nixos/sops.nix).
    sops-nix = {
      url = "github:Mic92/sops-nix";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    # Weekly prebuilt nix-index database: `command-not-found` suggestions and
    # `, <command>` without a channel.
    nix-index-database = {
      url = "github:nix-community/nix-index-database";
      inputs.nixpkgs.follows = "nixpkgs";
    };
  };

  outputs =
    {
      self,
      nixpkgs,
      home-manager,
      ...
    }@inputs:
    let
      system = "x86_64-linux";
      inherit (nixpkgs) lib;
      # Plain release packages for repository tooling and checks. Host package
      # sets carry the overlays below and are reached through nixosConfigurations.
      pkgs = nixpkgs.legacyPackages.${system};
      desktop = self.nixosConfigurations.desktop;
      yoga = self.nixosConfigurations.yoga;
      intelApps = [
        "intel-npu-driver"
        "intel-npu-compiler"
        "openvino-npu"
        "ollama-vulkan"
      ];

      # Applications whose packaged version must equal the recorded official
      # stable channel in pkgs/stable-channels.json. The kernel and NVIDIA driver
      # are host configuration and are appended where they are compared.
      stableApps = [
        "antigravity-cli"
        "zcode-cli"
        "codex"
        "claude-code"
        "chatgpt"
        "claude-desktop"
        "zed-editor"
        "helix"
        "alacritty"
        "fish"
        "fuzzel"
        "tuigreet"
        "atuin"
        "herdr"
        "ollama"
        "python-latest"
        "rust-toolchain"
        "uv"
        "hyprland"
        "hypridle"
        "hyprlock"
        "uwsm"
        "zoxide"
        "ripgrep-latest"
        "slack"
        "google-chrome"
        "obs-studio"
      ];

      # Newer stable upstream releases layered over the release package set. The
      # separate package tree is instantiated once here and exposed as
      # `pkgs.nixpkgs-apps`, so host modules never import it a second time.
      appsOverlay =
        final: prev:
        let
          apps = import inputs.nixpkgs-apps {
            inherit (prev.stdenv.hostPlatform) system;
            config.allowUnfree = true;
          };
          newer =
            package: minimum: fallback:
            if
              builtins.match "[0-9]+(\\.[0-9]+){1,3}" package.version != null
              && prev.lib.versionAtLeast package.version minimum
            then
              package
            else
              fallback;
          releases = builtins.fromJSON (builtins.readFile ./pkgs/releases.json);
          ollamaRelease = apps.callPackage ./pkgs/ollama.nix { };
        in
        {
          nixpkgs-apps = apps;
          # QUINE, the site's design system, on the desktop (lib/quine.nix holds its tokens).
          space-grotesk = final.callPackage ./pkgs/space-grotesk.nix { };
          quine-wallpaper = final.callPackage ./pkgs/quine-wallpaper.nix { };
          antigravity-cli = apps.callPackage ./pkgs/antigravity-cli.nix { };
          zcode-cli = apps.callPackage ./pkgs/zcode-cli.nix { };
          chatgpt = apps.callPackage ./pkgs/chatgpt.nix { };
          claude-desktop = apps.callPackage ./pkgs/claude-desktop.nix {
            source = inputs.claude-desktop-src;
          };
          vscode = prev.vscode.overrideAttrs (old: {
            # Bind both upstream POSIX-shell launchers before GApps wrapping.
            postInstall = (old.postInstall or "") + ''
              substituteInPlace "$out/bin/code" "$out/lib/vscode/bin/code" \
                --replace-quiet '#!/usr/bin/env sh' '#!${prev.runtimeShell}'
            '';
          });
          nwg-displays =
            if prev.nwg-displays.version == "0.5.0" then
              prev.nwg-displays.overrideAttrs (old: {
                # Fix 0.5.0's Hyprland 0.57 Lua bugs: per-output mirror/mode keys,
                # Lua DPMS dispatcher syntax, live evaluation of monitors.lua and
                # reload on revert.
                postPatch = (old.postPatch or "") + ''
                  substituteInPlace nwg_displays/tools.py \
                    --replace-fail 'mirrors[name] if name in mirrors' 'mirrors[m["name"]] if m["name"] in mirrors' \
                    --replace-fail 'outputs_dict[name]["modes"] = []' 'outputs_dict[m["name"]]["modes"] = []'
                  substituteInPlace nwg_displays/settings_applier/settings_applier.py \
                    --replace-fail 'hyprctl(f"dispatch dpms off {d['"'"'name'"'"']}")' 'hyprctl(f"dispatch hl.dsp.dpms({{ action = '"'"'disable'"'"', monitor = {json.dumps(d['"'"'name'"'"'])} }})")' \
                    --replace-fail 'cmd = "on" if d["dpms"] else "off"' 'cmd = "enable" if d["dpms"] else "disable"' \
                    --replace-fail 'hyprctl(f"dispatch dpms {cmd} {d['"'"'name'"'"']}")' 'hyprctl(f"dispatch hl.dsp.dpms({{ action = '"'"'{cmd}'"'"', monitor = {json.dumps(d['"'"'name'"'"'])} }})")' \
                    --replace-fail 'hyprctl(f"dispatch dpms off {db.name}")' 'hyprctl(f"dispatch hl.dsp.dpms({{ action = '"'"'disable'"'"', monitor = {json.dumps(db.name)} }})")' \
                    --replace-fail 'cmd = "on" if db.dpms else "off"' 'cmd = "enable" if db.dpms else "disable"' \
                    --replace-fail 'hyprctl(f"dispatch dpms {cmd} {db.name}")' 'hyprctl(f"dispatch hl.dsp.dpms({{ action = '"'"'{cmd}'"'"', monitor = {json.dumps(db.name)} }})")' \
                    --replace-fail 'hyprctl("reload")' 'hyprctl("reload"); hyprctl(f"eval local f = loadfile({json.dumps(os.path.expanduser(outputs_path_lua))}); if f then f() end")'
                  substituteInPlace nwg_displays/main.py \
                    --replace-fail $'            if backup[1]:\n                save_list_to_text_file(backup[1], lua_path)' $'            save_list_to_text_file(backup[1], lua_path)\n            hyprctl("reload"); hyprctl(f"eval local f = loadfile({json.dumps(os.path.expanduser(lua_path))}); if f then f() end")'
                '';
              })
            else
              prev.nwg-displays;
          inherit (apps)
            zed-editor
            fish
            fuzzel
            helix
            alacritty
            tuigreet
            zoxide
            google-chrome
            hyprland
            hypridle
            xdg-desktop-portal-hyprland
            ;
          codex = newer apps.codex releases.codex.version (apps.callPackage ./pkgs/codex.nix { });
          uwsm = newer apps.uwsm "0.27.3" (
            apps.uwsm.overrideAttrs {
              version = "0.27.3";
              src = apps.fetchFromGitHub {
                owner = "Vladimir-csp";
                repo = "uwsm";
                tag = "v0.27.3";
                hash = "sha256-nYw6Y+kOsCqayV6zgj+wnyQmckieRlRkvcDv447kGWY=";
              };
            }
          );
          atuin = newer apps.atuin releases.atuin.version (apps.callPackage ./pkgs/atuin.nix { });
          uv = newer apps.uv releases.uv.version (apps.callPackage ./pkgs/uv.nix { });
          herdr = newer apps.herdr releases.herdr.version (apps.callPackage ./pkgs/herdr.nix { });
          hyprlock = newer apps.hyprlock releases.hyprlock.version (
            apps.hyprlock.overrideAttrs (old: {
              inherit (releases.hyprlock) version;
              src = apps.fetchurl {
                url = "https://github.com/hyprwm/hyprlock/archive/refs/tags/v${releases.hyprlock.version}.tar.gz";
                inherit (releases.hyprlock) hash;
              };
              # This compatibility fix is already included in release 0.9.8.
              patches = builtins.filter (
                patch: !prev.lib.hasSuffix "hyprgraphics-0.8.0-compatibility.patch" (toString patch)
              ) (old.patches or [ ]);
              meta = old.meta // {
                changelog = "https://github.com/hyprwm/hyprlock/releases/tag/v${releases.hyprlock.version}";
              };
            })
          );
          # OBS 33's plugin layout needs its matching package wrapper. The
          # NixOS module still comes from the stable operating-system input.
          wrapOBS = apps.wrapOBS;
          obs-studio = newer apps.obs-studio releases.obs-studio.version (
            import ./pkgs/obs-studio.nix { pkgs = apps; }
          );
          # Separate development interpreter: leave NixOS's Python
          # dependencies on the tested release package set.
          python-latest = newer apps.python3 releases.python.version (
            import ./pkgs/python.nix { pkgs = apps; }
          );
          # Separate as well: release packages (dart, VS Code, Cursor) build with
          # ripgrep, and shadowing it rebuilt them from source instead of the cache.
          ripgrep-latest = apps.ripgrep;
          rust-toolchain = final.rust-bin.stable.latest.default.override {
            extensions = [
              "rust-src"
              "rust-analyzer"
            ];
            # For repositories without a dev shell of their own (rights' ui/, botwork's guests,
            # dex's GUI checked outside `nix develop`).
            targets = [
              "wasm32-unknown-unknown"
              "wasm32-wasip1"
              "wasm32-wasip2"
            ];
          };
          ollama = newer apps.ollama releases.ollama.version ollamaRelease;
          # NVIDIA hosts use the checksum-pinned upstream CUDA distribution.
          ollama-cuda = ollamaRelease;
          slack = apps.slack.overrideAttrs {
            inherit (releases.slack) version;
            src = apps.fetchurl {
              url = "https://downloads.slack-edge.com/desktop-releases/linux/x64/${releases.slack.version}/slack-desktop-${releases.slack.version}-amd64.deb";
              inherit (releases.slack) hash;
            };
          };
          # nixpkgs' bun node_modules hash for 2.2.5 is stale at this pin; a later
          # nixpkgs version is taken as is. The desktop client reuses the CLI's
          # node_modules and binary.
          opencode =
            if apps.opencode.version == "2.2.5" then
              apps.opencode.overrideAttrs (old: {
                node_modules = old.node_modules.overrideAttrs {
                  outputHash = "sha256-prx9dX7kUvs/E3zopkaPk5LXh3xJAy5sZeum/W8L7cA=";
                };
              })
            else
              apps.opencode;
          opencode-desktop = apps.opencode-desktop.override { inherit (final) opencode; };
          # Claude's upstream 'stable' channel intentionally trails 'latest'.
          claude-code = apps.claude-code.override {
            manifest = builtins.fromJSON (builtins.readFile ./pkgs/claude-code-manifest.json);
          };
        };

      # Share software and dotfiles; each host owns its hardware, filesystems,
      # bootloader, secrets file, NixOS/Home Manager stateVersion anchors and
      # platform (`nixpkgs.hostPlatform` in its hardware configuration).
      # The module list every host shares. mkHost evaluates it for a real system;
      # the on-demand desktop-login test boots the same list inside the NixOS test driver.
      hostModules = hostModule: [
        hostModule
        ./modules/nixos
        inputs.sops-nix.nixosModules.sops
        home-manager.nixosModules.home-manager
        (
          { pkgs, ... }:
          {
            nixpkgs.overlays = [
              inputs.rust-overlay.overlays.default
              appsOverlay
            ];
            home-manager = {
              useGlobalPkgs = true;
              useUserPackages = true;
              backupCommand = "${pkgs.python3}/bin/python3 ${./scripts/backup-home-file.py}";
              extraSpecialArgs = { inherit inputs; };
              sharedModules = [ inputs.nix-index-database.homeModules.nix-index ];
              users.dhilipsiva = import ./home/dhilipsiva;
            };
          }
        )
      ];
      mkHost =
        hostModule:
        lib.nixosSystem {
          specialArgs = { inherit inputs; };
          modules = hostModules hostModule;
        };

      # Only the headless workload is shared. The Hyper-V specialisation takes
      # the native account's programs, but no native desktop module.
      guestModules = [
        ./hyperv/guest.nix
        {
          nixpkgs.overlays = [
            inputs.rust-overlay.overlays.default
            appsOverlay
          ];
        }
      ];
      trialModules = guestModules ++ [ ./hyperv/trial-notice.nix ];
      trial = lib.nixosSystem { modules = trialModules ++ [ ./hyperv/trial.nix ]; };
      sharedModules = guestModules ++ [ ./hyperv/shared-session.nix ];
    in
    {
      nixosConfigurations = {
        desktop = mkHost (
          { config, ... }:
          {
            imports = [
              ./hosts/desktop
              (import ./hyperv/boot-guard.nix { guest = false; })
            ];
            specialisation.hyperv = {
              inheritParentConfig = false;
              configuration.imports = sharedModules ++ [
                ./hyperv/shared-boot.nix
                (import ./hyperv/shared-programs.nix { native = config; })
                ./hosts/desktop/filesystems.nix
                inputs.sops-nix.nixosModules.sops
                ./modules/nixos/sops.nix
              ];
            };
          }
        );
        thinkpad = mkHost ./hosts/thinkpad;
        yoga = mkHost ./hosts/yoga;
      };

      # The shared system and Home Manager configuration, reusable from another
      # flake or a future per-host split.
      nixosModules.default = import ./modules/nixos;
      homeModules.default = import ./home/dhilipsiva;

      packages.${system} = {
        hyperv-trial = trial.config.system.build.toplevel;
        hyperv-trial-test = import ./tests/hyperv-trial.nix { inherit pkgs trialModules; };
        hyperv-guard-test = import ./tests/hyperv-guard.nix { inherit pkgs; };
        hyperv-shared-test = import ./tests/hyperv-trial.nix {
          inherit pkgs;
          trialModules = sharedModules;
          shared = true;
        };
        antigravity-cli = desktop.pkgs.antigravity-cli;
        zcode-cli = desktop.pkgs.zcode-cli;
        chatgpt = desktop.pkgs.chatgpt;
        claude-desktop = desktop.pkgs.claude-desktop;
        nwg-displays = desktop.pkgs.nwg-displays;
        lucy = desktop.config.home-manager.users.dhilipsiva.repo.lucy.package;
        lucy-backup = pkgs.callPackage ./pkgs/lucy-backup.nix { };
        nixosctl = pkgs.callPackage ./pkgs/nixosctl.nix { };
        npu-smoke = yoga.pkgs.npu-smoke;
        quine-wallpaper = desktop.pkgs.quine-wallpaper;
        space-grotesk = desktop.pkgs.space-grotesk;
        ollama-vulkan = yoga.pkgs.ollama-vulkan;

        # On demand only (`nix build --no-link -L .#desktop-login`), never a flake
        # check: the real desktop configuration boots, decrypts fixture secrets
        # through sops-nix and userborn, accepts a console login and starts the
        # Hyprland session. The only hardware-specific overrides are the GPU
        # device and the UPS.
        desktop-login = import ./tests/desktop-login.nix {
          inherit pkgs inputs;
          hostModules = hostModules ./hosts/desktop;
        };
      };

      # `nix fmt` runs nixfmt over the whole tree through its zero-setup treefmt
      # wrapper; `nix develop` provides the tools used by scripts, tests and checks.
      formatter.${system} = pkgs.nixfmt-tree;
      devShells.${system}.default = pkgs.mkShellNoCC {
        packages = with pkgs; [
          python3
          git
          age
          sops
          ssh-to-age
          nixfmt
          deadnix
          ruff
        ];
      };

      # Export evaluated facts; hardware UUIDs have a single declaration.
      lib.hosts = lib.mapAttrs (name: host: {
        inherit (host.config.repo.maintenance)
          owner
          repository
          branch
          remote
          publishRemote
          role
          boardName
          ;
        hostname = host.config.networking.hostName;
        rootDevice = host.config.fileSystems."/".device;
        bootDevice = host.config.fileSystems."/boot".device;
        rootFsType = host.config.fileSystems."/".fsType;
        secureBoot = host.config.boot.lanzaboote.enable or false;
        bootMode =
          if host.config.boot.lanzaboote.enable or false then
            "lanzaboote"
          else if host.config.boot.loader.systemd-boot.enable then
            "systemd-boot"
          else
            "unsupported";
        luksDevices = lib.mapAttrs (_: device: device.device) host.config.boot.initrd.luks.devices;
        requiredSecrets = builtins.attrNames host.config.sops.secrets;
        nvidiaVersion =
          if builtins.elem "nvidia" host.config.services.xserver.videoDrivers then
            host.config.hardware.nvidia.package.version
          else
            null;
        flatpakApps = host.config.repo.maintenance.flatpakApps;
        windowsRequired = host.config.fileSystems ? "/mnt/windows";
        secretsFile = "secrets/${name}.yaml";
      }) self.nixosConfigurations;

      lib.stableVersions =
        lib.genAttrs stableApps (name: desktop.pkgs.${name}.version)
        // lib.genAttrs intelApps (name: yoga.pkgs.${name}.version)
        // {
          linux = desktop.config.boot.kernelPackages.kernel.version;
          nvidia = desktop.config.hardware.nvidia.package.version;
        };

      checks.${system} = {
        hyperv-trial = import ./tests/hyperv-policies.nix {
          inherit pkgs;
          inherit (trial) config;
        };
        hyperv-shared = import ./tests/hyperv-shared.nix {
          inherit pkgs;
          native = desktop.config;
        };
        ai-desktop-apps = import ./tests/ai-desktop-apps.nix {
          inherit lib;
          pkgs = desktop.pkgs;
          hosts = self.nixosConfigurations;
        };
        lucy-vscode =
          let
            lucy = self.packages.${system}.lucy;
          in
          pkgs.runCommand "lucy-vscode-install-check" { nativeBuildInputs = [ desktop.pkgs.vscode ]; } ''
            # Enrollment also runs on later logins; an existing install must work.
            for attempt in 1 2; do
              code --user-data-dir "$TMPDIR/user-data" --extensions-dir "$TMPDIR/extensions" \
                --install-extension ${lucy.vsix}
            done
            code --user-data-dir "$TMPDIR/user-data" --extensions-dir "$TMPDIR/extensions" \
              --list-extensions | grep -Fx nibli.lucy
            test -w "$TMPDIR/extensions/nibli.lucy-1.0.0/package.json"
            touch "$out"
          '';
        lucy-gtk =
          let
            lucy = self.packages.${system}.lucy;
          in
          pkgs.runCommand "lucy-gtk-check"
            {
              nativeBuildInputs = [
                pkgs.bash
                pkgs.xvfb-run
                pkgs.xdotool
                pkgs.dbus
              ];
            }
            ''
              export HOME="$TMPDIR/home"
              mkdir -p "$HOME"
              bash ${inputs.lucy}/lucy-cli/desktop/test-window.sh ${lucy}/bin/lucy
              touch "$out"
            '';
        lucy-desktop =
          pkgs.runCommand "lucy-desktop-check"
            {
              nativeBuildInputs = [
                pkgs.python3
                pkgs.nodejs
              ];
            }
            ''
              python3 ${./tests/lucy-package.py} --binary ${self.packages.${system}.lucy}/bin/lucy
              node --check ${inputs.lucy}/lucy-cli/desktop/adapters/vscode/extension.js
              node --check ${inputs.lucy}/lucy-cli/desktop/adapters/browser/popup.js
              touch "$out"
            '';
        # Exercise the laptop wrapper's model, digest and context against a local
        # HTTP fixture in the build sandbox, including rejection of a bad digest.
        lucy-yoga-model =
          let
            lucy = yoga.config.home-manager.users.dhilipsiva.repo.lucy.package;
          in
          pkgs.runCommand "lucy-yoga-model-check" { nativeBuildInputs = [ pkgs.python3 ]; } ''
            python3 ${./tests/lucy-package.py} --binary ${lucy}/bin/lucy \
              --model ${lib.escapeShellArg lucy.model.name} \
              --digest ${lib.escapeShellArg lucy.model.digest} \
              --context ${toString lucy.model.context} --expect-host-pin
            touch "$out"
          '';
        # The ThinkPad takes the Yoga's pin on an 8 GiB CUDA GPU; same fixture check.
        lucy-thinkpad-model =
          let
            lucy = self.nixosConfigurations.thinkpad.config.home-manager.users.dhilipsiva.repo.lucy.package;
          in
          pkgs.runCommand "lucy-thinkpad-model-check" { nativeBuildInputs = [ pkgs.python3 ]; } ''
            python3 ${./tests/lucy-package.py} --binary ${lucy}/bin/lucy \
              --model ${lib.escapeShellArg lucy.model.name} \
              --digest ${lib.escapeShellArg lucy.model.digest} \
              --context ${toString lucy.model.context} --expect-host-pin
            touch "$out"
          '';
        yoga-policies = import ./tests/yoga-policies.nix { inherit pkgs lib yoga; };
        npu-runtime = import ./tests/npu-runtime.nix { inherit pkgs yoga; };
        ollama-on-demand = import ./tests/ollama-on-demand.nix { inherit pkgs; };

        # Each host's storage, power, graphics and application-preservation
        # policy, pinned so a shared-module change cannot silently alter them.
        host-policies =
          let
            thinkpad = self.nixosConfigurations.thinkpad.config;
            channels = builtins.fromJSON (builtins.readFile ./pkgs/stable-channels.json);
            allHostsStable = builtins.all (
              host:
              host.config.boot.kernelPackages.kernel.version == channels.linux.version
              && (
                builtins.elem "nvidia" host.config.services.xserver.videoDrivers
                -> host.config.hardware.nvidia.package.version == channels.nvidia.version
              )
            ) (builtins.attrValues self.nixosConfigurations);
          in
          let
            # Each clause is named by its own text, so a failure says which one drifted.
            policy = {
              "desktop.config.boot.lanzaboote.enable" = desktop.config.boot.lanzaboote.enable;
              "desktop.config.home-manager.users.dhilipsiva.repo.lucy.enable" =
                desktop.config.home-manager.users.dhilipsiva.repo.lucy.enable;
              # The desktop runs Lucy's own model pin; both laptops pin the smaller
              # qwen3.5:9b (tests/yoga-policies.nix for the Yoga, here for the ThinkPad).
              "thinkpad.home-manager.users.dhilipsiva.repo.lucy.enable" =
                thinkpad.home-manager.users.dhilipsiva.repo.lucy.enable;
              "thinkpad.repo.lucy.model.name == \"qwen3.5:9b-q4_K_M\"" =
                thinkpad.repo.lucy.model.name == "qwen3.5:9b-q4_K_M";
              "thinkpad.home-manager.users.dhilipsiva.repo.lucy.package.model == thinkpad.repo.lucy.model" =
                thinkpad.home-manager.users.dhilipsiva.repo.lucy.package.model == thinkpad.repo.lucy.model;
              "thinkpad.services.ollama.environmentVariables.OLLAMA_NO_CLOUD == \"1\"" =
                thinkpad.services.ollama.environmentVariables.OLLAMA_NO_CLOUD == "1";
              "thinkpad.systemd.sockets.ollama-proxy.listenStreams == [ \"0.0.0.0:11434\" ]" =
                thinkpad.systemd.sockets.ollama-proxy.listenStreams == [ "0.0.0.0:11434" ];
              "thinkpad.networking.firewall.allowedTCPPorts == [ 11434 ]" =
                thinkpad.networking.firewall.allowedTCPPorts == [ 11434 ];
              "thinkpad.systemd.services.lucy-input.wantedBy == [ ]" =
                thinkpad.systemd.services.lucy-input.wantedBy == [ ];
              "yoga.config.home-manager.users.dhilipsiva.repo.lucy.enable" =
                yoga.config.home-manager.users.dhilipsiva.repo.lucy.enable;
              "desktop.config.repo.lucy.model == null" = desktop.config.repo.lucy.model == null;
              # Only the desktop backs Lucy up: on the hour, into her private repository,
              # carrying exactly the listed peers. A laptop joins on purpose, never by default.
              "desktop.config.repo.lucy.backup.enable" = desktop.config.repo.lucy.backup.enable;
              "desktop.config.repo.lucy.backup.peers == [ \"book\" \"nixos\" \"personal\" ]" =
                desktop.config.repo.lucy.backup.peers == [
                  "book"
                  "nixos"
                  "personal"
                ];
              "desktop Lucy backup remote == \"git@github.com:dhilipsiva/lucy-private.git\"" =
                desktop.config.home-manager.users.dhilipsiva.repo.lucy.backup.remote
                == "git@github.com:dhilipsiva/lucy-private.git";
              "desktop Lucy backup branch == \"main\"" =
                desktop.config.home-manager.users.dhilipsiva.repo.lucy.backup.branch == "main";
              "desktop Lucy backup timer OnCalendar == \"hourly\"" =
                desktop.config.home-manager.users.dhilipsiva.systemd.user.timers.lucy-backup.Timer.OnCalendar
                == "hourly";
              # Release packages build with ripgrep (dart for adw-gtk3, VS Code, Cursor); the
              # user's newer one is ripgrep-latest, so they keep coming from the cache.
              "desktop.pkgs.ripgrep.drvPath == pkgs.ripgrep.drvPath" =
                desktop.pkgs.ripgrep.drvPath == pkgs.ripgrep.drvPath;
              "!thinkpad.repo.lucy.backup.enable" = !thinkpad.repo.lucy.backup.enable;
              "!yoga.config.repo.lucy.backup.enable" = !yoga.config.repo.lucy.backup.enable;
              "desktop.config.services.ollama.environmentVariables.OLLAMA_NO_CLOUD == \"1\"" =
                desktop.config.services.ollama.environmentVariables.OLLAMA_NO_CLOUD == "1";
              # Every host serves the Ollama API to its LAN through the socket proxy;
              # the backend stays closed. The desktop also accepts key-only SSH from
              # the LAN; every other port stays closed on every host.
              "desktop.config.systemd.sockets.ollama-proxy.listenStreams == [ \"0.0.0.0:11434\" ]" =
                desktop.config.systemd.sockets.ollama-proxy.listenStreams == [ "0.0.0.0:11434" ];
              "desktop.config.services.ollama.host == \"127.0.0.1\"" =
                desktop.config.services.ollama.host == "127.0.0.1";
              "desktop.config.networking.firewall.enable" = desktop.config.networking.firewall.enable;
              "lib.sort lib.lessThan desktop.config.networking.firewall.allowedTCPPorts == [ 22 11434 ]" =
                lib.sort lib.lessThan desktop.config.networking.firewall.allowedTCPPorts == [
                  22
                  11434
                ];
              "!desktop.config.services.openssh.settings.PasswordAuthentication" =
                !desktop.config.services.openssh.settings.PasswordAuthentication;
              "!desktop.config.services.openssh.settings.KbdInteractiveAuthentication" =
                !desktop.config.services.openssh.settings.KbdInteractiveAuthentication;
              "desktop.config.systemd.services.lucy-input.wantedBy == [ ]" =
                desktop.config.systemd.services.lucy-input.wantedBy == [ ];
              "!desktop.config.systemd.sleep.settings.Sleep.AllowSuspend" =
                !desktop.config.systemd.sleep.settings.Sleep.AllowSuspend;
              "!desktop.config.systemd.sleep.settings.Sleep.AllowHibernation" =
                !desktop.config.systemd.sleep.settings.Sleep.AllowHibernation;
              "desktop.config.fileSystems.\"/\".device == \"/dev/disk/by-uuid/664a9ddf-4ff2-47f8-90b5-65d449dfbca7\"" =
                desktop.config.fileSystems."/".device == "/dev/disk/by-uuid/664a9ddf-4ff2-47f8-90b5-65d449dfbca7";
              "desktop.config.fileSystems.\"/boot\".device == \"/dev/disk/by-uuid/85B9-1188\"" =
                desktop.config.fileSystems."/boot".device == "/dev/disk/by-uuid/85B9-1188";
              "desktop.config.fileSystems.\"/mnt/windows\".device == \"/dev/disk/by-uuid/263CE1813CE14BFD\"" =
                desktop.config.fileSystems."/mnt/windows".device == "/dev/disk/by-uuid/263CE1813CE14BFD";
              "builtins.elem \"ro\" desktop.config.fileSystems.\"/mnt/windows\".options" =
                builtins.elem "ro"
                  desktop.config.fileSystems."/mnt/windows".options;
              "desktop.config.boot.initrd.luks.devices == { }" = desktop.config.boot.initrd.luks.devices == { };
              "desktop.config.services.logind.settings.Login.IdleAction == \"ignore\"" =
                desktop.config.services.logind.settings.Login.IdleAction == "ignore";
              "builtins.all ( listener: listener.timeout == 300 ) desktop.config.home-manager.users.dhilipsiva.services.hypridle.settings.listener" =
                builtins.all (
                  listener: listener.timeout == 300
                ) desktop.config.home-manager.users.dhilipsiva.services.hypridle.settings.listener;
              "thinkpad.boot.loader.systemd-boot.enable" = thinkpad.boot.loader.systemd-boot.enable;
              "thinkpad.boot.initrd.luks.devices.root.device == \"/dev/disk/by-uuid/4a7c2f90-d44a-479c-82f6-f764d6cab51d\"" =
                thinkpad.boot.initrd.luks.devices.root.device
                == "/dev/disk/by-uuid/4a7c2f90-d44a-479c-82f6-f764d6cab51d";
              "thinkpad.fileSystems.\"/\".device == \"/dev/disk/by-uuid/84250d8e-f63c-4427-99dd-db945a069258\"" =
                thinkpad.fileSystems."/".device == "/dev/disk/by-uuid/84250d8e-f63c-4427-99dd-db945a069258";
              "thinkpad.fileSystems.\"/boot\".device == \"/dev/disk/by-uuid/BE19-6095\"" =
                thinkpad.fileSystems."/boot".device == "/dev/disk/by-uuid/BE19-6095";
              "!thinkpad.boot.initrd.luks.devices.root.allowDiscards" =
                !thinkpad.boot.initrd.luks.devices.root.allowDiscards;
              "!thinkpad.boot.initrd.luks.devices.root.bypassWorkqueues" =
                !thinkpad.boot.initrd.luks.devices.root.bypassWorkqueues;
              "thinkpad.swapDevices == [ ]" = thinkpad.swapDevices == [ ];
              "thinkpad.zramSwap.enable" = thinkpad.zramSwap.enable;
              "thinkpad.zramSwap.swapDevices == 1" = thinkpad.zramSwap.swapDevices == 1;
              "thinkpad.zramSwap.algorithm == \"zstd\"" = thinkpad.zramSwap.algorithm == "zstd";
              "thinkpad.zramSwap.memoryPercent == 25" = thinkpad.zramSwap.memoryPercent == 25;
              "thinkpad.zramSwap.priority == 100" = thinkpad.zramSwap.priority == 100;
              "thinkpad.zramSwap.writebackDevice == null" = thinkpad.zramSwap.writebackDevice == null;
              "!thinkpad.systemd.oomd.enableUserSlices" = !thinkpad.systemd.oomd.enableUserSlices;
              "thinkpad.system.stateVersion == \"24.11\"" = thinkpad.system.stateVersion == "24.11";
              "thinkpad.home-manager.users.dhilipsiva.home.stateVersion == \"26.05\"" =
                thinkpad.home-manager.users.dhilipsiva.home.stateVersion == "26.05";
              "thinkpad.systemd.sleep.settings.Sleep.AllowSuspend" =
                thinkpad.systemd.sleep.settings.Sleep.AllowSuspend;
              "!thinkpad.systemd.sleep.settings.Sleep.AllowHibernation" =
                !thinkpad.systemd.sleep.settings.Sleep.AllowHibernation;
              "thinkpad.services.logind.settings.Login.IdleAction == \"ignore\"" =
                thinkpad.services.logind.settings.Login.IdleAction == "ignore";
              "thinkpad.services.logind.settings.Login.HandleLidSwitch == \"suspend\"" =
                thinkpad.services.logind.settings.Login.HandleLidSwitch == "suspend";
              "thinkpad.services.logind.settings.Login.HandleLidSwitchDocked == \"ignore\"" =
                thinkpad.services.logind.settings.Login.HandleLidSwitchDocked == "ignore";
              "thinkpad.hardware.nvidia.prime.offload.enable" = thinkpad.hardware.nvidia.prime.offload.enable;
              "thinkpad.hardware.nvidia.dynamicBoost.enable" = thinkpad.hardware.nvidia.dynamicBoost.enable;
              "!desktop.config.hardware.nvidia.dynamicBoost.enable" =
                !desktop.config.hardware.nvidia.dynamicBoost.enable;
              "thinkpad.hardware.nvidia.prime.intelBusId == \"PCI:0:2:0\"" =
                thinkpad.hardware.nvidia.prime.intelBusId == "PCI:0:2:0";
              "thinkpad.hardware.nvidia.prime.nvidiaBusId == \"PCI:1:0:0\"" =
                thinkpad.hardware.nvidia.prime.nvidiaBusId == "PCI:1:0:0";
              "thinkpad.environment.sessionVariables.AQ_DRM_DEVICES == \"/dev/dri/thinkpad-intel:/dev/dri/thinkpad-nvidia\"" =
                thinkpad.environment.sessionVariables.AQ_DRM_DEVICES
                == "/dev/dri/thinkpad-intel:/dev/dri/thinkpad-nvidia";
              "desktop.config.environment.sessionVariables.AQ_DRM_DEVICES == \"/dev/dri/desktop-nvidia\"" =
                desktop.config.environment.sessionVariables.AQ_DRM_DEVICES == "/dev/dri/desktop-nvidia";
              "thinkpad.home-manager.users.dhilipsiva.wayland.windowManager.hyprland.settings.monitor == [ { output = \"\"; mode = \"preferred\"; position = \"auto\"; scale = 1; } ]" =
                thinkpad.home-manager.users.dhilipsiva.wayland.windowManager.hyprland.settings.monitor == [
                  {
                    output = "";
                    mode = "preferred";
                    position = "auto";
                    scale = 1;
                  }
                ];
              "builtins.any ( monitor: monitor.output == \"desc:Samsung Electric Company Odyssey G81SF\" && monitor.scale == 1.5 ) desktop.config.home-manager.users.dhilipsiva.wayland.windowManager.hyprland.settings.monitor" =
                builtins.any (
                  monitor: monitor.output == "desc:Samsung Electric Company Odyssey G81SF" && monitor.scale == 1.5
                ) desktop.config.home-manager.users.dhilipsiva.wayland.windowManager.hyprland.settings.monitor;
              "thinkpad.services.flatpak.enable" = thinkpad.services.flatpak.enable;
              "desktop.services.flatpak.enable" = desktop.config.services.flatpak.enable;
              "desktop.programs.gamemode.enable" = desktop.config.programs.gamemode.enable;
              "thinkpad.programs.gamemode.enable" = thinkpad.programs.gamemode.enable;
              "thinkpad.programs.steam.enable" = thinkpad.programs.steam.enable;
              "thinkpad loads ntsync for Proton" = builtins.elem "ntsync" thinkpad.boot.kernelModules;
              "Steam is not on the desktop" = !desktop.config.programs.steam.enable;
              "desktop requires Sober before staging" =
                self.lib.hosts.desktop.flatpakApps == [ "org.vinegarhq.Sober" ];
              "OBS is disabled on desktop" = !desktop.config.programs.obs-studio.enable;
              "OBS is enabled on Yoga" = yoga.config.programs.obs-studio.enable;
              "thinkpad.programs.obs-studio.enable" = thinkpad.programs.obs-studio.enable;
              "thinkpad.programs.obs-studio.package.version == channels.obs-studio.version" =
                thinkpad.programs.obs-studio.package.version == channels.obs-studio.version;
              "self.lib.hosts.thinkpad.requiredSecrets == [ \"dhilipsiva/hashedPassword\" ]" =
                self.lib.hosts.thinkpad.requiredSecrets == [ "dhilipsiva/hashedPassword" ];
              "allHostsStable" = allHostsStable;
            };
            drifted = builtins.filter (name: !policy.${name}) (builtins.attrNames policy);
          in
          assert lib.assertMsg (drifted == [ ])
            "Host storage, power, graphics, stable versions or application preservation policy changed. Drifted: ${lib.concatStringsSep "; " drifted}";
          pkgs.runCommand "host-policies-check" { } "touch $out";

        obs-nvenc-runpath =
          let
            obs = self.nixosConfigurations.thinkpad.config.programs.obs-studio.finalPackage;
          in
          pkgs.runCommand "obs-nvenc-runpath-check" { nativeBuildInputs = [ pkgs.patchelf ]; } ''
            set -euo pipefail
            test -x ${obs}/bin/.obs-nvenc-test-wrapped
            patchelf --print-rpath ${obs}/bin/.obs-nvenc-test-wrapped \
              | tr ':' '\n' | grep -Fx /run/opengl-driver/lib > /dev/null
            touch "$out"
          '';

        repository-workflow =
          pkgs.runCommand "repository-workflow-check"
            {
              nativeBuildInputs = [
                pkgs.python3
                pkgs.git
                pkgs.age
                pkgs.sops
                pkgs.ssh-to-age
                pkgs.openssh
              ];
            }
            ''
              export HOME="$TMPDIR/home"
              mkdir -p "$HOME"
              export PYTHONDONTWRITEBYTECODE=1
              python3 ${./tests/test-nixosctl.py} ${./scripts}
              python3 ${./tests/test-deployment.py} ${./scripts}
              python3 ${./tests/test-secret-encryption.py} ${./scripts}
              python3 ${./tests/test-reboot-to-windows.py} ${./scripts/reboot-to-windows.sh}
              python3 ${./tests/test-lucy-launcher.py} ${./scripts/retire-legacy-lucy-launcher.py}
              python3 ${./tests/test-lucy-backup.py} ${./scripts/lucy-backup.py}
              python3 ${./scripts/check-secrets.py} ${./.}
              touch "$out"
            '';

        # Every tracked Nix file must be formatted by the official formatter and
        # free of unused bindings, and the Python helpers must pass ruff, so edits
        # from any machine or agent stay uniform.
        formatting =
          pkgs.runCommand "formatting-check"
            {
              nativeBuildInputs = [
                pkgs.nixfmt
                pkgs.deadnix
                pkgs.ruff
              ];
            }
            ''
              find ${self} -name '*.nix' -print0 | xargs -0 nixfmt --check
              deadnix --fail ${self}
              ruff check --no-cache ${self}/scripts ${self}/tests
              touch "$out"
            '';

        # Every host's generated Lua configuration must parse with its Hyprland.
        hyprland-config =
          let
            # Check the compositor's runtime dependencies. The standalone
            # libinput tools come from a different Nixpkgs tree.
            thinkpadHyprland = pkgs.closureInfo {
              rootPaths = [ self.nixosConfigurations.thinkpad.config.programs.hyprland.package ];
            };
            verify = lib.mapAttrsToList (
              _: host:
              "${host.config.programs.hyprland.package}/bin/Hyprland --verify-config -c ${
                host.config.home-manager.users.dhilipsiva.xdg.configFile."hypr/hyprland.lua".source
              }"
            ) self.nixosConfigurations;
          in
          desktop.pkgs.runCommand "hyprland-config-check" { } ''
            if grep -q -- '-libinput-1\.33\.0$' ${thinkpadHyprland}/store-paths; then
              echo "libinput 1.33.0 aborts ThinkPad Hyprland on hovering taps. Use 1.33.1 or newer." >&2
              exit 1
            fi
            export XDG_RUNTIME_DIR="$TMPDIR/runtime"
            export XDG_CACHE_HOME="$TMPDIR/cache"
            mkdir -m 700 -p "$XDG_RUNTIME_DIR" "$XDG_CACHE_HOME"
            ${lib.concatStringsSep "\n" verify}
            touch "$out"
          '';

        # Home Manager generates Zellij's KDL; parse it with the installed release.
        zellij-config =
          let
            zellijConfig =
              desktop.config.home-manager.users.dhilipsiva.xdg.configFile."zellij/config.kdl".source;
          in
          desktop.pkgs.runCommand "zellij-config-check" { } ''
            export HOME="$TMPDIR/home"
            mkdir -p "$HOME"
            ${lib.getExe desktop.pkgs.zellij} --config ${zellijConfig} setup --check
            touch "$out"
          '';

        # The kernel bridge follows the release's own series, never linuxPackages_latest: with
        # latest moved to another series (as on 2026-10-20, when it became 7.3 while the
        # release stayed 7.2.11 and the nightly halted), the same kernel must be selected.
        # Every spelling of Nixpkgs' latest kernel throws, so the check holds whatever series
        # latest happens to be in the locked Nixpkgs.
        kernel-series =
          let
            refused = throw "pkgs/kernel.nix must not read Nixpkgs' latest kernel";
            selected = import ./pkgs/kernel.nix { inherit (desktop) pkgs; };
            blind = import ./pkgs/kernel.nix {
              pkgs = desktop.pkgs // {
                linuxPackages_latest = refused;
                linux_latest = refused;
                linuxKernel = desktop.pkgs.linuxKernel // {
                  packages = desktop.pkgs.linuxKernel.packages // {
                    linux_latest = refused;
                  };
                  kernels = desktop.pkgs.linuxKernel.kernels // {
                    linux_latest = refused;
                  };
                };
              };
            };
          in
          assert lib.assertMsg (
            selected.drvPath == blind.drvPath
          ) "The kernel depends on Nixpkgs' latest kernel.";
          pkgs.runCommand "kernel-series-check" { } "touch $out";

        stable-releases =
          let
            packages =
              map (name: desktop.pkgs.${name}) stableApps
              ++ map (name: yoga.pkgs.${name}) intelApps
              ++ [
                desktop.config.boot.kernelPackages.kernel
                desktop.config.hardware.nvidia.package
              ];
            isStable = package: builtins.match "[0-9]+(\\.[0-9]+){1,3}" package.version != null;
            channels = builtins.fromJSON (builtins.readFile ./pkgs/stable-channels.json);
            versions = self.lib.stableVersions;
            matchesChannels =
              builtins.attrNames versions == builtins.attrNames channels
              && builtins.all (name: versions.${name} == channels.${name}.version) (builtins.attrNames versions);
          in
          assert lib.assertMsg (builtins.all isStable packages)
            "A selected package has a prerelease/development version; refusing the update.";
          assert lib.assertMsg matchesChannels
            "A selected application differs from the recorded official stable channel; refresh its packaging.";
          desktop.pkgs.runCommand "stable-releases-check" { nativeBuildInputs = [ desktop.pkgs.python3 ]; } ''
            export PYTHONDONTWRITEBYTECODE=1
            python3 ${./tests/test-stable-releases.py} ${./scripts/update-stable-releases.py}
            touch "$out"
          '';
      };
    };
}
