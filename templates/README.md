# Workflow templates

Short caller workflows for a repo. They call the reusable workflows in [`.github/workflows/`](../.github/workflows), which run Claude on the [claude-runner](../claude-runner) Tart VMs.

| File | Purpose |
|---|---|
| `.github/workflows/claude.yml` | `@claude` in GitHub issues, PRs and reviews |
| `.github/workflows/claude-asana.yml` | `@claude` in Asana, dispatched by `asana-listener.mts` (optional) |
| `.claude-runner/setup.sh` | Example (Node): builds the repo's golden image. Optional |
| `.claude-runner/restore.sh` | Example (Node): reuses the image's `node_modules` in each job. Optional |

The reusable workflows load their scripts ([`.github/scripts/`](../.github/scripts)) from the same code-factory commit.

## Use

```sh
cp -R templates/.github templates/.claude-runner /path/to/your-repo/
grep -rn "CHANGE" /path/to/your-repo/.github
```

Edit every line marked `CHANGE`:

- `uses: …@main`: pin to a code-factory commit SHA. Update it through reviewed PRs (e.g. Renovate), since every change in code-factory reaches the runs of your repo.
- `runner-label`: the repo's label in `RUNNER_REPOS` on the runner host (default `claude-<repo name>`).
- `base-branch`: the branch Claude opens PRs against.
- `allowed-tools`: the tools your repo needs, or remove it for the default (git, gh, read and edit files).
- `trusted-bots`: bots besides `claude[bot]` that may write in threads Claude reads, or remove it.
- `allowed-bots` (Asana only): your runner GitHub App slug plus `[bot]`.
- `.claude-runner/`: adapt to what your jobs need, or delete it (base image only).

Optional inputs: `model` (default `sonnet`), `timeout-minutes` (default 60).

Then, in the repo:

1. Create the environment `claude`. Allow the deployment branches `main` (default branch) and `refs/pull/*/merge` (PR review comments). Add the secret `ANTHROPIC_API_KEY`.
2. Asana only: add the secret `ASANA_CONTEXT_KEY` to `claude`. Merge `claude-asana.yml` into the default branch.
3. Add the repo to the runner: see "Add a repo" in [`claude-runner/README.md`](../claude-runner/README.md).

## Limits

Each repo gets its own golden image, so the repo must be added to `RUNNER_REPOS` on the runner host first. For now this only works for public repos.
