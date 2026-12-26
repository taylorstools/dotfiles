{ ... }:

{
  # Python 3.14.11's docs set a search scorer path that only resolves from
  # inside Doc/, but nixpkgs builds them from the source root, so python3.doc
  # fails. It is in the system because documentation.doc adds the doc output
  # of every installed package. Same change as
  # https://github.com/NixOS/nixpkgs/pull/607275. Once that reaches
  # nixos-unstable this changes nothing; delete this file then.
  #
  # Only the doc attribute is replaced: python3 itself, and everything built
  # with it, stays the cached build.
  nixpkgs.overlays = [
    (final: prev: {
      python3 = prev.python3 // {
        doc = prev.python3.doc.overrideAttrs (old: {
          preBuildSphinx = old.preBuildSphinx or "ln -s Doc/tools tools";
        });
      };
    })
  ];
}
