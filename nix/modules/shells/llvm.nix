{
  pkgs,
  ...
}:
let
  venv = ".venv";
  shellDrvPathMemo = ".venv/shell-drv-path";
  gccForLibs = pkgs.stdenv.cc.cc;
  bwrapBuildTool =
    wrapper: wrapped:
    pkgs.writeShellScriptBin wrapper ''
      [ -n "${wrapped}" ] && [ -n "''${LLVM_BWRAPPED:-}" ] && exec ${wrapped} "$@"
      exec ${pkgs.bubblewrap}/bin/bwrap \
        --ro-bind /nix/store /nix/store \
        --ro-bind "$HOME" "$HOME" \
        --ro-bind ${pkgs.stdenv.shell} /bin/sh \
        --ro-bind ${pkgs.coreutils}/bin/env /usr/bin/env \
        --bind "$LLVM_PROJECT_ROOT" "$LLVM_PROJECT_ROOT" \
        --bind "$CCACHE_DIR" "$CCACHE_DIR" \
        --bind /tmp /tmp \
        --dev /dev \
        --proc /proc \
        --unshare-net \
        --setenv LLVM_BWRAPPED 1 \
        --chdir "$PWD" \
        ${wrapped} "$@"
    '';
  bwrappedBuildTools = pkgs.symlinkJoin {
    name = "bwrapped-build-tools";
    paths = [
      (bwrapBuildTool "llvmdev-bwrap" "")
      (bwrapBuildTool "cm" "${pkgs.cm}/bin/cm")
      (bwrapBuildTool "cmake" "${pkgs.cmake}/bin/cmake")
      (bwrapBuildTool "ninja" "${pkgs.ninja}/bin/ninja")
    ];
  };
  shell = pkgs.mkShell.override { stdenv = pkgs.clangStdenv; } {
    name = "llvm";
    packages = with pkgs; [
      ccache
      cmake
      git
      graphviz
      llvmPackages.bintools
      mold
      ninja
      perl
      zlib
      pythonWithVEnv
      (pkgs.writeShellApplication {
        name = "llvmdev-update-python";
        text = ''
          set -x
          python -m ensurepip --default-pip
          pip install --upgrade pip
          pip install --upgrade -r llvm/docs/requirements.txt
          pip install --upgrade swig black=='23.*' darker pyright types-docutils
        '';
      })
    ];
    shellHook = ''
      log() ( fmt="$1"; shift; printf "[shellHook] $fmt\n" "$@" >&2; )
      if [ ! -d "$PWD/llvm" ]; then
        printf 'error: this directory does not appear to be an llvm-project root? exiting...' >&2
        exit 1
      fi
      export LLVM_PROJECT_ROOT="$PWD"
      export CCACHE_DIR="$HOME/.cache/ccache"
      export CCACHE_BASEDIR="$HOME"
      export CCACHE_COMPILERCHECK=none
      export PATH="${bwrappedBuildTools}/bin:$PATH"
      export CC=clang
      export CXX=clang++
      export NIX_HARDENING_ENABLE=""
      export NIX_LDFLAGS="-L${gccForLibs}/lib/gcc/${pkgs.stdenv.targetPlatform.config}/${gccForLibs.version} $NIX_LDFLAGS"
      export CFLAGS="-B${gccForLibs}/lib/gcc/${pkgs.stdenv.targetPlatform.config}/${gccForLibs.version} -B${pkgs.stdenv.cc.libc}/lib $CFLAGS"
      export CXXFLAGS="-B${gccForLibs}/lib/gcc/${pkgs.stdenv.targetPlatform.config}/${gccForLibs.version} -B${pkgs.stdenv.cc.libc}/lib $CXXFLAGS"
      log "Detecting if we need a new virtualenv..."
      [ ! -d "${venv}" ] || [ ! -f ${shellDrvPathMemo} ] || [ "$(cat ${shellDrvPathMemo})" != "$SHELL_DRV_PATH" ]; BUILD_VENV=$?
      if [ $BUILD_VENV = 0 ]; then
        log "... yes, building a new virtualenv"
        rm -rf "${venv}"
        virtualenv "${venv}"
        printf '%s' $SHELL_DRV_PATH >${shellDrvPathMemo}
      else
        log "... no, using existing virtualenv ${venv}"
      fi
      log "Activating virtualenv ${venv}"
      source "${venv}"/bin/activate
      if [ $BUILD_VENV = 0 ]; then
        log "Updating virtualenv ${venv}"
        llvmdev-update-python
      fi
      printf "[shellHook] Helper commands available:\n"
      compgen -c llvmdev- | sed 's/^/\t/'
    '';
  };
in
{
  _class = "perSystem";
  devShells.llvm = shell.overrideAttrs {
    # We are just using the drvPath as a hash to detect any change which might
    # require a new virtualenv, and we manage that "dependency" in the
    # shell.shellHook, so it should be OK to monkey patch it in behind nix's
    # back here
    SHELL_DRV_PATH = builtins.unsafeDiscardStringContext shell.drvPath;
  };
}
