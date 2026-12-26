{
  lib,
  stdenvNoCC,
  fetchurl,
  bun,
  opencode,
}:

# nixpkgs builds opencode with --skip-web-ui, so `opencode serve` has no web UI
# (every non-API path returns 404). Upstream's Rune Web bundle needs a Rust
# toolchain and PowerShell to build; instead, take the archive the official
# release binary embeds, decompress it, and serve it with OPENCODE_WEB_DIR.
#
# The release must match the nixpkgs CLI version: the web UI talks to the
# server API of the same release. Bump `hashes` when nixpkgs bumps opencode.
let
  version = opencode.version;
  hashes = {
    "2.6.7" = "sha256-Uoyo8x4SYKwS46GJgidjf+xSVP0ChvC1bb50C4uochc=";
  };
in
stdenvNoCC.mkDerivation {
  pname = "opencode-web";
  inherit version;

  src = fetchurl {
    url = "https://github.com/anomalyco/opencode/releases/download/v${version}/opencode-linux-x64.tar.gz";
    hash =
      hashes.${version}
        or (throw "opencode-web: no release hash for opencode ${version}; add it to pkgs/opencode-web/default.nix");
  };

  sourceRoot = ".";
  nativeBuildInputs = [ bun ];
  dontConfigure = true;
  dontFixup = true;

  buildPhase = ''
    runHook preBuild
    export HOME=$TMPDIR
    bun ${./extract.ts} opencode web
    runHook postBuild
  '';

  installPhase = ''
    runHook preInstall
    cp -r web $out
    runHook postInstall
  '';

  meta = {
    description = "Web UI assets for `opencode serve`, from the official release";
    homepage = "https://github.com/anomalyco/opencode";
    license = lib.licenses.mit;
    sourceProvenance = [ lib.sourceTypes.binaryBytecode ];
    platforms = lib.platforms.all;
  };
}
