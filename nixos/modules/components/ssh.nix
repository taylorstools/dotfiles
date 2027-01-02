{ ... }:

{
  # Keys only. The keys allowed in are in users.nix.
  services.openssh = {
    enable = true;
    settings = {
      PermitRootLogin = "no";
      PasswordAuthentication = false;
      # The other way sshd can ask for a password, through PAM.
      KbdInteractiveAuthentication = false;
    };
  };
}
