self:
{ config, lib, pkgs, ... }:

let
  cfg = config.services.polar-beeminder;
  inherit (lib) mkEnableOption mkOption mkIf types;
in {
  options.services.polar-beeminder = {
    enable = mkEnableOption "posting early nights from Polar to Beeminder";

    package = mkOption {
      type = types.package;
      default = self.packages.${pkgs.stdenv.hostPlatform.system}.default;
      defaultText = "polar-beeminder from this flake";
    };

    goal = mkOption {
      type = types.str;
      example = "bedtime";
      description = "Beeminder goal slug.";
    };

    user = mkOption {
      type = types.str;
      default = "me";
      description = "Beeminder username.";
    };

    bedtime = mkOption {
      type = types.strMatching "([01][0-9]|2[0-3]):[0-5][0-9]";
      default = "23:30";
      description = "Latest sleep start (local time, HH:MM) that earns a point. One before noon counts as after midnight.";
    };

    lookbackDays = mkOption {
      type = types.ints.positive;
      default = 3;
      description = "Only post nights whose wake date is within this many days.";
    };

    polarTokenFile = mkOption {
      type = types.path;
      description = "File holding the Polar AccessLink access token (agenix/sops path is fine).";
    };

    beeminderTokenFile = mkOption {
      type = types.path;
      description = "File holding the Beeminder auth token.";
    };

    onCalendar = mkOption {
      type = types.str;
      # Every half hour through the morning; the goal deadline is noon.
      default = "*-*-* 05..11:00,30:00";
      description = "systemd OnCalendar expression for when to check Polar.";
    };
  };

  config = mkIf cfg.enable {
    systemd.services.polar-beeminder = {
      description = "Post last night's bedtime from Polar to Beeminder";
      wants = [ "network-online.target" ];
      after = [ "network-online.target" ];
      environment = {
        BEEMINDER_GOAL = cfg.goal;
        BEEMINDER_USER = cfg.user;
        BEDTIME = cfg.bedtime;
        LOOKBACK_DAYS = toString cfg.lookbackDays;
        POLAR_TOKEN_FILE = "%d/polar-token";
        BEEMINDER_TOKEN_FILE = "%d/beeminder-token";
      };
      serviceConfig = {
        Type = "oneshot";
        ExecStart = lib.getExe' cfg.package "polar-beeminder";
        LoadCredential = [
          "polar-token:${cfg.polarTokenFile}"
          "beeminder-token:${cfg.beeminderTokenFile}"
        ];
        DynamicUser = true;
        ProtectSystem = "strict";
        ProtectHome = true;
        PrivateTmp = true;
        NoNewPrivileges = true;
        # AF_UNIX reaches nscd, which resolves host names on NixOS.
        RestrictAddressFamilies = [ "AF_UNIX" "AF_INET" "AF_INET6" ];
        CapabilityBoundingSet = "";
        SystemCallFilter = [ "@system-service" ];
      };
    };

    systemd.timers.polar-beeminder = {
      wantedBy = [ "timers.target" ];
      timerConfig = {
        OnCalendar = cfg.onCalendar;
        Persistent = true;
        RandomizedDelaySec = "2m";
      };
    };
  };
}
