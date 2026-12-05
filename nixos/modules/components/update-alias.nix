{ pkgs, ... }:

let
  flake-update = pkgs.callPackage ../../pkgs/flake-update/package.nix { };

  update-alias = pkgs.writeShellApplication {
    name = "update";
    runtimeInputs = [ flake-update ] ++ (with pkgs; [ coreutils diffutils git gum nix nixos-rebuild ]);
    text = ''
      set -euo pipefail

      DOTFILES="''${DOTFILES:-$HOME/.dotfiles}"
      HOST="$(hostname)"
      HOST_DIR="$DOTFILES/nixos/hosts/$HOST"
      ETC_NIXOS="/etc/nixos"

      # Per-host source-of-truth files synced from /etc/nixos before rebuild.
      SYNC_FILES=(
        hardware-configuration.nix
        hostid.nix
        disko.nix
        initrd-wifi.cred
      )

      if [ ! -d "$HOST_DIR" ]; then
        gum log --level error "Host directory $HOST_DIR does not exist!"
        exit 1
      fi

      # Discard local lock churn so the pull is always clean; drop the file
      # entirely when it is not in HEAD, so an incoming add applies.
      git -C "$DOTFILES" reset -q -- nixos/flake.lock || true
      git -C "$DOTFILES" checkout HEAD -- nixos/flake.lock 2>/dev/null \
        || rm -f "$DOTFILES/nixos/flake.lock"

      gum log --level info "Pulling latest dotfiles..."
      git -C "$DOTFILES" pull --rebase --autostash

      # Wallpapers and the profile picture (users.nix) are in their own repo.
      # Cloned here if missing, so a machine set up before the split gets it.
      # A failure here is only a warning: it shouldn't stop the rebuild.
      WALLPAPERS="$HOME/Wallpapers"
      gum log --level info "Pulling latest wallpapers..."
      if [ -d "$WALLPAPERS/.git" ]; then
        git -C "$WALLPAPERS" pull --ff-only \
          || gum log --level warn "Couldn't pull $WALLPAPERS"
      else
        git clone https://github.com/taylorstools/wallpapers "$WALLPAPERS" \
          || gum log --level warn "Couldn't clone the wallpapers repo"
      fi

      gum log --level info "Syncing per-host files from $ETC_NIXOS -> dotfiles..."
      for f in "''${SYNC_FILES[@]}"; do
        SRC="$ETC_NIXOS/$f"
        DST="$HOST_DIR/$f"
        if [ ! -f "$SRC" ]; then
          gum log --level warn "  $SRC not found, skipping"
          continue
        fi
        if [ -f "$DST" ] && cmp -s "$SRC" "$DST"; then
          continue
        fi
        gum log --level info "  $SRC -> $DST"
        cp -f "$SRC" "$DST"
        git -C "$DOTFILES" add -f "nixos/hosts/$HOST/$f"
      done

      gum log --level info "Updating flake..."
      flake-update "$DOTFILES/nixos"

      gum log --level info "Rebuilding system configuration..."
      sudo nixos-rebuild switch --flake "$DOTFILES/nixos#$HOST"

      # A successful manual rebuild supersedes a failed automatic one; clear
      # the recorded failure so it stops being reported at login. Resolved to
      # a full path because sudo does not search this script's PATH.
      CLEAR_FAILURE="$(command -v nixos-upgrade-clear-failure || true)"
      if [ -n "$CLEAR_FAILURE" ]; then
        sudo "$CLEAR_FAILURE"
      fi
    '';
  };
in
{
  environment.systemPackages = [ update-alias ];
}