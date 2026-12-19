# cmake-macos-clang

This template builds CMake projects on macOS with Ninja and Apple Clang (the Xcode compiler), for arm64 or x86_64.

## Requirements

- Xcode Command Line Tools or Xcode (tested with Command Line Tools 26.6 and Xcode 27.3)
- mise

## Setup

Run these in the project root:

1. Download the template as `mise.local.toml`:

   ```sh
   curl -fsSL -o mise.local.toml https://raw.githubusercontent.com/astral303/mise-templates/main/cmake-macos-clang/mise.toml
   ```

   To keep `mise.local.toml` out of the project's commits, list it in your global gitignore.

2. Trust it and install CMake and Ninja:

   ```sh
   mise trust
   mise install
   ```

3. On an Intel Mac, set the target architecture. The default `arm64` build does not run there:

   ```sh
   mise set -E local MACOS_ARCH=x86_64
   ```

4. Build:

   ```sh
   mise run build
   ```

   The build output is in `build/arm64-Release`, or in `build/x86_64-Release` after step 3.

## Tasks

| Task | Runs |
| --- | --- |
| `mise run configure` | `cmake -S . -B <CMAKE_BUILD_DIR> -G Ninja` |
| `mise run build` | `configure` if `CMAKE_BUILD_DIR` does not have a `build.ninja`, then `cmake --build` |
| `mise run install` | `configure`, `cmake --build`, then `cmake --install` |
| `mise run shell` | your shell (`$SHELL`) with the variables below set, for running cmake by hand |

Arguments after `--` are appended to the cmake command, for example `mise run build -- --target app` or `mise run configure -- --fresh`.

`mise run shell` sets these variables:

| Variable | Value |
| --- | --- |
| `CC`, `CXX` | `/usr/bin/clang`, `/usr/bin/clang++` |
| `CMAKE_OSX_ARCHITECTURES` | The value of `MACOS_ARCH` |
| `RESOLVED_CMAKE_BUILD_DIR` | Absolute path of the directory the tasks pass to `cmake -B` |
| `RESOLVED_CMAKE_INSTALL_PREFIX` | Absolute path of the directory `mise run install` writes to |

`CMAKE_BUILD_DIR` and `CMAKE_INSTALL_PREFIX` are empty in that shell while the settings are empty. Use the `RESOLVED_` variables in commands, for example `cmake --build "$RESOLVED_CMAKE_BUILD_DIR" --target app`.

## Settings

`mise set -E local NAME=value` changes a setting in `mise.local.toml`. Plain `mise set` writes to the project's `mise.toml` if there is one, and `mise.local.toml` overrides that value.

With `CMAKE_BUILD_DIR` empty, each `MACOS_ARCH` and `CMAKE_BUILD_TYPE` combination has its own build directory, so switching back to a combination reuses its earlier build. Relative paths in `CMAKE_BUILD_DIR` and `CMAKE_INSTALL_PREFIX` start at the project root.

| Setting | Default | Meaning |
| --- | --- | --- |
| `MACOS_ARCH` | `arm64` | Target architecture: `arm64` or `x86_64` |
| `CMAKE_BUILD_TYPE` | `Release` | Build type: `Debug`, `Release`, `RelWithDebInfo`, or `MinSizeRel` |
| `CMAKE_BUILD_DIR` | empty | Directory the tasks pass to `cmake -B`. Empty means `build/<MACOS_ARCH>-<CMAKE_BUILD_TYPE>`. |
| `CMAKE_INSTALL_PREFIX` | empty | Directory `mise run install` writes to. Empty means `<CMAKE_BUILD_DIR>/install`. |
| `CMAKE_POLICY_VERSION_MINIMUM` | `3.5` | Lets CMake 4 configure projects and bundled libraries that declare `cmake_minimum_required` below 3.5 |

## Limitations

- The `configure`, `build`, `install` and `shell` tasks replace tasks with the same names in the project's `mise.toml`.
- After a `CMAKE_INSTALL_PREFIX` change, some projects install to the old directory until you run `mise run configure -- --fresh`.
- With Xcode and the Command Line Tools both installed, the template builds with the active developer directory. `xcode-select -p` prints it.
- The tasks replace `CC` and `CXX` from your environment with `/usr/bin/clang` and `/usr/bin/clang++`.
- On an Apple silicon Mac, `x86_64` programs need Rosetta 2 to run (`softwareupdate --install-rosetta`), including programs that a project builds and then runs during its build.

## Tests

`tests/test.ps1` builds `tests/fixture` with the template and checks that:

Settings and arguments:

- an arm64 build receives a configure argument with a space, a quote and a dollar sign
- `mise run install` writes into `<CMAKE_BUILD_DIR>/install`
- `mise set -E local MACOS_ARCH=x86_64` switches the build to x86_64
- `MACOS_ARCH` in `mise.local.toml` overrides the template used as `mise.toml`
- `mise run configure` fails and shows cmake's error when cmake fails

Compiler, Ninja and shell:

- a build with the Command Line Tools as the active developer directory compiles against their SDK
- a build uses `/usr/bin/clang++` when `CC` and `CXX` specify another compiler
- `mise run configure` replaces a cached Ninja path that no longer exists
- cmake commands typed into `mise run shell` build for `MACOS_ARCH` in `RESOLVED_CMAKE_BUILD_DIR`

Run it from the repository root on an Apple silicon Mac. The Command Line Tools must be installed, also when Xcode is the active developer directory:

```sh
pwsh -NoProfile -File cmake-macos-clang/tests/test.ps1
```

When cmake or ninja is missing, the script installs it only from the URL and sha256 checksum in `tests/mise.lock`. GitHub Actions runs it on `macos-15` when files under `cmake-macos-clang/` change, and weekly.

## Updating cmake or ninja

1. Change the version in `[tools]`.
2. Regenerate `tests/mise.lock`:

   ```sh
   pwsh -NoProfile -File cmake-macos-clang/tests/update-lockfile.ps1
   ```

3. Run the tests.
