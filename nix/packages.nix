# Nix packages: the API, the WebAssembly scorer and the static site.
# The dependency hashes live in hashes.json; .github/workflows/nix-hashes.yml
# keeps them current (or run nix/update-hashes.sh).
{
  lib,
  buildGoModule,
  stdenvNoCC,
  runCommand,
  tinygo,
  binaryen,
  nodejs_22,
  pnpm_12,
  fetchPnpmDeps,
  pnpmConfigHook,
  version,
}: let
  hashes = lib.importJSON ./hashes.json;
  fs = lib.fileset;
  # Only what each build reads, so pipeline and data changes don't rebuild it.
  source = files:
    fs.toSource {
      root = ../.;
      fileset = fs.unions files;
    };
  bank = ../data/bank/bank.fb;

  # Stateless scorer + crowd submissions (backend/README.md). The bank is
  # installed at share/modeltrace/bank.fb; point BANK_PATH at it.
  api = buildGoModule {
    pname = "modeltrace-api";
    inherit version;
    src = source [../core ../backend bank];
    modRoot = "backend";
    proxyVendor = true; # vendor hash depends on go.mod/go.sum only
    vendorHash = hashes.api;
    subPackages = ["cmd/api"];
    env.CGO_ENABLED = 0;
    ldflags = ["-s" "-w"];
    postInstall = ''
      install -Dm644 ../data/bank/bank.fb $out/share/modeltrace/bank.fb
    '';
    meta.mainProgram = "api";
  };

  # core/cmd/wasm -> trace.wasm (`mt wasm`).
  wasm = buildGoModule {
    pname = "modeltrace-wasm";
    inherit version;
    src = source [../core];
    modRoot = "core";
    proxyVendor = true;
    vendorHash = hashes.wasm;
    nativeBuildInputs = [tinygo binaryen];
    buildPhase = ''
      runHook preBuild
      export HOME=$TMPDIR XDG_CACHE_HOME=$TMPDIR/cache
      tinygo build -o trace.wasm -target=wasm-unknown -no-debug -opt=z ./cmd/wasm
      runHook postBuild
    '';
    doCheck = false;
    installPhase = ''
      runHook preInstall
      install -Dm644 trace.wasm $out/trace.wasm
      runHook postInstall
    '';
  };

  # web/ -> dist/ (`mt site`), with public/config.json as committed.
  site = stdenvNoCC.mkDerivation (finalAttrs: {
    pname = "modeltrace-site";
    inherit version;
    src = source [../web bank];
    pnpmRoot = "web";
    pnpmDeps = fetchPnpmDeps {
      inherit (finalAttrs) pname version src;
      pnpm = pnpm_12;
      sourceRoot = "${finalAttrs.src.name}/web";
      fetcherVersion = 5;
      hash = hashes.site;
    };
    nativeBuildInputs = [nodejs_22 pnpm_12 pnpmConfigHook];
    buildPhase = ''
      runHook preBuild
      install -Dm644 ${wasm}/trace.wasm core/build/trace.wasm
      (cd web && pnpm build)
      runHook postBuild
    '';
    installPhase = ''
      runHook preInstall
      cp -r web/dist $out
      runHook postInstall
    '';
  });

  # The built scorer against every golden case (same check as `mt test`).
  golden = runCommand "modeltrace-golden" {
    nativeBuildInputs = [nodejs_22];
    src = source [../core bank];
  } ''
    cp -r $src/. . && chmod -R u+w .
    cd core && node cmd/wasm/golden_test.mjs ${wasm}/trace.wasm | tee $out
  '';
in {
  inherit api wasm site golden;
}
