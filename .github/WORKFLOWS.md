Workflows
=========

| Workflow | Triggers | Purpose |
| --- | --- | --- |
| `workflows/nunuget-ci.yml` | Pull requests and pushes to `main`/`develop` that touch NuNuGet; manual | Restores, checks formatting (Linux only), packs, and tests NuNuGet (`src/NuNuGet`) in Debug and Release on Ubuntu and Windows. Uploads the packages and MSBuild binlogs as build artifacts. It does not publish packages or create releases. |
| `workflows/scenario-tests.yml` | All pull requests; pushes to `main`/`develop`; manual | Builds NuNuGet from source and runs the CMake scenario tests (`scenarios/basic`) with Pester on Windows, Ubuntu, and macOS. |
| `workflows/codeql.yml` | Pull requests and pushes to `main`/`develop`; weekly | CodeQL analysis of the C# sources and the GitHub Actions workflows. |
| `workflows/scorecard.yml` | Pushes to `main`/`develop`; weekly; manual | OpenSSF Scorecard supply-chain analysis. |
| `workflows/update-nunuget-pin.yml` | Published `nunuget-v*` releases; manual (tag, optional base branch and downgrade override) | Waits (up to 30 minutes) for all expected release assets to finish uploading, verifies their SHA-256 hashes, package identity (signed `.nuspec` id/version and RID executable path), and Microsoft author signatures (signer and issuing CA), refuses to pin an older version than the current pin unless overridden, updates `nunuget.pin.json`, validates the new pin on Windows, Ubuntu, and macOS (plus a smoke test of the `win-x86` package under WOW64), and opens a pull request against `develop` for preview releases (versions with a prerelease label) or `main` for stable releases. If the organization does not allow GitHub Actions to create pull requests, the run still succeeds with a warning and its job summary links to a prefilled pull request for a maintainer to open. An existing pin branch is never overwritten: the push is skipped if it already holds the same pin and the run fails if it differs. |
| `actions/machine-setup` | Used by `nunuget-ci.yml` | Installs the .NET SDK from `src/NuNuGet/global.json` and restores the local .NET tools. |

Signed NuNuGet releases are not produced by these workflows.

Prefer `pwsh` for shell steps
-----------------------------

Prefer `pwsh` for shell steps in GitHub Actions workflows for this repository.

Why:

- `pwsh` (PowerShell Core) runs consistently on GitHub-hosted Windows, macOS, and Linux runners.
- Using `pwsh` avoids Windows-specific differences when a step is written in PowerShell, and reduces surprises when running the same workflow on multiple platforms.

Guidance:

- For PowerShell scripts use `shell: pwsh` and PowerShell syntax in the `run` block.
- Only use `bash` when you need POSIX shell tools or syntax that isn't available in PowerShell.

Example:

```yaml
- name: Run PowerShell script
  shell: pwsh
  run: |
    Write-Host "Hello from pwsh"
```

Avoid embedding build logic in workflows
----------------------------------------

Where possible, keep build and packaging logic inside the repository (e.g. MSBuild targets, dotnet CLI commands, or scripts versioned with the repo) rather than embedding that logic in GitHub Actions workflows.

Why:

- Easier to test locally and in CI (build logic lives with the code it builds).
- One source of truth: build scripts and targets are reusable across CI providers and developer machines.
- Simpler workflows: workflows should orchestrate (checkout, run build, upload artifacts), not duplicate complex build mechanics.

When to use workflow logic:

- Use workflows for orchestration, environment setup, and steps that are CI-specific.
- If a small, portable helper is required only in CI, document it in this file and keep it minimal.
