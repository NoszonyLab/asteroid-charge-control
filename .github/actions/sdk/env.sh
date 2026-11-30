# Sourced by the builds: the SDK's environment, the hardening of oe-core's security_flags.inc,
# which the SDK leaves out, and what the builds share.
# shellcheck shell=bash
sdk_action=$(dirname "$(realpath "${BASH_SOURCE[0]}")")
sdk_host_path=$PATH
# shellcheck source=/dev/null
. /opt/asteroid-sdk/environment-setup-armv7vehf-neon-oe-linux-gnueabi

sdk_hardening="-fstack-protector-strong -D_FORTIFY_SOURCE=2 -Wformat -Wformat-security -Werror=format-security"
# For the times in Qt's resources
SOURCE_DATE_EPOCH=$(git log -1 --format=%ct)
export SOURCE_DATE_EPOCH

sdk_work=$(mktemp -d)
sdk_paths="-ffile-prefix-map=$PWD=. -ffile-prefix-map=${RUNNER_TEMP:-/tmp}=. -ffile-prefix-map=$sdk_work=."
# PIE for the programs; CMake puts -fPIC for libraries behind it.
export CFLAGS="${CFLAGS/ -g/} $sdk_hardening $sdk_paths -fPIE"
export CXXFLAGS="${CXXFLAGS/ -g/} $sdk_hardening $sdk_paths -fPIE -fvisibility-inlines-hidden"
export LDFLAGS="$LDFLAGS -Wl,-z,relro,-z,now"

# sdk_version <recipe>: the version of the package. With the count of the commits, it is above
# the one of earlier builds, which also were of Yocto: 0.1.0+git0+...
sdk_version() {
    local base count commit
    base=$(sed -n 's/^PV = "\([0-9.]*\)+git"$/\1/p' "$1")
    count=$(git rev-list --count HEAD)
    commit=$(git rev-parse --short=10 HEAD)
    if [ -z "$base" ] || [ -z "$count" ] || [ -z "$commit" ]; then
        echo "$1: no version." >&2
        return 1
    fi
    case ${GITHUB_REF:-} in
    refs/tags/*)
        if [ "$GITHUB_REF" != "refs/tags/v$base" ]; then
            echo "The tag $GITHUB_REF is not the version of $1, $base." >&2
            return 1
        fi
        ;;
    esac
    echo "$base+git$count.$commit-r0"
}

# sdk_cmake <source> <build directory> <root> [option]...: configures, builds and installs
sdk_cmake() {
    local source=$1 build=$2 root=$3
    shift 3
    cmake -S "$source" -B "$build" -G Ninja -DCMAKE_BUILD_TYPE=None -DCMAKE_INSTALL_PREFIX=/usr \
        -DCMAKE_INSTALL_LIBDIR=lib -DCMAKE_EXE_LINKER_FLAGS="$LDFLAGS -pie" \
        -DQt6LinguistTools_DIR="$OECORE_NATIVE_SYSROOT/usr/lib/cmake/Qt6LinguistTools" "$@"
    cmake --build "$build"
    DESTDIR=$root cmake --install "$build"
}

# sdk_cc <option>...: compiles and links a C program
sdk_cc() {
    # shellcheck disable=SC2086
    $CC $CFLAGS $LDFLAGS -pie "$@"
}

# sdk_cargo <option>...: cargo build for the watch, with the C compiler of the SDK
sdk_toolchain=1.94.1
sdk_cargo() (
    target=armv7-unknown-linux-gnueabihf
    toolchain=$sdk_toolchain
    # Not called ld, from which rustc would conclude that it is a bare linker.
    printf '#!/bin/sh\nexec %s -Wl,-z,relro,-z,now "$@"\n' "$CC" > "$sdk_work/sdk-gcc"
    chmod +x "$sdk_work/sdk-gcc"
    export CARGO_TARGET_ARMV7_UNKNOWN_LINUX_GNUEABIHF_LINKER=$sdk_work/sdk-gcc
    export CARGO_TARGET_ARMV7_UNKNOWN_LINUX_GNUEABIHF_RUSTFLAGS="--remap-path-prefix=$PWD=. --remap-path-prefix=$sdk_work=. --remap-path-prefix=$HOME=~"
    export CC_armv7_unknown_linux_gnueabihf=$CC CFLAGS_armv7_unknown_linux_gnueabihf=$CFLAGS
    export AR_armv7_unknown_linux_gnueabihf=$AR
    # The rest of the SDK's environment is not for the programs that run here.
    PATH=$sdk_host_path:$OECORE_NATIVE_SYSROOT/usr/bin/arm-oe-linux-gnueabi
    unset CC CXX CPP LD AR AS CFLAGS CXXFLAGS CPPFLAGS LDFLAGS LD_LIBRARY_PATH PKG_CONFIG_PATH PKG_CONFIG_SYSROOT_DIR
    rustup toolchain install "$toolchain" --profile minimal --target "$target"
    cargo "+$toolchain" build --locked --release --target "$target" "$@"
)

# sdk_fetch <sha256> <url> <file>
sdk_fetch() {
    if ! curl -fsSL --retry 3 -o "$3" "$2" || ! echo "$1  $3" | sha256sum -c --status; then
        echo "$2 is gone or not the pinned one any more." >&2
        return 1
    fi
}

# sdk_git <url> <commit> <directory>
sdk_git() {
    git init -q "$3"
    git -C "$3" fetch -q --depth 1 "$1" "$2"
    git -C "$3" checkout -q FETCH_HEAD
}

# sdk_text <root> <package> <file>...: license texts for the package
sdk_text() {
    local directory=$1/usr/share/licenses/$2 file to
    shift 2
    install -d "$directory"
    for file; do
        to=$directory/$(basename "$file").gz
        if [ -e "$to" ]; then
            echo "$to is there already." >&2
            return 1
        fi
        gzip -nc "$file" > "$to" || return 1
        chmod 644 "$to"
    done
}

# sdk_licenses <root> <package> <Cargo.toml>: the licenses of the crates that are linked, and of the Rust
# library. Those that may be linked are in .github/about.toml, another one stops the build.
sdk_licenses() (
    name=cargo-about-0.9.3-x86_64-unknown-linux-musl
    if [ ! -e "$sdk_work/$name" ]; then
        sdk_fetch 3ad1e94ea1e63d69d1961f4fb15ccbbe9575d906111f96d2cb4dce6df48f71b4 \
            "https://github.com/EmbarkStudios/cargo-about/releases/download/0.9.3/$name.tar.gz" "$sdk_work/about.tar.gz" || return 1
        tar -C "$sdk_work" -xf "$sdk_work/about.tar.gz" || return 1
    fi
    export PATH=$sdk_host_path RUSTUP_TOOLCHAIN=$sdk_toolchain
    unset LD_LIBRARY_PATH
    "$sdk_work/$name/cargo-about" generate --locked -c .github/about.toml --manifest-path "$3" \
        -o "$sdk_work/crates.txt" "$sdk_action/about.hbs" || return 1
    if grep -niE '<(copyright holders?|owner)>' "$sdk_work/crates.txt"; then
        echo "A crate above has no license text of its own: see clarify in the manual of cargo-about." >&2
        return 1
    fi
    sdk_text "$1" "$2" "$sdk_work/crates.txt" "$(rustc --print sysroot)/share/doc/rust/COPYRIGHT-library.html"
)

# sdk_ipk <directory with control, postinst and so on> <root> <version> <output directory>
sdk_ipk() {
    "$sdk_action/mkipk.sh" "$@"
}
