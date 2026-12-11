{
  lib,
  stdenvNoCC,
  fetchurl,
}:
let
  release = (builtins.fromJSON (builtins.readFile ./releases.json)).codex;
in
stdenvNoCC.mkDerivation (finalAttrs: {
  pname = "codex";
  inherit (release) version;
  # Keep upstream's complete package layout, including sandbox, code-mode,
  # exec-server and voice helpers. The Linux release is statically linked musl.
  src = fetchurl {
    url = "https://github.com/openai/codex/releases/download/rust-v${finalAttrs.version}/codex-package-x86_64-unknown-linux-musl.tar.gz";
    inherit (release) hash;
  };
  sourceRoot = ".";
  dontConfigure = true;
  dontBuild = true;
  dontStrip = true;
  dontPatchELF = true;
  installPhase = ''
    runHook preInstall
    mkdir -p "$out"
    cp -a bin codex-package.json codex-path codex-resources "$out/"
    runHook postInstall
  '';
  doInstallCheck = true;
  installCheckPhase = ''
    export HOME="$TMPDIR/home"
    mkdir -p "$HOME"
    "$out/bin/codex" --version | grep -Fx 'codex-cli ${finalAttrs.version}'
    "$out/bin/codex-code-mode-host" --help
    "$out/bin/codex-exec-server" --help
    test -x "$out/codex-resources/bwrap"
    test -x "$out/codex-resources/voice/bin/codex-voice-host"
  '';
  meta = {
    description = "OpenAI Codex with the official Linux runtime helpers";
    homepage = "https://github.com/openai/codex";
    license = lib.licenses.asl20;
    platforms = [ "x86_64-linux" ];
    mainProgram = "codex";
  };
})
