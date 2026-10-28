# Copilot Instructions for NuGetCMakePackage

## Overview

This repository contains two components:

- **The CMake module** (`CMakeLists.txt`, `overlay/`, `packages.list.json.in`). It integrates NuGet package management into CMake builds. Consumers include it via `FetchContent` and call `add_nuget_packages()` to download NuGet packages and make them discoverable through `find_package()`.
- **NuNuGet** (`src/NuNuGet/`). A small cross-platform .NET command-line NuGet client that the CMake module invokes to resolve and install packages.

## Building and Testing

The CMake module has no standalone build. It is consumed by other projects via `FetchContent_MakeAvailable` and exercised by the scenario tests. NuNuGet is a .NET project built with the SDK version pinned in `src/NuNuGet/global.json`.

### Building and testing NuNuGet

```powershell
cd src/NuNuGet
dotnet tool restore
dotnet build
dotnet pack
dotnet test
dotnet format --verify-no-changes
```

Build outputs and packages are written to `src/NuNuGet/__artifacts/`. Versions are computed by Nerdbank.GitVersioning (`src/NuNuGet/version.json`).

### Running scenario tests

Tests use **Pester v5** (PowerShell). The scenario tests exercise the full NuGet-to-CMake pipeline:

```powershell
# Run the basic scenario tests
Install-Module -Name Pester -MinimumVersion 5.0 -Force -SkipPublisherCheck -Scope CurrentUser
Invoke-Pester scenarios/basic/Basic.Tests.ps1 -Output Detailed

# Run a single test by name
Invoke-Pester scenarios/basic/Basic.Tests.ps1 -Output Detailed -Filter @{ FullName = '*lock file*' }
```

The scenario tests configure a real CMake project under `__build/scenario-basic/`, locate or download NuNuGet, restore NuGet packages, and verify lock file generation and consistency.

To test NuNuGet changes end to end, publish a runnable executable the same way CI does (from `src/NuNuGet`: `dotnet publish ./NuNuGet/NuNuGet.csproj --configuration Release --runtime <rid> /p:PublishProfile=SingleFileSelfContained --output <dir>`) and put `<dir>` on `PATH` before running Pester. For a direct CMake configure, `-DNUNUGET_PATH=<path to executable>` also works. `NUNUGET_PATH` is cached, so delete `__build/scenario-basic/` before rerunning against a different executable.

### CI

GitHub Actions workflows live in `.github/workflows/` (see `.github/WORKFLOWS.md`):

- `nunuget-ci.yml` builds, tests, and checks formatting of NuNuGet on Windows and Linux.
- `scenario-tests.yml` builds NuNuGet from source and runs the scenario tests on Windows, Ubuntu, and macOS.
- `update-nunuget-pin.yml` updates `nunuget.pin.json` and opens a pull request (to `develop` for preview releases, `main` for stable releases) when a `nunuget-v*` release is published.
- `codeql.yml` runs CodeQL code scanning, and `scorecard.yml` runs OpenSSF Scorecard supply-chain checks.

## Architecture

### Core flow

1. Consumer calls `add_nuget_packages(PACKAGES ... CONFIG_FILE ... LOCK_FILE ...)`
2. Package list is templated into JSON via `packages.list.json.in`
3. `ensure_nunuget()` locates NuNuGet (`NUNUGET_PATH`, then `PATH`), or downloads the NuNuGet package for the host platform (version and per-platform SHA-256 hashes are read from `nunuget.pin.json`) into `NUGET_TOOLS_PATH` (default `${CMAKE_BINARY_DIR}/__tools`) and verifies its hash
4. NuNuGet is invoked to resolve packages
5. Resolved packages are parsed from NuNuGet output; global properties are set:
   - `NUGET_VERSION-<CANONICAL_NAME>` and `NUGET_LOCATION-<CANONICAL_NAME>`
6. CMake entry points are probed in the package and in `:/overlay/` ('overlay' configs)
7. Discovery variables (`*_ROOT` or `*_DIR`) are set so `find_package()` works

### Overlay config files (`:/overlay/`)

When a NuGet package doesn't ship its own CMake config, this repo provides overlay configs under `:/overlay/<package-name-lowercase>/<package-name-lowercase>-config.cmake`. These files:

- Start with `include_guard()` and a CMake ≥ 3.31 version check (using `CMAKE_VERSION`, **not** `cmake_minimum_required`, to avoid resetting policies)
- Retrieve package location and version from global properties set by `add_nuget_packages()`
- Create library targets (currently `INTERFACE` targets) with appropriate include directories and link settings
- Support both "overlay" mode (config provided by this repo) and "laid out" mode (config bundled in the NuGet)

### Canonical package name conversion

NuGet package names are converted to CMake property names by uppercasing and replacing `.` and `-` with `_`. Example: `Microsoft.Windows.CppWinRT` → `MICROSOFT_WINDOWS_CPPWINRT`.

## Key Conventions

### CMake version and policy handling

- Minimum CMake version is **3.31**. Includable files check `CMAKE_VERSION VERSION_LESS 3.31` instead of calling `cmake_minimum_required()` to avoid resetting the caller's policies.
- Functions using `cmake_parse_arguments(PARSE_ARGV ...)` wrap in `block(SCOPE_FOR POLICIES)` with `cmake_policy(SET CMP0174 NEW)`.
- Policy `CMP0074` (package root variables) and `CMP0144` (case-sensitive root variables) determine whether `*_ROOT` or `*_DIR` is set.

### File structure

- `__*` directories (e.g., `__build/`, `__tools/`, `__nuget-packages/` from the scenario `nuget.config`, `src/NuNuGet/__artifacts/`) are transient/generated and gitignored.
- 'Overlay' config files live at `:/overlay/<package-name-lowercase>/<package-name-lowercase>-config.cmake`.
- Each overlay config follows the same template: include guard → version check → retrieve global properties → create targets.
- NuNuGet sources are under `src/NuNuGet/NuNuGet/` and its tests under `src/NuNuGet/Tests/`.

### Testing patterns

- Scenario tests live under `scenarios/<name>/` with a Pester script, a `CMakeLists.txt`, and a `nuget.config`.
- CMake-level assertions use custom macros: `assert_variable_set()`, `assert_path_exists()`, `assert_target_property_set()`.
- Tests run a two-step CMake configure: first to generate the lock file, second to verify lock file consistency.
- NuNuGet's own tests use xUnit v3 (`src/NuNuGet/Tests/NuNuGet.Tests/`, including `ScenarioTests.cs`); `NuNuGet.Reference.*` projects under `src/NuNuGet/Tests/` are test fixtures.

### Code style

- UTF-8, 4-space indentation, no trailing whitespace, final newline (see `.editorconfig`).
- C# follows `src/NuNuGet/.editorconfig`; the Linux job in `nunuget-ci.yml` enforces it with `dotnet format --verify-no-changes`.
