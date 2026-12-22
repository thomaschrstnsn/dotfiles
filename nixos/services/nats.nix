{ config, lib, pkgs, ... }:

with lib;

# NATS with JetStream for screentime. Streams are not declared here: the
# collector creates them.
let
  cfg = config.tc.services.nats;
in
{
  options.tc.services.nats = {
    enable = mkEnableOption "NATS server with JetStream";
  };

  config = mkIf cfg.enable {
    services.nats = {
      enable = true;
      jetstream = true;
      port = 4222;
      settings = {
        # a vanished client reads as gone after ~1 minute instead of ~4
        ping_interval = "20s";
        # monitoring stays local to the host: only 4222 is opened below
        http_port = 8222;
      };
    };

    # The unit is Type=simple, so systemd would call it started before it listens.
    # Wait until it is healthy, so units ordered after it can connect.
    systemd.services.nats.serviceConfig.ExecStartPost =
      "${pkgs.curl}/bin/curl -sf -o /dev/null --retry 30 --retry-delay 1 --retry-connrefused http://127.0.0.1:${toString config.services.nats.settings.http_port}/healthz";

    networking.firewall.allowedTCPPorts = [ config.services.nats.port ];
  };
}
