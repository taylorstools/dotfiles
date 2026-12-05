{ config, pkgs, lib, ... }:

let
  username = config.myOptions.user.name;
  userHome = config.users.users.${username}.home;
  logFile = "${userHome}/upgrade.log";

  statusDir = "/var/lib/nixos-upgrade";
  statusFile = "${statusDir}/last-status";

  settleSeconds = 8;

  networkWaitSeconds = 600;
  networkPollSeconds = 10;

  # Skips the Forgejo-hosted inputs when git.lan is out of reach, instead of
  # failing the whole run; see pkgs/flake-update/package.nix.
  flakeUpdate = pkgs.callPackage ../../pkgs/flake-update/package.nix { };

  waitForNetwork = pkgs.writeShellScript "nixos-upgrade-wait-network" ''
    set -euo pipefail

    Waited=0
    until ${pkgs.curl}/bin/curl --silent --head --max-time 10 \
            --output /dev/null https://github.com; do
      if [ "$Waited" -ge ${toString networkWaitSeconds} ]; then
        echo "github.com still unreachable after ''${Waited}s; giving up." >&2
        exit 1
      fi
      sleep ${toString networkPollSeconds}
      Waited=$((Waited + ${toString networkPollSeconds}))
    done

    if [ "$Waited" -gt 0 ]; then
      echo "Waited ''${Waited}s for github.com to become reachable."
    fi
  '';

  # Runs a command with stdout and stderr merged and every line prefixed with
  # a local AM/PM timestamp. The printf %()T builtin keeps it fork-free, so
  # chatty build output is not slowed down. Exits with the command's status,
  # not the loop's, so systemd still sees the real result.
  stampOutput = pkgs.writeShellScript "nixos-upgrade-stamp" ''
    "$@" 2>&1 | while IFS= read -r Line || [ -n "$Line" ]; do
      printf '[%(%b %d %I:%M:%S %p)T] %s\n' -1 "$Line"
    done
    exit "''${PIPESTATUS[0]}"
  '';

  # The upstream module builds ExecStart from `script`; rebuild the same job
  # script here so it can run under stampOutput.
  upgradeScript = pkgs.writeShellScript "nixos-upgrade-start" ''
    set -e
    ${config.systemd.services.nixos-upgrade.script}
  '';

  preUpgrade = pkgs.writeShellScript "nixos-upgrade-pre" ''
    set -euo pipefail
    ${pkgs.util-linux}/bin/runuser -u ${username} -- ${pkgs.bash}/bin/bash -c '
      set -euo pipefail
      DOTFILES="${userHome}/.dotfiles"
      ETC_NIXOS="/etc/nixos"
      HOSTNAME="$(${pkgs.nettools}/bin/hostname)"
      HOST_DIR="$DOTFILES/nixos/hosts/$HOSTNAME"

      SYNC_FILES=(
        hardware-configuration.nix
        hostid.nix
        disko.nix
        initrd-wifi.cred
      )

      if [ ! -d "$HOST_DIR" ]; then
        echo "Host directory $HOST_DIR does not exist" >&2
        exit 1
      fi

      # Discard local lock churn so the pull is always clean; drop the file
      # entirely when it is not in HEAD, so an incoming add applies.
      ${pkgs.git}/bin/git -C "$DOTFILES" reset -q -- nixos/flake.lock || true
      ${pkgs.git}/bin/git -C "$DOTFILES" checkout HEAD -- nixos/flake.lock 2>/dev/null \
        || rm -f "$DOTFILES/nixos/flake.lock"

      ${pkgs.git}/bin/git -C "$DOTFILES" pull --rebase --autostash

      # The wallpapers repo, as in the update alias. A failed pull does not
      # fail the upgrade.
      WALLPAPERS="${userHome}/Wallpapers"
      if [ -d "$WALLPAPERS/.git" ]; then
        ${pkgs.git}/bin/git -C "$WALLPAPERS" pull --ff-only || true
      else
        ${pkgs.git}/bin/git clone https://github.com/taylorstools/wallpapers "$WALLPAPERS" || true
      fi

      for f in "''${SYNC_FILES[@]}"; do
        SRC="$ETC_NIXOS/$f"
        DST="$HOST_DIR/$f"
        [ -f "$SRC" ] || continue
        if [ -f "$DST" ] && ${pkgs.diffutils}/bin/cmp -s "$SRC" "$DST"; then
          continue
        fi
        ${pkgs.coreutils}/bin/cp -f "$SRC" "$DST"
        ${pkgs.git}/bin/git -C "$DOTFILES" add -f \
          "nixos/hosts/$HOSTNAME/$f"
      done

      ${lib.getExe flakeUpdate} "$DOTFILES/nixos"
    '
  '';

  # switch-to-configuration exits 4 when the new generation was activated (and
  # is the boot default) but some units failed to start, restart or reload.
  # nixos-rebuild passes that through unchanged. The upgrade itself landed, so
  # it is counted as a success rather than a failed rebuild; see
  # SuccessExitStatus below. Exit 2 (activation script failed) and anything
  # else still count as failures.
  partialSwitchStatus = 4;

  # Runs after every nixos-upgrade run (including ExecStartPre failures) and
  # records systemd's verdict so the session can report on it.
  recordStatus = pkgs.writeShellScript "nixos-upgrade-record-status" ''
    set -euo pipefail
    if [ "''${SERVICE_RESULT:-}" = "success" ] \
       && [ "''${EXIT_STATUS:-}" = "${toString partialSwitchStatus}" ]; then
      printf '[%(%b %d %I:%M:%S %p)T] %s\n' -1 \
        "Switched, but some units failed (exit ${toString partialSwitchStatus}); not reported as a failed upgrade."
    fi
    ${pkgs.coreutils}/bin/install -d -m 0755 ${statusDir}
    {
      echo "result=''${SERVICE_RESULT:-unknown}"
      echo "exit-status=''${EXIT_STATUS:-}"
      echo "finished=$(${pkgs.coreutils}/bin/date --iso-8601=seconds)"
    } > ${statusFile}
    ${pkgs.coreutils}/bin/chmod 0644 ${statusFile}
  '';

  # Called by the `update` alias after a successful manual rebuild. A failed
  # automatic run otherwise stays recorded until the next automatic run
  # succeeds, so the failure keeps being reported even once it has been fixed
  # by hand. Only a non-success result is overwritten; a clean status is left
  # alone so its timestamp still reflects the last automatic run.
  clearFailure = pkgs.writeShellApplication {
    name = "nixos-upgrade-clear-failure";
    runtimeInputs = [ pkgs.coreutils pkgs.gnugrep pkgs.systemd ];
    text = ''
      StatusFile="${statusFile}"

      if [ "$(id -u)" -ne 0 ]; then
        echo "nixos-upgrade-clear-failure must run as root." >&2
        exit 1
      fi

      if [ ! -r "$StatusFile" ]; then
        exit 0
      fi

      Result="$(grep -m1 '^result=' "$StatusFile" | cut -d= -f2- || true)"
      if [ "$Result" = "success" ]; then
        exit 0
      fi

      install -d -m 0755 ${statusDir}
      {
        echo "result=success"
        echo "exit-status="
        echo "finished=$(date --iso-8601=seconds)"
        echo "cleared-by=manual-update"
        echo "previous-result=''${Result:-unknown}"
      } > "$StatusFile"
      chmod 0644 "$StatusFile"

      # Drop the unit's failed state too, so `systemctl --failed` agrees.
      systemctl reset-failed nixos-upgrade.service 2>/dev/null || true

      echo "Cleared failed automatic upgrade status (was: ''${Result:-unknown})."
    '';
  };

  # Shows the failure notification and opens the log when it is clicked.
  # Started as its own transient unit by notifyFailure: notify-send --wait
  # blocks until the notification is answered, and a critical notification
  # never times out, so waiting inside that oneshot would hold it past its
  # start timeout. The shell runs the first action on a body click, so the single
  # "open" action covers both the button and clicking the notification.
  showFailure = pkgs.writeShellApplication {
    name = "upgrade-failure-show";
    runtimeInputs = [ pkgs.libnotify pkgs.systemd pkgs.xdg-utils ];
    text = ''
      LogFile="${logFile}"

      Action="$(notify-send \
        --app-name="NixOS Upgrade" \
        --urgency=critical \
        --hint=string:x-material-symbol:sync_problem \
        --action=open="Open log" \
        --wait \
        "Last automatic upgrade failed" \
        "$LogFile" || true)"

      if [ "$Action" = "open" ]; then
        # Its own scope, so the editor outlives this unit instead of being
        # killed with the rest of its cgroup when the script exits.
        systemd-run --user --scope --quiet -- xdg-open "$LogFile"
      fi
    '';
  };

  notifyFailure = pkgs.writeShellApplication {
    name = "upgrade-failure-notify";
    runtimeInputs = [ pkgs.coreutils pkgs.gnugrep pkgs.systemd ];
    text = ''
      StatusFile="${statusFile}"
      StampFile="$XDG_RUNTIME_DIR/upgrade-failure-notified"

      if [ ! -r "$StatusFile" ]; then
        echo "No upgrade status recorded yet at $StatusFile."
        exit 0
      fi

      # Stamp on the contents, not merely on the boot. Every recorded run
      # carries its own finish timestamp, so a fresh failure re-notifies
      # while a re-run against the same result stays quiet.
      StatusHash="$(sha256sum "$StatusFile" | cut -d" " -f1)"
      if [ -e "$StampFile" ] && [ "$(cat "$StampFile")" = "$StatusHash" ]; then
        echo "Already notified about this result; nothing to do."
        exit 0
      fi

      Result="$(grep -m1 '^result=' "$StatusFile" | cut -d= -f2- || true)"
      if [ "$Result" = "success" ]; then
        if grep -q '^cleared-by=' "$StatusFile"; then
          echo "Last automatic upgrade failure was cleared by a successful manual update."
        elif grep -qx 'exit-status=${toString partialSwitchStatus}' "$StatusFile"; then
          echo "Last automatic upgrade switched, but some units failed to start; see ${logFile}."
        else
          echo "Last automatic upgrade succeeded."
        fi
        printf '%s\n' "$StatusHash" > "$StampFile"
        exit 0
      fi

      echo "Last automatic upgrade result: ''${Result:-unknown}"

      # The session bus exists before the notification daemon claims its
      # name, so wait for an owner rather than firing into the void.
      Waited=0
      until busctl --user call org.freedesktop.DBus /org/freedesktop/DBus \
              org.freedesktop.DBus NameHasOwner s org.freedesktop.Notifications \
              2>/dev/null | grep -q true; do
        if [ "$Waited" -ge 60 ]; then
          echo "No notification daemon appeared within ''${Waited}s; giving up." >&2
          exit 0
        fi
        sleep 2
        Waited=$((Waited + 2))
      done

      # Owning the name is not the same as being ready to draw; let the shell
      # finish coming up and the splash get out of the way.
      sleep ${toString settleSeconds}

      # A notification left over from an earlier failure may still be waiting
      # on an answer; this one supersedes it.
      systemctl --user stop upgrade-failure-show.service 2>/dev/null || true
      systemd-run --user --collect --quiet \
        --unit=upgrade-failure-show \
        --description="Show the failed NixOS upgrade notification" \
        ${lib.getExe showFailure}

      printf '%s\n' "$StatusHash" > "$StampFile"
    '';
  };
in
{
  systemd.services.NetworkManager-wait-online.enable = true;
  systemd.network.wait-online.enable = false;

  system.autoUpgrade = {
    enable = true;
    # --upgrade is a no-op for flakes and triggers a pointless nix-channel fetch.
    upgrade = false;
    dates = "daily";
    persistent = true;
    flake = "${userHome}/.dotfiles/nixos";
    allowReboot = false;
  };

  environment.systemPackages = [ clearFailure ];

  # The .path unit below needs somewhere to watch before the first upgrade
  # has ever recorded a result.
  systemd.tmpfiles.rules = [
    "d ${statusDir} 0755 root root -"
  ];

  systemd.services.nixos-upgrade.serviceConfig = {
    StandardOutput = "append:${logFile}";
    ExecStartPre = [
      "${pkgs.coreutils}/bin/truncate -s 0 ${logFile}"
      "${pkgs.coreutils}/bin/chown ${username}:users ${logFile}"
      "${stampOutput} ${waitForNetwork}"
      "${stampOutput} ${preUpgrade}"
    ];
    ExecStart = lib.mkForce "${stampOutput} ${upgradeScript}";
    # Only applies to ExecStart, not the ExecStartPre steps, so an exit 4
    # from the pull or flake update still fails the run.
    SuccessExitStatus = [ partialSwitchStatus ];
    ExecStopPost = [ "${recordStatus}" ];
  };

  # If upstream ever stops using `script`, the forced ExecStart above would
  # run an empty job and report success; fail the build instead.
  assertions = [{
    assertion = config.systemd.services.nixos-upgrade.script != "";
    message = "autoupgrade.nix wraps nixos-upgrade's `script`, but it is empty; the upstream module has changed.";
  }];

  # Bound to the graphical session rather than default.target: the previous
  # wiring started this alongside the user manager, so the After= on
  # graphical-session.target ordered against a unit that was not in the
  # transaction and did nothing. It fired into the splash and was never seen.
  systemd.user.services.upgrade-failure-notify = {
    description = "Notify if the last automatic NixOS upgrade failed";
    partOf = [ "graphical-session.target" ];
    after = [ "graphical-session.target" ];
    wantedBy = [ "graphical-session.target" ];
    serviceConfig = {
      Type = "oneshot";
      ExecStart = lib.getExe notifyFailure;
      TimeoutStartSec = "120s";
    };
  };

  # Catches a failure that lands while the session is already up; without it
  # a mid-afternoon failure waits for the next login to be reported.
  systemd.user.paths.upgrade-failure-notify = {
    description = "Watch for a newly recorded NixOS upgrade result";
    partOf = [ "graphical-session.target" ];
    wantedBy = [ "graphical-session.target" ];
    pathConfig = {
      PathChanged = statusFile;
      Unit = "upgrade-failure-notify.service";
    };
  };

  # nix-collect-garbage can only prune generations by age, so the count-based
  # pruning runs first: keep the last 5 system generations (the current one
  # always survives), matching lanzaboote's configurationLimit, then collect.
  nix.gc = {
    automatic = true;
    dates = "daily";
    persistent = true;
  };

  systemd.services.nix-gc.preStart = ''
    ${config.nix.package}/bin/nix-env \
      --profile /nix/var/nix/profiles/system \
      --delete-generations +5
  '';

  # Hardlink identical files in the store, like `clean` does by hand.
  nix.optimise = {
    automatic = true;
    dates = [ "weekly" ];
    persistent = true;
  };
}
