{
  description = "BugPoint web client and MCP service";

  inputs.nixpkgs.url = "github:NixOS/nixpkgs/ff8c1669a92f2e940794464130164ea73ed8c9a6";
  inputs.bun2nix.url = "github:nix-community/bun2nix/0f2a1f0b6f42cebe3b149bf62d38754c5e0e9729";
  inputs.bun2nix.inputs.nixpkgs.follows = "nixpkgs";

  outputs =
    { nixpkgs, bun2nix, ... }:
    let
      pkgs = nixpkgs.legacyPackages.x86_64-linux;
      inherit (pkgs) lib;
      python = pkgs.python312;

      b2n = bun2nix.packages.x86_64-linux.default;

      wheels =
        pkgs.runCommand "bugpoint-mcp-wheels"
          {
            nativeBuildInputs = [
              pkgs.uv
              python
              python.pkgs.pip
            ];
            outputHashMode = "recursive";
            outputHash = "sha256-0idy7UN+laY7lsv906AumfEpJ+EMUZWHwmczE9rSuMA=";
          }
          ''
            export HOME="$TMPDIR"
            cp ${./mcp/pyproject.toml} pyproject.toml
            cp ${./mcp/uv.lock} uv.lock
            uv export --offline --frozen --no-dev --no-emit-project > requirements.txt
            pip download --disable-pip-version-check --require-hashes --no-deps \
              --only-binary=:all: -r requirements.txt -d "$out"
          '';

      pythonFiles = lib.fileset.fileFilter (file: file.hasExt "py");
      mcpSource = lib.fileset.toSource {
        root = ./mcp;
        fileset = lib.fileset.unions [
          ./mcp/main.py
          (pythonFiles ./mcp/api)
          (pythonFiles ./mcp/core)
        ];
      };

      # Namespace package: core/__init__.py imports the HTTP server and its dependencies.
      wasiModules = lib.fileset.toSource {
        root = ./mcp;
        fileset = lib.fileset.unions [
          ./mcp/core/block_trace_runner.py
          ./mcp/core/debug_types.py
          ./mcp/core/runtime_tracer.py
        ];
      };

      mcpPackages =
        pkgs.runCommand "bugpoint-mcp-packages"
          {
            nativeBuildInputs = [
              pkgs.autoPatchelfHook
              pkgs.uv
            ];
            buildInputs = [
              pkgs.stdenv.cc.cc.lib
              pkgs.zlib
            ];
          }
          ''
            export HOME="$TMPDIR"
            uv pip install --offline --no-index --no-deps --python ${python.interpreter} \
              --target "$out" ${wheels}/*.whl
          '';
    in
    {
      formatter.x86_64-linux = pkgs.nixfmt-tree;

      checks.x86_64-linux.trace = pkgs.runCommand "bugpoint-trace" { } ''
        export PYTHONPATH=${wasiModules}
        ${python.interpreter} -B -P -S -m core.block_trace_runner < ${./mcp/tests/trace.json} > result
        ${lib.getExe pkgs.jq} -e '
          .ok and .summary.sources_loaded == 2 and
          .trace[0].block_id == "return" and .trace[0].locals.value == 42
        ' result
        touch "$out"
      '';

      packages.x86_64-linux = {
        bun2nix = b2n;

        client = pkgs.stdenvNoCC.mkDerivation {
          name = "bugpoint-client";
          src = lib.fileset.toSource {
            root = ./client;
            fileset = lib.fileset.unions [
              ./client/index.html
              ./client/package.json
              ./client/bun.lock
              ./client/public
              ./client/src
              ./client/tsconfig.json
              ./client/tsconfig.app.json
              ./client/tsconfig.node.json
              ./client/vite.config.ts
            ];
          };
          nativeBuildInputs = [ b2n.hook ];
          bunDeps = b2n.fetchBunDeps { bunNix = ./client/bun.nix; };
          dontRunLifecycleScripts = true;
          bunInstallFlags = [
            "--offline"
            "--frozen-lockfile"
            "--backend=copyfile"
          ];
          VITE_API_BASE_URL = "https://api.bugpoint.danielkumlin.com";
          buildPhase = ''
            runHook preBuild
            bun --bun run build
            runHook postBuild
          '';
          installPhase = ''
            runHook preInstall
            mv dist "$out"
            runHook postInstall
          '';
        };

        mcp = pkgs.writeShellApplication {
          name = "mcp";
          passthru = {
            requiresWasiPython = true;
            inherit wasiModules;
          };
          text = ''
            # Keep imports independent of the writable working directory.
            export PYTHONPATH="${mcpSource}:${mcpPackages}"
            export PYTHONSAFEPATH=1
            export PYTHON_DOTENV_DISABLED=1
            export BUGPOINT_UI_URL="''${BUGPOINT_UI_URL:-https://bugpoint.danielkumlin.com}"
            exec ${python.interpreter} -m uvicorn main:app --app-dir ${mcpSource} \
              --host 127.0.0.1 --port "''${PORT:-8000}"
          '';
        };
      };
    };
}
