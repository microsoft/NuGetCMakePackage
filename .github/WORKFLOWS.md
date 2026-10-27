Workflows
=========

| Workflow | Purpose |
| --- | --- |
| `nunuget-ci.yml` | Builds, tests, and checks formatting of NuNuGet (`src/NuNuGet`) on Windows and Linux. |
| `scenario-tests.yml` | Builds NuNuGet from source and runs the CMake scenario tests on Windows, Linux, and macOS. |
| `codeql.yml` | CodeQL analysis of C# sources and GitHub Actions workflows. |
| `scorecard.yml` | OpenSSF Scorecard supply-chain analysis. |

Prefer `pwsh` for shell steps
-----------------------------

`pwsh` (PowerShell Core) runs consistently on GitHub-hosted Windows, macOS, and Linux runners.

- For PowerShell scripts use `shell: pwsh` and PowerShell syntax in the `run` block.
- Only use `bash` when you need POSIX shell tools or syntax that isn't available in PowerShell.

Avoid embedding build logic in workflows
----------------------------------------

Keep build and packaging logic inside the repository (MSBuild targets, dotnet CLI commands, or scripts) rather than in
GitHub Actions workflows. Workflows should orchestrate (checkout, set up the environment, run the build, upload
artifacts), not duplicate build mechanics. This keeps builds reproducible locally and in CI.

Security
--------

- Pin third-party actions to a full commit SHA, with the version in a trailing comment.
- Grant the minimum `permissions:` required, and set `persist-credentials: false` on checkout unless a job pushes.
