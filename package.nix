# Repackages Proton's official prebuilt Drive CLI (a `bun build --compile`
# binary) for Nix.
# Version and checksums live in sources.json, bumped by .github/workflows/update.yml.
{
  lib,
  stdenv,
  fetchurl,
  autoPatchelfHook,
  makeWrapper,
  versionCheckHook,

  glib,
  libsecret,
}:

let
  sources = lib.importJSON ./sources.json;

  # Unlisted systems fall back to an arbitrary entry so `name`, `version` and
  # `meta` still evaluate; `meta.platforms` then rejects the package with
  # Nix's usual unsupported-platform error instead of a hard `throw`.
  source = sources.${stdenv.hostPlatform.system} or sources.x86_64-linux;

  # dlopen()ed at runtime, so autoPatchelf can't see them: the CLI stores its
  # session in the Secret Service keyring through libsecret.
  runtimeLibs = [
    glib
    libsecret
  ];
in
stdenv.mkDerivation {
  pname = "proton-drive-cli";
  inherit (source) version;

  src = fetchurl {
    inherit (source) url;
    hash = "sha512:${source.sha512}";
  };

  dontUnpack = true;
  dontConfigure = true;
  dontBuild = true;

  # The JS bundle is embedded in the ELF (`.bun` section); stripping removes
  # it and leaves a binary that only runs plain `bun`.
  dontStrip = true;

  nativeBuildInputs = [
    autoPatchelfHook
    makeWrapper
  ];

  installPhase = ''
    runHook preInstall
    install -Dm755 $src $out/libexec/proton-drive
    runHook postInstall
  '';

  # Wrap after autoPatchelf (fixupPhase) so it patches the real binary.
  postFixup = ''
    makeWrapper $out/libexec/proton-drive $out/bin/proton-drive \
      --prefix LD_LIBRARY_PATH : ${lib.makeLibraryPath runtimeLibs}
  '';

  doInstallCheck = true;
  nativeInstallCheckInputs = [ versionCheckHook ];
  versionCheckProgramArg = "version";

  meta = {
    description = "Proton Drive command-line interface, from Proton's official prebuilt binary";
    homepage = "https://proton.me/drive";
    downloadPage = "https://proton.me/download/drive/cli/index.html";
    changelog = "https://github.com/ProtonDriveApps/sdk/blob/main/cli/CHANGELOG.md";
    license = lib.licenses.mit;
    sourceProvenance = [ lib.sourceTypes.binaryNativeCode ];
    platforms = lib.attrNames sources;
    mainProgram = "proton-drive";
  };
}
