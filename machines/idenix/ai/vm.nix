{ pkgs, ... }:

let
    model = "qwen4:35b-a3b-q4_K_M";
in
{
    system.stateVersion = "26.05";

    microvm = {
        hypervisor = "qemu";

        # 8 GiB for OpenCode and dev tools
        # unused memory pages can be freed
        mem = 8192;
        vcpu = 4;
        balloon = true;

        interfaces = [
            {
                type = "tap";
                id = "ai-tap";
                mac = "02:00:00:00:00:01";
                tap.vhost = true;
            }
        ];

        shares = [
            {
                source = "/home/cs/Projects/ai";
                mountPoint = "/workspace";
                tag = "workspace";
                proto = "virtiofs";
            }
        ];

        volumes = [
            {
                image = "ai-state.img";
                mountPoint = "/var/lib/ai";
                size = 16384;
                fsType = "ext4";
            }
        ];
    };

    # Netzwerk
    networking = {
        useNetworkd = true;
        useDHCP = false;
        enableIPv6 = false;

        firewall.allowedTCPPorts = [ 22 ];
    };

    systemd.network.enable = true;

    systemd.network.networks."10-ai" = {
        matchConfig.Type = "ether";

        networkConfig = {
            Address = [ "10.77.0.2/30" ];
            Gateway = "10.77.0.1";
            DNS = [
                "1.1.1.1"
                "9.9.9.9"
            ];
            LinkLocalAddressing = "no";
            IPv6AcceptRA = false;
        };
    };

    systemd.tmpfiles.rules = [
        "d /var/lib/ai/home 0700 ai users -"
    ];

    # unprivileged agent user
    users.users.ai = {
        isNormalUser = true;

        # must match UUID of the host user
        uid = 1000;
        group = "users";

        home = "/var/lib/ai/home";
        createHome = true;
        shell = pkgs.fish;

        openssh.authorizedKeys.keyFiles = [
            ./authorized_keys
        ];
    };

    security.sudo.enable = false;
    security.doas.enable = false;

    programs.fish.enable = true;

    # SSH only for access from host
    services.openssh = {
        enable = true;

        hostKeys = [
            {
                path = "/var/lib/ai/ssh_host_ed25519_key";
                type = "ed25519";
            }
        ];

        settings = {
            PasswordAuthentication = false;
            KbdInteractiveAuthentication = false;
            PermitRootLogin = "no";
        };
    };

    nixpkgs.config.allowUnfreePredicate =
        pkg:
        builtins.elem (pkgs.lib.getName pkg) [
            "claude-code"
        ];

    # dev tools
    environment.systemPackages = with pkgs; [
        opencode
        codex
        claude-code

        git
        git-lfs

        curl
        wget
        ripgrep
        fd
        jq

        nodejs
        bun
        go
        python3

        gnumake
        gcc
        pkg-config

        fish
    ];

    # system wide OpenCode config
    environment.etc."opencode/opencode.json".text = builtins.toJSON {
        "$schema" = "https://opencode.ai/config.json";

        model = "ollama/${model}";

        providers.ollama = {
            settings.baseURL = "http://10.77.0.1:11434/v1";

            models.${model} = {
                name = "Qwen4 35B A3B Q4_K_M";

                limit = {
                    context = 65536;
                    output = 8192;
                };

                capabilities = {
                    tools = true;
                    input = [ "text" ];
                    output = [ "text" ];
                };
            };
        };
    };
}
