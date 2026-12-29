{ lib, pkgs, ... }:

let
    ai = pkgs.writeShellApplication {
        name = "ai";

        runtimeInputs = with pkgs; [
            coreutils
            openssh
        ];

        text = ''
            set -euo pipefail

            readonly project_root="/home/cs/Projects/ai"
            readonly ollama_host="10.77.0.1:11434"

            readonly key="$HOME/.ssh/ai-vm"
            readonly state="$HOME/.local/state/ai"
            readonly known_hosts="$state/known_hosts"

            readonly doas="/run/wrappers/bin/doas"
            readonly systemctl="${pkgs.systemd}/bin/systemctl"
            readonly ssh="${pkgs.openssh}/bin/ssh"
            readonly ollama="${pkgs.ollama-vulkan}/bin/ollama"

            start_services() {
                "$doas" "$systemctl" start ollama.service

                for _ in $(seq 1 60); do
                    if OLLAMA_HOST="$ollama_host" \
                        "$ollama" list >/dev/null 2>&1; then
                        return 0
                    fi

                    sleep 1
                done

                echo "Ollama API not reachable." >&2
                return 1
            }

            wait_for_guest() {
                for _ in $(seq 1 120); do
                    if "$ssh" \
                        -F /dev/null \
                        -p 22 \
                        -i "$key" \
                        -o IdentitiesOnly=yes \
                        -o BatchMode=yes \
                        -o ConnectTimeout=2 \
                        -o StrictHostKeyChecking=accept-new \
                        -o UserKnownHostsFile="$known_hosts" \
                        ai@10.77.0.2 true >/dev/null 2>&1; then
                        return 0
                    fi

                    sleep 1
                done

                echo "AI-VM is not reachable via SSH." >&2
                return 1
            }

            ssh_guest() {
                exec "$ssh" \
                    -tt \
                    -F /dev/null \
                    -p 22 \
                    -i "$key" \
                    -o IdentitiesOnly=yes \
                    -o StrictHostKeyChecking=yes \
                    -o UserKnownHostsFile="$known_hosts" \
                    ai@10.77.0.2 "$1"
            }

            case "''${1:-}" in
                stop)
                    "$doas" "$systemctl" stop microvm@ai.service
                    exit 0
                    ;;
                ollama|opencode|codex|claude)
                    mode="$1"
                    shift
                    ;;
                *)
                    echo "Usage: ai {ollama|opencode|codex|claude|stop} [projekt]" >&2
                    exit 2
                    ;;
            esac

            if [[ "$#" -gt 1 ]]; then
                echo "Too many arguments." >&2
                exit 2
            fi

            if [[ ! -r "$key" ]]; then
                echo "SSH key missing: $key" >&2
                exit 1
            fi

            mkdir -p "$state"

            if [[ "$mode" == "ollama" ]]; then
                start_services
                program="opencode"
            else
                "$doas" "$systemctl" start microvm@ai.service
                program="$mode"
            fi

            if [[ "$#" -gt 0 ]]; then
                project="$1"

                if [[ ! "$project" =~ ^[A-Za-z0-9._-]+$ ]] ||
                   [[ "$project" == "." || "$project" == ".." ]]; then
                    echo "Invalid project name." >&2
                    exit 2
                fi

                if [[ ! -d "$project_root/$project" ||
                      -L "$project_root/$project" ]]; then
                    echo "Project not found: $project" >&2
                    exit 2
                fi

                directory="/workspace/$project"
            else
                directory="/workspace"
            fi

            wait_for_guest
            ssh_guest "cd $directory && exec $program"
        '';
    };

in
{
    boot.kernelParams = [
        "ttm.pages_limit=8388608"
    ];

    home-manager.users.cs.home.sessionVariables = {
        OLLAMA_HOST = "10.77.0.1:11434";
    };

    # microvm.nix
    microvm.host.enable = true;

    microvm.vms.ai = {
        autostart = false;
        config = import ./vm.nix;
        pkgs = null;
    };

    # separate host network interface
    systemd.network.enable = true;

    systemd.network.networks."40-ai-tap" = {
        matchConfig.Name = "ai-tap";

        networkConfig = {
            Address = [ "10.77.0.1/30" ];
            ConfigureWithoutCarrier = true;
            LinkLocalAddressing = "no";
            IPv6AcceptRA = false;
        };
    };

    networking.networkmanager.unmanaged = [
        "interface-name:ai-tap"
    ];

    # NAT for the VM
    networking.nat = {
        enable = true;
        internalInterfaces = [ "ai-tap" ];

        # only outbound connections to public network
        # no forwarding of new connections to the VM
        extraCommands = ''
            # make sure the forward-filter chain exists before using it
            iptables -w -t filter -N nixos-filter-forward 2>/dev/null || true
            iptables -w -t filter -C FORWARD -j nixos-filter-forward 2>/dev/null || iptables -w -t filter -I FORWARD -j nixos-filter-forward

            # drop only NEW connections towards the VM; established and
            # related return traffic must pass, otherwise the VM loses internet
            iptables -w -t filter -I nixos-filter-forward 1 -o ai-tap -m conntrack --ctstate NEW -j DROP

            iptables -w -t filter -I nixos-filter-forward 1 -i ai-tap -d 0.0.0.0/8 -j DROP
            iptables -w -t filter -I nixos-filter-forward 1 -i ai-tap -d 10.0.0.0/8 -j DROP
            iptables -w -t filter -I nixos-filter-forward 1 -i ai-tap -d 100.64.0.0/10 -j DROP
            iptables -w -t filter -I nixos-filter-forward 1 -i ai-tap -d 127.0.0.0/8 -j DROP
            iptables -w -t filter -I nixos-filter-forward 1 -i ai-tap -d 169.254.0.0/16 -j DROP
            iptables -w -t filter -I nixos-filter-forward 1 -i ai-tap -d 172.16.0.0/12 -j DROP
            iptables -w -t filter -I nixos-filter-forward 1 -i ai-tap -d 192.0.0.0/24 -j DROP
            iptables -w -t filter -I nixos-filter-forward 1 -i ai-tap -d 192.0.2.0/24 -j DROP
            iptables -w -t filter -I nixos-filter-forward 1 -i ai-tap -d 192.168.0.0/16 -j DROP
            iptables -w -t filter -I nixos-filter-forward 1 -i ai-tap -d 198.18.0.0/15 -j DROP
            iptables -w -t filter -I nixos-filter-forward 1 -i ai-tap -d 198.51.100.0/24 -j DROP
            iptables -w -t filter -I nixos-filter-forward 1 -i ai-tap -d 203.0.113.0/24 -j DROP
            iptables -w -t filter -I nixos-filter-forward 1 -i ai-tap -d 224.0.0.0/4 -j DROP
            iptables -w -t filter -I nixos-filter-forward 1 -i ai-tap -d 240.0.0.0/4 -j DROP
        '';
    };

    # the host only accepts requests from the VM to the ollama API
    networking.firewall.interfaces."ai-tap".allowedTCPPorts = [
        11434
    ];

    # ollama runs on the host machine with vulcan backend
    hardware.graphics.enable = true;

    services.ollama = {
        enable = true;
        package = pkgs.ollama-vulkan;

        host = "10.77.0.1";

        environmentVariables = {
            OLLAMA_CONTEXT_LENGTH = "65536";
            OLLAMA_NUM_PARALLEL = "1";
            OLLAMA_KEEP_ALIVE = "5m";
            OLLAMA_IGPU_ENABLE = "1";
            LLAMA_ARG_LOAD_MODE = "mmap";
        };

        loadModels = [
            "qwen4:35b-a3b-q4_K_M"
        ];
    };

    # do not start ollama on boot
    # start VM before starting ollama
    systemd.services.ollama = {
        wantedBy = lib.mkForce [ ];

        requires = [ "microvm@ai.service" ];
        after = [
            "microvm@ai.service"
            "systemd-networkd.service"
        ];

        # stop ollama if VM is stopped
        partOf = [ "microvm@ai.service" ];

        # wait for the IP configuration of the TAP interface
        preStart = ''
            for attempt in $(${pkgs.coreutils}/bin/seq 1 30); do
                if ${pkgs.iproute2}/bin/ip -4 -o addr show dev ai-tap \
                    | ${pkgs.gnugrep}/bin/grep -q '10\.77\.0\.1/30'; then
                    exit 0
                fi

                ${pkgs.coreutils}/bin/sleep 1
            done

            echo "ai-tap wurde nicht korrekt konfiguriert." >&2
            exit 1
        '';

        serviceConfig = {
            RestrictAddressFamilies = [
                "AF_INET"
                "AF_INET6"
                "AF_UNIX"
                "AF_NETLINK"
            ];
        };
    };

    # do not load on multi-user.target but only if ollama service starts
    systemd.services.ollama-model-loader.wantedBy = lib.mkForce [ "ollama.service" ];

    security.doas.enable = true;

    # only two privileged actions, no general root rights
    security.doas.extraRules = lib.mkForce [
        {
            users = [ "cs" ];
            runAs = "root";
            cmd = "${pkgs.systemd}/bin/systemctl";
            args = [
                "start"
                "ollama.service"
            ];
            # persist = true;
            noPass = true;
        }
        {
            users = [ "cs" ];
            runAs = "root";
            cmd = "${pkgs.systemd}/bin/systemctl";
            args = [
                "start"
                "microvm@ai.service"
            ];
            noPass = true;
        }
        {
            users = [ "cs" ];
            runAs = "root";
            cmd = "${pkgs.systemd}/bin/systemctl";
            args = [
                "stop"
                "microvm@ai.service"
            ];
            # persist = true;
            noPass = true;
        }
    ];

    # CLI command for user
    home-manager.users.cs.home.packages = [ ai ];
}
