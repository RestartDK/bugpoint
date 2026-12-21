{
  description = "BugPoint web client and MCP service";

  inputs.nixpkgs.url = "github:NixOS/nixpkgs/ff8c1669a92f2e940794464130164ea73ed8c9a6";

  outputs =
    { nixpkgs, ... }:
    let
      pkgs = nixpkgs.legacyPackages.x86_64-linux;
      inherit (pkgs) lib;
      python = pkgs.python312;

      clientModules =
        pkgs.runCommand "bugpoint-client-modules"
          {
            nativeBuildInputs = [ pkgs.bun ];
            outputHashMode = "recursive";
            outputHash = "sha256-3WO1eBruZXHJOV6MFvTZt8gS/PFIA0QU8TlT5L+8KPY=";
            dontFixup = true;
          }
          ''
            export HOME="$TMPDIR"
            cp ${./client/package.json} package.json
            cp ${./client/bun.lock} bun.lock
            bun install --frozen-lockfile --ignore-scripts
            mv node_modules "$out"
          '';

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

      packages.x86_64-linux = {
        client = pkgs.stdenvNoCC.mkDerivation {
          name = "bugpoint-client";
          src = lib.fileset.toSource {
            root = ./client;
            fileset = lib.fileset.unions [
              ./client/index.html
              ./client/package.json
              ./client/public
              ./client/src
              ./client/tsconfig.json
              ./client/tsconfig.app.json
              ./client/tsconfig.node.json
              ./client/vite.config.ts
            ];
          };
          nativeBuildInputs = [ pkgs.nodejs ];
          VITE_API_BASE_URL = "https://api.bugpoint.danielkumlin.com";
          buildPhase = ''
            runHook preBuild
            cp -R ${clientModules} node_modules
            chmod -R u+w node_modules
            patchShebangs --build node_modules
            npm run build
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
          passthru.requiresWasiPython = true;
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
