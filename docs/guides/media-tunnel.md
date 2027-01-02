# Media server SSH tunnels

On a Linux client (not the media server), first connect using SSH, verify the
server's host key and install your public key if needed. No private addresses,
usernames or keys are stored in Base. Use a reserved server IP address.

```sh
media-tunnel install 192.0.2.10 example
ssh media-server
media-tunnel status
```

Replace the example IP and user with your own. The installer preserves a matching
SSH alias and refuses conflicting destinations. Review the separate configuration
and service prompts. The service starts at login and retries after disconnections.
It needs a trusted host key and key authentication available to the user service;
if your key is passphrase-protected, ensure the user manager can access your SSH
agent. Run `media-tunnel logs` to diagnose authentication or port conflicts.

Open services on the client at `http://localhost:PORT`:

| Port | Service |
| --- | --- |
| 9696 | Prowlarr |
| 8989 | Sonarr |
| 7878 | Radarr |
| 8080 | qBittorrent |
| 6767 | Bazarr |
| 8096 | Jellyfin |

```sh
media-tunnel           # start manually
media-tunnel stop      # stop until started again or next login
media-tunnel restart   # reconnect
media-tunnel logs
media-tunnel uninstall # disable and remove the service; keep SSH config and keys
```

Uninstall the tunnel before removing the dotfiles checkout (the unit links to it).
No bootstrap or shell startup automatically enables the service. macOS is not
supported by this systemd implementation. Close any manual SSH tunnel using the
same ports before starting it.
