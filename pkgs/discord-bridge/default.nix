{
  lib,
  stdenvNoCC,
  bun,
}:

let
  src = lib.fileset.toSource {
    root = ./.;
    fileset = lib.fileset.unions [
      ./package.json
      ./bun.lock
      ./tsconfig.json
      ./src
    ];
  };

  # Fixed-output: bun resolves exactly what bun.lock pins. Update the hash
  # whenever bun.lock changes (build once with lib.fakeHash to get it).
  node_modules = stdenvNoCC.mkDerivation {
    pname = "discord-bridge-node-modules";
    version = "0.1.0";
    inherit src;
    nativeBuildInputs = [ bun ];
    dontConfigure = true;
    buildPhase = ''
      runHook preBuild
      export HOME=$TMPDIR
      bun install --frozen-lockfile --production --no-progress --ignore-scripts
      runHook postBuild
    '';
    installPhase = ''
      runHook preInstall
      cp -r node_modules $out
      runHook postInstall
    '';
    dontFixup = true;
    outputHashMode = "recursive";
    outputHashAlgo = "sha256";
    outputHash = "sha256-fHLy+A/uyajhmsiZLJNlFeevNJzn3LZI1/WG2r8h6E4=";
  };
in
stdenvNoCC.mkDerivation {
  pname = "discord-bridge";
  version = "0.1.0";
  inherit src;

  nativeBuildInputs = [ bun ];

  dontConfigure = true;
  buildPhase = ''
    runHook preBuild
    export HOME=$TMPDIR
    # A copy, not a symlink: the bundler resolves through symlinks to the
    # store path and then cannot find sibling packages.
    cp -r ${node_modules} node_modules
    chmod -R u+w node_modules
    bun build src/main.ts --compile --target=bun --outfile discord-bridge
    runHook postBuild
  '';

  installPhase = ''
    runHook preInstall
    install -Dm755 discord-bridge $out/bin/discord-bridge
    runHook postInstall
  '';

  # As with email-mcp: the compiled app lives in a trailer after the ELF,
  # which strip would remove.
  dontStrip = true;

  meta = {
    description = "Relays Discord threads and DMs to OpenCode sessions and serves a discord_send MCP tool";
    license = lib.licenses.mit;
    platforms = [ "x86_64-linux" ];
    mainProgram = "discord-bridge";
  };
}
