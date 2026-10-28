# Microsoft NuGet Support for CMake

This repository contains common infrastructure for using NuGet packages from within CMake:

* A CMake module (`CMakeLists.txt`) that provides `add_nuget_packages` and makes NuGet packages findable through
  `find_package`.
* [NuNuGet](./src/NuNuGet), a small cross-platform NuGet client that the CMake module uses to restore packages.

## Usage

This repository is intended to be consumed through [CMake's FetchContent package][cmake-fetchcontent]. Consumers should add a call to [`FetchContent_Declare`][fetchcontent_declare] to declare the content details:

```cmake
FetchContent_Declare(
    NuGetCMakePackage
    GIT_REPOSITORY https://github.com/microsoft/NuGetCMakePackage
    GIT_TAG 0123456789abcdef0123456789abcdef01234567
)
```

where `GIT_REPOSITORY` specifies this repository, and `GIT_TAG` is the commit hash for the version to be used. Note that `GIT_TAG` does not need to be specified as a commit hash, but using a hash is a best practice for secure and deterministic builds.

Having declared the content, make a call to [`FetchContent_MakeAvailable`][fetchcontent_makeavailable] to instruct CMake to download and process the content:

```cmake
FetchContent_MakeAvailable(NuGetCMakePackage)
```

After calling `FetchContent_MakeAvailable` the `add_nuget_packages` function is available to install NuGet packages.

### Using 'add_nuget_packages'

`add_nuget_packages` will download NuGet packages - using [the 'NuNuGet' tooling][nunuget_tooling] - into the Global Packages Path and then look for CMake scripts within the NuGet making those scripts findable through CMake's [`find_package`][cmake-find_package]. See [the comments on `add_nuget_packages`](./CMakeLists.txt) for more details on the heuristics that are applied. After calling `add_nuget_packages`, call `find_package` to include the package in the build. For example:

```cmake
add_nuget_packages(
    PACKAGES
        Microsoft.Windows.ImplementationLibrary 1.0.250325.1
    CONFIG_FILE ./nuget.config
    LOCK_FILE ./packages.lock.json
)
```

```cmake
find_package(Microsoft.Windows.ImplementationLibrary CONFIG REQUIRED)
```

```cmake
target_link_libraries(SomeTarget
    PRIVATE
        Microsoft.Windows.ImplementationLibrary
)
```

### End-to-end flow (implementation sequence)

See the full sequence diagram in [documentation/end-to-end-sequence.md](./documentation/end-to-end-sequence.md).

## Configuration

The behavior of this package can be configured with the following CMake variables:

* `NUGET_TOOLS_PATH` - If needed, the NuNuGet tooling will be downloaded to `NUGET_TOOLS_PATH`. If `NUGET_TOOLS_PATH` is not set, then it will be downloaded to `${CMAKE_BINARY_DIR}/__tools`.

    Note: Since `CMAKE_BINARY_DIR` is platform specific, the default download location will change by platform, resulting in NuGet being downloaded once for each platform that is built. Setting `NUGET_TOOLS_PATH` to a platform-independent path (e.g. relative to the root of the repository) will allow NuNuGet to be downloaded once for all platforms.

## NuNuGet

[NuNuGet](./src/NuNuGet) installs the packages listed in a `packages.list.json` file into the NuGet global packages
folder, using a lock file for repeatable restores. `add_nuget_packages` locates NuNuGet in this order:

1. `NUNUGET_PATH`, if set.
2. `NuNuGet` on the `PATH`.
3. Otherwise, the NuNuGet package for the host platform is downloaded into `NUGET_TOOLS_PATH` and verified against
   its SHA-256 hash. The version and per-platform hashes are pinned in [`nunuget.pin.json`](./nunuget.pin.json).

To build and test NuNuGet locally (requires the .NET SDK version in [`src/NuNuGet/global.json`](./src/NuNuGet/global.json)):

```powershell
cd src/NuNuGet
dotnet build
dotnet test
```

### Versioning and releases

NuNuGet follows [SemVer 2.0](https://semver.org). `<major>.<minor>` comes from
[`src/NuNuGet/version.json`](./src/NuNuGet/version.json) and is updated manually; the commit height computed by
[Nerdbank.GitVersioning](https://github.com/dotnet/Nerdbank.GitVersioning) supplies the rest. NuNuGet is pre-1.0, so
breaking changes may still occur between minor versions.

| Branch | `version.json` `version` | Release versions |
| --- | --- | --- |
| `develop` | `<major>.<minor>-preview.{height}` | `<major>.<minor>.0-preview.<height>` (preview releases) |
| `main` | `<major>.<minor>` | `<major>.<minor>.<height>` (stable releases) |

Previews keep the height in the prerelease label, so every `0.2.0-preview.<n>` sorts before every stable `0.2.<n>`.

To promote a preview line to stable (for example 0.2):

1. Open a pull request into `main` that sets `version` to `0.2` (resolve any `version.json` conflict to `0.2`).
2. Bump `develop` to the next preview line, `0.3-preview.{height}`, so new previews sort after the 0.2 stable releases.

Fixes made directly on `main` are merged back into `develop`, keeping `develop`'s `version.json`.

### Version pin

When a signed `nunuget-v*` GitHub release is published, the `Update NuNuGet pin` workflow (`.github/workflows/update-nunuget-pin.yml`) verifies the release hashes, package identities and Microsoft NuGet signatures, validates the new pin on Windows, Linux and macOS, and opens a pull request against `develop` for preview releases or `main` for stable releases. If GitHub Actions is not permitted to create pull requests, the workflow's job summary links to a prefilled pull request to open manually. It can also be run manually with `workflow_dispatch`.

## Contributing

This project welcomes contributions and suggestions. See [CONTRIBUTING.md](./CONTRIBUTING.md) for details.

## Trademarks

This project may contain trademarks or logos for projects, products, or services. Authorized use of Microsoft
trademarks or logos is subject to and must follow
[Microsoft's Trademark & Brand Guidelines](https://www.microsoft.com/legal/intellectualproperty/trademarks/usage/general).
Use of Microsoft trademarks or logos in modified versions of this project must not cause confusion or imply Microsoft sponsorship.
Any use of third-party trademarks or logos are subject to those third-party's policies.

[cmake-fetchcontent]: https://cmake.org/cmake/help/latest/module/FetchContent.html
[cmake-find_package]: https://cmake.org/cmake/help/latest/command/find_package.html
[fetchcontent_declare]: https://cmake.org/cmake/help/latest/module/FetchContent.html#command:fetchcontent_declare
[fetchcontent_makeavailable]: https://cmake.org/cmake/help/latest/module/FetchContent.html#command:fetchcontent_makeavailable
[nunuget_tooling]: ./src/NuNuGet
