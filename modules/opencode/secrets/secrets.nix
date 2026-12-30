let
  pomelo = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIEy9C2ZcL9FKM6LXi83juaUsTQ7AYlVY5+2JakrliNAf";
  rhuang = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIAq4XsRorOLo7URBB1krIzhJi/ODqjUtD345D/DUrEkH";
in
{
  # The Kiro gateway's client key. Add tangerine's host key and run
  # `agenix -r` before setting homelab.opencode.kiro.enable there.
  "kiro-api-key.age".publicKeys = [
    pomelo
    rhuang
  ];
}
